# 上游 0.2.1 跟进台账

本文件是「全量跟进」的工作计划与进度台账。`log.md` 记已落地的批次与验证数字，这里记
**还没落的部分**和理由；两者冲突时以 `log.md` 的实测为准，本文件随后修正。

## 锚点

| | 版本 | commit |
|---|---|---|
| 本仓已移植到的上游 | `dsh-v0.1.6-alpha.2` | `ddefc45f` |
| 本轮跟进目标 | `dsh-v0.2.1-rc.2` | `687f282e` |

上游源码快照在 `deepseek-harness/`（`.gitignore` 排除，不入库）。中间经过 13 个 tag（含目标）：
0.1.7-alpha.1/2、0.1.7-rc.1/2、0.2.0-rc.1/2、0.2.1-alpha.1~5、0.2.1-rc.1/rc.2。

## 规模（两 tag 全树实测）

- `packages/` 包数 **291 → 342**（新增 67、删除 16）。
- `packages/`+`vendor/` 文件数 **5756 → 7953**；两 tag 间变更路径 **12,212**。
- 本仓已覆盖的 124 个上游包中变更 **1,537 个文件**（新增 328 / 删除 192 / 修改 1,017；
  新增里相当一部分是 locale/i18n 文件）。
- `vendor/` 只有补丁位升级：cordis 4.0.2→4.0.5、cosmokit 1.8.3→1.8.6、
  schemastery 3.18.2→3.18.5、loader 1.0.3→1.0.6、include 1.0.7→1.0.10、
  group 1.0.2→1.0.5、timer 1.1.4→1.1.7、hmr 1.0.17→1.0.20、logger-console 1.0.2→1.0.5。
  **框架层无需重做**。
- Session 写入格式 **V3 → V4**（发布证据 tag `dsh-v0.2.0-rc.2`）。
- 上游自带的迁移说明：`deepseek-harness/docs/upgrade-guide/` 共 42 篇（按版本分目录）。

## 状态记号

`[ ]` 未开始　`[~]` 进行中　`[x]` 已落并全绿　`[!]` 上游删除/合并，需要改本仓　`[=]` 明确不移植

## P0 契约级（越拖越贵，先做）

- [~] **Session V4**：`session/session-format-v3-to-v4`（新增 43 文件）。**行级层已落**：消息遍历、
  plugin→producer kind、V3 wrapper `tool/result`→first-class tool 消息、内容标签命名空间化与
  `deferLoading` 拒绝、developer 消息/tool-change、V4 来源/系统消息/退役语法准入、本地引用重编号、
  opaque 事件命名空间化、fork 结果、catalog 事实、生命周期关系状态机、V4 头/artifact/delivery
  校验、V3→V4 阶段与 catalog 补全、V4 codec/encoder（303 checks）。写入面已切到原生 V4
  tool 消息、版本常量 4、catalog 接 v3→v4 边与 V4 codec/encoder；JSONL 扫描器按头版本选择
  v3/v4 行准入，持久化迁回绿；catalog PTC 用例解除隔离。V4 已收口：persistence-jsonl
  738、catalog 171、session 1202、agent-loop 2432、llm 637、deepseek 604、system-prompt 161、
  standard-driver 159。
  V4 事件面：`developer/message`（带 `headerSeq` 工具增删引用）、`plugin:<owner>/<record>`
  可忽略记录、tool-role 结果表示、消息来源、父目录（parent catalog）与引用重映射。
  `session/session` 的 fork 改为 `buildForkSeed`（复制前缀 + inherited 标记 + 补齐未答调用 +
  `forked` 关闭），新增 `ToolCallRecovery` 共享恢复（`TOOL_OUTCOME_UNKNOWN`/
  `TOOL_NOT_STARTED`）。catalog 的迁移链是 **v0→v1→v2→v3→v4** 四级（`session-format-catalog/src/index.lisp:50-53`），
  V4 已是写入面版本。
- [x] **Working directory（服务与工具）**：`session/working-directory` +
  `session/tool-working-directory` 已落（39 + 11 checks），事件/投影/上下文/通知齐全；
  顺带修了 turn-boundary 投影 schema 漏 `nullable` 的既有缺陷。
- [x] **Working directory（接线）**：已完成 `agent-loop` 去 `cwd` 变量、`tool-fs` 相对路径走
  服务（挂载时；否则回退 header）、standard 档挂 `working-directory`/`tool-working-directory`
  两行；`run_code` 的程序启动目录也已从服务捕获（无服务时回退 header）。剩余：`subagent` 的
  父/子 `cwd`（起始目录解析与两条创建路径的接线已落，见 log §7.147~§7.148）、把 tool-fs 的服务注入改为必需。
- [~] **Subagent managed activation**：结构化输出已迁入 `subagent`（`structured-attachment`
  + `can-complete`）；`subagent-in-process-driver` 已删除、`start-in-process-run` 搬入
  `subagent/src/activation.lisp`（log §7.144）；激活池、起始目录与两条创建路径接线已落
  （log §7.145~§7.148）。**已核对** `manager.ts` 的方法面在 `continuation.lisp` /
  `continuation-activation.lisp` 中都有对应（start/continuable/materialize/send-message/
  queue-prompt/steer-prompt/drain/drain-descendants/drain-children/observe-activation），
  `activation.ts` 的 `ActivationPool`/`epochStopReason`/`capture`/`ChildLock` 亦已落。
  工具侧：continuable 的「后台」走独立调度的 activation、立即返回 `started subagent <id>`；
  只有 one-shot provider 仍走 jobs 收集结果（这是端口保留的路径）。
  剩余：上游 `waitForChildren` 的服务级等待（端口以 drain + 结算观察覆盖）、`archive admission`
  已落（log §7.117）。
- [~] **Agent preset**：`preset/agent-preset-registry` 的域定义与选择面已落（payloads、
  entry-list 校验、`agentPreset` 会话投影、选择策略、display 解析、composition inventory、
  roster/resolve/document 与拒绝码、entry-list YAML 序列化、mount 与行审计、registry 服务
  （定义表、activate/退场、retain/release、select 提交、composition inventory；profile 准入与
  泄漏检测暂缺）；141 checks）。`preset/agent-preset` 插件（行 schema、注册/注销、
  `agentPreset` 投影注册，9 checks）与 Agent 绑定层（scope-parent 绑定、mount/composeFrom/
  recompose）、preset↔subagent 组合接缝（5 checks）、请求字段 `agentPreset` 与能力位、
  显式 preset 的 child mount 与 `agent-preset/selected` 记录、`agentPresets` Cordis 服务
  （158 checks）、服务→runtime 的显式 preset 组合路径（driver 端到端用例）、tool-subagent 的
  preset 选择模块（agentPreset/allowedAgentPresets、validate/assert/resolve，245 checks total）
  也已落。
  `select` 的投影状态判定与选择事件转发、mount 的泄漏检测也已落（168 checks）；standard-driver
  已挂 `agentPresets` 注册表行并在 boot 中断言（164 checks）。profile 准入做成注入 seam（`mount-preset :admission`，见 log §7.151）；
  由于 profile 行指向 Lisp 系统、没有 `package.json`，拒绝策略仍由部署方提供。
  剩余：`boot/standard-driver` 两棵配置面重对**已落**（standard 面改成 preset 行，log §7.156）；
  subagent 的 `persona`/`toolFilter` 已换成 `agentPreset`（log §7.152），模型侧按
  `allowedAgentPresets` 的选择已接上（log §7.155）。
- [x] **Settings 重写**：`settings/settings` 改成 volatile 字段的表单/编辑服务；
  `settings-file` 已**删除并入**（log §7.244）；新增 `boot/config-editor`（持久化到 profile patch）；
  旧 `settings.yaml` 一次性导入。**表单投影已落**（`schema.lisp`，见 log §7.111）；
  旧文档导入的**映射与计划**已落（log §7.231）；文档层、reconcile/render、独占创建**已并入** `settings`（log §7.232~§7.233），
  旧文档导入的判定也**已并入**（log §7.240）；**合并已完成**：旧 `settings-file` 包已删除，全部功能（文档层、reconcile/render、
  独占创建、provider 服务、旧文档导入）都在 `settings/settings` 里，驱动行用新插件名
  `settings-file`（log §7.241~§7.244）；旧文件一次性导入**已落**（log §7.157~§7.158）；`boot/config-editor` 的文档层与编辑事务已落（log §7.112~§7.113），
  profile 写锁已落（log §7.210），HMR 独占**已落**（`boot/hmr`，log §7.245）。
- [~] **Tools**：`both` 已取消（只允许 `native`/`ptc`）；`run_code` 已在启动时捕获会话目录。
  剩余：REPL 后端（`programFormat` 接缝已落，见 log §7.88）；PTC 图片子结果转 deferred 上下文
  **已落并补测**；`projectContent`/`finalizeContent` 与
  工具的 `deferLoading` 标记**已落**（见 log §7.78~§7.79），LLM 侧的 `projectToolUpdates`/
  `projectToolUpdates` 与会话侧的 `toolHistory` 折叠**均已落**（log §7.85~§7.86）；生成侧
  （agent-loop 传 `:tool-history`、`%adapter-stream` 按 `:tool-update` 投影）也已接好（log §7.87）。

## P1 基础设施

- [x] **Jobs**：`<kind>-<16 位 uuid hex>` id **已落**（`:id-mode` 默认 `random`，夹具侧
  `plug` 助手补 `sequential`，47 处硬编码 id 无需改动；见 log §7.74）；输出 ring 与非消费
  `readFrom` 已落并接入注册表（log §7.115~§7.116）；事件流**已落**（log §7.188）；`JobSpec`/`JobHandle` 的进度行与 starter handle 均已落（log §7.189~§7.190），
  producer 以 `:handle t` 选用带参 starter；`toolCall` 身份与持久生命周期记录已落
  （log §7.118）；archive admission 的数据面已落
  （log §7.117）。
- [x] **App-boot**：`config-schema/` 的投影与条目列表文档已落（log §7.120、§7.122；文档自洽自检已落（log §7.228，并据此修掉一处
  双重前缀 `$ref`，log §7.234）；递归 schema 已能投影（检出重入、记 limitation，log §7.236）；递归 schema **已落成具名 `$ref` 定义**（log §7.237）；关键字表检查**已落并有覆盖**（log §7.238~§7.239）；剩余：Ajv 级语义自检）；compatibility preflight 的行策略已落（log §7.150）；runtime resolution（去 link mode）待做；official/on-demand bundle 目录**已落**（log §7.119）；`engines.dsh` 兼容准入 + 精确版本豁免**已落**
  （log §7.114）；harness source 段已移出到 `context/harness-dev-context`。
- [x] **Plugin manager**：多 registry 回退的**计划与归因**已落（log §7.159），`already-installed` 判定已落
  （log §7.160）；剩余：GitHub 预检的决策面已落（log §7.161，剩 spawn 部分）、
  official/on-demand 安装的**目标决策**已落（log §7.184）；`waitForInstall`/取消的请求登记已落（log §7.185）；覆盖升级经 `removeBundle` 的三道闸门已落（log §7.186）；版本豁免文件的读/写决策已落（log §7.187）；CLI 启动器参数解析已落（log §7.229）；dump 的层收集与 schema 打印已落（log §7.230、§7.234）；命令面（解析/派发/拒因）已落（log §7.252）；pnpm 转发与报告打印已落（log §7.253）；spawn spec 与 `:run` 缝的接线已落（log §7.254）；剩余：在组合层挂上
  `subprocess-runtime` 与 profile 目录（组合工作，非端口代码）。
- [x] **LLM**：DeepSeek 的 api-key 与 account 两条路由的配置面已落（log §7.192~§7.193）；
  account 服务本身（令牌交换/拉取）待做，目录缓存时序已落（log §7.197）；
  拒绝面（升级/不支持/登录/配额/令牌失效）已落（log §7.196，`QUOTA` 在 `llm/src/error.lisp:70`、
  `ACCOUNT_QUOTA` 在 `llm-deepseek-account/src/admit.lisp:20`）；`GenerateOptions.messages` 接受
  `RequestUserInput`（log §7.214）；`ConfigureCall`（log §7.213）；`toolHistory`/deferred 声明由
  `llm/src/tool-updates.lisp` 覆盖（log §7.250）；adapter 已拆成 `llm-deepseek-api-key` 与
  `llm-deepseek-account` 两个系统。**端口侧无剩余**；只剩组合规则「GUI 用 adapter 必须实现
  `listModels`」，属于部署约定而非端口代码。
- [~] **User questions**（timed 工具的定义面与 `ask-timed` 前台等待已落，见 log §7.90~§7.91；
  `attachWait` 的帧协议与 `askTimed` 的等待状态机**已落**（log §7.191；
  远程流与真实计时器仍由调用方提供）：`askTimed()`/`attachWait`/`continued` 问题（投影重建、
  回答可开新 user 回合）。
- [x] **FS / spill / compaction / persona 的小对齐**：compaction 的 0.2.1 压力公式与
  `headroomTokens`/`maxTokens` 已对齐（`compaction-basic` 的 `resolved-config-headroom-tokens`）；
  spill-policy 的 retention 与插件挂钩面已落（含 `maxInlineTokens` 与图片分支，
  `spill-policy/src/index.lisp:215`）；tool-fs 四个工具开关已完成（log §7.209）；
  `read`/`read_image` 的 `<path>` 已经是后端解析后的路径（`fs-target-display-path`，
  `tool-fs/src/read-render.lisp:152`、`read.lisp:260`）。见 log §7.33~§7.35、§7.251。
- [x] **Schedule 一族**：`schedule/schedule`（输入/折叠/解码/规则/更新/视图/投递历史/运行时决策/
  服务层，log §7.166~§7.183）、`context/time-context`（log §7.162~§7.165，完整）、
  `schedule/tool-schedule`（4 个工具，log §7.175~§7.178）。剩余：真正的定时器+会话 I/O 循环、
  `ui-schedule`（客户端 UI）、standard 预置挂载。
- [~] **账号登录**：平台协议校验（origin/browser URL/headers）、PKCE 原语（SHA-256/base64url/challenge/
  state 比较）、回调校验与资料/钱包/奖励投影已落（log §7.198~§7.200）；其余：`credentials/deepseek-account`、`deepseek-account-platform`（浏览器 PKCE）、
  `llm/llm-deepseek-account`、`llm/llm-deepseek-api-key`、`web/web-deepseek-api`。
- [~] **Telemetry**：OTLP 传输设置与事件记录形状已落（log §7.205）；其余：`telemetry/otel` + `host/product-telemetry-otel`（OTLP 双通道）。
- [~] **平台/远程**：`api/job-controller` 的名单/观察帧与 `api/account-controller` 与 `api/remote-access` 的决策已落
  （log §7.201~§7.204）；其余：`api/account-controller`、`api/job-controller`、`api/remote-access`、
  `ssh/ssh-helper-runtime` 的分派决策已落（log §7.207）。
- [~] **Web provider**：`web-search-exa`（31 checks）与 `web-search-perplexity`（35 checks）已落，
  见 log §7.38、§7.39；剩余 web 搜索/抓取 seam 的 0.2.1 变更。
- [x] **`util/code-language`**：扩展名→语言表与 read card 的 `lang` 投影（593 checks）。
- [~] `util/plugin-market-index`：格式 1 校验器与安装目标已落（52 checks，见 log §7.75）；
  `engines.dsh` 的 SemVer 范围语法暂缺。
- [~] `skill/tool-workspace-dependencies`：runtime 清单校验与路径解析已落（37 checks，见 log §7.76）；
  复制/别名检查与工具本体未做。
- [~] `context/harness-dev-context`：文本常量、旧段落提取与投影 fold 已落（20 checks，见
  log §7.77）；服务注册层未做。

## P3 实验特性（按需）

`experimental/*` 新增 32 个，按价值排序：worktree（配置/请求解析、Git 命令构造与有界执行、
checkout 编排、`worktrees` 服务本体与 `tool-worktree` 工具面已落，见 log §7.44~§7.49）、
会话检索（`session-search`、`tool-session-query`、`session-inspector`、`inspector-profile`）、
Claude Code/Codex hooks（`hook-protocol` 已全落，含两桥共用的 `run-point`；CC 与 Codex 的配置解析、
payload 与 bridge 监听（CC 含 subagent 点）已落，见 log §7.40~§7.55；`claude-code-mods`（纯模块、hook 注册表、`define-mod`、派发链、engine 的 op/state、
host-op 形状、`$` API、元素词汇与 surface band 已落，见 log §7.56~§7.73；mod 装载、op 表、引擎编排、`ui.mount`、测试 kit、`claudeCodeMods` 服务已落
（log §7.94~§7.98；宿主事件桥与 fs/http/process/store 等 `$` op 待做；`session.*`/`env.*`（§7.99）与 `store.*`（§7.100）、`fs.*`（§7.101）、`http.fetch`（§7.102）、`process.run`（§7.103）、`tool.*`（§7.104）、`prompt.submit`/`command.*`（§7.105）、`ui.open/close/panes/ask`（§7.106）、会话生命周期桥（§7.107）与 prompt/turn 桥（§7.108）已落；`tools/execute` 的 tool.call 桥与结果文本持久替换已落（§7.109~§7.110）），`clock.after/every` 宿主计时器已落（log §7.92））、`webhook`（请求校验与 rule 运行时已落，见 log §7.59~§7.60；HTTP 接收待做）、
`webhook-github`（请求认证与 handler 已落，见 log §7.61~§7.62；服务器路由注册待做）、
`auto-review`（纯策略面、决策协议与请求文本渲染已落，见 log §7.66~§7.68；
LLM 调用/approval 拦截待做）、`tool-terminal`（渲染面与六个工具本体已落，见 log §7.69~§7.70）、
`session-search`（仅 profile 层，无可移植代码）、`tool-ralph`（数据契约已落，见 log §7.80；
workflow 脚本/工具定义待做））、webhook（`webhook`、`webhook-github`）、ralph（`ralph-bundle`
仅 profile 层）、常驻终端（`tool-terminal`、`terminal-bundle`）、Computer Use（`cua`、
`cua-macos`）、语音/翻译（`speech-to-text` 的录音检查与路由已落，见 log §7.81；
`speech-to-text-sensevoice`（输入检查与下载诊断已落，见 log §7.83）、
`api-speech-to-text`（请求准入已落，见 log §7.84）、`voice-input-bundle`、
`cot-translation-bundle` 待做；`translator` 的
匿名 provider 协议已落，见 log §7.82，网络调用/存储待做）、会话标题
（`session-titles-bundle`、`session-title-all-prompts-llm`）。

## P4 明确不移植

`client/*`（66 个，含新增 12 个 UI 设置页/快捷键/市场 UI/密钥遮罩）、Windows 一族
（`pwsh-*`、`win32`、`sandbox-windows-acl`）、`native/`、`apps/`、`website/`、桌面端与
Electron、`*invariant.ts` 伴随插件（上游 0.2.0 已整体删除）。

## 新增 67 包全表

非 client/experimental 的 23 个已按族列在 P0~P2；其余：client 12（P4）、experimental 32（P3）。

## 删除/合并/搬家 16 包

| 旧 | 去向 | 本仓动作 |
|---|---|---|
| `settings/settings-file` | 并入 `settings/settings` + `boot/config-editor` | [!] 重写 |
| `preset/agent-presets` | `agent-preset` + `agent-preset-registry` | [!] 替换 |
| `subagent/subagent-in-process-driver` | 撤销，fork/spawn 各自承担 | [!] 拆掉 |
| `runtime-diagnostics/invariants` | 取消，`./invariant` 导出移除 | 本仓未移植，无动作 |
| `hooks/*`、`webhook/*`、`terminal/tool-terminal`、`workflow/tool-ralph`、`session-query/tool-session-query`、`skill/skill-badge`、`session/session-title-all-prompts-llm` | 搬到 `experimental/` | 随 P2/P3 对齐路径 |
| `client/ui-settings-unarchive-sessions`、`experimental/agent-team-web-profile` | 删除 | 无动作 |

## 工作规则（每轮）

1. 一轮落一个系统（或一个契约切片），按上游包边界建 `.asd`，源码/测试/文件头注释齐全。
2. 每系统一个 FiveAM 套件，`asdf:test-system` 全绿；受影响的邻居套件一并重跑。
3. 落地后把实测数字写进 `log.md`（checks、偏差、变异检查），并把本文件对应勾掉。
4. 上游差异优先写进文件头「Differences from the original」，不留在口头。

## 最终状态（第 256 轮收尾）

**结论：目标未达成，台账保持 `[~]`。** 端口已经覆盖上游 0.2.1-rc.2 的绝大多数**决策面**，
剩余六项都不是"某个函数没写"，而是需要真实服务、组合层或 GUI 才能继续：

| 剩余项 | 缺的是什么 | 为什么不能在本仓补完 |
|---|---|---|
| Session V4 边角 | catalog 之外的少数边界 | 需要更多上游测试向量逐一核对，非阻塞 |
| `waitForChildren` | 服务级等待的循环 | 决策函数可写（§7.258 撤下的那版），但内部表示要改成显式 alist 才能验证 |
| Agent preset | preset 的 UI 面 | 需要客户端 |
| Tools 展示面 | `run_code` 之外的呈现 | 需要客户端 |
| User questions | GUI 与真实计时器 | 需要客户端与服务端会话流 |
| 账号 / Telemetry / 平台远程 | 服务端接口与 OTel SDK | 需要外部系统 |

**已验证的最终基线**（第 255~256 轮实跑）

- 伞形 `asdf:load-system "dsh"` → `DSH LOADED`，退出 0；
- `session-format-catalog`、`jobs`、以及第 255 轮列出的 20 个关键套件全部 PASSED；
- 本轮各批新增/修改的系统合计新增约 1,900 个校验（Ralph 28、browser 18、computer-use 7、
  speech 22、agent-team 106、tool-cordis 31、apps.cli 37、boot.hmr 11、plugin-manager 251、
  settings 218、schedule 283、app-boot 362 等）。

**已知的、有意不移植的边界**（文件头均有记录）：无 IANA 时区库、无 YAML 读取器、
无文件监视器、无 SEA/Landlock、无 OTel SDK、无 Node link 模式、无 hmr 的监视/模块图
（只有其独占事务契约）。

## 新目标的三类收口（第 14–36 轮）

目标：把 0.2.1-rc.2 剩余的三类非 GUI 面补齐。新增 **20 个系统 / 890 checks**，每一项都含
「决策层 + FiveAM 用例 + 邻接与伞形全绿」，并有文件头 `Differences from the original` 说明与
`log.md` 的逐批记录（§7.274–§7.296）。

| 项 | 包 | 新系统 | checks |
|---|---|---|---|
| 1 | session-query | `dsh.session-query.session-query` | 79 |
| 1 | session-query-sqlite | `dsh.session-query.session-query-sqlite` | 62 |
| 1 | session-log-export | `dsh.session.session-log-export` | 25 |
| 1 | tool-session-query | `dsh.experimental.tool-session-query` | 39 |
| 1 | workspace | `dsh.workspace.workspace` | 43 |
| 1 | workspace-changes | `dsh.deliverables.workspace-changes` | 26 |
| 1 | open-in-app | `dsh.host.open-in-app` | 17 |
| 2 | mcp-client | `dsh.mcp.mcp-client` | 119 |
| 2 | lsp / lsp-stdio / tool-lsp | `dsh.lsp.lsp`, `dsh.lsp.lsp-stdio`, `dsh.lsp.tool-lsp` | 31 / 62 / 25 |
| 2 | ssh / fs-ssh + sandbox-ssh | `dsh.ssh.ssh`, `dsh.ssh.fs-ssh` | 65 / 30 |
| 2 | acp | `dsh.acp.acp` | 28 |
| 3 | workflow-ptc | `dsh.workflow.workflow-ptc` | 60 |
| 3 | workflow | `dsh.workflow.workflow` | 17 |
| 3 | tool-workflow | `dsh.workflow.tool-workflow` | 22 |
| 3 | ptc-runtime-node | `dsh.ptc-runtime.ptc-runtime-node` | 80 |
| 3 | ptc-runtime-python | `dsh.experimental.ptc-runtime-python` | 32 |
| 1 | storage-sqlite（索引底座） | `dsh.storage.storage-sqlite` | 28 |

**口径修正（已与用户确认）**：`api/workspace-files`、`session-turn-outline`、`session-stats`、
`experimental/session-search` 的实质是 GUI 服务端/客户端投影，**不属于**非 GUI 产品核心，按既定边界处理，
不作为本目标的缺口。`api/workspace-files` 还是**宿主侧文件监视服务**（`fs/observed` → 帧），依赖
「无文件监视器」这一既有边界，故只保留说明、不移植。

**已补**：`ssh/subprocess-ssh`（第 36 轮，`dsh.ssh.subprocess-ssh`，15 checks）——env 墓碑映射与
退出事实，至此第 2 项全部收口。

**合计**：21 个系统 / 905 checks，全部 PASSED。其余缺口与第 256 轮列出的边界相同。

## 优化专项（第 1–7 轮）

在移植完成后做的一轮**代码质量**工作（不是移植缺口，记录以便回溯）：

- `util/buffer`：两个流 framer 的整块拷贝（此前逐字节 `vector-push-extend`）；
- `util/test-support`：`refusal-of` / `code-of` / `octets` / `define-test-runner`，24 个套件统一收尾；
- `util/closed-set`：闭集 + **穷尽分派**（成员没有分支就编译失败），落在 LSP 操作与 availability 上；
- 账本与渲染的三处 O(n²) 改为线性；
- 导出 `run-turn` / `turn-transcript`（同镜像宿主不再穿内部符号），并写明 `session-events` 的
  跨线程读规则。

验证：24 个系统共 940 量级 checks 全绿；伞形 `DSH LOADED`（204 asd）。
