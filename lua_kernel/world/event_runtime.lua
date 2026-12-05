-- Connect the finite event families to the existing day, candidate and report APIs.
local order = {'seasons','occurrences','health','pressures','disclosure'}
local modules = {
  seasons=require('world.seasons'), occurrences=require('world.occurrences'),
  health=require('world.community'), pressures=require('world.pressures'), disclosure=require('world.disclosure')
}
local M = {}
function M.init(w) for _,name in ipairs(order) do modules[name].init(w) end end
local before_calendar={'seasons','occurrences','health','disclosure'}
function M.step(w, emit, phase)
  if w.paused then return end
  if phase=='payroll' then modules.pressures.step(w,emit); return end
  for _,name in ipairs(before_calendar) do modules[name].step(w,emit) end
end
function M.candidates(w, actor, list)
  for _,name in ipairs(order) do modules[name].candidates(w,actor,list) end
end
function M.act(w,request,actor,candidate,emit)
  local key=candidate.params.world_event_module
  local mod=(key=='community') and modules.health or modules[key]
  if not mod then return {ok=false,reason='unknown_world_event_action'} end
  if type(request)~='string' or #request==0 or #request>128 or request:find('%c') or request:sub(1,4)=='evt:' then
    return {ok=false,reason='invalid_event_request_id'}
  end
  return mod.act(w,request,actor,candidate,emit)
end
function M.views(w,actor)
  local out={}
  for _,name in ipairs(order) do local mod=modules[name]; if mod.view then out[name=='health' and 'community' or name]=mod.view(w,actor) end end
  return out
end
function M.player(w) return modules.disclosure.view(w,'player_leader') end
function M.command(w,cmd,emit) return modules.disclosure.command(w,cmd,emit) end
function M.factor(w,facility)
  return modules.seasons.factor(w,facility)*modules.occurrences.factor(w,facility)*modules.health.factor(w,facility)
end
function M.demand(w,region)
  return modules.seasons.demand(w,region)*(modules.health.demand and modules.health.demand(w,region) or 1)
end
return M
