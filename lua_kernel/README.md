# 国家治理模拟器的 Lua 内核

一个 `step_tick()` 推进一个游戏日。每月 30 天，每年 360 天。世界状态、政令、权限、账户、工程与有效回执由 Lua 保存。可通过 Python 与 lupa 无界面运行。游戏默认离线，无需开放模型接口。

## 从哪里接入

| 文件 | 职责 |
| --- | --- |
| `main.lua` | JSON 接口、局内初始化与自测 |
| `world/world.lua`、`world/economy.lua`、`world/economic_rules.lua` | 三区、设施、人口权重、每日生产消费、买卖服务、月度工资与税费，以及居民经营净收支对生活水平和满意度的反馈 |
| `world/credit.lua`、`world/loans.lua` | 有限信贷的申请、双边确认、还款与债权债务。见 [信贷接口](CREDIT.md) |
| `governance/` | 政令登记、作用域、授权与期限、权限图、职务调任 |
| `agents/` | 29 个主体的配置、可见证据、离散候选和提交依据。9 个主体构成首批闭环，其余可以按需生成候选。部分职能只提供职责范围内的报告 |
| `ledger/` | 两阶段预留、原子结算、提案、一次还价、升级裁决与重复提交保护 |
| `world/reports.lua`、`world/chronicle.lua` | 主体视野、玩家报告、账本查询和首个十年按月与按年累积的实际观测 |

## 一次预算怎样落地

1. `submit_decree(raw_text)` 保存原文与可识别词典。`confirm_decree(id, interpretation)` 校验经确认的条款。`amend_decree`、`repeal_decree` 和 `get_decree_registry` 处理修订、废止与版本查询。
2. `generate_candidates(agent_id)` 返回该主体的视野、候选和 `version_guard`。B 交回候选 ID；`apply_decision(request_id, agent_id, candidate_id, version_guard)` 重验权限、条件和资源。同一已提交请求重试返回原回执，跨主体或改选复用请求号会被拒绝。
3. 工业申请 60、农业申请 50、国库可用 100 时，财政可以批准 60/40 或 50/50。正额批准先锁款，项目随后分期付款。`counter_proposal` 最多容许一次还价，再有分歧交给 `arbitrate_proposal` 复核裁决权。
4. `set_paused(true)` 冻结时间、资源与项目。恢复时先处理玩家命令，再复核组织和企业的排队行动。原条件改变的选择可以失败。
5. `get_agent_view` 返回主体有权读取的信息。`get_snapshot` 用于调试，`get_player_report` 用于查看有来源的玩家指标。`get_trace` 可按 `ledger_id`、`plan_id`、`proposal_id`、`decree_id`、`event_id` 或 `source_id` 取相关记录。日历事件可以没有父事件；同一时期发生并不能证明因果关系。

## 人物与职务

`get_governance_network()` 返回人物、职务、机构及带类型的有向关系。`check_authorization(actor_id, action_type, target_id)` 查询具体行动权限。`assign_office(request_id, person_id, office_id)` 是玩家任命入口。调任保留人物记忆与两家机构的资源，并更新旧职、新职及其主体视图。复杂机构重组留待后续。

## 在团队仓库中运行

在仓库根目录运行 `npm start`，默认由 Node 服务启动 Lua 内核。命令行环境需要 Lua 5.3/5.4 或 texlua。服务启动参数、浏览器入口见[项目首页](../README.md)。Lua 内核只使用标准库。

八类重大事件直接按实际地区结算，玩家查看资源变化后可以自行发布普通政令。前端无需增加事件审批按钮。罢工只影响工业生产，两条干线铁路独立建设。各事件的地区、资源和接口见 [事件目录](EVENTS.md)，开局资产和可调条件见 [资源清单](RESOURCES.md)。
