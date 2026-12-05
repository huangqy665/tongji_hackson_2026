# 本地游戏接口

网页入口为 `frontend/index.html`。HTTP 服务与网页同源，JSON 请求使用 `Content-Type: application/json`。服务持有一局持续运行的 A 内核，每五秒推进一个游戏日。各客户端读取同一局。

| 调用 | 用途及返回 |
| --- | --- |
| `GET /api/state` | `{snapshot,events,decrees}`。日期、暂停、主体、财政和地区均取自 snapshot。 |
| `GET /api/agents/:id` | 主体视野，含 `agent_id,agent_name,clearance,visible_state,confirmed_deltas,execution_results`。 |
| `POST /api/pause` | `{paused:true或false}`，返回最新 state。 |
| `POST /api/step` | `{}`，推进一天并返回 state；暂停时冻结。 |
| `POST /api/reset` | `{}`，重新开局并返回 state。 |
| `POST /api/decrees` | `{text:"政令原文"}`，返回 `{decree,registered_dictionary}`；草案 ID 为 `decree.id`。 |
| `POST /api/decrees/:id/confirm` | `{interpretation:{goals:["raise_employment"],hard_constraints:[{type:"max_tax_rate",limit:0.15}],duration_ticks:90}}`。返回 `{ok,queued?,decree_version?}`。目标可多选，约束可为空。 |

`snapshot` 的实际字段见 `lua_kernel/world/world.lua` 的 `build_snapshot`。`agents_status` 带 id、name、system_group、active、state。`message_links` 是最近实际发生的有向互动，可包含 29 主体之外的玩家；关系的起点、终点、文字为 from、to、label。`regions` 为三区数组。`macro` 包含 treasury_balance、treasury_locked、treasury_available 及各项国家指标。`events` 是近期内核事件，至少含 id、type、tick、summary。`decrees` 中每项有 id、raw_text、status、version，状态含 draft、queued、active、expired、repealed。

本阶段由玩家手动选择草案的结构化解释，目标和约束使用内核在 registered_dictionary 返回的词典。暂停期间确认的命令排队，恢复后的结果以服务返回为准。自由文本的自动解释、Jev 主体决策、玩家直接裁决暂未接入。

### 字段对照

- `snapshot.date` 是日期；`snapshot.tick` 从 0 起。`agents_status[].system_group` 常量为 central_political、administrative、supervision_stats、local_gov、economic_org、social_class。状态有 IDLE、DECIDING、WAITING_APPROVAL、PENDING_EXECUTION、EXECUTING；`active` 表示该主体是否已激活。`message_links` 的玩家 ID 为 player_leader。
- 地区含 name、population、satisfaction、food_shortage 与 inventory（production_goods、survival_goods）。macro 另含 gdp、tax_rate、price_index、employment_rate、industrial_output、agricultural_output、food_shortage、avg_satisfaction。税率、就业率是 0～1 的比例。主体 `visible_state` 含 accounts、regions、macro、active_decrees、active_plans，已记账变动在 confirmed_deltas；执行记录在 execution_results。
- 词典的 `goal_types` 含 boost_industrial_output、ensure_food_supply、stabilize_finance、raise_employment。`hard_constraint_types` 含 max_tax_rate、max_fiscal_spend、min_food_budget、forbid_action。前三种使用数值 `limit`（税率为 0～1），forbid_action 使用 `action_type`，来自词典的 `action_types`。`POST /api/decrees` 的原始草案状态为 PENDING_CONFIRM，随后 `GET /api/state` 的列表使用表中小写状态。存在草案时，state 也带 registered_dictionary。
