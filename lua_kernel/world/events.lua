-- One append-only event stream. Cursors count stored events, never display rows.
local V = require('governance.validation')
local M = {}
function M.wake(w, id)
  local a=w.agents[id]
  if a then a.active=true; w.pending_wakeups[id]=true end
end
function M.normalize(w)
  w.event_ids=w.event_ids or {}
  for i=(w.event_indexed or 0)+1,#w.events do
    local e=w.events[i]
    if not e.id or w.event_ids[e.id] then e.id='event_'..i end
    while w.event_ids[e.id] do e.id=e.id..'_'..i end
    w.event_ids[e.id]=true
    e.event_cursor=i; e.tick=e.tick or w.tick; e.date=e.date or w.date
    if not e.receivers then
      e.receivers=e.recipients or (e.receiver and {e.receiver}) or {}
    end
  end
  w.event_indexed=#w.events
end
function M.emit(w, event)
  w.events[#w.events+1]=event
  M.normalize(w)
  for _,id in ipairs(event.receivers or {}) do M.wake(w,id) end
  return event
end
function M.page(w,cursor,limit)
  cursor=tonumber(cursor) or 0; limit=tonumber(limit) or 200
  if cursor~=cursor or cursor<0 or cursor%1~=0 or cursor>#w.events then return {ok=false,reason='invalid_event_cursor'} end
  if limit~=limit then limit=200 end
  limit=math.floor(math.max(1,math.min(1000,limit)))
  M.normalize(w)
  local last=math.min(#w.events,cursor+limit); local events={}
  for i=cursor+1,last do events[#events+1]=V.copy(w.events[i]) end
  return {ok=true,events=events,next_cursor=last,has_more=last<#w.events}

-- Fixed world occurrences. Only this module constructs material effect terms.
local Ledger = require('ledger.ledger')
local Authority = require('governance.authority')
local Actions = require('agents.actions')
local FROM, TO, RESOURCE = 'ministry_agriculture', 'class_farmers', 'survival_goods'
local function copy(t)
  if type(t) ~= 'table' then return t end
  local r = {}; for k,v in pairs(t) do r[k] = copy(v) end; return r
end
local function integer(n, max)
  return type(n)=='number' and n==n and n>=0 and n<=max and n==math.floor(n)
end
local function draw(s, n)
  s.rng = (s.rng * 48271) % 2147483647
  return s.rng % n
end
function M.initialize(w)
  local seed = w.seed
  if not integer(seed, 9007199254740991) then seed = 20261205 end
  local s = {rng=seed % 2147483646 + 1, feed={}, pending={}, serial=0}
  s.next_tick = 1 + draw(s,20)
  w.world_events = s
end
local function publish(w, kind, terms, receipt, reason)
  local s = w.world_events
  local e = copy(terms)
  e.cursor = #s.feed + 1; e.id = 'world_event_' .. e.cursor
  e.kind, e.type, e.tick, e.date = kind, kind, w.tick, w.date
  e.visibility = 'public'
  e.reason = reason
  local labels = {grain_storage_loss='粮仓实际损耗', reserve_delivery_opened='救济运单已开立，默认按期发运',
    reserve_delivery_settled='救济运单已交付', reserve_delivery_failed='救济运单到期未交付'}
  e.summary = (labels[kind] or kind) .. '：' .. (e.shipment_id or e.incident_id) .. '，生活物资 ' .. tostring(e.amount)
  if reason then e.summary = e.summary .. '（' .. reason .. '）' end
  if receipt then
    e.ledger_id, e.source = receipt.id, copy(receipt.source)
    e.request_id, e.cause_event_id = receipt.request_id, receipt.cause_event_id
    e.resource_delta = copy(receipt.resource_delta)
  end
  s.feed[#s.feed+1] = e
  s.pending[#s.pending+1] = e
  Actions.wake(w, FROM)
  if kind ~= 'grain_storage_loss' then Actions.wake(w, TO) end
  return e
end
-- Shared, private authoritative executor for physical loss and fixed delivery.
local function effect(w, terms, request, source, damage)
  if w.paused then return {ok=false,reason='world_paused'} end
  if w.ledger.by_request_id[request] then return {ok=false,reason='request_id_conflict'} end
  local ref = 'physical_storage_loss'
  if not damage then
    local ok; ok, ref = Authority.check_permission(w, FROM, 'resource_transfer', TO)
    if not ok then return {ok=false,reason=ref} end
    local allowed, why = Authority.check_hard_constraints(w, {
      action_type='resource_transfer', actor_id=FROM, target_id=TO, receiver=TO,
      resource=RESOURCE, amount=terms.amount, from=FROM, to=TO})
    if not allowed then return {ok=false,reason=why} end
  end
  if Ledger.get_available_balance(w, FROM, RESOURCE) + 0.000001 < terms.amount then
    return {ok=false,reason='unfunded_available_stock'}
  end
  return Ledger.commit_atomic(w, {
    request_id=request, actor=FROM, target=damage and FROM or TO,
    type=damage and 'grain_storage_loss' or 'resource_transfer',
    source=source, cause_event_id=terms.cause_event_id or terms.incident_id,
    parent_event_id=terms.cause_event_id or terms.incident_id,
    effect_id=terms.shipment_id or terms.incident_id,
    transfers=not damage and {{from=FROM,to=TO,resource=RESOURCE,amount=terms.amount}} or nil,
    mints_burns=damage and {{account=FROM,resource=RESOURCE,delta=-terms.amount,reason='grain_storage_loss'}} or nil,
    visibility='public', authority_ref=ref, conditions=copy(terms),
    summary=damage and '粮仓损耗，核销农业部实际可用库存' or '执行固定救济运单，农业部向农民交付生活物资'})
end
local function deliver(w, shipment, request, source)
  if not shipment or shipment.status~='OPEN' then return {ok=false,reason='shipment_not_open'} end
  local result = effect(w, shipment.terms, request, source, false)
  if result.ok then
    shipment.status, shipment.receipt = 'SETTLED', copy(result)
    publish(w,'reserve_delivery_settled',shipment.terms,result.ledger_entry)
  end
  return result
end
function M.respond(w, request, actor, event_id)
  if actor~=FROM then return {ok=false,reason='shipment_actor_mismatch'} end
  if type(request)~='string' or #request<1 or #request>128 or request:find('%c') or request:sub(1,4)=='evt:' then
    return {ok=false,reason='invalid_event_request_id'}
  end
  local sh = w.world_events.shipment
  if not sh or sh.terms.event_id~=event_id then return {ok=false,reason='unknown_shipment'} end
  if w.tick>=sh.terms.due_tick then return {ok=false,reason='shipment_response_late'} end
  return deliver(w,sh,request,{kind='decision',id=request})
end
function M.append_candidates(w, actor, list)
  local sh = w.world_events.shipment
  if actor==FROM and sh and sh.status=='OPEN' and w.tick<sh.terms.due_tick then
    local p = copy(sh.terms); p.event_response='deliver_now'; p.receiver=TO
    list[#list+1] = {candidate_id='cand_deliver_' .. p.shipment_id,action_type='resource_transfer',
      label='提前交付本张救济运单（不选择则默认按期发运）',params=p}
  end
end
function M.step(w, tick_events)
  if w.paused then return end
  local s = w.world_events
  local sh = s.shipment
  if sh and sh.status=='OPEN' and w.tick>=sh.terms.due_tick then
    local result = deliver(w,sh,'evt:delivery:' .. sh.terms.shipment_id,{kind='event',id=sh.terms.event_id})
    if not result.ok then
      sh.status='FAILED'
      publish(w,'reserve_delivery_failed',sh.terms,nil,result.reason)
    end
  end
  if w.tick>=s.next_tick then
    s.next_tick = w.tick + 60 + draw(s,61)
    s.serial = s.serial + 1
    local incident = 'grain_incident_' .. s.serial
    local available = Ledger.get_available_balance(w,FROM,RESOURCE)
    local amount = math.floor(math.min(8, available * 0.1)*100 + 0.000001)/100
    if amount>0 then
      local terms = {incident_id=incident,amount=amount,from=FROM,resource=RESOURCE}
      local result = effect(w,terms,'evt:loss:' .. incident,{kind='event',id=incident},true)
      if result.ok then
        local loss = publish(w,'grain_storage_loss',terms,result.ledger_entry)
        local qty = math.floor(math.min(6,Ledger.get_available_balance(w,FROM,RESOURCE))*100+0.000001)/100
        if qty>0 then
          local t = {shipment_id='relief_' .. s.serial,incident_id=incident,cause_event_id=loss.id,
            amount=qty,from=FROM,to=TO,resource=RESOURCE,due_tick=w.tick+5,
            authority='existing resource_transfer rights; active confirmed decrees; available stock rechecked',
            limitation='no reservation; no partial delivery; terminal failure at due date'}
          t.event_id = 'world_event_' .. (#s.feed+1)
          s.shipment = {terms=t,status='OPEN'}
          publish(w,'reserve_delivery_opened',t)
        end
      end
    end
  end
  -- Outbox drains once into daily chronicle; feed reads never consume it.
  for _, e in ipairs(s.pending) do tick_events[#tick_events+1]=copy(e) end
  s.pending = {}
end
function M.read(w, viewer, cursor, limit)
  if type(viewer)~='string' or (viewer~='player_leader' and not w.agents[viewer]) then
    return {ok=false,reason='unknown_viewer'}
  end
  if cursor == nil then cursor = 0 end
  if limit == nil then limit = 50 end
  local feed = w.world_events.feed
  if not integer(cursor,#feed) then return {ok=false,reason='invalid_cursor'} end
  if not integer(limit,100) or limit<1 then return {ok=false,reason='invalid_limit'} end
  local out = {}; local last = math.min(#feed,cursor+limit)
  for i=cursor+1,last do out[#out+1]=copy(feed[i]) end
  if #out==0 then setmetatable(out,{__index={__is_array=true}}) end
  return {ok=true,events=out,next_cursor=last,has_more=last<#feed}
end
return M
