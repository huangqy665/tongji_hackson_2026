-- Regional public projection; legacy section/command names remain stable.
local M = {}
local Authority = require('governance.authority')
local Evidence = require('world.national_evidence')
local function copy(v)
  if type(v)~='table' then return v end
  local r={}; for k,x in pairs(v) do r[k]=copy(x) end; return r
end
-- Strip retired decision invitations from both new and saved public rows.
-- Family/title/IDs, regional scope and verified evidence stay authoritative.
local function informational(row)
  local out=copy(row)
  if not out then return end
  local removals={
    '；领导可拨粮或暂缓，三日等候期后财政部依法尝试',
    '；10日未决定自动暂缓',
    '；条件恢复且冷却7日后可复工，也可暂缓或撤项释放剩余预留',
    '可观察、协调或通过原欠薪通道补薪。',
    '；可向本区运营账户一次拨款15，拨后可用国库资金至少保留20'
  }
  for _,text in ipairs(removals) do
    local first,last=string.find(out.summary or '',text,1,true)
    if first then out.summary=out.summary:sub(1,first-1)..out.summary:sub(last+1) end
  end
  out.choices=nil; out.candidates=nil; out.action_items=nil
  if out.evidence then out.evidence.leader_wait_days=nil end
  return out
end
local function array(t)
  if #t==0 then setmetatable(t,{__index={__is_array=true}}) end
  return t
end
local function state(w)
  w.national_briefing=w.national_briefing or {enabled=true,disabled_families={},seen={},accepted={},recipients={},last_incident={},cooldown_ticks=30}
  local s=w.national_briefing
  s.admitted=s.admitted or {}; s.public_rows=s.public_rows or {}
  return s
end
-- Organization jurisdiction is authoritative; row actor/region/wakes grant nothing.
function M.in_scope(w,e,viewer)
  if viewer=='player_leader' then return true end
  if not (w.agents or {})[viewer] then return false end
  local p=Authority.get_visibility_profile(w,viewer)
  if p.macro_clearance=='central' then return true end
  for _,rid in ipairs(p.regions or {}) do
    for _,affected in ipairs(e.affected_regions or {}) do if rid==affected then return true end end
  end
  return false
end
function M.wakes(w,e,ids)
  local out,seen={},{}
  for _,id in ipairs(ids or {}) do
    if not seen[id] and M.in_scope(w,e,id) then out[#out+1]=id; seen[id]=true end
  end
  return out
end
local governance={monthly_report=true,annual_budget=true,decree_activated=true,decree_effective=true,decree_expired=true}
function M.governance(w,e)
  if not governance[e.type or e.kind] or e.family or e.cursor then return false end
  if e.decree_id then
    local d=w.decrees.by_id[e.decree_id]
    return d and d.version>0
  end
  return e.type=='monthly_report' or e.type=='annual_budget'
end
-- Proof is created only by the runtime's source-bound emitter, never by row labels.
function M.register(w,e,wake_ids,token)
  local s=state(w)
  if not Evidence.is_public(e.family) then s.recipients[e.id]=copy(wake_ids or {}); return end
  local proof=token and Evidence.consume(token,w,e)
  if not proof or w.paused or not s.enabled or s.disabled_families[e.family] then return end
  local key=e.family..'\0'..e.incident_id
  local seen=s.seen[key] or {}
  s.public_rows[e.id]=key
  if seen[proof.stage] then return end
  seen[proof.stage]=true; s.seen[key]=seen
  local out={}
  for _,k in ipairs({'id','cursor','type','kind','family','title','incident_id','tick','date','summary',
    'audience','affected_regions','scope','region_id'}) do out[k]=copy(e[k]) end
  out.status=proof.status; out.severity=proof.severity
  out.evidence=copy(proof.evidence); out.assessment=proof.assessment
  if e.cause_event_id and s.accepted[e.cause_event_id]
    and s.accepted[e.cause_event_id].incident_id==e.incident_id then out.cause_event_id=e.cause_event_id end
  if e.ledger_id then
    for _,r in ipairs(w.ledger.entries) do
      if r.id==e.ledger_id and r.status=='COMMITTED' and r.visibility=='public' then out.ledger_id=r.id; break end
    end
  end
  s.accepted[e.id]=informational(out)
  s.admitted[e.incident_id]=s.admitted[e.incident_id] or {}
  s.admitted[e.incident_id][e.family]=true
end
function M.project(w,e,viewer)
  local s=state(w)
  if Evidence.is_public(e.family) or s.public_rows[e.id] or s.accepted[e.id] then
    local public=s.accepted[e.id]
    if public and s.enabled and not s.disabled_families[public.family] and M.in_scope(w,public,viewer) then
      return informational(public)
    end
    return nil
  end
  if viewer=='player_leader' then
    if M.governance(w,e) then return copy(e) end
    return s.enabled and not s.disabled_families[e.family] and copy(s.accepted[e.id]) or nil
  end
  if not w.agents[viewer] then return nil end
  local p=Authority.get_visibility_profile(w,viewer)
  local party=e.actor==viewer or e.target==viewer or e.from==viewer or e.to==viewer
  for _,id in ipairs(s.recipients[e.id] or {}) do if id==viewer then party=true end end
  if e.visibility=='private' and not party then return nil end
  if e.family=='warehouse_reporting' and not party then return nil end
  if party then return copy(e) end
  if e.ledger_id then
    for _,receipt in ipairs(w.ledger.entries) do
      if receipt.id==e.ledger_id and receipt.visibility=='private' then return nil end
    end
  end
  if M.governance(w,e) then
    if not e.decree_id or require('world.reports').decree_visible(w,w.decrees.by_id[e.decree_id],viewer) then return copy(e) end
  end
  for _,rid in ipairs(p.regions) do
    if e.region==rid or e.region=='all' then return copy(e) end
    for _,affected in ipairs(e.affected_regions or {}) do if rid==affected then return copy(e) end end
  end
  return nil
end
function M.filter(w,events,viewer)
  local out={}
  for _,e in ipairs(events) do local row=M.project(w,e,viewer); if row then out[#out+1]=row end end
  return array(out)
end
function M.report(w)
  local news=M.filter(w,w.world_events.feed,'player_leader')
  local recent={}; for i=math.max(1,#news-49),#news do recent[#recent+1]=news[i] end
  local calendar={}
  for i=#w.events,1,-1 do local e=w.events[i]
    if (e.type=='monthly_report' or e.type=='annual_budget') and not e.family then
      table.insert(calendar,1,copy(e)); if #calendar>=26 then break end
    end
  end
  return {news=array(recent),governance_calendar=array(calendar),action_items=array({}),tick=w.tick,
    decision_runtime_available=false,
    evidence_note='observed 为已核验的当期地区聚合；expected 为有据预期，不代表效果已经实现。'}
end
function M.validate_command(c)
  return false -- Retired player event protocol; ordinary governance is separate.
end
return M
