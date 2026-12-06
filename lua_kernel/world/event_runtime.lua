-- Connect the finite event families to the existing day, candidate and report APIs.
local order = {'seasons','occurrences','health','pressures','disclosure'}
local modules = {
  seasons=require('world.seasons'), occurrences=require('world.occurrences'),
  health=require('world.community'), pressures=require('world.pressures'), disclosure=require('world.disclosure')
}
local national={'national_rail','national_strike','national_food','regional_weather','national_fiscal'}
local public_modules={}
for _,name in ipairs(national) do
  public_modules[name]=true
  if name=='regional_weather' then
    local ok,mod=pcall(require,'world.'..name)
    if ok then modules[name]=mod
    elseif not tostring(mod):find("module 'world.regional_weather' not found",1,true) then error(mod) end
  else modules[name]=require('world.'..name) end
end
local copy=require('governance.validation').copy
local Evidence=require('world.national_evidence')
local function trusted(w,name,emit)
  return function(row,ids)
    if w.paused or type(row)~='table' then return end
    local prepared=Evidence.prepare(row)
    local proof=Evidence.verify(w,name,prepared,row)
    if not proof then return end
    local briefing=require('world.national_briefing')
    local wakes=briefing.wakes(w,prepared,ids)
    local e=emit(prepared,wakes)
    if e then briefing.register(w,e,wakes,proof) end
    return e
  end
end
local function owner(w,id)
  if type(id)~='string' or id=='' then return end
  local found
  for _,name in ipairs(national) do
    local mod=modules[name]
    if mod and ((mod.owns and mod.owns(w,id)) or Evidence.case(w,name,id)) then
      if found then return end
      found=name
    end
  end
  return found
end
local function execute(w,name,cmd,actor,emit,candidate)
  if w.paused then return {ok=false,reason='world_paused'} end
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
  if type(mod[candidate and 'act' or 'command'])~='function' then return {ok=false,reason='unknown_national_case'} end
  if (w.ledger.by_request_id or {})[cmd.request_id] then return {ok=false,reason='request_id_conflict'} end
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
function M.init(w) for _,name in ipairs(order) do modules[name].init(w) end; for _,name in ipairs(national) do if modules[name] and modules[name].init then modules[name].init(w) end end end
local before_calendar={'seasons','occurrences','health','disclosure'}
function M.step(w, emit, phase)
  if w.paused then return end
  if phase=='payroll' then
    modules.pressures.step(w,emit)
    for _,name in ipairs(national) do
      if modules[name] and modules[name].step then
        modules[name].step(w,trusted(w,name,emit))
      end
    end
    return
  end
  for _,name in ipairs(before_calendar) do modules[name].step(w,emit) end
end
function M.candidates(w, actor, list)
  if (type(actor)== 'table' and actor.id or actor)== 'player_leader' then return list end
  for _,name in ipairs(order) do modules[name].candidates(w,actor,list) end
  for _,name in ipairs(national) do if modules[name] and modules[name].candidates then modules[name].candidates(w,actor,list) end end
end
function M.act(w,request,actor,candidate,emit)
  if (type(actor)== 'table' and actor.id or actor)== 'player_leader' then return {ok=false,reason='event_is_informational'} end
  if type(candidate)~='table' or type(candidate.params)~='table' then return {ok=false,reason='invalid_fixed_candidate'} end
  local key=candidate.params.world_event_module
  local mod=(key=='community') and modules.health or modules[key]
  if not mod then return {ok=false,reason='unknown_world_event_action'} end
  if type(request)~='string' or #request==0 or #request>128 or request:find('%c') or request:sub(1,4)=='evt:' then
    return {ok=false,reason='invalid_event_request_id'}
  end
  if public_modules[key] then
    return execute(w,key,{case_id=candidate.params.case_id,choice_id=candidate.params.choice_id,request_id=request},
      type(actor)=='table' and actor.id or actor,emit,candidate)
  end
  if w.world_events.national_requests and w.world_events.national_requests[request] then return {ok=false,reason='request_id_conflict'} end
  if not mod.act then return {ok=false,reason='unknown_world_event_action'} end
  return mod.act(w,request,actor,candidate,emit)
end
function M.views(w,actor)
  local out={}
  for _,name in ipairs(order) do local mod=modules[name]; if mod.view then out[name=='health' and 'community' or name]=mod.view(w,actor) end end
  return out
end
function M.player(w) return modules.disclosure.view(w,'player_leader') end
function M.command(w,cmd,emit)
  if cmd.type=='national_event_decision' then return {ok=false,reason='event_is_informational'} end
  if (w.world_events.national_requests or {})[cmd.request_id] then return {ok=false,reason='request_id_conflict'} end
  return modules.disclosure.command(w,cmd,emit)
end
function M.factor(w,facility,record_shift)
  return modules.seasons.factor(w,facility,record_shift)*modules.occurrences.factor(w,facility)*modules.health.factor(w,facility)*modules.national_strike.factor(w,facility)
end
function M.demand(w,region)
  return modules.seasons.demand(w,region)*(modules.health.demand and modules.health.demand(w,region) or 1)
end
-- Retired player protocol: never replay commands or simulate choices.
function M.national_command(w,cmd,emit)
  return {ok=false,reason='event_is_informational'}
end
function M.national_views(w)
  return {action_items=setmetatable({},{__index={__is_array=true}}),decision_runtime_available=false}
end
return M
