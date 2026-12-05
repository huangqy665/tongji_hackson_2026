# 角色 A：Lua 模拟内核（时间、规则、行为树与账本结算）

本目录为《国家治理模拟器》的 **单一权威世界状态机（Single Source of Truth）**，纯标准 Lua 实现（零外部依赖，内置确定性 JSON 编解码器 `lib/json.lua`，兼容 `dkjson`）。

## 目录结构
- `main.lua`：对外暴露的标准 JSON 接口入口
- `world/world.lua`：全局 `WorldState`（`1 Tick = 1 游戏日`，30 天/月，360 天/年）、29 主体实时状态与消息连线快照、权限裁剪视野 `build_agent_view(agent_id)`
- `world/economy.lua`：每日固定时间步 `step_tick()`、原料市场流通、跨天预留分期核销、第 30 天 `monthly_report`（发薪/征税/月报）与第 360 天 `annual_budget`
- `governance/decree.lua`：自然语言政令生命周期与已注册实体词典
- `governance/authority.lua`：人物/职务/组织三分离模型、有向权限图与政令硬约束校验
- `agents/agent.lua` & `agents/decision_tree.lua`：29 主体纯配置注册表（首批激活 9 核心闭环主体）、离散候选行为树、局部依赖 `version_guard` 复核
- `ledger/ledger.lua` & `ledger/contracts.lua`：跨时间步两阶段预留（`LOCKED` / `COMMITTED` / `RELEASED`）、`request_id` 幂等防重、统一账本与提案还价/中央裁决状态机

## 核心 JSON 接口（供 B 服务端与 C 前端对接）
1. `submit_decree(raw_text)` → 返回政令草案与已注册实体词典
2. `confirm_decree(decree_id, confirmed_interpretation)` → 校验并激活政令（暂停期间自动入队，恢复后先于 AI 生效）
3. `generate_candidates(agent_id)` → 返回 `{ view, candidates, version_guard }`（`view` 已按主体权限严格裁剪）
4. `apply_decision(request_id, agent_id, candidate_id, version_guard)` → 幂等去重 + 局部过期复核 + 预算预留 + 原子账本提交
5. `enqueue_player_command(cmd)` / `set_paused(bool)` → 暂停冻结，恢复瞬间严格“先玩家、后 AI”排空队列
6. `step_tick()` → 推进 1 个游戏日，返回 `{ snapshot, events, woken_agents }`（`snapshot` 含 `agents_status[29]` 与 `message_links`）
7. `counter_proposal(request_id, actor_id, proposal_id, new_amount)` → 提案还价（最多 1 次，超次自动升级中央裁决）
8. `arbitrate_proposal(request_id, arbiter_id, proposal_id, approved_amount)` → 中央主体裁决提案
