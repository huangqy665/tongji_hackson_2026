-- ledger/contracts.lua
-- 跨主体提案状态机：PENDING -> COUNTERED（最多还价 1 次）-> APPROVED / ESCALATED_CENTRAL -> RESOLVED / REJECTED

local M = {}

function M.new_store()
  return {
    prop_seq = 0,
    proposals = {},   -- 有序提案数组
    prop_by_id = {},
    contracts = {}    -- 有序生效协议数组
  }
end

-- 提交预算/项目提案
function M.submit_proposal(world, opts)
  local store = world.contracts
  store.prop_seq = store.prop_seq + 1
  local pid = string.format("prop_%04d_%03d", world.tick, store.prop_seq)
  local prop = {
    id = pid,
    sender = opts.sender,
    receiver = opts.receiver,
    type = opts.type or "budget_request",
    decree_id = opts.decree_id,
    payload = opts.payload or {},
    status = "PENDING", -- PENDING / COUNTERED / ESCALATED_CENTRAL / APPROVED / RESOLVED / REJECTED / EXPIRED
    counter_count = 0,
    counter_history = {},
    arbiter_id = nil,
    approved_amount = nil,
    created_tick = world.tick,
    expiry_tick = opts.expiry_tick or (world.tick + 30)
  }
  store.proposals[#store.proposals + 1] = prop
  store.prop_by_id[pid] = prop
  return prop
end

-- 检索待处理提案（包含 PENDING 与 COUNTERED）
function M.expire_proposals(world)
  for _, prop in ipairs(world.contracts.proposals) do
    if world.tick > prop.expiry_tick and (prop.status == "PENDING" or prop.status == "COUNTERED" or prop.status == "ESCALATED_CENTRAL") then
      prop.status = "EXPIRED"
    end
  end
end

function M.get_pending_proposals(world, receiver_id, prop_type)
  M.expire_proposals(world)
  local res = {}
  for _, prop in ipairs(world.contracts.proposals) do
    local is_open = (prop.status == "PENDING" or prop.status == "COUNTERED")
    if is_open
      and (receiver_id == nil or prop.receiver == receiver_id)
      and (prop_type == nil or prop.type == prop_type) then
      res[#res + 1] = prop
    end
  end
  return res
end

function M.mark_proposal(world, prop_id, status, approved_amount)
  local prop = world.contracts.prop_by_id[prop_id]
  if not prop then return false end
  prop.status = status
  if approved_amount ~= nil then
    prop.approved_amount = approved_amount
  end
  return true
end

-- 提案还价（原型最多允许 1 次还价；第 2 次协商不一致自动升级至 ESCALATED_CENTRAL 提交中央裁决）
function M.apply_counter(world, prop_id, actor_id, new_amount)
  local prop = world.contracts.prop_by_id[prop_id]
  if not prop then
    return { ok = false, reason = "unknown_proposal:" .. tostring(prop_id) }
  end
  if prop.status ~= "PENDING" and prop.status ~= "COUNTERED" then
    return { ok = false, reason = "proposal_not_negotiable:" .. tostring(prop.status) }
  end
  if prop.counter_count >= 1 then
    -- 超过 1 次还价，按方案约定升级至中央裁决
    prop.status = "ESCALATED_CENTRAL"
    prop.counter_history[#prop.counter_history + 1] = {
      tick = world.tick,
      actor = actor_id,
      proposed_amount = new_amount,
      result = "escalated_to_central"
    }
    return {
      ok = true,
      escalated = true,
      status = prop.status,
      proposal = prop,
      reason = "max_counter_reached_escalated_central"
    }
  end

  prop.counter_count = prop.counter_count + 1
  prop.status = "COUNTERED"
  prop.payload.counter_amount = new_amount
  prop.counter_history[#prop.counter_history + 1] = {
    tick = world.tick,
    actor = actor_id,
    proposed_amount = new_amount,
    result = "countered"
  }
  return {
    ok = true,
    escalated = false,
    status = prop.status,
    proposal = prop
  }
end

-- 中央裁决升级后的提案
function M.apply_arbitration(world, prop_id, arbiter_id, approved_amount)
  local prop = world.contracts.prop_by_id[prop_id]
  if not prop then
    return { ok = false, reason = "unknown_proposal:" .. tostring(prop_id) }
  end
  if prop.status ~= "ESCALATED_CENTRAL" and prop.status ~= "COUNTERED" and prop.status ~= "PENDING" then
    return { ok = false, reason = "proposal_not_arbitratable:" .. tostring(prop.status) }
  end
  prop.status = "RESOLVED"
  prop.arbiter_id = arbiter_id
  prop.approved_amount = approved_amount
  prop.payload.amount = approved_amount
  return { ok = true, proposal = prop }
end

function M.add_contract(world, contract)
  world.contracts.contracts[#world.contracts.contracts + 1] = contract
  return contract
end

return M
