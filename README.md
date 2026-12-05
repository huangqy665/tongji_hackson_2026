# 国家治理模拟器

即时策略原型：Lua 负责世界、规则和账本，Node 持有唯一时钟与 HTTP，Python 负责主体决策，网页显示同一局的状态。支持暂停和 1×～5× 倍速，每个固定模拟步为一游戏日。

本版默认使用 **本地策略（local）**，不需要 Jev 模型或 API 密钥。界面和决策记录会标明来源；本地策略不是 Jev 模型推理。只有显式选择 `jev` 模式才尝试调用模型。

## 快速启动

需要 Node.js 18+、Python 3.11+，以及 Lua 5.3/5.4 或 `texlua`。网页主运行链只需要 `requirements-b.txt`，不需要 Lupa。

### Windows PowerShell

在项目根目录执行：

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements-b.txt
$env:PYTHON_BIN = "$PWD\.venv\Scripts\python.exe"
$env:DECISION_MODE = "local"
npm start
```

没有 Python 3.12 时可用已安装的 Python 3.11+ 创建虚拟环境。Lua 不在 PATH 时，将 `LUA_BIN` 设置为实际可执行文件路径。

### Linux / WSL / macOS

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements-b.txt
PYTHON_BIN="$PWD/.venv/bin/python" DECISION_MODE=local npm start
```

打开 <http://127.0.0.1:4173/>。各标签页共享一局。首次读取状态后开始推进，1× 为现实五秒一个游戏日。

## 配置

| 环境变量 | 用途 |
| --- | --- |
| `PORT` | HTTP 端口，默认 4173 |
| `LUA_BIN` | Lua 或 texlua 可执行文件路径 |
| `PYTHON_BIN` | 安装了 requirements-b.txt 的 Python 可执行文件路径 |
| `DECISION_MODE` | `local` 或 `jev`，默认 `local` |
| `DECISION_TIMEOUT_MS` | 决策现实耗时上限；不受游戏暂停和倍速影响 |
| `OPENROUTER_API_KEY` | 仅显式 `jev` 模式使用原工程 OpenRouter 提供方时需要 |

现有 Jev 提供方接口连接 OpenRouter Decisions API；本地 Jev 推理服务可实现相同决策客户端接口后接入。默认启动不会发出模型网络请求。显式 Jev 模式缺少配置或调用失败时会报告错误，不把本地规则伪装成模型结果。唯一合法候选直接确定执行，并据实标记为本地选择。

## 玩家操作

- 地图显示三区。点选地区可进入当地治理机构。
- 机构关系图显示 29 个主体、实际互动、主体视野和执行记录。主体按事件激活，模型等待与项目执行是不同状态。
- 空格暂停/继续，加减键调速；编辑表单或阅读弹窗时不会触发这些快捷键。
- 政令拟办保留原文，由玩家核对目标、硬约束、软优先级及期限后签发。**自动自然语言解释尚未实现**；文本输入不等于已完成语义解析。
- 暂停期间游戏时间和执行冻结，决策结果可以进入待执行队列；恢复先处理玩家命令，再由 Lua 复核 AI 结果。
- 政务报告提供日度财政趋势、月报和月结当日可见账目。临时取证错误可以重新请求。
- 重开更换局号并取消旧局调度；旧结果不能写入新世界。

## 新禁令与已开工项目

已有施工进度的项目遇到新的适用禁令时，进入复核，由负责主体从 Lua 提供的管理候选中决定继续、停工或取消。本地策略根据进度与政策等因素作带概率的选择并记录依据；Jev 模式交给模型选择候选。Lua 不直接抽签决定项目命运。

继续执行的许可仅绑定该既有计划及复核过的冲突政令版本，不授权新项目，不绕过材料、资金或账户所有权限制。未开工项目仍按硬约束处理。缺料项目报告阻塞原因；取消只释放剩余未支付的预留。

## 贷款行为

`loan` 与 `loan_repayment` 已明确纳入动作、权限、政令和主体候选。禁止新增贷款与允许偿还已有债务可以分别表达。信贷通过真实账本记录资金、债权和债务，不由决策器直接修改余额。

## 工程边界

| 部分 | 职责 |
| --- | --- |
| `lua_kernel/` | 世界、权限、政令、合法候选、项目、信用、原子账本和事实事件 |
| `server/` | 唯一 Lua 宿主、时钟、有序写入、Python 进程调度和 HTTP |
| `services/`、`jev/`、`scheduler/`、`contract/` | JSONL 决策服务、模型/本地策略、异步请求和数据适配 |
| `frontend/` | 展示同一局状态、输入政令、查看决策与执行 |
| `lua/live_bridge.py`、`examples/` | 独立开发示例；Lupa 示例拥有单独测试世界，不作为网页主宿主 |

接口见 [本地游戏接口](docs/live-api.md)，跨层协议见 [统合协议](docs/integration-protocol.md)，本次修改与验证见 [修复说明](REPAIR_NOTES.md)。
