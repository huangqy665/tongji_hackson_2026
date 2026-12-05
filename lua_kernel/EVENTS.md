# 自主世界事件（A / Lua 接口）

`Kernel.reset(seed)` 默认启用。无玩家输入、无模型、无在线服务也会在 `Kernel.step_tick()` 推进中发生。种子使用会话内整数 PRNG，不用全局随机数或真实时间；非负安全整数种子有效，其余事件种子回退默认值。同种子同操作可重放。reset 清除事件与游标。

当前调参选择：首次窗口第 1–20 日，开局当天也可能发生。与政令同时发生时，日事件分别保留，同一主体当日只列入唤醒名单一次；以后每 60–120 日一次资格检查。实际损耗为农业部可用生活物资的 10%，上限 8，向下取两位小数。若折算后损耗不足 0.01，此窗口跳过。损耗不受行政转移禁令阻止，不碰预留、钱或地区镜像库存，通过原账本带原因 burn 核销。

损耗后有库存就开一张限额救济运单：`from='ministry_agriculture'`、`to='class_farmers'`、`resource='survival_goods'`、`amount=min(6, 剩余可用库存)`，正数且两位精度，`due_tick=开单日+5`。这是固定常备救济规则，授权来自既有农业部到农民的 resource_transfer 权限边；开单不是交付或永久授权。当前不锁库存；实际发运时重新校验可用库存、职务/权限边和生效已确认政令。数量不可改，不部分交付；到期不足或受禁令阻止则终止为 FAILED，不伪造交付、不自动重试。以上窗口、损耗比例、上限、运单额度和等待日数均是本版本调参决定。

## B 的有限选择

既有签名不变：

- `Kernel.generate_candidates('ministry_agriculture')` → JSON。
- 从 `result.candidates[i]` 找 `params.event_response == 'deliver_now'`；`params.event_id` 为开单事件 ID，`params.shipment_id` 为运单 ID，`params.due_tick` 为默认发运日；数量与源/目标同在 params。
- 将这个对象的 `candidate_id` 和包的 `version_guard` 原样传入 `Kernel.apply_decision(request_id, 'ministry_agriculture', candidate_id, version_guard)`。guard 可为 JSON 字符串（既有桥接方式）。不得自行拼造 candidate_id；它由 Lua 的当前候选批次提供。
- 普通候选保留原顺序，救济候选追加。Jev 只选择候选 ID，不生成数量、来源、目标或效果。默认“等待”就是不调用，tick 到期自动发运；不是必须选一个等待动作。

提前与到期调用同一个固定交付函数、同一个权限/库存验证与 `Ledger.commit_atomic`。实际账户记账完全相同，仅执行时间、request_id 和 source 不同。收件人或其他部门不能提交农业候选。运单最多结算一次；新请求重复、迟到、失效批次和伪造 ID 拒绝。原成功请求重试返回原完整回执，不能换主体复用。事件响应 request_id 为 1–128 字节无控制字符字符串，`evt:` 为内部保留前缀；建议宿主会话内唯一。

暂停不推进 tick、不损耗、不发运；提前决策进入既有 AI 队列。恢复先执行玩家队列，再复核 AI 候选；暂停中确认的转移禁令同时约束提前和到期交付。提前拒绝不取消原日程，默认到期仍重新校验；到期失败即终止。过期版本可重新生成候选，但到期后没有提前候选。

## C 直接读取现有日事件

正常推进直接读取 `step_tick().events`。团队 Node 的 `Game.step()` 已将日事件写入 `/api/state` 的 `events`（保留最近 200 条各类事件）。仅展示当日事件无需新增前后端接口。提前决策的成功回执当场可见；该条事件也会随下一次推进送出。

### 可选的历史补读

新增只读 `Kernel.get_world_events(viewer_id, after_cursor, limit)` 返回 JSON：

```json
{"ok":true,"events":[],"next_cursor":0,"has_more":false}
```

viewer 为已注册主体或 `player_leader`。after_cursor 缺省 0，独占游标，必须是 0 到当前尾游标的整数；limit 缺省 50，必须为 1–100 整数。非法值返回 `{ok:false,reason:...}`。事件按递增 cursor 返回，下一次传 `next_cursor`，`has_more=true` 时继续分页。空事件固定为 `[]`。整个会话保留，不静默截断；reset 后宿主必须清零游标。

每条 `events[i]` 含 `id`（队列事件 ID）、`cursor`、`kind`、`type`（同 kind）、`tick`、`date`、`summary`、`visibility='public'`、`incident_id`、`amount`、`from`、`resource`。运单项另有 `shipment_id`、`event_id`（开单 ID）、`to`、`due_tick`、`authority`、`limitation`。

kind：`grain_storage_loss`、`reserve_delivery_opened`、`reserve_delivery_settled`、`reserve_delivery_failed`。失败项有 `reason`，无成功 ledger_id。物质效果项有 `ledger_id`、`request_id`（原请求）、`cause_event_id`、`source` 和真实 `resource_delta`。例如交付项 `resource_delta.ministry_agriculture.survival_goods` 为负，`resource_delta.class_farmers.survival_goods` 为等量正数。

`apply_decision` 成功回执的 `ledger_entry` 也含上述账本字段，以及稳定 `effect_id`（运单/事故 ID）与原 `request_id`。source 只由程序构建：`{kind='event',id=事故ID或开单事件ID}` 或 `{kind='decision',id=原决策request_id}`；交付的 `cause_event_id` 链到损耗事件 ID，损耗链到 incident_id。receipt.source 不接受外部 params。

本版本全部事件刻意公开：仅公开事故/运单及这些效果的增减额，不包含账户余额、其他账目或候选批次。原始 `step_tick().events` 使用相同公开对象和人类可读摘要。不要把团队 `/api/state` 调试快照当保密系统；viewer 参数也不是身份认证。

即时交付立刻追加持久事件流，迟些读取也能拿到；下一次非暂停 tick 将未路由事件一次性写入日事件和既有 chronicle。读取不消费队列。双渠道接入需按 `id` 去重（下一 tick 对日事件路由一次并非第二次经济效果）。

## 团队 Node 与 Jev 的分工

A 没有修改 B/C。日常事件沿用已有的世界时钟与事件列表。若 B 要让线上 Jev 提前处置，需要在现有 worker 白名单接入 Lua 原有的 `generate_candidates` 和 `apply_decision`。只有需要跨越最近 200 条的历史、断线补读或两个 tick 之间即时订阅时，才需要接 `get_world_events`。选用时按会话保存 cursor，reset 后清零。

事件生产调用已有 `agents.actions.wake`：损耗唤醒农业部，开单/结算/失败唤醒农业部及农民；在下一 tick 的 `woken_agents` 消费调度。农业收到唤醒后可调用 generate_candidates；即时 UI 可直接消费事件流。继续使用既有 begin/end_decision 生命周期、apply_decision 和暂停恢复回执路由。Jev 超时、不可用或不选择时保持默认按期路径。

验证覆盖提前/到期原始 postings 一致、真实损耗与预留保护、暂停后禁令、重复及跨主体请求、无操作全年、种子差异、游标分页和空数组；既有十年 chronicle 与原有治理/预算/信用/报告/队列检查维持通过。HTTP/Node/UI 在线集成不属于本次 Lua 验证。

## 一次实际对接

B 可以给 Jev 一个 `choice` 问题。把农业部本批的真实救济候选 ID 放进 `criteria`，再加一个由调度器识别的 `keep_schedule` 表示按期发运。收到 `answers.action.choice` 后按下表处理。Lua 的候选批次和授权主体由宿主持有。

| Jev 的返回 | B 的处理 |
| --- | --- |
| 本批提前交付的 `candidate_id` | 将原候选 ID 和同一批的 `version_guard` 交给 `apply_decision`，读取成功或拒绝回执 |
| `keep_schedule`、超时或没有返回 | 此轮不提交救济动作，世界时钟照常推进 |
| 其他值 | 拒绝该响应，不执行，不从文本解析金额 |

在种子 `20261205` 的联调中，农业部第 2 天开出 6 单位运单。赛事 `jev-1.14.0` 选中了当批的提前候选，农民当天收到 6 单位。相同初始状态的离线对照局在第 7 天收到了同样的 6 单位。这些是一次运行的结果，新的在线调用可以作出不同选择。
