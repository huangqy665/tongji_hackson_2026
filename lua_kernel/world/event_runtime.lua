-- Connect the finite event families to the existing day, candidate and report APIs.
local order = {'seasons','occurrences','health','pressures','disclosure'}
local modules = {
  seasons=require('world.seasons'), occurrences=require('world.occurrences'),
  health=require('world.community'), pressures=require('world.pressures'), disclosure=require('world.disclosure')
}
local national={'national_rail','national_strike','national_food','national_fiscal'}
for _,name in ipairs(national) do
  modules[name]=require('world.'..name)
end
local copy=require('governance.validation').copy
local function trusted(w,name,emit)
  return function(row,ids)
    local proof=require('world.national_evidence').verify(w,name,row)
    local e=emit(row,ids)
    if e and proof then require('world.national_briefing').register(w,e,ids,proof) end
    return e
  end
end
local function owner(w,id)
  for _,name in ipairs(national) do
    local s=w[name]
    if modules[name] and s and ((s.case and s.case.id==id) or (s.cases and s.cases[id])) then return name end
    if name=='national_fiscal' and s then for _,c in ipairs(s.cases or {}) do if c.case_id==id then return name end end end
  end
end
local function execute(w,name,cmd,actor,emit,candidate)
  local s=w.world_events
  s.national_requests=s.national_requests or {}
  local old=s.national_requests[cmd.request_id]
  if old then
    if old.module~=name or old.actor~=actor or old.case_id~=cmd.case_id or old.choice_id~=cmd.choice_id then
      return {ok=false,reason='request_id_conflict'}
    end
    local r=copy(old.result); r.idempotent_hit=true; return r
  end
  if owner(w,cmd.case_id)~=name then return {ok=false,reason='unknown_national_case'} end
  if (s.player_orders or {})[cmd.request_id] then return {ok=false,reason='request_id_conflict'} end
  local mod=modules[name]
  local result
  if candidate then
    -- actions.describe adds presentation fields after fixed candidates are built.
    local fixed={candidate_id=candidate.candidate_id,action_type=candidate.action_type,label=candidate.label,params=copy(candidate.params)}
    result=mod.act(w,cmd.request_id,actor,fixed,trusted(w,name,emit))
  else result=mod.command(w,cmd,trusted(w,name,emit)) end
  result=result or {ok=false,reason='unknown_national_case'}
  if result.ok then s.national_requests[cmd.request_id]={module=name,actor=actor,case_id=cmd.case_id,
    choice_id=cmd.choice_id,result=copy(result)} end
  return result
end
local M = {}
function M.init(w) for _,name in ipairs(order) do modules[name].init(w) end; for _,name in ipairs(national) do if modules[name] then modules[name].init(w) end end end
local before_calendar={'seasons','occurrences','health','disclosure'}
function M.step(w, emit, phase)
  if w.paused then return end
  if phase=='payroll' then modules.pressures.step(w,emit); for _,name in ipairs(national) do if modules[name] then modules[name].step(w,trusted(w,name,emit)) end end; return end
  for _,name in ipairs(before_calendar) do modules[name].step(w,emit) end
end
function M.candidates(w, actor, list)
  for _,name in ipairs(order) do modules[name].candidates(w,actor,list) end
  for _,name in ipairs(national) do if modules[name] then modules[name].candidates(w,actor,list) end end
end
function M.act(w,request,actor,candidate,emit)
  local key=candidate.params.world_event_module
  local mod=(key=='community') and modules.health or modules[key]
  if not mod then return {ok=false,reason='unknown_world_event_action'} end
  if type(request)~='string' or #request==0 or #request>128 or request:find('%c') or request:sub(1,4)=='evt:' then
    return {ok=false,reason='invalid_event_request_id'}
  end
  if key:match('^national_') then
    return execute(w,key,{case_id=candidate.params.case_id,choice_id=candidate.params.choice_id,request_id=request},
      type(actor)=='table' and actor.id or actor,emit,candidate)
  end
  if w.world_events.national_requests and w.world_events.national_requests[request] then return {ok=false,reason='request_id_conflict'} end
  return mod.act(w,request,actor,candidate,emit)
end
function M.views(w,actor)
  local out={}
  for _,name in ipairs(order) do local mod=modules[name]; if mod.view then out[name=='health' and 'community' or name]=mod.view(w,actor) end end
  return out
end
function M.player(w) return modules.disclosure.view(w,'player_leader') end
function M.command(w,cmd,emit)
  if (w.world_events.national_requests or {})[cmd.request_id] then return {ok=false,reason='request_id_conflict'} end
  return modules.disclosure.command(w,cmd,emit)
end
function M.factor(w,facility)
  return modules.seasons.factor(w,facility)*modules.occurrences.factor(w,facility)*modules.health.factor(w,facility)*modules.national_strike.factor(w,facility)
end
function M.demand(w,region)
  return modules.seasons.demand(w,region)*(modules.health.demand and modules.health.demand(w,region) or 1)
end
function M.national_command(w,cmd,emit)
  if not require('world.national_briefing').validate_command(cmd) then return {ok=false,reason='invalid_national_command'} end
  local old=(w.world_events.national_requests or {})[cmd.request_id]
  local name=old and old.module or owner(w,cmd.case_id)
  if not name then return {ok=false,reason='unknown_national_case'} end
  return execute(w,name,cmd,'player_leader',emit)
end
function M.national_views(w)
  local items={}
  for _,name in ipairs(national) do
    local mod=modules[name]
    if mod and mod.view then
      local v=mod.view(w,'player_leader') or {}; local choices={}
      for _,c in ipairs(v.candidates or {}) do choices[#choices+1]={case_id=c.params.case_id,choice_id=c.params.choice_id,label=c.label} end
      for _,c in ipairs(v.cases or {}) do
        for _,ch in ipairs(c.choices or {}) do if ch.enabled~=false then choices[#choices+1]={case_id=c.case_id,choice_id=ch.choice_id or (ch.params or {}).choice_id,label=ch.label} end end
      end
      if name=='national_food' then
        local ids={}; for id in pairs(w.national_food.cases) do ids[#ids+1]=id end; table.sort(ids)
        for _,id in ipairs(ids) do
          local c=w.national_food.cases[id]
          if c.family=='national_food_crisis' and c.status=='OPEN' and not c.decided then
            choices[#choices+1]={case_id=id,choice_id='defer',label='暂缓本次粮食赈济'}
          end
        end
      end
      local grouped={}
      for _,ch in ipairs(choices) do
        -- Ask the actual command validator on an isolated copy: permissions,
        -- deadlines, reservations and decree constraints cannot drift from act.
        local probe=copy(w); local req='national_view_probe'
        while probe.ledger.by_request_id[req] or (probe.world_events.national_requests or {})[req] or ((probe[name] or {}).requests or {})[req] do req=req..'x' end
        local r=mod.command(probe,{type='national_event_decision',case_id=ch.case_id,choice_id=ch.choice_id,request_id=req},function() end)
        if r and r.ok then
          local item=grouped[ch.case_id]
          if not item then item={case_id=ch.case_id,choices={}}; grouped[ch.case_id]=item; items[#items+1]=item end
          item.choices[#item.choices+1]={choice_id=ch.choice_id,label=ch.label}
        end
      end
    end
  end
  return {action_items=items}
end
return M
