-- governance/decree.lua
-- 自然语言政令生命周期管理（DRAFT -> PENDING_CONFIRM -> ACTIVE -> EXPIRED / REPEALED）
-- 负责向 Jev 暴露已注册实体/目标/约束词典，并在玩家确认后激活新版本政令

local M = {}

function M.new_store()
  return {
    seq = 0,
    version = 0,
    list = {},    -- 有序数组，保证确定性遍历
    by_id = {}
  }
end

-- 输出已注册实体与规则词典（供外部 Jev 解释自然语言时映射到合法白名单）
function M.get_registered_dictionary(world)
  local agent_ids = {}
  for _, id in ipairs(world.agent_order) do
    local a = world.agents[id]
    agent_ids[#agent_ids + 1] = {
      id = a.id,
      name = a.name,
      system_group = a.system_group,
      active = a.active
    }
  end

  local region_ids = {}
  for _, rid in ipairs(world.region_order) do
    local r = world.regions[rid]
    region_ids[#region_ids + 1] = { id = r.id, name = r.name }
  end

  return {
    regions = region_ids,
    agents = agent_ids,
    resources = { "money", "survival_goods", "production_goods" },
    goal_types = { "boost_industrial_output", "ensure_food_supply", "stabilize_finance", "raise_employment" },
    hard_constraint_types = { "max_tax_rate", "max_fiscal_spend", "min_food_budget", "forbid_action" },
    soft_priority_types = { "industrial_priority", "food_security_priority", "fiscal_discipline", "social_stability" },
    action_types = { "produce_invest", "resource_transfer", "budget_allocation", "contract_org", "admin_execution", "info_report" }
  }
end

-- 01 原文输入 -> 创建政令草案并附带已注册词典供 Jev 解释
function M.submit_decree(world, raw_text, issuer)
  if type(raw_text) ~= "string" or raw_text:match("^%s*$") then
    return {
      status = "unsupported",
      reason = "empty_decree_text"
    }
  end

  local store = world.decrees
  store.seq = store.seq + 1
  local decree_id = string.format("decree_%03d", store.seq)

  local draft = {
    id = decree_id,
    version = 0,
    raw_text = raw_text,
    issuer = issuer or "player_leader",
    status = "PENDING_CONFIRM",
    scope = { regions = {}, agents = {} },
    authorization = { issuer = issuer or "player_leader" },
    goals = {},
    hard_constraints = {},
    soft_priorities = {},
    effective_tick = world.tick,
    expiry_tick = nil,
    replaces_decree_id = nil
  }

  store.list[#store.list + 1] = draft
  store.by_id[decree_id] = draft

  return {
    status = "pending_interpretation",
    decree = draft,
    registered_dictionary = M.get_registered_dictionary(world)
  }
end

-- 04-06 玩家确认解释 -> 校验硬约束结构与范围 -> 正式发布并递增全局政令版本
function M.confirm_decree(world, decree_id, interp)
  local store = world.decrees
  local decree = store.by_id[decree_id]
  if not decree then
    return { ok = false, reason = "unknown_decree:" .. tostring(decree_id) }
  end
  if decree.status ~= "PENDING_CONFIRM" and decree.status ~= "DRAFT" then
    return { ok = false, reason = "decree_not_confirmable:" .. tostring(decree.status) }
  end
  if type(interp) ~= "table" then
    return { ok = false, reason = "invalid_interpretation_payload" }
  end

  -- 校验硬约束类型是否全部在白名单内
  local allowed_hc = {
    max_tax_rate = true,
    max_fiscal_spend = true,
    min_food_budget = true,
    forbid_action = true
  }
  for _, hc in ipairs(interp.hard_constraints or {}) do
    if not allowed_hc[hc.type] then
      return { ok = false, reason = "unsupported_hard_constraint:" .. tostring(hc.type) }
    end
  end

  store.version = store.version + 1
  decree.version = store.version
  decree.status = "ACTIVE"
  decree.scope = interp.scope or decree.scope
  decree.goals = interp.goals or {}
  decree.hard_constraints = interp.hard_constraints or {}
  decree.soft_priorities = interp.soft_priorities or {}
  decree.effective_tick = interp.effective_tick or world.tick
  if interp.duration_ticks then
    decree.expiry_tick = decree.effective_tick + interp.duration_ticks
  else
    decree.expiry_tick = interp.expiry_tick
  end
  for _, agent_id in ipairs({ "central_general_office", "central_finance_comm", "ministry_industry", "ministry_agriculture" }) do
    world.pending_wakeups[agent_id] = true
  end
  decree.replaces_decree_id = interp.replaces_decree_id

  if decree.replaces_decree_id and store.by_id[decree.replaces_decree_id] then
    store.by_id[decree.replaces_decree_id].status = "REPEALED"
  end

  -- 登记政令发布事件，供定向通知与唤醒中央办公厅/财经委/财政部等
  world.events[#world.events + 1] = {
    id = string.format("evt_%03d_%03d", world.tick, #world.events + 1),
    tick = world.tick,
    type = "decree_activated",
    decree_id = decree.id,
    decree_version = decree.version,
    summary = "政令正式生效：" .. decree.raw_text
  }

  return {
    ok = true,
    decree_id = decree.id,
    decree_version = decree.version,
    effective_tick = decree.effective_tick,
    expiry_tick = decree.expiry_tick
  }
end

-- 检查并过期到期政令
function M.expire_decrees(world)
  local expired = {}
  for _, decree in ipairs(world.decrees.list) do
    if decree.status == "ACTIVE" and decree.expiry_tick and world.tick > decree.expiry_tick then
      decree.status = "EXPIRED"
      expired[#expired + 1] = decree.id
      world.events[#world.events + 1] = {
        id = string.format("evt_%03d_%03d", world.tick, #world.events + 1),
        tick = world.tick,
        type = "decree_expired",
        decree_id = decree.id,
        summary = "政令到期：" .. decree.raw_text
      }
    end
  end
  return expired
end

function M.get_active_decrees(world)
  local res = {}
  for _, decree in ipairs(world.decrees.list) do
    if decree.status == "ACTIVE" and world.tick >= decree.effective_tick
      and (not decree.expiry_tick or world.tick <= decree.expiry_tick) then
      res[#res + 1] = {
        id = decree.id,
        version = decree.version,
        raw_text = decree.raw_text,
        goals = decree.goals,
        hard_constraints = decree.hard_constraints,
        soft_priorities = decree.soft_priorities,
        effective_tick = decree.effective_tick,
        expiry_tick = decree.expiry_tick
      }
    end
  end
  return res
end

return M
