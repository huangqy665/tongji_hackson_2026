# 本地游戏接口

HTTP 与网页同源，默认 http://127.0.0.1:4173/。Node 独占一个 Lua 世界和时钟，Python 返回候选选择或未生效的政令解释。首次读取状态或建立状态流后启动运行；1× 每五秒一游戏日，5× 每秒一日。

## 路由

| 调用 | 用途 |
| --- | --- |
| GET /api/state | 整局状态，包含 session_id、state_sequence、snapshot、speed、events、decrees、regional_offices、registered_dictionary、decision_runtime |
| GET /api/stream | SSE；事件名 state，data 为完整整局状态；轮询仍可使用 |
| GET /api/agents/:id | 主体可见视野、实际执行记录、近期 decision_history、session_id 与 revision；信贷参与者带信用头寸 |
| POST /api/agents/:id/wake | 激活或重新评估一个已注册主体，返回整局状态 |
| GET /api/reports | 当前局日度财政与月报，含 revision 供同日更新 |
| GET /api/reports/:monthIndex/evidence | 月结时刻该主体可见的当日已入账凭据，包含 available、complete、entries |
| POST /api/pause | body.paused 为布尔值，返回整局状态 |
| POST /api/speed | body.speed 为 1～5 的整数，返回整局状态 |
| POST /api/reset | 重开、更换局号、取消旧局任务，返回新状态 |
| POST /api/decrees | body.text 为原文，创建草案并自动解释，返回完整预览 envelope |
| GET /api/decrees/:id/draft | 获取服务端当前草案版本和完整预览 |
| POST /api/decrees/:id/draft | 提交 draft_revision、interpretation、acknowledge_warnings；可显式提交 scope_confirmed，成功保存后版本递增 |
| POST /api/decrees/:id/confirm | 只提交 draft_id、draft_revision 及命令元数据，确认该已保存版本；返回 Lua 确认或排队回执 |

所有 POST 使用 Content-Type: application/json。新前端均发送当前 session_id 和唯一 command_id。局号过期返回 409；同局同编号同内容返回原成功回执，同编号不同内容返回 409。政令创建、修改和确认强制要求这些字段；旧的直接上传 interpretation 签发方式返回 400。其他历史操作保留旧客户端兼容。重开命令重放时也会先核对旧局号，不能再次重开新世界。

## 政令解释

保存草案的 interpretation 支持 goals、scope、hard_constraints、soft_priorities、duration_ticks、replaces_decree_id，使用 A 的 registered_dictionary 及纯 validate_decree 校验。scope 的主体和地区为并集，两列表都空表示全国。示例 interpretation：

```json
{
  "goals": ["stabilize_finance"],
  "scope": {"agents":["commercial_bank"],"regions":[]},
  "hard_constraints": [{"type":"forbid_action","action_type":"loan"}],
  "soft_priorities": {"fiscal_discipline":0.8},
  "duration_ticks":90
}
```

loan 和 loan_repayment 是不同的正式动作。新贷款禁令不自动禁止偿还旧债。produce_invest 新禁令对已开工项目触发主体复核；对未开工项目继续按硬约束处理。

草案创建、玩家确认、Lua 激活与部门实际执行是不同阶段。暂停期间确认进入玩家队列；恢复先执行玩家命令，再复核 AI 队列。UI 状态包括 draft、queued、active、expired、repealed。

自动解释使用限定规则，完整支持范围及示例见 ../B_DECREE_PIPELINE.md。返回 envelope 含 decree、draft、interpretation、diagnostics、interpreter、acknowledged、can_confirm、status、registered_dictionary、session_id。draft_revision 与 Lua 的政令 version 是两个版本：草案从 1 开始，原生待确认政令 version 为 0。

保存需引用当前 draft_revision，成功后加一；过期编辑或确认返回 409，前端应 GET 最新预览。warning 需要玩家核对并保存 acknowledge_warnings=true；error 必须修正对应字段。范围解析失败且玩家明确采用当前范围时，可在保存中提交 scope_confirmed=true；该标记只处置范围错误，不能跳过其他错误或 Lua 校验。确认仅引用已保存版本，不能额外携带解释参数。

解释等待在宿主队列外进行。并发重试同一创建命令只解释一次；晚到解释不能覆盖已编辑的版本，重开后旧局解释丢弃。草案保存在当前宿主进程，服务重启/重开清空；localStorage 不具有政策生效权。A 已有的未来生效日、任职和中央裁决等能力仍未开放为本轮 HTTP 玩家操作。

## 决策运行状态

decision_runtime 包含 mode、worker_status、last_error、in_flight、pending、queued、per_agent_tick_limit、recent_decisions。

默认 mode=local，界面显示“本地策略模式 · 未调用 Jev”。真实选择来源由每条记录的 decision_source/model 决定。即使配置 jev，单候选仍标记为 local_rules；零合法候选记为 lua_rules/blocked，未调用模型。

近期记录包含 request_id、run_id、agent_id、触发类型、请求/完成游戏日、候选、动作类型、选择依据、实际应用状态及原因。模型完成选择不代表 Lua 已付款，queued/committed/rejected 应分别展示。

每主体一个在途请求，最多每游戏日启动四次；超出唤醒合并并保留到次日。模型等待使用真实时间，位于 Lua 写入队列之外。

## 状态入口与版本

浏览器唯一入站函数是 window.acceptGameState(state)。HTTP、SSE 和 game-state-input 都先进入该函数；接受后才发内部 game-state 通知，供政令和报告模块读取。

同局更低的 tick、revision 或 state_sequence 会被丢弃；已退出对局的晚到状态也会被丢弃。snapshot.revision 表示同日 Lua 变更，state_sequence 表示当前宿主可见状态顺序。主体详情不能仅按 tick 缓存。

## 事件与报告

事实事件通过 A get_events 的稳定游标采集，覆盖即时政令、决策、项目、信用和日历事件；不是只读取日结的局部事件数组。SSE 失败不会影响 Lua 命令回执，慢客户端只保留最新一份待发送状态。

日样本最多保留 3601 个日期，月报最多 120 期。月结凭据通过 get_agent_ledger_page 完整分页读取，保留主体可见范围；不受普通视野 200 条上限影响。归档是月结采样时刻的当日记录，不包含之后才发生的同日交易。

available=true 且 entries 为空表示当时没有可见记录；available=false、entries=null 表示取证失败；成功完整分页带 complete=true。前端临时请求失败不进入长期缓存，可点击重试。报告在当前服务进程中保存，重开清档并更换 session_id。

主体/地区/宏观字段由 lua_kernel/world/world.lua 定义。项目详细状态包括 ACTIVE、BLOCKED、REVIEW_REQUIRED、SUSPENDED、COMPLETED、CANCELLED；缺料原因、剩余锁款和复核记录保存在真实项目/执行回执中。
