-- main.lua
-- 国家治理模拟器 Lua 模拟内核（角色 A：即时固定时间步、日历事件、行为树与账本结算）
-- 暴露 6 个核心 JSON 接口 + 2 个提案协商/裁决接口，并内置 35 天无界面端到端自测

local JSON = require("lib.json")
local World = require("world.world")
local Economy = require("world.economy")
local Decree = require("governance.decree")
local DecisionTree = require("agents.decision_tree")
local Ledger = require("ledger.ledger")

local Kernel = {}
local W = World.new_world(20261205)

local function as_table(v)
  if type(v) == "string" then
    return JSON.decode(v)
  end
  return v
end

function Kernel.reset(seed)
  W = World.new_world(seed or 20261205)
  return JSON.encode({ ok = true, snapshot = World.build_snapshot(W) })
end

-- 接口 1：submit_decree(raw_text)
function Kernel.submit_decree(raw_text)
  return JSON.encode(Decree.submit_decree(W, raw_text, "player_leader"))
end

-- 接口 2：confirm_decree(decree_id, confirmed_interpretation)
function Kernel.confirm_decree(decree_id, confirmed_interpretation)
  local interp = as_table(confirmed_interpretation)
  if W.paused then
    W.ledger.player_queue[#W.ledger.player_queue + 1] = { type = "confirm_decree", decree_id = decree_id, interpretation = interp }
    return JSON.encode({ ok = true, queued = true, queue = "player_queue", decree_version = W.decrees.version })
  end
  local res = Decree.confirm_decree(W, decree_id, interp)
  if res.ok then
    Ledger.record_link(W, {
      from = "player_leader",
      to = "central_general_office",
      link_type = "decree",
      label = "政令 v" .. tostring(res.decree_version)
    })
  end
  return JSON.encode(res)
end

-- 接口 3：generate_candidates(agent_id)
function Kernel.generate_candidates(agent_id)
  return JSON.encode(DecisionTree.generate_candidates(W, agent_id, World.build_agent_view))
end

-- 接口 4：apply_decision(request_id, agent_id, candidate_id, version_guard)
function Kernel.apply_decision(request_id, agent_id, candidate_id, version_guard)
  local guard = as_table(version_guard)
  if W.paused then
    W.ledger.ai_queue[#W.ledger.ai_queue + 1] = {
      request_id = request_id,
      agent_id = agent_id,
      candidate_id = candidate_id,
      version_guard = guard
    }
    return JSON.encode({
      ok = true,
      queued = true,
      queue = "ai_queue",
      reason = "world_paused_queued_for_resume"
    })
  end
  local res = DecisionTree.execute_candidate(W, request_id, agent_id, candidate_id, guard)
  return JSON.encode(res)
end

-- 扩展接口：一次还价（超次自动升级中央裁决）
function Kernel.counter_proposal(request_id, actor_id, proposal_id, new_amount)
  return JSON.encode(DecisionTree.counter_proposal(W, request_id, actor_id, proposal_id, new_amount))
end

-- 扩展接口：中央裁决
function Kernel.arbitrate_proposal(request_id, arbiter_id, proposal_id, approved_amount)
  return JSON.encode(DecisionTree.arbitrate_proposal(W, request_id, arbiter_id, proposal_id, approved_amount))
end

local function run_player_cmd(cmd)
  if cmd.type == "confirm_decree" then
    return JSON.decode(Kernel.confirm_decree(cmd.decree_id, cmd.interpretation))
  elseif cmd.type == "submit_decree" then
    return Decree.submit_decree(W, cmd.raw_text, "player_leader")
  else
    return { ok = false, reason = "unknown_player_cmd:" .. tostring(cmd.type) }
  end
end

-- 接口 5a：enqueue_player_command(cmd)
function Kernel.enqueue_player_command(cmd)
  local parsed = as_table(cmd)
  if W.paused then
    W.ledger.player_queue[#W.ledger.player_queue + 1] = parsed
    return JSON.encode({
      ok = true,
      queued = true,
      queue = "player_queue",
      pending_count = #W.ledger.player_queue
    })
  end
  return JSON.encode(run_player_cmd(parsed))
end

-- 接口 5b：set_paused(bool) -> 暂停冻结；恢复瞬间严格“先玩家、后 AI”排空队列
function Kernel.set_paused(flag)
  local was_paused = W.paused
  W.paused = (flag == true)

  local drained = { player_results = {}, ai_results = {} }
  if was_paused and not W.paused then
    for _, cmd in ipairs(W.ledger.player_queue) do
      drained.player_results[#drained.player_results + 1] = run_player_cmd(cmd)
    end
    W.ledger.player_queue = {}

    for _, item in ipairs(W.ledger.ai_queue) do
      drained.ai_results[#drained.ai_results + 1] = DecisionTree.execute_candidate(
        W, item.request_id, item.agent_id, item.candidate_id, item.version_guard
      )
    end
    W.ledger.ai_queue = {}
  end

  return JSON.encode({
    ok = true,
    paused = W.paused,
    tick = W.tick,
    date = W.date,
    drained = drained
  })
end

-- 接口 6：step_tick() -> 推进 1 个游戏日（固定时间步）
function Kernel.step_tick()
  return JSON.encode(Economy.step_tick(W))
end

function Kernel.get_agent_view(agent_id, history_limit)
  return JSON.encode(World.build_agent_view(W, agent_id, history_limit), { indent = true })
end

function Kernel.get_snapshot()
  return JSON.encode(World.build_snapshot(W))
end

-- ============================================================================
-- 端到端无界面闭环自测（35 个游戏日，覆盖日历月报、跨天预留、还价裁决与全部 6 条红线）
-- ============================================================================
function Kernel.run_demo_test()
  local out = {}
  local function log(line) out[#out + 1] = line end

  Kernel.reset(20261205)
  log("=== [1] 玩家提交并确认 90 天期政令 ===")
  local sub = JSON.decode(Kernel.submit_decree("未来三个月优先发展工业，不得提高税率，同时保证粮食供应"))
  local conf = JSON.decode(Kernel.confirm_decree(sub.decree.id, {
    goals = { "boost_industrial_output", "ensure_food_supply" },
    hard_constraints = {
      { type = "max_tax_rate", limit = 0.15 },
      { type = "min_food_budget", limit = 35 }
    },
    soft_priorities = { industrial_priority = 0.85, food_security_priority = 0.75 },
    duration_ticks = 90
  }))
  log(string.format("政令生效: id=%s, version=%d, 有效期=Day %d..%d", conf.decree_id, conf.decree_version, conf.effective_tick, conf.expiry_tick))

  log("\n=== [2] 工信申请 60、农业申请 50，验证一次还价与中央裁决 ===")
  local ind_cands = JSON.decode(Kernel.generate_candidates("ministry_industry"))
  local ind_res = JSON.decode(Kernel.apply_decision("req_ind_001", "ministry_industry", ind_cands.candidates[1].candidate_id, ind_cands.version_guard))
  local agri_cands = JSON.decode(Kernel.generate_candidates("ministry_agriculture"))
  local agri_res = JSON.decode(Kernel.apply_decision("req_agri_001", "ministry_agriculture", agri_cands.candidates[1].candidate_id, agri_cands.version_guard))
  log("工信提案: " .. ind_res.proposal_id .. " | 农业提案: " .. agri_res.proposal_id)

  -- 额外演示一笔独立提案的一轮还价 -> 二次还价自动升级 -> 中央财经委裁决
  local neg_prop = JSON.decode(Kernel.apply_decision("req_ind_neg", "ministry_industry", ind_cands.candidates[2].candidate_id, ind_cands.version_guard))
  local c1 = JSON.decode(Kernel.counter_proposal("req_cnt_1", "ministry_finance", neg_prop.proposal_id, 30))
  local c2 = JSON.decode(Kernel.counter_proposal("req_cnt_2", "ministry_industry", neg_prop.proposal_id, 38))
  local arb = JSON.decode(Kernel.arbitrate_proposal("req_arb_1", "central_finance_comm", neg_prop.proposal_id, 35))
  log(string.format("协商状态流: 第1次还价=%s -> 第2次自动升级=%s(escalated=%s) -> 中央裁决=%s(核定%.0f)",
    c1.status, c2.status, tostring(c2.escalated), arb.status, arb.approved_amount))

  log("\n=== [3] 财政部生成合法候选（硬约束自动过滤加税方案）===")
  local fin_pack = JSON.decode(Kernel.generate_candidates("ministry_finance"))
  for _, c in ipairs(fin_pack.candidates) do
    log("  - " .. c.candidate_id .. ": " .. c.label)
  end

  log("\n=== [4] 暂停冻结 + 恢复先玩家后 AI + 局部过期拦截 ===")
  Kernel.set_paused(true)
  local frozen = JSON.decode(Kernel.step_tick())
  local sub2 = JSON.decode(Kernel.submit_decree("补充要求：保持工业与粮食协同稳定"))
  Kernel.apply_decision("req_fin_stale", "ministry_finance", "cand_alloc_60_40", fin_pack.version_guard)
  Kernel.enqueue_player_command({
    type = "confirm_decree",
    decree_id = sub2.decree.id,
    interpretation = {
      goals = { "boost_industrial_output", "ensure_food_supply" },
      hard_constraints = { { type = "max_tax_rate", limit = 0.15 }, { type = "min_food_budget", limit = 35 } },
      duration_ticks = 90
    }
  })
  local resumed = JSON.decode(Kernel.set_paused(false))
  log(string.format("暂停冻结 tick=%d | 恢复先玩家 v=%d | 后AI驳回=%s",
    frozen.snapshot.tick, resumed.drained.player_results[1].decree_version, resumed.drained.ai_results[1].reason))

  log("\n=== [5] 验证红线 4 正向：全局推进 2 个游戏日，但局部依赖未变 -> 合法 AI 决策照常放行 ===")
  local fin_pack2 = JSON.decode(Kernel.generate_candidates("ministry_finance"))
  Kernel.step_tick() -- Day 1
  Kernel.step_tick() -- Day 2（此时 tick 已变，但 decree_version/国库余额/提案状态均未变）
  local fin_commit = JSON.decode(Kernel.apply_decision("req_fin_001", "ministry_finance", "cand_alloc_60_40", fin_pack2.version_guard))
  local snap_after_lock = JSON.decode(Kernel.get_snapshot())
  log(string.format("Day %d 延迟提交成功: ok=%s, 国库账面=%.1f, 锁定预留=%.1f, 可用余额=%.1f",
    snap_after_lock.tick, tostring(fin_commit.ok),
    snap_after_lock.macro.treasury_balance, snap_after_lock.macro.treasury_locked, snap_after_lock.macro.treasury_available))

  local fin_dup = JSON.decode(Kernel.apply_decision("req_fin_001", "ministry_finance", "cand_alloc_60_40", fin_pack2.version_guard))
  log(string.format("重复提交幂等拦截: idempotent_hit=%s, 锁定预留仍为=%.1f",
    tostring(fin_dup.idempotent_hit), JSON.decode(Kernel.get_snapshot()).macro.treasury_locked))

  log("\n=== [6] 连续推进至第 35 个游戏日（跨过第 30 天月报与预留全部核销）===")
  local monthly_seen = false
  for d = 3, 35 do
    local tr = JSON.decode(Kernel.step_tick())
    for _, ev in ipairs(tr.events) do
      if ev.type == "monthly_report" then
        monthly_seen = true
        log("  >> " .. ev.summary)
      elseif ev.type == "plan_completed" then
        log("  >> " .. ev.summary)
      end
    end
    if d == 10 or d == 20 or d == 30 or d == 35 then
      local m = tr.snapshot.macro
      local acc = tr.snapshot.accounting
      log(string.format("Day %02d (%s): 年化GDP=%.1f, 国库账面=%.1f(锁定=%.1f/可用=%.1f), 缺粮=%.1f, 会计守恒=%s(err=%.2e)",
        tr.snapshot.tick, tr.snapshot.date, m.gdp, m.treasury_balance, m.treasury_locked, m.treasury_available,
        m.food_shortage, tostring(acc.ok), acc.max_error))
    end
  end
  log("月报日历事件已触发=" .. tostring(monthly_seen))

  local final_snap = JSON.decode(Kernel.get_snapshot())
  log(string.format("29 主体状态快照数量=%d | 近期消息连线数=%d", #final_snap.agents_status, #final_snap.message_links))

  return table.concat(out, "\n")
end

if arg and arg[0] and arg[0]:match("main%.lua$") then
  print(Kernel.run_demo_test())
end

return Kernel
