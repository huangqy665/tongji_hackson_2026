# 首版信贷

这条链路可独立验收，不会在每局自动放贷。借款方是民营企业 `private_enterprise`，贷款方是商业银行 `commercial_bank`。为便于复核，原型提供固定本金 5 或 10、零利息的两档合同。开局时行政商业资金池 `admin_commercial_pool` 出资 10，并在持有人与银行两端登记实缴资本。国库初始 100，农户不为银行出资。和其他开局资产一样，资本注入属于初态。

| Lua 入口 | 执行结果 |
| --- | --- |
| `credit_candidates(actor_id)` | 借款方查看 `credit_5` 与 `credit_10` 两个候选 |
| `propose_credit(request_id, borrower, candidate_id)` | 建立待银行确认的要约，本步没有资金转移 |
| `confirm_credit(request_id, bank, proposal_id)` | 银行按可用现金放款，登记双方现金、贷款资产和债务 |
| `repay_credit(request_id, borrower, proposal_id, amount)` | 按分校验还款额及可用金额，同步冲减债权和债务 |
| `credit_positions(actor_id)` | 协议相关方查询已确认的头寸和余款 |

暂停时两家机构的信贷进入 AI 队列，恢复后在玩家命令之后重新校验。相同已执行请求返回原回执；复用同一请求号修改合同或金额会被拒绝。单笔融资未结清时不可继续开新合同。本版未建模存款创造、违约处置或央行利率传导。
