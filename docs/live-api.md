# 本地游戏接口

玩家入口为 `/studio/`。HTTP 服务与网页同源，JSON 请求使用 `Content-Type: application/json`。各客户端共享一局 A 内核和一个时钟，首次读取状态时启动。1× 时每五秒推进一个游戏日，5× 时每秒推进一日。所有档位均按日依次结算。

| 调用 | 用途及返回 |
| --- | --- |
| `GET /api/state` | `{session_id,snapshot,speed,events,decrees,regional_offices}`。speed 是 1 至 5 的整数。regional_offices 将地区 id 映射到地方治理主体 id 数组，由 A 的地方主体辖区视野生成。 |
| `GET /api/governance` | 当前局号、tick 及 A 的人物、职务、机构、制度关系和类型。制度边有方向和有效状态。近期实际往来另取自快照。 |
| `GET /api/reports` | 当前局的 `{session_id,days,months,historical_samples}`。days 保存国库逐日余额、可用与预留。months 保存月结事件及三区月末读数。historical_samples 是 A 在前十个游戏年按日结算后形成的月度、年度统计，含实际收支合计、日均值和样本天数。 |
| `GET /api/reports/observations/:period/:index` | period 为 month 或 year，期数从 1 起。按 A 的 source_id 回查，返回当前局号与 observations。正在进行的期间可有部分样本，尚未取样返回 404。 |
| `GET /api/reports/:monthIndex/evidence` | 返回月结当日财政部可见的已入账记录、局号和取证状态。possibly_truncated 为真表示内核最近 200 笔的读取上限可能截断了当天明细。全月收支见 historical_samples。 |
| `GET /api/agents/:id` | 主体视野，含 `agent_id,agent_name,clearance,visible_state,confirmed_deltas,execution_results`。 |
| `POST /api/pause` | `{paused:true或false}`，返回最新 state。 |
| `POST /api/speed` | `{speed:2}`，接受 1 至 5 的整数。改变速度保留当日进度；暂停期间可预选恢复后的速度。返回最新 state。 |
| `POST /api/reset` | `{}`，重新开局、恢复 1× 并返回 state。 |
| `POST /api/decrees` | `{text:"政令原文"}`，返回 `{decree,registered_dictionary}`；草案 ID 为 `decree.id`。 |
| `POST /api/decrees/:id/confirm` | `{interpretation:{goals:["raise_employment"],hard_constraints:[{type:"max_tax_rate",limit:0.15}],duration_ticks:90}}`。返回 `{ok,queued?,decree_version?}`。目标可多选，约束可为空。 |

`snapshot` 的实际字段见 `lua_kernel/world/world.lua` 的 `build_snapshot`。`agents_status` 带 id、name、system_group、active、state。`message_links` 是最近实际发生的有向互动，可包含 29 主体之外的玩家；关系的起点、终点、文字为 from、to、label。`regions` 为三区数组。`macro` 包含 treasury_balance、treasury_locked、treasury_available 及各项国家指标。`events` 是近期内核事件，至少含 id、type、tick、summary。`decrees` 中每项有 id、raw_text、status、version，状态含 draft、queued、active、expired、repealed。

本阶段由玩家手动选择草案的结构化解释，目标和约束使用内核在 registered_dictionary 返回的词典。暂停期间确认的命令排队，恢复后的结果以服务返回为准。A 阶段二支持指定地区和生效日、中央裁决及执行追溯。当前 HTTP 接口开放全国政令和有效期限。自由文本的自动解释、Jev 主体决策、玩家直接裁决暂未接入。

### C 与 B 的联调边界

本地服务在 A 完成日结后采样，一天只留一条财政记录；同一天的授权更新覆盖本日值。自开局第 0 日起最多保留 3,601 个日期和 120 份月报，按原型十年窗口滚动。报告存于当前服务进程；重开清档并更换 session_id。月报凭据独立于近期事件列表保存。available 为 true 且 entries 为空表示当日无可见记录；available 为 false 且 entries 为 null 表示取证失败。不存在或已移出窗口的月份返回 404。

新网页创建和签发政令时随请求发送 `session_id`。本地服务在同一条指令队列内核对局号；局号不符返回 409，指令不会写入 Lua。旧客户端可以省略该字段。新网页连接没有局号的旧服务时，会在签发前重新核对草案原文、编号与状态；旧服务无法对重开和签发提供同等的原子校验。

浏览器以 `game-state` 事件接收整局状态，game-state 的 detail 与上述 state 响应一致。B 接入推送时，可以在现有接收入口提供同一份状态并保留 session_id 的重开语义。实际决策理由和版本由 B 提供，A 校验的账本与执行状态继续作为数值来源。主体视野用于查看该机构有权看到的记录，前端不能把不同主体的明细合并后再称为某个主体所见。近期机构账目与月结归档各自标明取数范围。

### 字段对照

- `snapshot.date` 是日期；`snapshot.tick` 从 0 起。`agents_status[].system_group` 常量为 central_political、administrative、supervision_stats、local_gov、economic_org、social_class。状态有 IDLE、DECIDING、WAITING_APPROVAL、PENDING_EXECUTION、EXECUTING；`active` 表示该主体是否已激活。`message_links` 的玩家 ID 为 player_leader。
- 地区含 name、population、satisfaction、food_shortage 与 inventory（production_goods、survival_goods）。macro 另含 gdp、tax_rate、price_index、employment_rate、industrial_output、agricultural_output、food_shortage、avg_satisfaction。税率、就业率是 0～1 的比例。主体 `visible_state` 含 accounts、regions、macro、active_decrees、active_plans，已记账变动在 confirmed_deltas；执行记录在 execution_results。
- 词典的 `goal_types` 含 boost_industrial_output、ensure_food_supply、stabilize_finance、raise_employment。`hard_constraint_types` 含 max_tax_rate、max_fiscal_spend、min_food_budget、forbid_action。前三种使用数值 `limit`（税率为 0～1），forbid_action 使用 `action_type`，来自词典的 `action_types`。`POST /api/decrees` 的原始草案状态为 PENDING_CONFIRM，随后 `GET /api/state` 的列表使用表中小写状态。存在草案时，state 也带 registered_dictionary。
