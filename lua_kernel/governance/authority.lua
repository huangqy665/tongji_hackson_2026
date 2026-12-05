-- governance/authority.lua
-- “人物(Person) - 职务(Office) - 组织(Organization)”三分离模型 + 带类型有向权限图(AuthorityEdge)
-- 负责权限边检索、主体管辖域查询、以及政令硬约束校验

local M = {}

function M.new_registry()
  return {
    persons = {},       -- id -> { id, name, capability, memory_id }
    offices = {},       -- id -> { id, title, org_id, responsibilities, permissions }
    organizations = {}, -- id -> { id, name, system_group, jurisdiction_regions, clearance_level }
    edges = {}          -- 有序数组 AuthorityEdge: { id, from_id, to_id, relation_type, scope, expires_tick, basis }
  }
end

function M.register_person(reg, person)
  reg.persons[person.id] = person
end

function M.register_office(reg, office)
  reg.offices[office.id] = office
end

function M.register_organization(reg, org)
  reg.organizations[org.id] = org
end

function M.add_edge(reg, edge)
  reg.edges[#reg.edges + 1] = {
    id = edge.id,
    from_id = edge.from_id,
    to_id = edge.to_id,
    relation_type = edge.relation_type, -- political_leadership / administrative / approval / funding / supervision / reporting / contract
    scope = edge.scope or {},           -- 允许的动作类型或事项数组
    expires_tick = edge.expires_tick,   -- nil 表示长期有效
    basis = edge.basis or "constitution"
  }
end

-- 检索有效权限边（严格 ipairs 确定性顺序）
function M.find_edges(reg, from_id, to_id, relation_type, current_tick)
  local matched = {}
  for _, edge in ipairs(reg.edges) do
    local ok_from = (from_id == nil) or (edge.from_id == from_id)
    local ok_to = (to_id == nil) or (edge.to_id == to_id)
    local ok_rel = (relation_type == nil) or (edge.relation_type == relation_type)
    local ok_time = (edge.expires_tick == nil) or (current_tick == nil) or (current_tick <= edge.expires_tick)
    if ok_from and ok_to and ok_rel and ok_time then
      matched[#matched + 1] = edge
    end
  end
  return matched
end

-- 检查主体是否具备某项动作权限（基于配置化的职务权限 + 权限边）
function M.check_permission(world, actor_id, action_type, target_id)
  if actor_id == "player_leader" then
    return true, "supreme_authority"
  end

  local agent = world.agents[actor_id]
  if not agent then
    return false, "unknown_actor:" .. tostring(actor_id)
  end

  -- 1. 检查主体自身职务授权
  local has_office_perm = false
  for _, office_id in ipairs(agent.offices or {}) do
    local office = world.authority.offices[office_id]
    if office then
      for _, perm in ipairs(office.permissions or {}) do
        if perm == action_type or perm == "*" then
          has_office_perm = true
          break
        end
      end
    end
    if has_office_perm then break end
  end

  if not has_office_perm then
    return false, "missing_office_permission:" .. tostring(action_type)
  end

  -- 2. 若涉及跨主体目标操作，校验有向权限边
  if target_id and target_id ~= actor_id and target_id ~= "world" then
    local edges = M.find_edges(world.authority, actor_id, target_id, nil, world.tick)
    for _, edge in ipairs(edges) do
      for _, allowed in ipairs(edge.scope) do
        if allowed == action_type or allowed == "*" then
          return true, edge.id
        end
      end
    end
    -- 允许面向自身所在组织/管辖区的常规执行
    local org = world.authority.organizations[agent.organization]
    if org and org.jurisdiction_regions then
      for _, r in ipairs(org.jurisdiction_regions) do
        if r == target_id then
          return true, "jurisdiction:" .. org.id
        end
      end
    end
    return false, "no_authority_edge:" .. tostring(actor_id) .. "->" .. tostring(target_id)
  end

  return true, "office_self_scope"
end

-- 校验动作/候选计划是否违反当前生效政令的硬约束
local function scope_matches(world, scope, action)
  scope = scope or {}
  if #(scope.agents or {}) == 0 and #(scope.regions or {}) == 0 then return true end
  local parties, regions = {}, {}
  local function party(id)
    if not id then return end
    parties[id] = true
    local agent = world.agents[id]
    if agent and #agent.jurisdiction == 1 then regions[agent.jurisdiction[1]] = true end
    if world.regions[id] then regions[id] = true end
  end
  party(action.actor_id)
  party(action.target_id)
  for id, amount in pairs(action.allocations or {}) do if amount > 0 then party(id) end end
  for _, key in ipairs({ "region_id", "region", "home_region", "sector" }) do
    if action[key] then regions[action[key]] = true end
  end
  local facility = world.facilities[action.facility_id or action.target_facility]
  if facility then regions[facility.region_id] = true end
  for _, id in ipairs(scope.agents or {}) do if parties[id] then return true end end
  for _, id in ipairs(scope.regions or {}) do if regions[id] then return true end end
  return false
end

function M.decree_applies(world, decree, action_payload)
  return decree.status == "ACTIVE" and world.tick >= decree.effective_tick
    and (not decree.expiry_tick or world.tick <= decree.expiry_tick) and scope_matches(world, decree.scope, action_payload)
end

function M.check_hard_constraints(world, action_payload)
  for _, decree in ipairs(world.decrees.list) do
    if M.decree_applies(world, decree, action_payload) then
      for _, hc in ipairs(decree.hard_constraints or {}) do
        -- 约束 1：禁止提高税率
        if hc.type == "max_tax_rate" and action_payload.tax_rate_delta and action_payload.tax_rate_delta > 0 then
          local new_rate = world.macro.tax_rate + action_payload.tax_rate_delta
          if new_rate > hc.limit then
            return false, string.format("violates_decree_%s:v%d:tax_rate_exceeds_%.2f", decree.id, decree.version, hc.limit)
          end
        end
        -- 约束 2：财政支出上限
        if hc.type == "max_fiscal_spend" and action_payload.fiscal_spend and action_payload.fiscal_spend > hc.limit then
          return false, string.format("violates_decree_%s:v%d:fiscal_spend_exceeds_%.2f", decree.id, decree.version, hc.limit)
        end
        -- 约束 3：保障粮食最低拨款/最低供给底线
        if hc.type == "min_food_budget" and action_payload.allocations then
          local agri_alloc = action_payload.allocations.ministry_agriculture or 0
          if agri_alloc < hc.limit then
            return false, string.format("violates_decree_%s:v%d:food_budget_below_%.2f", decree.id, decree.version, hc.limit)
          end
        end
        -- 约束 4：禁止特定动作类型
        if hc.type == "forbid_action" and action_payload.action_type == hc.action_type then
          return false, string.format("violates_decree_%s:v%d:action_forbidden_%s", decree.id, decree.version, hc.action_type)
        end
      end
    end
  end
  return true, "ok"
end

-- 获取主体可见的账户 ID、区域 ID 和宏观密级（供 build_agent_view 严格裁剪）
function M.get_visibility_profile(world, agent_id)
  local agent = world.agents[agent_id]
  if not agent then
    return { accounts = {}, regions = {}, macro_clearance = "none" }
  end

  local org = world.authority.organizations[agent.organization]
  local clearance = (org and org.clearance_level) or "local"
  local regions = {}
  local region_seen = {}
  if org and org.jurisdiction_regions then
    for _, r in ipairs(org.jurisdiction_regions) do
      if not region_seen[r] then
        region_seen[r] = true
        regions[#regions + 1] = r
      end
    end
  end

  local accounts = { agent_id }
  local acc_seen = { [agent_id] = true }

  -- 中央/财政/监督类有权查看被授权监管对象的账户
  local edges = M.find_edges(world.authority, agent_id, nil, nil, world.tick)
  for _, edge in ipairs(edges) do
    if edge.relation_type == "funding" or edge.relation_type == "supervision" or edge.relation_type == "approval" then
      if not acc_seen[edge.to_id] and world.accounts[edge.to_id] then
        acc_seen[edge.to_id] = true
        accounts[#accounts + 1] = edge.to_id
      end
    end
  end

  -- 财政部与中央财经委可见国库账户
  if (agent_id == "ministry_finance" or agent_id == "central_finance_comm") and world.accounts["national_treasury"] then
    if not acc_seen["national_treasury"] then
      acc_seen["national_treasury"] = true
      accounts[#accounts + 1] = "national_treasury"
    end
  end

  return {
    accounts = accounts,
    regions = regions,
    macro_clearance = clearance
  }
end

return M
