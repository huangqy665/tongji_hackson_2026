-- Public national projection. Producers cannot grant visibility with a label.
local M = {}
local Authority = require('governance.authority')
local function copy(v)
  if type(v)~='table' then return v end
  local r={}; for k,x in pairs(v) do r[k]=copy(x) end; return r
end
local function array(t)
  if #t==0 then setmetatable(t,{__index={__is_array=true}}) end
  return t
end
local function state(w)
  w.national_briefing=w.national_briefing or {enabled=true,disabled_families={},seen={},accepted={},recipients={},last_incident={},cooldown_ticks=30}
  return w.national_briefing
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
function M.register(w,e,wake_ids,proof)
  local s=state(w); s.recipients[e.id]=copy(wake_ids or {})
  if w.paused or not s.enabled or s.disabled_families[e.family] or not proof then return end
  if not require('world.national_evidence').consume(proof,w,e) then return end
  local key=e.family..'\0'..e.incident_id
  local stage=proof.stage
  local seen=s.seen[key] or {}
  if seen[stage] then return end
  seen[stage]=true; s.seen[key]=seen
  local out={}
  for _,k in ipairs({'id','cursor','type','kind','family','incident_id','tick','date','summary','audience','affected_regions'}) do out[k]=copy(e[k]) end
  out.status=proof.status; out.severity=proof.severity
  out.evidence=copy(proof.evidence); out.assessment=proof.assessment
  if e.cause_event_id and s.accepted[e.cause_event_id] then out.cause_event_id=e.cause_event_id end
  if e.ledger_id then
    for _,r in ipairs(w.ledger.entries) do
      if r.id==e.ledger_id and r.status=='COMMITTED' and r.visibility=='public' then out.ledger_id=r.id; break end
    end
  end
  s.accepted[e.id]=out
end
function M.project(w,e,viewer)
  local s=state(w)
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
  local items={}; local runtime=require('world.event_runtime')
  -- Runtime owns fixed choices and legality. Only accepted incidents enter this view.
  if type(runtime.national_views)=='function' then
    local views=runtime.national_views(w) or {}
    for _,item in ipairs(views.action_items or {}) do
      local admitted=false
      for _,e in ipairs(news) do if e.incident_id==item.case_id then admitted=true end end
      if admitted and type(item.choices)=='table' then
        local choices={}
        for _,c in ipairs(item.choices) do
          if type(c.choice_id)=='string' and type(c.label)=='string' then choices[#choices+1]={choice_id=c.choice_id,label=c.label} end
        end
        items[#items+1]={case_id=item.case_id,choices=array(choices)}
      end
    end
  end
  local calendar={}
  for i=#w.events,1,-1 do local e=w.events[i]
    if (e.type=='monthly_report' or e.type=='annual_budget') and not e.family then
      table.insert(calendar,1,copy(e)); if #calendar>=26 then break end
    end
  end
  return {news=array(recent),governance_calendar=array(calendar),action_items=array(items),tick=w.tick,
    decision_runtime_available=type(runtime.national_command)=='function',
    evidence_note='observed 为已核验的当期地区聚合；expected 为有据预期，不代表效果已经实现。签报及付费核查仍走原有专门入口。'}
end
function M.validate_command(c)
  local allowed={type=true,case_id=true,choice_id=true,request_id=true}
  if type(c)~='table' or c.type~='national_event_decision' then return false end
  for k in pairs(c) do if not allowed[k] then return false end end
  for _,k in ipairs({'case_id','choice_id','request_id'}) do
    if type(c[k])~='string' or #c[k]<1 or #c[k]>128 or c[k]:find('%c') then return false end
  end
  return c.request_id:sub(1,4)~='evt:'
end
return M
