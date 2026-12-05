-- Finite national capital project. No runtime wiring or new accounts here.
local L = require('ledger.ledger')
local A = require('governance.authority')
local V = require('governance.validation')
local M = {}
local ID = 'national_railway:industrial-agricultural-admin_commercial:v1'
local regions = {'industrial','agricultural','admin_commercial'}
local labels = {approve='批准：锁定18国库货币及8自有材料，施工36日',defer='暂缓：不新增支出',resume='复工：继续已批准工程',cancel='撤项：仅解除本项目未支用预留，不退款、不授予运能'}
local function no(s) return {ok=false,reason=s} end
local function actor(a) return type(a)=='table' and a.id or a end
local function enabled(w) return w.national_rail and w.national_rail.enabled~=false end
local function choices(c)
  if c.status=='PROPOSED' then return {'approve','defer'} end
  if c.status=='STOPPED' then return {'resume','defer','cancel'} end
  return {}
end
local function candidate(c,ch)
  return {candidate_id=c.id..':'..ch,action_type='budget_allocation',label=labels[ch],
    params={world_event_module='national_rail',case_id=c.id,choice_id=ch,receiver='ministry_finance'}}
end
local function equal(a,b)
  if type(a)~=type(b) then return false end
  if type(a)~='table' then return a==b end
  for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
  for k in pairs(b) do if a[k]==nil then return false end end
  return true
end
local function policy(w,who)
  if who~='player_leader' and who~='ministry_finance' then return false,'unauthorized_actor' end
  -- Existing fiscal office approval edges authorize this finite project only;
  -- no generic transfer permission is granted to its approving actor.
  for _,ministry in ipairs({'ministry_industry','ministry_agriculture'}) do
    local ok,why=A.check_permission(w,who,'budget_allocation',ministry)
    if not ok then return false,why end
  end
  -- Evaluate the WHOLE project for every affected region and actual payee.
  for _,target in ipairs({'class_workers','private_enterprise','national_treasury',
      'ministry_finance','ministry_industry','ministry_agriculture'}) do
    local ok,why
    for _,rid in ipairs(regions) do
      for _,kind in ipairs({'budget_allocation','resource_transfer','produce_invest'}) do
        ok,why=A.check_hard_constraints(w,{actor_id=who,action_type=kind,target_id=target,
          receiver=target,region=rid,region_id=rid,from='national_treasury',to=target,
          resource='money',amount=18,fiscal_spend=18})
        if not ok then return false,why end
      end
    end
  end
  return true
end
local function evidence(w,c)
  return {study=V.copy(c.study),status=c.status,completed_days=c.days,segments=V.copy(c.segments),
    project_id=ID,blocked_days=c.blocked_days or 0,last_blocked_tick=c.last_blocked_tick,
    deferred_reason=c.deferred_reason,deferred_tick=c.deferred_tick,cancelled_tick=c.cancelled_tick,
    budget_total=18,materials_total=8,paid=c.stage*9,materials_consumed=c.stage*4,
    capacity_realized=c.status=='OPEN',expected_raw_limit=1.6,expected_food_limit=2.4,
    statement='运能为运输约束；实际成交仍由需求、货源和自愿付款共同决定。'}
end
local function announce(w,c,emit,kind,summary,ledger)
  local event={audience='national',family='national_railway',kind=kind,incident_id=c.id,
    affected_regions=V.copy(regions),summary=summary,evidence=evidence(w,c),ledger_id=ledger,
    cause_event_id=c.last_event}
  local result=emit(event,{'player_leader','ministry_finance'})
  if type(result)=='string' then c.last_event=result
  elseif type(result)=='table' then c.last_event=result.id or result.event_id or c.last_event end
end
function M.init(w)
  if not w.national_rail then w.national_rail={enabled=true,clock=0,last_tick=w.tick,requests={}} end
end
local function study(w)
  local pop,transport={},{}
  for _,rid in ipairs(regions) do
    local r=w.regions[rid]; if not r or r.population<=0 then return end
    pop[rid]=r.population; transport[rid]=r.transport_capacity
  end
  local f=w.facilities.fac_state_factory; local g=w.facilities.fac_agri_farm
  local hub=w.facilities.fac_commercial_hub
  if not f or not g or not hub or f.region_id~='industrial' or g.region_id~='agricultural'
    or hub.region_id~='admin_commercial' or f.output_resource~='production_goods'
    or g.output_resource~='survival_goods' then return end
  if f.output_base<=0 or g.output_base<=0 or g.input_production_goods<=0 or hub.input_production_goods<=0 then return end
  local raw=L.get_available_balance(w,f.owner_id,'production_goods')
  local food=L.get_available_balance(w,g.owner_id,'survival_goods')
  if raw<=0 or food<=0 or pop.industrial+pop.agricultural+pop.admin_commercial<800 then return end
  return {observed_tick=w.tick,population=pop,existing_transport_capacity=transport,
    bulk_supply={production_goods=raw,survival_goods=food},
    facility_output_base={industrial=f.output_base,agricultural=g.output_base},
    downstream_raw_recipe=g.input_production_goods+hub.input_production_goods,
    cross_region_food_daily=(pop.industrial+pop.admin_commercial)*0.003,
    existing_trunk='本模块尚无已建国家干线',basis='覆盖研究：现有三区人口、生产配方与公共大宗货源；预期增益并非已发生拥堵或成交。'}
end
-- Ignore routine stock fluctuations and observation dates. Reconsider only a
-- material change to the physical coverage basis, relative to the last proposal.
local function changed(a,b)
  local function significant(x,y)
    return math.abs(x-y)>=math.max(math.abs(x)*0.25,0.001)
  end
  for _,key in ipairs({'population','existing_transport_capacity','facility_output_base'}) do
    for rid,x in pairs(a[key]) do if significant(x,b[key][rid]) then return true end end
  end
  return significant(a.downstream_raw_recipe,b.downstream_raw_recipe)
end
local function defer(w,s,c,reason)
  c.status='DEFERRED'; c.deferred_reason=reason; c.deferred_tick=w.tick
  s.next_study=nil
end
local function holds(w,c)
  for _,p in ipairs({{c.money,'money',18-c.stage*9},{c.material,'production_goods',8-c.stage*4}}) do
    local h=w.ledger.res_by_id[p[1]]
    if not h or h.status~='LOCKED' or h.account_id~='national_treasury' or h.resource~=p[2]
      or h.remaining_amount~=p[3] or w.accounts.national_treasury[p[2]]<L.get_locked_amount(w,'national_treasury',p[2]) then return false end
  end
  return true
end
local function decide(w,request,who,ch,emit)
  local s=w.national_rail; local c=s.case
  if w.paused or not enabled(w) then return no('frozen') end
  if who~='player_leader' and who~='ministry_finance' then return no('unauthorized_actor') end
  if type(request)~='string' or #request==0 or #request>128 or request:find('%c')
    or L.external_request_error(w,request) then return no('invalid_request_id') end
  local old=s.requests[request]
  if old then
    if old.actor~=who or old.choice~=ch or (old.case_id or ID)~=c.id then return no('request_id_conflict') end
    return {ok=true,idempotent_hit=true,status=old.status}
  end
  if w.ledger.by_request_id[request] then return no('request_id_conflict') end
  local found=false; for _,v in ipairs(choices(c)) do if ch==v then found=true end end
  if not found or s.clock>=c.deadline then return no('decision_closed') end
  if ch=='defer' then
    if c.status=='PROPOSED' then defer(w,s,c,'national_decision')
    else c.deadline=s.clock+10; c.resume_after=s.clock+10 end
  elseif ch=='cancel' then
    -- Release only this project's own surviving holds, including partial holds.
    -- No transfer, refund, material mint, or capacity award occurs here.
    for _,p in ipairs({{c.money,'money','national_rail_money'},{c.material,'production_goods','national_rail_material'}}) do
      local h=w.ledger.res_by_id[p[1]]
      if h and h.status=='LOCKED' and (h.account_id~='national_treasury'
        or h.resource~=p[2] or h.purpose~=p[3] or h.target_id~=c.id) then return no('project_reservation_mismatch') end
    end
    for _,id in ipairs({c.money,c.material}) do
      local h=w.ledger.res_by_id[id]
      if h and h.status=='LOCKED' then L.release_reservation(w,id) end
    end
    c.status='CANCELLED'; c.cancelled_tick=w.tick
    announce(w,c,emit,'railway_cancelled','国家干线撤项：仅解除本项目未支用现金和材料预留；已支付和耗用不退回，未授予运能。')
  else
    local ok,why=policy(w,who); if not ok then return no(why) end
    if ch=='approve' then
      if L.get_available_balance(w,'national_treasury','money')<18 or
        L.get_available_balance(w,'national_treasury','production_goods')<8 then return no('insufficient_available_project_resources') end
      local m,err=L.create_reservation(w,{account_id='national_treasury',resource='money',amount=18,
        purpose='national_rail_money',owner_id=who,target_id=c.id,request_id=c.id})
      if not m then return no(err) end
      local g,e=L.create_reservation(w,{account_id='national_treasury',resource='production_goods',amount=8,
        purpose='national_rail_material',owner_id=who,target_id=c.id,request_id=c.id})
      if not g then L.release_reservation(w,m.id); return no(e) end
      c.money=m.id; c.material=g.id; c.approver=who; c.status='BUILDING'; c.started_tick=w.tick
    else
      if s.clock<(c.resume_after or 0) then return no('resume_cooldown') end
      if not holds(w,c) then return no('project_reservation_unavailable') end
      c.status='BUILDING'; c.approver=who
      announce(w,c,emit,'railway_resumed','国家干线复工：预算及材料预留已核验，两段工程继续施工；运能仍未生效，可查阅建设进度。')
    end
  end
  s.requests[request]={actor=who,choice=ch,status=c.status,case_id=c.id}
  return {ok=true,status=c.status,case_id=c.id}
end
function M.command(w,cmd,emit)
  local c=w.national_rail and w.national_rail.case
  if type(cmd)~='table' or cmd.type~='national_event_decision' or not c or cmd.case_id~=c.id then return nil end
  if not V.keys(cmd,{type=true,case_id=true,choice_id=true,request_id=true}) then return no('unsupported_command_field') end
  return decide(w,cmd.request_id,'player_leader',cmd.choice_id,emit)
end
function M.candidates(w,who,list)
  who=actor(who); local s=w.national_rail; local c=s and s.case
  if not c or not enabled(w) or w.paused or (who~='ministry_finance' and who~='player_leader')
    or s.clock>=c.deadline then return end
  for _,ch in ipairs(choices(c)) do list[#list+1]=candidate(c,ch) end
end
function M.act(w,request,who,cand,emit)
  local c=w.national_rail and w.national_rail.case
  local p=type(cand)=='table' and cand.params
  if not c or type(p)~='table' or not labels[p.choice_id] or not equal(cand,candidate(c,p.choice_id)) then return no('invalid_fixed_candidate') end
  return decide(w,request,actor(who),p.choice_id,emit)
end
function M.step(w,emit)
  if w.paused or not enabled(w) then return end
  local s=w.national_rail
  if w.tick<=s.last_tick then return end
  s.last_tick=w.tick; s.clock=s.clock+1
  local c=s.case
  if not c or c.status=='DEFERRED' then
    if s.clock<7 then return end
    local data=study(w); if not data then return end
    if c then
      if c.started_tick or not changed(c.study,data) then return end
      s.history=s.history or {}; s.history[#s.history+1]=V.copy(c)
    end
    s.serial=(s.serial or (c and 1 or 0))+1
    c={id=s.serial==1 and ID or ID..':round:'..s.serial,status='PROPOSED',study=data,days=0,stage=0,deadline=s.clock+10,
      segments={{from='industrial',to='agricultural',days=18,status='PENDING'},
        {from='agricultural',to='admin_commercial',days=18,status='PENDING'}}}
    s.case=c
    announce(w,c,emit,'railway_proposed','现有三区大宗生产和城乡粮运具备国家干线覆盖依据。拟建工业—农业、农业—行政商业两段，预计改善三区原料与粮运；需18国库货币、8材料和36施工日。可批准或暂缓，10日未决定自动暂缓。')
    return
  end
  if c.status=='PROPOSED' and s.clock>=c.deadline then defer(w,s,c,'decision_expired') end
  if c.status=='STOPPED' and s.clock>=c.deadline then c.deadline=s.clock+10 end
  if c.status~='BUILDING' then return end
  local ok,why=policy(w,c.approver)
  if ok and not holds(w,c) then ok=false; why='project_reservation_unavailable' end
  -- Host order is production -> rail -> strike. ACTIVE here is the state
  -- used for this shift, including its final impaired shift. A new strike
  -- published afterwards applies next shift and never removes a worked day.
  local strike=w.national_strike
  if ok and strike and strike.enabled~=false and strike.case and strike.case.status=='ACTIVE' then
    c.blocked_days=(c.blocked_days or 0)+1; c.last_blocked_tick=w.tick
    return
  end
  local result
  if ok then
    local nextday=c.days+1
    if nextday==18 or nextday==36 then
      result=L.commit_atomic(w,{request_id='evt:'..c.id..':stage:'..(c.stage+1),actor='ministry_finance',
        source={kind='event',id=c.id},type='produce_invest',target='private_enterprise',
        cause_event_id=c.last_event,authority_ref='national_rail_approval:'..c.id,visibility='public',
        conditions={family='national_railway',project_budget=18,segment=c.stage+1},
        transfers={{from='national_treasury',to='class_workers',resource='money',amount=6,partial_reservation_id=c.money},
          {from='national_treasury',to='private_enterprise',resource='money',amount=3,partial_reservation_id=c.money},
          -- Self-transfer redeems only our material hold; the same atomic entry burns it.
          {from='national_treasury',to='national_treasury',resource='production_goods',amount=4,partial_reservation_id=c.material}},
        mints_burns={{account='national_treasury',resource='production_goods',delta=-4,reason='railway_construction_materials'}},
        summary='国家干线分段验收：实付工人6、工程承包方3，消耗国库材料4。'})
      ok=result.ok and not result.idempotent_hit; why=result.reason or 'stage_receipt_conflict'
      if ok then c.stage=c.stage+1; c.segments[c.stage].status='COMPLETED'; c.segments[c.stage].ledger_id=result.ledger_entry.id end
    end
    if ok then c.days=nextday end
  end
  if not ok then
    c.status='STOPPED'; c.stop_reason=why; c.deadline=s.clock+10; c.resume_after=s.clock+7
    announce(w,c,emit,'railway_stopped','国家干线因全项目法令约束、预留核验或结算失败停建；失败结算未扣账，既有预留保留。三区预期运能尚未实现；条件恢复且冷却7日后可复工，也可暂缓或撤项释放剩余预留。')
  elseif c.days==36 then
    c.status='OPEN'; c.opened_tick=w.tick
    announce(w,c,emit,'railway_opened','工业—农业—行政商业国家干线全线通车：18货币和8材料已按两段真实结算。原料运输上限升至1.6、跨区粮运升至2.4；运能已实现，新增成交尚取决于实际供需与付款。可查阅公共验收凭证。',result.ledger_entry.id)
  end
end
function M.view(w,viewer)
  local s=w.national_rail; local c=s and s.case
  if not c then return {cases={}} end
  local out={case_id=c.id,status=c.status,evidence=evidence(w,c),choices={},
    decision_days_remaining=math.max(0,c.deadline-s.clock),enabled=s.enabled~=false}
  if enabled(w) and not w.paused and (actor(viewer)=='player_leader' or actor(viewer)=='ministry_finance') and s.clock<c.deadline then
    for _,ch in ipairs(choices(c)) do out.choices[#out.choices+1]={choice_id=ch,label=labels[ch]} end
  end
  local history={}
  for _,old in ipairs(s.history or {}) do
    history[#history+1]={case_id=old.id,status=old.status,evidence=evidence(w,old)}
  end
  return {cases={out},history=history}
end
-- Pure cap only. `base` is the transport ceiling, NOT the demand quantity.
function M.cargo_limit(w,buyer,seller,good,base)
  if not enabled(w) then return base end
  local open=w.national_rail.case and w.national_rail.case.status=='OPEN'
  if good=='production_goods' and seller=='soe_enterprise' and
    (buyer=='ministry_agriculture' or buyer=='admin_commercial_pool') then return open and base*2 or base end
  if good=='survival_goods' and seller=='ministry_agriculture' and
    (buyer=='class_workers' or buyer=='admin_commercial_pool') then return math.min(base,open and 2.4 or 1.2) end
  return base
end
return M
