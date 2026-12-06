local M = {}
function M.copy(v)
  if type(v) ~= 'table' then return v end
  local out = {}; for k,x in pairs(v) do out[k] = M.copy(x) end; return out
end
function M.number(v) return type(v)=='number' and v==v and v>=0 and v<math.huge end
function M.day(v) return M.number(v) and v==math.floor(v) end
function M.array(v)
  if type(v)~='table' then return false end
  local n=0; for k in pairs(v) do if type(k)~='number' or k<1 or k%1~=0 then return false end; n=n+1 end
  return n==#v
end
function M.keys(v, allowed)
  if type(v)~='table' then return false end
  for k in pairs(v) do if not allowed[k] then return false end end; return true
end
function M.set(a) local s={}; for _,v in ipairs(a) do s[v]=true end; return s end
function M.interpretation(world, p, dict)
  if not M.keys(p, M.set({'scope','authorization','goals','hard_constraints','soft_priorities','effective_tick','expiry_tick','duration_ticks','replaces_decree_id','kind','amends_decree_id','repeals_decree_id'})) then return false,'unsupported_interpretation_field' end
  if p.kind and not M.set({'law','decree','preference'})[p.kind] then return false,'unsupported_kind' end
  local scope=p.scope or {}
  if not M.keys(scope,{agents=true,regions=true}) then return false,'unsupported_scope' end
  for _,k in ipairs({'agents','regions'}) do
    if scope[k]~=nil then
      if not M.array(scope[k]) then return false,'invalid_scope_'..k end
      for _,id in ipairs(scope[k]) do if type(id)~='string' or not world[k][id] then return false,'unknown_scope_'..k end end
    end
  end
  if p.goals~=nil then
    if not M.array(p.goals) then return false,'invalid_goals' end
    local allowed=M.set(dict.goal_types)
    for _,g in ipairs(p.goals) do if type(g)~='string' or not allowed[g] then return false,'unsupported_goal' end end
  end
  if p.hard_constraints~=nil then
    if not M.array(p.hard_constraints) then return false,'invalid_hard_constraints' end
    for _,h in ipairs(p.hard_constraints) do
      if not M.keys(h,{type=true,limit=true,action_type=true}) or not M.set(dict.hard_constraint_types)[h.type] then return false,'unsupported_hard_constraint' end
      if h.type=='forbid_action' then
        if not M.set(dict.action_types)[h.action_type] or h.limit~=nil then return false,'invalid_forbidden_action' end
      elseif not M.number(h.limit) or (h.type=='max_tax_rate' and h.limit>1) or h.action_type~=nil then return false,'invalid_constraint_limit' end
    end
  end
  if p.soft_priorities~=nil then
    if not M.keys(p.soft_priorities,M.set(dict.soft_priority_types)) then return false,'unsupported_soft_priority' end
    for _,v in pairs(p.soft_priorities) do if not M.number(v) or v>1 then return false,'invalid_priority_weight' end end
  end
  if p.kind=='preference' and (#(p.hard_constraints or {})>0 or p.authorization~=nil) then return false,'preference_cannot_grant_or_constrain' end
  if p.authorization~=nil then
    if not M.keys(p.authorization,{issuer=true,grants=true}) or (p.authorization.issuer and p.authorization.issuer~='player_leader') then return false,'invalid_authorization' end
    if p.authorization.grants~=nil then
      if not M.array(p.authorization.grants) then return false,'invalid_grants' end
      for _,g in ipairs(p.authorization.grants) do
        local ok,reason=require('governance.authority').validate_grant(world,g)
        if not ok then return false,reason end
      end
    end
  end
  return true
end
return M
