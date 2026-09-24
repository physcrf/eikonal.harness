# Deepseek Harness 核心的 Common Lisp 移植日志

记录于 2026-09-19

## 一、项目概览

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游的包分
三层，`vendor/` 下是最底层的框架与伴生包，`packages/` 下是业务插件，本仓库目前
覆盖第一层的七个系统，并从 `packages/util`、`packages/boot`、`packages/spill`、
`packages/llm`、`packages/identity`、`packages/credentials`、`packages/settings`、
`packages/fs`、`packages/core`、`packages/session` 十处起做第二层。`vendor/` 下九个包里，
`group` 是 loader 的 `Group` 三行再导出，已随 loader 一并覆盖；只剩 `hmr` 没做，它要一个
文件监视器，而本仓库没有（建议不做，理由见第七节）。七个系统的编译单元都已写完。

`packages/util` 的十六个目录至此收束。十个已移植，三个定不移植（`brand`、
`package-manifest`、`lazy-require`），`time` 并入 `crypto`，`http-proxy` 与 `native-command`
暂缓，各自的理由见第六节。

`packages/spill` 的三个目录都已移植。`spill` 是存储接缝与抽象服务，`spill-policy`
是溢出通知的拼写与识别，`spill-local` 是落到本地文件系统的后端。两处留在上游，
`spill-policy` 的 `src/index.ts` 与 `spill-local` 的 `loader-composition.spec.ts`，
理由见第六节。

`packages/llm` 的七个目录已移植四个。`llm` 两半都已落地（3865 行），
`llm-retry` 落地了策略执行器（上游 531 行里的决策核心，插件本身要 agent 与 session 两层），
`deepseek-llm-api-extensions` 整个落地（191 行），`llm-deepseek` 整个落地
（上游 4169 行，含 `index.ts` 那 155 行的插件装配）。`token-meter`、`llm-pi-ai`、
`plugin-package-inventory-deepseek` 定不移植，理由见第六节。只剩 `invariant.ts` 的 112 行
与 `brand.ts` 的 76 行留在 `llm` 里。

`util/` 下多了一个 `json`，上游没有对应的包。它是本批为 `llm-deepseek` 造的地基：
本仓库此前只有 JSON 的校验与比较，没有读写，而两个协议都要解析响应、写出请求体。词汇与
装配半那批的落地改过 `util/values` 的一处判定，让关键字成为合法的 JSON 值，理由在第六节。

`packages/identity`、`packages/credentials`、`packages/settings` 三处为的是
把 `llm-deepseek` 的 `index.ts` 那 155 行落地——它是 Cordis 插件，要一个 credentials
服务、一个 settings 节、一个匿名用户 id 服务，三个都齐了才写得出来。identity 只有一个
目录，`anonymous-user-id` 整个落地（上游 100 行）。credentials 做了 `credentials` 这一半
（接缝与词汇表，上游 458 行），`authorization` 与 `credentials-local` 留在上游，理由见
第六节。settings 的两个目录都落地：`settings` 是接缝本身（上游 1157 行里除 `invariant.ts`
与两个 Remote 只读视图外的全部），`settings-file` 是文件后端（上游 371 行里去掉文件监视器
与 YAML 的那部分）。

`packages/fs` 的七个目录侦察完，本批落地三个。`fs` 是接缝与词汇表（上游 483 行里的
`types.ts` 与 `index.ts`），`fs-local` 是宿主文件系统后端，含 `fsio.ts` 那套免 Cordis 的
机制（上游 1246 行），`fs-observation-policy` 是观察状态策略插件（上游 159 行）。四个留在
上游：`fs-sandbox` 要 `dsh-sandbox` 与 `dsh-sandbox-policy` 两层，`tool-fs`、
`tool-fs-search`、`tool-str-replace-editor` 三个工具要 `dsh-tools`／`dsh-session`／
`dsh-attachment`／`dsh-user-approval`／`dsh-system-prompt` 与 `@vscode/ripgrep` 那个 sidecar
二进制，理由见第六节。`fs-local` 的 `win32.ts`（koffi FFI 复制 DACL、`ReplaceFileW` 发布）
与四个 `invariant.ts` 伴生件同样不移植。

`packages/core` 已动三个。`scope` 整个落地（上游 `index.ts` 204 行加 `store.ts` 267 行，
合计 471 行），它是 `core/session` 与 `core/agent` 的共同前置——两个包都要用
`scopeOf` 与 `scopeTarget` 决定「一条事件该路由给谁」。`session` 本批落地（上游八个源文件
2891 行去掉 `invariant.ts` 后的全部），它是事件溯源的那一层：只追加的事件日志、持有活
会话的内存 store，以及从日志派生出的 LLM 消息历史。持久化刻意不在里面——那是插件的
事，订阅 `session/event`、在 `session/flush` 上排空。`scope` 的两个伴生件与 `session` 的
`invariant.ts` 都留在上游，前者要 `dsh-invariants` 与它唯一消费的
`scoped-events.generated.ts`（50 行，`pnpm run gen-scoped-events` 生成的「事件名 → 路由
主体」映射），后者同样要 `dsh-invariants`。`packages/typert` 的 `protocol` 定不移植，
理由见第六节。

`core/system-prompt` 本批落地（上游 `index.ts` 638 行）。它是每次模型调用前那张提示词
的注册表：全局与按 scope 的贡献合并（近的 scope 遮蔽同名）、按一份集中分配的位次排序，
再渲染成两段面向模型的文本——提示词本身与运行时上下文快照。它的前置只有 `core/scope`、
`schemastery` 与 `cordis`（`dsh-llm` 上游是 peer，但只被类型引用，见第六节），所以它
先于 `agent` 与 `tools` 落地，是那两个包共同的依赖。上游的 `invariant.ts`（60 行）留在
上游，理由与前面几处同类；它检查的东西里唯一会造成静默错误的那条（段文本不是字符串）
改在渲染处拒绝，见第六节。

`core/agent` 本批落地（上游 1630 行），它是这一层的接缝本身：活代理注册表、代理创建工厂的
注册点、进程内的「发起者」作用域，以及代理族事件词汇表与两个从日志里读出来的纯折叠
（`foldConsumedWork`、`installModelSelection`）。它只依赖 `cordis`、`core/scope`、
`llm/llm`、`core/session` 与 `util/timeout`——`dsh-typert-protocol` 上游是 peer 而只有
一段 `ctx.inject(['typert'], …)` 用到它，那段随协议包记档不移植；`core/system-prompt`
只被类型引用，所以进的是测试系统的依赖。它的上游消费者是 `agent-loop` 与 `tools`。
`core/tools` **本批不落地**：它整包需要 `packages/ptc-runtime/ptc-runtime`（315 行）、
`packages/sandbox/sandbox`（522 行）与 `sandbox-policy`（281 行）三个尚未移植的包，
`ptc.ts` 在运行期调 sandbox 的 `approveEscalation`／`validateEscalationArgs`，而
`index.ts` 里 68 处与 PTC 相关，摘不干净。这三个包已在第 4b 批落地（见下一段），
`core/tools` 本身留作第 4c 批，理由见第六节。
`core` 剩余的四个包（`agent-loop`、`agent-default-model`、`agent-tool-presentation`、
`tools`）都留在上游，理由见第六节。

`packages/session` 的十七个目录里，上一批落地 `session-projection`。它是投影接缝的服务定义
与驱动那一半：领域包贡献一个纯同步折叠加一个可选的客户端视图，注册表订阅 `session/created`
与 `session/event`，把每条已提交事件推过每个已注册单元，并按值提供「日志派生的每会话
状态」。上游 714 行加 `types.ts` 的 24 行纯类型出口，后者是声明合并表，没有运行期对应物。
它只依赖 `core/session` 与 `schemastery`，是这一层里唯一前置全齐的包，而这一层有十一个包
（`session-projection-cache`、`session-title`、`session-stats`、`session-turn-outline`、
`session-reference`、`time-context`、`tmux-context`、`sandbox-policy`、`plan-mode`、
`permission-presets`、`agent-instructions`）要用它，所以先做它。

`session-format` 与 `session-persistence` 本批落地，两个互不依赖。前者是格式迁移那台机器
（上游 945 行）：一份「相邻版本各一条边」的声明先编译成唯一、无缺口的链，再编译成一条
有状态的流水线，物理行只读一遍就把当前事件交出去。它只依赖 `util/values`——`cordis` 上游
是 peer，但源码里一次都没 import，所以本移植也不依赖它，而 `dsh.util.json` 是为「空对象」
与那一条对象判定新加的（见第六节）。后者是持久化接缝的服务定义（上游源码 624 行，测试 1218 行
里 896 行是给后端包用的两个契约执行器）：错误词汇表、每会话句柄的契约，以及每个后端
都必须照做的存储校验——版本闸门、失败即拒的事件词汇表、追加批次的物化与连续性。它有两个
上游 peer 不进依赖：`dsh-brand` 记档不移植，`dsh-timeout` 只是 `signal` 选项的类型而本移植
从不读它。`session-format` 的下游是 `session-persistence-jsonl` 那一类后端。同层其余十四个
目录都留在上游，理由见第六节。

第 4b 批落地 `packages/ptc-runtime` 与 `packages/sandbox` 下的三个包，它们是 `core/tools`
的闭包。`ptc-runtime` 只有一个目录，整个落地（上游 `src` 315 行）：一个「跑一段模型写的
程序」的服务接缝（`run` 与 `resolve` 两个抽象方法、`language`／`isolation` 两个抽象描述
符、`executionInstructions`／`sandboxMode`／`timeout` 三个带默认值的取值器），加四张可移植
标识符排除表——后端 import 而不是各自重声明，因为「一个后端上合法的名字在另一个上也合法」
这个承诺只有一张共享表才兑现得了。`types.ts` 那 162 行是纯类型层，没有运行期对应物。
`sandbox-policy` 整个落地（上游 281 行）：沙箱回退的单一所有者——文件效果模式、`workspace-write`
的根、以及按会话的覆盖套件，三处执行后端读的是同一份已解析策略。它的 `invariant.ts`（43 行）
与伴生 spec（53 行）不移植，理由与前面几处同类。`sandbox` 整个落地（上游 522 行，四个运行期
文件）：escalation 的严格加宽阶梯与审批编排、writable-root 推导、runner 失败归因与拒绝签名
匹配，全部是两个执行族（bash 与 fs）共用的那一份，`dsh-session` 只被类型引用所以不进依赖。
三个包合计上游 1118 行源码加 800 行测试。`core/tools`（上游 `src` 与 `tests` 合计 14532 行）
比这三个加起来还大一个量级，且反过来依赖这三包，所以单列第 4c 批。

第 4c 批从 `packages/interaction/user-approval` 开始，本批只落地这一个包（上游 `index.ts`
303 行）。它是审批接缝本身：把「这次工具调用要升级权限」变成一次会话内的请求，按会话策略
决定是问人还是直接拒，并把每次提问与每次裁决都写进会话日志，日志因此是这条通道的唯一账本。
它的前置全在已落地的包里（`core/session`、`core/agent`、`core/scope`、`core/system-prompt`、
`llm/llm`、`util/timeout`、`util/crypto` 与 `schemastery`），所以是 4c 里唯一能先做的一个。
它的 `types.ts`（91 行）是纯类型层，`invariant.ts`（112 行）与两个伴生 spec 不移植，理由与
前面几处同类。落地之后 `core/tools` 的运行期前置已经全齐：`package.json` 里另外两个本仓没有
的名字（`dsh-brand`、`dsh-invariants`）经复核都只是类型引用或恒等转型，记档不移植，见第六节。

`core/tools` 本身太大，按文件层次切三小批。4c-2a 落地**schema 层**：`json-schema.ts`
（656 行，那个被强制的 JSON Schema 子集）与 `schema.ts`（617 行里的作者侧 DSL 编译器，去掉
`defineTool`）。`defineTool` 留下一批，它返回的是 `index.ts` 的 `ToolDefinition`，而四份用到它的
spec 是 `tools.spec`／`ptc.spec`／`execution-signal-types.spec`／`py-types.spec`，
`schema.spec.ts` 一次都没用。4c-2a 上游 1273 行源码（去掉 `defineTool` 那段约 155 行）、660 行
测试，落地 CL 侧 808 行源码、636 行测试，30 个用例 / 173 个 check。

4c-2b 落地同一支下游的 **codegen 层**：`ts-types.ts`（317 行）与 `py-types.ts`（818 行），两者
生成的都只是喂给模型的 SDK 文本，运行期 import 也只有 `assertSupportedJsonSchema` 一个符号。
难处全在 py-types 的标识符判定：它要问 `\p{XID_Start}`／`\p{XID_Continue}` 并要 NFKC 稳定，
而 SBCL 只给 NFKC，前两者由 general-category 加 `Other_ID_*` 与 U+200C/200D 推导（见第六节）。
上游两个文件合计 1135 行源码、1402 行测试；CL 侧是 `ts-types.lisp` 292 行＋`py-types.lisp`
708 行，两个测试文件 977 行，另有共用的 `suite.lisp` 夹具与 `.asd`／`package` 的扩充。
本系统两批合计现为 1881 行源码、1642 行测试，93 个用例 / 473 个 check。

4c-3 在同一个系统里补上 `core/tools` 的**运行期层**（`index.ts` 的工具注册表与六段执行管道、
`ptc.ts` 的 `run_code` 桥接、`testing.ts` 的夹具工厂，以及 `schema.ts` 随它一起落地的
`defineTool`），本系统因此涨到 4382 行源码、4531 行测试、226 个用例 / 2005 个 check（见下表与
第七节）。

4d 落地 `core` 剩下的两个小组件。`agent-tool-presentation`（上游 `index.ts` 72 行）是预设携带的
那一行：声明自己 scope 里的工具以 `native`／`ptc`／`both` 哪种形态给模型看，`native` 直接改呈现，
`ptc`／`both` 先等 `ptc-runtime` 服务到位再改，所以在不组合 PTC runtime 的部署里也能以 `native`
挂上。`agent-default-model`（上游 `index.ts` 109 行）是默认模型选择：一个不依赖任何 Host 的
Service，组合入口是基座，挂了 settings 就实时读用户层，provider 脱落时回落到入口。两个的前置全齐
（`cordis`、`schemastery`、`core/tools`／`core/agent`、`settings` 与 `ptc-runtime`），合计上游
181 行源码、229 行测试；CL 侧 294 行源码、439 行测试，12 个用例 / 20 个 check。落地之后 `core`
只剩 `agent-loop`（上游 `src` 2469 行、`tests` 13266 行）：它的 src 前置也已全齐，卡住的是测试面
对未移植包（`session-persistence-jsonl` 后端、subagent 族、`schedule`、`file-reference-local`、
`testkit`、`llm-pi-ai`、`invariants`）的依赖，单独成批。

5a 开始 `core` 最后的一个包 `agent-loop`（上游 `src` 2469 行、`tests` 13266 行），它按文件切五批
落。5a 落**投影层**：`runtime-context.ts`（159 行）的两张投影（系统提示词那条的节点归一，与运行时
上下文快照的保留判断）、`inbox.ts`（244 行）的收件箱投影定义与命令门面，以及 `constants.ts`
（6 行）的一个默认值。这三份是纯同步折叠，没有事件循环要对付，前置也全齐：`llm` 的消息构造器与
读取器、`session` 的 surface 与事件读取、`session-projection` 的注册与状态读取、`agent` 的 inbox
契约与事件派发。CL 侧 578 行源码、455 行测试，8 个用例 / 39 个 check。余下四批是流层
（`assistant-stream`）、调度层（`tool-calls`）、驱动层（`agent`）与工厂服务层（`index`）。

5b 落**流层**：`assistant-stream.ts`（140 行）的 `AssistantStreamAttempt`——一次模型尝试的两份
折叠（活的帧与持久的紧凑流，都由同一次 push 喂）与两步结算（提交或放弃）。它只坐在 `llm` 的
累加器与装配器上，没有别的接缝；`Date.now()` 用 `cosmokit:now-milliseconds`。CL 侧 157 行源码、
164 行测试，6 个用例 / 28 个 check。余下三批是调度层、驱动层与工厂服务层。

5c 落**调度层**：`tool-calls.ts`（290 行）的 `executeToolCalls`——一步助手回复里的工具调用按**活的**并发
模式分组：独占调用自成一障，并行调用成一组并在启动前重新分类，结果一律按模型序提交，取消为跳过的
调用补上合成结果。CL 侧 264 行源码、218 行测试，7 个用例 / 32 个 check。余下两批是驱动层
（`agent`）与工厂服务层（`index`）。

| 系统 | 对应上游 | src | tests | checks |
|---|---|---|---|---|
| `cordis/` | `vendor/cordis` | 2680 行 | 1845 行 | 412 |
| `schemastery/` | `vendor/schemastery` | 1455 行 | 527 行 | 204 |
| `cosmokit/` | `vendor/cosmokit`（子集） | 421 行 | 280 行 | 104 |
| `cordis-loader/` | `vendor/loader` | 1711 行 | 852 行 | 145 |
| `cordis-include/` | `vendor/include` | 470 行 | 336 行 | 40 |
| `cordis-timer/` | `vendor/timer` | 386 行 | 259 行 | 30 |
| `cordis-logger-console/` | `vendor/logger-console` | 182 行 | 196 行 | 23 |
| `util/atomic-write/` | `packages/util/atomic-write` | 278 行 | 255 行 | 28 |
| `util/values/` | `packages/util/values` | 256 行 | 232 行 | 78 |
| `util/crypto/` | `packages/util/crypto` | 145 行 | 136 行 | 37 |
| `util/timeout/` | `packages/util/timeout` | 406 行 | 410 行 | 88 |
| `util/home-paths/` | `packages/util/home-paths` | 167 行 | 135 行 | 32 |
| `util/launch-environment/` | `packages/util/launch-environment` | 185 行 | 181 行 | 34 |
| `util/chunked-list/` | `packages/util/chunked-list` | 131 行 | 141 行 | 224 |
| `util/deque/` | `packages/util/deque` | 142 行 | 112 行 | 167 |
| `util/workspace-path/` | `packages/util/workspace-path` | 381 行 | 289 行 | 125 |
| `util/output-retention/` | `packages/util/output-retention` | 450 行 | 381 行 | 91 |
| `llm/llm/` | `packages/llm/llm` | 4031 行 | 2912 行 | 623 |
| `llm/llm-retry/` | `packages/llm/llm-retry`（决策核心） | 301 行 | 386 行 | 69 |
| `llm/deepseek-llm-api-extensions/` | `packages/llm/deepseek-llm-api-extensions` | 311 行 | 232 行 | 30 |
| `util/json/` | 上游没有，本批新增 | 580 行 | 321 行 | 202 |
| `llm/llm-deepseek/` | `packages/llm/llm-deepseek` | 6153 行 | 2611 行 | 485 |
| `boot/app-boot/` | `packages/boot/app-boot` | 1899 行 | 1339 行 | 246 |
| `boot/cmdline/` | `packages/boot/cmdline` | 123 行 | 110 行 | 11 |
| `boot/plugin-manager/` | `packages/boot/plugin-manager` | 406 行 | 296 行 | 121 |
| `spill/spill/` | `packages/spill/spill` | 190 行 | 92 行 | 12 |
| `spill/spill-policy/` | `packages/spill/spill-policy` | 190 行 | 103 行 | 25 |
| `spill/spill-local/` | `packages/spill/spill-local` | 862 行 | 901 行 | 94 |
| `identity/anonymous-user-id/` | `packages/identity/anonymous-user-id` | 192 行 | 218 行 | 12 |
| `credentials/credentials/` | `packages/credentials/credentials` | 518 行 | 399 行 | 79 |
| `settings/settings/` | `packages/settings/settings` | 1360 行 | 979 行 | 126 |
| `settings/settings-file/` | `packages/settings/settings-file` | 343 行 | 456 行 | 50 |
| `fs/fs/` | `packages/fs/fs` | 752 行 | 332 行 | 37 |
| `fs/fs-local/` | `packages/fs/fs-local` | 1503 行 | 1768 行 | 371 |
| `fs/fs-observation-policy/` | `packages/fs/fs-observation-policy` | 237 行 | 348 行 | 41 |
| `core/scope/` | `packages/core/scope` | 466 行 | 599 行 | 83 |
| `core/session/` | `packages/core/session` | 3200 行 | 3399 行 | 1179 |
| `session/session-projection/` | `packages/session/session-projection` | 806 行 | 929 行 | 85 |
| `core/system-prompt/` | `packages/core/system-prompt` | 839 行 | 1313 行 | 161 |
| `session/session-format/` | `packages/session/session-format` | 1327 行 | 864 行 | 123 |
| `session/session-persistence/` | `packages/session/session-persistence`（去掉两个共享夹具） | 820 行 | 379 行 | 61 |
| `core/agent/` | `packages/core/agent` | 1350 行 | 924 行 | 103 |
| `ptc-runtime/ptc-runtime/` | `packages/ptc-runtime/ptc-runtime` | 392 行 | 267 行 | 44 |
| `sandbox/sandbox-policy/` | `packages/sandbox/sandbox-policy` | 390 行 | 478 行 | 43 |
| `sandbox/sandbox/` | `packages/sandbox/sandbox` | 809 行 | 586 行 | 100 |
| `interaction/user-approval/` | `packages/interaction/user-approval` | 383 行 | 793 行 | 94 |
| `core/tools/` | `packages/core/tools`（4c-2a schema 层＋4c-2b codegen 层＋4c-3 运行期层） | 4382 行 | 4531 行 | 2005 |
| `core/agent-tool-presentation/` | `packages/core/agent-tool-presentation` | 110 行 | 271 行 | 13 |
| `core/agent-default-model/` | `packages/core/agent-default-model` | 184 行 | 168 行 | 7 |
| `core/agent-loop/` | `packages/core/agent-loop`（5a 投影层＋5b 流层＋5c 调度层） | 1024 行 | 980 行 | 99 |
| 合计 | | 46279 行 | 36851 行 | 8696 |

`vendor/` 的六个系统一个平级目录，`packages/` 的按上游路径镜像，如
`util/atomic-write/`、`boot/app-boot/`、`llm/llm/`。各有自己的 `.asd` 与 FiveAM 套件。
仓库根在 `dsh/`，
`deepseek-harness/` 是上游参考副本，与 `.trae/` 一同排除在版本控制之外。**它钉在
`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**：§一与 §六 里每一处「上游 N 行」都是这个
版本下 `wc -l` 出来的，换版本就要重新核。这个版本号是 2026-09-24 补记的——那份副本在
环境重建时丢过一次，而当时没有任何一处记着它是哪个版本，是靠十几个行数（`core/tools/src/
index.ts` 1955、`tools.spec.ts` 2827、`core/agent/src` 1630、`core/session/src` 去
`invariant.ts` 后 2891、`session-format/src` 945、`sandbox/src` 522、`sandbox-policy/src`
281、`ptc-runtime/src` 315、`user-approval/src/index.ts` 303……）逐个对上才找回来的，故把
它钉在这里。现在这份是在该 tag 上的 depth-1 克隆（158M，只带一个提交的历史；先前的
131M 是带完整历史的那份）。要更早的版本得 `git fetch --unshallow` 或另取。

### packages 层的命名约定

上游包名是 npm 标识符，且不统一。`packages/util/atomic-write` 叫
`@deepseek-ai/dsh-atomic-write`，而 `packages/util/values` 叫
`@deepseek-ai/dsh-util-values`，`crypto` 也带 `util-` 中缀。本移植按**目录路径**
取名，不看 npm 名，于是两个都落在 `dsh.util.` 前缀下。

| 用途 | 格式 | 例 |
|---|---|---|
| CL 包名 | 点号，`dsh.` 前缀 | `dsh.util.atomic-write` |
| ASDF 系统名 | 与包名同形 | `dsh.util.atomic-write` |
| 目录 | 上游路径 | `util/atomic-write/` |

最初想把 ASDF 名写成斜杠形 `dsh/util/atomic-write`，实测走不通，**这不是偏好问题**。

- ASDF 的 source-registry 按 `**/<name>.asd` 通配搜索，斜杠名要求 `.asd` 落在相对
  树根的镜像路径 `dsh/util/atomic-write.asd`，即根上得有一个 `dsh.asd` 定义 primary
  系统 `dsh`，否则报 `MISSING-COMPONENT`。那等于为每一层目录都造一个空系统。
- 更要紧的是 quicklisp。`~/.quicklisp/quicklisp/local-projects.lisp` 的
  `find-system-in-index` 用 `(string= system (pathname-name namestring))` 匹配，
  只比 `.asd` 的 basename。于是 `ql:quickload "dsh/util/atomic-write"` 永远找不到，
  只有 `dsh.util.atomic-write` 可以。

排查时一度得到互相矛盾的结果，原因是 ASDF 的 source-registry 缓存
（`~/.cache/common-lisp/**/source-registry*`）在两次实验之间没有失效，删掉后才复现
一致。`util/atomic-write.asd` 与根上的 `dsh.asd` 两个试验产物已删。

## 二、Cordis

插件框架核心。上游 9 个文件里有一个是 barrel `index.ts`，实际模块 8 个，本移植
编译成 9 个源文件，barrel 的角色由 `package.lisp` 承担。

| 源文件 | 行数 | 对应原版 | 职责 |
|---|---|---|---|
| `src/package.lisp` | 102 | `index.ts` | 包定义、191 个导出符号、全局量的类型声明 |
| `src/utils.lisp` | 355 | `utils.ts` | 条件体系、`disposable-list`、跨模块数据结构、MOP 包装 |
| `src/fiber.lisp` | 483 | `fiber.ts` | 插件生命周期状态机、effect 注册与逆序释放 |
| `src/context.lisp` | 322 | `context.ts` | 依赖容器、context 继承与隔离域、改挂父 |
| `src/reflect.lisp` | 207 | `reflect.ts` | 服务注册表、accessor、mixin、可用性通知 |
| `src/events.lisp` | 273 | `events.ts` | 五种派发模式、监听器生命周期 |
| `src/logger.lisp` | 370 | `logger.ts` | 消息缓冲、exporter、256 色格式化 |
| `src/service.lisp` | 216 | `service.ts` | 服务基类、配置合并与拦截 |
| `src/registry.lisp` | 340 | `registry.ts` | 插件注册、形态解析、`defplugin` / `defservice` |

依赖 `("alexandria" "serapeum" "cl-ppcre" "trivia" "closer-mop")`，测试侧另加
`fiveam`。`serapeum` 压到只有两处调用。`closer-mop` 也是显式依赖，`cordis` 与
`schemastery` 用它做 MOP 的八处调用，先前直连 `sb-mop` 并配 `#-sbcl` 守卫。
`cordis-timer` 的 `sb-ext:make-timer` 是有意保留的 SBCL 直连。

### 六处重写

1. **Proxy 层取消**。原版用 Proxy 把属性访问劫持成 `context.events` / `ctx.foo`，
   本移植改成显式穿参 `(context-get ctx 'events)`。代价是调用点啰嗦，收益是调用
   关系完全可见。配套地 `@Inject` 装饰器不移植，因为「延迟到服务可用」的语义在
   CLOS 下没有对应物（服务是读出来的，不是注入字段），只保留依赖声明的作用。

2. **Promise 链换成显式状态机**。`fiber-drive` 用一个 driver 循环处理
   pending / active / failed 的迁移与重入，取代原来的 `.then()` 链。这同时解决了
   原版里 effect 重入的坑。

3. **插件元数据挂名字符号**。JS 可以 `Object.assign(fn, {...})` 给函数挂属性，
   CL 函数不能，所以 `defplugin` / `defservice` 把元数据注册在名字符号上。
   `context-plugin` 接受名字、函数、CLOS 类与 `object-plugin` 实例四种形态。

4. **失败用条件而不是字符串**。原版只有 `INACTIVE_EFFECT` 一个错误码，其余全是
   带消息的裸 `Error`。这里统一成条件族，调用方按 `cordis-error-code` 分派而不是
   匹配消息文本。

   | 条件 | code | 基类 |
   |---|---|---|
   | `inactive-effect-error` | `:inactive-effect` | `cordis-error` |
   | `invalid-effect-error` | `:invalid-effect` | `cordis-error` |
   | `invalid-plugin-error` | `:invalid-plugin` | `cordis-error` |
   | `validation-error` | `:invalid-config` | `cordis-error` |
   | `aggregate-error` | `:aggregate` | `cordis-error` |
   | `cannot-get-error` | `:cannot-get` | `property-error` |
   | `cannot-set-error` | `:cannot-set` | `property-error` |
   | `duplicate-property-error` | `:duplicate-property` | `property-error` |
   | `duplicate-service-error` | `:duplicate-service` | `property-error` |

   后四个继承 `property-error`，共享 `property-error-name` 读出出错的名字。

5. **跨模块数据结构集中在 `utils.lisp`**。`prop`、`impl`、`plugin-spec` 三个 struct
   定义在最先编译的 `utils.lisp`，而不是挨着各自的拥有者。原因是 `context.lisp`
   在 `reflect.lisp` 编译前就要读 `prop` / `impl`，`service.lisp` 在 `registry.lisp`
   编译前就要读 `plugin-spec`。**这一处安放之后，全部源文件都能按依赖顺序编译，
   不需要任何前置函数声明**，原先 `package.lisp` 里约 250 个名字的 `ftype` 表与
   整块 `notinline` 都删掉了。实测 `undefined function` 类警告为 0。

6. **`events-parallel` 保持顺序执行**。原版 `events.ts` 是
   `await Promise.allSettled(dispatch(...).map(async cb => cb(...)))`，那个 `map`
   本身是同步跑完的。监听器体没有 await 点，就是一个跑完再跑下一个，`allSettled`
   只负责收集失败。

   上游的实际用法支持这个判断。生产代码里 `ctx.parallel(` 只有一处真调用
   （`message-feedback/src/index.ts` 派发 `feedback/committed`），另两处命中是文档
   字符串和注释。挂在 parallel 事件上的监听器全是同步函数，20 个生产插件的
   `apply` 体里也只有 1 个是 `async`。

   | 事件 | 监听器 | 是否 async |
   |---|---|---|
   | `feedback/committed` | `session-telemetry-otel/src/index.ts` | 否 |
   | `session/flush` | `session-telemetry/src/coordinator.ts` | 否 |
   | `session/flush` | `session-persistence-jsonl/src/storage.ts` | 否 |

   所以 `parallel` 在这个代码库里实际承担的是**错误聚合**而不是并行。调用点也是
   这么用的，`message-feedback` 把 AggregateError 捕获后降级成一条 warn 日志，
   OTel 的测试特意注册一个会抛的监听器来验证聚合路径。**错误聚合是必须保留的
   契约，执行顺序不是。**

   引真线程不是还原语义，而是引入原版不可能出现的非确定性，故不引入
   bordeaux-threads / lparallel。触发条件见第六节。

另外两处。context 继承用 CLOS `:initarg` 加 `initialize-instance :after` 复制父槽，
`isolate` 与 `intercept` 两张表永不继承。`disposable-list` 改成「一格一元素的链表
加值到格的哈希」，删除是 O(1) 且天然保插入序。

### 三处未采纳

理由是实测而非偏好。

- **uiop**。它的 `split-string` 无法把 CRLF 当作单个换行，传
  `:separator '(#\Newline #\Return)` 对 `"a\r\na\r\n"` 给出 `("a" "" "a" "" "")`，
  不传则把 `\r` 留在元素尾部。
- **trivia 的 `type` pattern**。它 intern 在 `trivia.level2.impl`，不是 `:trivia` 的
  导出符号，用它等于依赖 trivia 内部实现，故用公开的 `guard` 加 `typep`。
- **bordeaux-threads / lparallel**。理由见上面第 6 条。

## 三、Cosmokit

上游 6 个模块 477 行，本移植只取有调用者的部分，array / string 两个模块等有调用者
再说。上游不含任何依赖，这一取舍让它保持无依赖。

schemastery 用到的是 `isNullable`、`isPlainObject`、`clone`、`deepEqual`、
`filterKeys`、`valueMap`、`pick` 与 `Binary` 的四组编解码。后者在这里是
`(unsigned-byte 8)` 向量，上游的 ArrayBuffer 与视图两种形态在此合一，于是
`binary-from-source` 无事可做，不再需要切片。

`clone` 与 `deep-equal` 需要手工实现，代价是上游用 Map 保存已访问节点的环检测
没有了。**配置数据成环是病态输入，故直接递归，不保存环。**

**`plist-value` 是新增的**。上游在 `deepEqual`、`pick`、`filterKeys` 里直接写
`data[key]`，那是语言内建，没有对应的库函数可译，所以补这一个访问器。它与 `getf`
的差别是键按 `equal` 比较，因此字符串键也能用。

`Time` 命名空间只落了两个成员，`template` 与 `format`，另加 `to-digits` 与六个
单位常量。依据是把整棵上游树检索一遍的结论：**`Time` 的十五个成员里，全仓库只读
了这两个**，都来自 `logger-console` 的渲染器。`parseTime`、`parseDate`、
`getDateNumber`、`fromDateNumber` 与两个时区访问器一处调用也没有，因此不移植，其中
`parseDate` 还要另作决定（见第七节）。这一条也解掉了依赖问题：`parseTime` 是唯一
需要正则的成员，它不做，cosmokit 的无依赖就保住了。

`template` 的本地时间取自 `decode-universal-time` 的缺省时区，而不是上游那个缓存
在模块变量里的 `getTimezoneOffset()`。上游缓存它，是因为有 `setTimezoneOffset`
要改；既然那个 setter 没有调用者，每次问宿主机既更简单，也能跟着夏令时走。

`now-milliseconds` 是第二个新增。上游随处可用的 `Date.now()` 在 CL 里没有名字，
而导出器构造与 `template` 的缺省值都需要一个。

## 四、Schemastery

上游 `vendor/schemastery/src/index.ts` 单文件 902 行，全量移植，除 `schema-date`
一处（已定不移植，见第六节）。

核心是一个**可调用的 CLOS 实例**。原版依赖 JS「函数也是对象」这一点，于是
`schema(data)` 做校验而 `schema.meta` / `schema.inner` 描述节点。CL 的对应物是
`funcallable-standard-class`，`(funcall schema data)` 做校验，槽位装原来字段装的
东西。类型名一律用关键字，resolver 与 formatter 两张表都以它为键。

配置数据在这里是 plist、数组是向量，与 cordis 已经传的形态一致。类型集共 17 个，
`any`、`never`、`const`、`string`、`number`、`boolean`、`bitset`、`function`、
`is`、`array`、`dict`、`tuple`、`object`、`union`、`intersect`、`transform`、`lazy`，
另加由此组合出的 `natural`、`percent`、`regexp`、`array-buffer`。

### 与 cordis 的接缝

cordis 的 config 槽收任何「答 `(VALUES CONFIG ISSUES)`」的函数，这正是
`schema-validate` 的形状，所以 schema 能直接插进插件的 config 位置。三处用例
（`cordis/tests/config.lisp`）把它跑通了，包括默认值填充与失败时 issue 的消息和
路径都完整传到 cordis 自己的条件里。

注意 schema 本身不能直接当 validator。`(funcall schema config)` 只答一个值，
校验失败会抛条件而不是交出 issues，那样 cordis 就构造不出带 issues 的自己那个
条件。要经 `schema-validate`。

### 偏离上游之处

| 项 | 说明 |
|---|---|
| 对象与数组的表示 | 对象是 plist，数组是向量。键是符号而非字符串，类型名是关键字 |
| 空对象与 NIL | 二者同为 NIL。第五节记了这条带来的一个真缺陷 |
| `schema-dict-entries` | 原版 `Schema.dict` 工厂与 `schema.dict` 字段同名，CL 无法靠调用位置区分，读取器让步改名 |
| `schema-pattern` | 收 `(source flags)` 而非 RegExp 对象，因为没有对象能把 pattern 反读出来 |
| `schema-regexp` | 产出 cl-ppcre scanner，且去掉 `is(RegExp)` 分支。scanner 就是函数，无法与普通函数区分 |
| `schema-to-json` | 返回 JSON.stringify 本会产出的那个结构，不是 JSON 字符串 |
| 错误消息 | 数据按 Lisp 语法打印，上游用 JSON.stringify |
| `deprecated` / `experimental` | 不再写进基座的徽章表。上游把徽章推入基座也持有的那个数组，是别名 bug，没照抄 |
| `schema-set` | 只影响被调用的那个 schema。上游与副本共享 dict，故其 set 会被副本感知 |
| transform 回调 | 收一个参数。上游声明两个却在运行时只传一个，CL 的元数是硬契约 |
| resolve 的第二个值 | 不写回输入。没有任何 resolver 会读回它，所以那步写入不可观测 |
| `deep-equal` 的 strict | 惰性。null 与 undefined 在这里是同一个值，该标志无法改变任何答案 |
| `schema-resolve` 的 strict | 第 4 个参数的含义是「不合并未声明的键」，不是 zod `.strict()` 的「拒绝未声明的键」。所以上游用 `.strict()` 的地方，本移植里未声明的键是被**丢弃**而不是报错，这是库的固有限制 |
| 数值边界 | 界缺失时跳过比较，不代入无穷。答案对每个输入都相同 |
| `clone` 与 `to-json` | 不保留数据里的环；schema 自身的环由 uid 登记处理 |

## 五、验证

**冷缓存全量构建**。删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后从零编译。

```
cosmokit            104/104
schemastery         204/204
cordis              412/412
cordis-loader       145/145
cordis-include       40/40
cordis-timer         30/30
logger-console       23/23
atomic-write         28/28
values               78/78
crypto               37/37
timeout              88/88
home-paths           32/32
launch-environment   34/34
chunked-list        224/224
deque               167/167
workspace-path      125/125
output-retention     91/91
app-boot            246/246
cmdline              11/11
plugin-manager      121/121
spill                12/12
spill-policy         25/25
spill-local          94/94
llm                 623/623
llm-retry            69/69
api-extensions       30/30
json                202/202
llm-deepseek        485/485
anonymous-user-id    12/12
credentials          79/79
settings            126/126
settings-file        50/50
fs                   37/37
fs-local            371/371
fs-observation-policy 41/41
core.scope           83/83
core.session       1179/1179
session-projection    85/85
system-prompt       161/161
session-format      123/123
session-persistence  61/61
core.agent          103/103
ptc-runtime          44/44
sandbox-policy       43/43
sandbox             100/100
user-approval        94/94
core.tools         2005/2005
agent-tool-presentation  13/13
agent-default-model       7/7
agent-loop               99/99
```

8696 个 check 全部通过，`Fail: 0`、`Skip: 0`，五十个系统各自 `PASSED`。

5c 在同一个系统里补上**调度层**（`tool-calls`），CL 侧源码从 753 涨到 1024 行、测试从 619 涨到
980 行、check 从 67 涨到 99（新增 7 个用例、32 个 check）。单独冷编译过，零 warning、零 note、零
「未定义函数」，随后删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后**冷构建**重跑，50 个系统、
8696 个 check 一条不落。**这一批没有改动任何别的系统的源码**：合计 8664 → 8696。

5b 在同一个系统里补上**流层**（`assistant-stream`），CL 侧源码从 578 涨到 753 行、测试从 455 涨到
619 行、check 从 39 涨到 67（新增 6 个用例、28 个 check）。单独冷编译过，零 warning、零 note、零
「未定义函数」，随后删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后**冷构建**重跑，50 个系统、
8664 个 check 一条不落。**这一批没有改动任何别的系统的源码**：合计 8636 → 8664。

**冷构建在满载编译时偶发把 `cordis-timer` 报红**（到 5c 为止共 6 次删 fasl 的冷构建里 2 次——4d
与 5b 各一次），每次复跑都绿，单独跑该系统也绿。该系统是计时套件，上一节已记过它的根因（`%now`
的浮点压缩）与「修后四种开工时间各 12 次无一早于标称值」，但 `ticker` 与 `timer-wait` 的断言
仍然没有余量，满载编译时机器一忙就可能踩线。**与本批目录无关**，记在这里是为了下次看见它不再
排查一遍。

5a 新增 `core/agent-loop` 一个系统（投影层）：`runtime-context`、`inbox`、`constants` 三个文件，
CL 侧 578 行源码、455 行测试，8 个用例 / 39 个 check。单独冷编译过，零 warning、零 note、零
「未定义函数」，随后删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后**冷构建**重跑，50 个系统、
8636 个 check 一条不落。**这一批没有改动任何别的系统的源码**：49 个系统不变，合计 8597 → 8636。

4d 新增 `core` 的两个小组件：`agent-tool-presentation`（上游 `index.ts` 72 行）与
`agent-default-model`（上游 `index.ts` 109 行），CL 侧合计 294 行源码、439 行测试，12 个用例 /
20 个 check（13 与 7）。两个都单独冷编译过，零 warning、零 note、零「未定义函数」（单系统脚本：
先按仓库里的每个 `.asd` 把目录压进 `asdf:*central-registry*`，再 `asdf:load-system … :force t`），
随后删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后**冷构建**重跑，49 个系统、8597 个 check
一条不落。**这一批没有改动任何别的系统的源码**，所以全量数字只由这两个系统推动：47 个系统不变，
合计 8577 → 8597。

4c-3 在同两个文件里补上 `core/tools` 的**运行期层**（`index.ts` 的工具注册表与执行管道、
`ptc.ts` 的 `run_code` 桥、`testing.ts` 的夹具工厂、以及 `schema.ts` 一直没有落地的
`defineTool`），源码从 1881 行涨到 4382 行，测试从 1642 行涨到 4531 行，check 从 473 涨到
2005（新增 133 个用例、1532 个 check），并给这个系统补了十一个运行期依赖（`cordis`、
`schemastery`、`util/timeout`、`core/scope`、`core/system-prompt`、`core/session`、
`core/agent`、`sandbox`、`sandbox-policy`、`ptc-runtime`、`user-approval`）。**这一批没有改动任何
别的系统的源码**，所以全量数字只由这一个系统推动：46 个系统不变，`core/tools` 一个系统的 check
从 473 变成 2005，合计 7045 → 8577。`core/tools` 单独冷编译零 warning、零 note、零「未定义
函数」，随后删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后**冷构建**重跑，47 个系统、8577 个
check 一条不落。

4c-2a 新增 `core/tools` 一个系统（schema 层），4c-2b 在同一个系统里补上它的 codegen 层，并改了
`util/json` 写字符串的那一处（见第六节）；上一批新增的是 `interaction/user-approval`。除这两个
系统外，其余四十五个系统的源码未改动。**4c-2b 为这两处删过 fasl 缓存**：`core/tools` 单独冷
编译过，473 个 check 全过，零 warning、零 note、零「未定义函数」，`util/json` 也同样干净。
全量 7045 个 check 是随后删掉整个本项目在 `~/.cache/common-lisp` 下的 fasl 后**冷构建**重跑确认
的，四十七个系统一条不落。

**这一批顺手更正了上面那张表的行数**：核对时发现 11 行的 src 或 tests 与磁盘上的实际行数
不符（`cordis`、`schemastery`、`cordis-timer`、`util/atomic-write`、`util/crypto`、
`llm/llm-deepseek`、`boot/app-boot`、`identity/anonymous-user-id`、`settings/settings`、
`session/session-projection`、`sandbox/sandbox-policy`）。两处短少要分开看：那些**行**本身
比磁盘少 35 行 src 与 45 行 tests，而 `合计` 行又比那些行少 62 行 src 与 22 行 tests，
所以相对磁盘一共少 97 行 src 与 67 行 tests。原因是那些包落地后又被后续批次改过（例如
`sandbox-policy` 的收尾修复给它的 `suite.lisp` 加了 18 行，`cordis` 在 CLOS 复查里加了
12 行，见第七节），而表里的数字停在落地那一刻，`合计` 行则停得更早。现在每一行都按
`wc -l` 重新核过，`合计` 与三列各自的和也对得上。check 那一列本来就是对的。

全量冷构建里有 **6 处既有的 style warning**，都在本批未改动的文件里：
`llm/llm/src/service.lisp`（`SERVICE` 定义未用）1 处、
`llm/llm-deepseek/src/messages-images.lisp`（`FILES`）1 处、
`spill/spill-local/src/cleanup.lisp`（`MODE`）1 处、
`spill/spill-policy/tests/notice.lisp`（`INDEX` 被声明为 ignore 却又被读写）3 处。它们与本批的
目录无关，单独
`asdf:compile-system` 就能复现。记在这里是因为本批的核对方式正是「删缓存全量重编译」，
免得下次看见它们再排查一遍。**上一批记的是「一处」，那是错的**：当时读的是
`grep … | head -30` 的输出，后面的命中被截掉了。**这一批的清单是逐行核过的**：上一批把
`cleanup.lisp` 记成 4 处、漏了 `spill-policy/tests/notice.lisp` 那 3 处，两处相加恰好还是 6，
所以总数对而分布错。**4c-2b 按同一方式复核了这份清单：条数与分布都不变，没有一条来自
`core/tools` 或 `util/json`（两处单独冷编译都是零）**。

**note 那一段的记载也是错的，这里更正。** 前面几批写的「十五个系统一条也没有」一路加到
「三十七个系统一条也没有」，都只对当时那一批新增的系统成立，而全量冷构建其实一直有 **4 条
`deleting unreachable code`**，都在本批未改动的文件里：`llm/llm-deepseek/src/chat-serialize.lisp`
的 `SERIALIZE-REQUEST` 与 `SERIALIZE-REQUEST-WITH-IMAGES` 各 1 条（都在 `'NIL` 上）、
`llm/llm-deepseek/tests/index.lisp` 的 `SETTINGS-PROVIDER-LOAD` 1 条、
`settings/settings/tests/memory.lisp` 的 `SETTINGS-PROVIDER-LOAD` 1 条。删掉这两个系统的
fasl 后单独 `asdf:compile-system` 就能复现，与本批的目录无关。本批新增的 `core/agent`
（含它的 `/tests` 系统）冷编译**一条 note 也没有**，这一点是逐文件核对过的。

`values` 从 68 涨到 78 有两处：早先那批的 `deep-freeze` 与 `deep-equal-json` 的
字符串比较各带来一个新用例（6 与 4 个 check），前者见第六节，后者是 `core/session`
那批逼出来的。

`values` 从 62 涨到 68 是更早那批改动的结果，不是用例变多了：关键字从「没有 JSON
拼法」改成「拼作自己的名字」，多了一条接受用例，少了一条拒绝用例，另加一处
`json-value` 类型判定，见第六节。`llm` 从 391 涨到 623、`llm-retry` 的 69、
`api-extensions` 的 30 都是那几批新写的，`json` 的 202 是那一批新写的，
`llm-deepseek` 从 424 涨到 485 是它的插件装配那批新写的（25 个用例，其中 24 个是
插件装配）。

`cordis-timer` 的 `A-TICKER-TICKS-UNTIL-IT-IS-STOPPED` 曾在这里记为「计时容差的用例
是脆的、是负载下的抖动」。**那个判断是错的**（2026-09-23 复核）。它不是抖动，认错了
报告里的两个数：FiveAM 对 `(>= x 0.09)` 打印的最后一格是 `x` 的**值**，不是下界，所以
当时那次读到的实测是 0.089004，比标称的 0.09 少了将近一毫秒。

根因在源码里，不在用例里：`ticker` 与 `timer-wait` 把截止时刻算成 `(+ (%now) delay)`，
而 `%now` 是精确有理数、`delay` 是单精度浮点，于是那个**绝对**时刻被压进单精度，浮点
间距随进程运行时长增长。把 `%now` 平移到不同的开工时间上实测（每档 12 次）：

| 假装进程已运行 | 三次 tick 早于 0.09 的比例 | 最差实测 |
|---|---|---|
| 0 秒 | 0/12 | 0.09 |
| 60 秒 | 11/12 | 0.089998 |
| 1 小时 | 7/12 | 0.089998 |
| 1 天 | 2/12 | 0.086998 |

所以这条用例红是真缺陷的告警：进程待得越久，tick 越可能早于它自己的截止时刻，一天
之后能早到三毫秒。修法是把两处截止时刻换成精确有理数（`(rational delay)`），ticker 的
`delay` 槽也存有理数，逐次累加便不再落回浮点；`timer-wait` 的 `a-wait-blocks-for-its-delay`
断言 0.05 且同样没有余量，是同一个缺陷的另一半，一并修掉。修后八次连跑 30/30 全过，
四种开工时间各 12 次无一早于标称值。全量 5704 个 check 复跑一次，三十七个系统全过。

这条不在第六节另开条目，因为它没有留下一处「与上游不同」的决定——上游的
`setInterval` 与单精度无关，数值精度是本移植自己的账。

**新系统要 `(ql:register-local-projects)` 一次**。quicklisp 的本地项目扫描有缓存，
新建目录后 `quickload` 找不到系统，除非重新注册或重启 SBCL。重新注册要重写
`~/.quicklisp/local-projects/system-index.txt`（先写 `.bak` 再改名），所以这个动作
需要有那个目录的写权限。绕开的办法是在测试脚本里对每个 `.asd` 直接调
`asdf:load-asd`，系统就注册进了本次会话，完全不必经过 quicklisp 的索引。本轮的
冷构建用的就是这个办法。

**外部消费者冒烟**。用项目外的临时脚本，只用公开接口验证过 cordis，脚本已删。
按系统名直接 `quickload` 即可找到，无需知道路径。消费者包内 `defservice` /
`defplugin` 正常工作，释放服务后依赖方从 ACTIVE 回到 PENDING 且 effect 逆序回收，
错误是可 `handler-case` 捕获的条件。

### 关于构建期警告的一处更正

早先记录写「构建期 warning 为 0」，**不准确**。那次统计用 `grep -v '^WARNING'`
把这一类恰好滤掉了。冷构建实际会产生若干条 `redefining ... in DEFMACRO` 与
`... in DEFMETHOD`。

用一个只含单个 `defmacro` 的最小系统做对照，冷编译同样产生该警告，alexandria 与
serapeum 自身也有几十条。这是 SBCL「编译期已定义、加载 fasl 时再定义」的固有
产物，任何含宏或方法定义的文件冷编译都有，与代码质量无关。**这些警告没有任何
一条来自本仓库的缺陷**，无 style-warning，无未定义函数或变量。fasl 已存在时
（热构建）一条也没有。

那批 `redefining` 之外还有一类 note 值得单说，因为它是真缺陷而不是噪音。上面
这句原写作「无不可达代码」，是错的：`cordis-include` 的 `%check-access` 冷编译
会报一条 `deleting unreachable code`，顺着它查出一处死代码，见第七节。修掉之后
这句仍不成立，`boot/app-boot` 的 `audit.lisp` 还有两条，同样顺着 note 查出一个
移植错误（`missing.join(', ') || 'unknown'` 里的空串判定），见第七节。两处都修掉
之后，十三个系统冷编译**一条 note 也没有**。这一轮 `cordis-logger-console` 又逼出
第三条同类 note，也是真缺陷（`(or config '())` 里的 `'()` 是 `or` 的恒等元），修掉
后十四个系统同样一条也没有。`boot/cmdline` 那 123 行没有新增，十五个系统仍然
一条也没有。`boot/plugin-manager` 那 406 行也没有新增，十六个系统同样。
`util/chunked-list`、`util/deque`、`util/workspace-path` 这三个也没有，十九个系统
同样一条也没有。`util/output-retention` 也没有，二十个系统仍然一条也没有。
`spill/spill`、`spill/spill-policy`、`spill/spill-local` 这三个也没有，二十三个系统
一条也没有。`spill-local` 那 862 行用满了 POSIX、UIOP 与 `sb-md5`，冷编译同样干净。
`llm/llm` 那 2846 行也没有，二十四个系统一条也没有。这一批把 `sb-ext` 的浮点谓词、
`asdf:component-version`、`cl-ppcre` 的十几个扫描器与两个 `defgeneric` 都用了进来，
冷编译仍然干净。

`identity/anonymous-user-id`、`credentials/credentials`、`settings/settings`、
`settings/settings-file` 这四个也没有，二十八个系统一条也没有。这一批把 `sb-posix` 的
`open`／`close`／`stat` 与 `uiop:read-file-string`／`probe-file*` 用了进来，冷编译
仍然干净。四个包里 `settings` 的 1363 行最长，它同时引了 `schemastery`、`dsh.util.json`
与 `dsh.util.values`，也没有新增一条 note。

`fs/fs`、`fs/fs-local`、`fs/fs-observation-policy` 这三个也没有，三十五个系统一条也没有。
`fs-local` 的 1503 行用满了 `sb-posix`（`open`／`fsync`／`link`／`rename`／`chmod`／
`fstat`／`opendir`／`readdir` 与七个 errno 常量）、`sb-alien` 的 `alien-sap`／`slot`／
`deref`、`sb-unix:unix-realpath`、UIOP 的 `getcwd`／`delete-directory-tree`／
`split-string`，冷编译同样干净。唯一一条 note 出现在编写过程中而非最终代码里：
`(format nil "~{~a~^~%}" …)` 被 SBCL 的编译期 `formatter` 判成「没有对应的右花括号」，
改成显式的逐行拼接（`JOIN-LINES`）后消失，它只存在于测试里。

`core/scope` 那 466 行也没有，三十六个系统一条也没有。它把 `:weakness :key` 的哈希表、
`defstruct`、一个带三个方法的 `defgeneric` 与 `context-extend` 的 `:filter` 覆写都用
了进来，冷编译同样干净。

`core/session` 那 3200 行也没有，三十七个系统一条也没有。它把 `defservice` 的
`:provide`、`context-effect`、`events-dispatch` 的原始监听器表、`scope-target` 造出的
carrier、十一个 `defstruct` 与一个 `defclass` 都用进来，还第一次用 `cosmokit` 的
`now-milliseconds` 与 `dsh.util.json` 的 `+empty-object+`，冷编译同样干净。这一批
**写代码时踩的坑都不是编译期的**：`vector-push-extend` 返回下标而不是向量、字符串
也是 `vectorp`、`mapcar` 只吃列表、`loop ... across` 少了 `do`——四类都是运行期才
炸，靠用例一条条逼出来，记在第七节。

`session-format`、`session-persistence`、`core/agent` 这三个也没有（当时漏记在这里），
`ptc-runtime`、`sandbox/sandbox-policy`、`sandbox/sandbox` 这三个也没有，本批的
`interaction/user-approval` 也没有，四十六个系统一条也没有。这一批把 `cl-ppcre` 的
`create-scanner`、`sb-posix` 的 `access`／`symlink`／`unlink`／`getpid`、
`uiop:ensure-directory-pathname`／`directory-exists-p`／`temporary-directory`、一个
`defservice` 加七个 `defgeneric` 用了进来，冷编译仍然干净。三个新系统里 `sandbox` 的 809 行
最长，它同时引了 `cordis`、`dsh.llm.llm` 与 `dsh.util.values`，也没有新增一条 note。
`user-approval` 那 383 行把 `defservice` 的 `:config` 校验器、`context-inject` 的可选注入、
`context-waterfall` 的 scoped 派发与 `handler-case` 的兜底都用进来，冷编译同样干净。

## 六、已知边界与未决事项

- **无线程安全保证**。容器里的哈希表与 fiber store 全无锁，多线程使用需自行串行化。
  这是当前唯一未定义的契约。计时器那一路不在此列但另有麻烦，见下面那条：回调不在别的
  线程里，却会抢占武装它的线程。
- **什么时候会真需要并行**。只有一个触发点，某个监听器在 parallel 派发的事件上
  `await` 真实 I/O，例如 OTel exporter 改成 await 一次网络上报。那时原版会交错执行
  而本移植会把它前后一起堵住，差别体现为那条路径的尾延迟。届时不是引个库就完事，
  要付的代价是容器级线程安全契约。要么全加锁，加完并行收益基本被吃掉，要么约定
  监听器不得改动容器，后者是文档约定，违约即未定义行为。动态变量这一块天然正确，
  线程局部就是所需语义。选型上 lparallel 优于 bordeaux-threads，因为事件派发是高频
  短任务，常驻线程池比每次创建合适。
- **`schema-date` 已定不移植**，这是 schemastery 唯一缺的类型。上游的 date 接受 Date
  对象、或把 datetime 字符串解析成 Date，产出 Date 对象。全仓库检索 `Schema.date`
  只有它自己的定义一处命中，另一处是 typert 生成器给 zod 输出的 `z.date()`，与它
  无关，没有任何配置、插件或测试用过它。时间在本仓库按层分三种表示。内存与遥测记录
  用 epoch 毫秒整数，证据是 `session-telemetry` 的 `time: Date.now()` 与
  `message-feedback`、`session-reference` 里「Unix epoch milliseconds」的字段注释。
  持久化日志用规范 RFC 3339 UTC 字符串，证据是 `schedule` 的 `scheduledAt: string`
  与 `decodeInstant`、`session-format` 的 `instantValue`。显示用带偏移与 IANA 名的
  格式化文本，证据是 `time-context` 用 `Intl` 把 epoch 毫秒格成
  `2026-01-15T12:00:00+08:00[Asia/Shanghai]`。真正需要历法的是
  `schedule/src/domain.ts`，一个文件里 12 处引用 `UTC_INSTANT`、`OFFSET_INSTANT`、
  `LOCAL_DATE`、`LOCAL_TIME`、`IANA_ZONE` 与四位年份上下界，其中「把日历字段转成
  epoch 时拒绝归一化」说明它是真历法而非字符串比较，这一块与 schemastery 无关。
  定成不移植的理由是**表示与格式化库是两件事**。数据里存整数与字符串，并不妨碍
  格式化函数内部用 local-time 还是自备时区表，反过来用 local-time 建真日期对象会把
  两个决定捆在一起，代价落在最贵的数据模型上，还让日期对象不是 JSON 值。所以历法
  机器归 `schedule/`，schemastery 不设日期类型。
- **配置文件的读写分两层**。上游的 loader 本身不读也不写文件，它的 `write()` 是
  文档化的空操作，注释就写着根树在内存里，因此 `entry-tree-persist` 对 loader 忠实
  实现为无操作。文件那一层由 `include` 承担，本移植已经做完（读、patch、写回、refresh）。
  `packages/boot/app-boot` 那 1011 行里自足的部分也已做完：顶层 entry 数组、带来源注释的
  dump，都共用 include 导出的 `apply-entry-patches`，与上游同因。`dsh --dump-config`
  这类离线工具是 bin 那一层的事，还没动。
- **profile 的层组合已做，模块解析那一半不做**。`profile.ts` 一族现在分成两半。
  可移植的这半已落成四个编译单元：目录与清单、bundle 解析、层组合、恢复备份、
  启动上下文。不做的这半全是 Node 的模块机制：`healProfilesModuleFallback` 往
  `node_modules` 里物化符号链接或 ESM 代理，`profile-resolution/` 猴补 ESM 与 CJS
  加载器并往 Worker 里塞解析表，`profile-plugins.ts` 的依赖清单从
  `node_modules/<name>/package.json` 读版本。它们的目的都是让树外插件共享安装的
  那一份模块实例，而本移植没有模块图，插件名按插件表解析，没有东西可共享。
  清单格式也随之改了：profile 的清单是 Lisp 数据（`manifest.lisp`），用户的 patch
  层是 `cordis.patch.lisp`，与 `cordis.yml` 改 `cordis.lisp` 同因，理由见第七节。
  `package.json` 里的 `dependencies` 字段仍然照读，只是没有包管理器去填它。
- **stdin 的 EOF 怎么到达启动器还没定**。`cmdline` 的 `exitOnStdinEnd` 订阅
  `process.stdin` 的 `end` 事件，等成功启动提交后请求退出。CL 的流用「读返回 EOF」
  报文件结束，不会把这件事通知给监听者，而同步的移植也没有事件循环可以投递它，
  所以**没有事件可订阅**，这个函数不移植。它的两个上游调用方是 stdio 的两个 bundle
  应用，本仓库还没做到那里。写 stdio 应用的人要先决定 EOF 怎么传出来——那是机制
  而不是翻译，与 `util/timeout` 那次定取消模型同类。
- **配置文件格式已定，供日后 boot 用**。一个 Lisp 数据文件，按数据 `read`、绝不
  `load`，且读在 `cordis-loader/config` 包内。这样 `(:expr FORM)` 是字面数据、标记
  天然保留，写回时不会把环境值烘焙进去——上游写回 raw 节点而非求值结果，正是为了
  这件事。若改成 `load`，`(env "X")` 在加载时就求值了，标记丢失，再也恢复不出表达式。
  作用域包已让 `env`/`cwd`/`ctx-get` 免前缀可用，那三个函数原本就是为此准备的。
  不沿用 YAML 的理由：上游配置里的 `name` 是 npm 包标识符，本移植按符号解析，所以
  上游文件无论格式如何都不能直接复用，YAML 的主要卖点不成立。
- **重写 patch 层会丢掉注释**，这是上面那条格式决定的代价。上游
  `plugin-manager/src/patch.ts` 的文件头写着「comment-preserving」，它用 YAML 的文档
  API 编辑，好让用户手写的注释、`!!js` 表达式与无关配置原样留下。本移植的 patch 层是
  按数据 `read` 的，重写只能整份写回，于是 `;;` 注释必然消失，连 `init-profile` 写进
  新层的那段模板注释也在其中。语义（找最后一条同 id 的非 insert override、幂等、
  追加时不动 insert 的行）都保住了，丢的只是排版。
- `context-slot-value` 对 7 个内建属性仍按**字符串**匹配名字。这是符号模型决定的，
  跨包调用者传的是自己包里的符号，改成符号比较会破坏语义。
- 传非 context 对象给 `context-get` 得到的是 CLOS 原生 `no-applicable-method` 报错，
  不是 cordis 条件。属使用者错误，热路径不加运行时类型检查。
- 191 个导出符号同处一个包，没有内外之分，`dl-entries`、`reflect-store` 这类内部件
  也在对外面。无 LICENSE 文件，无 README 与示例。
- **packages 层的系统名没有自由度**。斜杠形在 quicklisp 下不可解析，只能是点号形
  `dsh.util.atomic-write`，包名与系统名同形，目录仍按上游路径镜像。理由与证据见
  第一节的命名约定。
- **没有冻结，共享数据的不可变性靠约定**。上游用 `deepFreeze`（21 处调用，核心路径
  占 13 处）把解析好的配置、消息、流记录冻住，再共享出去，谁改谁在严格模式下当场报错。
  CL 无法把值变成不可变，所以本移植**不提供 `deep-freeze`**，也不给一个恒等的同名
  替身——一个叫 freeze 的恒等函数会承诺它做不到的事。这些调用点真正要的是它旁边那个
  `structuredClone` 的脱离副本，而 `snapshot-json-value` 本身就是脱离副本。此后凡上游
  靠冻结保证的共享安全，在本移植里都是文档约定，违约即未定义行为，与无线程安全那条
  同一性质。
- **`util/brand` 建议不移植**，同 `hmr` 记档。上游 39 行是纯类型层，`brandString`
  与 `brandNumber` 都是恒等函数，运行时零内容。CL 没有编译期标称类型，两个函数
  搬过来就是 `identity`，107 处调用点在后续移植里直接去掉。`util/values` 与
  `util/time` 的处置见第七节。
- **`util/package-manifest` 建议不移植**，与 `util/brand` 同类。上游两个文件共 90 行，
  全是类型声明，零运行时导出，所以移植过来会是一个只有 `deftype` 与空函数的系统。
  它的四个声明里，`DshBundleManifest` 与 `DshProfileManifest` 已被「profile 的清单是
  Lisp 数据（`manifest.lisp`）」那个决定取代，`DshClientManifest` 描述客户端构建产物，
  `DshEnginesManifest` 描述 npm 的 `engines` 字段，本移植两者都没有包管理器与客户端
  构建，没有东西可声明。
- **`util/lazy-require` 不移植**。上游 24 行只有一个 `createLazyRequire`，做的是相对调用方
  文件解析的 CommonJS `require`，机制是 Node 的模块系统与 `module.parent`。本移植没有模块
  图，插件名按插件表解析，所以没有东西可以懒加载。它的 13 个调用方全是 Node 或 Windows
  专属件（`subprocess-local`、`win32-process`、`sharp`、`sandbox-windows-acl`、
  `terminal-bash`），本身也不在这条路线上。
- **`util/http-proxy` 只移植策略那一半**。681 行分成两个文件。`src/policy.ts` 是纯策略，
  可移植，判据全在字符串上，不碰网络：`resolveProxyPolicy`、`proxyForUrl`、
  `bypassesProxy`、`isLoopbackHost`、`isSupportedProxyUrl`，以及 NO_PROXY 匹配与环境变量
  解析。`src/install.ts` 猴补 Node 的全局 dispatcher，机制不存在，不移植。策略那半等有
  宿主侧调用方落地时再做。
- **`util/native-command` 暂缓**，调用方全在未移植的宿主与桌面层。323 行分两半。
  `src/runner.ts` 免 shell 运行宿主可执行文件，捕获 utf8 输出、传播取消、隐藏 Windows
  瞬时控制台。`src/path-opener.ts` 通过桌面打开路径，管默认应用与文本编辑器意图、WSL
  转换、桌面可用性检查。三个调用方 `host/open-in-app`、`host/directory-picker-native`、
  `api/session-controller` 一个都没移植，且真正的机制是桌面集成（`xdg-open`、`explorer`、
  WSL 互操作、Windows 控制台标志），不是逐行翻译能补齐的。等宿主层动工再做。
- **`WeakMapWithValues` 暂缓**，它是 `util/values` 里唯一还留在上游的导出。弱键加
  强持有值的集合，SBCL 能用 `:weakness :key` 的哈希表加一个有序集拼出来，但上游
  七个调用点全在 `client/` 树里，等那棵树动工再说。
- **`defconstant` 不能持有字符串**。SBCL 重载 fasl 时按 `eql` 比较新旧值，而两个
  内容相同的字符串永不 `eql`，于是报 `SB-EXT:DEFCONSTANT-UNEQL`。数字常量没有这个
  问题。要一个编译期字符串字面量，把它绑在函数体内，随 fasl 重建，不放进全局。
- **`with-open-file` 在 open 失败时仍执行 body**，并返回 body 的值。要区分「打开
  成功」与「打开失败」只能自己写 `open` 再看它返回什么。`open` 的两条失败路径也
  不同：文件不存在且给了 `:if-does-not-exist nil` 时返回 NIL，**权限被拒时报错**。
  这两点合起来在 `%check-access` 里各造成一个 bug，见第七节。
- **SBCL 的计时器回调不是另一个线程，而是一次中断**。`sb-ext:schedule-timer` 在
  **调用它的那个线程**里跑回调，不创建计时器线程。实测：回调里的
  `sb-thread:*current-thread*` 就是武装计时器的线程，即使那个线程正在忙循环；从
  工作线程武装则在那个工作线程里跑。两个后果。一是单线程契约不是被第二个线程跨越，
  而是被**抢占**跨越，回调可以落在任意两个 form 之间。二是回调里抛出的条件会**从
  中断点展开被打断的线程**，所以回调绝不能信号。另外中断不会截短 `sleep`，这正是
  等待类 helper 要轮询而不能一睡到底的原因。这条更正了 cordis-timer 文件头原先的
  说法，见第七节。
- **取消原语由 `dsh.util.timeout` 提供，形态是可轮询的信号**。上游的 `AbortSignal`
  是 Web API，本仓库没有任何对应物，vendor/cordis 也不用它，所以必须自造并指定归属。
  上游消费者普遍是事后读 `aborted` 与 `reason` 做分类，所以信号必须是「可以被别人
  查」的对象，而不是一次等待。`timeoutMs <= 0` 那一支尤其要小心：同步模型里最容易
  犯的错是用阻塞等待去和计时器赛跑，那会让工具调用先返回而子进程漏在后台，正是上游
  README 反对的那件事。
- **`MAX_TIMER_DELAY_MS` 不移植**。它等于 2³¹−1 是因为 Node 的 `setTimeout` 会把更
  大的值静默钳到 1 ms，常量的用途是让调用方自己先夹住并察觉。SBCL 既不钳也没有调用
  方够得到的上限，实测 1e16 秒能正常排程，1e20 才是内部转换溢出的地方。照抄一个含义
  不迁移的数字比丢掉它更糟，所以 `make-deadline` 只要求正且有限。
- **`spill-policy` 的 `src/index.ts` 不移植**。227 行里没有一件与「通知怎么拼」有关的事，
  全是策略装配：把 `util/output-retention` 的保留器、`spill` 的存储服务与工具语义
  （分组、行号、恢复措辞、`spill` 的调用名）缝在一起，导出一个 `spillPolicy` 插件。
  本移植没有 `fs/tool-*`、`terminal/tool-terminal`、`jobs/tool-jobs` 这些调用方，
  插件装配出来没有消费者。真正可移植的那半（`notice.ts` 52 行与 `types.ts` 26 行）
  已经落地，`format-spill-notice` 与 `has-spill-notice` 是这条约定的两个方向。
- **`spill-local` 的启动 sweep 是同步的，`await` 那半边没有对应物**。上游用
  `ctx.effect(function* () { this.cleanup = this.runCleanup(warn); yield async () => { await this.cleanup } })`
  做到两件事：activation 不等 sweep（服务立即可用），而 fiber 卸载要等到 sweep 静止
  （没有 sweep I/O 活过 fiber）。本移植没有 promise 也没有 `await`，sweep 在 effect
  体内跑到完，effect 的 disposer 是 NIL。**保住的是更要紧的那条**——没有 sweep I/O
  活过 fiber——代价是 activation 要等 sweep 结束而不是与它重叠。上游 spec 里
  `does not block activation but is awaited on disposal (quiescence)` 这一条因此没有
  对应物，不移植；它验的是「activation 返回时旧文件还在」，而本移植的 activation
  返回时 sweep 已经做完。sweep 的规模是几个临时根下的目录项，一个进程只跑一次。
- **`spill-local` 的 Windows 分支不移植**。上游 `cleanup.ts` 有三处
  `process.platform === 'win32'` 分支，其中两处（第 50、74 行）是属主与权限检查开头的
  早退，条件写成 `'win32' || process.geteuid === undefined` 便返回真，第三处（第 60 行）
  是 realpath 在 Windows 上退化成小写化路径。本仓库没有这样的平台，早退删掉，检查永远
  跑。相应地 `spill-local.spec.ts` 里三处平台分支（会话目录可写、根可被替换这两条
  `=== 'win32'` 早退，以及 symlink 别名在 Windows 上改用 junction）在本移植里都要按
  POSIX 一侧跑，不是被跳过。
- **会话目录的摘要是 MD5，不是 SHA-256**。上游用 `createHash('sha256')` 取前十二位
  十六进制。这个摘要没有任何地方验签，它只是一个命名空间标签，要的是稳定与把不同
  会话 id 散开，十二位十六进制是 48 位，哪个摘要算出来都一样。SBCL 自带 MD5
  （`sb-md5` contrib，**必须先 `(require :sb-md5)`**，否则读 `sb-md5:` 会报包不存在），
  所以就用它。`spill-local/src/package.lisp` 顶部连同 `sb-posix` 一起 require。
- **配置键按本移植的规矩连字符化**。`cleanupPeriodDays` 写成 `:cleanup-period-days`。
  `:root` 在 schema 里**故意不给默认值**：没有默认值的成员在键缺席时被丢掉，
  这正是区分「没给 root」与「给了空 root」的办法。给 NIL 默认反而会让每一份省略
  该键的配置校验失败，因为 NIL 不是字符串。
- **`uiop:directory-files` 必须收到目录 pathname**。这条是本轮修掉的一个真 bug。
  上游用 `readdir` 拿一个目录的直接子项，本移植用 `uiop:directory-files` 与
  `uiop:subdirectories` 的并集（`sb-posix:readdir` 在本 SBCL 构建里不可用，它在目录末尾
  返回一个悬空的 alien 值而不是 NIL，第一次解引用就崩）。而 UIOP 把路径的最后一段
  当**文件名模式**读：传 `/tmp/x/session-aaa` 得到的是父目录里匹配 `session-aaa` 的项，
  实测返回 NIL，于是 sweep 永远找不到任何文件、删不掉任何东西。修法是先
  `(uiop:ensure-directory-pathname (%trim-slashes directory))`。`uiop:subdirectories`
  没有这个毛病。另一个后果是 UIOP 在目录不存在时答 NIL 而不报错，所以「目录缺失」与
  「目录为空」的区分要先问 `uiop:directory-exists-p`。
- **`cordis:defservice` 补上了 `:config`**。上游 `Service` 类有 `static Config`
  （`vendor/cordis/src/service.ts` 的 `declare [symbols.config]: T`），服务子类确实
  声明配置 schema，`LocalSpillStore.Config` 就是 `z.object({root, cleanupPeriodDays})`。
  本移植的 `defplugin` 一直有 `config` 关键字，`defservice` 却没有，于是服务类无法像
  上游那样声明 schema。`registry.lisp` 的 `defservice` 因此加了 `config` 并把它传给
  `make-plugin-spec`。这条改动同时跑过 `cordis` 与既有的全部系统，412 个 check 没有
  变化。
- **`loader-composition.spec.ts` 不移植**。它把 `root` 与 `cleanupPeriodDays: 30` 写进
  一份 `cordis.yml`，经 vendored Loader 与 Include 加载 `LocalSpillStore`，再断言四十
  天前的文件连同它的会话目录被删、一天前的文件与目录保留、root 本身保留。它验的确实是
  「配置从 yml 到服务、再到启动 sweep」的整条通路，但本移植的配置树与插件表都在，那份
  spec 依赖的 loader 装配语义已由 `cordis-loader` 自己的 145 个 check 覆盖。在这里再
  抄一遍等于把 loader 的测试挪个地方，不增加覆盖面。
- **`llm/llm` 的五个 branded id 不移植**。`brand.ts` 的 `MessageId`、`ToolCallId`、
  `ProviderRequestId`、`LlmAttemptId`、`ReasoningEffortId` 各是一个 `Branded<…>` 字符串
  加一个恒等转型，与 `util/brand` 同类。这一批里它们一个调用者也没有：上游仅有的两处
  转型，一次是把 uuid 铸成消息 id，一次是给缺 id 的工具调用回落到 `call-<index>`，
  本移植直接写那个字符串。留着还会**占掉读者的名字**，`MessageId(id)` 与 `message.id`
  连字符化后都是 `MESSAGE-ID`，而 CL 没有调用位置可分辨，只能二者留一。这与
  `dsh.spill.spill` 的 `SPILL-LOCATOR` 不同，那个有调用者（后端实现者要调它）。
- **`llm/llm` 的 `invariant.ts` 不移植**。112 行做的是把流协议语法检查注册进
  `dsh-invariants` 那个诊断服务，本移植没有这个服务，注册对象不存在。它检查的语法
  本身（块索引非负、delta 要落在同类型的开块上、usage 只来一次、finish 之后不能再出
  块）在 `assistant-stream.lisp` 的 `%VALIDATE-RECORD` 里已经有一条等价且更严的路径，
  那是读回持久记录时走的。
- **`llm/llm` 的服务半已落地，四处不移植**。`index.ts` 的 1151 行现在都在
  `service.lisp` 里，包括 `LlmError` 与 `assertUsableApiKey`（按上游的文件边界它们住在
  `index.ts`）。`adapter-failure.lisp` 留的两个泛型函数接缝也就此接上：`LLM-ERROR` 给
  `%CARRIED-FAILURE` 写了方法（上游读的是 `error.failure` 这个自有数据属性），
  `%HARNESS-CODE` 继续由 `HARNESS-ERROR` 上的方法回答（上游用 `instanceof HarnessError`
  表达同一件事）。四处不移植，理由各自独立：
  - **typert RPC 面**。`@Remote`、`remoteDiscoverModels` 与 `RemoteError` 属于
    `dsh-typert-protocol`，本移植没有那个包，`remoteDiscoverModels` 那一条 spec 随之
    不移植。它背后的本地方法 `discoverModels` 在，且失败原样透出，不再被包成
    `RemoteError`。
  - **`AsyncIterable` 的惰性机制**。本移植没有 promise 也没有异步迭代器，`stream`
    直接返回整个 chunk 向量。由此没有对应物的是 `iterator.return` 的清理、下游提前
    关闭（3 条 spec）、`Symbol.asyncIterator` 抛错、`IteratorResult` 的 `done`/`value`
    getter 陷阱（2 条）、消费者自身抛错、异步监听器的 rejection。三条 spec 里有一条
    「同步 dispatch 失败」保留了，`stream` 同步抛错与上游同一个结果。
  - **`Object.isFrozen` 断言**。CL 无法把值变成不可变，两处冻结断言因此改断言别的：
    「重建的请求不是调用者那一个」仍然钉着，只是不再问它冻没冻。
  - **`Promise.withResolvers` 的交错用例**。「异步解析与 dispatch 之间换掉注册」那条
    靠的是在两个 await 之间插入 `dispose`，本移植没有 await 可插。它要保证的性质
    （一次 prepared 调用锁住一个注册）由另外三条用例覆盖。
- **`llm/llm` 的服务入口一律吃读取 context**。上游读 `this.ctx`，那是 Cordis 的
  traceable proxy 把它重绑到调用者的结果，所以服务注册的 effect 属于**调用者**的
  fiber，卸载那个插件就撤回它自己的注册——`service.spec.ts` 与 `topology.spec.ts` 各有
  一条 spec 钉这件事（「HMR safety」）。本移植没有 proxy，于是读取 context 是显式的
  第一个参数，服务由它解析出来，这正是 `cordis-timer` 的 helper 已经在用的约定。
  同一个 context 也是 `llm/stream` 瀑布的派发点，以及两个接缝服务的查找点，那里上游
  同样是 `this.ctx`。这条不是风格选择：服务自己的 fiber 上注册 effect 会让那两条 spec
  失去对象，实测过。
- **`llm/llm` 的 `llm/adapters-updated` 逐个监听器容纳**。上游用
  `ctx.events.dispatch('emit', …)` 拿原始监听器表，因为 Cordis 自己的 emit 让一个同步
  抛错饿死它后面的监听器。本移植的 `context-emit` 忠实于那个行为，所以
  `%EMIT-ADAPTERS-UPDATED` 伸手进**未导出**的 `CORDIS::EVENTS-DISPATCH` 拿同一张表。
  这是整个移植里唯一一处用别的包内部符号的地方，替代方案是改 Cordis 的 emit，那是
  一个有文档的框架行为。INVARIANT 的判定比上游窄：上游读任意抛出值上鸭子类型的
  `code`，这里必须是 `HARNESS-ERROR` 才有 code 可读。
- **`llm/llm` 的附件与文件系统接缝是字符串**。`ctx.get('attachments')` 与 `ctx.get('fs')`
  指的是本移植没有的服务，上游注释自己说这是 structural face，`dsh-llm` 不能依赖
  其中任何一个。名字保持上游的字符串，这能成立是因为本移植的 context 按 symbol 或
  按 `EQUAL` 的字符串解析名字；两个操作各是一个泛型函数，提供方写方法即可。查找用
  `cordis:reflect-get` 读 reflect store，也就是上游 `ctx.get` 的那条路——**这一处原本
  写成了 `context-get`（属性读取），在插件 fiber 下看不到兄弟插件提供的服务**，
  是 `llm-deepseek` 的插件装配那批照出来的，见第七节。
- **`llm/llm` 的注册表要自己记顺序**。`listProviders` 与 `listConfigurableProviders`
  承诺声明顺序，那是 JavaScript Map 有的、CL 哈希表没有的。两个注册表因此各自带一张
  名字列表，且两次 commit 都是先删后加——Map 的「删了再加就挪到末尾」行为，也正是
  `replace` 会重排自己那批条目的原因。
- **`llm/llm` 的 `LlmError` 由函数构造**。上游的构造函数先校验参数再调 `super`，参数
  不合法时抛的是普通 Error 而不是 LlmError。这件事在 CL 里不能放在方法上：SBCL 的
  `make-condition` 分配条件时**不跑** `initialize-instance`（实测过），写在那里的校验
  永远不执行。构造函数的对应物因此是函数 `MAKE-LLM-ERROR`，本文件的每一处拒绝都走它。
  可序列化的事实从条件的槽里**读出来**而不是另存一份，所以用 `make-condition` 直接造的
  条件答的是同一张 plist。
- **`llm/llm` 的句柄是两个返回值**。`AdapterRegistrationHandle` 是可调用对象加一个
  `.replace` 数据属性，CL 的函数做不到。`register-adapter` 与
  `register-configurable-providers` 因此返回 `(values dispose replace)`，
  `register-model-discovery` 返回单个 disposer。
- **`llm/llm-retry` 只移植决策核心，插件不移植**。上游 531 行里，`index.ts` 的
  `apply` 注入 `agents` 与 `sessionProjections`，从 session projection 里读重试计数，
  往 session log 里写两条持久记录；本移植没有 agent 循环、没有 session、也没有
  projection 注册表，没有对象可以挂监听器，也没有地方数重试。剩下有分量的是决策本身
  （哪些失败可重试、预算何时到顶、提供方的指示何时采信、等待多长、一条链怎么共用一个
  身份），所以那部分是包的对外面，缺的那四个操作由 `ENVIRONMENT` 传入。上游把这四个
  函数藏在 `apply` 的闭包里，本移植把它们提为对外面，这是本节唯一一处「提升内部件」。
  同样不移植的还有四件：`invariant.ts`（要 `dsh-invariants` 与 `dsh-session`，与
  `llm/llm` 的同类文件同一个理由）、session projection 单元（要 projection 注册表与
  zod）、`history.ts` 的 `providerForOpenStep`（唯一的生产调用方就是那个 invariant
  伴生件）、以及插件的配置校验器（只有插件配置能到达它）。`RetryId` 也不移植，它是恒等
  转型，本移植直接铸 uuid。
  - **`retryPolicyKey` 的拼法**。上游拼成 JSON 数组，因为 JavaScript 的对象键与 JSON
    字段都需要。本移植用 `PRIN1` 拼同一份信息、同一个顺序（模式，normal 模式下还有上限
    与排序后的可重试码，再加三个退避数字），并把整数值的浮点数归一成整数，因为
    JavaScript 只有一个数字类型。这个键只在进程内做表键与进持久记录，没有东西解析回来；
    若将来 session 层落地并把它写进 jsonl，那时要改成 JSON 拼法。
  - **提供方指示的有限性检查并进「正实数」**。上游问 `Number.isFinite(...) && > 0`，
    这里问 `(and (realp hint) (plusp hint))`。对每一个能走到延迟计算的取值两者答案相同：
    无穷大的指示必然大于任何有限上限，于是由「超上限」那一支决定，NaN 不是正数。
- **`llm/token-meter` 定不移植**。1478 行里只有三个文件不碰 session：
  `client.ts`（9 行，纯再导出）、`projection.ts`（77 行，纯类型，与
  `package-manifest` 同类，没有运行期导出）、`route-pricing.ts`（76 行，但它的输入类型
  `MeterSurfaceNode` 来自 `surface-fold.ts`，那个走 session 事件）。其余七个文件都要
  `dsh-session` 或 `dsh-session-projection` 或 `dsh-compaction`，本移植一个都没有。
  更硬的一条是 `estimate.ts`：它确实只依赖 `dsh-llm` 的块与消息（本移植有），但结构计价
  是 `4 + ceil(JSON.stringify(block).length / 4)`，需要**精确的 JSON 序列化长度**，而本
  移植只有 JSON 的校验与比较（`dsh.util.values`），没有写出器。为一个调用方全在未移植层
  的包新造一个 JSON 写出器不划算，所以整个包等 session 层动工再做。
- **`llm/llm-pi-ai` 定不移植**。它是 `llm-deepseek` 的「设计验证孪生体」（上游
  `package.json` 的 description 自己这么写），存在的意义是用同一套接缝再实现一遍以证明接缝
  可独立实现。4090 行里没有一行是自己的协议实现，全部委派给外部 SDK
  `@earendil-works/pi-ai`（`openAICompletionsApi`、`anthropicMessagesApi`、
  `openAIResponsesApi`、`builtinModels`、凭据存储、`ProviderStreams`）。
  **更硬的一条是那个 SDK 不在本仓库**：`deepseek-harness/` 下没有 `node_modules`，
  `@earendil-works/pi-ai` 只出现在 `package.json`、`pnpm-lock.yaml` 与依赖目录清单里，它是
  npm 上的 `0.85.1`，连 `@google/genai` 与 `protobufjs` 都被它拉进来。所以这里连逐行翻译的
  对象都没有，要从 npm 取一份才谈得上。十二个文件里每一个的产物类型都是 pi-ai 的类型
  （`Provider`、`Model<Api>`、`ProviderStreams`、pi-ai 自己的流事件），没有一层是接缝中立的；
  唯一有自己逻辑的是 `config.ts` 的提供方与模型 schema，而它的产物也是 pi-ai 的 `Model<Api>`，
  落地等于为一个本仓库不存在的类型系统建形状。这与 `util/package-manifest` 那种「零运行时
  导出」不同，也与 `util/native-command` 那种「机制在别处」不同：这里是**被依赖的东西本身
  不存在**。

  这一条后来又复核过一次，把「形状是不是藏在别处」也走了一遍，结论没变，证据落到每一处：
  `src/` 十二个文件里十个直接 import 该 SDK（只有 `index.ts` 与 `discovery.ts` 是转手
  import 前十个），运行时用的是 `builtinModels`、`builtinProviders`、`getBuiltinModels`、
  `getBuiltinProviders`、`openAICompletionsApi`、`openAIResponsesApi`、
  `anthropicMessagesApi`、`isContextOverflow`，其余才是 `import type`；`patches/` 里没有它
  的补丁（只有 `@electron/osx-sign`、`@yao-pkg/pkg`、`node-pty` 三个），仓库里没有它的
  `.d.ts`，`vendor/` 也没有。**所以「去别处找那份类型声明」这条路是走完的**，不是没找。
  哪天要动它，前提只有一个：先把 SDK 的源码取进仓库。
- **`plugin-package-inventory-deepseek` 不移植**。224 行是打包清单工具，与本仓库的版本控制
  方式无关。
- **`llm/llm-deepseek` 的 `index.ts` 曾记作不移植，现已落地**。记下的理由是那 155 行要一个
  `credentials` 服务、一个 `settings` 分节、一个 `anonymous-user-id` 服务，而三者当时本仓库
  都没有。三个服务层落地之后这条理由不再成立，于是本批把它做完（`src/index.lisp`）。
  它与 `llm/llm-retry` 的处置同一条规矩：插件的先决条件不齐就先记下，齐了再补。
- **`spill-local` 的测试收尾每跑一次漏一个 scratch 目录（未修，待办）**。那个套件的
  `remove-tree` 用 `uiop:directory-files` 与 `uiop:subdirectories` 列目录项，而两者都传
  `:resolve-symlinks nil`；`the-sweep-skips-a-symlink-inside-a-session-directory-and-unrelated-siblings`
  这个用例先删掉链接的目标，留下一个**断链**，断链列不出来，于是 `rmdir` 因为目录非空失败，
  而 `run-tests` 的收尾用 `ignore-errors` 包着——**整个树的删除就此中断，看起来像跑过了**。
  实测每次运行（单独跑也一样）在 `/tmp` 留下一个 `dsh-spill-test-*`。本批没有动它——它与
  本批的主题无关，记在这里免得下次冷构建看见 `/tmp` 有残留时重新排查一遍。
  **本批查清了根因，也找到了改法**（原先记的 `sb-posix:opendir`／`readdir` 那条路其实走得
  通，见下面 `fs-local` 那条）。根因在 `uiop:directory-files` 用的 `directory*`：它按 UIOP
  的注释「尽量不解析符号链接」传 `:resolve-symlinks nil`，而 **SBCL 在那一模式下会丢掉每一
  个它 stat 不到的条目**，一个断链正好是这种条目。改法是把收尾的列举换成
  `dsh.fs.fs-local:directory-entry-names`（真的 `readdir`，本批新写的），或就地用同样的
  `opendir`／`readdir` 循环。
- **`sandbox-policy` 的测试收尾漏 scratch 目录，已修**。原来那个套件**根本没有收尾**，
  `make-scratch-dir` 造出 `/tmp/dsh-policy-<pid>-<n>/` 之后没人删，实测每跑一次留一个
  （收尾前 `/tmp` 里积了两个）。已照同批 `sandbox/sandbox` 的写法补上：`*scratch-roots*`
  记下造过的根，`run-tests` 里 `remove-scratch-roots` 删掉，`make-scratch-dir` 的 docstring
  另外写明「名字末尾的分隔符使它成为目录形 pathname」——正是这一点让
  `(merge-pathnames "probe" directory)` 把探针放进目录**里面**而不是旁边（同批
  `sandbox/sandbox` 的**测试夹具**曾在这里栽过，见第七节）。修完单独冷编译重跑，43 个
  check 全过、零 warning、零 note，且跑完 `/tmp` 里一个残留都没有。
- **JSON 是自己写的，没有引 quicklisp 的库**。候选是 `jzon` 与 `yason`，两者都把对象读成
  哈希表或 alist，而本移植的对象模型是 plist、数组是一般向量（`util/values` 定的），任何
  一个库都要在每一个边界上再转一道；`JSON.stringify` 的数字拼法与转义集也要逐条对齐，而
  库的那一套是它自己的。自己写是 580 行（4c-2b 在 `%write-string` 里补了孤立代理的转义，见
  第六节），全部规则在一个文件里，与 `util/values` 的模型逐
  条对得上，测试里有一批「读出来的值必须过 `is-json-value`」的往返断言钉住这件事。这与
  `util/workspace-path` 自己写百分号编码、`spill-local` 用 `sb-md5` 同一个取舍。
- **JSON 的两个字面量用关键字表示，这是 `util/values` 的模型之外的两处**。JS 的 `false`
  与 `null` 是两个值，而 plist 模型的 NIL 只能担一个：`json-parse` 把 `null` 读成 NIL，
  `false` 读成 `:false`。空对象同理——空 plist 就是 NIL，于是 `{}` 读成 `+empty-object+`。
  两者都必须是关键字，因为关键字是 `util/values` 唯一承认的 symbol 值，这样它们能过
  `snapshot-json-value`，`util/values` 一行也不用改。不这样做会出真错：模型用无参数调用
  工具时发的是 `{}`，写成 `null` 就是另一个请求；工具参数里的 `false` 写成 `null` 会改掉
  持久记录。
- **传输接缝是一个函数，不是泛型函数**。上游三处直接调平台全局 `fetch`，本移植没有那个
  全局，所以 `:fetch` 是适配器选项里的一个值，默认是 `no-http-transport`，它报错而不是假装
  连上了。请求体是八位字节向量、响应体是文本：一个 `multipart/form-data` 上传要携带图片
  字节，CL 字符串装不下任意字节，而每一条要读的响应都是 JSON 或 SSE。
  `redirect: 'error'` 没有对应物，会跟随重定向的宿主得自己拒绝。
- **SSE 分帧在本包内，没有另立系统**。上游用第三方包 `eventsource-parser`。本移植把分帧写
  成 `parse-sse-frames`，只有两个调用者，两个都在本包里，按「先数调用者」的规矩留在原处。
  它接受 CR/LF/CRLF 三种行尾、忽略注释、只在空行分派、空 `data` 不分派，并剥掉前导 BOM
  （`TextDecoderStream` 上游做的那件事）。`id` 与 `retry` 两个字段上游解析了却没人读，
  不保留。
- **`util/atomic-write` 新增一个导出 `ensure-directories`**。上传索引要先取文件锁再写，而
  锁是索引旁边的文件，所以目录得先存在；这个规则原来在 `%ensure-directories` 里，是内部件。
  提为对外面而不是抄一份，理由是 `util/home-paths` 导出 `join-path` 的同一条：同一套
  「缺的祖先按给定模式建、已有的组件不动」的规则，第二份就是第二个漂移点。
- **流式与取消整体缺席，两个协议适配器因此只剩一次同步调用**。上游的适配器包着空闲看门狗
  （`idleWatchdog`）、取消控制器（`AbortSignal.any`）、以及一个 `return` 会拆掉传输的异步
  迭代器。本移植没有异步，于是没有「一次未完成的读」可以设上限、没有中途取消、没有迭代器
  可关。`stream` 返回整个 chunk 向量，响应体一次分帧完。代价是 `streamIdleTimeoutMs` 与
  `filesApiTimeoutMs` 两个配置项被校验、被记录、没有消费者，`RequestFiles` 的每张图片时限
  与传输活动脉冲同理；这三条写在这里，免得下次读到配置项时以为丢了实现。
- **上传索引的命名空间摘要用 MD5，不是 SHA-256**。它只是本机这张表里的一个键，没有任何地方
  验签，要的是稳定与把不同端点、不同 key 散开。SBCL 自带 MD5，与 `spill-local` 的会话摘要
  同一个取舍，记录里的 `scope` 因此是 32 位十六进制而不是 64 位。附件与变体标识仍按
  `sha256:` 校验，那是本包**读**的摘要而不是它算的。
- **`upload-index.ts` 的 JSON 缩进没有对应物**。上游 `JSON.stringify(index, undefined, 2)`
  是两格缩进，`dsh.util.json` 只写紧凑形式。这个文件是缓存，读者只有一个程序，为一个调用方
  再写一个缩进写出器不划算。
- **请求投影几何暂住本包**。`requestImageDimensions` 与 `longEdgeDimensions` 上游属于
  `dsh-attachment`，而那个包本批没有移植，本包的两个调用者（图片 token 与请求计价）只用这
  两个纯函数，所以它们先在 `request-projection.lisp` 里，等 `dsh.attachment` 落地时搬过去。
  这与 `llm/llm` 的附件引用访问器暂住 `types.lisp` 同一个安排。
- **附件存储的 `readImageRequest` 是一个泛型函数接缝**。上游的附件存储本移植没有，而图片
  输入只需要这一个操作，所以它是 `attachment-store-read-image-request`，提供方写方法，默认
  报错（一个读不出请求字节的存储服务不了图片输入，上游也是让提供方的失败直接透出）。
- **`(setf (getf plist key) value)` 在键缺席时会换掉那个局部变量，这是本批逼出来的一个真
  缺陷**。`chat-translate` 的 `open-block` 造块时只有 `:index`、`:kind`、`:text`，随后
  `(setf (getf block :call-id) ...)` 写工具调用的身份，而块已经先放进了按线索引取块的哈希
  表：表里留下的是**旧的那一个 list**，于是第二个 delta 读到的身份是 NIL，`id` 落成 `""`。
  `messages-translate` 的用量计数（`total-tokens`、两个 cache 计数）与重放块的 `signature`
  是同一处毛病。修法是把这些键在造块时就写上 NIL，让 setf 走「已存在」那一支原地改。
- **`dolist` 不能走一般向量，这一处也咬了两次**。`serialize-messages` 的 `results` 与
  `messages-images` 的页面数据都是向量（JSON 数组在本移植里是一般向量），`dolist` 要求
  LIST，两处都改成 `loop ... across`。
- **Messages 协议的 `types.ts` 不移植**，与 `util/package-manifest` 同类：33 行全是类型声
  明，零运行时导出，而它描述的只是本包要**写**的请求形状（响应事件上游自己也是
  `Record<string, unknown>`，没有类型）。chat-completions 的 `types.ts` 反过来落了地，因为
  它的响应形状需要读取器。请求形状的文档因此写在 `messages-serialize.lisp` 的文件头里。
- **`messages-replay.lisp` 的校验按拼法比较块的种类**。重放信封的形状是 `dsh.llm.llm` 定的，
  它用 `getf` 读，所以键是关键字；块种类在内存里也是关键字，两者 `eq` 就够。但信封是持久
  JSON，而本移植的 JSON 把关键字键写成小写名字、读回来是字符串，所以一个过了 JSON 往返的
  信封用 `getf` 读不到——它会被 `read-replay` 判成不可用并退化成提供方中立内容，而不是崩。
  块种类的比较按拼法做，正是为了让这一支也能过。这一条同样适用于 `dsh.llm.llm` 自己带的
  那个信封，本批没有动它。
- **`util/values` 改了关键字值的判定，这是更早那批唯一动到已落地包的地方**。原先
  `is-json-value` 拒绝关键字，理由是上游 `JSON.stringify` 会把 symbol 值丢掉。但
  JavaScript 根本没有 symbol 值这个情形，而本移植的每一个封闭联合标签都是关键字，
  `(:type :text)`、`(:kind :model)`、`(:mode :normal)` 都得住进持久记录，于是每个带标签
  的形状一过 `snapshot-json-value` 就被拒。关键字是**唯一有自己拼法的 symbol**，它的名字
  就是它的 JSON 拼法，所以现在接受它、其余 symbol 照旧拒绝。这与既有的键规则同一理由，
  那里也已经因为「plist 键总是可见」而接受 symbol。
- **`llm/llm` 的序列一律是一般向量**。`ContentBlock[]`、`Message[]`、记录里的 `dt`、
  `texts`、`args` 都是 `#(...)`，因为 `util/values` 把列表读作 plist，只有一般向量才是
  JSON 数组。由此带来一个测试上的坑：`equal` **不逐元素比较一般向量**，所以断言里
  用了测试包自己的 `SAME`（向量逐元素、cons 逐对、原子回落 `equal`）。没有直接用
  `equalp`，那个对字符串不分大小写，会让写错大小写的标签蒙混过关。
- **`retry-policy` 的计时上限跟着 `util/timeout` 一起丢掉**。上游把
  `initialDelayMs` 与 `maxDelayMs` 夹在 `MAX_TIMER_DELAY_MS` 以内，那个常量存在只是因为
  Node 的 `setTimeout` 会把更大的值静默钳到 1 ms。第六节已有 `MAX_TIMER_DELAY_MS` 不移植
  的决定，这里沿用：两个延迟只要求正且有限，测试里反而钉住「一个上游会拒绝的大延迟在
  这里通过」。
- **`assistant-stream` 的 `-0` 检查没有对应物**。上游的 `safeIndex` 除了要求非负安全整数，
  还专门拒 `Object.is(value, -0)`，因为 JS 的 `-0` 与 `0` 是两个值而 `JSON.stringify(-0)`
  写 `"0"`。CL 的整数没有负零，这一条无从表达，也就不存在。
- **`assistant-stream` 的间隔检查只剩安全整数那半**。上游的 `safeGap` 除了
  `Number.isSafeInteger(gap)` 还要求 `previous + gap === next`，防的是浮点减法丢精度。
  CL 整数精确，第二条恒真。
- **`error-chain` 不渲染 AggregateError 的成员**。那一段是把一次 `Promise.any` 的多个失败
  一起带出来，本移植没有对应的构造，也就没有成员表可渲染。其余部分逐条照搬：环
  在回路处标 `<circular cause>`，只有真正的祖先链算环（菱形共享的 cause 两次都完整渲染），
  重复消息的 cause 不重复渲染，渲染抛错的那一个节点塌成 `<unrenderable value>` 而不带走
  它的祖先。
- **`error` 的分类器用 CL-PPCRE，`\s` 是 ASCII**。JavaScript 的 `\s` 还包含 U+00A0 与
  Unicode 空格分隔符，CL-PPCRE 的不含。这些扫描器读的是提供方发来的线文，是 ASCII，
  所以差别不可观测。同一批里的 `\S`（`%HAS-NON-WHITESPACE`）不能这样偷懒，它是判断
  一个 delta 是不是「看得见的内容」，非断空格恰好是模型常整段吐出的东西，所以那张
  码点表在 `types.lisp` 里写全了。
- **附件引用的访问器暂住这里**。`content.lisp` 读 `:ATTACHMENT-ID`、`:NAME`、`:BYTES`、
  `:WIDTH`、`:HEIGHT`、`:MEDIA-TYPE`，这些形状上游属于 `dsh-attachment`，而那个包本批没有
  移植（`attachment/attachment` 677 行，只依赖 `dsh-brand` 与 cordis）。访问器因此先落在
  `dsh.llm.llm` 的 `types.lisp`，等 `dsh.attachment` 落地时搬过去。同样地
  `resolveImageAttachmentAccess` 不吃一个 `AttachmentStore` 对象，只吃
  `attachments.imageHostPath(ref)` 这一个操作，因为那是它唯一问的东西；为一个本移植
  没有的包造一套存储协议不划算。
- **`content.ts` 的投影保留写时复制**。上游用 `next ??= blocks.slice(0, index)` 做到
  「没改动就返回原数组」，测试据此断言 `projected[0]` 与 `messages[0]` 是同一个对象。
  本移植逐块判断并返回原向量或一个新向量，调用方用 `eq` 就能跳过复制。
- **`call-config` 的请求身份集是弱键表**。上游用 `WeakSet` 让请求只在自己还被别处持有时
  留下标记，这里用 `:WEAKNESS :KEY` 的 `eq` 哈希表达到同一效果。长跑进程每次模型调用
  都造一个请求，强表会把它们全留下。
- **`attribution` 的版本号读自系统定义**。上游读自己的 `package.json`，为的是
  `User-Agent` 里的版本不会和发布版本脱钩。对应物是 ASDF 系统的 `:version`，在加载期用
  `asdf:component-version` 读（ASDF 的访问器叫 `COMPONENT-VERSION`，没有
  `SYSTEM-VERSION`），数字仍然只写一遍，写在 `.asd` 里。
- **`anonymous-user-id` 的环境接缝换成了家目录本身**。上游的 `AnonymousUserIdOptions.env`
  只是为了让测试能注入 `DSH_HOME`，本移植直接把解析好的家目录交给 `RESOLVE-DSH-HOME`
  的 `configured` 参数——优先级一样，显式值压过 `$DSH_HOME`。`AnonymousUserId` 品牌是
  恒等转型，与 `SpillLocator` 同类，不移植。UUID 形状检查是手写的而不是正则：形状固定
  36 字符，`digit-char-p` 本来就认大小写，不必为一个模式引正则引擎。独占创建用标准的
  `open :if-exists nil`，是 O_CREAT|O_EXCL 的可移植写法，权限取 umask 默认，与上游一样。
- **`credentials/credentials` 的两个品牌不移植，两个语法构造器保留**。`CredentialRef`
  与 `CredentialKey` 都是恒等转型的字符串；留下的是会校验的那两个构造函数，拒绝时抛
  `simple-type-error` 并带上游那句原文——普通 `type-error` 的报告文本由标准写死，
  带不了自己的话。
- **`credentials/credentials` 的服务名必须靠 `:import-from` 取到同一个符号**。上游把
  字符串 `'credentials'` 交给 `Service` 构造函数，子类无论叫什么名都注册在它下面；本移植
  按 `spill-store` 与 `loader` 的成例，让基类在 `INITIALIZE-INSTANCE :BEFORE` 里钉住名字。
  要紧的是 Cordis **按调用方自己的符号**匹配服务（`cordis/src/context.lisp` 那句
  「declared services are not affected, since those are matched by the caller's own symbol」），
  所以消费者不能自己写一个 `credentials` 符号，必须从本包导入。`cordis-include` 用
  `loader` 符号的理由与这条完全相同。
- **`credentials/credentials` 的 INVARIANT 重抛不移植**。上游的容纳逐个监听器走完，只把
  码为 `INVARIANT` 的那一个留到最后重抛。唯一的生产者是 `dsh-invariants` 那个诊断服务，
  本移植已记档不做，而上游的判定是读任意抛出值上鸭子类型的 `code`，这一层没有可收窄的
  条件类型，硬要收窄就得凭空造一个上游没有的条件类。逐个监听器容纳本身完整落地。
- **`credentials/authorization` 与 `credentials/credentials-local` 留在上游**。前者 573 行
  依赖 `dsh-invariants`，后者的 935 行依赖 `chokidar` 与 `yaml`——正是本批为
  `settings-file` 记下的那两道边界（没有文件监视器，没有 YAML 库）。
- **`settings/settings` 的空对象是 `+EMPTY-OBJECT+`，不是 NIL**。这是本批最要紧的一处
  模型决定，也是唯一一处与 schemastery 不一致的地方。`mergeLayers` 让对象递归合并、其余
  值整体替换，于是 `{ theme: null }` 必须抹掉下层而 `{ theme: {} }` 不能；NIL 兼两义就会
  让一次写入静默失效——解析结果还是它本该替换掉的那个值。schemastery 的空对象仍是 NIL
  （在它那里「省略」与「空」都到达为 nothing），两个拼法只在 `%SCHEMA-INPUT` 一处换算，
  出口不换算：解析出来的是 schema 自己的输出，空对象在其中是 NIL，而文档与描述符的原始层
  用 `+EMPTY-OBJECT+`，各自忠于自己的生产者。
- **`settings/settings` 少了 `mergeLayers` 的第一条分支**。上游先判 `over === undefined`
  就让 `under` 独立成立，也就是「有组合 base、没有用户节」时 base 仍然生效。NIL 在这里
  不能同时是 null 和缺席，所以这条改由调用方先答：`RESOLVE-REGISTRATION` 多收一个
  `present` 参数，节缺席时 base 就是全部候选。这是本轮测试逼出来的一个真缺陷——文件后端
  上「有 base、文档里没有这个节」时 base 会被整个丢掉，见第七节。
- **`settings/settings` 里「写了某个成员」用键的存在表示**。上游用 `undefined` 说「没给」，
  本移植用 plist 里有没有那个键，`describe` 的 `:base` 与 `:user` 因此只在原来会写出来的
  时候出现，调用方用 `member` 问同一件事。`+empty-object+` 也跟着重新导出，因为写一个空
  补丁、空节、空 base 都要那个关键字，而 `NIL` 是 null。两个对象模型访问器
  （`OBJECT-ENTRIES`、`OBJECT-SET`）同理导出：provider 必须能遍历和改写文档。
- **`settings/settings` 没有写队列，也没有观察者的串行化**。上游的每命名空间写链是为了让
  两个并发的异步写按调用顺序落地、且后者在前者已提交的节上合并；同步写在下一次调用开始
  前就已经结束，写链没有可排序的对象。观察者那条 promise 链是为了让慢的旧调用不会压在
  新调用之后生效，同步回调同样没有可交错之处，于是它在提交里同步调用，容纳方式与同步抛出
  时完全一样。`stopped` 标志留着：服务 fiber 没了之后仍可能有写进来，那时要报「已释放」
  而不是「未注册」。
- **`settings/settings` 的注册、观察者与作用域都是类**。注册有版本号、已解析值、观察者表，
  三处都会改，按本移植的规矩（有状态 → CLOS）用类；上游返回的对象字面量四个方法在这里是
  一个 `SETTINGS-SCOPE` 加四个泛函数。作用域持有注册对象本身，所以注册方 fiber 消失之后
  读到的仍是它最后提交的值——上游的闭包也是这样捕获的。
- **`settings/settings` 的 `invariant.ts` 与两个 Remote 只读视图不移植**。前者要
  `dsh-invariants`，与上面 credentials 那条同一个理由；后者（`SettingsNamespaceView`、
  `SettingsDescribeValue`）只被未移植的 api 层消费，而 `describe` 已经把同样的事实给成
  描述符。
- **`settings-file` 没有文件监视器，也没有 YAML**。上游用 `chokidar` 热发布外部编辑，
  用 `yaml` 的 Document 做保注释的叶级差分。本移植没有文件监视器（与 `util/home-paths`
  记档的 `canonicalizeWatchPath` 同一边界），也没有 YAML 库，所以 `watch` 与
  `debounceMs` 不是配置键——一个只有监视器会读的键就是没有读者的键——文档是 JSON，
  一个节整体替换。默认文档因此是 `settings.json`，扩展名仍然判，`.yaml` 会被拒而不是
  被当成别的东西读。从盘上核对（`reconcileFromDisk`）保留了，因为它同时是「写不复活
  自己没读过的文档」的那条保证，与监视器无关。
- **`settings-file` 写的是紧凑 JSON，没有缩进**。`JSON.stringify(root, null, 2)` 会缩进，
  `dsh.util.json` 写紧凑文本，而在这里再写一个 JSON 写出器就是第二处转义规则会漂移的
  地方。文档本来就是机器管的：没有 YAML 树就没有注释可保，保注释正是缩进值得为之服务的
  那件事。
- **`settings-file` 里一个节的键是关键字，文档自己的键仍是字符串**。上游文档的键全是
  字符串。这里一个节的键是各配置 schema 声明的关键字（`llm-deepseek` 的 `:base-url` 等），
  文档自己的键是命名空间名、是字符串。读入时把节的键 intern 成大写名，写出时关键字键按
  小写名拼，所以小写连字符键精确往返；上游那种驼峰拼法（`apiKey`）会读成另一个没有声明
  的键，于是被 schema 当额外键透传过去——本移植的配置键一律连字符化，文档也照这个规矩写。
- **`settings-file` 的「文件不在」由文件系统判断，不是 errno**。上游判
  `error.code === 'ENOENT'`。这里只有在路径确实不存在时才把读失败读成「不在」，所以权限
  拒绝或文档位置是个目录仍然照原样抛出来。要注意 `uiop:file-exists-p` 对目录返回 NIL，
  所以探针用的是 `uiop:probe-file*`——用错这一个函数，一个目录会被当成「文件不在」而让
  挂载静默成功，这是本轮修掉的一处。
- **`packages/fs` 的四个目录不移植**。`fs-sandbox` 要 `dsh-sandbox` 与
  `dsh-sandbox-policy` 两层（沙箱执行策略与它的解析器），两层都没有。`tool-fs`、
  `tool-fs-search`、`tool-str-replace-editor` 是三个工具，共同要 `dsh-tools`（工具注册与
  调用协议）、`dsh-session`（会话与工作区根）、`dsh-attachment`（图片附件）、
  `dsh-user-approval`（升级审批）、`dsh-system-prompt`（提示词注入）与 `dsh-sandbox*`，
  一个都没有；`tool-fs-search` 另要 `@vscode/ripgrep` 那个随包分发的二进制（sidecar），
  本移植没有分发层。三个工具的 `search` 那半还要一个 `gitignore` 匹配器，同属未移植的
  `util/` 之外。等工具层动工再做。
- **`fs-local` 的 `win32.ts` 与四个 `invariant.ts` 不移植**。前者 134 行是 koffi FFI 调
  `GetFileSecurityW`／`SetFileSecurityW`／`ReplaceFileW`，做的是「新文件继承目标目录 DACL」
  与「替换时保住目标的安全描述符」，本移植只读 POSIX，与 `spill-local` 的
  `win32-process`、`util/atomic-write` 的 Windows 重试同一边界。后四个是各包的
  `invariant.ts` 伴生件，要 `dsh-invariants` 那个诊断服务，与 `settings`、`credentials`
  两批记的是同一条。
- **`fs` 的服务名是字符串 `"fs"`，不是符号**。上游 `super(ctx, 'fs')` 用的是字符串，而
  `dsh.llm.llm` 的文件系统接缝早就按字符串 `"fs"` 读（`reflect-get` 按 `EQUAL` 匹配名字），
  所以注册成符号会让那条接缝永远找不到任何后端——这正是「同一个服务名在两处必须同一个
  拼法」那条规矩的反面：**这里同一个拼法恰好不是符号**。名字由
  `file-system` 的 `initialize-instance :before` 钉住（与 `spill/spill` 同一处机制），
  否则一个 `defservice` 子类会按自己的类名注册，`local-file-system` 就只会叫
  `local-file-system`。
- **`fs-local` 的版本令牌降到秒级**。上游是 `dev:ino:size:mtimeNs:ctimeNs`，那两个纳秒
  字段是「同一秒内同尺寸重写仍能分辨」的全部依据。本移植的 `sb-posix` 与 `sb-unix` 的
  stat 结构都只到整秒，这个 SBCL 里没有任何纳秒访问器，于是令牌是
  `dev:ino:size:mtime:ctime`。**代价是有界的**：本后端每次写都换 inode，所以只有外部写者
  能落进那个窗口，而那时的陈旧判定会弱整整一秒。这不是取舍而是平台事实，写在
  `fsio.lisp` 的文件头。
- **目录列举是真的 `readdir`，不是 `directory`**。`sb-posix:readdir` 在本仓库先前被记为
  不可用（目录末尾它返回一个悬空 alien 值而不是 NIL，一解引用就崩），**这个结论是错的**：
  那个值是一个**空指针**，而 `null` 检测不到它，因为 alien 值永远不 `eq` NIL。比较 sap
  （`%READDIR-END-P`）就把它认出来了，名字从 dirent 自己的字段读出来再按 UTF-8 解码，
  中文名与断链都正确。**SBCL 的 `directory` 两种模式都不能替代**：带 `:resolve-symlinks`
  （默认）时符号链接被它的目标**替换**，指向同目录兄弟的链接会与兄弟合并成一条、指向别处
  的会报出一个不在被列举目录里的路径；不带时，每一个 SBCL stat 不到的条目都被丢掉，而那
  正好是一个断链。列举少一个断链、或多出一个不属于该目录的名字，都不是上游给的答案。这条
  是本批第三个真缺陷，见第七节——它一开始是用 `directory` 写的，测试全绿，是清理 scratch
  目录时留下 11 个残留才暴露出来。
- **列举的排序是码点序**。上游用 `localeCompare`，答案取决于进程的 locale。`string<` 是
  码点序：确定、可复现，且对列举里通常出现的 ASCII 名字与 `localeCompare` 逐条一致。
- **`fs-local` 没有 per-target 锁**。上游按 targetKey 串一条 promise 链，让「读—判定—写」
  这个窗口不交错，于是两个并发写里一个赢、其余看见新版本被判为陈旧。同步写在下一次调用
  开始前就已经结束，没有可交错之处，锁表、它的释放记账与那条盯着锁数的用例一起消失。
  锁要买的那件事——读判定写是一个原子窗口——在没有锁的情况下同样成立。
- **`streamText` 是一般向量，且只有一块**。上游的 `AsyncIterable` 是为了不把大文件读进
  内存；本移植没有惰性，读完整份文本再把它装进一个向量，块边界本来就没有含义（上游自己
  也这么写）。要流式就必须先有协程或线程，那是机制问题而不是翻译问题，与 `util/timeout`
  那次定取消模型同类。
- **realpath 的失败在解析处归类，不留给列举归类**。上游让 `realpath` 的原始错误逃出
  `resolveLocalTarget`，由 `listDirectory` 翻成 `FS_PERMISSION_DENIED`／`FS_IO_ERROR`。
  这里解析自己就翻（`%RESOLUTION-IO-ERROR`），因为 `sb-unix:unix-realpath` 只回答一个
  errno 而不是一个条件，让它逃出去就只剩一个没有分类的数字。**码完全相同**（两种失败
  用例都照原样钉住），差别只在消息：一边说「cannot list …」，这边说「cannot resolve …」。
- **沙箱策略只声明形状，不声明类型**。`SandboxExecutionPolicy` 属于 `dsh-sandbox`，而本批
  没有任何后端会限制什么：上游自己的本地后端也收下这个参数、一次都不读。所以两个写入方法
  收下 `SANDBOX-POLICY` 并忽略它，形状（`:MODE`／`:WORKSPACE-ROOT`／`:SESSION-ID`）写在
  `FILE-SYSTEM-WRITE-TEXT` 的文档里，等真有沙箱后端时少一个待答的问题。
- **严格 UTF-8 校验是自己写的**。`new TextDecoder('utf-8', {fatal: true})` 拒绝的是截断、
  多余续字节、过长编码、代理区码位与 U+10FFFF 以上五类。SBCL 自己的解码器对每一类给的是
  另一个条件，而 `sb-ext:octets-to-string` 走到那里时失败已经被归类过了，所以
  `%VALID-UTF8-P` 先照那五类逐条判，随后的解码不可能失败。
- **`fs-local` 与 `fs-observation-policy` 各有几类用例没有对应物**，都记在这里。并发类
  （两个并发写／两个并发编辑／写与编辑相撞／锁数归零）随锁一起去掉，同步后端没有可发起的
  竞争。`vi.doMock` 那一类（读中途取消、描述符 stat 之后文件被换掉／缩水／长大、块之间
  取消、`Buffer.allocUnsafe` 计数）钉的是 Node 的异步读窗口与它注入替身的能力，本移植的
  读是一条 `read-sequence`，没有窗口可插。Windows 类（DACL 继承与复制、`ReplaceFileW`
  失败、目标消失后用已保护 temp 重建）随 `win32.ts` 一起去掉。`probe` 的「特殊条目」
  用例上游造一个 unix 域套接字，这里用 `sb-posix:mkfifo` 造一个 FIFO——同一个类型判定
  分支，一次系统调用，不必引套接字库。上游 `fs/fs` 的「brand 是编译期恒等」一条没有
  对应物，两个 brand 构造函数本就丢掉了。
- **`core/scope` 的 scope tag 存在弱表里，`scope-of` 走 parent 链**。上游把 tag 写成一个
  symbol 键的 own property，靠 JS 的原型链读出「最近的 tag」；这里三张 `:weakness :key`
  的表（key→parent、context→tag、carrier→key），`SCOPE-OF` 沿 `context-parent` 走。
  两者都答「最近的 tag 胜」，但**只有后者能回答「有没有 tag」**：弱表读 `gethash` 的
  第二值，而 NIL 在 JS 那边是「没有」、在这里得能表示「有 tag 且 tag 是 NIL」，所以 NIL
  不能作 scope key（上游按键的同一性比较，`undefined` 扮缺席这个角色）。
- **carrier 是派生的 context，不是一个不透明的 receiver 对象**。CL 监听器没有 `this`，
  事件总线改从**派发 context 自己**读准入 filter（见 `events.lisp` 的文件头），于是
  `SCOPE-TARGET` 收三参 `(ctx base key)`，答一个 `(context-extend ctx :filter …)`。
  base 只贡献它自己的 filter：context 用 `context-filter`，service 用 `service-filter`
  （上游 `Service[protected symbols.filter]` 的等价物），别的都放行。**副作用一条**：
  scope-tagged 的 `internal/dispatch` 监听会被 carrier 过滤，而上游发那条诊断时根本不带
  receiver。本地代码库里 `internal/dispatch` 的消费者只有各包的 `*.invariant.ts`
  （惯例不移植）与测试，所以这条不可达。
- **`Scoped<T>` 的 brand 是纯类型层**，没有运行期对应物；区分 carrier 与它的 subject 的
  是 carrier 表。`create-scope` 也是同步的，因为 `context-plugin` 返回前插件体已经跑完，
  上游「可用先于 backing fiber 激活」那个窗口在这里不存在。`dispose` 与 `raw-dispose`
  都调 `fiber-dispose`（同步、幂等），上游那个让并发调用共享一次拆卸的 quiescence
  promise 没有对应物。
- **`store.ts` 的读者返回快照，不是活迭代器**。上游排空一张表会让先前取出的迭代器脱离
  （`NamedEntries` 排空后换一张新 Map）；本移植按仓库既有惯例（`util/values`、
  `assistant-stream`）返回快照，`insert` 用一个新 cons cell 的同一性做幂等 undo，
  `entries` 返回新鲜 cons 供 `merge` 就地改写。名字按 `EQUAL` 比较，上游那边是字符串键。
- **`store.ts` 的 `effect` 是手工驱动的**。上游那个生成器的两段语义要照搬：action 抛错
  且新建的层是空的就回收该层；notify 抛错就先跑 disposer（undo＋回收＋二次 notify）再
  抛出。CL 的 `fiber-effect` 不会 drain 一个 `EXECUTE` 从未返回的 disposer，所以这段
  顺序写在 `SCOPED-LAYERS-EFFECT` 自己身上。

- **`core/session` 这一批的边界逐条列在下面。** 它是 `packages/core` 的第二个包，与
  `scope` 共用同一条「伴生件要 `dsh-invariants`」的理由。下面这些边界是落地时的取舍；
  2026-09-23 复核那一轮改掉了其中八条与本移植自己声明的规则相冲突的地方，见第七节。

- **`invariant.ts`（254 行）不移植**，要 `dsh-invariants`，与 settings、credentials、fs、
  scope 四批记的是同一条。
- **五个测试文件不移植**。`tests/invariant.spec.ts`（447 行）要 `dsh-invariants`；
  `tests/typert.spec.ts` 要未移植的 `dsh-typert-registry`；`tests/gen-persistence-catalog.spec.ts`
  （300 行）是 doc-sync 生成器，读整个 TypeScript 工作区并经 `node:fs` 写文件，本移植的
  `known-event-types.lisp` 因此是手写的（上游那份是生成的）；`tests/json.spec.ts`（249 行）
  测的是已经移植的 `dsh.util.values`，重复；`tests/properties.spec.ts`（176 行）要
  `fast-check`。剩下十一个 spec 的用例都在本套件里，或按 CL 的说法重写。
- **`index.ts:937-945` 的 `ctx.inject(['typert'], …)` 与两处 `declare module` 增强不移植**。
  那个服务在本移植里不存在，回调永远不会跑；两处 `declare module` 是类型层的声明，没有
  运行期对应物。同一个 `TypertLookupMap` 还让 `Session` 少了一个「按 id 反查活会话」的
  入口，需要它的时候写 `(session-store-get store id)` 即可。
- **三个「已废弃」的日志读者照旧移植，与上一轮计划的「不移植」相反**。`eventAt`／
  `snapshotEvents`／`ownEvents` 在上游被标为禁止新调用，本移植照样落地，理由有两条：
  fork 路径本身与几乎每条日志用例都要读日志，一个读不了自己日志的包根本无法被验证；
  上游的废弃标记是为它自己的迁移留的，本移植没有要维持的迁移路径。废弃写在各自的
  docstring 里，不复制成另一种 API。
- **`flush` 是同步的**。上游是 `async flush(): Promise<boolean>` 加 `Promise.allSettled`；
  CL 监听器返回值而不是 promise，所以逐个跑、记住第一个失败、在其余跑完后回答「是否有
  监听器参与」。这是将来持久化插件要实现的接口，形状写在 docstring 里。
- **每个入口收「读取方 ctx」**。上游读 `this.ctx`，而 Cordis 的 traceable proxy 会把它重
  绑到调用方，于是 `scope.ctx.sessions.create()` 造出的会话归那个 scope 的 fiber，事件也
  路由给那个 scope。本移植没有 proxy，故显式传参——`create`／`enter`／`fork`／
  `register-message-projection` 四个入口各多一个 ctx 参数，`announce` 与 `flush` 不用，
  它们走 `enter` 捕获的 carrier。这与 settings、llm 两处是同一约定。
- **插件里 `context-get` 只沿 fiber 链上溯，兄弟插件的服务看不见**。这是 cordis 的既有
  语义（`context-service-lookup` 走 `fiber-parent`，root 上才是一次不受限的读），不是本
  包的取舍，但它是使用本包时最容易踩的一条：一个插件要拿 store，得从 root 取好再传进
  去，或者用 `context-inject` 声明依赖。本套件里凡是在插件体内用 store 的用例都按前者写，
  并在 `IN-PLUGIN` 的 docstring 里写明原因。
- **`deep-freeze` 是 identity**，见 `util/values`。本包每个调用点都保留，因为它标注的是
  一份契约而不是一次操作：一份交给多个读者的派生 fold、一份比较依赖的 request header、
  一个交给派生缓存的 event。本移植能声明、不能强制，故 docstring 说清楚它到底不做什么。
- **字符串也是向量**。`(vectorp "x")` 为真，所以「这是不是 JSON 数组」的判据是一般向量
  （`array-element-type` 为 `T`），与 `util/values` 用的是同一条，且必须是同一条：一个
  `content` 是字符串的载荷要么两边都拒，要么两边都收。
- **空对象是 `+empty-object+`**。`session/end-seed` 的 data 在 JS 里是 `{}`，而空 plist
  就是 NIL、NIL 是 null，所以这个包从 `dsh.util.json` 重新导出那个关键字。`header` 里
  的 `adapterDefaults: {}` 同理。
- **`SessionId` 不移植**。`brandString` 是恒等转换，一个会话 id 在这里就是字符串；
  `SessionSeq` 与 `SessionLogOffset` 有校验，两个都留。`Session.seq` 读作
  `SESSION-NEXT-SEQ`：CL 一个命名空间，`SessionSeq` 已经占了那个拼法。
- **节点向量可能被 `adjust-array` 搬迁**。JS 的数组是就地 splice／push；这里
  `SURFACE-MANAGER-NODES` 返回内部向量本身（上游的 getter 也返回同一个数组），但一次
  增长的 append 之后那个向量的同一性不保证。契约是内容与两个 generation 计数器。
- **可选字段一律按「键是否写明」读，不按值读**。`%RECORD-P` 要求非空 plist，所以
  `null` 与「缺席」在 payload 上是两回事；`data`、`ignorable`、`surfaceOp`、
  `sourceEventSeqs`、`header.system`，以及 header 的 `cwd`／`parentSession`／`isSeeded`／
  `origin`／`delegationDepth`／`agentPreset` 十处都按 `%STATED-KEY-P` 判定。原来的
  `ignorable` 与五个 header 标量是按值读的，于是写明的 `null` 被静默当成「没写」——
  那是复核那一轮修掉的第四条，见第七节。
- **JSON 布尔是 T 与 `:FALSE`，两者都要写明**。`false` 与 `null` 在 `dsh.util.json` 里是
  两个值，所以 `isSeeded` 既不能用 NIL 表示 false（那会写出 `null`，上游拒收），也不能读值
  （那会把存下来的 `false` 与缺席合成一件事）。`SESSION-HEADER-IS-SEEDED-P` 负责把它答成
  CL 布尔。这一条是复核那一轮修掉的第五条，见第七节。
- **异步监听器的 rejection 没有对应物**（CL 监听器返回值），`Object.is(x, -0)`、
  `Reflect.getPrototypeOf`、`structuredClone` 三处各有替代，都写在文件头。
- **`deep-equal-json` 的字符串比较是本批逼出来的既有缺陷**。上游 `isDeepEqualJson` 用
  `===`，字符串按值比较；`util/values` 那份用 `eql`，于是同一段文本建出来的两个字符串
  比不相等——两个相等的 JSON 值被判成不同，这是 JSON 比较唯一不该给的答案。它一直没被
  发现，是因为调用方与用例都在传同一个字符串对象。session 的「重写只许改 content」这条
  规则正好要在两份各自重建的数据上比较，于是露出来。已改成 `equal`（数字仍是 `eql`，
  整数与同值浮点仍然不等），见第七节。
- **`core/scope` 的 `invariant.ts` 与 `scoped-events.generated.ts` 不移植**。前者要
  `dsh-invariants`，与 settings、credentials、fs 三批记的是同一条。后者 50 行是
  「事件名 → 路由主体解析器」的映射，由 `scripts/gen-scoped-events.ts` 生成，唯一的读者
  就是那个 `invariant.ts`；没有 invariants 服务，这张表没有消费者。
- **`session/session-projection` 这一批的边界逐条列在下面。** 它是 `packages/session` 的
  第一个包，前置只有 `core/session` 与 `schemastery`，所以这一层其余十六个目录与
  `core` 剩余的六个包都不在此列，它们各自要的 `dsh-tools`／`dsh-agent`／`dsh-invariants`
  见各自的条目。

- **`types.ts` 没有运行期对应物**。24 行里是两个空接口 `SessionProjectionMap` 与
  `SessionProjectionStateMap`，靠领域包 `declare module` 增强来填，编译后不产生任何运行期
  东西。CL 没有声明合并，也就没有东西要翻译：一个领域包用字符串命名它的键、用自己的一套
  形状命名它的状态，这就是那两张表提供的信息。

- **投影键是字符串，不是符号**。它同时是「服务出去的值对象」与「持久缓存行」的键，上游
  按字符串拼、`session-projection-cache` 落盘也按字符串读回来，所以这里保持上游的拼法。
  一行自己的字段（`ver`／`seq`／`val`）反过来是关键字，因为那是本模块的词汇而不是领域的：
  JSON 写出器把关键字键拼成它的小写名字，于是 checkpoints 序列化出来正好是上游那份
  `{"ver":…,"seq":…,"val":…}`。**代价在键那一层**：一份过了 JSON 往返的 checkpoint 外层键
  仍是字符串（所以 `json-object-field` 读得到），内层字段变成字符串（所以 `getf` 读不到），
  换算归 `session-projection-cache` 那个存储后端，与 `settings-file` 换算它自己文档的键
  同一条规矩。两个值对象因此重新导出了 `+empty-object+` 与 `json-object-field`：前者是
  空对象在本移植里的拼法（NIL 是 null），后者是读一个字符串键对象的那条路。

- **`ErasedDefinition` 那一层去掉了**。上游在 `ProjectionDefinition` 旁边留一份类型抹除的
  副本，因为它的驱动机制拿不住注册方给的泛型。CL 没有泛型，所以调用方建的那个定义就是
  驱动持有的那个定义。

- **`Object.is` 是 `EQ`**。两处都用它做引用比较：状态变了没有、原始视图变了没有，这正是
  两道门要的东西。差别只在数字上：上游的 `Object.is` 还把两个相等的浮点算作同一个，所以
  一个 `apply` 重新算出一个等值数字（而不是返回它的入参）的单位，在这里会通知、在上游被
  抑制。单位契约是「不关心的事件返回同一个引用」，所以合规的单位不会落到那一支。

- **视图槽的「缺席」是一个新 cons，不是 `undefined`**。NIL 扮不了那个角色：视图是 JSON，
  而 JSON 的 null 在这里就是 NIL。标记是 `*NO-VIEW*`，一个没有任何视图能 `EQ` 上的新 cons。

- **`structuredClone` 换成 `SNAPSHOT-JSON-VALUE`，并且非 JSON 的状态在 checkpoint 处被拒**。
  两者都是 checkpoint 要的那份脱离副本。上游的 clone 什么都收，把「状态不再匹配它自己的
  schema」留给读的一侧去拒；这里在写的一侧就拒，因为那份副本对非 JSON 状态是 null，而
  null 会作为一个静默错值进入持久缓存。

- **`keys` 过滤器区分「没给」与「给了空表」**。上游跟 `undefined` 比，空数组是「一个都不选」。
  这里 NIL 兼两义，所以收过滤器的三个读入口（`snapshot`、`cached-snapshot`、
  `view-checkpoint`）用 `&optional (keys nil keys-supplied-p)` 另外问一句有没有给。

- **一个畸形的行（键在、值是 null）被读成「没有这一行」，上游会在读 `row.ver` 时抛。**
  `json-object-field` 的第二个返回值才是「键在不在」，本移植只取第一个，于是这一支落到
  「缺席」上：`restoreFloor` 把它算成 0、`restore` 从 `init` 重折整份日志。**答案是对的
  而不是错的**（一次从 0 起的重折给出正确的值），所以这里不另加一道校验——行是对象是
  类型契约，`ProjectionCheckpointRow` 里没有别的形状。

- **注册顺序显式保存**。`Map` 与 `Set` 承诺插入顺序，而驱动顺序、快照里的键顺序与
  checkpoint 的行顺序都跟着它。哈希表没有顺序，所以键表旁边另存一张键的列表，并且照
  `Map` 的规矩做「删了再加就挪到末尾」。

- **`register` 与 `onChanged` 收注册方 ctx**。上游读 `this.ctx`，那是 Cordis 的 traceable
  proxy 把它重绑到调用者的结果，所以经 `scope.ctx.sessionProjections` 做的注册归那个 scope
  的 fiber，卸载那个 scope 就撤回它。本移植没有 proxy，于是注册方 context 是显式的参数——
  与 `core/session`、`settings`、`llm` 三处同一约定。服务自己装的那两个订阅是它自己 fiber
  上的 effect，与上游构造函数里的 `ctx.on` 是同一条边。

- **没有不变式伴生件，上游也没有**。它的 README 自己写着：驱动关系要重跑一遍驱动才能检查，
  那是复制实现而不是发现漂移；服务出去的值那条关系住在每个 carrier 的线路上，那条线路
  不发这个伴生件能观察到的事件。

- **补了一条上游没有的用例**，钉 `keys` 过滤器「给了空表就是一个都不选」。上游的 spec 没有
  覆盖 `keys` 参数，而本移植在这里与上游的差别正是那个「没给」与「空」的区分，所以它值得
  一条自己的用例。其余 28 条与上游一一对应。

- **`core/system-prompt` 这一批的边界逐条列在下面。**

- **`assemble` 是同步的**。上游是 `async`，因为它的瀑布要 await 每个监听器。CL 的监听器
  返回值而不是 promise，所以装配直接返回；监听器抛错沿瀑布的调用者传出，与上游的 rejection
  落在同一处。

- **每个入口收注册方 ctx**。上游读 `this.ctx`，那是 Cordis 的 traceable proxy 把它重绑到
  调用者的结果，所以经 `scope.ctx.systemPrompt.section(…)` 注册的落在那个 scope 的层里、
  卸载那个 scope 就撤回它。本移植没有 proxy，于是 ctx 是显式参数——与 `core/session`、
  `settings`、`llm` 三处同一约定。`assemble` 也收它，理由相同：它是
  `system-prompt/assemble` 瀑布的派发点。

- **位次名是关键字，段名仍是调用方的字符串**。`SECTION_ORDERS` 与 `CONTEXT_ORDERS` 是本
  模块拥有的封闭词汇，关键字是它在 CL 里的拼法（`TOOL_WEB_SEARCH` 写成 `:tool-web-search`，
  与本仓库其余名字一样连字符化）；一个段自己的名字仍是上游那样的字符串。**上游的 spec 少
  列了两个位次名**（`TOOL_COMPUTER_USE` 与 `MCP_SERVERS`），本移植的测试列全，因为它检查的
  正是那张表。

- **装配的三个数组是可增长向量**。瀑布监听器要往里 push（`assembly.sections.push(…)`），
  而 CL 的向量不加 `:adjustable t` 与填充指针就长不大。

- **变量是一张关键字键的 plist，存在性由键回答**。上游的对象按引用名作键，而一个引用名
  可能「注册了但这次没有值」——渲染器要读的正是（在不在，值是什么）这一对。plist 的键总是
  可见，于是 `member` 答存在、`getf` 答值，合起来正好是上游的 `Object.hasOwn` 加
  `undefined`。引用名 intern 成关键字，诊断再把关键字拼回名字。**顺序**：`setf getf` 会把
  一个新键放到表头，所以本移植用一个保持首次注册顺序的小函数写入，诊断里的名字列表因此
  与上游的 `Object.keys` 同序。

- **`Object.hasOwn` 没有对应物，也不需要**。上游要它，是为了让 `{{constructor}}` 摸不到
  `Object.prototype`；plist 没有原型链可查，未注册的引用就是「不认识」——同一个答案，理由
  在这个移植里不存在。

- **变量循环是「活的」，工具提供者相反**。上游遍历一个 `Map`，所以一个提供者在运行中注册
  的下一个变量会被同一个循环看到；本移植的读者是快照，于是重复遍历直到没有未访问的条目，
  访问的集合与顺序相同。工具提供者是另一回事：上游先把它们摊成一个数组，本移植也一样。
  **一处已知差异**：上游「排空的表换一代」会让迭代器看不到重新加进来的同名条目，本移植
  靠「名字访问过就跳过」得到同一个答案——两者只在一个提供者删掉并重注册一个名字、而同一
  张表里还有别的条目时不同。

- **`stable-sort` 顶替 JavaScript 的稳定排序**。JS 的 `Array.sort` 是稳定的，所以同名工具
  保持收集顺序、同位次的上下文保持合并顺序；CL 的 `sort` 不保证稳定，两处因此用
  `stable-sort`。

- **`structuredClone(parameters)` 换成 `SNAPSHOT-JSON-VALUE`**。两者都是工具提供者的参数
  需要的那份脱离副本，一次装配的改动因此到不了下一次。

- **变更通知从注册表自己的 ctx 发出**。上游经 `this.ctx` 发，而 proxy 把它重绑到调用者；
  它自己的文档说这条通知是**不过滤**的（一次全局变更影响每个 scope），所以本移植从唯一一个
  自己没有 scope 的 context 发它。

- **非字符串的段文本在渲染处被拒**。上游的 `invariant.ts` 校验每次装配（名字非空且唯一、
  文本是字符串、变量名合法）。那个伴生件属于 `dsh-invariants`，本移植记档不移植；其中唯一
  会造成静默错误的一条（缺文本的段会被悄悄丢掉）改在渲染处拒绝，其余记在这里。

- **`signal` 只是携带**。`AssembleContext.signal` 上游是一个 Web `AbortSignal`，本包一次
  都不读它：它被交给监听器，本移植也照此办，所以不依赖 `util/timeout`。

- **`dsh-llm` 只是类型引用**。上游把 `ContextSnapshotSection` 与 `ToolSchema` 从 `dsh-llm`
  引进来，但都是 `import type`：段是 `(:name … :text …)`，工具是
  `(:name … :description … :parameters …)`，本移植按 plist 读写，所以系统不依赖
  `dsh.llm.llm`，也就没有一道检查钉住那个形状。

- **`:interpolate` 按「键是否写明」读**。上游测 `interpolate === false`，所以写明的 NIL
  保留字面文本、省略该键就插值。写明的 T 与省略都插值；写成 `:false` 的调用方不在契约内
  （CL 的布尔拼法是 NIL）。

- **两个开关的 schema 不声明默认值**。schema 的默认值是**替换给缺失值**的，而这里的 false
  拼作 NIL，于是 `default(t)` 会把写明的 false 一并换成 T。构造函数改用「键是否写明」读
  它们（`getf` 带默认值就是上游的 `??`），写明的 false 与省略的键因此分得开，省略的键再从
  解析结果里被丢掉。**同一处陷阱的第二例**：`toolOrder` 用 `union` 而不是裸的 `array`，因为
  array schema 会把省略的键解析成它自己的空数组，而那正是唯一无法与「写明空表」区分的答案。
  两条都是本轮测试逼出来的，见第七节。

- **`session-format` 的 `types.ts` 在本移植里是真实的**。上游 230 行全是 `interface` 与
  `type`，编译后零运行期内容；这里它落成 `types.lisp`，因为一件 TypeScript 接口在编译期做
  的事有两件必须由值来做：调用方要构造一条迁移、一个 codec、一个行解码器或一个编码器，而
  一个迁移上下文回答的两个操作必须能按对象分派。前者是结构体（与 `session-projection` 的
  投影定义、`spill` 的 save 请求同一条规矩），后者是两个泛型函数 `EMIT-EVENT` 与
  `EMIT-RUN`，各在收集器、链上的一环、以及编译出的流上各有一个方法。纯类型的那几组
  （`SessionFormatJsonPrimitive`／`Value`／`Object`）没有对应物：JSON 值在这里是
  `dsh.util.values` 一个判定。其余形状都是 plist：artifact 是
  `(:header H :inherited-event-count N :events #(…))`，读头结果是判别式在前的 plist，
  恢复选项是 `(:recovery … :validation …)`，而两个构造函数吃 `&key`——上游那份 options
  对象是摊进链构造函数的，这里调用方把名字写全。
- **`session-format` 的两处 JavaScript 数值语义**。`-0` 不拒绝：它在 CL 里就是整数零，
  `Object.is(value, -0)` 要防的那件事不存在（`core/session` 已记过同一条）。同理
  `session.v9007199254740992.jsonl` 这种名字在 JS 里会被 `Number()` 抹平，这里整数精确，
  于是按 `+max-safe-integer+` 显式拒绝，答案与上游一致。
- **`session-format` 的两个恢复类是同一个结构体**。`CurrentSessionFormatRestore` 与
  `MigratingSessionFormatRestore` 只差一件事：行解码器与收集器之间有没有一条编译出的流。
  这里那是 `MIGRATION` 槽，当前格式时为 NIL，`DECODE-ROW` 有流就把流当 sink 传下去——
  上游把 `this` 当上下文传，而它的 `emitEvent` 正是原样转发给流的，所以这是同一个对象。
- **`session-format` 不依赖 `cordis`，但新依赖了 `dsh.util.json`**。上游把 cordis 列为 peer，
  可七个源文件没有一个 import 它，本移植照此办。`dsh.util.json` 是为两件事新加的：空对象
  `+empty-object+`（`{}` 在这里是那个关键字），以及对象判定——本包的
  `IS-SESSION-FORMAT-JSON-OBJECT` 就是那个包的 `JSON-OBJECT-P`，只是保留上游的名字。
- **`Object.freeze` 一律换成 `deep-freeze`**。读头结果与 artifact 是交给多个读者看的共享值，
  上游靠冻结保证它们不被改写；CL 做不到，`deep-freeze` 是恒等函数，所以那是一条文档约定，
  与前面几处同性质。库自己返回的结构体不冻结：它们是本移植自己的，没有第二个读者。
- **`session-persistence` 的 brand 丢掉了，函数留下**。`SessionPersistenceRevision` 上游是
  `Branded<…>` 的恒等转型，`util/brand` 记档不移植；它留下是因为它是调用方 import 的名字，
  也是上游 spec 调用的名字——与 `spill-locator` 同一条理由。
- **`session-persistence` 没有异步，`signal` 只是携带**。每个答 promise 的操作答它的值，
  这与 `credentials`、`core/session` 的 store 是同一条读法。每个操作的选项里那个取消信号
  本包一次都不读：它交给后端，后端自己去观察，所以本移植不依赖 `dsh-timeout`（上游把它列为
  peer，只被 `import type` 用到）。`AsyncDisposable` 与 `Symbol.asyncDispose` 没有对应物，
  `close` 就是直接调用。
- **`session-persistence` 的接口是抽象类，抽象方法是会 signal 的方法**。`handle.ts` 上游是
  纯接口、`index.ts` 的五个操作是 `abstract`，两者都是编译期义务；这里落成一个 `defclass`
  `SESSION-HANDLE` 加四个泛型函数，每个在基类上的方法无条件 `error`，后端忘了实现就在调用点
  失败而不是编译期——与 `credentials`、`spill-store` 同一个形状。服务名由基类在
  `initialize-instance :before` 里钉死，理由与那三处一字不差。
- **`session-persistence` 的事件类型必须是关键字**。已知词汇表按 `eq` 匹配，而
  `core/session` 的边界写着「把解析出的类型 intern 是持久化插件的活」，所以后端交给
  `VALIDATE-STORED-EVENTS` 的事件类型已经 intern 过；还是字符串的类型在这里算「不认识」，
  于是整份日志被拒——这是安全的那一侧。同理 `request/header` 那条退役形状读的是关键字键
  `:REASON`。被拒的参数 signal 的是 `simple-type-error`，格式控制里带上上游那句原话，
  因为标准 `type-error` 的报告是固定的（`credentials` 记过同一条）。
- **`session-persistence` 的两个共享测试夹具不移植**。`tests/contract.ts`（614 行）与
  `tests/live-write-contract.ts`（282 行）不是 spec，而是给后端包用的契约执行器：一个后端
  包 import `runPersistenceContract` 并交出一个「造一个空后端」的工厂，从此被同一个
  create／open／句柄语义约束。它们的消费者是 `session-persistence-jsonl` 与 sqlite 那两个
  后端，两个都还没移植，所以随它们那一批再落；spec 里用到的那个 `meta` 助手先写进本包
  套件。夹具里的 `oneTurnLog` 之类的语料同批处理。
- **`core/agent` 的发起者作用域是动态变量，不是 async store**。上游两个
  `AsyncLocalStorage`（继承的 Agent 与边界链）加一套 run 记账（活跃计数、`initiatorDrain`、
  重入排除、`isPromise` 判定）全部服务于一件事：一个返回的 promise 活得比建立它的调用久，
  所以它必须被计数、被 drain、被排除在它自己发起的拆卸之外。CL 的边界不可能比调用久，
  于是链、drain、重入排除**都没有对应物**；留下的是一条动态绑定的 registry→initiator
  关联（`*INITIATOR-SCOPE*`），它顺带给出了上游每个实例一份 store 的效果：同一个 image 里
  两个 registry 的边界互不可见。
- **发起者生命周期的三个状态全留，但中间那个不可观察**。`:ACTIVE`、`:CLOSING`、
  `:DISPOSED` 都在，语义也照旧（closing 拒绝新边界而读仍然答，disposed 两者都拒绝）。
  上游的 closing 与 disposed 之间隔着一次异步 drain；这里两步之间什么都不跑，所以
  `:CLOSING` 只对「正在卸载期间注册的监听器」可见。
- **要注册的入口一律吃调用方的 context**。上游的 `register`、`setFactory` 把 effect 装在
  `this.ctx` 上，而 Cordis 的 traceable proxy 把它重绑到**调用方**；`create`/`resume` 又把
  那个 context 作为 `ownerCtx` 交给工厂。本移植没有 proxy，所以 context 是显式的第一个参数——
  与 `core/session`、`llm/llm`、`settings` 同一条约定。
- **没有 traceable 代理，所以服务规范化没有对应物**。上游用 `getTraceable` 把「已经过一个
  context 读出来的工厂」重新追踪到调用方，用 `Reflect.apply` 提供调用方 receiver，再用
  `symbols.original` 剥掉已经存在的影子层。CL 的服务就是它自己的对象，工厂直接调用，槽里
  存的就是它本身。
- **`Agent` 与 `Inbox` 两个接口落成抽象类**。`dsh-agent-loop` 是它们的实现者，而 CL 没有
  「必须实现接口」这条编译期义务，所以每个方法在基类上无条件 `error`：后端忘了实现是
  **调用点**失败，这是动态类型语言能给的最接近的东西（`credentials`、`spill-store`、
  `session-handle` 同）。
- **序列派发的返回值是 bail 值**。`context-serial` 遇到第一个非 NIL 返回值就停，所以一个
  「只记录」的 `agent/created` 监听器必须显式以 NIL 结尾，否则它会把后面的监听器饿死——
  上游写的是 `void lifecycle.push(...)`，`void` 就是这件事。`AGENT-DISPATCH-SERIAL` 的
  docstring 记了这条。
- **`model-selection` 是 plist**。它要与**日志里的** request header 的 `:config` 比较
  （上游一个 `sameRoute` 同时读两边的 `provider`/`model`），而那个 config 在本移植里是
  plist，所以选择也是 plist；`ModelSelectionRef` 是两个字段会被赋值，才是结构体。
- **`core/agent` 的 typert 那段不移植**。`index.ts:257-270` 的 `ctx.inject(['typert'], …)`
  注册两张查找表，`types.ts` 还有两处 `declare module` 增强；`typert/protocol` 记档不移植，
  且这一段在本仓库里一个消费者都没有。这与 `llm/llm` 那批的「typert RPC 面不移植」是同一条。
- **`core/agent` 的测试有四类没有对应物**，都记在第七节：`verify-export-jsdoc.spec.ts`
  （561 行，测的是 `scripts/verify-export-jsdoc.ts` 这个 Node 脚本）、`invariant.spec.ts`
  （45 行，测不移植的伴生件）、`agent.spec.ts` 的四条（typert 查找表、await 每个创建
  监听器、返回 promise 的 rejection 被兜住、traced Service 规范化）、以及
  `agent-initiator.spec.ts` 的七条（全部围绕「返回的 promise 活得比边界久」：重叠 await、
  被覆盖的 `then`、抛错的 species、跨 realm 的 promise、以及分隔 closing 与 disposed 的
  drain）。
- **`core/tools` 及其闭包留作第 4b 批**。它不是「多一个依赖」而是「多三个包」：
  `packages/ptc-runtime/ptc-runtime`（315 行，一个服务接缝加四张排除表）、
  `packages/sandbox/sandbox`（522 行，escalation 编排、roots 推导、失败归因）、
  `packages/sandbox/sandbox-policy`（281 行，策略接缝）。`ptc.ts`（763 行）在运行期调
  `approveEscalation`／`validateEscalationArgs`／`ESCALATION_TARGETS`，`index.ts` 里 68 处
  与 PTC 相关（呈现模式、`tools:ptc-only` 段、生成的 SDK 段、`tools/ptc-dispatch-log` 瀑布、
  transport、run-code 注册），所以摘掉 PTC 等于改写约 1900 行源码与 3800 行测试。`tools`
  的三个 spec 同样不可移植：`gen-tool-catalog.spec.ts`（153 行，测生成器）与
  `invariant.spec.ts`（239 行，测伴生件）。
- **`core/tools` 本身留作第 4c 批，而它 `package.json` 里三个本仓没有的名字复核下来只有
  一个真要落地。** 4b 落地的三个包只解掉 `ptc.ts` 那一支，剩下三个名字逐个查过引用形态：
  `dsh-user-approval`（`packages/interaction/user-approval`，源码 506 行、测试 626 行）在
  `index.ts` 里是**运行期**依赖，`ToolRuntime` 用 `ctx.get('approval')` 读它并把 `ask` 决议
  交给它，所以它是真前置，已在第 4c-1 批落地；`dsh-brand`（`packages/util/brand`）在
  `core/tools/src` 里的唯一用法是 `ptc.ts` 的一处 `brandString<ToolCallId>(…)`，即一个恒等
  转型，记档不移植（与第一节、以及 `core/session` 那批的处理一致）；`dsh-invariants`
  （`packages/runtime-diagnostics/invariants`）在 `core/tools/src` 里**只有** `invariant.ts`
  的 `import type`，而那个文件本身不移植，全仓 `src/` 里没有一处运行期 import 它。
  **所以 4c 的实际闭包就是 `core/tools` 一个包**，`util/brand` 与
  `runtime-diagnostics/invariants` 都留在上游。`invariant.ts`（129 行）与它的
  `invariant.spec.ts`（239 行）不移植，理由与前面几处同类；`gen-tool-catalog.spec.ts`
  （153 行）测的是生成器，也不移植。
- **`core/tools` 是本仓库单批最大的一包，且「落地」与「测得动」是两件事。** 上游 `src` 十个
  文件（`index.ts` 1955、`py-types.ts` 818、`ptc.ts` 763、`json-schema.ts` 656、`schema.ts`
  617、`presentation.ts` 389、`ts-types.ts` 317、`invariant.ts` 129、`types.ts` 60、
  `testing.ts` 42）加 `tests` 十三个 spec（`tools.spec.ts` 2827、`ptc.spec.ts` 2366、
  `py-types.spec.ts` 1172、`scoped.spec.ts` 719、`json-schema.spec.ts` 455、其余八个），
  合计 14532 行——比 4b 三个包加起来还大一个量级。`dsh-tool-bash`
  （`packages/shell/tool-bash`，2185 行）与 `dsh-tool-fs`（`packages/fs/tool-fs`，4496 行）
  是它的**消费者**而不是依赖，只影响端到端验证，各自单列。
- **`core/tools` 按文件层次切三小批，schema 层已落地（4c-2a）。** 切点由 import 形态定：
  `ts-types.ts` 与 `py-types.ts` 的运行期 import 只有 `assertSupportedJsonSchema`，所以它们与
  `json-schema.ts`／`schema.ts` 同属「与运行期状态无关」的一层；`defineTool` 归 4c-4，因为它的
  返回类型是 `index.ts` 的 `ToolDefinition`，而 `schema.spec.ts` 一次都没用到它（用到它的四份
  spec 是 `tools.spec`／`ptc.spec`／`execution-signal-types.spec`／`py-types.spec`）。py-types
  单独一批（4c-2b）：它的标识符判定读的是引擎的 Unicode 表（`\p{XID_Start}`／`\p{XID_Continue}`）
  加 NFKC，那两样在 SBCL 下都没有对应物，需要单独拿主意。
- **schema 层丢掉的都是 JavaScript 的对象模型机器，逐条如下。**
  - **跨 realm 与伪造原型的探测**（`hasIntrinsicConstructor`、`isIntrinsicObjectPrototype`、
    `runInNewContext` 那条 spec）：plist 与向量没有原型可伪造，整组消失。剩下的是「键必须是
    字符串」一条 —— 上游的 `isPlainJsonRecord` 与 `isJsonSchemaRecord` 两个谓词因此合成一个，
    因为后者只多一条「own enumerable 字符串键」，而在本移植里符号键会按自己的拼法被读到错误的
    线上名（键是 `("type" "string")` 里的字符串，节点才是 schema）。
  - **稀疏数组与装饰数组**：向量没有空洞、也带不上额外属性，`isPlainJsonArray` 只剩「一般向量」
    一条判据，与 `util/values`、`core/session` 用的是同一条。
  - **会抛的 getter 与 `Object.defineProperty` 安装**：plist 没有 getter，一个节点的属性不会被
    读两次，上游那个 `catches` 帧没有东西可兜；`CompileRoot` 那层「先占位再填」的间接改成直接
    返回。
  - **显式任务栈**：上游三趟遍历（子集检查、值校验、作者 schema 编译）都用显式栈换栈安全。
    **4c-2b 更正了这条**：原先写的是「一律递归，实测 10 万帧无碍」，而那个数并没有量过——py-types
    的深链用例真的把子集检查推到 10 万层，控制栈在 2 万层上就没了（见第七节）。现在**子集检查**
    （`%check-schema-node`）拿回显式任务栈，与上游同；它带的路径也从「每层拼一个越来越长的字符串」
    改成「反序的段表」（`%path-string` 只在真要报 violation 时展开），于是那趟遍历既是栈安全又是
    线性时间。**值校验**仍递归，与 `util/values` 是同一条决定；它最深的用例是 5000 层，控制栈
    装得下。
  - **`__proto__`**：上游用 `defineProperty` 让它成为数据而不是对原型的赋值；plist 键没有这层
    含义，那条用例照旧成立（参数名就叫 `__proto__`）。
- **schema 层有两处行为偏离，都是本移植的数值与键模型更宽。** 一是 **`-0` 是合法的 JSON
  数字**：上游的 `isJsonNumber` 拒它，因为 `JSON.stringify(-0)` 是 `"0"`；本移植的写出保留符号、
  读回不丢，所以 `-0.0` 在这里无损，schema 常量与它下面的值一律收下（`util/values` 的文件头早
  就为同一件事写过理由）。二是 **符号键是合法的 JSON 键**：上游拒符号键（JSON 会丢掉它），这里
  的键是 plist 的键、始终可见。
- **`{}` 与「空的属性表」在编译结果里必须是 `+EMPTY-OBJECT+`。** 空 plist 是 NIL、NIL 是 null，
  而 null 不是 schema 对象，所以「作者写 `type: 'json'` 且没有标注」与「参数表为空」两处若编译
  成 NIL，结果会被自己的子集检查拒掉。这是本批落地时踩到的一处，见第七节。
- **codegen 层（4c-2b）拿主意的四处，逐条如下。**
  - **`\p{XID_Start}`／`\p{XID_Continue}` 是推出来的，不引依赖。** SBCL 的 `sb-unicode` 有 NFKC
    （`normalize-string`），却没有这两个属性，`cl-unicode` 里也没有，所以按 general-category 推：
    Start 是 Lu/Ll/Lt/Lm/Lo/Nl 加六个 `Other_ID_Start`；Continue 是 Start 加 Mn/Mc/Nd/Pc、加四个
    `Other_ID_Continue`、再加 U+200C／U+200D（Unicode 15.1 起入选），`_` 按文法也可当头。NFKC
    稳定用往返判定。读的是 SBCL 编译时那张表，与上游读引擎的表同性质，只是版本未必相同。
  - **大小写是单字符映射。** `toUpperCase()` 可能返回多个字符（`ﬁ` 变成 `FI`），`char-upcase` 只
    返回一个，于是从这种头派生的类名与上游不同：`ﬁnd` 在这里是 `FindArgs`，上游是 `FIndArgs`。
    两边各自一致地把那个类名引用下去，所以生成的块仍然自洽。
  - **类名上限数的是字符，不是 UTF-16 码元。** 上游在 120 码元处切、并把可能切半的代理对丢掉；
    CL 字符串是码点序列，所以这里同样在 120 字符处切而**没有半对可丢**——同一个 astral 名字在上游
    切到 60 个字符，这里 120 个。上限买到的性质（单字段对象深链是线性而非平方）不变。
  - **上行「按大小写表派类名」那条用例整条丢弃。** 它钉的是「头的首字母大写读的表与裸名判定读的
    表不是同一张」，而两份引擎在它的码点上不一致（SBCL 把 U+019B 映射到自己，Node 映射到
    U+A7DC），按本批的决定丢弃而不是改写。
- **`util/json` 的写字符串补上了 ES2019 的 well-formed stringification（4c-2b 查出的既有缺陷）。**
  py-types 的 `Literal[...]` 与工具名注释都「借」`JSON.stringify` 的转义（上游那张 spec 就叫
  `leans on JSON.stringify to keep a Literal parseable`），而本移植的写出只有 C0 转义，孤立代理
  原样写出——那不是可编码文本，也不是上游的行为（上游转义成 `\ud800`）。现在 `%write-string` 把
  U+D800–DFFF 也转义（小写，与 `JSON.stringify` 同）。**顺带更正一处既有偏差**：SBCL 的 `~x` 印
  大写，而 `JSON.stringify` 的转义是小写，所以 C0 那一处也一并改小写；py-types 的 `%describe`
  原来同样印出 `\uD800`／`\x1B`，改用自带的 `%py-hex` 印小写。
- **`integer` 收下整值浮点，与上游的 `Number.isInteger` 对齐（4c-2b 更正）。** 上游的整数判据是
  `Number.isInteger`，它收下从 `1e5` 这种字面量来的数（JS 里没有别的整数）；本移植原来要求
  `integerp`，于是 `1e5` 读成的双精度 `100000.0` 会被自己的子集检查拒掉，与上游
  `jsonSchemaToPy({ type: 'integer', const: 1e21 })` 那条用例对不上。现在子集检查与值校验共用
  `%json-integer-p`（整数，或无小数部分的浮点），`1.5` 仍然被拒。
- **`core/tools` 的测试里有一处 mount 是惰性的，本移植省略并记为偏离。**
  `tests/tools.spec.ts` 在运行期 import `dsh-agent-loop`，只用在那个 spec 的 `approvalSetup()`
  里（`await ctx.plugin(AgentLoop, { agents: [] })`），服务于 `ask routing through
  ctx.approval` 那 7 个 `it`。但 `ToolRuntime` 只 `static inject = ['systemPrompt']`，
  `approval` 与 `sandboxPolicy` 都是 `ctx.get(…)` 的**机会式**读取（`approval` 缺席时 `ask`
  直接转 deny），`ApprovalService` 也不读 `agentLoop`——所以那个 mount 对这 7 个用例是
  **惰性的**，挂与不挂行为相同。4c 因此不把 `agent-loop`（上游 `src` 2469 行、`tests` 13266
  行）拉进闭包，测试里省掉这一句 mount 并在这里记档；同一夹具里的 `AgentRegistry` 同理。
- **`core/tools` 的运行期层（4c-3）的边界逐条列在下面。** 落地的是 `index.ts`（1955 行）、
  `ptc.ts`（763 行）、`testing.ts`（42 行），加上 `schema.ts` 里随它一起落地的 `defineTool`
  （约 90 行）；`presentation.ts`（389 行）与 `types.ts`（60 行）是**纯类型层**，与前面几批的
  处理一致，记档不移植——`types.ts` 的两个会话事件名 `tool/ptc-dispatch-start`／
  `tool/ptc-dispatch` 已在 `core/session` 的已知事件词汇表里（4c 侦察时核实过，不必再补）。
- **`index.ts` 与 `ptc.ts` 合成一个文件 `index.lisp`。** 两个上游模块互相 import：`ptc.ts` 取
  `index.ts` 的 staged scheduler／`executionMode`／`schemas`，`index.ts` 经 `ptc.ts` 的
  `createRunCodeTool` 造 transport。ES module 能解这个环，串行编译的 ASDF 不能，而本仓不用前向
  声明（见 `cordis/src/package.lisp` 与 `cordis-loader/src/entries.lisp` 的两处同类说明）。接缝在
  两个方向上都成了参数：工厂收注册表，注册表的构造器一次都不碰它。
- **工具定义是「字符串键 plist」，不是关键字键 plist。** `ToolDefinition extends ToolSchema`，
  而两个 SDK 投影读的是同一份对象，所以定义保留 `"name"`／`"description"`／`"parameters"` 与它
  `"output"` 子 plist 的线上拼法，运行期专用的成员也作为字符串键搭车；这样一份定义能直接喂给
  `render-tools-sdk` 与 `render-tools-sdk-py`（它们用 `%field` 读字符串键），正是上游靠共享
  interface 拿到的那条性质。`defineTool` 的入参是**关键字** plist（`:name`／`:output`／…）。
- **模型可见的 tool schema 是「关键字键 plist」，SDK 投影是「字符串键 plist」。** 两个消费者
  要的形状不同，而这是本仓已有的约定而不是本批发明的：`core/system-prompt` 的工具 provider 用
  `(getf tool :name)` 读，`core/session` 的 request header 也装 `(:name :description :parameters)`；
  两个 SDK renderer 则读线上名。所以 `schemas()`／`wire-schemas` 答关键字键，`sdk-schemas` 答字符串键。
- **运行期的「机会式服务读取」改成从根上下文读。** 上游用 `ctx.get('approval')` 一族，靠 Cordis 的
  isolate 让**同级插件**的服务对每个上下文可见；本仓的服务查找是沿读取方自己的 fiber 链走的，
  同级插件的服务在自己的上下文中**看不到**（实测：`cannot get property … without inject`）。
  这三处（`ptcRuntime`／`approval`／`sandboxPolicy`）于是从 `(context-root ctx)` 读——那正是
  `cordis-timer` 为同一目的用的上下文，且根上下文对查不到的名字答 NIL 而不 signal，与上游的
  `undefined` 同义。不把它们放进服务的 `:inject` 是上游自己的决定（否则 `mode: native` 的部署
  也会被一个不存在的 PTC runtime 拖住），照抄。
- **注册／限制／守卫／`presentAs` 都多收一个「注册上下文」实参。** 上游读 `this.ctx`，Cordis 的
  traceable proxy 会把它重绑到调用方；本仓没有 proxy，所以按 `core/system-prompt` 立下的约定
  把上下文写成显式参数。`presentAs` 的复合 effect 也因此在注册失败时手工回滚（先撤 mode 再重抛），
  因为 `fiber-effect` 只兜住自己那次 EXECUTE 收集到的 disposer。
- **`Error.name` 是小写字符串，取消的两个规范结果除外。** 上游报告 `{ name, code }`，`name` 是
  Error 子类的构造器名（字符串）。LLM 的错误单元早就记下本仓的拼法：`(class-name (class-of c))`
  再 `string-downcase`，于是 `ToolNotFoundError` 报 `"tool-not-found-error"`。**它必须是字符串而
  不是符号**——这份 info 搭在持久结果上，符号没有 JSON 拼法，带符号的结果根本过不了无损物化
  （这条是本批落地时踩出来的，见第七节）。只有两个取消结果用字面量 `"AbortError"`，因为上游那两处
  是手写的字面量而不是派生的，在这里派生就要凭空造一个上游没有的条件类。
- **`additionalContexts` 恒为一般向量。** 上游是数组；本仓的数组是 general vector。列表会被无损
  走查当成对象读（键是消息 plist，不是 JSON 键）而整份结果被拒，所以三处合流点（deferred 与
  结果自身的、post-policy 决策的、wrapper 写回的）都在边界上 coerce 成向量。
- **PTC 的 dispatch 车道是串行的。** 上游的 per-run scheduler 让 parallel 分类的子调用重叠、
  用 head-of-line 游标按提交序提交；本仓没有事件循环，程序的 binding 调用在宿主自己的执行里
  一个接一个跑完。队列、池上限、barrier 标志与 wakeup 协议都没有东西可协调，**保留的是车道买到的
  顺序**：dispatch-start 追加 → prepare → body → finalize／finish → settle 追加，全部按提交序；
  `maxParallelSubCalls` 配置仍然解析与校验（它同时是文档契约），只是不再有池可限。取消同理：一个
  「已排队未开始」的子调用在串行执行里只可能是程序还没走到的那个。
- **`TOOL_RUNTIME_SCHEDULER` 是导出的函数** `tool-runtime-scheduler`，答四段 plist；上游用一个
  私有唯一符号把它挡在生成的服务 API 之外。取消是**观察**而不是赛跑：没有事件循环，只可能在
  某一阶段开始前或它自己的同步工作期间观察到 abort，管道保留上游的检查点与两个规范结果
  （`ABORTED`／`ABORTED_BEFORE_DISPATCH`），`fuseToolSignals` 是真实现。
- **`tools/result` 用 `context-parallel` 派发。** 上游用 `emit`，而本仓的 emit 不兜抛出的监听器，
  观察者失败绝不该让调用失败。代价是 `internal/dispatch` 诊断对这一事件报 `:PARALLEL` 而上游报
  `emit`；每个失败监听器各记一条 warning（从 `aggregate-error` 里拆出来），与上游的逐条告警同形。
- **escalation approver 是一个适配器类。** `approveEscalation` 需要一个 approval 对象，上游的
  `escalationApprover` 是结构化 interface，所以 approval 服务零 import 就满足它。CL 没有结构化
  类型，`dsh.sandbox.sandbox` 留下的抽象类 `ESCALATION-APPROVER` 正是为这件事（「工具层的 approval
  对象靠继承满足它」），于是本文件定义那个子类并把每个请求转发给 `APPROVAL-SERVICE-REQUEST`。
  代价是 `core/tools` 对 `user-approval` 多了一条**运行期**依赖，上游只需一个类型 import。
- **`properties.spec.ts`（175 行）落地，生成器是本仓自己写的**（`tests/properties.lisp`，
  347 行）。它是 schema 层的性质测试：`parameterSchemaSpecToJsonSchema` 的 `required` 必须逐层与
  spec 相符，**满足 spec 的生成实参必须过** `validateArgs`，另有四条 totality 性质。本仓没有
  fast-check，所以随机源是自己写的 MMIX 线性同余发生器，**每次迭代从 `+PROPERTY-SEED+` 加迭代号
  重新播种**：fast-check 买的是收缩（报最小的失败输入），这里买的是确定性——失败会报出迭代号与
  种子，照那个数重跑就能重放，这正是收缩器存在的目的。每条性质跑 200 次（上游框架默认 100，
  确定性源下次数越多越好）。**两处形状按本仓的模型改写**：生成布尔值时只在 `T` 与 `:FALSE` 两个
  JSON 布尔里取（上游的 `fc.boolean()` 会给出 `NIL`，而 `NIL` 在这里是 null——合法的 `null`、
  非法的 `boolean`）；负数零不过滤（上游过滤是因为 `JSON.stringify(-0)` 写成 `0`，本仓的写出保留
  符号、读回不丢，过滤只会删掉合法值）。**落地时踩到一处「`{}` vs NIL」**：删掉唯一一个必填键后
  剩下的应当是 `+EMPTY-OBJECT+` 而不是 NIL，否则报的是 `must be an object` 而不是
  `missing required property`，性质会假失败（上游那条 `Object.fromEntries` 给的是 `{}`）——这是
  本仓这类缺陷的第 N 次现身，见第七节。
- **`execution-signal-types.spec.ts`（104 行）不移植**：整份文件是 `expectTypeOf`／
  `@ts-expect-error`，钉的是 TypeScript 的类型推断，本仓没有编译期类型。
- **`gen-tool-catalog.spec.ts`（153 行）与 `invariant.spec.ts`（239 行）本批同样不移植**，理由与
  4c-1 记的一致（前者测的是仓库脚本 `scripts/gen-tool-catalog.ts`，后者是伴生件）。
- **`ptc-runtime` 这一批的边界逐条列在下面。** 它是 `packages/ptc-runtime` 的唯一目录，上游
  两个文件里 `index.ts` 落地、`types.ts` 不落地。
- **`ptc-runtime` 的 `types.ts`（162 行）不移植**。与 `llm/messages` 的 `types.ts`、
  `session-format` 的 `types.ts` 不同，它**没有任何运行期常量**：全是 `interface`／`type` 与
  一个 `declare const` 品牌，编译后不产生东西。四个运行期类型（请求、规格、结果、失败）在
  本移植里是 plist，形状写在 `index.lisp` 的 docstring 里。
- **四张排除表是「字符串列表加一个谓词」，不是集合**。`ReadonlySet<string>` 上游用 `.has`
  问，这里用 `reserved-binding-global-p` 一族问，成员测试是 `STRING=`：两个相等的字符串
  永不 `EQL`，默认测试会对表里每一个名字答 NIL。表本身是 `defparameter` 而不是
  `defconstant`，理由与 `util/values` 的列表常量同——SBCL 重载 fasl 时按 `EQL` 比较常量，
  读器造出的 cons 每次都是新的。
- **`DUNDER_MEMBER` 的锚点是 `\z` 而不是 `$`**。上游 `/^__.+__$/` 在 ECMAScript 里（无 `m`
  标志）只匹配输入的最末尾，而 PCRE 的 `$` 还匹配末尾换行之前，于是 `__x__` 后跟一个换行
  的名字在上游被接受、在这里会被拒。`\z` 是 PCRE 的「最末尾」，两边由此一致。
- **`ptc-runtime` 的服务名是符号 `PTC-RUNTIME`**，不是上游的字符串 `"ptcRuntime"`。上游
  消费方写 `ctx.ptcRuntime`，本移植按注册名解析服务，camelCase 属性对应的拼法是 kebab-case
  符号，所以名字是 `+PTC-RUNTIME-SERVICE-NAME+`，消费方 import 这个常量。
- **抽象成员是泛函数**。`language` 与 `isolation` 上游是抽象只读成员，这里是无默认值的
  泛函数（基础方法调 `%unimplemented`）；`executionInstructions`／`sandboxMode`／`timeout`
  三个是带默认值的取值器，默认值留在基础方法里。
- **`ptc-runtime` 没有异步，`signal` 只是携带**。`run` 上游答 promise，这里答它的值；
  程序失败在两边都是结果里的一个字段，而不是从 `run` 里逃出来的信号。取消字段是一个
  `DSH.UTIL.TIMEOUT:ABORT-SIGNAL`，本文件一次都不读它，所以类型只在 docstring 里点名。
- **`sandbox-policy` 这一批的边界逐条列在下面。** 它是 `packages/sandbox` 的第一个目录，
  上游三个源文件里 `index.ts` 与 `session-mode.ts` 落地。
- **`sandbox-policy` 的 `invariant.ts`（43 行）与 `invariant.spec.ts`（53 行）不移植**。
  它要 `dsh-invariants` 的注册面，与 `settings`、`credentials`、`fs`、`session`、
  `system-prompt`、`agent` 那几处同类。它检查的东西里唯一会造成静默错误的那条（配置里的
  模式不在封闭词汇表内）改在装配处拒绝，即 `validate-config`。
- **`sandbox-policy` 的模式是关键字，配置键是连字符拼法**。`SandboxMode` 那个三元的封闭
  联合在 `session-mode.lisp` 里是 `:READ-ONLY`／`:WORKSPACE-WRITE`／`:DANGER-FULL-ACCESS`，
  于是 `cond` 按 `EQL` 分派；`workspaceRoot` 是 `:WORKSPACE-ROOT`，`static Config` 是服务的
  `CONFIG` 槽，与其余每个已移植服务同形。
- **`sandbox-policy` 的活 agent 是运行期依赖，不是类型依赖**。上游 import `dsh-agent` 只为
  两处 `declare module` 增强，读 `agent.session` 是属性读；本移植的 `assemble-context-for`
  把活 agent 放进 context，所以 `DSH.CORE.AGENT` 是真依赖。
- **`sandbox-policy` 的请求期贡献是可选的注入**。上游 `ctx.inject(['systemPrompt'], …)` 在
  那个服务出现时跑回调、并在提供者更换时重跑；`CORDIS:CONTEXT-INJECT` 是同一个构造，所以
  策略服务在没有提示词注册表时也能挂载并工作——本包所有非提示词的用例都靠这一点。
- **`sandbox-policy` 的根只查绝对拼法，不查宿主身份**。`isAbsolute` 换成
  `DSH.UTIL.HOME-PATHS:ABSOLUTE-PATH-P`，即「有没有前导分隔符」而已。带 `..` 或 symlink 的
  根原样保留，这正是要点：解析文件系统身份是执行后端在自己宿主上的事，这个所有者不该改写
  它拿到的东西。`process.cwd()` 换成 UIOP 的工作目录去掉尾分隔符，`JSON.stringify` 换成
  本仓的 `JSON-STRINGIFY`。
- **`sandbox-policy` 的不可达模式分支是可达的，且保留**。上游的 `default` 臂收敛到 `never`，
  只是一个静态穷尽性守卫（带 v8 ignore）。这里没有类型层挡住调用方把词汇表外的模式交给
  `RESOLVE`，所以那一臂保留并 signal。
- **`sandbox` 这一批的边界逐条列在下面。** 它是 `packages/sandbox` 的第二个目录，上游四个
  运行期文件全部落地。
- **`sandbox` 的模式是关键字，`EscalationOutcome` 也是**。所以 `approve-escalation` 末尾的
  分派是 `case` 加 `EQL`，而 `assertNever` 换成 `DSH.UTIL.VALUES:ASSERT-NEVER`（import 而不是
  重写）。模型可见的三处文本按 `%MODE-NAME` 渲染关键字（`string-downcase` 自己的名字）。
- **`WIDER_MODES` 是点对 alist，`ESCALATION_TARGETS` 是向量**。前者 `Record<string, readonly
  SandboxMode[]>`，键是关键字、值是向量，没有行就是上游的 `undefined` 行（这正是
  `:DANGER-FULL-ACCESS` 的每一次加宽都 fail closed 的原因）；后者是数组，即本移植里 JSON
  数组的形状。两者都是 `defparameter`。
- **`sandbox` 的 `EscalationApprover` 是类加泛函数**。上游的结构化 `{ request }` 形状是
  interface，这里是类加一个泛函数，基础方法 signal——子类忘了实现会响，而不是答 NIL（NIL
  不是一个 outcome）。审批通道因此不依赖 approval 或 agent 包。
- **`sandbox` 的 `undefined` 是 NIL，`trim()` 是 ASCII 空白上的 `STRING-TRIM`**。参数配对
  校验靠 NIL 区分缺席，空串在两边都是「给了」；`trim()` 的差异是 JavaScript 还裁 `\v`、
  `\f` 与 Unicode 空格，一个只由那些字符组成的理由在这里会被当成空白句拒掉，而上游的结局
  相同。
- **`sandbox` 的 Node spawn 错误对象是 plist**。`error.code`／`.path`／`.syscall` 是
  `:CODE`／`:PATH`／`:SYSCALL`，「属性不在」是「键不在」，靠 `(member :path failure)` 问——
  键在而值是 NIL 是「属性存在且为 null」，与上游一致。cwd 探测是
  `UIOP:DIRECTORY-EXISTS-P` 加 `SB-POSIX:ACCESS`（`X-OK` 是整数 `1`），两步同在一个
  `handler-case` 下，所以缺失或不可读的 workdir 是「不可用」而不是致命。
- **`sandbox` 的 stderr 切分是手写的**。`stderr.split(/\r?\n/)` 是本文件唯一的正则，而
  `CL-PPCRE` 不是本包的依赖，所以切分器按 `#\Newline` 走、遇到前一个 `#\Return` 就回退一格，
  答案是一个列表（文件外没人看它，其余每个向量都是上游声明为数组的形状）。同理
  `EXECUTABLE_SPAWN_CODES.has(code)` 是 `member` 加 `STRING=`。
- **`sandbox` 的测试有三处移植判断**，都记在第七节：symlink 那条（Linux 上照跑，
  `sb-posix:symlink` 在 `util/atomic-write` 已有先例）、TMPDIR 相关那条（靠
  `uiop:temporary-directory` 而不是读环境变量）、以及 `is-runner-spawn-failure` 的
  「cwd 不可用」那一族（上游的 win32 分支没有对应物）。
- **`interaction/user-approval` 这一批的边界逐条列在下面。** 它是 `packages/interaction` 的
  第一个目录，上游三个源文件里只有 `index.ts` 落地。
- **`user-approval` 的 `types.ts`（91 行）不移植**。纯类型层：只声明 id 品牌、outcome 联合
  与请求事件接口，编译后不产生东西。CL 没有「只有类型的模块」，所以那三个形状写在承载它们的
  函数 docstring 里。`ApprovalRequestId` 上游是品牌字符串，而品牌是类型层装置（见第一节），
  这里就是一个普通字符串，`random-uuid` 造它。
- **`user-approval` 的 `invariant.ts`（112 行）与 `invariant.spec.ts`（106 行）不移植**。
  它要 `dsh-invariants` 的注册面，与 `settings`、`credentials`、`fs`、`session`、
  `system-prompt`、`agent`、`sandbox-policy` 那几处同类。
- **`user-approval` 的两个封闭联合是关键字**。`ApprovalOutcome` 是
  `:ALLOWED-ONCE`／`:REJECTED`／`:CANCELLED`／`:UNAVAILABLE`，`ApprovalPolicy` 是
  `:ASK`／`:NEVER`，于是 `cond` 按 `EQL` 分派、`member` 校验、`case` 穷尽。一个不在词汇表里
  的应答被归一成 `:UNAVAILABLE` 而不是原样透传，因为「应答者答了别的词」与「没有应答者」对
  调用方是同一件事。策略名渲染成模型可见文本时按 `%POLICY-NAME` 走（`string-downcase`
  自己的名字），与 `sandbox` 的 `%MODE-NAME` 同形。
- **`user-approval` 的配置键是关键字**。`static Config` 是服务的 `CONFIG` 槽，`:POLICY` 是
  它唯一的键，schema 给 `:ASK` 兜默认。`policy` 不在词汇表里时在**装配处**被拒，而不是等到
  第一次请求。
- **`user-approval` 的请求期贡献是可选注入**。与 `sandbox-policy` 同形
  （`ctx.inject(['systemPrompt'], …)` 对 `CORDIS:CONTEXT-INJECT`），所以策略服务在没有提示词
  注册表时也挂载并工作，本包非提示词的用例都靠这一点。
- **`user-approval` 里缺席的可选成员是 NIL，而显式 `null` 会被丢掉**。上游按
  `!== undefined` 展开 `callId` 与 `reason`，所以显式 `null` 与空串都会落进事件；这里「成员
  不在」与「成员是 NIL」是同一件事，于是显式 `null` 被丢掉而空串两边都保留（CL 里 `""` 为真）。
  本仓没有生产者发 `null`，钉形状的那条用例是省略成员而不是置 `null`。
- **`user-approval` 的 `request` 是同步的，abort 赛跑是「派发后再查一次」**。上游 await
  应答者阶段并与请求 signal 赛跑，所以「应答者还没回时 abort 落地」由 abort 胜出、迟到的应答
  被丢弃。这里没有事件循环，应答者阶段在调用内完成，abort 只能在派发前或派发中被观察到，
  于是 dispatch 之后的第二次检查就是那条 race。这也是本包唯一一处「行为等价但机制不同」的
  地方，用例把它钉成：问题期间 abort 胜出且 `approval/decided` 只有一条。
- **`user-approval` 把抛错的应答者兜成 `:UNAVAILABLE`**。上游靠 promise 的 rejection 被
  `decide` 的 race 收敛；这里没有 promise，一个同步抛错的监听器会顺着 `context-waterfall`
  冒出来，所以整段派发包在 `handler-case` 里，与 `sandbox-policy` 对可选注入的处理同一条
  思路：接缝上的第三方代码不该让调用方拿到一个逃出来的条件。
- **未修：`spill/spill-local` 的测试夹具每跑一次漏一个 `/tmp/dsh-spill-test-<hex>/`。**
  本批跑全量冷构建时观察到 `/tmp` 里积了七个，逐个核对时间戳发现每跑一次套件恰好新增一个。
  根因不在被测代码，而在夹具的 `remove-tree`（`tests/suite.lisp`）：它靠
  `uiop:directory-files` 与 `uiop:subdirectories` 枚举一个目录的子项，而这两个函数在 SBCL 上
  默认 `:resolve-symlinks t`，**一个断链（broken symlink）两个都不报**。`store.lisp` 那批用例
  恰好会造出这种形状：`session-<id>/link.txt` 指向同一个根下的 `target.txt`，而后者并不存在。
  于是 `remove-tree` 认为目录已空、`sb-posix:rmdir` 报 `Directory not empty`，这个条件又被
  `run-tests` 里的 `ignore-errors` 吞掉，整棵 scratch 树留在 `/tmp`。修法是让枚举不解析符号
  链接（`(directory … :resolve-symlinks nil)`，或直接走 `sb-posix` 的 `opendir`／`readdir`），
  并且**别让 `ignore-errors` 把它盖住**——`sandbox-policy` 那处同类缺陷也是被保守分支盖过才
  拖到收尾才发现的（见第七节）。本条未改，因为它落在上一批已验收的包里，改它要重跑那一包的
  冷编译；留待用户定夺。
- **`packages/typert/protocol` 不移植**。987 行里 573 行是 `types.ts`，**纯类型层**：
  只有 `interface`／`type` 与三个 `declare const … unique symbol`，编译后不产生任何运行期
  东西；而 `TypertLookupMap`、`TypertContextMap`、`TypertRemoteMap` 这几个空接口靠
  `typert/generator` 的 `declare module` 增强来填，那是**构建期的 TS AST 代码生成器**
  （依赖 `typescript` ^6.0.3），本仓库没有、也不该有。运行期那半（`Remote`／`RemoteScope`
  装饰器、`remoteMethods`、`bindTypertRemote`、`TypertRemoteService`）的唯一生产者是 TS
  标准装饰器协议（`ClassMethodDecoratorContext` 加 `context.addInitializer`），唯一消费者
  是 `packages/api/*`（gateway、remotes、session-controller、settings-controller），四个
  都未移植；CL 没有装饰器，模拟它要么改 MOP 要么改调用约定，而没有消费者。剩下唯一不依赖
  这两半的是 `isTypertRemoteSegment`（判一个字符串里有没有 `.` 段），五行的判定不值得为
  它单开一个系统。

- **`core/agent-tool-presentation` 的三个导出常量在 CL 里是宏元数据。** 上游是
  `export const name`／`inject`／`Config` 加一个 `apply`；本仓的 `DEFPLUGIN` 把它们收成一个
  已注册的插件（名字取自符号、`:inject` 是依赖表、`:config` 是校验器），所以没有 `inject` 这个
  变量可读——一个要核「这个插件的 inject 恰是 `['tools']`」的用例读的是
  `(plugin-spec-inject (lookup-plugin 'tool-presentation))`。运行时的服务键是 `ptc-runtime`（上游
  的字符串 `'ptcRuntime'`），而它**不是**依赖：`native` 行必须能在不组合 PTC runtime 的部署里
  挂上，所以等待写成 `apply` 内的 `context-inject`，只在 `ptc`／`both` 时执行。
- **`core/agent-default-model` 的 `ReasoningEffortId` 不再是一次恒等转型。** 上游用
  `ReasoningEffortId(settings.reasoningEffort)` 给它加一个 phantom 类型；brand 没有运行期对应物，
  所以 selection 里就是那个字符串本身。同理，两个 TS interface（`AgentDefaultModelSettings`、
  `Config`）与那句 `declare module '@deepseek-ai/cordis' { interface Context { agentDefaultModel } }`
  通知没有运行期对应物：CL 没有声明合并，服务按名字解析，消费者的类型即它导入的那个符号。
  两个包都没有 `invariant.ts`／`types.ts` 伴生件，所以除上面两条外没有额外的「不移植为什么」。

- **`core/agent-loop` 的 `invariant.ts`（65 行）不移植**，理由与 settings、credentials、fs、`core/tools`
  几处同类：它唯一的读者是 `dsh-invariants`，而那个服务记档不移植。`index.ts` 里唯一用到
  `dsh-brand` 的地方是第 429 行那句 `brandString<SessionId>(…)`，是恒等转型，落成那个字符串即可。
- **`core/agent-loop` 按文件切五批，5a／5b／5c 已落投影层、流层与调度层。** 待落的是 `agent.ts`
  （620 行）与 `index.ts`（945 行）；它们的边界随各自那一批补进本节。前两批没碰 JavaScript 语义
  之外的难处，5c 的主要重写是并发池变一条车道（见下一条）。
- **投影层（5a）的边界逐条列在下面。**
  - **收件箱状态里的两个列表是向量**。`UserMessage[]` 是 JSON 数组，本仓的数组是 general vector；
    列表会被无损走查当成对象读，整份状态过不了自己的 schema。所以 `next-turn`／`next-step` 以及
    每次 splice 的 `inserted` 都是向量，`init` 也答空向量。
  - **`agent/inbox/spliced` 的 `:target` 是关键字**。上游是字符串（`'next-turn'`）；本仓的封闭联合
    标签一律是关键字（`case` 按 EQL 派发，JSON 写出器把关键字拼成它的名字），所以线上仍是
    `"next-turn"`，与 `sandbox/mode` 的 `:mode` 同一条。
  - **`hasPending` 与 `claim` 在 agent-loop 里声明**。`dsh.core.agent` 的 inbox 契约只带了
    `clear`／`append`／`prepend`／`replace`／`remove`／`splice` 六个（那个包落地时还没有实现者），
    驱动要用的这两个于是在本包声明，名字仍按契约的 `INBOX-` 前缀。
  - **`ReactLoopInbox` 专门化两个 reader**。基类把两个列表放成槽位（供静态实现直接读），这一个
    的列表来自活跃投影，所以 `INBOX-NEXT-TURN`／`INBOX-NEXT-STEP` 是特化方法而不是槽位读取。
  - **NaN 护栏去掉**。`Number.isNaN` 两支是给 JavaScript 算术的；日志与调用方给的都是整数，留下
    的是截断与钳制（负数起点的语义照旧）。这一条测试也随之改写（用越界起点测钳制，不用 NaN）。
  - **`sourceEventSeqs.includes(seq)` 是 `MEMBER`（EQL）**。上游 `includes` 是精确比较，与 `member`
    的默认测试一致；序列号是整数，不需要 `equal`。
- **流层（5b）的边界逐条列在下面。**
  - **`LlmAttemptId` 是那个字符串本身**。上游给它一个 phantom 类型；brand 没有运行期对应物，所以
    attempt id 就是插值出来的 `"<session-id>:<attempt>"`。
  - **帧是 plist**。`AssistantStreamFrame` 是可辨识联合，没有运行期对应物；一枚帧是
    `(:TYPE :START|:CHUNK|:END …)`，结算结果嵌在 `:OUTCOME` 里，驱动再把它包成
    `agent/assistant-stream` 的 payload。
  - **`settle` 收一个 thunk**。上游的 `append` 是同步的持久追加；这里是答出已提交 seq 的零参函数，
    因为那条结算事件的形状属于调用它的驱动。
  - **时间戳是 `cosmokit:now-milliseconds`**。`Date.now()` 的对应物，也是 session 给自己的事件盖的
    那个时间戳。
- **调度层（5c）的边界逐条列在下面。**
  - **并发池退化成一条车道**。上游把 parallel 分类的调用送进一个有界滚动池，用 `Promise.race` 与
    head-of-line 游标按提交序收敛。本仓没有事件循环：一次 dispatch 是同步调用、直接答出结果，所以
    任意时刻至多一个调用在飞，每个落定的调用都在下一个启动前提交。车道保留的是池买到的**顺序**：
    `tool/call` 追加 → prepare → dispatch → 提交，全部按模型序；跨障重分类（后来者变独占就结束本
    组、余下留给下一组）也在同一点、同一条检查。
  - **`maxParallelToolCalls` 没有池可限**。上游的 `Promise.race` 池用 cap 限制在飞数；一条车道恒为
    一。于是本文件不读它，部署级的 cap 在自己的配置边界解析与校验——与 `core/tools` 的
    `maxParallelSubCalls` 同一次处理。
  - **调度失败的书签去掉**。`schedulerFailure ??= …` 加 `Promise.allSettled(inFlight.values())` 是为
    了在并发都落定后重抛**第一个**失败；一条车道没有并发可排空，第一个失败直接传播——带已提交的
    `tool/call` 行、不造假结果，正是上游那一支保住的性质。
  - **`parseArguments` 是 `json-parse`**。坏 JSON 保留为原文，空输入映射成空对象（模型侧的 `{}`）。
  - **aborted 结果的 `"AbortError"` 是字面量**。名字照抄上游那一处，码从 `core/tools` 自己的导出读，
    两处不会漂移。

## 七、变更过程

### Cordis

1. **初版移植**。9 个源文件加 10 个测试文件，106 个用例、300 个 check 全过。
2. **风格重构**。引入四个第三方库，补条件体系，`context-extend` 由 30 行收成 1 行，
   重写 `disposable-list`，删掉 `notinline` 块与约 250 个名字的 `ftype` 表。
3. **补测试**。算导出符号与测试引用的差集定出空白，新增 `tests/utils.lisp` 钉住
   第 2 轮重写过的 `disposable-list` 与 `split-lines`，并补条件 code 与
   `registry-resolve` 形态分派的用例。顺带发现 `plugin-spec-invoke` 漏了导出。
4. **补并行的判断依据**。查了上游对 `ctx.parallel` 的实际用法，上面的第 6 条与
   第六节据此从语义推断改为有数据支撑。
5. **仓库上移**。仓库根从 `cordis/` 移到 `dsh/`，以容纳后续系统。
6. **CLOS 风格审查后的四轮修正**。逐条统计了 CLOS 的实际使用面（11 个 `defclass`、
   4 个 `defgeneric`、2 个 `defmethod`、0 个 `typecase`），对照 Keene 与 Recipes
   找差距，按代价从小到大改了四处。
   1. **`service` 的槽名加 `%` 标记**。CLOS 按槽名符号的 EQ 合并槽，而 `defservice`
      的子类在作者自己的包内展开，所以作者写 `(defservice foo (service) ((name ...)))`
      时 `theirpkg::name` 与 `cordis::name` 是两个槽，框架只初始化自己那个，作者那个
      静默停在 `:initform`，不报错也不告警。实测一个声明了 ctx/config/name 三槽的
      子类会有 6 个槽。改为 `%ctx`/`%name`/`%config`，公开访问器不变。
   2. **加 `print-object`**。`context`、`fiber`、`service` 三个类此前打印出来只有地址。
      纪律是「必须总能成功」，而 `make-context` 是在实例存在之后才赋 `root` 与 `fiber`
      的，所以半构造状态下打印不能读这两个槽，逐个用 `slot-boundp` 兜住，并补三个
      用例专门钉这一点。
   3. **`context` 的继承槽表改为从类派生**。原先 `defclass` 的注释与
      `initialize-instance :after` 各抄一份槽名表，且注释写「八个」实际列了九个。
      改为由 `*context-non-inherited-slots*` 取补集，加槽即自动继承。为此把
      `%class-slots`/`%slot-definition-name` 两个 MOP 包装从 `service.lisp` 移到
      `utils.lisp`（`context.lisp` 编译更早，而两者都需要）。
   4. **`fiber` 拆成 `root-fiber` / `plugin-fiber`**。原先 `make-fiber` 用
      `(null runtime)` 当类型标签来分支初始化，同一个问题还在 `context.lisp` 两处、
      `fiber-resolve-config` 一处被重复问。改为两个子类各写
      `initialize-instance :after`，那三处改成 `typep`。构造入口相应改为
      `make-root-fiber` / `make-plugin-fiber`，`make-fiber` 删除。
7. **第二轮 CLOS 复查后的四处修正**。重数一遍使用面（8 个泛型函数、7 处
   `initialize-instance :after`、schemastery 的可调用 schema），确认多态接缝是真的。
   三个初始怀疑查上游源码后被否掉，未改：四个内建服务不继承 `service`（上游
   `logger.ts` 同样不继承）；`logger-service` 自己走一遍 intercept 遍历（上游
   `logger.ts` 与 `service.ts` 各写一遍，同因）；`plugin-apply` 无方法（文件里明写
   「子类定义它」，是扩展点，全项目唯一实现在测试里）。改动的四处如下。
   1. **`service-resolve-config` 改为泛型**。原先它是普通函数，`logger-service`
      因为不继承 `service` 够不到它，另写了一个同形状的函数把父链遍历重抄一遍。
      改为泛型加默认方法，遍历抽成 `%intercept-configs`，logger 那份改成
      `logger-service` 方法，重复的遍历随之删除。`service.lisp` 因此排到
      `logger.lisp` 之前，`logger-service-resolve-config` 不再导出。
   2. **补 `print-object`**。四个内建服务与 loader 侧的 `entry`、`entry-group`、
      `entry-tree`、`realm` 此前打印出来只有地址。计数词有一处坑，`~:p` 只追加 s，
      「entry」的复数得用两路条件 `~:[entries~;entry~]` 写。`realm-suffix` 同时补了
      默认方法，否则 `print-object` 对第三个 realm 子类无从分派。
   3. **cordis 内部四处裸串换成条件**。`service-member` 与 `%resolve-slot-name` 的
      「取不到成员」现在一律是 `cannot-get-error`，与 context 属性层同一个 code，
      测试里三处 `(signals error ...)` 相应收紧。原先 `standard-object` 方法用
      blanket `(error () ...)` 兜底，会把 `slot-value` 能抛的其他东西也报成缺成员，
      收紧为 `unbound-slot`。
   4. **`sb-mop` 换 `closer-mop`**。八处调用改完，`#-sbcl` 守卫删除，`cordis` 与
      `schemastery` 两个 `.asd` 显式声明依赖。

   另查出一个真缺陷。`cordis-loader` 的 `package.lisp` 导出了 `make-local-realm` 与
   `make-global-realm`，两个都没有定义，而该文件其余每个类都配了导出的构造器。扫过
   六个包的全部导出后确认只有这两个是悬空的，已补上并在两处构造点使用。

### 第一批插件包

先按依赖关系侦察，纠正了原计划。**`vendor/` 下有 9 个包，原先只移植了 1 个。**
其中 schemastery 与 cosmokit 是所有 harness 插件包的硬前置，故本批先做这两个
（已完成的 2 个加 cordis 共 3 个）。此后 `loader`、`include`、`timer` 依次做完，
`group` 已随 loader 覆盖，`logger-console` 这一轮做完，`vendor/` 至此收尾。

`hmr` 建议不做。热模块替换是 JS 模块系统的产物，CL 里换函数就是
`(setf (symbol-function ...))`，没有对应的需求。

### loader

按依赖顺序做，一次一个编译单元。已完成 `package` / `expr` / `entries` / `isolate` /
`loader`（上游 `config/{entry,group,tree}.ts` 三合一因为互相递归，`isolate.ts` 与
`index.ts` 各自独立）。`.asd` 只声明已存在的文件，所以系统随时可加载。

四处 JS 构造的替代：`Entry.key` 这类 context 标记换成 `entry-context` 子类，
`EntryGroup.key` 换成 `(typep plugin 'entry-group)`，`async` 换成同步加一个
「进行中」标记，`Object.setPrototypeOf` 换成下面新增的 `context-reparent`。

**为 loader 给 cordis 加了三处**。一是 `context-reparent`：上游把 entry 的
context 原型改挂到所属 group（entry 在组间移动也靠它），而本移植的 context 是
构造时拷贝而非原型委托，只改 `parent` 不够，继承来的槽仍是旧父的值。这个操作
放在 cordis 里，loader 才不用伸手进内部。二是导出 `context-log-error`，loader
在插件解析失败和组内单个条目失败两处需要它。三是导出 `impl-fiber`，isolate 的
钩子要靠它判断某个实现是由哪条 fiber 提供的。

**plist 带来的三处偏离**。上游依赖对象可变性——`ensureId` 把生成的 id 写回调用者
的对象，`sortKeys` 原地重排键以维持 entry 与 group `data` 的别名，`unlink` 用
`indexOf` 按身份查找。plist 无法通过调用者的值新增键，故改为：id 在存入之前分配，
group 按 `:id` 匹配。三处均有注释。

**测试逼出来的两个真缺陷**。一是 `entry` 的 `parent` 槽漏了 `:initarg`，导致
`make-entry` 一律报参数错。二是我的一个错误假设：以为 group 内的条目 id 带前缀。
实测不是——`Group` 复用父树，其条目就是同一棵树里的普通条目；只有真正新建子树的
嵌套 loader 才前缀。据此改写了测试，并另加一个手工构造子树的用例，把前缀与
`resolve` 的子树递归两条逻辑都钉住。其余失败是断言写错，逐条回查上游后按上游
行为改正（无 diff 时不重启；`stop` 保留 config 以便重新应用；插件体抛错记在
fiber 上，需 `fiber-await` 读回）。

### isolate

先查上游用法再决定移植深度。生产配置里 `isolate` **只用 `true` 形态**，且总挂在
group 条目上，作用是让组内的 provider 与 consumer 共用一个 realm 而不暴露给 root；
标签形态在出厂配置里 0 处使用，`intercept` 作为条目选项也是 0 处。

三处 JS 机制换成本移植的等价物，都写进了文件头：`loader/entry-init` 钩子**不需要**
（`entry-context` 本就各持一张空表，查找是沿 parent 链走而非原型委托，构造时已做到）；
delimiter 标记换成沿 parent 链显式上溯的 `fiber-within-context-p`；上游那张记住
「条目曾经 scope 过哪些名字」的全局 `delims` 表，换成按条目记住上一次的名字集合。

源码里写出来又在写测试时抓到一个真 bug：`:isolate`/`:intercept` 声明为 alist
（跟 `inject` 的约定一致），却有三处按 plist 用 `by #'cddr` 迭代，而 alist 的每个
元素本身就是一个 cons，于是整个 cons 被当成了名字。

两个测试失败都是我写错，第二个有信息量。一是 `'(:name 'isolate-provider)`——整个
plist 已被引用，内层引号又产生一个引用，于是 `:name` 的值是 `(quote
isolate-provider)` 那个两元素列表而非符号，`lookup-plugin` 查不到，插件根本没加载。
二是不声明 inject 就 `context-get` 拿不到东西，追下去确认了本移植的一条语义：
**插件下的 `context-get` 只沿 fiber store 上溯**，而那是由 inject 集填充的，root 上
才直接查 reflect store。上游 boot 测试的 consumer 正是写了 `inject`，测试据此改正。

### loader 服务

`loader.lisp` 是最后一个编译单元，上游 `index.ts` 一个文件。核心决定是**把 Loader
同时做成 service**：上游并没有让它继承 Service，而是手工 `reflect.provide('loader',
this, this[Service.check])`，再借 `Service.prototype[resolveConfig]` 来解析自己的
intercept 配置。本移植用 `defservice loader (entry-tree service)` 拿到同一套东西——
名字、自己的配置、以及 `service-available-p` 这个 check 协议——于是 `loader-check`
就只是 `service-resolve-config` 加一句 `:await` 判断，不必再手写一遍 intercept 遍历。
CLOS 的 `:after` 方法按「最不特殊者先跑」执行，service 的 provide 因此在
`entry-tree` 建好树之前就落在**外层 ctx** 上，与上游一致。

**又给 cordis 加了两处接缝**。一是 check 现在拿到读取方的 ctx：上游把 `this` 重绑到
读取方，服务的 `Service.check` 正是靠它解析调用方的 intercept 配置；本移植原先的
check 是零参谓词，`loader` 的 `:await` 就永远读不到依赖方自己的声明。改成
`(service-available-p service ctx)`，`fiber-check-impl` 传读取 fiber 的 ctx。二是导出
`updating-fiber`：`internal/config` 与 `internal/update` 的监听器在上游读的是
`this`（正在更新的 fiber），本移植原先只有 events.lisp 内部那处自己拼
`(or *updating-fiber* *dispatch-ctx*)`，现在收成一个函数，loader 也能用。

**五处没有对应物**，都写在文件头：`internal`（Node ESM 加载器，HMR 用）、`baseUrl`
（相对模块说明符，本移植按名解析）、`Service.tracker`、`unwrapExports`（保留为恒等，
接口位置不变）、以及 `Config.simplify`——上游向插件自己的配置对象要 `simplify` 再写回
配置，因为那个对象是 Schemastery schema；本移植的校验器是普通函数，没有这个方法，
所以直接存解析后的配置，也就是上游自己的兜底分支。`entry-init` 里补上了
`showLog('apply')` 的调用点，为此给树加了 `entry-tree-show-log`（默认空实现），
与 `entry-tree-import` / `entry-tree-persist` 同一形状。

**测试里两处「不回退就看不出」的地方**。一是 group 的条目表：上游要它保持字面
（`EntryGroup.key` 那道守卫），因为行里的表达式属于各行自己的 fiber；本移植里
`interpolate` 只走 plist 与 vector，而条目表是「plist 的 list」，本来就不会被走，所以
那道守卫今天看不出差别——留着是照上游，测试只钉行为（行自己求值，组里存的形式不变）。
二是 `fiber-disposed` 那条：把 fiber 直接 dispose 掉（不是删插件、也不是拆树）会让
loader 把条目置为 `:disabled` 并落盘，这条路径靠 `internal/plugin` 的六个 case 里
最后一个，回退它测试立刻失败。

### include 与 timer

这两个包一起做，都是 `vendor/` 下的小包，且各自依赖已经就位的 loader 与 cordis。

**timer**（上游 147 行）的四个 helpers 都实现为**取读取方 ctx** 的函数，服务本身只是
名字、配置与那六个成员。这里为 cordis 动了 `reflect-mixin`：函数成员现在会被包一层，
把读取方 ctx 作为第一个参数传进去，这正是上游 `value.bind(mixin)` 做的事——混入的
方法读的是调用方的上下文，而不是服务构造时的上下文。本移植此前没有混入的调用方
（reflect 自己的 `ctx.get`/`ctx.on` 都改成了 `context-*` 函数），所以这条语义是随
timer 才第一次被用到。

调度按你的选择直连 SBCL 计时器（`sb-ext:make-timer`）。另外两处差异：时间单位是秒
（SBCL 计时器如此）、throttle/debounce 返回的是 `scheduled` 结构而不是「带 dispose
属性的函数」。测试里计数用 special 变量，因为写它的回调是异步的，普通词法变量可能
被读线程缓存在寄存器里。

**文件头对计时器的说法后来被实测推翻，已更正**。原文写「回调跑在计时器线程上，撞上
第六节那条无线程安全保证的边界」以及「回调里抛出的条件无法传回调用方，因为那时调用
方已经不在了」，两句都不成立。实测见第六节：回调跑在武装计时器的那个线程里，是一次
中断而非第二个线程，而条件确实会传回来，从任意中断点展开那个线程。所以边界不是数据
竞争而是抢占，危险也不是错误丢失而是错误落在别人身上。文件头与第六节都已按实测改写。

**两个重载按同步语义补上了**。上游 `timeout` / `interval` 各有两态：第一参是回调就
返回 disposer，是数字就返回 promise / async iterator。本移植用同一套判别（`functionp`）
把它们合在一个名字下，数字那一支改成阻塞：`timeout(delay)` 是 `timer-wait`（阻塞到
期），`interval(delay)` 是 `ticker`，`ticker-next` 阻塞到下一个 tick、停止后答 NIL，
对应 `for await` 循环的每一轮。iterator 协议里「向挂起的 next 注入错误」那一半没有
对应物——这里的循环自己抛自己的错。

这里踩到一个 cordis 的时序：`timer-wait` 若只靠 effect 的清理来取消，在**自己的
fiber 体内**等待时不会被唤醒。因为 effect 的清理是在 fiber unload 时跑的，而一个
body 还在跑的 fiber 不会 unload（`fiber-set-epoch` 见到 `inertia` 非空就先记下不动）。
上游能中断是因为 await 让出了事件循环，而本移植是阻塞的。所以等待同时看 fiber 的
`uid`——dispose 会立刻把它清空。这一点写在 `timer-wait` 的注释里。

**include**（上游 343 行）是文件承载的 loader 子树。三块值得记：

一是 `apply-entry-patches` 单独成文件并导出，与上游同因——同一份语义既用于挂载也用于
离线 dump，放在一起才不会漂移。它的关键性质是**不改动入参**：上游的注释写明，原地改
共享的条目对象会把上一层的值烘进缓存，于是热重载再也撤不掉一条被删掉的 patch。测试
专门钉了这一点。另有一处细节：上游 `target[key] = value` 在 JS 对象上是**追加**新键，
而 `(setf (getf row key) value)` 会把它放到最前，于是配置写回时键序会变；改为显式追加。

二是文件格式按第一节定下的约定：Lisp 数据、在 `cordis-loader/config` 包内 `read`、
`*read-eval*` 关掉，写回时也绑同一个包，于是 `(:expr (env "X"))` 打印出来仍是
`(:EXPR (ENV "X"))`，读回来一模一样。上游认 `.json`/`.yaml`/`.yml`，本移植只认 `.lisp`。
`read` 的顶层要求是「元素都是 cons 的 list」——plist 也是 list，只查 `listp` 会把
`(:id "a")` 这种误收，所以按行形状判定。

三是路径基准。上游靠 `baseUrl` 在 ctx 上链式传递，本移植的 ctx 不带这个，于是改成读
外层树与 loader 自己的 `:base-url`。这里第一版写错了：把「解析路径用的基准」与「本
include 给嵌套 include 用的基准」当成同一个值，于是嵌套 include 拿到的基准是最外层
的 CWD 而不是它所在文件的目录。上游是 `new URL('.', pathToFileURL(filename))`，基准
必须是**文件所在目录**，两处已分开。

**顺带修了 entries 的落盘时机**。上游的 `write()` 是延到下一 tick 的，所以它写在
`entry.update` **之前**也仍能看到合并后的选项；本移植的写是同步的，照抄这个顺序就会
把旧内容写进文件（`entry-tree-create` / `entry-tree-update` 两处）。改为写放在改动之后，
并在注释里说明为什么与上游的顺序不同。

### 复核 isolate 与 entries：四处行为差异

写完 isolate 后回头逐条对照上游，找到四处与上游不同的行为，三处是缺陷，都配了测试。
每处都先用最小复现脚本确认旧行为，再把修复回退一次确认对应测试确实会失败。

1. **祖先 `disabled` 的上溯走错了 ctx**。`entry-owner-entry` 走 tree 的 ctx（上游
   id getter 用的正是 `parent.tree.ctx.fiber.entry`），而 `disabled` 与
   `getOuterStack` 走的是 `parent.ctx.fiber.entry`，即 group 的 ctx。根 group 上
   两者重合，Group 插件下不重合：group 的 ctx 属于加载它的条目，tree 的 ctx 属于
   拥有整棵树的那一方，而顶层树上那不是条目。后果是 `group: true, disabled: true`
   的条目不再关掉它挂出的行。新增 `entry-group-owner-entry` 供两处 walk 使用，
   `entry-owner-entry` 留给 id 前缀。
2. **`loader` 通知发不出去**。`entry-init` 在 `unwind-protect` 清理之前调
   `%entry-notify-loader`，此刻本条目自己的 task 标记还是 T，`entry-tree-tasks`
   永不为空，那个 guard 恒假。上游在 `_init` 的 finally 里就清掉 `_initTask`。把
   清理挪到通知之前，`:await` 的 `loader` 消费者才能在装载结束后被唤醒。
3. **作用域迁移只通知了一半依赖方**。原来直接用了 `reflect-notify` 的默认过滤器，
   丢掉了上游 step 6 的自定义谓词。上游按「依赖方与实现是否同在本条目内」分成两半，
   只通知分辨率真正变了的那一半：实现在本条目内时通知在外的依赖方，实现在外部时
   通知在内的。少了这一半，实现搬走之后外部消费者的 fiber 仍停在 active，impl store
   里留着旧记录。新增 `isolate-described-impl`（复刻上游 old→new 的选择规则）与
   `isolate-notify-dependents`。
4. **组配置的 id 与键序**。上游 `ensureId` 把 id 就地写回调用者的对象，于是第二次
   应用同一份 config 能命中并协调；plist 做不到，原来每次重新分配 id，整组行被停掉
   重建。改为按选项表本身记住 id（`entry-group-assigned`），每次应用时丢弃不再携带
   的表项。同一根因下还有键序：上游 entry 与 group `data` 是同一个对象，`sortKeys`
   原地重排后落盘的就是排过序的；本移植 group `data` 存的却是未排序的原表。改为
   `entry-update` 排完序把新表交回组（`entry-group-store-options`），这样改键、删键
   也一并同步到组里。

两处小差异留档不改：`realm-access` 在 create 为 NIL 时也会建 global realm（上游返回
undefined，当前只有 create=T 的调用点，够不到）；`entry-tree-entries` 用 maphash，
顺序是哈希序而非上游的插入序。

### 本批测试逼出来的真缺陷

1. **数组返回列表而不是向量**。`resolve-array` 用了 `loop collect`。这不只是形状
   问题，空数组会退化成 NIL，与「缺失值」再也分不开。
2. **空对象与 NIL 混同**。这正是选 plist 时预告的风险，它真的发作了。object 类型的
   默认值是空 plist 即 NIL，于是「声明了空对象作默认」被读成「没声明默认」，插件
   不传 config 时得到 NIL 而不是默认值被填上。修法是让**键的存在**而不是值来决定。
   同一修复也纠正了「数组 schema 收到 NIL 应得空数组」。
3. `pick` 的 `keys` 写成了必需参数，上游是可选。
4. `plist-value` 遇到非 plist 容器会抛类型错误。
5. `binary-to-hex` 输出大写，Node 的 `Buffer.toString('hex')` 是小写。

另有若干失败是测试期望写错，逐条回查 TS 源码后改正，未为了让测试变绿而放宽断言。

### packages/util 侦察与 atomic-write

从 `packages/util` 起做第二层。先按「只依赖 cordis、体量小」筛出候选，再逐个读上游，
原计划被推翻了一半：**四个候选里只有一个是真逻辑**。

| 包 | 上游行数 | 结论 |
|---|---|---|
| `util/brand` | 39 | 不移植。纯类型层，两个函数都是恒等，见第六节 |
| `util/values` | 306 | 约七成是 JS 运行时防御，可移植但收益低 |
| `util/time` | 33 | 卡在外部依赖，暂缓 |
| `util/chunked-list` | 58 | 依赖 zod，暂缓 |
| `util/atomic-write` | 191 | 真逻辑，本批移植 |

`util/values` 的三百行里，`Object.getPrototypeOf` 伪造原型检查、不可枚举键、`-0`、
跨 realm 判断各自成段，这些在 CL 里整段消失，剩下的核心是「解包 thenable 与空值」
那一小块。真做时值得单独一轮。

`util/time` 的 33 行全部围绕 `Intl.DateTimeFormat` 做 IANA 时区名规范化，CL 没有
对应物。备选是本地维护一份时区表或直连 `tzdata`，属外部依赖决策。日期表示已定
（第六节），但这是另一件事：表示是数据形状，时区表只被格式化函数用到，等动
`time-context` 时再定，不必与数据模型一起拍。

`util/chunked-list` 的切片语义依赖 zod 校验的输入形状，等 `core/session` 真正用到
它时再回来看。

**atomic-write 的实现取舍**。上游用 `node:fs` 的 `writeFile` 排他创建加 `rename`
替换，本移植走 SBCL POSIX 层。三处值得记。

一是**两处 Windows 分支不移植**。上游的 rename 重试（`EACCES`/`EBUSY`/`EPERM` 退避
重试九次）与 EPERM 争用探测（先 stat 锁文件再决定是否重试）都是为 Windows 文件锁
语义写的，Linux 上 `rename` 本就原子且不因读者失败。上游的七条 Windows 用例对应
这里零条。文件头写明了这件事。

二是 `sb-posix:write` **没有 offset 参数**，实测只收三个，处理不了部分写，所以把
`open` 返回的 fd 交给 `sb-sys:make-fd-stream` 包成字符流再 `write-string`。

三是**权限位与 umask 的关系**。上游用 `mode` 明确指定权限，而 `ensure-directories-exist`
建目录不带 mode，会吃 umask。为此加了 `dir-mode` 选项走 `sb-posix:mkdir` 自己逐级建，
不传时仍退到 `ensure-directories-exist`。写测试时曾假定 umask 是 022，实测是 002，
于是改为与 `ensure-directories-exist` 建出的参照目录比较，不再假设 umask。

测试 13 用例 28 个 check，其中锁的三个用例要真造争用：一个用 `sb-thread:make-thread`
在等待期内释放锁，验证「释放早于超时则能拿到」，另两个验证超时方报
`file-lock-timeout` 且**不碰持有者的锁文件**。

### util/values

先按反向依赖排序选目标。`util/values` 有 44 个依赖方，是 util 层最被依赖的包，其次
是 `util/brand` 的 31 个（建议不移植）。逐个统计上游导出的实际引用面：

| 导出 | 引用文件数 | 处置 |
|---|---|---|
| `JsonValue` | 41 + 9（`type` 形式） | 保留为 `deftype` |
| `assertNever` | 28 | 保留 |
| `deepFreeze` | 21 | 不移植，见第六节 |
| `snapshotJsonValue` | 16 | 保留 |
| `deepEqualJson` | 10 | 保留 |
| `WeakMapWithValues` | 7 | 暂缓，见第六节 |
| `isJsonValue` | 6 | 保留 |

**掉掉的部分占了上游 306 行里的多数**，全是 JS 运行时防御。四个原型探针
（`hasIntrinsicConstructor`、`isIntrinsicObjectPrototype`、`hasPlainArrayPrototype`、
`hasPlainObjectPrototype`）为的是抓伪造原型与跨 realm 的原型，而 plist 与向量没有
原型可伪造。`enumerableStringKeys` 用 `Reflect.ownKeys` 拒绝符号键与不可枚举键，
plist 的键是符号或字符串且一律可见，于是只剩「键必须是符号或字符串」这一条。
数组那条 `Reflect.ownKeys(current).length !== length + 1` 拒绝带额外自有属性的数组，
向量带不了。稀疏数组的洞，向量没有。`-0` 的拒绝是因为 `JSON.stringify(-0)` 得 `"0"`，
而这里浮点打印保留符号，往返不丢，情形不出现。上游用显式任务栈换来的「每个属性只读
一次」，在 CL 里没有 getter 可防，于是改回递归。

**留下的才是内容**：类型白名单、环拒绝、脱离副本。

两处判断由数据模型决定。一是**带元素类型的向量被拒绝**。二进制在这里就是
`(unsigned-byte 8)` 向量，上游也拒绝它，因为 typed array 不是 `Array`，过不了
plain-array 那道检查。若照「向量都算数组」放行，二进制会以字节数组的形式悄悄写进
会话文件。判据是 `(eq (array-element-type value) t)`，只认一般向量。二是 **plist 的键
符号与字符串都接受**，因为 `plist-value` 与 `filter-keys` 都按 `equal` 比较键，两种
写法在本仓库里都在用。

`snapshot-json-value` **返回两个值**，因为上游靠 `undefined` 表示拒绝、`null` 表示
合法的空值，而这里 NIL 同时是两者。第二个值就是全部区别所在，测试专门钉了这一条。
`json-value` 是 `(satisfies is-json-value)`，因为形状是递归的而 `deftype` 说不出来，
代价是每次 `typep` 走一遍全量遍历，所以只该出现在声明与 `check-type` 里。

**环的判据是路径表而不是已见表**。上游的 `ancestors` 进容器时加入、离开时删除，
于是 `{a: shared, b: shared}` 这种菱形结构合法，只有真环被拒。本移植照做，测试里
菱形与自环各钉一条。

`deep-equal-json` 保留为独立导出，**不与 `cosmokit:deep-equal` 合并**，因为上游两个
函数确实不同。上游 `cosmokit.deepEqual` 用 `Object.keys({...a, ...b})` 取键的并集，
缺的键读成 `undefined`，于是 `{a:1}` 与 `{a:1,b:undefined}` 相等；`deepEqualJson`
比较 `Object.keys` 的长度，于是两者不等。前者对配置默认值是对的，后者对 JSON 是对的。
测试里一条用例专门钉这个差别。

一处测试写错值得记：FiveAM 的 `is` 不收裸符号，`(is present)` 报
「Argument to IS must be a list, not PRESENT」，写成 `(is (not (null present)))`。

20 用例 62 个 check。

### util/crypto

**选目标的方法换了**。前两个包按「依赖少、体量小」挑，这次改按依赖闭包挑：以
`packages/core/`、`packages/llm/`、`packages/tools/`、`packages/session*` 为入口
（38 个包），按 package.json 的 dependencies 求传递闭包得 44 个包，再看里面有哪些
util 包。核心路径上的 util 只有四个，`brand`（不移植）、`crypto`、`timeout`、
`values`，前三个已做完两个。`deque` 与 `lazy-require` 的依赖方全落在 `api/`、
`terminal/`、`subprocess/`、`sandbox/`、`attachment/` 树里，不在核心路径上，暂缓。

**上游存在的一半理由在 CL 里不成立**。上游文件头写明：`crypto.randomUUID` 是
secure-context API，局域网明文 HTTP 页面没有它，而 `getRandomValues` 处处可用，
所以集中实现一份免得每个调用方各写各的 polyfill。CL 没有 secure context 这回事，
这半条理由整段消失。实现里的另两处也是浏览器产物：`0x8000` 分块是为了绕开
`String.fromCharCode(...)` 的 spread 参数上限，`btoa` 是 Web API。于是真正要写的
只剩 base64 编码与 v4 的两个位钉。

**留下的比上游严**。上游的 `Uuid` 是 `` `${string}-${string}-${string}-${string}-${string}` ``，
任何带四个连字符的字符串都算，`type` 层几乎不设防。本移植的 `uuid` 钉住 36 字符、
连字符在 8/13/18/23、第 15 个字符是 `4`、第 20 个在 `89ab`、其余是十六进制，比
上游的模板类型严格得多。

`defconstant` 那条教训出在这里，见第六节。`bytes-to-base64` 的字母表因此绑在函数
体内。

10 用例 37 个 check。base64 侧钉 RFC 4648 的七条标准向量、64 个字母表位置各一次
（用 `(v*4 0 0)` 把待测字节顶到首位，否则只有首字节的 6 位进第一位）、全 256 个
字节值、以及一条 32769 字节的输入跨过上游那个 `0x8000` 分块边界。UUID 侧钉形状、
唯一性、`uuid` 类型对错形状的拒绝，以及对一个固定标识符的接受。

### 一处既有缺陷：include 的 readonly 检查

冷编译 `cordis-include` 时除了 `redefining` 还有一条
`deleting unreachable code`。它是真缺陷，不是噪音。

`%check-access` 原文用 `(unless (with-open-file (...) t) (setf (include-readonly
include) t))`。这里叠了两个 CL 语义陷阱，各造成一个 bug。

一是 `with-open-file` 在 `open` 返回 NIL 时**仍执行 body 并返回 body 的值**，所以
`unless` 体整个被判为不可达，SBCL 因此报那条 note。就这一条而言，不存在的文件
永远不会被标记 readonly。

二是 `%check-access` 只在文件已存在时被调用，所以真正发生的是另一半：权限被拒时
`open` **报错**而不是返回 NIL，而 `with-open-file` 不吞这个错。错误于是从
`include-read` 冒到 `%mount`，被 loader 记在 fiber 上。结果是一个只读配置文件会让
整个 include 挂载失败，而不是按上游那样标记 readonly 后继续把文件读进来。

测试没能抓到它。`include-readonly` 全仓库只有那一个写入点，35 个 check 里没有一条
碰过它，第 151 行的写保护因此从未触发过。

修法是显式 `open` 加 `handler-case` 捕 `file-error`，两条失败路径都标记 readonly，
成功则关掉流。与上游 `checkAccess` 的语义一致：失败即 readonly，成功不动它。

新用例 `a-file-this-process-cannot-write-is-marked-readonly` 分两半。先确认一个可写
文件不被标记，否则「标记一切」也能骗过测试。再把文件改成 `#o444`，断言只读文件
仍然挂载出它的条目、readonly 为真、写回报 `cannot overwrite readonly config`，且
文件内容一字未动。权限位用 `unwind-protect` 还回去，否则同目录下后续用
`config.lisp` 的用例会被自己挡住。用例以普通用户身份跑，root 会写穿 `#o444` 而看
不到任何东西，本机 uid 1000。这是本仓库第一条改权限位的用例，`tests/package.lisp`
因此加了 `(require :sb-posix)`。

### util/timeout 与取消模型

**这一轮的主要产出不是那 190 行，而是把「取消模型」这条未决约定定下来了。** 上游五个
导出里，纯算术那半（`clampTimeout`、`timeoutOf`、`TimeoutReason`）没有障碍，
`TimeoutReason` 直接落成 `define-condition (error)`，因为它本来就是被**携带**而不是
被抛出的，CL 的条件对象同样可以只造不发。真正的分叉是 `AbortSignal`。本仓库没有任何
取消原语，vendor/cordis 也不用它，所以必须自造，而它放哪里、什么形态，属项目级约定。

先把上游用到的那一面数清楚，按「本包用、核心路径用、外围树用」分开。

| 能力 | 谁在用 | 本轮必须 |
|---|---|---|
| 读 `aborted` 轮询 | 本包自己、`guard/timeout-policy`、`lsp-stdio/abort.ts` | 是 |
| 读 `reason` | 同上 | 是 |
| 造 controller 并 `abort(reason)` | `lsp-stdio`（setup 与 lifetime）、`llm-mock-server`、大量测试 | 是 |
| `AbortSignal.any` 融合 | `deadline` 自己、`lsp-stdio/src/index.ts:257` | 是 |
| `addEventListener('abort')` | 86 处、20 个文件，生产代码全在 `skill/`、`api/`、`credentials/`、`web/`、`workflow/`、`context/` 这些还没动工的外围树里 | 否 |

核心路径上的消费者全是**事后读**，一处都不监听。但有一个决定性发现：**融合不能靠
惰性轮询实现**。上游 `deadline — fuse with upstream` 的第三条用例钉死了这点，计时器
先于上游取消触发时，融合信号的 reason 必须是 `TimeoutReason`，且之后上游再 abort 不得
改变分类。惰性轮询做不到，因为轮询时刻两个源都已 aborted，从结果里读不出谁先。所以
融合必须急切锁存，每个源 abort 的那一刻要推给融合信号，而这需要信号内部有一张 abort
钩子表。也就是说范围问题不是「要不要通知机制」，而是「这张钩子表要不要对外」。既然
机制已经在，多一个导出函数几乎零成本，于是 `abort-signal-listen` 一并导出。

**信号是可轮询的对象，不是一次等待**，依据是上游 README 反复强调的边界。原文说信号
只通知、杀进程是能力自己的事，明确反对「把 promise 和 timer 赛跑」，理由是赛跑会让
工具调用先返回而子进程漏在后台。同步模型里最容易犯的正是同一个错，即用阻塞等待去和
计时器赛跑，所以信号必须是一个「可以被别人查」的对象。

**归属由你拍板放在本包**，理由是上游 `AbortSignal` 是平台全局、无主，而本包是唯一
需要它的地方，外围包本来就要 import `timeoutOf` 做分类，依赖本来就存在。放进
`cosmokit` 会破坏它与上游 cosmokit 的对照关系，因为上游 cosmokit 里没有这个东西。

其余四处取舍：

- **单位是秒**，与 cordis-timer 同，不在边界上换算。
- **`MAX_TIMER_DELAY_MS` 不移植**，理由与实测见第六节。
- **`timeout-of` 多接受一个已信号的条件**。上游的裸载体 `{ reason }` 在这里没有对应物，
  而 CL 里能力报告取消的方式就是 `error` 那个条件对象，所以直接收它。CODE 用 `equal`
  比较，字符串、符号、关键字都能当能力自己的代号。
- **`idle-watchdog` 的「未完成的迭代器需求」落成一个 thunk**。同步的读本来就是阻塞的，
  所以 `idle-watchdog-next` 拿着那次读当 thunk 跑，计时器武装在它周围；iterator 协议里
  「向挂起的 next 注入错误」那一半没有对应物，与 cordis-timer 同因。

**测试逼出来的一个真缺陷**。`%positive-finite-number-p` 原先把 `plusp` 排在 NaN 检查
之前，而 SBCL 对 NaN 的算术比较是**信号**而不是回答，`(plusp nan)` 报
`FLOATING-POINT-INVALID-OPERATION`。于是这个「拒绝 NaN」的检查自己会在 NaN 上炸掉。
同一轮还踩到两件事：`(/ 1.0 0.0)` 在 SBCL 里不是正无穷而是 `DIVISION-BY-ZERO`，
`(/ 0.0 0.0)` 也不是 NaN 而是 `FLOATING-POINT-INVALID-OPERATION`，`(- inf inf)` 同样
是信号。所以 `make-deadline` 现在把 NaN 的拒绝**放在哨兵判断之前**，否则 `(<= nan 0)`
会先炸，报出来的条件也说不清是哪个参数错了。测试要拿到一个 NaN 只能直接构造位模式
（`sb-kernel:make-double-float #x7ff80000 0`），因为 SBCL 既没有 NaN 常量，每一条算术
路径也都带陷阱，这一点写在测试脚手架的 docstring 里。

36 个用例 88 个 check，分两个文件，明细见第八节。计时相关的用例跑真计时器，延时取
20~150 ms、等待取它的三倍以上，与 cordis-timer 的用例同一套余量。断言「没有中止」
的用例必须固定睡满一个窗口，因为计时器回调只会在那个窗口里触发；断言「已经中止」的
用例则用轮询 helper 而不是固定睡眠，好让套件在正常机器上跑得快一些。

### util/home-paths 与「用户数据只有一个根」

**这个包只有 167 行，但它决定整个 harness 把用户数据放在哪，以及怎么在诊断里称呼那个位置。**
上游 `packages/util/home-paths/src/index.ts` 的导出几乎都是路径拼装，真正需要拿主意的只有三处。

- **路径是字符串，不是 pathname**。上游全程用字符串，消费方要么把它交给配置表达式，要么按相等
  比较；pathname 在这两处都得再转回 namestring，而目录 pathname 的 namestring 带一个尾分隔符，
  上游的值没有。所以 `join-path`、`normalize-path` 都返回字符串，`home-directory` 把
  `user-homedir-pathname` 的尾分隔符在这里一次剪掉。
- **`resolve-dsh-home` 每次调用都重读 `$DSH_HOME`**，不在加载时算一次。优先级是显式参数、
  `$DSH_HOME`、`~/.dsh`，且**空白 `$DSH_HOME` 算未设**——否则一个空覆盖会把 home 解析到
  工作目录。重读的代价换来两件事：boot 的 `.env` 层会改环境而 home 必须在读那两个文件之前定下来，
  以及测试可以在同一个进程里换 home。
- **`dsh-home-display` 只吐符号形式**，默认家目录显示 `~/.dsh`，其余一律 `$DSH_HOME`，
  从不显示机器上的绝对路径。这是给人看的消息，不是给程序读的路径。

不移植两处。`canonicalizeWatchPath` 是给原生文件监视器的 `realpath`，本仓库没有监视器，
没有东西要规范化。Windows 盘符与 UNC 分支不移植，与全仓库同。

11 个用例 32 个 check，见第八节。

### util/launch-environment 与冻结的环境

上游这个包做一件事：把一次启动继承到的环境与两个 `.env` 层拍成快照，此后任何 `chdir`、
切换工作区或恢复会话都改不动它。四处在移植时要拿主意。

- **层序是常量，不是调用顺序**。`+source-order+` 写死 `:process`、`:project-env`、`:user-env`，
  因为快照本身按信任序排，构造时给的层顺序不该影响答案。`launch-environment-get-from` 只在
  给定的名单里找，层不在名单里就等于不存在。
- **每一层都复制**。上游每层一个 Map 并闭包持有它，本移植把调用方的 alist 抄进哈希表，
  所以构造之后改动入参影响不到快照。这条就是「冻结」二字的全部内容。
- **`lookup-key` 是恒等**。上游在 Windows 上把名字折成大写，POSIX 环境区分大小写，
  本移植不面向 Windows。
- **`launched-through-ssh` 只看进程层**。项目或用户 `.env` 里的 `SSH_CONNECTION` 说明不了
  这个进程是怎么起来的，所以一个随仓库来的 `.env` 不能冒充 SSH 会话。值还必须非空，
  空值是 shell 取消一个变量的方式。

`+dsh-launch-environment-key+` 是符号而不是上游的字符串槽名，因为本移植的 context store 按恒等
查找，字符串键只有同一个字符串对象才找得到，别的包里的消费者拿不到它。`launch-environment-of`
在宿主没提供快照时退回「只有进程层」的快照，并在插件 context 上捕获 `cannot-get-error`。

**这个包的一条用例逼出了 cordis 里一处真缺陷。** `a-plugin-context-finds-the-launcher-snapshot`
断言宿主 provide 在根上的快照对依赖它的插件可见，起初失败，插件读到的是退回值。原因是
`reflect-provide` 把实现登记进了**提供方 fiber 的依赖缓存**（`fiber-impl-store`，即上游的
`_store`），而读取方对一个自己没 inject 的名字走的是 `context-service-lookup`，它沿着各级
fiber **已发布**的表（`fiber-store`）往上找。上游写的是 `this.ctx.fiber.store![name] = impl`，
释放时也从同一个表删，于是改成一致：登记与注销都落在 `fiber-store` 上，表为空时才跳过。
cordis 侧另加了一条同因的用例 `a-plugin-reads-an-ancestor-service-it-did-not-inject`，
它单独跑也能区分修前修后。

12 个用例 34 个 check，见第八节。

### boot/app-boot 与一次启动的完整路径

**这是 `packages/` 下第一个非 util 包，也是第一次把前面几个系统串起来用。** 上游 `src/index.ts`
1011 行，本移植拆成八个编译单元：`data`（按数据读配置，加四个路径操作）、`env`（分层 `.env`
与 bootstrap 名单）、`config`（这次启动读哪个文件）、`patches`（patch 层）、`dump`（带来源注释
的配置转写）、`audit`（启动审计）、`boot`（挂根 include 并启动树），以及 `package`。
**只移植 `index.ts` 里自足的那部分**，取舍如下。

- **不移植 `installFailLoud` 一族**（`FailLoudProcess`、`FAIL_LOUD_RELEASE_TIMEOUT_MS`、
  `observeLoaderRejectionCheckpoint`、`assembledActivationRejections`）。它盯的是 Node 的
  `unhandledRejection` 与 `uncaughtException`，因为 Promise 会静默吞掉失败。本移植的启动路径
  全是同步的，失败当场以条件抛出，没有可漏的异步缝隙。
- **推迟 `profile-resolution/`（1178 行）与 `profile.ts` 一族**（`profile`、`profile-plugins`、
  `profile-sanitize`、`profile-context`）。它们管 profile 的物化与重放，与「读一份配置并把它
  挂起来」是两件事。
- **不移植 `addHarnessSourceSection` / `HARNESS_SOURCE_SECTION`**，`boot` 因此不接受
  `bareModuleBaseUrl`：上游那个选项是给宿主的模块解析器用的，本移植的插件名按插件表解析。
- **`.env` 的 bootstrap 名单保留解释器启动钩子**（`PERL5OPT`、`PYTHONPATH`、`RUBYOPT`、
  `JAVA_*` 那几个）。容易以为这几项与 Node 无关可以删，但启动起来的 harness 会 spawn 子进程，
  一个随仓库来的 `.env` 设了它们，正是这份名单要拒的那种重定向。
- **`StartupError` 的不可枚举字段改成普通 reader**。上游用 `Object.defineProperty` 把
  `entries`/`startup` 设成不可枚举，只为让 `JSON.stringify` 不吐出它们；CL 的条件没有可枚举性
  这回事，两个槽直接读。

四处需要记下来的移植决定。

- **`.env` 分两层，且两层都先检查再应用**。优先级是继承环境、调用目录的 `.env`、harness home
  的 `.env`，且**被接受的值不会覆盖继承来的值**。home 必须在这两个文件之前解析，而
  `DSH_HOME` 本身是 bootstrap-only，所以没有任何 `.env` 能把这条豁免挪走。home 层额外允许四个
  代理名（`HTTP_PROXY`、`HTTPS_PROXY`、`ALL_PROXY`、`NO_PROXY`）：代理决定每个请求走哪条路，
  随克隆来的那份文件继续拒它，用户自己那份可以设。同组的 CA 与 TLS 名两处都拒，它们改的是
  信任什么，不是流量去哪。
- **`parseEnv` 的规则照 Node 钉住，不按「dotenv 应该怎样」重写**。`\r` 一律删除而不是当换行、
  `export` 之后必须跟一个空格、引号值的收尾引号可以跨行、未闭合的引号回退到行尾且引号留着。
  每一条都是想当然会写错的地方，所以都有用例。
- **patch 层里「缺文件」与「不能应用」是两件事**。只有**文件不存在**才算「没有这一层」，
  而且只有可选层能这样；调用方点名的 overlay 必须存在。文件在但内容不能应用是配置错误，
  失败而不是跳过。
- **插入的插件名若写成路径，锚定到 patch 文件所在目录**。上游把它转成 `file:` URL，因为它的
  loader 解析模块标识符；本移植按插件表解析名字，留下的是锚定本身，也就是「一层自己的文件
  无论从哪里启动都找得到」。group 行的 config 要递归进去，插入的 group 自己的行就住在那里。

**测试逼出来的一处真缺陷在 audit 里。** `audit-startup-entries` 原先把 `required` 收集成
**失败记录**（`inactive-entry` 结构体）的列表，而 `startup-diagnostic` 里判断「这个条目是不是
必需的」、给 pending 排序、以及构造诊断，用的都是 `(member <entry> required :test #'eq)`，
比的是**条目对象**。两边类型不同，于是诊断里 `(required)` 标记永远不出现、
`startup-entry-diagnostic-required` 永远是 NIL。上游是 `ReadonlySet<Entry>`，由
`failures.filter(...).map(({entry}) => entry)` 建成，装的是条目。改法就是照它收集条目：
引导 include 本身，或 id 落在必需清单里的那些。

配置与 patch 类用例在 `/tmp` 下建临时目录，`run-tests` 结束时递归删掉；`.env` 类用例要动进程
环境，用一个 `with-dsh-home` 把 `$DSH_HOME` 恢复回去——变量无法从环境里删掉，所以「原来没设」
这种情况只能恢复成默认 home，两者解析结果相同。

### profile：层组合可移植，模块解析不可移植

**这一轮把 `profile.ts` 一族按「是不是 Node 的模块机制」切成了两半。** 上游四个文件约 2400 行，
其中 `profile-resolution/` 的四个文件（`resolver.ts` 975 行、`service.ts`、`worker-bootstrap.ts`、
`legacy-links.ts`）与 `profile.ts` 里的 module-fallback 家族全部落在不做的那半。判断依据是它们
在做什么，而不是行数：

| 上游件 | 它在做什么 | 本移植 |
|---|---|---|
| `resolver.ts` | 猴补 `ModuleLoaderV1/V2`、`createRequire().resolve.paths`、`_nodeModulePaths`，按 profile 目录前缀改写模块路由 | 无模块图，插件名按插件表解析 |
| `worker-bootstrap.ts` | 用 `worker_threads` 的 `setEnvironmentData` 把解析表继承给 Worker | 无 Worker |
| `legacy-links.ts` | 检查符号链接指向、`realpath`、pkg 虚拟文件系统判定 | 无链接可检查 |
| `profile.ts` 的 `healProfilesModuleFallback` 一族 | 往 `$DSH_HOME/profiles/node_modules` 与 profile 自己的 `node_modules` 物化链接或 ESM 代理 | 无 `node_modules` |
| `profile-plugins.ts` 的 `readProfilePlugins` / `reconcileProfilePlugins` | 从 `node_modules/<name>/package.json` 读已装版本，按解析器的选择判断哪些依赖是 bundle | 同上，且没有包管理器操作可供对账 |

留下的是**层组合**这一半，落成四个编译单元。`profile.lisp`（383 行）管目录、清单、bundle 解析、
加载与 compose；`profile-context.lisp` 把启动器给的描述变成 patch 层；`profile-sanitize.lisp`
做恢复备份；`profile-plugins.lisp` 只剩 `write-profile-bundles` 一个函数，文件头写清楚其余部分
为什么不在这里。

**清单格式改成 Lisp 数据，这是这一轮唯一影响外部文件格式的决定。** 上游的清单是
`package.json`，用户的 patch 层是 `cordis.patch.yml`。本移植把它们改成 `manifest.lisp` 与
`cordis.patch.lisp`。理由与 `cordis.yml` 改 `cordis.lisp` 完全相同，也就是第六节那条：仓库里
没有任何 JSON 读取器，而**上游那个 `package.json` 是它并不存在的 npm 生态的产物**。本移植的
`bundles` 名字要按插件表解析，`dependencies` 没有包管理器去填，所以照搬 JSON 只是把一个外来
格式的解析器请进来，读的还是一份没有生态支撑的文件。清单的结构因此直接映射成 plist：
`(:name ... :private t :dependencies (...) :dsh (:profile (:bundles (...))))`，可选链
`manifest.dsh?.profile?.bundles ?? []` 落成两个读 accessor，缺键即 NIL。

**bundle 解析只保留两个锚点，丢掉搜索路径。** 上游用 Node 的 `node_modules` 搜索从两个锚点找
包，`installAnchor` 在前、profile 目录在后。这个顺序是**契约**：in-box 的 bundle 永远来自跑着的
那个 dsh 安装，而不是 profile 里的副本。本移植没有 `node_modules`，所以搜索路径没了，但两个锚点
与它们的先后照留：bundle 是安装清单旁边、或 profile 里面、以包名命名的一个目录。作用域名
（`@scope/pkg`）自然落深一层，与上游的目录布局读起来一样。`resolve-bundle-dir` 的报错里少了
上游那句「用 `dsh plugin ... install`」的补救建议，因为本移植没有那个命令，指一条不存在的命令
比不指更糟。

**两处取舍值得记下。** `load-profile` 的 `home` 从上游的第四个位置参数改成了关键字参数：上游
第五个参数是 options 对象，本移植落成关键字，而 CL 不允许 `&optional` 与 `&key` 同处一个
lambda list（SBCL 会报 style-warning）。`normalize-shipped-profile` 里上游区分「没有 `bundles`
键」与「`bundles` 是空数组」，本移植两者都读成 NIL，而空列表不可能等于任何一条退役元组，
所以这两种情形不可能给出不同答案，判定就合并成一条。

**测试逼出来的第二个真缺陷在 audit 里，而且是被编译器的 note 指出来的。** 冷编译 `audit.lisp`
报两条 `deleting unreachable code`，都指向 `(or (format nil "~{~a~^, ~}" missing) "unknown")`。
上游写的是 `missing.join(', ') || 'unknown'`：空列表 join 出**空字符串**，而 JavaScript 认为
空字符串是假，于是回退到 `unknown`。CL 的字符串永不为假，所以那个 `or` 的第二个分支永远取不到，
`missing` 为空时报出来的是一个空串。也就是说这不只是死代码，是一个真的行为差异：一个 pending
条目若其服务都能解析（`%service-missing-p` 对这些名字答 NIL），上游报 `unknown`，本移植报空。
修法是把空串判定写出来，抽成一个 `%missing-services-text`，`inactive-diagnostic` 与
`startup-diagnostic` 两处共用。修掉之后这两条 note 也消失了。

97 个用例 246 个 check，明细见第八节。profile 类用例在 `/tmp` 下建一个 home，里面造
`profiles/<name>/`、安装锚点与若干 bundle 目录，`suite.lisp` 里四个脚手架（`write-form-file`、
`profile-home`、`make-bundle`、`make-profile-tree`）都为此。bundle 的清单里 patch 路径写成
`./cordis.patch.lisp`，与上游 shipped bundle 的写法一致，用例顺带钉住 `./` 会被规范化掉。

### cosmokit/time 与 logger-console：先数调用者，再决定做多少

**这一轮的第一个动作不是读 `time.ts`，而是数它有多少调用者，结论把工作量砍掉了大半。**
`Time` 命名空间有十五个成员，全仓库检索下来只被读过两个：`logger-console` 的渲染器用
`Time.template` 画时间戳、用 `Time.format` 画两条消息之间的间隔。`parseTime`、`parseDate`、
`getDateNumber`、`fromDateNumber` 与 `setTimezoneOffset` / `getTimezoneOffset` 一处调用也
没有，于是都不移植，cosmokit 的 public 面就只多了 `template`、`format`、`to-digits` 与六个
单位常量。

**这也顺手解掉了一个依赖问题。** cosmokit 的 `.asd` 里写着「上游不含任何依赖，本系统保持
这一条」，而 `parseTime` 是唯一需要正则的成员，因为它上游就是一个正则表达式。它不做，就
不必为 cosmokit 引入 `cl-ppcre`，那句话仍然成立。

**`template` 有两处必须照抄而不是照「合理」写。** 一是**逐字段单次替换**：上游是八个
`replace` 串起来，每个只换第一处，而且后一个在前一个的结果上换，于是模板 `"yyyy yyyy"`
的结果是 `2026 26yy` 而不是两个年份——一个模板遍历一遍的实现会给出后者。用例专门钉了这一条。
二是**缩进按模板长度算**，不按渲染出来的文本长度算：`"yy: "` 四个字符却渲染出六个，而
`logger-console` 的续行缩进用的是模板长度。

`format` 的半数进位也要另写一个：`Math.round` 是 `floor(x + 1/2)`，而 CL 的 `round` 把半数
送给偶数，`(round 2.5)` 是 2、`Math.round(2.5)` 是 3。用例用 2500 ms 与 4500 ms 钉住了这一点。

**`logger-console` 那边，真正的移植决定是类怎么落成结构。** 上游的 `ConsoleExporter` 是个类，
实例上挂着 `timestamp`，`render` 是它的公开方法。本移植的 `exporter` 是带 `export-fn` 的
**结构**，所以 `make-console-exporter` 造一个结构，而 `timestamp` 活在 `export-fn` 的闭包里，
`render` 因此只能是私有的：调用者手上没有能装状态的物件。构造之后用 `setf` 填 `export-fn`
而不是先 `(let ((exporter nil)) ...)` 再赋值，因为后者那个初值没有任何东西能读到，SBCL 会报
`deleting unreachable code`——这是这一轮由编译器 note 指出来的第三处，见第五节。

另外三处：

- **默认不上色**。上游 Node 入口的默认值来自 `supports-color`，它去问终端；本移植没有终端探测，
  所以底色是无色，由调用者显式给 `:colors`。
- **`ConsoleExporter.Config` 不移植**。那是 schemastery 的 schema，供 loader 校验配置，也是两个
  默认值的出处。目前没有任何已移植的插件声明 schema，默认值改在代码里给，配置按字段读。
- **`index.ts` 整个不移植**。它把 `%o`/`%O` 换成 `util.inspect`，并覆盖颜色默认值；本移植的
  `format-log` 本来就用 `princ-to-string` 打印值，Node 入口没有留下的理由。

顺带把 `boot/app-boot` 里那个只为备份命名而写的 `%unix-milliseconds` 删掉，改调
`cosmokit:now-milliseconds`：同一个 `Date.now()` 替身，两个系统不该各写一份。

25 个用例（cosmokit）+ 14 个用例（logger-console），明细见第八节。

### cmdline：一个只有 123 行的系统，与它为什么不更大

**这个包只剩一个函数，原因和上一轮一样：先数调用者与机制。** 上游 239 行里，`parseCmdline`
与它的三个助手占了 100 行，全部是为了驱动 `commander`——解析本身、对私有 `_actionHandler`
的结构性读取、它的退出与输出路由、以及一个不能用 `instanceof` 的 commander 错误判定（树外
插件会带自己的一份 commander，身份判定会把已经打印好的帮助文本重新抛成致命错误）。本移植没有
参数解析器可驱动，而启动器自己收哪些 flag 是启动器的事，不是这个包能提供的服务。

剩下的是 `provideCmdline`，六行，加三个接口声明。它做的是**交接**：在树挂载之前，把启动器的
三件事发布到宿主 context 上，任何 inject 它们的行都能读回来。这正是 app-boot 的
`profile-context` 里那些「为启动器携带」的字段的去处，所以它值得存在。

**服务值在这里是函数。** 上游的 `cmdlineArgs` 是一个带 `get` 方法的对象，`appExit` 与
`appReady` 是回调；在 CL 里三者都是函数，这也是 boot glue 发布路径解析器时已经采用的写法
（`dsh-home-path` 就是直接 provide 一个函数）。三个访问器就是那个写法的拼写，替掉原版从语言
里得到的属性访问。`+cmdline-args-key+` 这类名字是符号而不是上游的字符串键，理由与
`+dsh-launch-environment-key+` 相同：本移植的 context store 按恒等查找。

**`Object.freeze` 那一层保不住。** 上游把参数快照包进 `Object.freeze`，于是「调用方事后改不
到它」是运行时会报错的硬保证。CL 没有冻结，所以只留下「provide 时复制一份」，这正是全仓库
一致的立场（第六节那条「没有冻结，共享数据的不可变性靠约定」）。用例因此改测复制本身：provide
之后用 `nconc` 原地追加，读回来的仍是原来两个。

不移植的第二处是 `exitOnStdinEnd`，理由写在第六节：它要订阅 stdin 的 `end` 事件，而本移植
没有这样的事件。

7 个用例 11 个 check，明细见第八节。`a-plugin-reads-the-handoff-from-the-context-it-runs-in`
挂一个真的插件行，验的是「任何行都 inject 得到」这一条——服务的可见性走的是 fiber 链，不是
构造上的断言。

### plugin-manager：1327 行里只有四件事与包管理器无关

**这个包的取舍比前几个都极端，因为它的绝大部分是为 pnpm 服务的。** `index.ts` 的 594 行是
一个继承 `TypertRemoteService` 的远程服务，靠 host-plugin-inventory 列插件、靠 pnpm 装包、
靠 HMR 重载、按 request id 取消；`tools.ts` 要 tools、sandboxPolicy、user-approval 三个服务才
能注册；`build-approval.ts` 读写的是 pnpm 11 的 `allowBuilds`；`operations.ts` 的执行半
（`runProfilePnpm`、`runPluginCommand`、`viewProfilePackage`）是 spawn、限流、流式转发、取消
与对账。这些在本移植里都没有对象。

留下的是四件与包管理器无关的事：

| 落点 | 上游 | 做什么 |
|---|---|---|
| `install-spec.lisp` | `install-spec.ts` | 把输入的字符串读成 registry / path / git / tarball 四种形态，并拒掉 registry 不收的写法 |
| `install-failure.lisp` | `install-failure.ts` | 从失败运行的输出尾部与结束方式判出十种失败类型 |
| `operations.lisp` 的 `anchor-path-spec` | `operations.ts` | 把相对的包参数锚定到调用目录，保留 `file:` / `link:` 前缀 |
| `operations.lisp` 的 `write-plugin-enabled` | `patch.ts` | 在 profile 的 patch 层里持久化一个插件的启用状态 |

上游自己的测试文件标题就写着「Reading install specs and classifying pnpm failures: pure,
table-driven」，这两个纯分类器占了 121 个 check 里的多数。它们的**顺序**是要紧的，两处都
照抄了：`parse-install-spec` 先剥 `file:` 前缀再判绝对性、先把裸 `.`/`..` 判成相对路径、先
认 git 主机再走通用 URL 分支；`classify-install-failure` 先看运行怎么结束（超时、没起来），
再按「具体 code 先于通用网络家族」读输出，因为一次 fetch 失败会同时打印自己的 code 与底下
的 errno。

三处取舍记在这里：

- **`cause` 改成 `:cause-code`**。上游从 spawn 错误对象上读 `.code` 是不是 `ENOENT`，CL 的
  条件没有 errno 字段，而本移植没有子进程层去定义一个，所以由调用方把它看见的名字传进来。
- **`patch.ts` 的注释保留交不出来**，理由写在第六节。语义全在，丢的是排版。
- **`bundleManifest` 与 `saveManifest` 不移植**：前者是 `resolve-bundle-dir` 加一次 manifest
  读再加一个 `dsh.bundle.patch` 判定，后者是 `write-profile-manifest`，两者 boot glue 都已经
  有了。

17 个用例 121 个 check，明细见第八节。

### 三个纯数据／路径包：chunked-list、deque、workspace-path

**`util/chunked-list`**。上游 `index.ts` 58 行加测试 59 行，逻辑是一列最多 64 个值的
chunk，每次 append 只复制最上面那一个，于是每个旧表都保有自己的值。测试的写法值得
照抄：每追加一次就先把整条链校验一遍再继续追加，所以它同时钉住了「追加」与
「读回」两个方向。

**节点用 plist 而不是 `defstruct`**，这是本包唯一的设计决定。上游的节点是普通对象，
JSON 往返透明。用 struct 的话，从 checkpoint 读回来的数据要多一个转换器才能变成
节点，而「读回」正是调用方每次都要走的方向。代价是没有类型检查，换到的是往返无
中间层。

schema 那里踩到一个坑，值得记下来。`schema-array` 经 `make-typed-schema` 自动带上
空向量 `#()` 作为默认值，于是「缺 `:values` 键」被解析成空向量，撞上 `schema-min 1`，
报 `$.previous.values expected array length >= 1 but got 0`。第一次的修法是
`schema-copy` 清掉 meta 里的默认值，结果报 `MISSING-SLOT :META`——`schema-copy` 的
initargs 要的是**槽名符号**而不是关键字。最终修法是给 `:previous` 的惰性 schema 包
一层 `schema-union`，第一个成员是 `(schema-const nil)`，缺省值在这一层就被吸收，
不再进入递归对象。`chunked-list-schema` 的注释里写了这件事。

另外 `.strict()` 那条分歧（见第四节）在测试里**显式钉住了**：一个带未声明键的
checkpoint 是被丢弃该键后接受，不是被拒绝。假装一致不如把实际行为写进断言。

**`util/deque`**。上游 95 行加测试 94 行，一个环形向量加头索引与活计数，给出摊还
常数时间的 push-back / push-front / pop-front。两处细节照抄了：被移除的槽位在压缩
**之前**就清成 NIL，所以存储不会替已死条目续命；活计数掉到容量的四分之一时容量
减半，所以排空又装满的队列不会永远抱着峰值大小的向量。

这个包在 `util/crypto` 那一轮曾被以「不在核心路径上」为由暂缓，本轮用户明确授权后
重新取舍，理由变了：它的机制（环形缓冲、稀疏压缩、引用释放）在本移植里都有对应物，
能做出完整的东西，而「在不在核心路径上」不是判据。落成 CLOS 类，槽是 `buffer`、
`head`、`count`（只有 `count` 的读取器导出，前两个不导出），上游测试伸手进私有字段
的地方本移植也照做，用 `dsh.util.deque::deque-buffer`。

**`util/workspace-path`**。上游 `index.ts` 112 行、`file-address.ts` 112 行，加两个
spec 216 行，全是纯字符串逻辑，不碰文件系统，也不解析 `.` 与 `..`。它的调用方
100% 在 `packages/client/*`（React 网页 UI）与 `packages/api/workspace-files` 树里，
但这一轮仍然做了，因为**机制都在**：分类、拼接、显示缩写、以及
`dsh-resource://file/…` 的编解码与解析，没有一件需要浏览器或 Node。

编解码是手写的，约 40 行。上游靠 `encodeURIComponent` 与 `decodeURIComponent`，而
它们的 unreserved 集与「畸形转义必须拒绝」正是测试要钉的契约，CL 没有对应物，
uiop 也没有转换助手。两点细节：`:` 留在 unreserved 集里而不是编码后再替换回来
（上游是后者），因为字面的 `%` 自己会被编码，所以 `%3A` 只可能来自冒号；解析时先按
`?` 与 `#` 截掉查询与片段后缀，再解各段，于是文件名里编码过的 `?`、`#`、`%` 能原样
回来，而后缀里的畸形转义跟着后缀一起丢掉。

私有助手按上游的正则分开写：`%strip-trailing-separators` 去两种分隔符（`/[/\\]+$/`），
`%strip-trailing-slashes` 只去正斜杠（`/+$/`），`%strip-leading-separators` 去前导的
两种（`^[/\\]+/`）。分开是必要的，`C:\` 这种根只有在「只去正斜杠」的修剪下才不会
把自己削没。

**`util/package-manifest` 不移植**，理由写在第六节。

三个系统分别 224、167、125 个 check，明细见第八节。

### util/output-retention 与 UTF-8 边界

**`util/output-retention`**。上游 `src/index.ts` 443 行加 spec 376 行，零依赖，纯逻辑，
全部可移植。它只回答机械问题「留下了什么、省掉了什么」，工具语义（分组、行号、spill 文件、
恢复措辞）全留给调用方。真正的消费者分布在五个包里，`terminal/tool-terminal`、
`context/session-reference`、`fs/tool-fs-search`、`spill/spill-policy`、`jobs/tool-jobs`。

**状态件落成 CLOS 类，纯数据落成 plist**。`item-retainer` 与 `text-retainer` 是仅有的两个
有状态件，状态是每实例的，落成 CLOS 类。`RetainedItems`、`RetainedText`、`Omitted`、
`RetentionNotice` 是上游的 interface，也就是纯数据，落成 plist，与 `util/chunked-list` 的
节点同因，JSON 往返透明，另配访问器函数。push 的返回是两个值 `(values kept truncated)`，
对应上游的 `{kept, truncated}`。构造器吃的是策略 plist，`(:kind :head :max-items N)` 与
`(:kind :head-tail :head-bytes H :tail-bytes T)`，逐字对应上游的策略对象。

**UTF-8 边界是这包唯一有分量的地方**。上游按字节工作，`TextEncoder`/`TextDecoder` 是 Web
API，本移植用 `sb-ext:string-to-octets` 与 `sb-ext:octets-to-string`。解码必须是「非致命」
的，外部格式写成 `(:utf-8 :replacement #\U+FFFD)` 让畸形序列解成替换字符而不是报错，对应
上游的 `new TextDecoder()`。这样边界修剪器刻意留下的裸续字节与非法首字节才不会把解码炸掉。
两个修剪器按上游逐行搬。`%trim-trailing-partial-utf8` 从尾部回扫最多三个续字节找首字节，
剩余字节数不够首字节声明的长度就截掉，找不到首字节（全是续字节）或首字节非法（长度 0）
就原样返回。`%trim-leading-continuation-utf8` 去前导续字节。

一处**容易看错的地方**记下来。修剪器的入参是**被截出来的那一半**，不是整条流。
`trimTrailingPartialUtf8` 里的 `bytes.length` 是这一半的长度，回扫条件
`bytes.length - i <= 3` 也因此按这一半算。若误以为它是整流长度，`€€€` 那种 9 字节输入会
得出「不修剪」的错误结论。

**省略计数按实际返回的字节算，不按预算**。上游这条注释很明确，边界修剪会额外丢掉半个
码点的字节，所以 `omittedBytes` 是 `total` 减去实际返回的 prefix 字节再减去实际返回的
suffix 字节，从 `keptPrefix.length + keptSuffix.length` 得出，而不是从预算得出。否则
「Omitted N bytes」会比真实留下的内容少报。测试里 `a€€b` 那条正是钉这个，断言
`8 - 实际保留字节`。

**还有一处反直觉的不变式**。当 head+tail 恰好覆盖整条流、实际什么都没省时，head|tail 的
切分是人为的，一个多字节码点可能**跨过这条切分线**。所以此时不能分半修剪再分半解码，要把
prefix 与 suffix 拼成一条连续缓冲整体解码，否则会把一个完好的码点截坏。只有真的省掉了中间
一段，两侧才是真切口，才各自修剪到边界再分别解码。测试里 `éab`（C3 A9 61 62，head 1 加
tail 3）那条钉这个。

91 个 check，明细见第八节。

### spill/spill：一张词汇表与一个抽象服务

**上游是 `types.ts` 加 `index.ts`，190 行源码、92 行 spec，零依赖。** `types.ts` 只有
类型，一个带 brand 的 locator 字符串与四个纯数据接口。本移植落成 plist 加访问器，形状
写在 `spill.lisp` 的文件头：`owner` 是 `(:session-id …)`，`source` 分 `:tool` 与
`:session-reference` 两支，save 请求与 artifact 各一组键。这与 `util/chunked-list`、
`util/output-retention` 是同一条规矩，纯数据不建类。

**三处与上游不同。** locator 的 brand 丢掉，`spill-locator` 是恒等函数。brand 的存在
只为让 TypeScript 拒绝把普通字符串当 locator 用，CL 的字符串就是字符串，留着它是因为
它是调用方 import 的名字，也是上游测试调用的名字。抽象方法 `abstract saveText` 在 TS 里
是编译期义务，这里落成一个泛型函数，`spill-store` 上的方法无条件 `error`，后端忘了实现
就在调用点失败而不是编译期，这是动态类型语言能给的最接近的东西。

**服务名由基类钉死。** 上游把字符串 `'spillStore'` 交给 `Service` 构造器，所以
`new LocalSpillStore(ctx, config)` 无论子类叫什么都在这个名下注册。`defservice` 会按自己
的类名注册，于是基类在 `initialize-instance :before` 里把名字设成 `spill-store`。位置
有讲究：CLOS 的 `:after` 方法最不特定的先跑，`service` 自己那个负责注册的 `:after` 会
跑在子类任何 `:after` 之前，来不及；基类上的 `:before` 跑在所有 `:after` 前面，而且在
那里设的槽不会被同一个 `initialize-instance` 稍后执行的槽 initform 覆盖。名字要从
`&key name` 读而不是从槽读，因为 `:before` 跑在槽 initargs 落盘之前，槽还没有绑定。
这一条与 `spill-local` 的测试写法直接相关：测试子类只能走泛型方法接缝而不能靠子类覆写，
因为子类继承同一个服务名。

12 个 check，明细见第八节。

### spill/spill-policy：一条存储约定，两个方向

**只移植了 `notice.ts`（52 行）与 `types.ts`（26 行），`index.ts` 的 227 行不移植。**
理由见第六节，那 227 行全是策略装配，本移植没有它的消费者。

**通知的拼写是一份被持久化的约定，所以两个方向必须由同一组常量写出。**
`format-spill-notice` 写，`has-spill-notice` 读回来。上游把 `EXACT_OMISSION` 定义为
`describeOmitted({kind: 'exact', count: 0}, 'bytes')` 的返回值，再在它里面找
`COUNT_OFFSET` 与 `COUNT_SUFFIX`，让读者解析出的数字正是写者写下的那个。这里照做，
`+exact-omission+`、`+count-offset+`、`+count-suffix+` 在加载期从 `describe-omitted`
派生，不写死。

**数字读得比上游严。** 上游用 `Number(...)` 再要求 `Number.isSafeInteger`，于是
`"0x1A"`、`"1e3"`、`" 42 "`、`"+42"` 与空串都被接受。这里的 `%decimal-integer` 只收
一个可选负号加十进制数字，上限 2⁵³−1。这个差异不可观测，因为解析出的数字只用来格式化
一段必须与原文逐字符相等的省略子句，而上面那些拼法没有一个是它们所表示值的规范拼法。

**locator 与 retrieval hint 经访问器读。** 上游 import 两个类型后直接读 `ref.locator`
与 `ref.retrievalHint`，这里是 plist 键，经 `dsh.spill.spill` 的访问器读，所以这个
import 是真依赖而不是类型依赖。

**扫描用 `search` 拼。** `text.indexOf(needle, start)` 与
`(search needle text :start2 start)` 是同一条走法，上游的 `slice(start, -1)`（候选是
到最后一个右括号为止的文本）就是停在倒数第二个字符的 `subseq`。测试里两万个两字符前缀
那条钉的是「每一个前缀开头都像通知的开头」，扫描要把它们全走完才在末尾找到真通知。

25 个 check，明细见第八节。

### spill/spill-local：三个文件，三层职责

**上游 726 行源码、584 行 spec，本移植 862 行、901 行测试。** 三个源文件各管一层。
`store.lisp` 不认识 cordis，是私有会话目录选择、安全名派生、路径穿越防护与独占属主写。
`cleanup.lisp` 是一次尽力而为的清扫。`index.lisp` 才是服务，把前两者接上配置、effect
与日志。这样拆开是为了让存储策略与存储机制能分开读。

**路径是字符串，手工拼接。** 上游靠 node 的 `path` 模块。UIOP 没有像 `path.join` 那样
拼一段的东西，而 `merge-pathnames` 会把带通配符或点的段当语法读而不是当名字，所以这包
需要的四个操作自己写出来，`%join`、`%parent`、`%basename`、`%trim-slashes`。会话目录
的摘要是 MD5 而不是 SHA-256，理由见第六节。随机性来自
`dsh.util.crypto:random-octets`，字母表是 `mkdtemp` 自己的，两个名字的形状与上游一致，
私有根六个字符、spill 文件十二位十六进制。时间一律按 Unix 纪元秒计，`sb-posix` 的
`stat-mtime` 与 `utimes` 就是秒，整包按秒走。`encode-segment` 的转义按 UTF-16 码元走，
因为上游的 `charCodeAt` 如此，转义要在上游能编码的字符串上保持单射，U+FFFF 以上的字符
在那里是两个码元，这里拆成代理对，两边拼出同样的 `~XXXX`。

**清扫删的是 mtime 严格更旧的文件。** 恰好落在边界上的文件留下，有一条测试专门钉它。
清扫器的每一次失败都被容纳并报给一个 sink，所以调用方可以在 activation 或 disposal
期间跑它而不会被打断。上游每一个属主与权限检查在 Windows 上早退，本仓库没有这样的
平台，早退删掉、检查永远跑。目录列举是两个 UIOP 走法的并集，因为 `sb-posix:readdir`
在本 SBCL 构建里不可用（目录末尾返回悬空 alien 值而不是 NIL，第一次解引用就崩）。由此
带出本轮修掉的那个真 bug，`uiop:directory-files` 把路径最后一段当文件名模式读，见第
六节。

**服务在 activation 时固定 root，只在天数大于零时注册 sweep。** root 固定而不在每次
保存时读，这样配置变化不能中途移动文件。天数为零意味着一趟什么也删不掉的清扫，那就不
注册。sweep 跑在 `context-effect` 体内，而 `context-effect` 立即执行 EXECUTE，所以
`load-store` 返回时 sweep 已完成、警告已发出，上游的 quiescence 语义因此没有对应物，见
第六节。两个测试接缝 `local-spill-store-gather-roots` 与
`local-spill-store-default-roots-base` 是泛型函数而不是 protected 方法，测试写方法而不是
子类，这也是唯一能到达它们的办法，因为子类会继承同一个服务名、注册成同一个服务。
sweep 的失败经 `cordis:logger-warn` 走到服务自己 context 的 logger，与上游同一条路，
消息作为参数而不是控制串传入，免得一个带波浪号的路径被当成格式语法读。

94 个 check，明细见第八节。

### llm/llm：一个词汇表、三个算法、一条边界与一层服务

**词汇与装配半做的是上游 3865 行里的 2526 行**，也就是不含 `index.ts`、`invariant.ts`
与 `brand.ts` 的其余十一个文件。理由是它把系统切在了一条真实的接缝上：切下来的这半
**完全不依赖 cordis**，是提供方中立的词汇与三条算法；留下的那半全是服务机制，这一批
补上了其中的 1151 行。三条算法各有分量。`assembler.ts` 是唯一一份「把原始 chunk 流装配
成完整消息」的实现，代理循环边喂边记，最后读块、用量与停止原因。`assistant-stream.ts`
是一次尝试的无损紧凑表示，连续的 delta 按块打包成一条带首时间与间隔的记录，读回时逐个
还原。`content.ts` 是两条投影，文件永远不原生到达提供方，图片在装不下它的路由上换成
占位文本。

**决定性的一个设计问题是标签值的类型。** 上游的每个联合都是字符串字面量联合，
`'text'`、`'model'`、`'user'` 在线上与 JSON 里都是字符串。本移植的每个封闭联合标签是
关键字，因为 CL 的 `case` 要用 `eql` 分派，用字符串就得分两步走。两件事凑在一起就撞了：
`assistant-stream` 的 `snapshotChunk` 真的会把每个 chunk 过一遍 JSON 判定（上游的
`snapshotJsonValue`，测试里钉着「带函数的 chunk 必须被拒」），而 `dsh.util.values` 当时
拒绝关键字值。改法有两条，改词汇表用字符串，或者让关键字成为合法 JSON 值。选了后者：
关键字是唯一有自己拼法的 symbol，它的名字就是它的 JSON 拼法；改一处判定比把整份词汇表
降级成字符串、并让每个 `case` 变成 `cond` 加 `string=` 要小得多，也保住了与
`util/output-retention` 的 `:kind :exact`、`dsh.spill.spill` 的 `:kind :tool` 一致。
这是那一批唯一动到已落地包的地方。

**序列一律是一般向量。** `util/values` 把列表读作 plist（它要按 `(:key value)` 走），
所以只有一般向量是 JSON 数组。这带来一个只在测试里显形的坑：`equal` 对一般向量只比
同一性，不比内容，`(equal #("a") #("a"))` 是 NIL。测试包因此有一个自己的 `SAME`。
没用 `equalp`，那个对字符串不分大小写，写错大小写的标签会蒙混过关。

**两处「不可观测的差异」要分清楚，它们的结论相反。** `%SAFE-INTEGER-P` 保留了 2⁵³−1
这个上限，因为记录的读者是 JavaScript，超过就丢精度；`MAX_TIMER_DELAY_MS` 的上限丢掉了，
因为那只是 Node 的 `setTimeout` 会静默钳值。同一个「数字上限」的形状，一个含义会迁移，
一个不会，所以一个留一个走。`safeIndex` 里专门拒 `-0` 的那一句没有对应物，CL 的整数没有
负零；`safeGap` 里防浮点丢精度的 `previous + gap === next` 也没有，CL 整数精确。

**`error-chain` 是那一批少数逐条对着写的地方。** 它要渲染一条 cause 链给诊断面看，
规则有四条且互相牵制：重复消息的 cause 不重复渲染，只有真正的祖先链算环（所以菱形共享
的 cause 两次都完整渲染），渲染抛错的节点塌成 `<unrenderable value>` 而不带走它的祖先，
渲染永远不把异常放出去。原版用闭包里一个可变 Set 记当前路径并在退出时删，本移植把路径
作为递归参数传下去，语义一样而不用 `unwind-protect`。

**服务半的决断性问题是「谁注册 effect」。** 上游每个服务方法读 `this.ctx`，而 Cordis 的
traceable proxy 把 `this.ctx` 重绑到**读取方**的 context 上，于是 `child.llm.registerAdapter(…)`
注册的 effect 属于 `child` 的 fiber，卸载那个插件就撤回它自己那批路由。这是
`service.spec.ts` 的「unregisters adapters when the owning fiber is disposed (HMR safety)」
与 `topology.spec.ts` 的「withdraws entries when the contributing fiber disposes」两条 spec
钉的性质。本移植的 `context-get` 直接返回服务对象，没有 proxy 可重绑，第一版把 effect
挂在服务自己的 fiber 上，那两条 spec 当场失去对象（实测：卸载贡献方 fiber 后注册表原样）。
改法是让每个入口**显式吃读取 context**，服务由它解析出来——这不是新发明的约定，
`cordis-timer` 的六个 helper 已经是这么写的，它的文件头写着「读取 context 在前，是本移植
对每个作用于某个 context 的入口的约定，也正是上游 traceable proxy 提供的 `this.ctx`」。
同一个 context 顺带成了 `llm/stream` 瀑布的派发点与两个接缝服务的查找点，这两处上游同样
是 `this.ctx`，所以一处改动同时解决三件事。

**第二个决断性问题是异步的缺席。** `stream` 返回的是整个 chunk 向量而不是迭代器，瀑布的
`next` 也因此返回向量。上游 `adapterStream` 分两段 try：第一段选注册表、解析模型、装配请求、
拿迭代器，第二段迭代。本移植只剩一段，因为「拿到迭代器」与「迭代完」是同一件事。留下的
是那条最要紧的边界：适配器选的失败、模型元数据的校验失败、dispatch 抛错都变成末尾的
`finish` chunk，而瀑布监听器的失败照旧抛出去——监听器在 `%ADAPTER-STREAM` **之上**运行，
所以它的抛错不会经过那个 `handler-case`。`prepared` 那条路径上 `call-config-equals` 查了
两次，上游如此，本移植也如此；第二次在移植里有了一个新的可达场景：监听器可以在 handle
自己的检查之后改写请求，于是那次改写落在边界上被抓住，变成 `INVALID_PREPARED_CALL` 的
终止 chunk，正是上游「late mutation」那条用例的结果。

**注册表要自己记顺序。** `listProviders` 与 `listConfigurableProviders` 承诺声明顺序，
JavaScript 的 Map 有、CL 的哈希表没有。两个注册表因此各自带一张名字列表，commit 一律
先删后加：这不只是补齐顺序，还正好复现 Map 的「删了再加就挪到末尾」，而 `replace` 会
重排自己那批条目正是这个行为的后果。删除与添加之间不留缝也是它要的：`replace([])` 与
`replace(['a'])` 都只发一次事件，观察者看不到注册表空过。

**`llm/adapters-updated` 的容纳要伸手进 Cordis 内部。** 上游绕开自己的 emit 去拿原始
监听器表，因为 Cordis 的 emit 是 `Array.map`，一个同步抛错会饿死后面的监听器。本移植的
`context-emit` 忠实于那个行为，所以 `%EMIT-ADAPTERS-UPDATED` 用未导出的
`CORDIS::EVENTS-DISPATCH` 拿同一张表，逐个 `handler-case`，INVARIANT 码的第一个失败在
其余都跑完之后重新抛出。这是整个移植里唯一一处用别的包的内部符号，写进了第六节。
INVARIANT 的判定比上游窄一点：上游读任意抛出值上鸭子类型的 `code`，这里要求那个值是
`HARNESS-ERROR`，否则没有 code 可读。

**两个接缝保持字符串名字。** 附件存储与文件系统这两个服务本移植没有，上游的注释自己
说明这是 structural face，`dsh-llm` 不能依赖它们中的任何一个。名字因此保持上游的
`'attachments'` 与 `'fs'` 字符串，这能成立是因为本移植的 context 按 symbol 或按 `EQUAL`
的字符串解析名字（`fiber-store`、`reflect-props`、`isolate-table` 三张表都是 `equal`），
所以另一个包写同样的字符串就能提供。两个操作各是一个泛型函数，默认答 NIL，提供方写方法。
名字缺失在根 context 上答 NIL、在插件 context 上抛 `cannot-get-error`，查找因此用
`handler-case` 包住。

**`LlmError` 的构造只能落在函数上。** 上游的构造函数先校验参数、再调 `super`，参数不合法
时抛的是普通 Error 而非 LlmError。本移植原计划把这套校验写进 `initialize-instance :before`，
写完发现根本不跑：SBCL 的 `make-condition` 分配条件时**不经过** `initialize-instance`
（同一段代码用 `make-instance` 就跑了，实测对照过）。构造函数的对应物因此是函数
`MAKE-LLM-ERROR`，本文件的每一处拒绝都走它；可序列化的事实从槽里读出来而不是另存一份，
所以用 `make-condition` 直接造的条件答的是同一张 plist。

623 个 check，明细见第八节。

### llm/llm-retry：插件不在，决策核心在

**这个包的判断只有一条，但它决定了整包的形状。** 上游 `index.ts` 的 259 行是一个 Cordis
插件：注入 `agents` 与 `sessionProjections`，在 `agent/request-error` 瀑布上挂监听器，
从 session projection 里读某个「provider + 策略」已经重试过几次，往 session log 里写两条
持久记录，等待用 `setTimeout` 加 `AbortSignal` 实现。本移植没有 agent 循环、没有 session、
没有 projection 注册表，也就没有对象可以挂监听器、没有地方数重试、没有日志可写。按
「先数调用者与机制」的规矩，插件不移植。

**但把整包判为不移植也不对，因为决策本身有分量。** 可重试码的判定、预算到顶、提供方
的 `Retry-After` 何时采信何时拒绝（normal 让给下游、always 回落到本地退避）、延迟的指数
加倍与两次钳位、jitter 的对称区间、一条链共用一个 `retryId`、策略换了就从零数——这些是
提供方中立的规则，且是 `dsh.llm.llm` 的 `retry-policy.lisp` 在文件头里点名的那一半
（「the optional retry plugin executes it」）。所以决策核心提为包的对外面，
`RECOVER-REQUEST-ERROR` 吃一个 `ENVIRONMENT`，里面放缺的那四个操作。这是本节唯一一处
把上游的内部件提为对外面，也是与 `content.lisp` 的 `resolve-image-attachment-access`
（吃两个函数而不是一个存储对象）同一个手法。

**`ENVIRONMENT` 的 `:state-of` 吃一个键而不是整个状态。** 上游读整个 projection 状态
再按 `retryStateKey(provider, policyKey)` 取一项。本移植让调用方按那个键答一项，于是本包
永远看不见状态是怎么存的——那个键由本包算出并导出（`RETRY-STATE-KEY`），调用方拿它做表
键。少了一层「状态长什么样」的约定，也就少了一层要维护的东西。

**`retryPolicyKey` 的拼法是本批唯一需要解释的字符串。** 它必须是字符串（要做表键、要进
持久记录），而 JavaScript 那份是 JSON 数组。本移植用 `PRIN1` 拼同一份信息与同一个顺序，
并把整数值的浮点数归一成整数，因为 JavaScript 只有一个数字类型：上游对 `500` 与 `500.0`
给同一个键，本移植也必须给同一个键，否则一次无害的配置改写会重置重试预算。排序
`retryableCodes` 那一句照搬，它承载的语义是「同一组码换个顺序还是同一个策略」。

**提供方指示的有限性检查可以并进「正实数」。** 上游问 `Number.isFinite(x) && x > 0`。
本移植没有现成的有限实数谓词可用（`dsh.llm.llm` 的那个是内部件，`util/values` 里的是
JSON 判定的一部分），但不需要新写一个：无穷大的指示必然大于任何有限上限，于是自然落进
「超上限」那一支，而那一支的结论与上游一致；NaN 不是正数。所以
`(and (realp hint) (plusp hint))` 对每个能到达延迟计算的取值都给出上游的答案。

**测试换了形状。** `retry.spec.ts` 的 1045 行驱动整条栈（LlmRuntime + SessionStore +
SessionProjectionRegistry + SystemPrompt + ToolRuntime + AgentRegistry + AgentLoop），
一个都没有移植，所以那批端到端用例无法搬。补写的是 17 条直击决策的用例：一个自洽的
harness 让「追加的 `llm/retry` 记录喂给 `:state-of`」，于是连着调用就像一条真的重试链，
预算、身份延续、策略换键都能在几次调用内钉住。延迟与键另有直测，因为它们的算术是
spec 间接钉的，直接钉更准。

69 个 check，明细见第八节。

### llm/deepseek-llm-api-extensions：线键是字符串

**这个包完全可移植，而它的形状由一个细节定下：字段名是线上键。** 上游的
`DeepSeekLlmApiExtensionMap` 是可声明合并的接口，字段名最终是 DeepSeek 请求体顶层的
键，所以是字符串。本移植的 JSON 对象是 plist，而 plist 的字符串键**用 `getf` 读不到**
（`getf` 走 `eql`）。请求体与准备好的字段都是这种对象，于是本包导出唯一一个读取器
`API-EXTENSION-FIELD`，两处共用。这是本移植第一次遇到「字符串键的 JSON 对象」，之前
`util/values` 只在校验与比较里见过它们。

**分离与冻结分成两件事。** 上游 `freezeJson(structuredClone(value))` 先克隆再递归冻结。
CL 不能冻结，而真正起作用的是克隆——它让提供方自己那个对象不再可达。
`dsh.util.values:snapshot-json-value` 就是那个克隆，而且它还会拒绝没有无损 JSON 拼法的
值，这比上游的编译期类型更严，方向与 `%DETACHED` 一致。

**接受事务的记忆化。** 上游 `accept: () => acceptance ??= acceptAll(callbacks)` 记住的是
那个 promise，于是重复调用会加入同一次结算。CL 没有 promise，本移植记住的是**结果**：
回调只跑一次，失败也记住，重复调用把同一个条件重新抛出。测试同时钉住「只跑一次」与
「第二次拿到同一个条件对象」。

**多个接受失败用本包自己的条件。** 上游抛平台的 `AggregateError` 并带一句自定义消息。
`cordis:aggregate-error` 在，但它的报告文本是「N listener(s) failed」，而这里失败的
不是监听器，所以本包定义 `API-EXTENSION-ACCEPTANCE-ERROR`，形状一样是一或多项。

**注册顺序要自己记。** 上游遍历 `Map`，所以准备好的字段与联合接受的失败都按注册顺序
回来（测试钉住失败数组的顺序）。哈希表没有顺序，所以名字列表另存一份——与
`dsh.llm.llm` 的两个注册表同一个手法。

30 个 check，明细见第八节。

### util/json：上游没有的包

**这个包的存在是一条接缝判断的结果，不是偏好。** 上游没有它，因为 `JSON.parse` 与
`JSON.stringify` 是运行时的一部分；本仓库此前只有 `util/values`，它回答「一个值能不能无损
过一趟 JSON」并给出脱离副本，按设计没有写出器。于是 `llm-deepseek` 的两件事都没有着落：
SSE 载荷要读，请求体要写。造一个 `util/json` 比在每个调用点上各写一遍便宜。

**值模型是 `util/values` 的，一处判定都不用改。** 对象是 plist、数组是一般向量、`null` 是
NIL、`true` 是 T。两个 JS 有而 plist 装不下的值在这里各得一个关键字：`false` 是 `:false`，
空对象是 `+empty-object+`。选关键字是因为它是 `util/values` 唯一承认的 symbol 值，这样两者
都能过 `snapshot-json-value`，那个包一行也不用动——与更早那批「让关键字成为合法 JSON 值」
同一个手法，只是这次改的是新包而不是旧包。

**数字拼法花了两处功夫。** `JSON.stringify` 只有一个数字类型，CL 的浮点数却带格式标记：
`1.0d0` 在默认 `*read-default-float-format*` 下打印成 `1.0d0`，而把那个变量绑成
double-float 又让单精度打印成 `1.0f0`——两个都不是 JSON。所以打印每个浮点数时按它自己的
类型绑那个变量，没有标记，位数是能读回同一个浮点的最短表示。整数原样写十进制。`1e400` 这
种超出 double 范围的写法上游答 Infinity，而 `util/values` 拒绝无穷大，所以这里是一处
`json-error` 而不是一个写不回去的值。孤立代理同理：它本身就不是可编码文本，所以文档里有它
就没有读法。**4c-2b 更正了原先的理由**：早先写的是「SBCL 的 `character` 是 Unicode 标量值、
装不下一个孤立代理」，而 `code-char` 造得出它——理由是编码，不是容量；写出器那一面因此也改
对了（见第六节）。

**两条行为是照抄而不是选的。** 重复的对象键保留最后一个值（`JSON.parse` 如此，所以是原地
替换而不是追加），字符串里的 C0 控制字符必须转义（这是上游解析器比它自己的写出器更严的
唯一一处）。写出的转义集与 `JSON.stringify` 相同，非 ASCII 原样写出——`content.lisp` 的
`%quoted` 早就是这么做的，两处一致。**4c-2b 更正了「相同」二字**：原先只转 C0，孤立代理原样
写出，而 `JSON.stringify` 会把它转义成 `\ud800`（ES2019 的 well-formed stringification）。现在
`%write-string` 补上这一条，转义的小写也一并改对，见第六节。

**深度有上限。** `JSON.parse` 在平台栈上递归，太深答 RangeError；这里是一处 `json-error`，
因为 SBCL 的栈耗尽在有些构建里不可恢复。上限 512 层，真实文档到不了。

### llm/llm-deepseek：地基、两个协议、与一条真缺陷

**这一批切在插件那一层。** 上游 4169 行里 `index.ts` 的 155 行是 Cordis 插件装配，要
credentials、settings、anonymous-user-id 三个服务，当时本仓库都没有，所以先记下不移植
（三个服务层落地后已补上，见本节最后一段）；其余全部落地。
`adapter.ts` 的协议选择是纯逻辑，落地后两个协议实现各是一个类，一个实例服务它注册过的每
个模型名（harness 的模型名就是线模型名）。

**两个协议各是一套词汇，没有共享的中间层，这是上游的形状。** chat-completions 走
OpenAI 兼容的 `messages` 数组，工具结果展开成独立的 `tool` 消息；Messages 走 Anthropic 的
类型化块数组，工具调用必须被紧随其后的那一轮回答。共享的只有目录、凭据引用、Files 策略与
两个纯算法（视觉 token 计价与请求图片几何）。

**Messages 的工具配对校验是它最重的一段。** 每个 `tool_use` 都要有紧接其后的
`tool_result`，没有配对的调用、没有调用的结果、重复的调用 id 各是一处
`INVALID_REQUEST`；通过之后那一轮的内容还要重排成「结果在前、其余在后」，因为协议按这个
顺序读。这条规则此前**静默失效**过一次：它用 `(getf block "type")` 读线键，而线键是字符串、
`getf` 走 `eql`，于是 `calls` 永远是空的、`pending` 永远为空、校验从来不触发。是测试把它
逼出来的——`%wire-field` 是唯一能读字符串键的读法。

**一条真缺陷值得单独记：`(setf (getf plist key) value)` 会换掉局部变量。** 工具调用的身份
（`call-id`、`name`）在上游是对象属性赋值，在本移植里是往 plist 上写一个**原本不存在的
键**。SBCL 的 `setf getf` 在键缺席时把新的一对接到表尾并**重绑那个局部变量**，而块已经先
放进了按线索引取块的哈希表：表里留下的是旧 list，于是第二个 delta 读到的身份是 NIL，
`id` 落成 `""`、`name` 落成 `""`。测试钉的是「续传 delta 空身份意味着不变」，正是这条把
它照出来的。用量计数（`total-tokens`、两个 cache 计数）与重放块的 `signature` 是同一处
毛病，三处都改成「造块时就把键写上 NIL」。这类缺陷静态读代码看不出来，因为两处的写法都
合法，只有「谁还持有那个 list」才知道。

**`dolist` 不能走一般向量，咬了两次。** JSON 数组在本移植里是一般向量，而 `dolist` 要求
LIST。`serialize-messages` 的 `results` 与 Files 页面数据都是 `remove-if-not` 在向量上的
结果，两处都改成 `loop ... across`。

**Messages 的块列表被 `append` 压平过一次。** `%message-blocks` 用 `loop ... append` 把每个
内容块的线块拼成一个列表，一个工具结果只贡献**一个**块，`append` 一个裸 plist 会把它的键值
对摊进块列表里、丢掉块的边界。症状是用户轮的 `content` 变成一个 plist 而不是「块列表」，
配对校验随即认为那一轮没有结果。修法是把那一个块包进 `list`。上游这里是 `flatMap`，数组
的边界是天然的，所以那边没有这个问题。

**`util/atomic-write` 因此多了一个导出。** 上传索引要先取锁再写，锁是索引旁边的文件，目录
得先存在，而那个规则住在内部的 `%ensure-directories` 里。提为 `ensure-directories` 而不是
抄一份，与 `util/home-paths` 导出 `join-path` 同一条理由。改完 `atomic-write` 的 28 个 check
没有变化。

**`cl-ppcre` 的 `scan` 不收 `:case-insensitive-mode`。** `request-files` 的三条正则要不分
大小写匹配提供方的错误文本，第一版把旗标当关键字参数传，运行时报「valid keys are
:START, :END, :REAL-START-P」。改法是写进模式本身（`(?i)` 前缀），这也与版本无关。

**`+reasoning-efforts+` 撞过一次名字。** `config.lisp` 用那个名字存四个字符串，`model-info.lisp`
用同一个名字存四个努力等级的描述 plist，后者先加载于是把前者覆盖掉，症状是「Messages 不
支持努力等级 off」这种不可能的错误。改名为 `+reasoning-effort-choices+`。同一个包内两个
不同用途的同名参数，编译器一句话都不会说。

**测试的形状换了。** 上游 specs 有 6968 行，大半用 mock server 走 HTTP 端到端，搬不动。
补写的是 424 个 check，直击纯逻辑与接缝：配置解析的每一条拒绝、目录校验、视觉 token 的已
公布取值、请求图片几何、Files 客户端的 multipart 文档与响应校验、上传索引的往返与损坏文件、
文件存储的复用与配额恢复、两协议的序列化与翻译、重放信封的降级、以及一个用假传输跑通的
端到端调用。假传输就是一个函数，回答一张响应 plist——这正是接缝的形状，测试与宿主写的是
同一样东西。

### 三个服务层：identity、credentials、settings

**这一批不是照单移植，是先凑齐依赖。** `llm-deepseek` 的 `index.ts` 那 155 行要三个服务，
所以先做它们：`anonymous-user-id`（上游 100 行）、`credentials`（458 行）、`settings`
（1157 行）与 `settings-file`（371 行）。四个包一共落地 2416 行源码、2042 行测试，267 个
check。做完这一批，整条栈第一次具备让那个插件落地的条件——那是下一批的事。

**`anonymous-user-id` 只有一件事要拿主意：`env` 接缝怎么落。** 上游的
`AnonymousUserIdOptions.env` 是 Node 的进程环境记录，存在的唯一理由是让测试能注入
`DSH_HOME`。本移植的环境读取是 `RESOLVE-DSH-HOME` 里的 `uiop:getenv`，没有把一张环境表
穿进去的通道，所以选项直接收解析好的家目录，交给那个函数的 `configured` 参数——优先级
一样。独占创建用 `open :if-exists nil`，那是 O_CREAT|O_EXCL 的标准写法；`util/atomic-write`
用的是 `sb-posix:open`，因为它还要在同一次调用里定权限位，这里不需要。

**`credentials` 的一处陷阱是服务名的符号，不是字符串。** 上游把 `'credentials'` 交给
`Service` 构造函数，Cordis 那边按字符串匹配，所以任何包写 `ctx.get('credentials')` 都找得到。
本移植的服务表按符号匹配，而 Cordis 明说「declared services ... are matched by the caller's
own symbol」——两个包各写一个同名的 `credentials` 符号是两个不同的键。所以服务名由基类在
`INITIALIZE-INSTANCE :BEFORE` 里钉住，而且必须从本包 `:import-from` 出去给消费者用。
`cordis-include` 当初 `:use #:cordis-loader` 只为拿到同一个 `loader` 符号，是同一件事。
这不是本移植的怪癖，是符号匹配的必然结果，写下来免得下次又当成可以随便写。

**`settings` 的一处决定花了最久：空对象用 `+EMPTY-OBJECT+` 还是 NIL。** 先是选了 NIL
（schemastery 的模型），写 `mergeLayers` 时才发现站不住：上游先判 `over === undefined`
就让下层独立成立、再判两边是不是对象、否则整体替换，而「一次补丁里 `{ theme: null }`」
必须抹掉下层、「`{ theme: {} }`」不能。NIL 兼两义时前者会退化成后者，症状是写入静默失效
——解析结果还是它本该替换掉的那个值，没有任何报错。所以文档层用 `+EMPTY-OBJECT+`，
schemastery 层仍是 NIL，两个拼法只在 `%SCHEMA-INPUT` 一处换算，出口不换算。代价是描述符的
`:value`（schema 的输出）与 `:user`（文档的原始层）在空对象上拼法不同，这一点写在
`object.lisp` 的头部：各自忠于自己的生产者。

**同一处还逼出一个真缺陷，是在文件后端上照出来的。** `RESOLVE-REGISTRATION` 起初只收一个
`section`，`merge-layers` 拿 NIL 当「不是对象」于是返回 NIL——于是「注册时给了组合 base、
文档里还没有这个节」的命名空间，base 会被整个丢掉。内存后端的用例都带着节，所以没照出来；
文件后端上「刚挂载、文档还是空的」正是这个形状，用例立刻红了。修法是让
`RESOLVE-REGISTRATION` 多收一个 `present`：节缺席时 base 就是全部候选，也就是上游
`over === undefined` 那条分支。**NIL 不能同时是 null 和缺席，这条判断只能由知道的人来答。**

**`context-effect` 的 thunk 与 disposer 弄反过一次。** `cordis:context-effect` 的第二个参数
是**立刻执行**的 thunk，它要**返回**一个 disposer；服务 teardown 那一处第一版写成
`(lambda () (setf (slot provider) t) nil)`，于是 thunk 一执行就把 `stopped` 置了真，
之后每一次写入都报「服务已释放」。症状很好认（所有写用例一起红），但读代码时「看起来
就是注册一个清理动作」，不跑一次看不出来。`context-inject` 的回调还多咬了一口：它是按
`(ctx config)` 两个参数调用的，写成一个参数会落进 fiber 的 `:FAILED`，而
`context-plugin` 不抛错、只把条件记在 fiber 上，于是表现成「回调根本没跑」。

**`settings-file` 的两道边界是继承来的，不是新画的。** 文件监视器与 YAML 各是已经记过档的
边界（`util/home-paths` 的 `canonicalizeWatchPath` 因为没有监视器而不移植；本仓库没有 YAML
库）。所以 `watch` 与 `debounceMs` 不进配置 schema——一个只有监视器会读的键就是没有读者的
键——默认文档改成 `settings.json`，扩展名仍然判，`.yaml` 会被拒。保注释的叶级差分跟着
YAML 一起走，一个节整体替换；缩进也一起走，`dsh.util.json` 写紧凑文本，而在这里再写一个
JSON 写出器就是第二处转义规则会漂移的地方。

**「文件不在」这一处修掉一个静默失败。** 上游判 `error.code === 'ENOENT'`，本移植改判
「路径确实不存在」，因为 errno 没有可移植的读法。第一版探针用的是 `uiop:file-exists-p`，
而**它对目录返回 NIL**——于是「文档位置是个目录」被读成「文件不在」，挂载静默成功、
读到空文档。上游为这个形状专门有一条用例（`fails loud when the document path names a
directory`），照搬过来立刻红了。改用 `uiop:probe-file*` 之后两种形状分开：不在是空文档，
是目录则照原样抛出来。

**`push` 进函数参数只重绑那一帧，这条与 `setf getf` 是同一族。** `redact-secrets` 第一版
把收集用的列表当参数一路传下去，每个分支 `push` 进它——每一帧改的都是自己那份副本，
调用方拿到的永远是 NIL，于是「密钥位置」一个也报不出来，而值那边删得干干净净（那条路径
不经过收集列表）。症状很别扭：脱敏**看起来**生效了，只是清单是空的。改成传一个单元素盒子
（`(push x (car box))`）。测试里 `record-updates` 也踩了同一个坑，只是表现相反——它返回的
是初始的 `'()`，闭包改的是另一个绑定，于是断言「事件为空」一直为真。**在 Common Lisp 里，
往一个参数里 `push` 从来不是往调用方那里写东西。**

**一处刻意的重新导出。** `dsh.settings.settings` 把 `+empty-object+`、`object-entries`、
`object-set` 一起导出。前一个是写空补丁、空节、空 base 都要用的值（NIL 是 null），后两个是
provider 遍历与改写文档必须用的访问器——`settings-file` 正是它们的第一个消费者。让
`settings-file` 去写 `dsh.settings.settings::object-set` 这种内部访问，比多导出两个名字更糟。

**收尾时发现一处 `let` 的体不是缩进暗示的那两行。** `anonymous-user-id` 测试套件的
`remove-tree` 第一版把 `(sb-posix:rmdir ... base)` 写在了 `(let ((base ...)) ...)` 的
**外面**——缩进看起来在里面，括号不在——于是每次收尾都报 `BASE` 未绑定，而 `run-tests` 的
收尾用 `ignore-errors` 包着，所以症状只是 `/tmp` 下留了九个 `dsh-anon-id-*` 目录。冷构建与
用例全绿都照不出来，是清 `/tmp` 时看见的。同一个错误还咬过第二次：`remove-tree` 第一版用
`ensure-directory-pathname` 判「是不是目录」，而那个函数让**任何**名字都看起来像目录，于是
目录里的文件被整个跳过。改法是先 `lstat` 再按文件类型分支（`spill-local` 的收尾函数一直是
这么写的，这一处是抄简了）。**收尾用的 `ignore-errors` 会让一个坏掉的收尾看起来像没跑。**

**测试的形状。** 上游 `settings.spec.ts` 有 1058 行，其中相当一部分钉的是异步行为：写队列
的顺序、`persistDelayMs` 造出的交错、观察者 promise 链的串行、dispose 时的排空、
`vi.waitFor` 等微任务。这些在本移植里没有对应物（没有 promise），所以那部分用例连同机制
一起消失，留下的是注册、解析、校验、提交、事件容纳、路径写、版本冲突与脱敏。`settings-file`
的 438 行里有 300 行以上是 YAML 保注释与监视器热发布的用例，同样整块消失，留下的是解析、
权限、原子替换、符号链接、跨命名空间共用一份文档、从盘核对与失败恢复。

### llm/llm-deepseek 的插件装配：两处真缺陷

**这一批是上一批欠下的那一半。** 上游 `index.ts` 155 行，落地成 `src/index.lisp` 236 行
（含 24 个用例 60 个 check）。它只做一件事：读当前权威的那一份配置，注册一条 provider 路由，
把每请求的解析钩子交给适配器。协议、Files、目录这些都在别的文件里，这里一行都不碰。

**三处必须用同一个符号。** `llm`、`settings`、`credentials`、`deepseek-llm-api-extensions`
四个服务名由 `package.lisp` 的 `:import-from` 取来，不写自己的同名符号。Cordis 的服务表按
调用方的符号匹配，另写一个同名符号就是另一个键——这条在 `credentials` 那一批已经记过，
这里是第一批真正吃到它的地方（`inject` 表、`context-get`、`context-inject` 三处都要同一个）。

**`settings` 走 `context-inject`，注册在注入 fiber 上。** 上游的
`settingsCtx.settings.installSection(ctx, …)` 第一个参数是 owner，而注册本身挂在
`this.ctx.effect` 上。本移植的 `settings-install-section` 因此收两个 ctx：注册用注入 fiber
（settings 消失时那个 fiber 被释放，回落到组合条目就在此时发生），卸载判定用消费者自己的
ctx。**`owner` 必须显式传**，否则两处都传注入 fiber，服务一消失 `unloading-p` 就为真，
回落被跳过——症状是 settings 卸载后配置停在旧值上，不报任何错。

**记忆化要两个旗标，不是一个哨兵。** 上游 `raw === lastRaw && lastGood !== undefined` 区分
「还没解析过」与「解析出来就是这个」，而 NIL 同时是未绑定值和空配置，担不了这个区分。所以
`raw-seen` 与 `good-seen` 各一个。`catch` 分支里也要写 `last-raw`，这正是「每份坏快照只报
一次」的机制：下一次同样的快照在开头的记忆化检查就短路了。

**第一处真缺陷：三处 `ctx.get(name)` 被读成了属性读取。** 插件要的四个服务里，`settings`
走 `inject`，其余三个（`credentials`、`attachments`/`fs`、`deepseek-llm-api-extensions`）
是上游的 `ctx.get`——**可选**读取。本移植先前两处已经落地的这种读取（`llm/llm` 的接缝
助手、`deepseek-llm-api-extensions` 的 `%service`）都写成了 `context-get`，而 `context-get`
是**属性读取**：插件 fiber 下它只沿 fiber store 上溯，而 fiber store 由 inject 集填充，
root 上才直接查 reflect store。测试没照出来，是因为那些用例的读取方就是 root ctx，
两条路径在 root 上等价。这一批的插件读取方是插件 fiber，而 `credentials` 在真实组合里
是**兄弟插件**（上游的 `dynamic-config.spec.ts` 正是这么挂的），于是 `ctx.get('credentials')`
恒为 NIL——症状是凭据服务挂着却报 `MISSING_CREDENTIAL`，而环境变量那条路照常可用。

对照上游 `vendor/cordis/src/reflect.ts` 可以确认这不是本移植的取舍：proxy 的 `get` 陷阱
（属性读取）在插件 fiber 下**同样**只沿 `fiber.store` 上溯，只有非插件上下文才走
`ctx.reflect.get`；而 `ctx.get` 是 `ReflectService.get`，读的是全局 reflect store，
任何上下文一视同仁。**所以 `context-get` 与属性读取是对的，错的是把 `ctx.get` 映射到它。**
三处都改成 `cordis:reflect-get`（读 reflect store），Cordis 本身一行未动。这一处值得记下来：
**同一个「读服务」在两处有两条语义，名字像不代表同一条。**

**第二处真缺陷：启动环境里没有那个变量时，整条解析会抛类型错。** `config.lisp` 读
`$DEEPSEEK_BASE_URL` 那一句写的是
`(and environment (entry-value (get environment name)))`——只挡住了 `environment` 缺席，
没挡条目缺席，而 `launch-environment-entry-value` 是带类型声明的结构访问器，收到 NIL 就报
`TYPE-ERROR`。既有用例要么不传环境、要么传一个**确实带** `DEEPSEEK_BASE_URL` 的快照，
所以从没走到过。插件每次都传环境（`launch-environment-of` 的返回值），而真实部署的根
通常写在 settings 节里、环境里根本没有那个变量，于是插件一加载就落进 `:FAILED`。
上游写的是 `environment.get(BASE_URL_ENV)?.value`，`?.` 挡的正是这第二种缺席。改成先取条目
再读值，并补了一条用例钉住「环境存在但没有那个变量」。

**测试的形状。** 上游 `dynamic-config.spec.ts` 九个用例，本移植留七个、改两个。改的两个
（`routes the next request with the freshly resolved base URL and credential`、
`applies changed request file limits to the next request`）整个主题是「一个 HTTP 请求带了
什么」，而插件不接传输（上游用的是平台全局 `fetch`），本移植的 `:fetch` 默认是拒绝传输的
`no-http-transport`，所以请求发不出去，改在适配器读这些事实的地方断言——同样是那对
`options` 与 `resolve-api-key` 钩子，只是观察点从 mock server 挪到了钩子本身。留下的七个
（活动目录、组合条目是基座、重试策略就地换路由、坏快照留上一份、整份快照一起拒、凭据优先
级与不可用凭据不回声、settings 卸载回落）都照原样钉住，其中「重试策略就地换路由」那条
断言的是拓扑事件里**从没出现过空路由集**，不只是终态。

夹具是本包自己写的两个内存 provider（settings 与 credentials），对应上游挂的
`settings-file` 与 `credentials-local`；`boot` 返回 settings fiber，供回落那条用例释放它。
启动环境显式提供一张快照，所以没有一条用例依赖这台机器继承到的环境。

### packages/fs 的三个目录

**接缝、后端、策略。** 上游 `packages/fs` 七个目录里，本批落地三个：`fs`（接缝与词汇表，
`types.ts` 203 行加 `index.ts` 280 行）、`fs-local`（后端，`fsio.ts` 836 行加 `index.ts`
276 行）、`fs-observation-policy`（策略插件，`index.ts` 130 行加 `types.ts` 29 行）。
落地 2492 行源码与 2448 行测试，134 加 12 加 23 个用例、449 个 check。四个目录不移植、
`win32.ts` 与四个 `invariant.ts` 伴生件不移植，理由见第六节。

**这一批的机制清单先探后写。** 上游的 `fsio.ts` 用到的每个 Node 能力都先在这一版 SBCL 上
探过一遍，六个结论直接决定了写法。`sb-unix:unix-realpath` 回答 `(values PATH ERRNO)`，
ENOENT 是 2、ENOTDIR 是 20，于是上游那两条分支可以逐条照搬。`sb-posix` 在 Linux 上没有
realpath，但有 `stat`／`lstat`／`open`／`fsync`／`link`／`rename`／`chmod`／`fstat` 与七个
errno 常量。纳秒不可得（两个 stat 结构都只到秒）。`sb-posix:readdir` **能用**，只是它的
结束值是空指针而 `null` 检测不到——探这一步时先照抄了旧记录（「不可用」），后来才发现
（见第七节第三处真缺陷）。`uiop:delete-directory-tree` 在 SBCL 上走
`sb-ext:delete-directory :recursive t`，正是 `rm -rf`。`file:` URI 的编码集是从
`pathToFileURL` 逐字符读出来的，因为它是平台函数：留下的是
`!$&'()*+,-./0-9:;=@A-Z_a-z`，**`~` 被编码而 `'` 不被**，RFC 3986 的 unreserved 与
sub-delims 都推不出这一条。

**第一处真缺陷：`ENSURE-DIRECTORIES` 收的是目录 pathname，不是路径。** `write-file-atomic`
要造出目标的父目录（上游 `mkdir(dir, {recursive:true})`），本移植用
`dsh.util.atomic-write:ensure-directories`——它按 `pathname-directory` 逐段 mkdir，而
`(pathname "/tmp/x/nested/deep")` 的最后一段 `deep` 是 **name 部件**、不在
`pathname-directory` 里，于是那一层不会被创建，随后的 `mkdir` 报 ENOENT。这处是被
`creates-parent-directories-as-needed` 那条用例照出来的：该用例是上游十二个
`writeFileAtomic` 用例里唯一一个不传任何替身的，也正是它抓到了唯一一处真错。改成
`(uiop:ensure-directory-pathname directory)` 之后全绿。**同一个包先前也记过这条**——
`uiop:directory-files` 必须收到目录 pathname——两处是同一个陷阱的两副面孔。

**第二处真缺陷：子项权限失败会报错码。** 上游让 `realpath` 的原始错误逃出
`resolveLocalTarget`，由 `listDirectory` 的 `listingIoError` 翻成
`FS_PERMISSION_DENIED`；本移植最初在解析处直接包成 `FS_IO_ERROR`，于是
`translates-child-permission-failures-into-permission-denied` 会看到错的码——一个包成
`fs-error` 的失败在列举那一层会被「已是结构化错误」那条分支原样放行。改法是解析处自己按
errno 分类（`%RESOLUTION-IO-ERROR`），两种失败的码都对上，只有消息措辞不同（见第六节）。

**第三处真缺陷：目录列举漏条目、多条目。** 上游用 `readdir`，本移植先用
`(directory (make-pathname :name :wild :type :wild :defaults DIR))` 再按目录自己的
namestring 前缀切名字，因为旧记录说 `sb-posix:readdir` 不可用。**所有用例都绿**，包括
上游那条带断链的列举用例——断链在默认的 `:resolve-symlinks` 下恰好被保留。暴露它的是
**测试自己的收尾**：每跑一次 `/tmp` 里多 11 个 `dsh-fs-test-*`，而 `run-tests` 的收尾用
`ignore-errors` 包着，所以看起来跑过了（与 `spill-local` 那条待办是同一副样子）。追下去
才看清两件事。一是 `directory` 的默认模式会把符号链接**换成它的目标**：一个
`link -> sub` 会以 `sub` 出现（与真 `sub` 合并成一条），一个指向别处的链接会报出一个不在
被列举目录里的路径，于是前缀切名字切出 `"/nested"` 这种残缺名字，`remove-tree` 拿它去
`lstat` 得 NIL 就什么都不删，`rmdir` 于是报目录非空。二是不带 `:resolve-symlinks` 时
SBCL 会把每个它 stat 不到的条目丢掉，断链正好是这种条目。两条都不对，所以改用真的
`readdir`：结束值是**空指针**，`null` 检测不到（alien 值永不 `eq` NIL），比较 sap 就行；
名字从 dirent 自己的字段读出后按 UTF-8 解码，中文名与断链都对。**新增一条用例**
（`lists-a-symbolic-link-as-an-entry-of-its-own`）钉住「链接本身是条目」这件事，因为上游
的用例集里没有一条能区分这两种实现——这正是它值得单写一条的理由。`spill-local` 那条
待办的根因也在这里，已写进第六节。

**测试的形状。** `fsio.spec.ts` 的 66 条与 `filesystem.spec.ts` 的 67 条里，可移植的
133 条照原样钉住，四类去掉的理由记在第六节（并发、`vi.doMock`、Windows、brand），另加
一条钉上面第三处缺陷的（所以 `fs-local` 是 134 条）。两处
换夹具：上游用一个 unix 域套接字钉「特殊条目是 `:OTHER`」，这里用 `sb-posix:mkfifo` 造
一个 FIFO，同一个类型判定分支、一次系统调用；上游用 `utimes` 恢复 mtime 再断言版本变了，
本移植照搬，并在这里说明它为什么仍然成立——本后端每次写都换 inode，身份那一段自己就变了，
秒级令牌看不到的是**外部**写者在同一秒里的同尺寸改动。`fs-observation-policy` 的 23 条
全部照原样，只有一条措辞变了：上游的 `{}` 空 actor 与本移植的 NIL 是同一个值，用例里注明
两者是一回事，不再写两条重复断言。

**两处小修在编写过程中被逼出来，都在测试里。** `(format nil "~{~a~^~%}" …)` 被 SBCL 的
编译期 `formatter` 判成「没有对应的右花括号」（`~^` 紧跟 `~%` 那一处），改成显式的逐行
拼接。`(is inspected)` 不是五 AM 的合法形状（`is` 要一个表），改成
`(is (not (null inspected)))`。两条都不在最终代码里。

**服务名那一处值得单说。** 本批先按 `defservice` 的默认（按类名注册）写，`llm-deepseek`
的文件系统接缝会因此读不到任何后端——它是**按字符串** `"fs"` 读的，而注册名是符号时
`reflect-get` 的 `EQUAL` 匹配不成立。改法与 `spill/spill` 同：一个
`initialize-instance :before` 把名字钉成 `+FS-SERVICE-NAME+`，这样基类、每一个子类、
以及测试里的假后端都落在同一个名字上，**一处改动同时修好了三处**（接缝可见、子类可见、
测试可达）。

### core/scope：一个 scope 是一张 tag、一条链、一张路由表

**为什么先动它。** `packages/core` 里 `scope` 是 `session` 与 `agent` 的共同前置。两个包
都用 `scopeOf` 问「这个 context 属于哪个 scope」，用 `scopeTarget` 造一个「只把事件发给
该 scope 的监听器」的派发对象。它自己只有两个文件：`index.ts` 204 行（身份、父链、
carrier）与 `store.ts` 267 行（全局层、具名条目、匿名条目与层合并），合计 471 行。
落地 466 行源码与 599 行测试，21 个用例、83 个 check。`invariant.ts` 与
`scoped-events.generated.ts` 不移植，理由见第六节。

**上游用三种 JS 机制，本移植各换一个。** 一是 `WeakMap`——三张 `:weakness :key` 的哈希表
（key→父、context→tag、carrier→key）。二是**原型链**——`SCOPE-OF` 沿 `context-parent`
往上走，找最近一个带 tag 的 context，与 JS 的「最近者胜」同解。三是**`this`**——上游把
准入 filter 挂在一个不透明的 receiver 对象上，靠事件总线的 `args[0]` 传下去。CL 监听器
没有 `this`，而本仓库的 `events.lisp` 早就把过滤改成「读派发 context 自己的
`context-filter`」（`reflect.lisp` 里 `internal/service` 也用了同一招：把 filter 挂在派生
context 上）。于是 `SCOPE-TARGET` 收三参 `(ctx base key)` 并答一个派生的 context，base 只
贡献它自己的 filter——context 走 `context-filter`，service 走 `service-filter`（上游
`Service[protected symbols.filter]` 的等价物），别的一律放行。这一处改动的代价写在第六节：
scope-tagged 的 `internal/dispatch` 监听会被 carrier 过滤，而上游发那条诊断时不带
receiver；本地没有可达的消费者。

**`store.ts` 的两处按仓库惯例改。** 一是**读者返回快照**：上游的迭代器在表被排空后仍然
是活的（它换了一张新 Map），而本仓库既有惯例（`util/values`、`assistant-stream`）是快照，
所以 `entries` 返回新鲜 cons、`insert` 用一个新 cons cell 的同一性做幂等 undo。这处唯一
需要改上游断言的地方是 `NamedEntries` 的第一条用例——它期望活迭代器看见之后插入的
`"b"`，改成断言快照保持脱离。二是**`effect` 手工驱动**：上游那个生成器的两段语义要照搬
（action 抛错且新层是空的就回收该层；notify 抛错就先跑 disposer 再抛出），而 CL 的
`fiber-effect` 在 `EXECUTE` 抛错时只 drain 它已经收到的 disposer——一个从未返回的 disposer
不在其中，所以这段顺序写在 `SCOPED-LAYERS-EFFECT` 自己身上。

**本批没有从用例里逼出移植缺陷，唯一的红是自己的断言写反了。** 那条
`THE-RAW-DISPOSER-NESTS-IN-AN-ORDERED-COMPOSITE-EFFECT` 断言「注册顺序即执行顺序」，而
`fiber-effect` 的 disposer 是**逆注册顺序**跑的（`cordis` 自己的
`effect-list-runs-in-reverse-registration-order` 早就钉住了这条）。写成
`(reverse order)` 读回来的才是执行顺序，期望值因此是 `(:inner :scope :outer)` 而不是
`(:outer :scope :inner)`。值得记下来的是这次误判的代价：我先写探针复核顺序，**读探针输出时
把 `push` 的逆序算反了一次**，于是「源码与实测矛盾」的结论站了一小会儿，直到把 `cordis`
自己的那条例用跑一遍才对上。断言本身是对的，错的是算式。

**一处身份断言换了写法。** 上游有一条钉「`effect` 答的就是那个 disposer」的用例，做法是
把返回值与 `ctx.effect` 内部登记的 wrapper 比同一性。CL 这边没有可伪造的 ctx 对象，改成
在 fiber 自己的 `fiber-disposables` 里 `member … :test #'eq` 找它——同一个事实，一次
列表遍历。

### core/session：一条只追加的日志，与它派生的一切

**先数调用者，再决定做多少。** `session` 是 `packages/core` 里第二个包，上游八个源文件
（去掉 `invariant.ts` 后 2891 行）。它的形状一句话能说完：一条只追加的类型化事件日志，
一个持有活会话的内存 store，以及从日志派生出来的 LLM 消息历史。消息历史不是存下来的
事实，而是**投影**——`surface` 是一张有序的、只含「会产出消息的事件」的视图，`replace`
操作让压缩改写历史，而每次派生都从这张视图走。持久化刻意不在里面，那是插件的事：
订阅 `session/event`、在 `session/flush` 上排空。这个包不碰文件、不碰网络。

**三处 JS 机制各换一个，代价都写在文件头。** 一是 `WeakMap`（会话对象 → store 条目），
换成 `eq` 哈希表加显式删除，代价是「进了 store 却从不 detach 的会话不会被回收」，这条
纪律由 `enter` 返回的 disposer 承担，文件头明说了。二是 `Object.freeze`／`deepFreeze`，
换成 `util/values` 的 identity，理由那一批已经写过。三是 `create()` 的**生成器回滚**：
上游写 `ctx.effect(function* () { yield enter(session); announce(session) })`，靠
「yield 在 announce 之前」让抛错的 `session/created` 监听器把挂载回滚掉；CL 的
`fiber-effect` 只 drain 一个**正常返回**的 `EXECUTE` 交回的 disposer，所以这段顺序改成
手写：enter、announce、抛错时先跑 detach 再重新抛出。不写这一段的后果很具体——一个抛错的
创建监听器会漏掉 store 条目与它的发布钩子。

**proxy 不在，于是每个入口多一个参数。** 上游 `this.ctx` 被 Cordis 的 traceable proxy
重绑到调用方，所以 `scope.ctx.sessions.create()` 造出的会话归那个 scope 的 fiber、事件
也路由给那个 scope。本移植没有 proxy，按 settings 与 llm 已经定下的约定把「读取方 ctx」
显式传进来：`create`／`enter`／`fork`／`register-message-projection` 四个入口各多一个
ctx 参数；`announce` 与 `flush` 不用，它们走 `enter` 捕获的 carrier。这条还牵出一个
使用边界：插件体内 `context-get` 只沿 fiber 链上溯，兄弟插件的服务看不见，所以要在插件
里拿 store，得从 root 取好再传进去。本套件的 `IN-PLUGIN` 就是为这件事写的，它的
docstring 把原因写在旁边，免得下次有人以为是绕路。

**`flush` 从 async 改成同步。** 上游是 `async flush(): Promise<boolean>` 加
`Promise.allSettled`；CL 监听器返回值而不是 promise，于是逐个跑、记住第一个失败、在其余
跑完后回答「是否有监听器参与」。这是将来持久化插件要实现的接口，形状写在 docstring 里，
不留给猜。

**本批的坑全在运行期，一条都不在编译期。** 四类，都是「编译干净、一跑就炸」，而且都是
CL 与 JS 的语义差：

- `vector-push-extend` 返回**下标**而不是向量。上游的数组是就地 push，本移植的日志、
  派生缓存、surface 节点、投影表都是「增长中的向量」，而它们各自被**不止一个**读者持有
  （日志同时被 session、surface manager 与派生缓存读）。写成
  `(setf log (vector-push-extend event log))` 之后 `log` 变成一个整数，下一句
  `(length 0)` 直接 `TYPE-ERROR`。修法是把这个动作收成一个函数
  `%VECTOR-PUSH-EXTENDING`：自己 `adjust-array`、自己 `vector-push`、把向量答回去，
  调用方一律 `setf` 回槽位。**这一处如果不修，种子、追加、派生全都不工作**，而编译期
  一条警告也没有——`vector-push-extend` 的返回值被 `setf` 用掉是完全合法的写法。
- `(vectorp "x")` 为**真**。字符串是向量，于是 `decode-seq-ranges` 对 `"nope"` 报了
  「范围项必须是 [start, end] 对」而不是「必须是数组」。同理 `content` 是字符串的载荷
  会被当成合法内容收下。判据改成「一般向量」（`array-element-type` 为 `T`），与
  `util/values` 的 `%JSON-ARRAY-P` 同一条。
- `mapcar` **只吃列表**。`(mapcar #'event-type (session-events session))` 在向量上炸；
  序列版是 `map`。这类错在用例里，`mapcar` 改成 `(map 'list …)`。
- `loop … across …` 少了 `do`。`dolist` 换成 `loop` 时忘了这个关键字，宏展开直接报
  「found where LOOP keyword expected」。这一条好在是编译期的。

**另外两类是「测试自己写错」，各记一条。** 一是 FiveAM 的 `is` 把任何三元素列表都当成
`(谓词 期望 实际)`，而 `(is (signalled-with "片段" (lambda () …)))` 恰好是两元素列表，
它按 `(?satisfies ?value)` 处理——**求值出来的 thunk 被当作实际值**，于是断言变成
「这个函数对象满不满足 `signalled-with`」。表现是失败报告里印出
`#<FUNCTION …> which is not SIGNALLED-WITH to "…"`，看上去像消息不匹配，其实是宏语义。
二是**读取警告的全局表没有按用例清空**，`capture-logger-warnings` 只往里 push，于是
「这条用例的第一个警告」读到的是上一条用例留下的，断言因此错位。两处都在套件脚手架里
修掉，后者改成进函数先 `setf` 成 `'()`。

**一处真缺陷是本批逼出来的，但在别的包里。** session 的「`tool/result` 的重写只许改
content」这条规则，做法是把两边的 data 各复制一份、把结果块的 content 置成 nil、再整块
比较——于是它要在**两份各自重建**的数据上比字符串。`util/values` 的 `deep-equal-json`
那时用 `eql` 比标量，字符串按**同一性**比，所以同一段文本的两个字符串被判成不同。上游的
`isDeepEqualJson` 用的是 `===`，字符串按值比。它一直没被发现，是因为所有调用方与用例都
在传同一个字符串对象；而这条规则天生要在两份数据上比。改成 `equal`（数字仍是 `eql`，
整数与同值浮点仍然不等，`deep-equal-json` 的既有语义不变），并补了一条用 `copy-seq` 造
两个字符串的用例。**这是本仓库第一次由新包逼出既有包的缺陷**，与 `util/home-paths`
逼出 cordis 那处、`boot/app-boot` 逼出 audit 那两处同类。

**三处「上游怎么做的」被改掉，都是记在文件头而不是悄悄改。** 一是节点向量的同一性：
JS 的数组就地 splice／push，CL 的 `adjust-array` 有权搬迁，所以 `SURFACE-MANAGER-NODES`
返回内部向量本身（上游 getter 也返回同一个数组），但契约写成「内容与两个 generation
计数器」，不承诺跨增长的同一性。二是空对象：`{}` 在 plist 模型里是 NIL，而 NIL 是 null，
所以 `session/end-seed` 的 data 用 `+empty-object+`，这个包重新导出它。三是
`%RECORD-P` 要求非空 plist，于是 `null` 与「缺席」在 payload 上是两回事。落地时六处
可选字段（`ignorable` 与 header 的五个标量）漏了同一层区分，把写明的 `null` 当成「没写」，
下一小节的复核里一并改掉。

**上游的「已废弃」没有复制成本移植的负担。** `eventAt`／`snapshotEvents`／`ownEvents`
三个日志读者上游标了禁止新调用，上一轮的侦察笔记里本来打算不移植。落地时改了主意：
fork 路径与几乎每条日志用例都要读日志，一个读不了自己日志的包根本没法验证，而上游的
废弃标记是为它自己的迁移留的。三个都落地，废弃写进 docstring。

### core/session 的复核：八处「与自己的规则相冲突」

**2026-09-23 复核那一轮**把前三个提交（`deep-freeze`、`core/session`、`cordis-timer`
的有理数修复）整体过了一遍。做法是先派两个独立 agent 逐行比对上游 TS 并**实跑差分**
（surface 层跑了 255 例语料，另有 20 步定向脚本走 `validate-next`→append 的候选交接），
再自己把每一条复跑复核，最后把存活的清单交给两个独立 validator 各验一遍。结果是八条
真缺陷，其中五条属于同一个根因。

**根因：可选字段按「值」读，而该按「键是否写明」读。** 上游的守卫全是
`record.cwd !== undefined` 那一类，所以**写明 `null` 是「有这个字段且值非法」**。本移植
十一个可选字段里有六处读的是值，于是写明的 `null` 被静默当成「没写」——而合并后的那一侧
是宽松的那侧：`surfaceOp: null` 的非 surface 事件被当 log-only 折进日志（上游拒收整个
事件），`sourceEventSeqs: null` 当没引用，`ignorable: null` 收下，header 的 `cwd` 等五个
标量写明 null 也全收。**讽刺的是本移植自己的文件头写着「A stated key holding NIL is
visible」，`data` 与 `header.system` 用的正是 `%STATED-KEY-P`**——工具在手边，六处没跟上。
六处一并改成读键。这一条如果留着，读日志的边界会比上游宽松，而这个包的整套说法是
「宁可多拒，不要静默续上一个被掏空的会话」。

**第五条是真缺陷里最重的一条：`isSeeded` 的校验与持久化格式是反的。** `dsh.util.json`
的文件头专门解释过为什么 `false` 必须是 `:FALSE` 而不是 NIL——「JavaScript tells `false`
from `null`, and so must a [reader]」——而 `validate-session-header` 恰恰放行 NIL、拒绝
`:false`。上游要求 `typeof === 'boolean'`，且每个未 seed 的会话在盘上存的就是 `false`。
两边的后果都实测过：上游写的日志（`"isSeeded": false`）本移植读不了，本移植写的头
（`:is-seeded nil` → `"isSeeded": null`）上游也拒收。**一个会话头的往返是这个模块唯一
自己拥有的持久化格式**，所以这条按 major 处理：判据改成「键必须写明，值只能是 T 或
`:false`」，`SESSION-HEADER-IS-SEEDED-P` 负责答成 CL 布尔（读原始槽会答 `:FALSE`，
而那在 `when` 里是真值，会让每个未 seed 会话看起来都是 seed 的），生产侧三处（合成头、
meta、fork）改成写 JSON 布尔。

**剩下三条各是一处「裸 Lisp 错误顶替了上游的正常答案」。** 一是 `session/disposed` 的
回调元组与 `internal/dispatch` 的派发参数**共用同一个 list**，一个会改 `(car args)` 的
instrumentation 监听器能让 disposed 监听收到被替换的会话——上游把两个数组分开，而且有
专用用例 `does not let internal dispatch replace the disposed callback tuple`，本移植
没移植那条（同文件的 `session/event` 恰好因为写了两次 `(list session event)` 而免疫）。
二是工具结果改写校验对 `message.content` 直接取下标 0，而**空 content 的 `tool/result`
是追加合法**的（`validate-session-event-data` 只查 `:error` 那一支），改写它就抛
`INVALID-ARRAY-INDEX-ERROR`，上游两侧都构成 `{content: null}`、空对空**接受**。三是
`canonical-header`／`header-equals`／`fold-request-header` 直接 `getf` 进
`adapter-defaults`，而 `{}` 在这个模型里是 `+EMPTY-OBJECT+`（空 plist 是 NIL、NIL 是
null），于是拿到关键字当属性表读；上游的 `adapterDefaults?.reasoningEffort` 把它当「什么
都没标记」丢掉，而这正是 `canonical-header` 存在的理由——请求方刚拼出一个空记录就要过
它。另外三条更轻：`session-events` 的 `subseq` 没夹范围（`from` 越过末尾抛
`BOUNDING-INDICES-BAD-ERROR`，上游 `slice` 回 `[]`）、restore 路径漏传 inherited count
时报的是「offset 必须是非负整数」而不是「seeded session requires an inherited event
count」、`decode-seq-ranges` 拒浮点拼写的序号（`5.0`，JS 只有一个数字类型，
`Number.isSafeInteger(5.0)` 为真）且报错还指错规则。

**复核过程本身有两条误报，都是我的探针写错。** 一是 Cordis 按事件名的**原始字符串**做键，
所以我写 `(equal (string name) "session/disposed")` 匹配不上（实际是 `"SESSION/DISPOSED"`），
探针因此给出「元组没被共享」的反结论——改成 `string-equal` 后缺陷立现，这一条差点被我自己
否掉。二是 `aref` 越界那条我第一次用错了夹具（造了一个「有一个块、块的 content 为空」的事件，
那是合法的；真正越界的是「message.content 本身为空」）。这提醒一条：**复核别人的探针要
自己重跑**，而复核自己的探针要检查夹具是否真的落在缺陷路径上。

**一处我提出的、被两个 validator 一致否掉的**：我说 `event-surface-op` 的 docstring 声称
上游把「写明 null」与「缺席」当一回事，因此文档有错。重读原文，它只说「缺席与写成
`undefined` 同为一事」——那正是上游 `surfaceOp !== undefined` 的语义，陈述准确。这条
撤掉了，只留行为差异本身。

改完：源码 3200 行、测试 3399 行、188 个用例 / 1179 个 check，`core/session` 与
`util/values` 各冷编译过，随后删掉整个 fasl 缓存**冷构建**重跑，三十七个系统 5758 个
check、`Fail: 0`。八条各补了回归用例，其中 `does-not-let-internal-dispatch-replace-the-
disposed-tuple` 是补上上游原本就有、本移植漏掉的那条。

### session/session-projection

**侦察先数调用者，再决定做多少。** 上游 714 行加 24 行纯类型，先把 `types.ts` 摘出去
（声明合并表，零运行期），再把 `index.ts` 的十个导出逐个看一遍调用面，确认没有一件是
「为将来准备」的：`cachedSnapshot`、`restoreFloor`、`viewCheckpoint`、`restore`、`hydrate`
五件都只有 `session-projection-cache` 与持久化那两个包会用，而它们是本包存在的理由而不是
它的下游，所以一件不落。`invariant.ts` 上游本就没有，所以这一批是唯一一批没有「伴生件
留在上游」这个尾巴的。

**落地时四处是编译期或测试期当场暴露的**，都不是设计问题：

1. **`(projection-definition-key registration)` 少了一层 `registration-definition`。**
   SBCL 由 `defstruct` 访问器的参数类型反推出那个变量是 `projection-definition`，于是报
   「Derived type of REGISTRATION is (VALUES PROJECTION-DEFINITION) conflicting with its
   asserted type」，**并且整个编译单元就此 abort**（报的是 `caught 1 fatal ERROR condition`，
   而且 `compile-file` 连那条错误正文都没打印，只有一个 `failure-p` 为真的返回值和一句
   「compilation unit aborted」）。是 `uiop:compile-file*` 的三个返回值把范围缩到这一个
   函数，再靠警告里那句类型推断定位的。**教训**：`compile-file` 返回 NIL 时不要去找
   「哪条错误没打印」，直接看警告里有没有类型冲突——SBCL 的推导把错误写在警告里，正文
   反而是空的。
2. **测试脚手架的 `in-plugin` 写成 `(funcall inner)`**，`thunk` 从头到尾没被调用，于是
   HMR-safety 那条用例的两处断言都拿到 NIL。`THUNK is defined but never used` 这条
   style warning 就是它。
3. **穷举那条用例的内层循环上界写成了 `(length state-sequence)`**（= 4），而它该是
   `stateCount`（= 状态数，1 到 4）。上游写的是 `stateCount`。状态数小于 4 的那些语料
   立刻以 `Invalid index 1 for (SIMPLE-VECTOR 1)` 暴露：`view-sequence` 只有
   `stateCount` 长。
4. **`package.lisp` 忘了 `:import-from #:dsh.core.session`**，七个日志读者被当成
   本包的内部符号，编译期一串「undefined function」而不是报错。

前两处是测试的错，第三处是照抄时的错，第四处是包定义的错；源码本身除了第 1 处之外
一处未改。**第 1 处值得单独记一笔**：它是这个仓库里第一次由 SBCL 的类型推断当场抓出的
真缺陷，而报错形式（警告里带推断、正文缺失）会让人以为「编译通过了」。

改完：源码 806 行、测试 929 行、29 个用例 / 85 个 check。28 条与上游一一对应
（上游 82 条断言，本移植 82 个 check），另补一条钉 `keys` 过滤器的「没给」与「空表」，
带 3 个 check。`session/session-projection` 单独冷编译过（零 warning、零 note、零
「未定义函数」），随后删掉整个 fasl 缓存**冷构建**重跑，三十八个系统 5843 个 check、
`Fail: 0`、`Skip: 0`。

### core/system-prompt

**先数调用者。** 上游 638 行加 60 行伴生件；三个 spec 是 79 条用例（含 `it.each` 展开）。
伴生件按第六节那条记档不移植，它检查的四类事实里只有一类会造成静默错误，改在渲染处拒绝。
`dsh-llm` 上游是 peer，但只被 `import type` 引用，所以本移植的系统不依赖它——这一点是在读
`src/index.ts` 的 import 清单时确认的，不是猜的。

**这一批六处是编译期或测试期当场暴露的**：

1. **`toolOrder` 的 schema 默认值陷阱，两处。** 先是裸的 `(schema-array (schema-string))`：
   省略该键时 schema 把它解析成**它自己的空数组**，于是「省略」与「写明空表」不可分，
   每一条用默认配置的用例都在构造期抛「必须含 rest 条目」。加 `(schema-default … nil)` 更糟：
   schemastery 的默认值是**替换给缺失值、再拿去做解析**的，于是 `default(t)` 会把写明的
   false 一并换成 T（三个用例的 `includeHarnessIdentity: false` 全失效），而
   `default(array, nil)` 又把 NIL 解析成空数组。**根因是同一句话**：本移植的 false 是 NIL，
   而 NIL 正是 schema 用来表示「缺失」的东西。修法因此不是调默认值，而是两个开关不声明默认
   值、由构造函数按「键是否写明」读（`getf` 带默认值就是 `??`），`toolOrder` 用
   `union(array, const nil)` 包一层——union 不声明默认值，省略的键因此保持 NIL 并被丢掉。
   两处都记进了第六节。
2. **三处 `dolist`／`member` 用在向量上。** SBCL 的类型推断报
   「Derived type of TOOL-ORDER is (VALUES VECTOR) conflicting with its asserted type LIST」
   并让整个编译单元 abort——与上一批那处同一个报错形式（正文不打印，只有 `failure-p` 为真）。
   三处都是「上游的数组在这里是向量」的直接后果：`member` 换成 `find`、两处 `dolist` 换成
   `loop … across`、一处先把可能为向量的 `knownNames` `coerce` 成 list。
3. **测试助手 `variable-value` 拿字符串去 `getf` 一张关键字键的 plist。** `getf` 用 `eq` 比键，
   于是两个断言读到 NIL。助手改成先 intern 名字——这正是本移植给消费者的约定（写
   `(getf variables :model)`）。
4. **`setf getf` 把新键放到表头**，于是「注册顺序」的断言拿到逆序。修法是本移植自己按顺序
   追加（`%set-variable`），因为诊断里那句「registered variables: a, b」是给用户看的。
5. **`(let ((dispose (f (lambda () (funcall dispose))))) …)` 在 CL 里不是 JS 的
   `const dispose = f(() => dispose())`**：`let` 的初值在绑定建立**之前**求值，所以 lambda
   里那个 `dispose` 是另一个（未定义的）引用，SBCL 的 `DISPOSE is defined but never used`
   就是它。改成先绑定后 `setf`。
6. **插件的构造期错误不抛出，只记在 fiber 上**（`fiber-state` 变 `:failed`、条件存进
   `fiber-error`）。所以四条「装载时拒绝」的用例不能靠 `context-plugin` 观察，测试里加了
   一个 `load-plugin` 助手把 fiber 记下的条件重新抛出——这也是 `cordis-include` 与
   `spill-local` 的测试已经在用的观察方式。

另有两处小的：`defconstant` 不能持字符串（第六节记着的那条，写第一版时就避开了，三个字符串
常量都用 `defparameter`）；`(&optional context)` 加 `(or context '())` 会让 SBCL 报
「deleting unreachable code」，改成给 lambda list 一个默认值就没有这条 note。

改完：源码 839 行、测试 1313 行、73 个用例 / 161 个 check。上游 79 条用例里，6 条参数化的
（4 组 complete×dynamic、2 组畸形引用）在本移植里是两条用例内部的 `dolist`，其余逐条对应；
断言 149 条对 161 个 check，多出来的 12 个是那两条参数化用例展开后每条各多几个。
`core/system-prompt` 单独冷编译过（零 warning、零 note、零「未定义函数」），随后删掉整个
fasl 缓存**冷构建**重跑，三十九个系统 6004 个 check、`Fail: 0`、`Skip: 0`。

### session/session-format

**先数调用者，再决定做多少。** 上游 945 行分七个运行期文件加一个纯类型文件，四个 spec 共
24 条用例（含一处 `it.each`）。`index.ts` 九行是七处 `export *`，CL 的一个 export 清单就是
它，所以没有 `index.lisp`。`cordis` 上游是 peer 而七个源文件一次都没 import，所以系统不依赖
它；`dsh.util.json` 是为空对象与对象判定新加的，两处都记进了第六节。形状那一层的判断（哪些
接口在这里必须成为真实的值、哪些是 plist、哪两组纯类型没有对应物）写在 `types.lisp` 的文件头，
第六节摘了一条。

**这一批三处是测试当场逼出来的**：

1. **`%PLAN` 答的是向量，而两个调用方 `dolist` 它。** 上游 `this.migrations.slice(from)`
   是数组，本移植的链把迁移存成向量，于是 `(subseq …)` 也是向量，`dolist` 一碰就
   `TYPE-ERROR expected-type: LIST datum: #(…)`——**28 条断言因此一起红**，因为几乎每条链
   用例都要先编译一次流水线。这正是第六节那条「`dolist`／`member` 用在向量上」的第五例；
   修法是 `%plan` 把切片 `coerce` 成 list，并在 docstring 里写明它为什么是 list 而不是向量。
2. **`(apply #'create-session-format-catalog … :codecs codecs)` 把列表摊成了额外实参。**
   `apply` 展开的是**最后一个**实参，所以 `:codecs` 只拿到第一个 codec，其余成了没有关键字的
   实参。改成 `(apply #'f (list … :codecs codecs))`。
3. **测试里造环的写法不成立。** `(setf (getf cyclic :self) cyclic)` 在 `:SELF` **缺席**时是
   「往表头插一个新 cons、其值是旧的那张表」，于是得到的是一个菱形而不是环，`snapshot-json-value`
   正确地接受了它（`session-format` 的 `cyclic-plist` 写对了，`session-persistence` 那份写错了，
   所以只有后者的那条用例红）。改成先把 `:SELF` 写明为 NIL 再填，就是真的环。第六节
   「`setf getf` 把新键放到表头」那条因此又多了一个后果值得记。

另有两处是照着上游抄的时候要多想一步的：`deep-freeze` 在本移植里是恒等函数，所以上游那些
「冻结了吗」的断言只能改断言别的（detach 与「就地」这两半仍然钉着）；`-0` 这个拒绝理由在
CL 里不存在，两个 spec 里各出现一次，都按「不可能发生」记档而不是丢掉。

改完：源码 1327 行、测试 864 行、24 个用例 / 123 个 check。上游四个 spec 的 24 条用例一一
对应（22 个 `it` 加 2 个 `it.each`，两处参数化的值在本移植里各是一条用例内部的 `dolist`），
源码里 94 处 `expect`（两处 `it.each` 展开后是 102 条断言）对 123 个 check，多出来的 21 个
主要来自 `toMatchObject` 那种「部分匹配」在这里拆成逐字段断言，一条变三到四条。
`session/session-format` 单独冷编译过
（零 warning、零 note、零「未定义函数」），随后删掉整个 fasl 缓存**冷构建**重跑，四十一个
系统 6188 个 check、`Fail: 0`、`Skip: 0`。

### session/session-persistence

**这一批的取舍几乎全在「上游是接口还是类」上。** 上游 624 行里 328 行是源码、896 行是给后端
包用的两个契约执行器。五个运行期文件逐个看一遍调用面：`index.ts` 的服务定义与五个 `abstract`
操作是接缝本身，`handle.ts` 的四个字段与四个操作是后端要实现的契约，`errors.ts` 是八个条件加
一段方向感知的拒绝文案，`storage-contract.ts` 是每个后端都必须照做的六件事，`revision.ts`
十八行只有一个恒等转型。`types.ts` 上游没有这个包，`SessionStorageMetadata` 与
`SessionInspection` 这两个「后端产出、消费者读」的形状按 plist 记档，没有访问器——本包既不
造也不读它们，第六节记了这条。两个夹具的处置见第六节。

**一处是设计上要解释清楚的**：`handle.ts` 是纯接口、`index.ts` 的五个操作是 `abstract`，
在 CL 里都落成「基类上无条件 `error` 的方法」，所以后端忘了实现是**调用点**失败而不是编译期。
这不是偷懒：动态类型语言里这是能给的最接近的东西，`credentials` 与 `spill-store` 已经这么做了，
理由也一字不差。

**这一批一处真缺陷在测试里被逼出来，两处是写测试时的错**：

1. **造环的写法**（与 `session-format` 那条同一处，见上）。它是**唯一一处源码没改而用例先红**
   的地方，值得记：`setf getf` 在键缺席时插新 cons，于是「我以为造了环、其实造了菱形」，
   而 `snapshot-json-value` 接受菱形是对的——它按「从根到这里的路径」判环，正是为了让一个
   被两个父节点共享的子结构通过。测试错在假设，不在被测的代码。
2. **`apply` 的最后一个实参**（同上）。
3. **`validateStoredEvents` 的传递用例靠一个 JS getter 注入拒绝**。plist 没有会 signal 的
   访问器，所以注入点挪了一层：用例在 `unwind-protect` 里临时换掉
   `dsh.core.session:adopt-session-event` 的全局函数绑定，让它在同一个遍历的同一个位置抛出
   同一个格式拒绝，跑完恢复。这样那条分支（「已是格式拒绝就不再包成 corruption」）是真的被
   走到，而不是留一句注释说它走不到。这是本仓库第一次在用例里换全局函数绑定，记在这里是因为
   它需要一个理由：上游的 getter 注入是同一件事，只是 JS 允许在对象上做。

改完：源码 820 行、测试 379 行、18 个用例 / 61 个 check。上游 spec 的 18 条用例一一对应
（断言 56 条对 61 个 check，多出来的 5 个是「同一个条件既查消息又查字段」在 CL 里拆成两条，
以及 `it.each` 那类展开）。`session/session-persistence` 单独冷编译过（零 warning、零 note、
零「未定义函数」），随后删掉整个 fasl 缓存**冷构建**重跑，四十一个系统 6188 个 check、
`Fail: 0`、`Skip: 0`。

### core/agent

**先数依赖，再决定这一批装什么。** 上游 1630 行源码加 1602 行测试，六个运行期文件。逐个看
依赖面：`index.ts` 的 peer 里有 `dsh-typert-protocol`，而唯一的用处是构造器里那段
`ctx.inject(['typert'], …)` 加 `types.ts` 的两处声明合并，协议包已记档不移植，所以那段去掉；
`dsh-session` 与 `dsh-util-values` 上游都只是 `import type`，但本移植读事件要调
`EVENT-TYPE`／`EVENT-DATA`，所以 `dsh-session` 进依赖而 `dsh-util-values` 不进；
`dsh-system-prompt` 只被 `AssembleContext` 类型引用，所以它只进测试系统的依赖。这一批因此
是**一个系统、五个依赖**，比前几批都小。

**范围那一处是侦察出来的，不是原计划的。** 第 4 步原本是 `core/tools` 加 `core/agent`，
侦察 `core/tools` 时发现它整包需要 `ptc-runtime`、`sandbox`、`sandbox-policy` 三个未移植包，
而 PTC 是织进 `index.ts` 的（68 处），摘不干净；于是与用户确认后把 tools 闭包留作 4b。
这一段写在 §六，也写在 §一。

**这一批五处是测试当场逼出来的**：

1. **`defservice` 的访问器名与 `defstruct` 的构造器名。** 我把槽写成 `:accessor %factory`，
   却在代码里调 `AGENT-REGISTRY-FACTORY`——一串「undefined function」而不是报错，因为
   `defservice` 展开出的就是 `%FACTORY`（`session-projection` 的 `%registrations` 是同一
   约定）。同一批里 `defstruct` 的四个库内结构体也要显式写 `(:constructor %make-…)`，
   否则默认构造器叫 `MAKE-…` 而代码里调的是 `%MAKE-…`。
2. **序列派发的返回值是 bail 值。** 「延迟 detach」那条用例里第二个 `agent/created` 监听器
   从没跑到：第一个监听器 `(push … order)` 的返回值非 NIL，`context-serial` 就此中断。
   上游写 `void lifecycle.push(...)` 正是为了这件事。修法是用例显式以 NIL 结尾，并把这条
   写进 `AGENT-DISPATCH-SERIAL` 的 docstring 与第六节——它是这个仓库里第一次踩到
   `serial` 的 bail 语义，而 `credentials` 那批用的是 `emit`（返回值被忽略），所以没暴露。
3. **`member` 会搜到值。** 测试里的 `matches`（`toMatchObject` 的对应物）用
   `(member key actual :test #'equal)` 找键，于是找 `:text` 时先撞上 `:type` 的**值**
   `:text`，把 `:TEXT vs "continue"` 拿去比较，断言就红了——而两边的打印一模一样，肉眼看
   不出差别。是往函数里插打印、逐层看递归输出才定位到。改成按 `cddr` 步进只访问键。
   第六节「`setf getf` 把新键放到表头」那条是同一个家族：**plist 的键与值在
   `member`／`getf` 眼里是同一串元素**。
4. **插件的 lambda list 是两个参数。** 上游的 `ctx.plugin(fn)` 里 `fn` 是 `apply` 回调；
   本移植的 `context-plugin` 对函数插件调 `(invoke ctx config)`，所以 `(lambda (inner) …)`
   是「参数个数不对」→ 插件失败 → **而用例反而全绿**：`caller` 与 `factory-calls` 都是
   NIL，几条断言比较 `NIL` 与 `NIL` 全部通过。这是一次**假通过**，改成
   `(lambda (inner &optional config) …)` 之后才真的在测。
5. **日志里的 request header config 必须是 JSON。** 用例把 `model-selection` 结构体当作
   header 的 `:config` 追加，`session-append` 当场拒绝（结构体不是无损 JSON）。根因是
   `ModelSelection` 在本移植里不该是结构体：上游拿一个 `sameRoute` 同时读**选择**与
   **日志里的 config**，而后者在这里是 plist。改成 plist 之后两处同时解决，理由记进第六节。

另有两处是编译期当场抓的：`%EMIT-DISPOSED` 少一个右括号（`end of file`，与上一批
`chain.lisp` 那次同形）；同一个函数的 `REGISTRY` 参数没人用（style warning），
去掉参数而不是加 `ignore`。

改完：源码 1350 行、测试 924 行、33 个用例 / 103 个 check。上游四个 spec 共 44 条用例，
可移植的 33 条（`consumed-work` 11、`model-selection` 4、`agent.spec` 13、`agent-initiator`
5）本移植一一对应，不可移植的 11 条与两个整文件（`verify-export-jsdoc.spec.ts` 561 行、
`invariant.spec.ts` 45 行）记在第六节。`core/agent` 单独冷编译过（零 warning、零 note、
零「未定义函数」），随后删掉整个 fasl 缓存**冷构建**重跑，四十二个系统 6291 个 check、
`Fail: 0`、`Skip: 0`。

### ptc-runtime

**范围先按「有没有运行期对应物」划。** 上游 `src` 两个文件 315 行、`tests` 两个 spec 148 行。
`types.ts` 那 162 行里没有**任何运行期常量**：八个声明全是 `interface`／`type` 与一个
`declare const` 品牌，编译后不产生东西，所以只有 `index.ts` 的 153 行落地。这与
`llm/messages` 的 `types.ts`、`session-format` 的 `types.ts` 不同——那两处都有真实的常量要
搬。四个运行期类型（请求、规格、结果、失败）在这里是 plist，形状写在 `PTC-RUNTIME-RESOLVE`
与 `PTC-RUNTIME-RUN` 的 docstring 上，也就是读它们的那两个方法旁边。

**依赖面是一处刻意的取舍。** `types.ts` 里唯一的外部名字 `SandboxMode` 是三个关键字的类型
别名，本移植把它写在 `PTC-RUNTIME-SANDBOX-MODE` 的 docstring 里而不 import。若 import，
`sandbox-policy` 就成了依赖，而那个包要 `core/agent`、`core/session`、`session-projection`、
`core/system-prompt` 四个系统——**一个纯类型引用会把 153 行的接缝拖成六个包的闭包**。源码
系统的依赖因此只有 `cordis` 与 `cl-ppcre` 两个。

**服务名必须钉在基类的 `:before` 上，这是 CLOS 方法序逼出来的。** 上游的基类构造器把
`'ptcRuntime'` 写死，子类无论叫什么名字都注册在那个键下；`DEFSERVICE` 的默认行为是按类名
注册，于是子类会只以 `MY-RUNTIME` 可达，而读 `+PTC-RUNTIME-SERVICE-NAME+` 的消费方一个
提供者都找不到。钉名不能写在子类的 `:after` 里：CLOS 的 `:after` 最具体优先，所以 `SERVICE`
自己那个负责注册的 `:after` 会先跑，写在子类里已经太晚。写在**基类**的
`initialize-instance :before` 上才管用——`:before` 跑在每一个 `:after` 之前，而且在那里设的
槽不会被同一个 `INITIALIZE-INSTANCE` 后面的 initform 覆盖。`NAME` 从关键字参数里读而不是从
槽里读，因为 `:before` 跑在槽 initargs 落盘之前，槽那时还没绑。这一段写进了那个方法的
docstring，因为它看起来「应该」写在子类里。

**一处偏离是正则引擎的差异，不是选择。** `DUNDER_MEMBER` 上游是 `/^__.+__$/`。ECMAScript
里 `$` 不带 `m` 只匹配输入的最末尾，而 PCRE 的 `$` 还匹配末尾换行之前，于是 `__x__` 后跟
一个换行的名字上游接受、这里会拒。用 `\z`（PCRE 的「最末尾」）两边就一致；`.` 在两个引擎
里都不匹配换行，所以只有锚点这一处要改。

**四张表是「字符串列表加一个谓词」。** `ReadonlySet<string>` 在这里是列表加一个 `STRING=`
的成员谓词，因为 `member` 的默认测试对表里每一个名字都答 NIL——两个相等的字符串永不 `EQL`。
四张表都用 `defparameter` 而不是 `defconstant`，理由与 `util/values` 的列表常量同一个：SBCL
重载 fasl 时按 `EQL` 比较常量，而读器造出的 cons 每次都是新的。

**计数。** 源码 392 行、测试 267 行、9 个用例 / 44 个 check。上游两个 spec 共 9 条用例
（`reserved.spec.ts` 4 条、`service.spec.ts` 5 条），本移植一一对应；上游不发提供者，所以
契约用「最小的具体子类」`stub-runtime` 来跑，它同时是「一个后端最少欠什么」的示范。单独冷
编译零 warning、零 note、零「未定义函数」。

### sandbox-policy

**这一包要的前置最多，而它本身只有 281 行。** 上游 `src` 三个文件 281 行、`tests` 两个 spec
304 行。`invariant.ts` 的 43 行与它的 53 行 spec 不移植：它要 `dsh-invariants` 的注册面，
与 `settings`、`credentials`、`fs`、`session`、`system-prompt`、`agent` 那几处同类；它检查的
东西里唯一会造成静默错误的那条（配置里的模式不在封闭词汇表内）改在装配处拒绝，即
`validate-config`。落地这一包时 `core/agent`、`core/system-prompt`、`session-projection` 都
已在，所以它是这一层里少见的「前置全齐」的一批。

**活 agent 是运行期依赖，不是类型依赖。** 上游 import `dsh-agent` 只为两处
`declare module` 增强，读 `agent.session` 是属性读；本移植的 `assemble-context-for` 把活
agent 放进 context，所以 `DSH.CORE.AGENT` 是真依赖。这一条与 `system-prompt` 那批的处理相反
（那里 `dsh-llm` 只进测试系统），区别是那边真的只有类型引用，这边要顺着 agent 读会话。

**请求期贡献是可选注入，这正是「没有提示词注册表也能挂载」的来源。** 上游
`ctx.inject(['systemPrompt'], …)` 在那个服务出现时跑回调、并在提供者更换时重跑；
`CORDIS:CONTEXT-INJECT` 是同一个构造，所以策略服务在没有任何提示词注册表时也能工作——本包
所有非提示词的用例都靠这一点，不必为此造一个假的注册表。

**根只查绝对拼法，不查宿主身份。** `isAbsolute` 换成
`DSH.UTIL.HOME-PATHS:ABSOLUTE-PATH-P`，即「有没有前导分隔符」而已。带 `..` 或 symlink 的根
原样保留，这正是要点：解析文件系统身份是执行后端在自己宿主上的事，这个所有者不该改写它
拿到的东西。同一处还有两个 Node 内建的对应物：`process.cwd()` 是 UIOP 的工作目录去掉尾
分隔符（`BOOT.APP-BOOT` 与 `CORDIS-LOADER` 也这么裁），`JSON.stringify` 是本仓的
`JSON-STRINGIFY`。

**不可达的模式分支是可达的，且保留。** 上游的 `default` 臂收敛到 `never`，只是一个静态
穷尽性守卫（带 v8 ignore）。这里没有类型层挡住调用方把词汇表外的模式交给 `RESOLVE`，所以
那一臂保留并 signal，而不是删掉。

**计数。** 源码 390 行、测试 478 行、17 个用例 / 43 个 check。上游 `policy.spec.ts` 是 15 条
`it` 加 1 条 `it.each`（三个模式），本移植把那条 `it.each` 合成一条走词汇表的用例，所以是
16 条对应 + **1 条本移植自己加的**：`preserves-symlink-sensitive-session-cwd-for-its-enforcing-provider`
钉「会话记下的 cwd 原样传递」，含一条「经 symlink 再 `..`」的拼法——上游那条
`resolves each session mode and cwd together` 用的是普通路径，没有钉住词法拼法必须保留。

**一处缺陷是收尾漏掉的。** 那个套件的 `make-scratch-dir` 造出 `/tmp/dsh-policy-<pid>-<n>/`
之后没有任何人删，每跑一次留一个（实测 `/tmp` 里积了两个）。本批落地 `sandbox/sandbox` 时
写的是「记下来、`run-tests` 里删」的写法，于是回头把 `*scratch-roots*` 加
`remove-scratch-roots` 补进 `sandbox-policy`，并给 `make-scratch-dir` 的 docstring 补上那句
关键说明：名字末尾的分隔符使它成为目录形 pathname，这正是
`(merge-pathnames "probe" directory)` 把探针放进目录**里面**而不是旁边的唯一原因——同批
`sandbox/sandbox` 的测试夹具在这一点上栽过（见下节）。修完单独冷编译重跑，43 个 check 全
过、零 warning、零 note，跑完 `/tmp` 里一个残留都没有。

单独冷编译零 warning、零 note、零「未定义函数」。

### sandbox

**范围。** 上游 `src` 四个运行期文件 522 行（`index.ts` 181、`escalation.ts` 186、
`diagnostics.ts` 100、`roots.ts` 55）、`tests` 四个 spec 348 行，全部落地。`package.json` 的
四个依赖里，`cordis`、`dsh-llm`（`HarnessError`）、`dsh-util-values`（`assertNever`）进源码
依赖，`dsh-session` 只被 `SessionId` 类型引用，所以不进。四个源文件各有一段「与上游的差异」
写在文件头，共 27 条，逐条理由在第六节。

**三处缺陷是测试当场逼出来的，都不在编译期。**

1. **`+WIDER-MODES+` 的形状错了一层。** 原写成 `'((:read-only #(:workspace-write
   :danger-full-access)) …)`，于是 `(cdr (assoc :read-only +wider-modes+))` 拿到的是「含一个
   向量的**列表**」而不是那个向量，`find` 永远答 NIL，五条 escalation 用例一律误报
   `not strictly wider than this call's current "read-only" mode`。改成点对
   `(:read-only . #(…))` 之后全绿。**alist 的点对与两元素列表在这里是两种东西**，而 `assoc`
   对两者都答，所以错的那版看起来完全正常。
2. **`%FATAL-LINE` 对没给 `:informational-lines` 的规则用 `across`。** 上游是
   `rule.informationalLines ?? []`，本移植漏了那个 `??`，于是 `across NIL` 抛
   `TYPE-ERROR expected-type: VECTOR datum: NIL`——而这一条恰好只在「无出口码闸门的规则」
   用例上炸，即上游那个 `{ fatalSignatures: ['runner failed'] }`。改成
   `(or (getf rule :informational-lines) #())`。
3. **测试夹具的 `make-scratch-dir` 从来没真的建出目录。** `(merge-pathnames "probe" dir)`
   里 `dir` 是一个**文件形** pathname（`#P"/tmp/dsh-sandbox-1-1"`），而 `merge-pathnames`
   只从 defaults 取**目录部分**，于是 `probe` 被拼到了 `/tmp/` 上，
   `ensure-directories-exist` 建的是 `/tmp/probe`，那个 scratch 路径始终不存在。夹具随后把
   这个不存在的 pathname 交给 `canonical-path`，`truename` 抛 `FILE-ERROR` 被
   `handler-case` 吞掉、原样返回 pathname，调用方再 `(length resolved)` 才炸成
   `TYPE-ERROR expected-type: SEQUENCE datum: #P"…"`——**报错的地方离根因两步远**，中途还被
   那个「解析失败就原样返回」的保守分支盖了一层。改成 `uiop:ensure-directory-pathname` 把
   路径变成目录形再建。这一条与被测代码无关，但它一度让人以为 `canonical-path` 有缺陷。

**三处测试移植判断**，都在第六节另记：symlink 那条在 Linux 上照跑（`sb-posix:symlink` 在
`util/atomic-write` 已有先例）；TMPDIR 那条用 `uiop:temporary-directory` 而不读 `$TMPDIR`，
因为上游的 `os.tmpdir()` 也是平台报告而不是环境变量；`is-runner-spawn-failure` 的「cwd
不可用」那一族只保留 POSIX 的 `access` 探测，上游在 win32 上的另一套记档不移植。

**计数。** 源码 809 行、测试 586 行、30 个用例 / 100 个 check。上游四个 spec 共 30 条用例
（`vocabulary` 3、`escalation` 11 加 1 条 `it.each`、`roots` 4、`diagnostics` 7 加 4 条
`it.each`），一一对应：三处 `it.each` 各合成一条走词汇表或循环的用例。单独冷编译零
warning、零 note、零「未定义函数」。

### user-approval

**范围。** 上游 `src` 三个文件 506 行（`index.ts` 303、`invariant.ts` 112、`types.ts` 91）、
`tests` 两个 spec 626 行。只有 `index.ts` 落地，`types.ts` 是纯类型层、`invariant.ts` 与
`invariant.spec.ts` 要 `dsh-invariants` 的注册面，两处理由都在第六节。源文件头部列了九处
「与上游的差异」，逐条理由也在第六节。

**这一包的前置是 4c 里唯一全齐的。** 它要 `core/session`（审计对落盘与 `hasOpenTurn`）、
`core/agent`（请求里那个活 agent 与 `agent-inject`）、`core/scope`（把派发挂到请求者的
carrier 上）、`core/system-prompt`（策略文本那一段）、`llm/llm`（策略切换时注入的用户消息）、
`util/timeout`（请求 signal）、`util/crypto`（请求 id）与 `schemastery`（配置校验），八个全在。
4b 那三包每一个都还在等别的包，所以这一包是 4c 的开路。

**审批面是「会话策略先于任何应答者」。** `request` 的顺序是：开着的轮的前置检查 → 生成 id →
写 `approval/asked` → `%decide` → 写 `approval/decided` → 答 outcome。`%decide` 里三件事按序
发生：已 abort 的 signal 直接答 `:cancelled`（**不问任何人**）、`:never` 直接答 `:rejected`
（也不问任何人）、其余才走应答者链。**门在链之前**，所以一个在服务之前注册的应答者、或一个用
`:prepend` 插到链头的应答者，都绕不过 `:never`——两条用例专门钉这个顺序。审计对是两半都写的：
`:never` 不咨询任何人，但 `approval/asked` 与 `approval/decided` 照落。

**派发借用请求者自己的 carrier。** `(scope-target ctx agent agent)` 造出挂载点，
`context-waterfall` 在那上面派 `approval/request`。上游的 `ctx.agent` 是属性读，这里 agent 是
显式参数，所以「谁的问题在问谁」在两条路径上都成立，包括同一份 request 对象被复用两次的那条
用例。`carrier-key-of` 与 `cordis::*dispatch-ctx*` 是钉这一点的两个观察口。

**九处差异里只有一处是机制而非形状。** 形状那几处（两个联合是关键字、配置键是关键字、
`types.ts` 不落地、缺席成员是 NIL、可选注入）都是本移植的常规做法；机制那一处是 abort 赛跑
——上游 `await` 应答者阶段并与 signal 赛跑，这里同步完成，所以把「派发后再查一次 signal」当作
那条 race，用例 `an-abort-during-the-question-wins-over-the-answer` 在监听器里 abort 并返回
`:allowed-once`，断言拿到的仍是 `:cancelled` 且 `approval/decided` 只有一条。另有一处
`handler-case` 兜住抛错的应答者，理由见第六节。

**两处观察者抛错的用例靠 `core/session` 的 warning 通道。** `approval/asked` 与
`approval/decided` 的观察者各自抛错，请求都照样返回、审计对照样齐全，warning 由
`core/session` 的 `session/event` 监听器记下。断言只匹配那句
`session/event listener threw: …`，不匹配前缀，因为 CL 的 `princ-to-string` 不带 JS 的
`Error: ` 前缀。这两条测的是「观察者失败不能反过来弄坏一次已提交的裁决」，与
`session` 那批的 `session/event` 契约是同一条。

**坑只有一个，而且是导出面。** `+POLICY-CONTEXT-NAME+` 是本包的私有常量（上游那个名字只在
`index.ts` 内部用），但测试要断言那段提示词的注册名，于是测试包里写了一个**同名但不同包**的
符号，冷编译直接报 `UNBOUND-VARIABLE`，三条用例（context 贡献、最新开关、服务拆卸）一起红。
这与 `sandbox-policy` 的测试是同一条：名字在测试里字面拼写（`"approval:policy"`），不从模块
读，正如上游自己的用例也直接写字符串。改成字面量后 94/94。

**计数。** 源码 383 行、测试 793 行、32 个用例 / 94 个 check。上游 `approval.spec.ts` 两个
`describe` 共 32 条 `it`，一一对应。单独冷编译零 warning、零 note、零「未定义函数」。

**两处记载与实测不符，本批更正。** 第六节原来把 `util/brand` 与
`runtime-diagnostics/invariants` 都算进 4c 的闭包，逐文件核对引用形态后两者都不成立：
`dsh-brand` 在本仓的唯一运行期用法是 `ptc.ts` 的一处恒等转型，`dsh-invariants` 在
`core/tools/src` 里只有那个不移植的 `invariant.ts` 的一行 `import type`。所以 4c 的闭包只有
`core/tools` 加本包，本包已落地。另新增一条偏离：`core/tools/tests/tools.spec.ts` 在
`approvalSetup()` 里 mount 了 `AgentLoop`，但那个 mount 对它所服务的 7 个用例是惰性的，移植
时省略，理由见第六节。

### core/tools 的 schema 层

**范围不是猜的，是逐个 import 核出来的。** 4c 的闭包只有 `core/tools` 一个包，而它上游 14532
行；把十个源文件的 import 形态过一遍，`json-schema.ts` 的依赖是 `HarnessError` 加
`util/values` 的判定，`schema.ts` 的运行期只多一个 `json-schema.ts`，`ts-types.ts` 与
`py-types.ts` 只多一个 `assertSupportedJsonSchema`，而 `index.ts`／`ptc.ts`／`presentation.ts`
三份互相咬合、还要 Cordis 服务。于是按「有没有 Cordis 与运行期状态」切成三小批：schema 层
（本批）、codegen 层、运行期层。`defineTool` 归最后一批的理由更硬：它的返回类型
`ToolDefinition` 是 `index.ts` 的，而 `schema.spec.ts` 里一条都用不到它——本批因此能一次做完
而不用先造一个 `ToolDefinition` 的表示。

**测试当场照出三处，两处是真缺陷。** 一是 **`vectorp` 又是向量**：子集检查里「`type` 是数组」
那条写成 `(vectorp type)`，于是 `("type" "string")` 这种最普通的节点也报
`type arrays are not supported`——`(vectorp "string")` 为真。判据必须与 `util/values`、
`core/session` 用的是同一条「一般向量」。二是 **`find` 找到 NIL 与「没找到」同形**：`type: 'null'`
的 `enum: [null]` 里合法值就是 NIL，`(find nil enum :test #'equal)` 返回 NIL，于是 `const` 被判
成「不在 enum 里」；改用 `position`（0 是下标、非 NIL）。这与 `core/agent` 那批的
`member` 会搜到值、以及第六节「`setf getf` 把新键放到表头」是同一条家族：**plist 的键与值、
以及「缺席」与 NIL，在序列函数眼里是同一串元素。** 三是 **`required` 没接到对象节点上**：作者
侧的 `required: true` 是属性上的标注，编译后要落在**持有它的那个对象节点**的 `required` 里，
第一版只在根参数对象上接了，嵌套对象的 `required` 因此消失——测试比对整份编译结果，一次照出来。

**两处断言是我自己写错。** 一是「稀疏数组」那条：上游的空洞在逐项遍历里被跳过，所以只剩容器
一条诊断；我拿带 `items` 的 schema 去测一个装着函数的向量，先报的是**项**的诊断。换成不含
`items` 的数组 schema 才是同一个形状。二是 `A-STATED-PROPERTY-HOLDING-NULL-IS-STATED` 本身就
是对偏离的记档：上游那条用 `{ x: undefined }`，本移植没有 undefined，NIL 是 null 而不是缺席，
所以同一形状在这里是**合规矩的参数**，这条用例反过来钉住了它。

**一处必须记的落地细节是 `{}`。** 空 plist 是 NIL、NIL 是 null，而 null 不是 schema 对象，所以
编译结果里凡是「空的属性表」与「没有标注的 author-only `json` 节点」都必须是 `+EMPTY-OBJECT+`，
否则 `{ type: 'array', items: { type: 'json' } }` 编译出来的结果会被自己的子集检查拒掉（第一次
跑就红在这条上）。

**计数。** 源码 808 行（`json-schema.lisp` 508、`schema.lisp` 255、`package.lisp` 45）、测试 636 行、
30 个用例 / 173 个 check。上游两份 spec 共 35 条 `it`，可移植 28 条（`json-schema.spec.ts` 25 条
里 22 条、`schema.spec.ts` 10 条里 6 条），另补 2 条钉 `validateArgs` 的诊断契约与 `ToolArgsError`
的码与文本。丢掉的 7 条逐条记在第六节与两份测试文件的注释里：跨 realm 一条、自有属性语义一条、
会抛的 getter 一条（`json-schema.spec.ts`），类型层推断四条（`schema.spec.ts`）。新系统单独冷
编译过，零 warning、零 note、零「未定义函数」；随后全量四十七个系统冷构建复跑，6745 个 check、
`Fail: 0`。

### core/tools 的 codegen 层

**开工前先定的是标识符判定，因为那是这一批唯一没有现成答案的地方。** 上游 py-types 问
`\p{XID_Start}`／`\p{XID_Continue}` 与 NFKC 稳定；SBCL 的 `sb-unicode` 四十七个外部符号里没有前
两个属性，`cl-unicode` 里也没有。三条路里选的是**用 SBCL 已有的 Unicode 表推**：general-category
的 Lu/Ll/Lt/Lm/Lo/Nl 作 Start，加 Mn/Mc/Nd/Pc、`Other_ID_*` 与 U+200C/200D 作 Continue，NFKC 交给
`normalize-string`。不引依赖，代价是表的版本跟着 SBCL 走——而这一层正是上游自己 docstring 在讲
的事（它列了四个「属性比 CPython 的表晚到」的码点），所以诚实的移植是写清读的是哪张表。

**测试当场照出一处真缺陷，而且不在这一层里。** py-types 的深链用例把 `jsonSchemaToPy` 喂到 10 万
层，第一次跑就从 `%check-schema-node` 的控制栈上炸下来——4c-2a 记的「一律递归，实测 10 万帧无碍」
是错的（那趟遍历只被 5000 层的用例试过）。上游这份检查本来就是手写显式栈，所以修法是把栈拿回来，
并把路径从「每层拼一个串」改成反序段表，否则 10 万层又是平方次字符拷贝。第二处是 py-types 自己的
渲染 walk：它原来是递归，10 万层的 `oneOf` 链同样炸栈；改成上游那套显式帧机，并把 union 做成惰性
document（CL 没有 V8 的 rope string，`~{~a~^ | ~}` 每层会重新物化整串，那是 Θ(depth²)）。

**两处落地时漏掉的定义。** 一是 `%make-fresh-py-state`——`render-tools-sdk-py` 调它，可它根本
不存在，冒烟只试过 `jsonSchemaToPy` 所以没照到，是 4c-2b 第一次真跑 `render-tools-sdk-py` 才红。
二是 `%collapse-whitespace` 在 `ts-types.lisp` 与 `py-types.lisp` 各定义一次，冷编译报
`redefining`；两处算法相同，把 py 那份改名 `%py-collapse-whitespace`，与文件里 `%py-*` 的惯例一致。

**转义那一处是查出来的既有偏差。** py-types 的 `Literal[...]` 与工具名注释都借 `JSON.stringify`
的转义，而本移植的写出只转 C0：孤立代理原样写出，既不编码也不是上游的行为（上游转义成
`\ud800`）。写一个含 `(code-char #xD800)` 的字符串、把 `char-code` 打出来才看清——终端与日志管道
会把裸代理显示成 U+FFFD，光看输出会以为它已经被替换掉了。顺手更正的小写问题同理：**SBCL 的 `~x`
印大写**（`(format nil "~x" 27)` 是 `"1B"`），而 `JSON.stringify` 的转义是小写，所以 `util/json`
的 C0 转义与 py-types 的 `%describe` 都改成显式小写。

**测试侧自己有五处写错，都是对着上游 spec 逐条核出来的。** 一是 `caps-the-argument-annotation`
的 boxed 用例把 `rooted(180).parameters` 写成了整只 tool（少了链本身与 `required`）；二是
`caps-an-astral-class-name` 拿 `(search "class " text)` 取名字，先撞上 `ToolCallError`，要搜
`"class "` 加 astral 字符；三是 `degrades-a-field-name-that-nfkc-normalizes...` 里
`(string c "eld")` 是两参数的 `string`，得用 `concatenate`；四是 `leans-on-the-json-writer` 的 NUL
用例 `(format nil "a~ca b" ...)` 多了一个 `a`；五是 `places-a-docstring...` 的「签名行以冒号结束」
写成了比较首行与签名行的长度，照上游改成判最后一个字符。

**计数。** codegen 层新增源码 1000 行（`ts-types.lisp` 292、`py-types.lisp` 708）、测试 977 行；
`core/tools` 两批合计 1881 行源码、1642 行测试、93 个用例 / 473 个 check。上游两个 spec 共 64 条
`it`（ts 11、py 53），落地 63 条：ts 的 11 条全可移植；py 的 53 条里丢掉 1 条（按大小写表派类名），
其余 52 条中 3 条按本移植的模型改写并逐条记档。改动过的两个系统都单独冷编译过，零 warning、零
note、零「未定义函数」；随后全量四十七个系统冷构建复跑，7045 个 check、`Fail: 0`。

### core/tools 的运行期层

4c-3 把 `core/tools` 的运行期补齐：`index.ts` 的工具注册表与六段执行管道、`ptc.ts` 的 `run_code`
桥、`testing.ts` 的夹具工厂、以及 `schema.ts` 里随它落地的 `defineTool`，合计上游源码约 2850 行
（1955＋763＋42＋约 90），落成 `src/index.lisp` 2269 行、`src/testing.lisp` 43 行、`schema.lisp`
末尾约 90 行，加上 `package.lisp` 与 `.asd` 的重写。**两个文件合成一个**的理由写在第六节：上游这两个
模块互相 import，串行 ASDF 解不了环，而本仓不用前向声明。

**形状上的三处决定最要紧，因为它们决定了这份代码读起来像不像本仓的其它包。** 一是**工具定义是字符串
键 plist**（`ToolDefinition extends ToolSchema`，两个 SDK 投影读同一份对象），二是**模型可见的 tool
schema 是关键字键 plist**（`core/system-prompt` 与 `core/session` 的 request header 早就这么读），
三是**服务查找改成从根上下文读**（本仓的服务查找沿读取方自己的 fiber 链走，同级插件的服务在自己的
上下文里看不到——实测过；`cordis-timer` 为同一目的也用根上下文）。三条都写进 `index.lisp` 的文件头
与第六节。

**落地时踩到的四处真缺陷，逐条记下来，因为它们都不是「上游如此」而是「本仓如此」。**

- **`info.name` 若是符号，整份结果过不了无损物化。** 第一版按「`Error.name` 就是条件类」把
  `(class-name (class-of c))` 直接放进 `:info`，于是任何 harness 错误的结果在物化边界被拒，最终
  报给模型的是 `tool result must be losslessly JSON-serializable` 而不是真实错误——错误被替换成了
  一个关于错误的错误。修法是 `string-downcase`：符号没有 JSON 拼法，而这份 info 搭在持久结果上。
  这条是「跑起来才发现」的典型：单元层面 `%error-info` 完全正确，缺陷只在与物化边界的组合处出现。
- **`additionalContexts` 用列表会被走查当成对象。** 列表是 cons 链，`%json-walk` 把它当 plist 读，
  键是消息 plist 而不是 JSON 键，于是整份结果被拒（症状同上是「不是无损 JSON」）。上游是数组，本仓的
  数组是 general vector，所以三处合流点都在边界上 coerce。**同一类错误的第二处**：`%merge-contexts`
  的第一版把结果 plist 自己也当成了 contexts 值，于是 `:is-error` 成了「plist」——`malformed
  property list: :IS-ERROR` 就是这么来的。
- **`%layer-guard-reason` 的读取必须是真的 live。** 本仓的 `anonymous-entries-values` 答的是**快照**
  （上游答的是活迭代器），所以「一个 guard 在运行时注册另一个 guard」这条用例第一版过不了：
  快照里没有后来者。改法是每一步都重读最新列表再取下一个未访问位置——`core/system-prompt` 的变量
  循环为同一原因就是这么写的。
- **`(coerce list 'list)` 不是拷贝。** 限制过滤器的值「在注册时编译」这条契约，第一版用 `coerce`
  从调用方的列表取，而 CLHS 允许 coerce 原样返回同一个对象，于是调用方之后 `nconc` 改自己的列表
  就能改到已注册的过滤器。改成 `copy-list`。另有一条同源的：`sdk-schemas` 第一版答向量，而两个 SDK
  renderer 的 lamlist 收的是**列表**（它们自己的用例传的就是列表），组装时直接 `not of type LIST`。

**测试是 7 份 spec 里可移植的 5 份。** 上游这几份合计 6228 行、约 216 个 `it`；落地 133 个用例 /
1532 个 check，落在 `tests/tools.lisp`（74）、`tests/ptc.lisp`（24）、`tests/scoped.lisp`（20）、
`tests/execution-mode.lisp`（9）、`tests/properties.lisp`（6 条性质 × 200 次迭代），共用件加进
`tests/suite.lisp`。丢掉的是三类，每份测试文件的文件头都逐条点过名：**取消赛跑**（约二十条：abort 落在
监听器 promise 未决时看谁赢——没有事件循环，没有事件可描述；两个规范结果另有四条覆盖）、**对象模型
探针**（冻结断言、计数 getter、`Map`／类实例实参、`toString` 会抛的抛出值、`structuredClone` 的嵌套
上限）、**类型层**（`expectTypeOf`／`@ts-expect-error`）。性质测试那一份的生成器与两处改写见第六节。

`tests/suite.lisp` 这一批加的共用件：`mounted` 与 `load-plugin`（挂 system-prompt 与 tool-runtime，
失败经 `fiber-await` 重抛）、`registry-of`、`string-tool`／`raw-tool`／`content-tool` 三种夹具、
`call`／`text-of`／`ran`／`error-info`／`error-code`／`note`／`note-texts`、`agent-key`／`mint-scope`／
`mint-child-scope`／`scope-names`，以及一个 `scripted-runtime`——本仓没有 PTC 后端，`run_code` 的每个
用例都自带一个把 `run` 当函数收的 stand-in，它实现 `language`／`isolation`／`sandbox-mode`／
`timeout`／`resolve`／`run` 六个成员，沙箱相关的用例另外挂 `session-projection` 与 `sandbox-policy`
（一个 enforcing runtime 在程序跑之前要读 standing Session authority）。

### agent-tool-presentation

4d 的第一个系统是 `agent-tool-presentation`（上游 `index.ts` 72 行），CL 侧 `src/index.lisp` 一个
文件加 `package.lisp`。它的四件导出（`name`／`inject`／`Config`／`apply`）收成一个 `DEFPLUGIN`
（理由见第六节），模式词汇表、`presentAs` 入口与两个服务名全部从属主包 import，于是 `src` 里只剩
一条判断：`native` 直接改呈现，`ptc`／`both` 先 `context-inject` 等 `ptc-runtime` 到位。

**两处决定值得记。** 一是**模式词汇表不重声明**：配置 schema 用 `dsh.core.tools` 导出的
`+tool-presentation-modes+`，`presentAs` 也收同一组关键字——「一个 runtime 上合法的模式名在另一个
上也合法」这个承诺，只有共享同一张表才兑现得了。二是**模式必填由 schema 说出来**：上游
`z.union([...]).required()` 在这里是 `(schema-required (schema-union …))`，一个不带模式的 row 在
挂载处（配置校验）就被拒，而不是静默地什么都不做。

**一处与用例写法有关的差异**：上游那条用例直接调 `Config({})` 并 `toThrow`，而本仓的
`schema-validate` **不抛**——它答 `(values NIL issues)`，这正是 Cordis 的配置校验器要的形状，
挂载路径再把它变成一次失败。所以那条用例改成两半：`schema-validate` 的 issues 里点名
`$.mode missing required value`，以及挂一个空配置的 row 确实失败。这是「上游校验器是 zod、本仓是
schemastery」的必然差异，不为它改源码。

**测试是整份 `agent-tool-presentation.spec.ts`（131 行）的 7 条 `it`，一条不落**，落成
`tests/presentation.lisp`。`tests/suite.lisp` 提供宿主夹具（`host` 挂 `system-prompt`、
`tool-runtime` 与可选的 stub runtime，并注册一个 `echo`）、`mount-row`（在一个注入两个服务的 scope
上挂 row，与上游的 `mount` 同形）、`assembly`／`assembly-tool-names`／`section-text`（读投影与段
文本），以及一个只实现 `language`／`isolation`／`resolve`／`run` 四个成员的
`stub-presentation-runtime`——呈现只读 runtime 的 `language`，所以 stand-in 不需要预算或沙箱。

### agent-default-model

4d 的第二个系统是 `agent-default-model`（上游 `index.ts` 109 行），CL 侧 `src/index.lisp` 一个
文件加 `package.lisp`。`export default class … extends Service` 落成 `DEFSERVICE`（`:config` 是
校验器、`:provide` 是服务名），`ctx.inject(['settings'], …)` 落成 `context-inject`。

**三处决定。** 一是**服务名取 `agent-default-model`**：上游 `super(ctx, 'agentDefaultModel')`，
本仓的服务键是符号，按已有约定把驼峰连字符化（`sessionProjections`→`session-projections`、
`sandboxPolicy`→`sandbox-policy` 同例）。二是**selection 用 `core/agent` 的构造器**：
`currentSelection()` 答的是 `make-model-selection` 建的那份 plist，正是 loop 拿它与落盘 request
header 比对时的形状，所以不在本包另发明一个值类型。三是**settings 段装在注入 fiber 上、而
`owner` 是消费者自己**：注册属于注入 fiber，「provider 脱落就回落组合入口」的判定却要跟着消费者，
两者不同正是 `install-section` 的 `:owner` 存在的理由（`llm-deepseek` 是同一处用法）。

**一处机会式读取的替代**：上游 `this.ctx.get('settings')?.replace(…)` 的 `?.`，本仓用反射存储读
（`reflect-get`）——它答 NIL 而不 signal，正是 `?.` 的语义；若用沿 fiber 链走的 `context-get`，
查不到的名字会 signal，与「没有 provider 就跳过写入、入口照旧」的契约不符。

**测试是整份 `agent-default-model.spec.ts`（98 行）的 5 条 `it`，一条不落**，落成
`tests/default-model.lisp`。`tests/suite.lisp` 提供一个最小的可写 settings provider
（`memory-settings`，实现 `writable-p`／`load`／`persist` 三个钩子，与 settings 套件自己的
`memory.lisp` 同形）与 `boot`（先把 provider 挂上，再挂服务，这样注入当场解析）。

### agent-loop 5a：投影层

5a 落 `agent-loop` 的投影层：`runtime-context.ts`（159 行）、`inbox.ts`（244 行）、`constants.ts`
（6 行），CL 侧 `src/runtime-context.lisp` 220 行、`src/inbox.lisp` 280 行、`src/constants.lisp`
9 行，加 `src/package.lisp`。三份都没有事件循环要对付——`session-events` 是一份快照、
`session-append` 是同步提交、收件箱的每次变更都是一条 `spliced` 事件——所以这一批的难处不在异步，
而在把两边的值模型对齐。

**三处决定最要紧，因为它们决定了这份代码读起来像不像本仓的其它包。** 一是**状态里的两个列表是
向量**（`UserMessage[]` 是 JSON 数组，而列表会被无损走查当成对象读，整份状态过不了自己的 schema），
二是**`agent/inbox/spliced` 的 `:target` 是关键字**（封闭联合标签一律关键字，线上仍是
`"next-turn"`），三是**`hasPending`／`claim` 在本包声明**（`dsh.core.agent` 的 inbox 契约只带了六个
方法，驱动要用的这两个没有）。三条都写进 `inbox.lisp` 的文件头与第六节。

**落地时踩到一处真缺陷：`message-source-kind` 收的是 SOURCE，不是 message。** `%owned-p` 的第一版
写成 `(message-source-kind message)`，于是它读的是 `(getf message :kind)`——恒为 NIL，
`%owned-p` 恒为假，恢复扫描一个 owned 消息都找不到，`project` 于是每次都答一个候选而不是「没有
变化」。**症状有欺骗性**：投影一声不响，只是永远「有更新」，而失败信息只说某个值不满足 `NULL`。修法
是先 `(message-source message)` 再问 kind 与 plugin。**它代表一类错误**：本仓的读取器有的是「读一个
对象」（`message-content`），有的是「读一个对象的成员」（`content-block-text`、`message-source-*`），
拼错了不报错，只静默答 NIL。这条是「跑起来才发现」的典型。

**测试是整份 `runtime-context.spec.ts`（45 行）与 `inbox.spec.ts`（278 行），各 1 条与 7 条 `it`，
一条不落。** 落成 `tests/runtime-context.lisp` 与 `tests/inbox.lisp`，共用件在 `tests/suite.lisp`：
`same`（`EQUAL` 不逐元素比 general vector，与 session-projection 的同名助手同形）、
`signals-p`／`signalled-with`／`signalled-condition`、`store-ctx`／`with-projections`／`full-ctx`／
`store-of`／`projections-of`／`create-session`——`store-ctx` 与 `with-projections` 特意分开，因为有一条
用例要先灌日志、后挂注册表，才让「重建」而不是「追加」去读日志——`user-text`／`stub-agent`（`agent`
是抽象基类，`inbox`／`ctx` 两个槽要补 `:initform`）、`inbox-agent`／`reconstruct-persisted-inbox`，
以及 `watch`（答一个读取闭包；在订阅时就把列表交出去，交出去的是那个还没被 push 过的空表）。

### agent-loop 5b：流层

5b 落 `assistant-stream.ts`（140 行）的 `AssistantStreamAttempt`：一次模型尝试的两份折叠——活的帧
（`agent/assistant-stream`）与持久的紧凑流（结算事件带的 `stream`）——以及两步结算，`settle` 提交
一条持久事件并把它的 seq 记进终帧，`abandon` 在提交不了时关掉活的那一行。CL 侧
`src/assistant-stream.lisp` 157 行，全部坐在 `llm` 的累加器与装配器上。

**三处决定。** 一是**两份折叠由同一次 push 喂**：`accumulator-push` 的时间戳与快照 chunk 同时进
装配器与帧，所以「活的」与「持久的」不可能不一致——这正是上游那份用例第一条断言在钉的东西。二是
**帧是 plist**（见第六节）。三是**`settle` 收 thunk**：上游的 `append` 同步返回 seq，本仓的持久追加
也同步，但那条结算事件（`assistant/message` 还是 `assistant/attempt`）的形状属于驱动，所以本文件
只管「提交了就把 seq 记进终帧」，不负责造事件。

**没有踩到缺陷。** 这一层是薄薄一层委托：四个内部件（accumulator／assembler／index／terminal）都是
现成的，唯一的判断是 `settle` 的失败路径——上游 `try { seq = append() } catch { abandon(); throw }`
在这里是 `handler-case` 加 `error` 重抛，语义一致（先放弃，再把失败交给调用方）。

**测试。** 上游没有 `assistant-stream.spec.ts`：这个类是通过驱动来测的，`loop.spec.ts` 与
`cancel.spec.ts` 断言它发的帧。所以本批落的是**把那套帧协议直接钉住的六条用例**
（`tests/assistant-stream.lisp`，164 行）：一轮稠密尝试的修订号与索引都连续、终帧索引等于 chunk 数、
结算结果带上 eventType 与 seq、持久流展开回来逐 chunk 相同；持久提交被拒时先放弃再把错误交出去；
`abandon` 自己就是终结；四个装配器访问器直答装配器的答案；一次没有 block-end 的中断保留部分块的
可见前缀；没有 finish 的流读作 stop。驱动自己的那些用例随 5d 落地。

### agent-loop 5c：调度层

5c 落 `tool-calls.ts`（290 行）的 `executeToolCalls`：一步助手回复里的工具调用按活的并发模式分组，
结果与结果自带的 context 都按模型序提交，取消为跳过的调用补上合成结果，内部失败只留下已记录的
`tool/call` 而不造假结果。CL 侧 `src/tool-calls.lisp` 264 行。

**一处决定决定了这份代码的形状：并发池变成一条车道**（理由与逐条影响见第六节）。真正要保住的是
三样：**有序**（`tool/call` 追加 → prepare → dispatch → 提交，全按模型序）、**障**（后来者被重新
分类成独占就结束本组、余下留给下一组），以及**取消的两种形态**（组开始前就已 aborted → 每个调用
都拿合成结果；组中途 aborted → 已启动的提交、余下的拿合成结果）。所以代码保留了上游的
`slots`／`commitReady`／`startCall` 三分与那条 `committed ≠ started` 的不变式，只是「填一个」之后
立刻跟一次提交——车道里没有第二个可填。`Promise.race`、`inFlight`、`schedulerFailure` 的书签没有
东西可做，去掉。

**落地时踩到一处与用例写法有关的（不是源码缺陷）**：上游用 `defineTool` 的回调闭包记录工具被谁
调用；本移植的测试夹具第一版把「记录用的列表」当参数传进夹具构造函数，于是夹具里的 `push` 改的是
**它自己的形参**，调用方看到的永远是空表——Common Lisp 传的是值，不是引用。改成传一个 cons
（`make-journal`）由两边共享。**它代表一类会静默骗过测试的错误**：断言「调用顺序」的用例会红，而
断言「结果正确」的用例会绿（因为工具体确实跑了、值也对）。

还有一处是被编译器逼出来的：`(or (getf result :additional-contexts) '())` 在 SBCL 里报一条
`deleting unreachable code`，而本仓的标准是零 note；`getf` 本来就答 NIL、`coerce` 也收 NIL，所以
那个空表分支直接去掉，note 随之消失。

**测试。** `tool-calls.spec.ts`（780 行）整份经驱动测（`ctx.agentLoop.create`／`agent.followup`／
`waitForIdle`），所以它随 5d／5e 落地；本批落的是**直接调用调度器的 7 条**
（`tests/tool-calls.lisp`，218 行）：并行组里夹一个独占调用成三组、结果按模型序、组开始前已 aborted
时每个调用都有合成的 call/result 对、组中途取消时已启动的提交而余下的合成、已启动调用的 context 被
收下、结果 context 按模型序、以及 pre-execute 的拒绝与抛错有序且不派发。丢掉的是**池形**的三条
（上限、`1` 即串行、按 cap 补位）与**失败静默**那条——后者注入的是调度器内部的不变式违规（直接改写
`scheduler.prepare`／`dispatch`），而本仓的 `tool-runtime-scheduler` 每次调用现造一份，没有可改写的
对象，经由公开契约也造不出这种失败。

## 八、测试文件对应

### Cordis（132 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/utils.lisp` | 10 | `disposable-list`、`split-lines`、`hyphenate`、`bailed-p` |
| `tests/context.lisp` | 13 | context 继承、隔离域、属性读写、打印、继承槽表、改挂父 |
| `tests/reflect.lisp` | 17 | 服务解析、可用性谓词与读取方 ctx、accessor、mixin、条件 code |
| `tests/fiber.lisp` | 12 | 生命周期迁移、配置校验、错误传播、根/插件 fiber 类型 |
| `tests/effect.lisp` | 10 | effect 注册、逆序释放、嵌套归属 |
| `tests/events.lisp` | 20 | 五种派发模式、监听器、内建钩子 |
| `tests/registry.lisp` | 16 | 插件形态、注入、配置校验、形态分派 |
| `tests/service.lisp` | 14 | 服务基类、配置合并、拦截、槽名与框架槽的区分 |
| `tests/config.lisp` | 3 | 挂 schemastery 作 config 校验器的端到端接缝 |
| `tests/logger.lisp` | 16 | 消息缓冲、exporter、格式化 |
| `tests/suite.lisp` | 1 | 端到端服务生命周期 |

`tests/package.lisp` 只有包定义。

### Schemastery（42 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/types.lisp` | 25 | 17 个类型的接受与产出、报错路径、可空输入的默认值回退 |
| `tests/structure.lisp` | 17 | 推断、扩展、issue 形状、类型字符串、构建器语义、simplify、i18n、to-json |

### Cosmokit（25 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/misc.lisp` | 6 | 可空性、对象形状、plist 访问、`filter-keys`、`value-map`、`pick` |
| `tests/types.lisp` | 7 | `clone`、`deep-equal`、hex 与 base64 编解码 |
| `tests/time.lisp` | 12 | 六个单位常量、`now-milliseconds` 是合理的纪元读数且单调、`to-digits` 左补零且更宽的值原样返回、时长渲染三条（不足一秒保留毫秒、按最大单位取整、负号保留）、两个阈值各两侧、半数进位按 JavaScript 而非 CL 的 ROUND、模板四条（无字段原样、`SSS` 补三位、本地时区解码、逐字段单次替换） |

### Cordis-loader（49 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/expr.lisp` | 6 | 别名与作用域、`expr-p` 形状、求值、递归插值 |
| `tests/entries.lisp` | 21 | 条目建立与更新、选项排序、禁用（含经 group 的祖先上溯）、组与子树、组配置协调、`loader` 通知、持久化次数 |
| `tests/isolate.lisp` | 10 | 本条目 realm、标签共享、条目间隔离、组作用域、实现随作用域迁移、迁移后依赖方唤醒、realm 释放 |
| `tests/loader.lisp` | 12 | 服务注册与 `locate`、按名与按 builtin 解析、失败带出条目 id 链、条目 inject、自 dispose 关条目、插值与组条目表的字面性、运行时改配置写回、`:await` 拦截、生命周期日志 |

测试用一个自己实现 `entry-tree-import` / `entry-tree-persist` 的树，因此不必依赖
loader 本身；它把未注册的名字解析成一个记录用函数，把已注册的名字交给真插件，
后一条是让 `group` 插件能在测试里真正加载的关键。isolate 的测试另需声明 `inject`
的 consumer，因为**插件下的 `context-get` 只沿 fiber store 上溯**，而 fiber store
由 inject 集填充；root 上才直接查 reflect store。

loader 的测试不再用那棵树，而是直接建真 loader（写回次数靠一个只重定义
`entry-tree-persist` 的子类观察），因为这一批要钉的正是条目与插件之间的互动：
注入合并、自 dispose、改配置写回、生命周期日志。

### Cordis-include（16 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/patches.lisp` | 5 | 字段覆盖、两种 insert、后一条 patch 命中前一条插入的行、匹配不上时的四种报告、入参不被改动 |
| `tests/include.lisp` | 11 | 挂载文件、缺文件时写 `:initial`、缺文件且无 `:initial`、顶层形状、扩展名、写回文件、只读文件被标记且拒绝写回、`refresh`、坏文件保留运行中的树、嵌套 include 的相对路径、行内表达式保持字面 |

文件类用例在 `/tmp` 下建一个临时目录，`run-tests` 结束时删掉。只读那条改权限位，
用 `unwind-protect` 还原。

### Cordis-timer（13 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/timer.lisp` | 13 | 服务注册与六个成员混入、废弃别名、一次性 timeout 自清、随 fiber 取消、interval 随 fiber 停止、阻塞等待与它被 dispose 打断、ticker 逐 tick 阻塞、ticker 随 fiber 停止、throttle 的首调与尾调、`no-trailing`、debounce 只跑一次、throttle 的显式 dispose |

这些用例跑真计时器，所以每条都要等够自己排的延时；延时取 20~50 ms，等待取它的三倍
以上，以免受机器负载影响。

### Cordis-logger-console（14 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/logger-console.lisp` | 14 | 行的形状四条（标签与名字与正文、四种类型的首字母、`%s`/`%d` 占位符、续行缩进）、颜色三条（默认关、开着不改变可见列、右对齐时标签在名字之后）、时间戳两条（按模板渲染、缩进按模板长度而非渲染宽度）、差值两条（第二条的增量、默认关）、截断一条（逐行截断）、注册两条（构造与插件名都挂到日志服务上） |

`suite.lisp` 里三个脚手架：`console-context`（带日志服务的根 context）、
`console-exporter`（在它上面造一个导出器，并把 `:show-time` 缺省成空串，好让断言
与运行时刻无关）、`render`（把导出器写的行从 `*standard-output*` 里接出来）。
另有 `strip-escapes`，把 ANSI 序列去掉，好断言「颜色不改变读者看到的列」。

断言里那一行是带换行结尾的，因为 `console.log` 写的就是这样一行。

### dsh.util.atomic-write（13 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/atomic-write.lisp` | 13 | 替换六条：建文件与父目录并落实两个权限位、无 `dir-mode` 时与 mkdir 默认一致、替换内容并收窄更宽的权限、替换符号链接本身而不写穿、不留临时同级文件、多字节内容不变。锁七条：跑完操作即释放、操作抛错仍释放、锁文件记持有者 pid 且权限私有、父路径非法时报 syscall 错误且不跑操作、持有期间到调用者上限即超时、上限内释放则能拿到、超时方不删持有者的锁 |

文件类用例在 `/tmp` 下建一个临时目录，`run-tests` 结束时递归删掉。锁的争用用例要
真造并发，`a-lock-released-before-the-limit-is-acquired` 用 `sb-thread:make-thread`
在等待期内释放锁，是本仓库唯一引入线程的测试。

注意 `tests/suite.lisp` 里那组脚手架（scratch 目录、递归删除、读文件、读权限位、
符号链接判定、目录列举）是为后续 packages 移植准备的，新包直接复用。

### dsh.util.values（22 用例，78 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/values.lisp` | 22 | 白名单六条：接受的标量、无 JSON 拼法的值（含二进制向量）、无 JSON 拼法的数、嵌套 plist 与向量、非 plist 的列表、非符号非字符串的键。环三条：数组自环、plist 自环、菱形共享可接受。快照五条：数组与 plist 脱离、字符串复制、项序保持、NIL 与拒绝的区分、空向量仍是向量。比较四条：结构比较、**字符串按字符比较**（两个 `copy-seq` 出来的同文本字符串必须相等，见第六节）、写明的 NIL 项算一个键、整数与同值浮点不等。`deep-freeze` 两条：答的就是给它的那个值、以及它并不真的拦住任何东西（docstring 与用例一起把「本移植能声明、不能强制」钉住）。其余三条：`assert-never` 的消息含值含上下文、缺上下文时不带，以及 `json-value` 类型与谓词一致 |

这个包没有临时文件，套件不需要脚手架，`suite.lisp` 里只有套件定义与 `run-tests`。

### dsh.util.crypto（10 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/crypto.lisp` | 10 | base64 六条：RFC 4648 七条标准向量、上游钉过的 `AH+A/w==`、末组补位到四字符、64 个字母表位置各一次、全 256 个字节值、32769 字节跨过上游分块边界。UUID 四条：v4 形状、连续多次互不相同、`uuid` 类型拒错形状、`uuid` 类型收固定标识符 |

与 `util/values` 同，没有临时文件，`suite.lisp` 只有套件定义与 `run-tests`。

### dsh.util.timeout（36 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/signal.lisp` | 9 | 初值未中止、首个原因锁存、监听收到原因、已中止时监听立即回调、退订后不再收到、融合跟随先触发者、融合锁存首个原因、融合收养已中止的源、融合按列表顺序读源 |
| `tests/timeout.lisp` | 27 | 条件侧七条：携带 code 与秒数、只认给定 code、忽略非超时原因、读已信号的条件、符号代号、未中止时答 NIL、外层超时不被误认作内层。夹取六条：补默认、夹提示、留合法提示、夹默认本身、非有限带调用方名字、非正拒绝。deadline 九条：到期带原因、dispose 清计时器且可重复调用、拒绝非有限、上游取消不算超时、取消先触发则分类不变、超时先触发且后到的取消不改分类、已中止的上游、非正时间用上游信号本身、非正且无上游则永不中止。watchdog 五条：只在需求未完成期间武装、pulse 重臂、上游取消保持独立、dispose 清掉未完成的武装、拒绝非法上限与并发需求 |

`suite.lisp` 里有三个脚手架：`wait-until-aborted`（轮询，断言「已经中止」时用）、
`aborted-with`（造一个已中止的信号）、`error-message-of`（取错误消息，断言消息文本时
用）。另有两个造非有限数的：`a-nan` 直接构造位模式，`an-infinity` 用 SBCL 的常量。

### dsh.util.home-paths（11 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/home-paths.lisp` | 11 | 操作系统家目录不带尾分隔符、默认 home 落在它下面、`$DSH_HOME` 覆盖默认、空白覆盖算未设、显式参数优先于变量、`~` 与 `~/x` 展开而 `~user` 不动、相对 home 按 cwd 变绝对、规范化丢掉冗余分量、`dsh-home-path` 拼段、`dsh-cache-path` 的两种入参形态、`dsh-home-display` 只给符号形式 |

这个包不碰文件，套件不需要脚手架。`run-tests` 前后要用 `unwind-protect` 把 `$DSH_HOME`
恢复成原值或默认 home，否则同一进程里后续断言会看到上一条用例设的值。

### dsh.util.launch-environment（12 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/launch-environment.lisp` | 12 | 三层按信任序解析、过滤层不改序、构造复制每一层、空值是存在的值、构造顺序不影响答案、名字精确匹配、SSH 标记只认进程层、缺或空标记都不算、宿主提供时返回该快照、裸 context 退回继承环境、插件 context 在宿主没提供时也退回、插件 context 找得到根上的快照 |

文件里只有一个测试文件加 `suite.lisp`，没有临时文件。最后三条要真的建 context 与插件，
是本仓库第一次用 cordis 的 `context-provide` 与 `defplugin` 直接验一条服务可见性。

### dsh.boot.app-boot（97 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/env.lisp` | 14 | `parse-env` 七条：普通赋值、注释与空行与没有赋值的行都跳过、`export` 必须跟一个空格、引号值留下引号里的内容、未闭合引号回退到行尾、重名保位置取末值、`\r` 一律删除而不当换行。`is-bootstrap-only` 一条：只有继承环境自己那批名字算 bootstrap-only。`load-env` 两条：找到文件就应用、文件缺失时不动环境。`load-layered-env` 四条：project 层设 bootstrap 名被拒、home 层仍可设代理名、快照记下每个值来自哪一层、home 就是调用目录时不重复读 |
| `tests/config.lisp` | 4 | `resolve-config-path` 四条：相对路径按 cwd 解析、绝对路径忽略 cwd、只有 replay 模式换 basename、replay 下一个不带后缀的名字保持不动 |
| `tests/patches.lisp` | 14 | 一个 patch 行列表原样读出、顶层非列表被拒、行不是 patch 行被拒、文件不可解析被拒、写成路径的插入名锚定在自己文件旁、普通插件名不动、插入 group 自己的行也逐个锚定、可选层缺失即无层、可选层存在即读出、调用方点名的 overlay 必须存在、overlay 的读法与可选层相同、没有 root include 的重放被拒、什么都没改的重放报无、必需条目不活跃则拒绝重放 |
| `tests/dump.lisp` | 6 | 没有 layer 时的头部、被 patch 的行写出来源、新增行归属该 layer、没命中的 patch 经 warn sink 报出且带 `[label]`、配置缺失报错、配置非列表报错 |
| `tests/profile.lisp` | 23 | 目录三条：家目录与名字拼成 `<home>/profiles/<name>`、尾分隔符不重复、六个非法名字各自被拒、缺省参数走 `$DSH_HOME`。init 两条：写出清单与空 patch 层且不写 pnpm 配置、重跑不动已有文件。清单三条：写出再读回相等、非 plist 的三种形状被拒、读不到与读不动的两种诊断。accessor 一条。迁移两条：退役元组改写并落盘且保留其他字段、其他列表与无模板的名字都不动。bundle 三条：安装锚点优先、安装锚点没有则回退 profile、两边都没有则报错。加载五条：层的顺序与内容（含 `./` 被规范化）、声明无 `dsh.bundle` 的 bundle 报错、用户层可跳过且缺失不算失败、模板首次使用时被初始化、无模板的名字报错。compose 三条：层序生效、未命中的 patch 经 sink 报出且 `%C` 被替换、两次 compose 互不影响。写回一条 |
| `tests/profile-context.lisp` | 9 | 遥测开关三条：未设与空串都不动作、`1`/`0`/`false` 等任何非空值都禁用、没有那一行时不生成补丁。结构一条：启动器给的字段都取得到，缺省是空而不是没有。层组合五条：bundle、用户层、home 层、命令行 overlay 的先后、home 层缺失不算一层、已加载的 profile 用它自己的层而不是重读文件、组合里有那一行时禁用补丁追加在最后、没有那一行时不追加 |
| `tests/profile-sanitize.lisp` | 5 | 备份路径带 `.bak-` 与毫秒时间戳且文本原样留在备份里、清单的其他字段保留、没有清单时仍然移走 patch 层且不凭空造清单、没有 patch 层时答 NIL 而清单照写、第二次备份不覆盖第一次 |
| `tests/audit.lisp` | 14 | `format-activation-error` 两条（普通值、聚合去重）、`failure-detail` 带阶段、`inactive-entries` 七条（active 不报、失败带自身错误、pending 带缺失服务、没有缺失服务时仍给 `unknown`、无 fiber 报导入失败、`:expr` 抛错报表达式失败、disabled 不算失败）、`audit-startup-entries` 四条（required 抛 startup-error 且带 entries 诊断、非 required 只 warn、required id 不在树中不算失败、空树不算失败） |
| `tests/boot.lisp` | 8 | 成功路径（返回 ctx、插件收到 config、树含 `include` 与 `include:ok`、`dsh-home-path` 可解析）、`:patches` 生效、配置缺失→startup-error 且带 `:configuration-path`、非 required 失败只 warn、required 失败→startup-error、startup logs 被保留、`:prepare` 抛错→boot-error 报宿主准备失败、配置不可解析→startup-error |

`suite.lisp` 里的脚手架比前几个包多：临时目录与配置文件的写入、`.env` 的写入、
`with-dsh-home`（把 `$DSH_HOME` 换成给定值再恢复）、`unique-name`（用 `gensym` 造一个
别的用例不会碰到的变量名）、`lines`（把若干行拼成以换行结尾的文本），以及三个测试插件
`app-boot-ok`、`app-boot-fail`、`app-boot-pending` 和 `make-test-loader`、`mount-entry`。

profile 的用例另有一组脚手架：`write-form-file`（把一份 plist 写成一个数据文件）、
`profile-home`（一个空的 harness home）、`make-bundle`（一个带清单与 patch 文件的 bundle
目录，可以选不带 `dsh.bundle`）、`make-profile-tree`（一个 home，里面有 `profiles/<name>/`、
安装锚点与指定的 bundle 清单）。

`lines` 不是可有可无的：**Common Lisp 的字符串字面量没有 `\n` 转义**，`"A=1\nB=2"` 得到的是
`A=1nB=2`。第一版 `parse-env` 的用例就栽在这里，所有断言都在比较一个没有换行的字符串。

测试插件名必须全局唯一，因为 `defplugin` 把元数据登记进全局插件表，重名会报「more than one
plugin is registered」。三个插件的名字带 `app-boot-` 前缀就是为这个。

用例里可以用 `::` 取内部符号（`make-startup-outcome`、`make-inactive-entry`），与
`cordis/tests/fiber.lisp` 里用 `cordis::root-fiber` 同一惯例。

### dsh.boot.cmdline（7 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/cmdline.lisp` | 7 | 参数四条：provide 之后原地追加改不到快照、同一个快照回答每次调用、没有参数就是空、插件行读得到交接。退出请求一条：两个 code 都到达启动器。启动信号两条：启动器不给就什么都没提供、订阅经启动器实现且它返回的 disposer 能取消 |

`suite.lisp` 里只有一个脚手架 `a-launcher`（在一个新 context 上发布启动器的三件事），
`exit` 缺省成一个丢弃 code 的函数，因为多数用例关心的是参数而不是退出。

### dsh.boot.plugin-manager（17 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/install-spec.lisp` | 8 | `parse-install-spec` 五条：registry 名带可选 range（含作用域与 `@latest`）、绝对路径的三种前缀写法与磁盘上的 tarball、七种 git 主机写法与一个 tarball URL、十种拒绝（空串、三种相对路径、非 git 非 tarball 的 URL、四种坏包名、空 range）且 spec 与 reason 与报告都对、作用域名与边界长度。`classify-install-failure` 三条：结束方式先于输出（超时、没起来）、十一种输出各自归类、通用网络家族让位给具体 code |
| `tests/operations.lisp` | 9 | `anchor-path-spec` 一条：`.` 与 `..` 被锚定、`file:`/`link:` 前缀保留、registry 名与 URL 与绝对路径原样返回。patch 层八条：改最后一条决定的行、已是要的值就不动文件（连排版都不变）、缺层时新建且权限私有、insert 永远不是决定的行、断言别的名字的行不动且之后追加的行接手、三条同名 override 时改第二条且表达式与其余字段存活、非 patch 层的三种形状被拒且文件原样、路径是目录时报错且不替换 |

patch 层的用例在 `/tmp` 下建临时目录，`run-tests` 结束时递归删掉。用例读回文件用的是
boot glue 的 `load-optional-patches`，也就是一次启动会用的同一个读法；权限位那条用
`sb-posix`，与 `util/atomic-write` 的测试同一套写法。

`the-last-matching-named-override-decides` 里那句断言写成
`(list :expr (list 'cordis-loader/config:env "X"))` 而不是 `'(:expr (env "X"))`：读回层里的
`env` 是配置作用域包的符号，测试包里的同名符号不是同一个对象，这一条正是要钉住「表达式按
作用域包读回」。

### dsh.util.chunked-list（6 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/chunked-list.lisp` | 6 | 空表与 NIL 值一条；200 个前缀在翻滚与分叉追加后仍可读、且第 64 个的 `previous` 就是第 65 个这一条；值按引用保留一条；130 个值、每追加一次校验一次的往返（3 个 chunk）一条；非法 checkpoint 被拒一条（空 chunk、65 个值、错类型值、`previous` 是字符串、递归层同样的错）；未声明键被丢弃而非拒绝这一条显式钉住 strict 的分歧 |

辅助函数三个：`values-of` 收集遍历结果、`chain-length` 数链长、`read-checkpoint` 走
`(schemastery:schema-resolve data schema nil t)`。读回的值是新造的向量，所以比较用
`equalp` 而不是 `equal`——`equal` 不逐元素比较一般向量。

### dsh.util.deque（7 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/deque.lisp` | 7 | 与上游七条一一对应：FIFO、前插顺序、跨存储边界不增长、环绕加增长加稀疏压缩后顺序与存储长度、被移除的引用在压缩前即已释放、clear 丢弃已增长的存储且仍可用、size 区分 NIL 条目与空队列 |

`storage` 用 `(dsh.util.deque::deque-buffer deque)` 读私有槽，对应上游测试伸手进
私有字段。在向量里找元素用 `find`，不能用 `member`（它要求 LIST）。

### dsh.util.workspace-path（23 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/file-address.lisp` | 13 | 会话相对路径的编码往返、前导 `./` 与空路径（工作区根）、绝对路径进会话地址的五种写法、同一绝对路径在不同会话地址不同、`.` 与 `..` 原样保留、不带会话的绝对地址、编码只解一次、查询与片段后缀被忽略且不吞掉文件名里编码的 `?`/`#`/`%`、POSIX 绝对地址、Windows 盘符（冒号字面）、UNC 的空首段、`+` 的两种拼法、十八种拒绝 |
| `tests/workspace-path.lisp` | 10 | 按会话寻址的十条断言、父相对地址在两种 cwd 下往返、绝对性分类、相对路径拼接且绝对路径不变、Windows 盘根与目录拼接保持全限定、只缩写 POSIX 家的后代、两种路径风格的末段、显示切分（分隔符归目录）、无分隔符与只有分隔符的路径全是名字、`relativizeToCwd` 十行表 |

`path-parts-of` 返回两个值，断言用 `(multiple-value-list ...)` 与列表比较。两个文件都用
`dolist` 加 `destructuring-bind` 走表，对应上游的 `it.each`，`is` 的第三个参数是失败时
打印的格式串。

### dsh.util.output-retention（36 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/output-retention.lisp` | 36 | 与上游 spec 一一对应。ItemRetainer 五条（head 保留、全部装得下、越过上限继续排空、零预算、拒绝非法 maxItems）。TextRetainer 十三条，head 三条、tail 三条、headTail 四条、零预算三条。UTF-8 边界十一条（head 截断半个码点、tail 去前导续字节、headTail 跨切分线的码点、计数按实际返回字节、整码点恰好装下、不跨省掉的中间重建码点、接受裸字节向量、2 字节与 4 字节码点各一条、裸续字节串与非法首字节各一条）。describeOmitted 三条。formatRetentionNotice 四条 |

辅助函数四个。`decision` 把 push 的两个值收成列表，`item-retainer` 与 `text-retainer` 共用
一个入口，对应上游两个类各自的 `push`。`omitted` 造省略元数据 plist，`notice` 造通知
plist。`utf8` 与 `octets` 造字节向量，对应上游的 `TextEncoder` 与 `new Uint8Array`。
断言里比较省略元数据与条目向量用 `equal` 与 `equalp`，`equal` 不逐元素比较一般向量，所以
条目向量那一处用 `equalp`。

### dsh.spill.spill（4 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/spill.lisp` | 4 | 一个具体后端能注册并保存文本（记录请求、返回定长 ref）；同上下文第二个实现被拒且第一个仍在；dispose 释放服务；基类服务在调用点报「没有实现」 |

测试文件里自带一个最小具体后端 `stub-store`，`save-text` 记录最后一次请求并返回固定
ref，对应上游 spec 里的桩。辅助函数 `request` 按上游 helper 的拼法造保存请求 plist。

### dsh.spill.spill-policy（5 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/notice.lisp` | 5 | 与上游 spec 一一对应。历史拼写与格式化器独立地对同一字面量；生产者能产出的每一种省略形式都被认出；locator 与 hint 保持不透明（含括号与空行）；两万个伪前缀扫完仍找到末尾的真通知；普通、局部、非末尾与畸形文本被拒 |

### dsh.spill.spill-local（40 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/store.lisp` | 11 | encode-segment 四条（安全集字面、分隔符与波浪号转义、整段点标记、空串）；session-dir 一条（稳定性、父目录、十二位十六进制叶、两个 id 不同）；save-text-file 四条（内容与字节数、`../../evil` 消毒成单段、目录 0700 文件 0600、同名两次不同路径）；private-root 一条；is-errno 一条 |
| `tests/cleanup.lisp` | 21 | 过期三条（删旧留新、边界只删严格更旧、零禁用）；剪枝四条（清空的活动会话目录、剪掉被发现的空默认根但绝不动活动根、仍有新文件的被发现根不剪、重复根去重且不可剪状态胜出）；清扫不碰的东西四条（会话目录内的符号链接与无关兄弟、不跟进符号链接目录、被他人可写的会话目录跳过、只认精确 `session-<12hex>` 名）；gather 五条（配置根加被发现根、活动根即被发现根时去重、符号链接别名按文件系统身份去重、缺失活动根省略、祖先可被替换的根跳过）；容纳三条（不安全根、抛错的 warn sink、不存在的根静默）；发现两条 |
| `tests/service.lisp` | 8 | 以 `spill-store` 名注册并保存；相对 root 转绝对；无 root 回落 private-root；root 是文件时 signal；负值与 1.5 让 fiber failed；默认 30 天；默认发现根基是临时目录；sweep 失败经 context logger 报出 |

`tests/suite.lisp` 里是共用的辅助件。路径五件 `strip-slashes`、`join`、`leaf`、`parent`
与 `realpath`。目录四件 `make-directory`、`make-scratch-dir`、`remove-tree`、`exists-p`。
文件与权限五件 `permission-bits`、`read-file`、`write-file`、`touch-aged`、`write-aged`。
名字形状两件 `hex-leaf-p`、`hex-prefixed-p`。警告捕获三件 `capturing-warn`、
`warned-about-p`、`capture-logger-warnings`，后者在 context 上挂一个只收 WARN 级别
（`+log-warn+` 等于 2）的导出器。装配五件 `config-for`、`load-fiber`、`load-store`、
`run-sweep`、`run-discovering-sweep`，其中 `load-fiber` 与 `load-store` 分开是因为配置
校验失败时服务没有注册，读 `context-get` 会报错。两个测试后端 `swept-store` 与
`discovering-store` 用 `cordis:defservice` 声明 `:config`，`active` 把根标成「可被清扫
但不可剪」。

### dsh.llm.llm（176 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/message.lisp` | 11 | 与上游 `message.spec.ts` 对应并加了几条。构造即铸身份且与调用方分离（改调用方的块不影响消息）；两次构造身份不同；`freeze-message` 保住既有身份；助手消息钉死角色与 `:model` 来源；没有 replay state 时不写这个键；系统消息把空提示记成空内容；工具结果消息把 call id 写两遍且两处一致；不能过 JSON 边界的消息被拒；`bound-context-summary` 的边界与省略号；读一个没声明 form 的来源；读 snapshot 来源的 sections |
| `tests/content.lisp` | 19 | 与 `content.spec.ts` 一一对应。图片遍历按消息顺序走到任意 tool-result 深度；`project-offloaded-images` 三条（未改动的消息按同一性返回、标了标记的顶层与嵌套出现被替换、未改动的嵌套内容保住）；预算三条（无界预算与整量子的越过、跳过已卸载的出现并按 base64 计价、129 张 1 MiB 图在 128 MiB 预算下卸载最旧 65 张）；图片访问五条（`request-image-handle-text` 的两种文本逐字、`resolve-image-attachment-access` 只在有映射时给出路径、句柄按各自引用命名、`offloaded-image-text` 的两种文本逐字、四种媒体类型的扩展名、越出联合的媒体类型报 unreachable）；文本模型投影两条；文件四条（顶层与嵌套检测、每次调用读当前内容、句柄的两种文本、投影替换每一处且无文件的历史按同一性返回） |
| `tests/assembler.lisp` | 20 | 与 `assembler.spec.ts` 对应。交错文本／推理／工具调用的装配；`block-end` 的块为准；没有块边界也容忍；没有 usage 时为 NIL；已跟踪索引复用既有 partial；未闭合的未知块标签报错；order 与 partial 表不一致时报错；重复 `block-start` 忽略；`block-end` 之后的 delta 忽略；缺 id 的工具调用回落到 `call-<index>`；首个 `block-end` 胜出；`push` 拒收联合之外的 chunk；replay 元数据五条（按 max-tokens 丢掉的工具调用同步剪掉、错位时整份丢弃、没丢东西时原样透传、无逐块条目时保住、纯文本 max-tokens 原样）；被打断的前缀三条（保住已闭合与未闭合的文本／推理、工具调用无论开闭都丢、空白与未知开块被丢） |
| `tests/assistant-stream.lisp` | 17 | 与 `assistant-stream.spec.ts` 对应。压缩保住 delta 边界与时间戳；快照与更早的视图分离；展开时把原始记录也分离；不兼容的 delta 各自成段（含不可记录的时间间隔）；拒收不安全值与保住退化身份；畸形记录表 19 条；分块分类三条；成段时间重建三条（含扫描提前退出）；整流的读者五条（首 token／可见内容／可见文本／末个原始 chunk／按类型取 chunk／拼接文本）；`assemble-assistant-stream` 与逐成员展开结果一致 |
| `tests/retry-policy.lisp` | 8 | 与 `retry-policy.spec.ts` 对应。默认值；空响应码排在默认可重试集首位；配置化 normal 策略解析并分离；always 模式与默认退避；切到 always 后忽略 normal 专属字段；上游会拒的大延迟在这里通过；非法策略表 15 条；报错带上配置路径 |
| `tests/error.lisp` | 11 | 上游没有 `error.spec.ts`，这一份是补写的。条件的 code 与 message、报告文本；`is-harness-error` 只认自己人；五个常量；上下文溢出措辞正反 10 条；配额措辞正反 13 条；cause 链三条（外层在前、重复消息不重复、环在回路处标记、菱形共享两次都完整）；非条件的值三条；渲染抛错的节点塌成一个而不带走祖先 |
| `tests/adapter-failure.lisp` | 7 | 与 `adapter-failure.spec.ts` 对应但大幅缩减：上游大半篇幅是反射防御，CL 里没有可防御的访问器。打印会抛的值被容纳；原始值与空串抛出的规范化；条件的 message 与 harness code（第三方条件的 code 是 UNKNOWN）；带事实的条件其 code 相符时被采信；不符时与畸形时整份拒绝（12 条畸形）；只保留它声明的成员 |
| `tests/call-config.lisp` | 2 | 与 `call-config.spec.ts` 的 `callConfigEquals` 与请求身份两段对应（`deepFreeze` 那段没有对应物）。逐字段比较含 stop 列表逐元素；只标记那个确切的请求对象，内容相同的副本不算 |
| `tests/api-key.lisp` | 5 | 与 `api-key.spec.ts` 的 `normalizeApiKey` 段对应。可打印 ASCII 原样接受；先修剪空白；空白键报 empty（含非断空格）；非法字符六种；边界字符 `!~` |
| `tests/attribution.lisp` | 4 | 与 `attribution.spec.ts` 对应。版本读自系统定义；身份只有静态公开事实；`user-agent` 的渲染；自定义身份只映射到 `user-agent` 一个头 |
| `tests/service.lisp` | 53 | 与 `service.spec.ts` 对应，删掉惰性机制那几条后重排。`LlmError` 七条（code 与 harness 基类、构造校验 13 种畸形、事实快照、`assert-usable-api-key` 四条）；注册表十三条（路由到适配器、直调信任消息边界、重试策略捕获与缺省、换路由后 prepared 仍锁旧注册与旧策略、disposer、重复注册、空与内部重复全或无、释放后重注册、已释放的 replace 被拒、活注册可以 replace 空、非法 provider 元数据四种、fiber 释放撤回）；边界失败七条（未注册 provider、同步 dispatch 失败、基类未实现、结构化事实、任意失败落 UNKNOWN、信号已中止映射成 aborted、瀑布监听器失败照旧抛）；目录与精确解析十四条（分离的 provider 与模型元数据、缺省、非法精确元数据七种、模态透传、分离的 context、非法 context 四种、`:in-history` 与其余模式、非法目录元数据七种、重复 id、分离的 reasoning 与默认物化、maxTokens 默认与显式上限、非法 maxTokens 三种、非法 reasoning 六种、不支持的努力不夹取、瀑布之后才解析默认、取消透传）；prepared 四条；请求装配五条（文件句柄五种宿主路径结局、瀑布之后才投影图片、同适配器保 replay state、异适配器剥离、剥离时不复用调用方的 plist）；瀑布两条 |
| `tests/topology.lisp` | 19 | 与 `topology.spec.ts` 对应，删掉 `remoteDiscoverModels` 那条后重排。注册表通知四条（两个 commit 点各发一次且注册表已可读、抛错监听器被容纳且不饿死后来者、`replace` 只发一次且不空过、INVARIANT 在通知其余之后重抛）；可配置 provider 目录八条（登记与分离副本与顺序、存的是副本、disposer 撤回、贡献方 fiber 撤回、空注册被拒、非法条目全或无四种、碰撞时整份不换且空 replace 合法、注册内与跨注册重复）；模型发现五条（一个命名空间一个 offer 且随 fiber 释放、空命名空间与重复注册、保住发现方的输入类型、取消传进去、不存在的命名空间与没有端点的草稿、失败原样透出）；图片定价一条 |

`tests/suite.lisp` 里是共用的辅助件。`same` 是结构比较（向量逐元素、cons 逐对、原子回落
`equal`），因为 `equal` 不比一般向量的内容而 `equalp` 对字符串不分大小写；`error-text`
把一个 thunk 抛出的文本取出来，用来断言错误消息而不是只断言「抛了」。`tests/content.lisp`
里另有五个夹具：`image-block`、`file-block`、`user-message`、`bytes-of` 与 `request-of`，
对应上游 spec 里的同名 helper。`tests/assembler.lisp` 里有 `feed`、`start`、`delta`、`end`、
`usage-chunk`、`finish-chunk`，`tests/assistant-stream.lisp` 里有 `timed`、`raw`、
`text-run`、`reasoning-run`、`tool-run`、`accumulate`，都是把上游 spec 里散写的字面量
收成一处。`tests/adapter-failure.lisp` 自带一个 `carrying-error` 条件与它的
`%carried-failure` 方法，演练那条接缝对**任意**带事实的条件都成立，而不只对 `LLM-ERROR`
成立。`tests/service.lisp` 里另有服务半共用的夹具，`tests/topology.lisp` 直接用它们：
`stub-adapter` 是一个可编程适配器，七个槽各存一个回答某个操作的闭包，没给闭包的
操作 `call-next-method` 回落到基类方法（所以 `:stream nil` 就是「走到基类那个拒绝」）；
上游 spec 每种行为子类化一次 `LlmAdapter`，一个闭包驱动的适配器说的是同一件事。
`host-path-store` 与 `mapping-filesystem` 是那两个接缝的测试提供方，各写一个方法。
`setup` 造根 context、可选地提供两个接缝服务、再挂上 `llm-runtime`；`signal-code` 取
抛出的 `LLM-ERROR` 的 code，`request` 把 config 与 messages 拼成一个请求并能改写
`provider`/`model`（prepared 漂移用例要的就是后者）。`tests/topology.lisp` 里
`provider-ids` 与 `directory-providers` 把注册表的答案收成好比较的形状，`entry` 对应
上游的 `entry()` helper，`capture-warnings` 装一个阈值到 WARN 的 exporter，因为服务是
经 context logger 报告的，不装就看不到它说了什么。

### dsh.llm.llm-retry（17 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/retry.lisp` | 17 | 上游 `retry.spec.ts` 的端到端用例搬不动（要整条 agent 栈），这一份按决策语义补写。委托五条（没有策略服务这个请求、失败码不在可重试集、预算到顶、超上限的提供方指示在 normal 下让给下游、normal 从不跑下游策略）；一次调度一条（决策、延迟、两条记录的先后与字段逐项、身份是字符串）；链两条（一条链共用一个身份且 retry 递增、策略换了就从零数且身份与延迟都变）；提供方指示两条（在上限内原样采用、always 下超上限回落到本地退避）；always 一条（无上限、四次延迟 1.1/2.2/4/4、事件里没有 maxRetries）；下游两条（先跑下游且它的 retry 决策胜出、下游抛错被容纳并警告后回落到 always）；取消三条（等待被取消只剩调度记录、请求信号已中止则什么都不做、持有方中止则什么都不做）；延迟与键两条（jitter 的上下界与零下界、逐次加倍与两次钳位、2^1024 的指数上限、键的拼法与排序与整数浮点归一） |

`tests/suite.lisp` 里是 `error-text` 与入口。`tests/retry.lisp` 自带 `normal-policy` 与
`always-policy`（对应上游的 `normalConfig`/`alwaysConfig`）、`llm-failure`、`payload`，
以及一个**自洽的 harness**：它造的 `ENVIRONMENT` 把追加的 `llm/retry` 记录喂回
`:state-of` 的哈希表，于是连着调用就像一条真的重试链；`records`、`delays`、`warnings`
三个盒子是测试读结果的窗口。

### dsh.llm.deepseek-llm-api-extensions（8 用例）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/registry.lisp` | 8 | 与 `registry.spec.ts` 一一对应，一条改成可移植的那半。准备与接受（分离的字段、改提供方的对象不影响已准备的、重复接受只结算一次、字段顺序）；读提供方拿到的请求事实（请求体、会话 id、用途、信号，以及两个可选成员缺席时读成 NIL、线键读不到时读成 NIL）；接受回调不带参数（上游的 `accept.bind(result)` 由提供方自己的闭包替代）；重复字段被拒且释放后能重注册；多个接受失败一次报出（两个失败按注册顺序、后来的也跑了、重复调用拿到同一个条件）；单个失败原样抛出且没有贡献的提供方被略过；非法字段名与准备失败在返回字段之前就拒；信号已中止的请求在跑提供方之前被拒（替换上游那条「无视取消的提供方」用例，那条要 promise 竞赛，本移植没有） |

`tests/suite.lisp` 里是 `error-text` 与入口。`tests/registry.lisp` 自带 `setup`、
`fresh-signal`、`request`、`signal-of`；`request` 把两个可选成员拼进去，上游的 spec 是
内联写字面量。

### dsh.util.json（24 用例，202 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/json.lisp` | 24 | 标量（`null`、`true`、`false`、整数含 `-0`、字符串）；数字（指数三种写法、无小数点的字面量读成精确整数、`1e400` 被拒）；空白；容器（空数组、空对象、嵌套）；对象键是字符串（`getf` 读不到，`json-object-field` 读得到）；重复键保留最后一个；空对象是 `+empty-object+` 而不是 NIL；转义八种与代理对合成一个码点；原生非 ASCII 原样通过；24 条读取失败（含孤立代理、裸控制字符、深度上限）；写出（两个字面量、关键字按小写名字、浮点无格式标记、容器、符号键、转义、六条拒绝）；往返与不动点；「读出来的值必须过 `is-json-value`」的跨包一致断言；`json-object-p` 与 `json-object-field`（缺席、持有 NIL、不把值当键、`equal` 比较） |

`tests/suite.lisp` 里是 `same`（向量逐元素、cons 逐对、原子回落 `equal`）、`error-text` 与
入口。

### dsh.llm.llm-deepseek（150 用例，485 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/http.lisp` | 12 | 响应读取器（状态、体、2xx 判定、头名不分大小写）、无传输时的拒绝；SSE 分帧（单事件、事件名与一个前导空格、多个 `data` 行合并、CR/LF/CRLF 三种行尾、注释被略过、空 data 不分派、未终止的尾巴被丢掉、BOM 被剥掉、事件名在分派后重置） |
| `tests/config.lisp` | 18 | 默认解析（协议、根、凭据引用、目录两份、各上限、默认重试策略）；chat-completions 用公开根；配置根优先于环境根；环境在但**没有**那个变量时回落默认根（本批补的，见第七节）；协议、思维、各数值上下界的拒绝；三个量子不得越界；Files 策略四条；Messages 根的六种拒绝与 chat 的不设防；目录默认（图片模型补上编码字节目标）与十条拒绝（含被移除的 `imageDetail`）；未编目模型只认文本；推理默认随努力等级；`messages-api-root` 不重复版本路径 |
| `tests/images.lisp` | 14 | 长边几何四种、请求几何贴合预算且保比例；视觉 token 的已公布取值（100x100 得 184、1024x1024 得 652）、五组几何下为正且不超上限、小图不被放大、超网格被解到长边；每路由目标（默认网格、像素预算、4096 单边上限、模型自己的字节目标）；计价四条（文本路由、未编目路由、图片路由按目标计价、已卸载按占位文本）与访问解析进入句柄文本 |
| `tests/files.lisp` | 26 | Files 客户端：上传的 multipart 文档（三个文本字段、一个文件分片、顺序、头部）、Messages 的头部与派生到期时间、两条上传拒绝、响应字节不符、非成功响应成为 `deepseek-files-error`、配额错误可分类、两个协议的查询串、损坏页面被拒、删除确认的两种形状与不匹配、无传输时是 TRANSPORT；上传索引：往返与复用、删除精确、按命名空间清空、损坏文件被丢弃、重复映射被丢弃、不支持的格式、摘要命名空间；文件存储：只上传一次然后复用、超限图片被拒、配额恢复（一次回收加一次重试）、失效后重新上传、释放删掉并遗忘；一次请求的 Files 状态：过期 id 分类、occurrence 记录、归因诊断、解析失败是自有条件 |
| `tests/wire.lisp` | 41 | chat 序列化（文本会话、工具结果独立成消息、空工具输出、助手轮的推理与工具调用、思维解析六条、不支持的等级、可选字段省略与 `temperature` 为零仍写出、文本路径拒图片）；chat 图片（内联与文件两种分片、工具结果图片跟在工具消息之后、非用户轮拒图片、装不下时报卸载数、未准备的图片）；chat 翻译（文本流、finish 与 usage 延后到哨兵、空推理 delta 不开块、工具调用身份只接受一次、退化完成为错误 finish、两条失败、finish 词汇、用量减去缓存读）；Messages 序列化（会话、in-history 系统更新、工具配对三条、非对象工具输入、努力等级、不支持的努力、图片输入、文件引用输入）；Messages 翻译（文本流与重放状态、工具参数由 delta 拼出、签名 delta 进重放、用量累计与总数、四条失败含空完成）；重放（往返、四种降级）；扩展字段（合并、冲突、准备与接受的失败包装、请求身份透传） |
| `tests/adapter.lisp` | 15 | chat 适配器端到端（chunk 向量、URL 与头部、负载是序列化的请求且传输携带八位字节）、压缩标记、非成功响应的代码映射、提供方重试提示、无图片能力时拒图片输入、元数据四问、图片计价；Messages 适配器端到端（版本化根、无 beta 头、会话头）、带内错误映射、非成功响应映射、事件名不符被拒、元数据；协议选择（按协议派发、共享一个上传存储、不可达协议报 `assert-never`） |
| `tests/index.lisp` | 24 | 插件装配，对应上游 `dynamic-config.spec.ts` 的九个用例（两个改成接缝层断言，见第七节）。注册一条路由并声明目录条目、只注入 `llm`、组合条目先过 schema（失败记在 fiber 上）、没有 settings 服务也能挂载；提交的 settings 节进下一次目录读取、组合条目是节所覆盖的基座、重试策略变了就地换路由（拓扑事件里没有空路由集）、策略没动就不换；坏快照留上一份且只报一次、整份快照一起拒（端点与凭据引用都不进）、settings 卸载回落到组合条目；托管凭据压过启动环境、没有凭据服务时环境就是全部、空环境值算缺席、缺凭据的拒绝报 `MISSING_CREDENTIAL` 且点名要改的变量、不可进头部的凭据报 `INVALID_CREDENTIAL` 且不回显、凭据引用随快照走；匿名 id 惰性铸出并按家目录记忆；附件存储每调用一次读一次、图片访问桥经文件系统服务映射；没有扩展注册表时不给字段、有则透传；重放降级只报路由与诊断 |

假传输 `fake-transport` 回答一张固定响应并记录收到的请求，`store-transport` 按方法回答上传、
分页与删除三种形状——一个存储要读三种响应，一张固定响应服务不了。

`tests/index.lisp` 自带两个内存 provider（`llm-deepseek-memory-settings` 与
`llm-deepseek-memory-credentials`）、两个接缝 provider（附件存储与文件系统各写一个方法）、
`boot`（显式提供一张启动环境快照，返回 settings fiber）、以及读回插件注册事实的几个助手
（`registered-adapter` 走 LLM 服务的注册表，`dependencies` 走适配器的依赖槽——服务没有公开
的适配器访问器，所以这两处直接读内部符号）。

### dsh.identity.anonymous-user-id（9 用例，12 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/index.lisp` | 9 | 与上游 spec 一一对应。首次使用铸一个 id、按裸行写盘并返回；缺几层的家目录按需建出；已存的行被采信且两侧空白被修掉；损坏文件被修好而不是采信；并发赢家被采纳（生成器钩子就是那个窗口）；家目录放不下文件时仍给一个可用 id 且不落盘；按解析后的文件路径记忆（删掉文件仍答同一个）；两个家目录两个 id；不传选项时读 `$DSH_HOME` |

`tests/suite.lisp` 里是共用的辅助件：`make-scratch-dir`（每个用例一个目录，因为 id 按路径
记忆）、`remove-tree`、`id-file`、`read-text`、`write-text`，以及 `with-dsh-home`（设/清
`DSH_HOME` 并在退出时还原）。

### dsh.credentials.credentials（16 用例，79 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/credentials.lisp` | 16 | 两套语法与接缝。引用构造器接受三种 POSIX 标识符、拒绝五种其它形状（并断言条件是 `type-error`、文本带「must match」）；`credential-ref-name-p` 与构造器同判；段谓词接受四种、拒绝六种；键的两段与读回；任一段越界被拒；存储形式必须恰好两段（五种畸形）；服务以 `credentials` 名注册（而不是子类名）并解析出种子引用与来源；空存储值处处算缺席；`set`/`unset` 提交并发出事件（一次一个）；空 `set` 被拒、缺席的 `unset` 不发声；服务随 fiber 释放；抛错的监听器饿不死后面那个且两行警告都进了日志；记录读写往返（存在、判别式、枚举、读-决定-写、删除、第二次删除是空操作）；api-key 记录的环境表逐字保留大小写；既无 key 也无 env 的记录仍然算已配置 |

`tests/memory.lisp` 是内存 provider，对应上游 `tests/memory.ts`：种子取自插件配置，两个键
空间各一张表，`resolve`/`describe` 把空值当缺席，写路径用普通的 `context-emit`（与上游夹具
一致），而容纳那条契约由 `credential-notify-updated` 的用例单独钉住。

### dsh.settings.settings（48 用例，126 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/settings.lisp` | 32 | provider 元数据（基类两问都是 NIL）；命名空间五种畸形；注册的三层解析；已存节让 owner 的服务不了时注册本身失败；写被 owner 拒绝且保住上一个好值（写入与重载两个方向）；重名报错；已存节不合 schema 时注册失败；已存节不是对象时注册失败；`describe` 的注册顺序、schema 信封、值与生效时机；描述符的 base/user 只在有时出现且是分离副本；未注册读 NIL；更新只存用户层（base 不烘进去）；嵌套对象深合、数组整体替换；提交通知观察者并发出 `:update` 来源；非法补丁在任何落盘之前被拒且不毒化后续写；非对象补丁被拒；未注册被拒；只读 provider 在落盘前拒绝；`replace` 撤掉覆盖（含空对象重置）；写入对入参做快照；`publish` 用 `:provider` 来源通知；解析值深相等时保持沉默；坏节保住上一个好值而其它命名空间照常提交；修好后恢复；抛错的 `settings/updated` 监听器饿不死后面那个；观察者 disposer 生效；抛错的观察者被容纳且不挡提交；`installSection` 走完挂载、实时提交与卸载（entry 权威性、三次变更计数）；消费者自己卸载时保持沉默；脱敏走对象、字典与数组三种容器并记录每个位置；未设槽位与畸形容器；描述符在三层上都脱敏并列出槽位 |
| `tests/mutate.lisp` | 16 | 路径写与版本。一条 `unset` 不碰调用方没见过的密钥（先读脱敏描述符再删别的字段）；一次写里 `set` 与 `unset` 按顺序生效；mutate 以队列前的节为准（读前一次写已提交的节）；嵌套 `set` 造出中间对象、缺席路径上的 `unset` 是空操作；改一个叶子不动兄弟；空路径寻址节本身（含 `unset` 后是空对象）；节根上非对象被拒且不改动任何东西；op 不是数组、op 畸形、路径含非键三类都在写入前被拒；比值、函数、哈希表、非有限浮点与环各有自己的路径与标签；版本过期被拒并带上码与两个版本号；不写期望值时不做比较；原始节变了而解析值没变的提交仍然宣告；同一节不推进版本；外部编辑推进版本并让过期编辑器被拒；存过的节不是对象时版本照样推进；抛错的 document 监听器被容纳且后面那个照跑 |

`tests/memory.lisp` 是内存 provider，对应上游 `tests/memory.ts`：配置里的 `:doc` 就是存储，
`:writable` 决定可写性，`push-external` 模拟外部改动。`tests/suite.lisp` 里是 `boot`、
`booted`、`record-updates`/`recorded-updates`（事件记进一个特殊变量，因为闭包改的是它自己
那份绑定）、`capture-logger-warnings` 与 `warned-about-p`，`same` 递归比较向量与 cons。

### dsh.settings.settings-file（19 用例，50 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/file.lisp` | 19 | 解析出的文档路径（默认在家目录下、显式路径压过家目录、相对路径按工作目录解析）与不支持的扩展名四种；文件不在时挂载为空文档、可写、给出文档路径；JSON 文档按节读入；空文档读成没有节；不可读的文档挂载失败；文档位置是目录时挂载失败；不可解析的 JSON 挂载失败；根不是节映射的三种形状各自失败并说明理由；`prepare` 造出 0700 目录里的 0600 空文档且不改解析值；已有文档的内容被保住；写入造出 0600 文档且目录里不留临时产物；文档位置上的符号链接被替换而不是被跟进（受害者内容不变）；两个命名空间共用一份文档互不丢失；无人认领的节随文档往返；写入把进程没观察到的盘上改动折进来；不可解析的盘上文档让写入失败而不是被覆盖；一次失败的写入不毒化后续写；空文件与 `{}` 都读成空对象 |

`tests/suite.lisp` 里是共用的辅助件：scratch 目录三件、文件五件（含 `document` 用
`dsh.util.json` 读回盘上的拼法、`permission-bits`、`symlink-p`）、装配五件
（`boot-fiber`、`boot`、`boot-at`、`boot-error`、`error-text`），以及 `theme-schema` 与
`theme-section`。挂载失败不抛错而记在 fiber 上，所以 `boot-error` 读的是 `fiber-error`。

### dsh.fs.fs（12 用例，37 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/service.lisp` | 12 | 假后端注册在 `fs` 名字上并回答原语（两个基类默认：`sandboxMode` 与 `processPathFromHostPath` 都是 NIL）；第二个实现被拒且第一个仍在（`duplicate-service-error` 记在 fiber 上）；释放 fiber 撤掉服务；`streamText` 与 `readText` 同一份文本；字节窗口在文件末尾缩短、越过末尾为空；裸读原样返回并守住上限（`FS_TOO_LARGE`）；列举给出子项目标且不读内容；`stat` 对缺席目标答 NIL；`lstat` 在解析目标之前给出路径元数据；条件带稳定码且是 `harness-error`；条件链上底层 cause；封闭码集之外的码是编程错误（上游只在编译期拦这一条） |

`tests/service.lisp` 里那个 `fake-file-system` 是接缝的最小后端：十四个原语都实现，两个
基类默认留着——它同时是本接缝「一个后端至少欠什么」的演示。`tests/suite.lisp` 里是
`mount-fake`、`fake-of`（按字符串 `"fs"` 读服务，与消费者同一条路）、`octets` 与
`joined-text`。

### dsh.fs.fs-local（134 用例，371 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/fsio.lisp` | 67 | 解析（相对 cwd 与 realpath、缺席文件用已 realpath 的父目录加 basename、符号链接两条路同一个键、中间目录缺席时用最近的已存在祖先、祖先变化时键不变、空白路径被拒、相对 cwd 先锚定再保留 `..`、`..` 穿过缺席目录被拒、`..` 穿过符号链接按物理路径解析、祖先是一般文件报结构化错误）；`probe`（缺席与文件、目录、FIFO 是 `:OTHER`、祖先是文件答 NIL）；`probe-no-follow`（符号链接不被跟进、缺席或祖先是文件答 NIL）；列举（显示路径保留物理遍历、稳定顺序且不读内容、**符号链接本身是条目**（上游没有对应用例，钉的是第三处真缺陷）、子项目标键来自被列举的父身份、缺席／非目录／已取消、目录权限失败、预检 IO 失败、子项解析失败、子项权限失败）；整文读（小文件、缺席与目录、二进制与非法 UTF-8、已取消信号、活信号）；裸读（原样返回并守上限、stat 之后文件长大时仍被界住、缺席与目录、两种信号态）；字节窗口（末尾缩短与越界为空、原样带 NUL 与非法 UTF-8、缺席／目录／已取消）；diff 基（严格小于上限才规范化、界住真正打开的文件、打开前消失答 NIL、二进制与非法 UTF-8 答 NIL、已取消信号）；流式读（整份、大文件、缺席／目录／二进制／非法 UTF-8、两种信号态）；原子写（私有 staging 目录与 0600 temp、非碰撞的发布失败、目标检查失败、竞态消失的碰撞、显示路径与目标类型、提交后清理失败不算写失败、新文件默认 0600、staging 路径独占、按需造父目录、活信号、已取消、最终改名失败时清理）；字面编辑（唯一匹配、零匹配、空 old、多匹配、replace-all、跨换行规范化）；编辑前读（CRLF 往返、二进制与非法 UTF-8、活信号） |
| `tests/filesystem.lisp` | 67 | 注册（默认 cwd 与默认 diff 上限、只映射绝对宿主路径、非正／小数／超界／超安全整数的上限被拒且消息点名）；解析（调用方 cwd 压过配置 cwd、绝对路径忽略调用方 cwd、已取消信号、进程路径与 `file:` URI 与包含关系）；`stat`（文件元数据与目录类型与缺席 NIL、同尺寸重写后版本变了、已取消信号）；`lstat`（不跟进最后的符号链接、按调用方 cwd 解析、已取消与空白路径）；读（整文与流式同文、缺席／目录／二进制／非法 UTF-8、裸读不解码不拒 NUL、恰在上限通过而超一位被拒、stat 之后长大仍被界住、缺席与目录、活信号与已取消、字节窗口五种、NUL 与非法 UTF-8 原样）；列举（稳定顺序与子项目标、缺席、非目录、已取消）；写（`createIfAbsent` 建新文件／拒绝已存在／保住竞态对手／用未解析的显示路径报竞态／拒绝竞争的目录／拒绝并保住断链；`replaceIfVersion` 版本匹配则替换／陈旧被拒／目标被删按陈旧且不重建；写目录被拒；无条件建与无条件覆盖；建的 before 是 NIL；覆盖的 before 是旧内容；两侧都 LF 规范化；二进制与非法 UTF-8 的旧内容 before 是 NIL；旧内容或新内容触界时 before 是 NIL；新内容按 UTF-8 字节数而不是字符数判界；两侧都在界内时保住基；写后版本与重新 stat 一致；已取消信号不建文件）；编辑（版本匹配时落地、before/after 是 LF 规范化的基而盘上是 CRLF、陈旧判定先于字面匹配、无期望时无条件编辑、无期望时缺席报陈旧、无期望时字面错误照报、目标被删按陈旧、非一般文件被拒、零匹配与多匹配、replace-all、非法 UTF-8 不重写、已取消不重写、编辑成功后的版本可作下一次的守卫）；符号链接（两条路同一个版本且写的是真目标、跨两条路检测到陈旧）；释放 fiber 撤掉服务 |

`tests/suite.lisp` 里是共用的辅助件：scratch 目录与 `remove-tree`（它的 `entries` 直接用
后端自己的 `directory-entry-names`，所以断链也删得掉——第三处真缺陷就是在这里暴露的）、
文件七件（`read-file-bytes`／
`read-file`／`write-file`／`write-file-bytes`／`exists-p`／`permission-bits`／
`make-directory`）、`octets`／`bytes`／`joined-text`／`join-lines`、`realpath`、
`local-target`、`path-segments`／`relative-path`（为那条相对 cwd 的用例）、
`abort-signal`／`live-signal`、`signalled`／`errno-of`／`is-fs-code`。

### dsh.fs.fs-observation-policy（23 用例，41 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/policy.lisp` | 23 | 注册与释放（不提供任何服务 API；无注入也能挂载且监听器立刻生效）；写意图（未观察→`createIfAbsent`、无 owner→`createIfAbsent`、有 agent 无 session→`createIfAbsent`、已观察→按观察到的版本 `replaceIfVersion`、观察到缺席→`createIfAbsent`）；编辑意图（未读被拒且消息点名、无 owner 被拒、有 agent 无 session 被拒、已观察的版本成为 CAS 基、观察到缺席报 `FS_NOT_FOUND`）；记录本身就是先验观察（读过的目标可在该版本上就地写、写或编辑刷新基所以下一次编辑不必重读、无 owner 的观察什么都不记、同一个 owner 的 present→absent→present 三次迁移）；owner 隔离（A 观察不给 B 编辑权、两个 owner 各记自己的版本）；单槽先到先得（不调 continuation 就独占决定、后注册的第二个决定者到不了、写与编辑各一条）；释放后状态清空（重新挂载后同一个 owner 没有继承状态、释放后没有监听器所以落到裸默认） |

`tests/suite.lisp` 里是 `target`、`owner-exec`、`present`／`absent`、`setup`，三个事件
的分发助手（`write-intent`／`edit-intent`／`observed`，前两个的 continuation 要收下全部
三个实参），以及 `signalled` 与 `is-fs-code`。策略不碰文件系统，所以这个套件不需要任何
后端。

### dsh.core.scope（21 用例，83 个 check）

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/scope.lisp` | 11 | 身份（一个 scope 给它的 context 与派生 context 都打上 tag 且最近的胜、刚 mint 就能用）；拆卸（幂等、raw disposer 可以先跑、raw disposer 嵌在一个有序的复合 effect 里按逆注册顺序执行）；路由（carrier 按 key 分发带 tag 的监听器而不带 tag 的仍然全局可达、carrier 保住 base 自己的 filter、全局监听器仍是 cordis 的全局语义、carrier 与它的 subject 分开记账、祖先的 tag 准入后代的派发而反过来不行）；父链（mint 时连上、走到根、拒绝成环、只有原绑定者持有的那个 rebind 能重新连） |
| `tests/store.lisp` | 10 | 具名条目（重复诊断、查到的顺序、精确的 undo、排空前取出的读者保持脱离）；匿名条目（相等的值各占一格、排空前取出的读者保持脱离）；层（全局层急切建好且读不产生任何东西、懒层归注册它的那个 context 所有）；`effect`（action 通知／undo／拆卸通知按序发生、答的就是那个 context effect 的 disposer、工厂失败与「空层的 action 失败」都不留层、通知抛错时这次插入回滚） |

`tests/suite.lisp` 里是 `mint-scope`（在一个宿主插件体里 `create-scope`，与上游的辅助件
同形）、`signalled-with`（按消息子串匹配，对应上游那两条按 `/cycle/` 与 `/already bound/`
匹配的失败用例，因为两个失败都没有独立的错误类）与 `fresh-key`（上游写成对象字面量
`{ name: 'outer' }`，这里是一个按同一性比较的列表，parts 让失败报告读得出来）。

### dsh.core.session（188 用例，1179 个 check）

上游十一个可移植的 spec 里，多数用例按 CL 的说法重写或合并，另外补了若干条只有本移植
才需要说清楚的（`+empty-object+` 的位置、`ignorable` 的合并、`session-next-seq` 的名字、
节点向量的同一性契约）。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/seq-ranges.lisp` | 5 | 六种形状往返（含空、单元素、百万级连号、非递增）；只把三段以上的连续段折成对；不施加「只属于持久化」的长度上限（1,000,001 个连号折成一对）；七种畸形展开各报其错（非数组、负数、单元素对、start > end、不递增、单条超上限、整段超上限） |
| `tests/request-header.lisp` | 11 | 规范化（空 tools 与空 adapterDefaults 变成缺席、有内容的原样保留）；逐字段比较（配置、两个 adapter 标记、工具顺序与内容、缺席与空工具等价）；`fold-request-header`（没有快照时答基线、取最新一份并跳过无关事件）；`request-context` 五条（任何记录之前是 NIL、种子日志首次读就折完、跨追加增量推进、两次读之间的一批一起折、答的是脱离日志的那一份） |
| `tests/types.lisp` | 27 | 两个位置构造器收非负安全整数、拒三种非法值；事件身份与日志偏移各司其职；fork 血统（孩子带上标记、`ownEvents` 只有标记一条、`isOwnSeq` 三个边界、新鲜会话没有血统）；子会话在继承标记之后追加自己的东西；四条构造期约束（缺继承切点、缺显式种子、三种切点与血统／日志长度不符、切点要重新校验）；头（脱离并冻结、拒绝畸形与不匹配、十三个标量字段各拒一次、保留不透明扩展字段、restore 路径不复制）；信封（九种非法固定字段、唯一的 `ignorable` 取值、`data: null` 与缺 `data` 是两回事、种子不连续、种子无 JSON 拼法、种子缺 marker、合法种子、种子快照脱离、显式空种子打标记而新鲜会话不打） |
| `tests/surface.lisp` | 43 | 来源引用（缺席／合法／覆盖完整可接受、非 surface 事件拒、assistant 的旧 chunk 引用拒、十种畸形各报其错）；工具结果重写（只改 content 可接受、跨多节点拒、指向非结果节点拒、改动 content 之外拒、改 callId 拒、改失败位拒、`meta` 数组按结构比较四种漂移各拒）；增量 manager（非零窗口按绝对序号折、按非零偏移校验重写、跨窗口头拒、与完整 fold 共享顺序与替换范围、fold 结果脱离、增量状态不留替换历史、与完整 fold 报同一个非法替换、候选失败时状态不动）；事件局部守卫（缺 marker 拒、非 surface 事件带元数据拒、八种非法 replace 形状拒）；类型守卫（四种可上 surface、origin 二分、log-only 与缺 marker 两者都不是）；派生（节点序、空 surface 无消息、增量接上新事件、种子重放一致、替换 splice、中段替换保序、区间替换保两端、两个端点找不到、start 在 end 之后）；替换计数；系统提示（node 0 受保护、后来的系统节点与「头不是系统消息」不受保护、系统节点投影成消息而空的不投影、种子里的系统消息角色与来源各拒一次） |
| `tests/repair.lisp` | 12 | 平衡与空日志都不补；只缺 turn／缺 step 各补一条；未记录启动的调用补 `TOOL_NOT_STARTED` 与其文案；已有结果的不补；step 已关的不补；只补仍然开着的那个 turn；多个未答调用按日志顺序补；记过 `tool/call` 的补 `TOOL_OUTCOME_UNKNOWN` 且带上 `sourceEventSeqs`；没有对应 assistant 条目的裸 `tool/call` 不补；合成事件沿用最后一个真实事件的时间并接着序号 |
| `tests/session.lisp` | 30 | 视图稳定（同一个 manager）；从日志派生（角色序、原始 attempt 不入历史、工具结果块）；两种 `turn/end` 原因往返；注入上下文与用户消息都是普通 user 内容；带身份的上下文消息原样保留；种子重放一致；种子边界（旧 header 缺 provider／model、header 不是对象、无关键载荷原样收、十种 assistant settlement 字段非法、恢复的 assistant 消息不复制、三种 header 生命周期标记非法、reasoningEffort 两种非法、四种 adapterDefaults 非法、九种消息形状各拒一次）；追加（十种无 JSON 拼法的载荷、缺 marker、三种非法 surface 元数据、非 surface 事件带元数据、追加快照脱离）；读日志（整份快照缓存到下次追加、单条读与半开区间）；派生缓存（与从零重放逐值相等、替换后重建、每次答新向量而消息共享、单事件投影与整份派生一致、不产出消息的事件答 NIL、header fold 缓存） |
| `tests/store.lisp` | 25 | 创建并发出两个事件；重复 id 与种子；stale 的 prepared 不能覆盖活的；prepare＋enter＋announce 三段各自的语义与幂等 detach；一个会话不能同时挂两个 store；重复 announce（含重入）；重入 detach 延到创建派发退栈；抛错的创建监听器回滚且同 id 可以再来一次；创建它的 fiber 被拆时会话跟着走；头（合成的、从 meta 取血统与委派、十三种非法 meta、非绝对 cwd 且不入库）；包含（`session/event` 监听器抛错后提交仍然成立且后面的监听器照跑、重入 append 被拒且不打扰后面的监听器、detach 延到追加发布走完、`session/disposed` 监听器失败逐个包含）；flush（无监听器答 NIL、有监听器答 T、第一个失败被抛出而其余照跑、未进入 store 的会话拒）；`session-preparation` 的释放只跑一次 |
| `tests/fork.lisp` | 11 | 空会话叉出空孩子并带血统；默认叉到最近的已完成边界且种子脱离（改孩子不影响父）；闭 turn 之后追加的 log-only 事件也在内；父有开着尾巴时仍可从更早的边界叉；六种 `turn/end` 原因都能当边界；父还活着时子继承的方括号被标记；五种非法边界；被改坏的活日志拒；未知／过期的 fork 源三种；边界落在开着的 turn 里（五种最后事件）；孩子 id 已被占用（且先于边界校验） |
| `tests/scoped.lisp` | 5 | 经 scoped context 进入的会话只路由给它自己的 scope 与祖先；无 scope 的会话只有全局监听器听得到；配对的拆卸通知复用捕获的那个 carrier；`flush` 也走 owning carrier；两个 scope 的 key 互不相同 |
| `tests/projections.lisp` | 5 | 没有解释器时必需事件被拒（append／fold／种子三条路径，且没有提交）；通用决策原子生效并可经脱离 fold 重放（拒绝的决策不留痕、只改消息不加节点、`replaceGeneration` 不动而 `contentGeneration` 动、durable 事件不变）；带绝对序号的窗口也用得上解释器；没提交的候选不留解释器；按 fiber 注册、重复注册拒、拆掉 fiber 之后所有派生都拒且投影表清空 |
| `tests/envelopes.lisp` | 14 | 同一批畸形载荷在五条入口路径（append／seed／restore／adopt／snapshot）上都要被拒，且报错要指明事件位置；合法载荷五条路径都收；嵌套扩展字段原样保留不被规范化；写明的 `header.system`（哪怕是 NIL）要拒；adopt 答的就是那个事件、snapshot 答等值的副本；seed 与 restore 上非对象的 config；四种畸形信封报错而不抛 TypeError；不认识的 `ignorable` 事件保留不透明元数据且不产出消息；五个已知的 log-only 类型即使带 `ignorable` 也要拒；系统消息的放置与数据保留；adopt 拒当前或未来的替换端点；adopt 只校验局部元数据；`prepare` 采用已拥有的恢复事件而不发布；被拒的 append 与 seed 都不发布任何东西 |

复核那一轮补的回归用例分别落在：`tests/seq-ranges.lisp`（浮点拼写的序号）、
`tests/request-header.lisp`（空对象不是记录）、`tests/surface.lisp`（无块的结果、写明的
null）、`tests/types.lisp`（JSON 布尔、五个标量写明 null、`ignorable` 写明 null）、
`tests/session.lisp`（范围夹取）、`tests/store.lisp`（元组分家、缺 inherited count、
写入侧就是布尔）。

`tests/suite.lisp` 里的脚手架比前几个包多，因为它们各自替掉一处上游有、CL 没有的东西：
`text-block`／`user-text`／`assistant-text`／`empty-assistant`／`tool-text` 五个消息构造器
（上游的 `createUserMessage` 一族在这里收成一行）；`append-user`／`append-assistant`／
`append-closed-turn`／`append-open-turn`／`last-event` 五个追加助手（几乎每条用例都要
「一个闭 turn」或「一个开 turn」）；`signalled-with`／`signals-p`／`fork-error-code`
三个失败断言（上游按 `toThrow(/…/)` 与 `toThrow(new SessionForkError(…, code))` 两种
粒度断言，这里对应「消息含子串」与「取出 code」两种）；`mount-store`／`store-of`／
`create-session` 三个 store 助手；`in-plugin`（在一个插件体内跑一段代码，docstring 写明
为什么插件里看不见兄弟插件的服务）；`event-name-p`（Cordis 按事件名的字符串做键，所以
跨包的同名符号能到同一批监听器，而 `eq` 比不出来）；`mint-scope`／`scope-key-of` 两个
scope 助手；`capture-logger-warnings`／`recorded-warnings` 两个日志助手（前者进函数先
清空，因为上游的 `vi.fn()` 是每个用例一个新的）。

### dsh.session.session-projection（29 用例，85 个 check）

上游一个 spec 文件、28 条用例、82 条断言，本移植一对一（28 条用例对 82 个 check），
另补一条钉 `keys` 过滤器「给了空表就是一个都不选」（3 个 check）。上游那些
`expect(…).toBe(…)` 与 `toEqual(…)` 在这里都是 `(is (same …))` 或 `(is (eql …))`。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/registry.lisp` | 29 | 初始化（精确的继承切点交给 live／restore／hydrate 三处的 `init`）；驱动（已注册单位过已提交事件、注册晚于事件时从整份日志懒建、空日志答 `init` 状态与 `asOfSeq` 为 -1）；变更 feed（校验过的视图与导致变更的 seq、同引用的 `apply` 不通知、没有监听器时不计算视图、首个视图发布且同引用被抑制、监听器缺席期间的状态变化之后重新发布、四状态 × 视图身份序列 × 基线 × 监听器掩码的 960 个场景、按会话独立）；注册（host-only 单位不发布、同键共享一个单位、最后一个注册者才释放、跨 stateVersion 拒绝共享、非整数与负数 stateVersion 被拒、disposer 移除键并允许重新注册、fiber 卸载时注册与监听器一起走）；快照（只服务客户端可见的、`keys` 过滤器）；checkpoint（每个单位一行带 stateVersion 与水位、答的是脱离副本）；冷读（`restoreFloor` 的锚点、`restore` 越过可用行折尾与版本不匹配时从 `init` 重折、后缀读与空尾、`viewCheckpoint` 零 I/O、host-only 状态在视图里缺席而 checkpoint 保留、schema 不再匹配的行被拒、行越过日志末尾被拒、视图违反自己的 schema 时立即失败） |

`tests/suite.lisp` 里的脚手架分四类：`same`／`signals-p`／`signalled-with` 三个断言
（上游用 `toEqual` 与 `toThrow(/…/)`，这里对应「逐元素比较」与「消息含子串」）；
`field`（读一个字符串键的对象，一行包住 `json-object-field`）；四个单位与它们的 schema
（`marks-unit` 的整值折叠、`count-unit` 的 host-only 计数、`stable-view-unit` 的
「状态变了但视图引用不变」、`cut-unit` 的 `init` 就是继承切点，schema 由
`schemastery:schema-object` 一族拼出，`.nullable()` 是
`(schema-union (list … (schema-const nil)))`）；`counting-view`（上游用 `vi.fn()` 数
视图调用次数，这里是一个闭包加一个 cons 计数格）；以及穷举那条用例的语料
（`+state-sequences+` 十五条、`identity-sequences` 按「已用过的索引或下一个新索引」递归
生成、`same-identities` 逐元素 `eq`、`sequence-name` 拼诊断标签）。

### dsh.core.system-prompt（73 用例，161 个 check）

上游三个可移植的 spec 共 79 条用例（含 `it.each` 展开）与 149 条断言。其中 6 条参数化的
（4 组 `complete`×`dynamic`、2 组畸形引用）在本移植里是两条用例内部的 `dolist`，所以
`(test …)` 形式是 73 个；check 比断言多 12 个，是那两条展开后每条各多几个。第四个 spec
（`invariant.spec.ts`）测的是不移植的伴生件。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/system-prompt.lisp` | 48 | 位次表（整数、唯一、相邻至少差十；上下文的位次唯一且整数）；可复用指令跨环境一致（两个环境各一次渲染，第三次只换 model）；内建段（环境段排在指引之后、插值失败报错、身份与 persona 的顺序、persona 为空时不渲染该段、可关掉身份、可关掉运行时上下文且不评估提供者也不接受瀑布添加、绕过 schema 的直接构造）；装配（按位次排段、同位次按名字、段文本提供者每次装配各求值一次、fiber 卸载撤走贡献、重复段名拒、非有限位次拒、重复与非有限上下文拒、变更监听器抛错时段／工具提供者／变量各自回滚、工具提供者在装配前快照、瀑布按序组合且拿到调用方的 context、不调 `next` 即短路、complete 段在瀑布之后恢复、多个 complete 段拒、一次装配的改动不泄漏到下一次）；渲染（丢掉空段、空上下文答空串、上下文插值、上下文插值失败归属到贡献者）；变更通知与拆卸（注册与拆卸各发一次、fiber 卸载清掉工具提供者、disposer 直接调用即移除）；变量（按装配上下文解析并记录「注册了但没值」、活的迭代、重复名与非法名拒、persona 里的引用也插值、四组 complete×dynamic 的字面文本、瀑布监听器可加变量、未注册变量的诊断列出已注册的、无变量时答 `(none)`、注册了但无值的诊断、畸形引用两种、孤立 `{{` 的字面处理、`{{constructor}}` 不认识、注册后即可用、替换进去的值不再扫描） |
| `tests/scoped.lisp` | 13 | 段（scoped persona 只遮蔽自己那个 scope、只有 scoped 的段只属于它且随 scope 拆卸消失、重复名按层报错且全局那条点名 `agent.ctx`、遮蔽发生在任一文本提供者求值之前）；变量（scoped 遮蔽同名全局、同层重复拒且拆卸后重 mint 干净、提供者在运行中替换自己时推迟到下一次装配）；上下文（scoped 遮蔽一个 scope 并随它清理、一个 scope 抑制全部上下文且拆卸后恢复）；工具提供者（只在自己的 scope 被询问、拆卸后不留残留且同 scope 重注册是新层、`toolOrder` 里被本 scope 限制掉的条目算正常缺席而拼错仍抛）；派发（`agent.ctx` 的装配监听器只塑形自己 scope 的装配） |
| `tests/tool-order.lisp` | 12 | 常量值钉一次；无配置时按名字字典序；与提供者注册顺序无关；配置的顺序（列出的位次 + rest 处按字典序）；未注册的工具名让装配失败（多个与单个、且列出已知工具）；提供者返回保留的 rest 名即失败（两种配置）；同名工具保持收集顺序（稳定排序）；规范化发生在瀑布之前而监听器追加的不再排序；装载时拒绝（空表、缺 rest 条目、重复工具名、重复 rest 条目）；直接构造也抛 |

`tests/suite.lisp` 里的脚手架分四类：三个断言助手（`same` 逐元素比较、`signals-p`、
`signalled-with` 按消息子串匹配——上游那 149 条断言里绝大多数是 `toEqual` 与
`toThrow(/…/)`）；装配读取助手（`section-names`／`section-texts`／`tool-names`／
`context-records`／`variable-value`／`variable-names`，以及 `contributed` 把内建段摘掉）；
驱动助手（`mount`／`load-plugin`／`assembled`／`add-section`／`add-context`／`add-tools`／
`add-variable`／`suppress-context`，其中 `load-plugin` 把 fiber 记下的装载错误重新抛出，
理由见第七节）；以及 scoped 那两个（`mint-scope` 经一个声明了依赖的插件铸 scope，
`scope-key-of`）。位次名与上游的一个字符串拆成两处拼法，`order-name` 把关键字拼回上游的
`TOOL_BASH` 那种写法，可复用指令那条用例因此能一字不差地断言整段提示词。

### dsh.session.session-format（24 用例，123 个 check）

上游四个 spec 共 22 个 `it` 加 2 个 `it.each`，本移植 24 条用例，参数化的两处是各一条用例
内部的 `dolist`。上游源码里 94 处 `expect` 与这里的 123 个 check 不是一一对应：`toMatchObject`
的部分匹配在这里拆成逐字段断言，一处变三到四条。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/filename.lisp` | 2 | 零代不带世代分量而后续带 `.vN`（三处拼法、三种非法值）；只解析规范的原始世代名（三处合法、七种非规范） |
| `tests/json.lisp` | 4 | 拒绝 JSON 存不下的值（八种，带标签的拒绝文案）；脱离副本保留重复出现的非环值与字符串键；拒绝非法标量坐标、环与自定义原型；拒绝非对象的头快照 |
| `tests/chain.lisp` | 8 | 当前输入绕过相邻阶段（`createStage` 一次都没调）；组合一个相邻阶段与其头部转换；拒绝非法声明与不完整的链构造（六处）；组合「继承切点由正文推导」的阶段（`sourceKind` 为 `:transformed` 且只建一次）；拒绝更新的输入与版本不对的头部；阶段失败归为 unsupported 且显式拒绝原样透出（六种失败）；收集器把紧凑 run 展开成事件；校验每一条相邻目标头部与最终的当前头部 |
| `tests/catalog.lisp` | 10 | 分类头部并经编译链恢复物理行；当前行不经迁移地恢复且逐条编码记录；迁移后的目标校验失败归为 unsupported（两种抛出值）；保留当前校验失败与显式的迁移拒绝；拒绝答非当前头部的编码器；拒绝重复、缺失与超前的 codec 声明；保留不受支持的头部与迁移失败；迁移头部拒绝归为 unsupported 而当前损坏归为 malformed；强制解码器、阶段与恢复器的生命周期结果（五处）；展开未被处理的紧凑 run |

`tests/suite.lisp` 里的脚手架分四类：三个断言助手（`same` 逐元素比较、`signals-p`、
`signalled-with` 按消息子串匹配、`signalled-condition` 拿回条件本体以比较身份）；头部助手
（`with-version`、`with-seeded` 就是上游那两个对象展开）；声明助手（`edge` 是 `edge()`，
`codec` 与 `current-encoder` 是上游那个「同时是 codec 与 encoder」的对象拆成的两个结构体，
`identity-migration-stage` 带 `&rest overrides` 以复现 `{...identityStage(n), finish: …}`
的「后面的键覆盖前面的」——CL 的关键字实参取最左的那一个，所以覆盖项要放前面）；以及
`chain`／`catalog`／`restore`／`restore-with-version` 四个驱动。上游的 `discard` 上下文
（两个空方法）没有对应物：这里传一个收集器、不看它的内容，就是「不在乎」。

### dsh.session.session-persistence（18 用例，61 个 check）

上游一个可移植的 spec（`storage-contract.spec.ts`），18 条用例、56 处 `expect`，本移植
一一对应，61 个 check 里多出来的 5 个是「同一个条件既查消息又查字段」拆成两条的地方。
`tests/contract.ts` 与 `tests/live-write-contract.ts` 两个共享契约执行器不移植，理由见第六节。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/storage-contract.lisp` | 18 | `assertStoredId`（接受绑定的头部、不匹配时点名两个 id）；`assertVersion`（接受当前版本、拒绝更新的版本并带上升级方向与工件位置、拒绝更旧的版本且没有位置后缀）；拒绝文案的方向（更新与更旧两处逐字）；`validateStoredEvents`（就地采用并答同一个向量、采用合并扩展的 `turn/end` 理由、在采用任何东西之前拒绝未知事件类型、保留被写作方标记为 ignorable 的未知类型、拒绝退役的 `request/header` `fallback` 理由而接受当前头部、把记录校验失败包成带 cause 的 corruption、让采用阶段的格式拒绝原样透出）；`materializeAppendBatch`（脱离的无损 JSON 快照、拒绝每一种非 JSON 值）；`assertContiguous`（正好接在游标上的批次、陈旧批次与中间缺口的报错文案）；错误词汇表（六个生命周期条件加 corruption 的消息、字段与 cause）；`SessionPersistenceRevision` 不改动后端令牌 |

`tests/suite.lisp` 里的脚手架分三类：四个断言助手（同上）；`meta`／`meta-with-version`
（上游 `contract.ts` 里那个共享助手，夹具本体不移植所以先写进套件）、`+location+`（一个
变量，因为用例按身份比较它）、`user-message` 与 `turn-event` 两个语料构造器；以及
`run-tests`。

### dsh.core.agent（33 用例，103 个 check）

上游四个 spec 共 44 条用例，可移植的 33 条一一对应；不可移植的 11 条（`agent.spec` 4 条、
`agent-initiator.spec` 7 条）与两个整文件（`verify-export-jsdoc.spec.ts`、
`invariant.spec.ts`）的理由见第六节。断言数不是一一对应的：`toEqual` 在这里是
`deep-equal-json`，`toMatchObject` 是本套件的 `matches`。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/consumed-work.lisp` | 11 | 没消耗任何工作的日志答「没有账」；进入过模型步的最后一轮；取走输入后未进任何步就失败／被停的轮；没有取走任何输入的轮（停／失败／被拒）；被 pre-step 拒绝丢掉的已取输入；被自己清空的取用；没有开着的轮可归的取用；最后一轮之后被取消掉的工作（`droppedUnrun`）；替换而非丢弃；后一轮吸收更早的丢弃 |
| `tests/model-selection.lisp` | 4 | 一起快照提示词变量与请求路由、然后拆掉监听器（含「装配后的第二次切换只影响下一步」与「空 effort 清掉继承的 effort」）；同 provider 与跨 provider 的路由变更都按**装配值**发通知；初始、同路由、只改 effort、被拒、已中止、已拆掉六种都不发；空的无调用决策保留而空的工具续接发通知 |
| `tests/agent.lisp` | 13 | 精确入册、发生命周期事件、随 owner 拆卸注销；id 与会话 id 不一致即拒；运行时创建者归属与注册顺序分开；创建监听器抛错时回滚并配对已投递的创建；创建失败回滚且每个拆卸监听器失败都被兜住；入册与宣告分开且陈旧的 detach 删不掉替换者；创建监听器请求的 detach 推迟到该次派发收束；emit 的同步抛错逐个兜住；serial 派发带上融合的 agent 主体；载荷自带 `agent` 字段时仍以注入的主体为准；工厂缺失即拒且经调用方 context 委派；运行时 parent 留在 options 里与调用方 context 分开；第二个工厂被拒且槽随 owner 清空 |
| `tests/initiator.lisp` | 5 | 没有发起者时报 NIL 而 require 抛；边界原样保留同步返回值；嵌套与显式清空后父边界恢复；同步抛错后父边界恢复；拆卸后拒绝新边界并让保留的引用失效 |

`tests/suite.lisp` 里的脚手架分四类：`same`（`deep-equal-json`，即上游的 `toEqual`）与
`matches`（`toMatchObject` 的对应物，逐键递归；它自己的键查找必须按 `cddr` 步进，
理由见第七节）、`signals-p`／`signalled-with`／`signalled-condition` 三个断言助手；
日志助手（`capture-logger-warnings`／`warned-about-p`，与 `credentials`、`settings` 同形）；
夹具（`stub-agent` 是「只给注册表读的两个成员、其余取默认」的子类、`stub-factory` 记录每次
调用、`boot`／`booted`／`agents` 三个驱动，以及 `message`／`accept`／`claim`／`cancel-pending`／
`stepped-turn`／`turn-ends` 六个语料构造器——它们就是上游 `consumed-work.spec.ts` 里那六个
助手，因为两份 spec 都要按同样的方式写日志）。

### dsh.ptc-runtime.ptc-runtime（9 用例，44 个 check）

上游两个 spec 共 9 条用例，一一对应。断言数不是一一对应的：`toEqual` 在这里是
`deep-equal-json`，`toThrow` 一族是 `signals-p`／`signalled-with`。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/reserved.lisp` | 4 | 绑定全局表覆盖每个后端自有的槽（`console`、`__dsh_main__`、`__builtins__`、`__name__`、`__debug__`）而不误伤 `tools`；错误成员表覆盖 JS 的 `Error` 三个与 Python 异常协议的三个而不误伤 `code`；dunder 形只匹配 `__x__`（`_private` 与 `name` 都不算）；可移植保留字表是 ECMAScript 与 Python 的并集 |
| `tests/service.lisp` | 5 | 以服务名注册并提供抽象 API（两个抽象描述符 + 三个带默认值的取值器，默认值一并钉住）；失败的运行是已解析结果上的一个错误字段、绝不是信号；预先已中止的 signal 报成中止失败；提供者 fiber 释放后服务消失；同一 context 里的第二个实现被拒 |

`tests/service.lisp` 里的脚手架是 `stub-runtime` 一个类：它记录收到的规格、按声明顺序
调用每个绑定一次算作「执行」，并让用例脚本化结果。它实现了两个抽象描述符与两个抽象方法，
所以同时是「一个后端最少欠什么」的示范。`tests/suite.lisp` 里是 `boot`／`runtime-of` 两个
驱动与 `callables`／`namespace`／`%without` 三个语料构造器——`callables` 造的是 `EQUAL`
哈希表而不是 plist，因为键是程序自己拼的任意字符串，所以接缝自己的契约写着 `__proto__`
与 `constructor` 是普通条目。

### dsh.sandbox.sandbox-policy（17 用例，43 个 check）

上游 `policy.spec.ts` 是 15 条 `it` 加 1 条 `it.each`（三个模式），本移植把那条 `it.each`
合成一条走词汇表的用例，另加 1 条本移植自己的用例（理由见第七节）。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/policy.lisp` | 17 | 部署默认值：进程 cwd 下的 read-only、绝对执行世界根原样保留、相对根在装配处被拒、词汇表外的模式在装配处被拒；按会话解析：无 agent 的调用拿到部署策略、每个会话模式与 cwd 一起解析而不动回退值、经 symlink 再 `..` 的 cwd 词法拼法原样传递（本移植新增）、已批准的模式压过会话模式而保留它的根、会话没有 cwd 时用配置的根、子 fiber 释放时服务与 context 贡献一起拆掉；请求期贡献：三种模式各自渲染出精确的策略文本且不含能力清单、TMPDIR 变化下渲染出的提示词逐字节不变、下一次装配反映最新的持久开关而其余情况逐字节不变、从会话日志重建续跑策略且无 agent 时省掉诊断；`sandbox/mode` 会话套件：`+sandbox-modes+` 列出每个模式供广告与校验、`sandboxMode` 投影折叠到最后一次切换（没有切换时为 null）、`set-sandbox-mode` 每次切换恰好追加一条 `sandbox/mode` 事件 |

`tests/suite.lisp` 里的脚手架分四类：`signals-p`／`signalled-with` 两个断言助手；
`with-tmpdir`（设／清 `$TMPDIR` 并在结束时还原，包括「原本就没设」这个状态）与
`make-scratch-dir`／`remove-scratch-roots` 两个临时目录夹具（后者在 `run-tests` 里收尾）；`load-plugin`／`mount-registry`／`mounted`／`prompt-mounted`／
`policy-of` 五个挂载驱动——`load-plugin` 要 `fiber-await` 才能把 Cordis 记在 fiber 上的启动
失败重抛出来，而 `mounted` 刻意不挂系统提示词，因为「一个部署可以不渲染策略而仍然执行它」；
以及 `new-session`／`test-agent`／`agent-for`／`assemble-for`／`context-entry`／
`policy-context` 六个语料与读取助手（`test-agent` 是只补上本模块真读的那两个成员的子类，
上游那里是把一个对象字面量 cast 成 `Agent`）。

### dsh.sandbox.sandbox（30 用例，100 个 check）

上游四个 spec 共 30 条用例（`vocabulary` 3、`escalation` 11 加 1 条 `it.each`、`roots` 4、
`diagnostics` 7 加 4 条 `it.each`），一一对应：三处 `it.each` 各合成一条走词汇表或循环的
用例。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/vocabulary.lisp` | 3 | 结构化错误码是消费方据以路由的身份（`typep` 三重 + 类名 + code）；消息点名被拒的模式与操作员的逃生口（装 bubblewrap、Landlock 内核、sandbox-exec、ACL 受限令牌，否则改用 danger-full-access）；执行期才发现失败时消息带上 runner 细节 |
| `tests/escalation.lisp` | 12 | 严格加宽阶梯（read-only 可到两者、workspace-write 只到 full-access、full-access 没有行）；目标枚举是封闭集且不含 read-only；参数配对的三种拒绝与两种接受；拒绝标记与提示标记的逐字文本；批准后返回请求的模式并经审批器带上审计理由；重复当前模式无需审批（连审批器与 agent 都不需要）；更窄或不受支持的目标不审批直接 fail closed；审批服务缺席与 agent 缺席各报不同的逐字文本；三种非授予结局各自的逐字文本；封闭联合之外的结局触发穷尽性守卫 |
| `tests/roots.lisp` | 4 | 解析符号链接（既有的路径答真实路径、链接自身的拼法不是答案、目录的规范拼法不带尾分隔符）；解析不了时原样返回拼法（保守——在它存在之前匹配不上任何东西）；read-only 什么都不给；workspace-write 给工作区根加平台临时区，规范化后去重 |
| `tests/diagnostics.lisp` | 11 | 已证实的可执行类 spawn 码归因到 argv[0]（cwd 歧义先排除）；未证实的码保持普通；分类前要求 cwd 可用（绝对／裸／相对三种 runner 拼法各一条，外加一个「路径是文件不是目录」）；资源类、非 spawn、程序不匹配与不成形的失败都拒（含 syscall-only 形状、`undefined` 与 `null` 两种缺席）；只接受能识别确切 runner 程序的 syscall 与错误路径事实（含带空格的路径）；空白签名的致命行被忽略而不把出口状态或通知文本当证据；被忽略的空项旁边的有效签名仍然有效；landlock 规则要求出口 125 加一条非通知的致命行并返回那条原行；已知与未来的 landlock 致命诊断都 fail closed（七种）；干净或信号出口被忽略而无闸门的致命规则被接受；拒绝签名只在失败出口上匹配 |

`tests/suite.lisp` 里的脚手架：`make-scratch-dir`／`make-scratch-path`／`make-scratch-dir-name`
三个临时路径夹具加 `remove-scratch-roots` 收尾（上游的 `afterAll`），`signals-p`／
`signalled-with` 两个断言助手。`tests/diagnostics.lisp` 另有 `spawn-failure`（造一个 Node
spawn 拒绝的 plist，`:ABSENT` 表示键不在）、`cwd`、`*runner-forms*` 与 `landlock-rule`。

### dsh.interaction.user-approval（32 用例，94 个 check）

上游 `approval.spec.ts` 的两个 `describe`（`ApprovalService.request` 20 条、`approval policy`
12 条）共 32 条 `it`，一一对应；`invariant.spec.ts` 整文件不移植，理由见第六节。断言数不是
一一对应的：对象是 plist，所以 `toEqual` 是 `equal` 加逐字段断言，值里的向量要 `equalp` 或逐
元素比较；`toThrow` 一族是 `signals-p`／`signalled-with`。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/approval.lisp` | 32 | 请求路径（20 条）：空闲时拒绝且一个字都没落盘；闭合的轮不满足「审计对必须被轮包住」的前置；无人监听时 fail closed 到 `:unavailable` 而审计对仍落且两半 id 一致；省略缺席的可选字段（asked 只有 `:id` 与 `:tool-name`）；同一份 request 对象被借用做 scoped 派发；asked 与 decided 的观察者在 append 之后抛错各被兜住（请求照样返回，warning 走 `core/session` 的通道）；append 失败（数据不可 JSON 化）传播出去；第一个给出词汇表内应答的监听器胜出；不调续延的监听器不算应答、调了才委派给 fail-closed 默认；global 与匹配 agent 的 scoped 监听器都收到且顺序是 `global:A`／`scoped:A`／`global:B`／`scoped:B`；carrier key 精确到请求的那个 agent；抛错的应答者与词汇表外的应答者都归一成 `:unavailable`；已 abort 的 signal 直接 `:cancelled` 且不问任何人；问题期间 abort 胜出（监听器里 abort 后返回 `:allowed-once`，拿到的仍是 `:cancelled` 且 decided 只一条）；abort 后迟到的拒绝被丢弃；signal 从不 abort 时答原值；每次请求新 id；已释放插件的监听器掉出链。策略折叠（12 条）：折叠取最后一条 `approval/policy`；词汇表外的 policy 在 append 之前被拒；无 schema 构造默认 `:ask`；同步抛错的应答者；`:never` 配置不咨询任何应答者而审计对照落；注册在服务之前的应答者也让门先决；`:prepend` 到链头的应答者也绕不过 `:never`；会话覆盖双向压过配置默认；活切换排入下一步（注入一条用户消息，内容与 source 逐字段断言）；贡献完整的当前策略作为 cache-safe context；反映最新的持久开关且字节稳定；服务释放后 context 贡献消失 |

`tests/suite.lisp` 里的脚手架分四类：`signals-p`／`signalled-with` 两个断言助手；
`load-plugin`／`mounted`／`approval-of` 三个挂载驱动（`load-plugin` 要 `fiber-await` 才能把
Cordis 记在 fiber 上的启动失败重抛出来，与 `sandbox-policy` 的同名助手同形）；`open-session`／
`agent-for`／`request-of`／`approval-events`／`event-types`／`last-event`／`policy-entry`／
`policy-context` 八个语料与读取助手（`agent-for` 用 `:inbox nil :ctx nil` 造一个只补上本模块
真读的那几个成员的对象）；以及 `recording-agent`（覆写 `agent-inject` 记录每次注入）与
`capture-logger-warnings`／`recorded-warnings`／`warned-about` 一组日志助手。
`policy-entry` 与折叠用的两个句子常量都在测试里**字面拼写**而不从模块读，正如上游自己的用例
（理由见第七节）。

### dsh.core.tools（226 用例，2005 个 check）

4c-2a 的 schema 层对应 `json-schema.spec.ts` 与 `schema.spec.ts`：前者 25 条 `it`（子集 13、
值校验 12）里 22 条可移植，后者 10 条里 6 条可移植，另补 2 条钉本批导出的两个契约。丢弃的 7 条与
三处改写的形状见第六、七节。

4c-2b 的 codegen 层对应 `ts-types.spec.ts` 与 `py-types.spec.ts`：前者 11 条 `it` 一条不落；
后者 53 条里丢掉 1 条（按大小写表派类名，两份引擎的表在它的码点上不一致），其余 52 条落地，其中
3 条按本移植的模型改写（大小写是单字符映射、类名上限数的是字符、孤立代理走写出的 well-formed
stringification）。丢弃与改写的理由在第六、七节，也写在两份测试文件的注释里。

4c-3 的运行期层对应五份 spec：`tools.spec.ts`（143 条 `it`）、`ptc.spec.ts`、`scoped.spec.ts`、
`execution-mode.spec.ts`，以及 schema 层的 `properties.spec.ts`（性质测试）。落地 133 个用例 /
1532 个 check；丢掉的三类（取消赛跑、对象模型探针、类型层）在每份测试文件的文件头逐条点名，理由在
第七节。`execution-signal-types.spec.ts` 整份不移植（第六节）。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/json-schema.lisp` | 22 | 子集（11 条）：每一个 JSON 根与每一种受支持节点；对象根守卫只在需要它的消费者那里；非 schema 节点／未知类型／type 数组三种拒绝；oneOf 的词汇表与最少分支数（`cannot declare both`、`beside oneOf`、分支内的非法类型按路径报出）；七个未支持关键字与四处放错位置的关键字；一次报出全部独立违规；object 的 properties／required 名／openness；标量 enum 与 const 的类型相符（含 const 必须在 enum 里，`-0` 那条按偏离反向钉）；标注的类型与无损 JSON（函数、比率、非有限数、哈希表、环五种载荷）；环与奇异结构被拒而兄弟复用被允许（含符号键的节点）；五千层 oneOf 的深度。值校验（11 条）：四种根；错的标量与有损数字；enum 与 const 一起生效（含 `["a","b"]` 的文本）；对象必填、嵌套与开放默认；`("x" . nil)` 算「有值」而不算缺席；按 index 逐项校验与有损数组；exactly-one 的 oneOf（含重叠报 matched 2）；五千层 exactly-one 的深度；无约束 schema 只收无损 JSON 值；`toString`／`constructor` 这类名字按键查（含空 properties／required 读成缺席）；`assertNever` 的兜底 |
| `tests/schema.lisp` | 8 | 作者 DSL（6 条）：每一种根与 author-only `json` 节点的编译（含 `{}` 与空参数表编译成 `+EMPTY-OBJECT+`）；隐式参数根保持开放而显式的 openness 被保住（含嵌套对象的 `required` 归属）；运行期伪造的作者形态逐条被拒（缺 openness、单分支 oneOf、类型不符的 enum、`required: false`、无 JSON 拼法的 default、items 上带 required、items 不是对象、未知键、type 与 oneOf 并存、oneOf 不是数组、enum 不是数组、`{}`、NIL、符号键的参数表、类型化向量当 enum）；环的作者 schema 两种（items 指回自身、properties 指回自身）；五千层 oneOf 的编译与层数逐步走回来；字面名为 `__proto__` 的参数照旧是数据。参数校验器（2 条）：`validateArgs` 的六条诊断（含空路径报 `"arguments"`、属性名不进点号）；`ToolArgsError` 的码、violations 与文本 |
| `tests/ts-types.lisp` | 11 | `json-schema-to-ts`（5 条）：每一种统一 schema 构造的映射（七种 type、enum／const、oneOf、数组、对象开放与闭合、`{}`）；带 required／可选键、嵌套形状与逐属性注释的对象；不支持或敌意的输入降为 `unknown` 从不抛；描述里的 `*/` 被拆开；五千层 oneOf（前缀与长度）。整节（6 条）：按字典序声明工具、外来名用引号作键（含 `ToolArgsMap`／`ToolOutputMap`／`ToolName`／`ToolCallError`／`run_code` 各片段与顺序）；两个必填调用参数都被点名；生成的绑定留在 `run_code` 程序内；只为声明能接受的 `bash` 出示例（七种不该出的形状）；同一工具集与输入顺序／重复无关且逐字节相同；空工具集出空声明 |
| `tests/py-types.lisp` | 52 | 上下文无关的 `jsonSchemaToPy`：DSL 子集的映射；敌意输入降为 `Any` 从不抛；借 JSON 写出的转义（NUL、孤立代理、裸引号、尾反斜杠、裸换行）；NEL 与 LS／PS 原样通过；超出安全范围的整数按精确位数（含整值浮点 `1e21`）；上下文无关的对象 oneOf 降为 dict 联合；开放空对象降为 dict。`renderToolsSdkPy`：方法／外来名／保留字的名与注释行、`from typing import`；必填是普通字段、可选是 `NotRequired` 且带逐字段注释；非字母头加 `Tool` 前缀；无 `required` 数组时全可选；对象里的 enum 变 `Literal`；一层嵌套对象各自成 `TypedDict` 且先于父类声明；oneOf 的对象分支成命名 TypedDict 的联合；同一类基加计数后缀；上限保证单字段深链线性；兄弟占位时跳过已用后缀；保留字工具的 TypedDict 仍被引用；字段名不是合法属性时整只对象降为 dict；软关键字字段保留；非 ASCII 字段与派生类名；NFKC 不稳的字段名降级；U+200C 在尾部合法、在头部被拒；NFKC 不稳的工具名走下标；astral 类名按字符数封顶；`Tool` 前缀的接缝也要归一；两段各自稳定但拼接后组合的类名归一；折叠冲突走计数；oneOf 对象参数两侧都命名；闭合空对象成空 `TypedDict`；开放对象标 in-band 说明、闭合空对象 `pass`；docstring 与字典序；docstring 在自己方法体第一句；下标条目与方法按名字混排；输出与输入顺序／重复无关；空工具集的 `pass` 与最小 import；无描述时不发 docstring 也不发注释（含纯空白描述）；深数组链按括号上限封顶；恰在上限内的一片精确且每个字段重启层数；参数注解这个最坏位置的封顶（含 3 个 union 的脊柱与对象祖先）；十万层 oneOf 线性；六万层 oneOf-of-object 线性且类名有界；超长工具名的类名封顶；只有下标条目的工具集出 `pass`；名字会被 mangle 的对象降级（dunder 形除外）；`__debug__` 字段的对象降级；下划线开头的工具名一律走下标；工具名经同一个写出转义（孤立代理成 `\ud800`）；描述里的引号与反斜杠转义；不可打印控制字符的转义（NUL／bell／DEL／C1／NBSP／零宽／NEL）；孤立代理（高、低，以及合法对原样） |
| `tests/tools.lisp` | 74 | 注册与投影（6 条）：一份定义注册后在 `schemas()` 与 prompt 组装里同时可见；投影丢掉宿主回调（`execute`／`finalizeContent`／两个 presenter／`output` 五个都点名）；投影丢掉 `timeoutMs`；一次普通调用连内容带 observer 一起钉；presentation meta 从规范值投影；无 projector 时不带 `meta`。输出契约与 projector（10 条）：meta 答出无损非数据算一次失败调用；快照非内容字段时发现的错误仍过 finalizer；抛错的 finalizer 只跑一次；裸注册必须声明 output（缺 render 也算）；有损与 schema 不符的 body 值在 post-execute 之前被拒；body 快照抛错归为 INVALID_TOOL_OUTPUT；render 抛错；meta 抛错；内容替换时 value 与 meta 不动；value 替换后两个投影都重算。post-execute 决策（6 条）：block 成无值失败；替换 value 不凭空造 context；非 JSON 的失败投影收成安全错误；失败结果不许替换 value；工具消失后替换 value 失败；wrapper 写回的失败元数据与 context 被规范化；wrapper 的成功规范化在工具消失时失败；meta 只在顶层调用上算；嵌套的 concludeTurn 搭在嵌套结果上。失败与 pre 门（4 条）：未知工具与抛错工具都答 isError；`ToolNotFoundError` 的文本与码（含 reachableFrom 那条）；pre-execute 的 deny；deny 带上结构化 info。经 approval 的 ask（7 条）：`allowed-once` 派发并转发 ask 各字段（含审计对落在请求会话里）；`rejected`／`cancelled`／`unavailable` 三个原因；无 agent 的调用不问；非规范返回值收成 isError。post-execute 与 deferred context（6 条）：内容替换；block 带上 corrective feedback 与 context；finalizer 在管道归一之后跑并看到完整结果；finalizer 答 NIL 保留内容；body／wrapper／post-policy 三段 context 按序；body 抛错时 context 留下、外层被 block 时丢掉。五段瀑布（9 条）：pre／body／post 的顺序两次；pre 的 deny 短路掉 execute；抛错的工具在 wrapper 看到 `next` 之前就已归一；wrapper 可以不调 `next` 直接短路；wrapper 给已 abort 的信号时跳过 dispatch；dispatch 之后归还 caller 的信号；跨 dispatch 的缓存结果会重新校验；wrapper 的额外 context 被保留；三个监听器各自抛错的兜底；pre 阶段抛 harness 错误时 info 被保住。注册拒绝与 disposer（7 条）：投影是快照不是注册表对象；两千层参数照样快照；裸注册的参数不是无损 JSON 时投影报错；timeout 非正／非有限被拒；重名被拒且 fiber dispose 会撤销注册；`register()` 答可调 disposer（幂等）；`tools/change` 监听器抛错时回滚条目。定义构建器（5 条）：`defineTool` 往返；裸 JSON Schema 定义直接可用；非 Error 抛出值的消息（带 `:message` 的 plist 与纯文本）；模型传错参数时答 violations；`ToolArgsError` 的码与列表；裸注册不受 `defineTool` 校验；timeout 挂上／省略／三种拒绝；两个 presenter 的接线与软校验。查找（1 条）。规范取消（4 条）：显式 `:cancel` 映射到 before-dispatch；已 abort 的调用不进管道且只发布一个结果；实参物化失败赢过已 abort；body 观察到取消后工具自己的失败仍被保住 |
| `tests/scoped.lisp` | 20 | 作用域注册（4 条）：作用域工具只对该作用域可见可执行（含「不可见与不存在无法区分」）；同名时作用域遮蔽全局且与注册顺序无关；同层重名被拒（全局那条点名 `agent.ctx`）；dispose 作用域撤销注册。`restrict()`（5 条）：掩掉全局、事后并入作用域本地、视图与执行一致；快照过滤器对之后注册的全局也生效；多条按交并各自独立解除；过滤器值在注册时编译（调用方之后改自己的列表无效）；无作用域调用／空过滤器／不继承的名字三类报错。跨祖先层（3 条）：过滤子作用域**继承**来的工具；子作用域自己的注册不受自己的过滤器影响；祖先的过滤器管到它下面每个作用域。作用域派发（8 条）：agent.ctx 的 pre 监听器只管自己的 agent（且从不管无主体的调用）；作用域守卫在 pre 之后生效且各自独立解除（含 prepend 的监听器无法绕过单调解）；全局守卫的单调组合；运行时注册的守卫被同一趟读到；同一代里被替换掉的守卫延后生效；一次调用共享一个 token 与一份物化实参；有损实参被归一且只发布一个作用域结果；`tools/result` 观察者抛错不影响调用结果 |
| `tests/execution-mode.lisp` | 9 | 只有显式答 T 的分类器才算 parallel；没声明分类器的工具是 exclusive；未知工具是 exclusive；分类器按实参拒绝时是 exclusive；`defineTool` 校验失败的实参算 exclusive 而不抛；裸注册的分类器抛错算 exclusive；裸注册答真值非布尔算 exclusive；裸注册拿到的是解析后的实参本身；分类器不进模型可见投影 |
| `tests/ptc.lisp` | 24 | 模式与呈现（6 条）：native 模式下没有 transport；ptc 模式下视图仍知全部名字而投影只剩 transport；both 模式两者都有；ptc 下模型直接调用只能点名 transport（带路线提示）；嵌套子派发绕过塌缩；transport 名在注册与限制两处都被保留。两个 prompt 段（4 条）：塌缩段只在 ptc 下陈述规则；SDK 段按已加载 runtime 的语言出声明（TS／Python 两种）；对自选 native 的 agent SDK 段为空而部署视图仍有；`presentAs` 只改自己的工作域视图、第二次声明冲突、无作用域调用报错。配置错误（2 条）：ptc 模式没有 runtime 在组装时报错；runtime 的语言没有 renderer 时被拒而不猜。`run_code` 的 schema（3 条）：flavor 按 runtime 语言；controls 按 runtime 能力（不封锁也不报预算时两个都不广告）；预算与升级目标按 runtime 自身（含关键词词汇表跨到字符串 enum 那一处）。执行（5 条）：空白 description 与不支持的 `timeoutMs` 被拒；只给 `sandbox_permissions` 不给理由被拒；节目按规范输出返回（含 sandbox 缺席）；logs 与 sandbox 结果被渲染；被拒的 sandbox 结果带上升级指引；程序失败变成 CODE_RUN_FAILED 并带上捕获输出。子派发（4 条）：每次子派发记下 start／settle 两半（含 `subCallId`／名字／参数）；带图片的子派发结果变成 deferred context；失败的子派发以抛错到达程序且只带消息；dispatch 顺序 |
| `tests/properties.lisp` | 6 | 六条性质，每条 200 次迭代（每次从 `+PROPERTY-SEED+` 加迭代号重新播种，失败报出迭代号）：编译结果的 `required` 逐层等于 spec 里 `required: true` 的名字集合（含嵌套对象递归）；转换对任何 spec 都不抛（最深三层）；`validateArgs` 对任何 spec 与任何输入都不抛（输入池含比率、函数、哈希表、无穷、容器）；**满足 spec 的生成实参必过** `validateArgs`（这是 DSL 与校验器的组合性质，两侧对着同一份 spec 互检）；删掉一个必填键必被拒且报出该名字（空下来时是 `+EMPTY-OBJECT+` 而不是 NIL）；非对象的顶层必被拒（七种非对象） |

`tests/suite.lisp` 里是共用的辅助件：`same`（`deep-equal-json`，因为编译结果要比整份结构而键序
不是身份）、`field` 与 `stated-p`（wire 对象的读取与「有无」）、`signals-p`／`signalled-with`／
`signalled-condition`（`toThrow` 一族）、`violations-of`（上游同名助手：取出条件的 violations
而不是消息）、`accepted-p`／`asserted`／`validated` 三个入口助手，以及 `+non-finite+`（SBCL 造
NaN 会 signal，故用无穷代替）与 `a-ratio`／`a-cycle` 两个「没有 JSON 拼法」的语料。4c-2b 又加了
codegen 层要用的几件：`tool` 与 `described-tool`（一份 SDK schema 与「描述同时落到 docstring 与
字段注释」的夹具）、`has`／`lacks`（`toContain`／`not.toContain`）、`text-occurrences` 与
`index-of`（计数与定位，用来钉顺序与括号数）。4c-3 又加了运行期那一层要用的：`plist-keys` 与
`put`（wire 对象是多键 plist，`GETF` 比较两个字符串用 EQ，所以改写一个成员要走 `put`）、
`mounted`／`load-plugin`／`registry-of`／`tool-signal`、三种工具夹具（`string-tool`／`raw-tool`／
`content-tool`）、结果读取的四个助手（`call`／`content`／`text-of`／`ran`）、失败身份的
`error-info`／`error-code`、context 的 `note`／`note-texts`、作用域的 `agent-key`／`mint-scope`／
`mint-child-scope`／`scope-names`，以及 `scripted-runtime` 与 `stand-in-of`／
`scripted-runtime-set-program`／`bound-spec`／`ptc-session-events`——`run_code` 的用例都由这个
stand-in 驱动（本仓没有 PTC 后端），它把自己的六个成员都实现了。性质测试的随机源与生成器不进
`suite.lisp`，留在 `tests/properties.lisp` 里：只有那一份文件用它。

### dsh.core.agent-tool-presentation（7 用例，13 个 check）

整份 `agent-tool-presentation.spec.ts`（131 行）的 7 条 `it` 一条不落，落成 `tests/presentation.lisp`。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/presentation.lisp` | 7 | 静态 inject 恰是 `['tools']`（不含 `ptcRuntime`）；ptc 行只让自己 agent 看 `run_code` 且 SDK 段含 `echo`、native 行仍看 `echo`；both 行两种形态并列；row dispose 后回到部署默认（`echo` 且无 SDK 段）；没有 runtime 时行停在那里、`ptcRuntime` 不可见且视图不变；runtime 到位后立刻生效；不带模式的 row 被拒（`schema-validate` 点名 `$.mode missing required value`，且挂载失败） |

`tests/suite.lisp` 里的夹具：`host`（挂 `system-prompt`／`tool-runtime`／可选 stub runtime 并注册
一个 `echo`）、`load-plugin`（失败经 `fiber-await` 重抛）、`registry-of`、`an-agent`、`echo-tool`、
`mount-row`、`assembly`／`assembly-tool-names`／`section-text`、`provided-service`，以及
`stub-presentation-runtime` 与 `contains`／`signals-p` 两个断言助手。

### dsh.core.agent-default-model（5 用例，7 个 check）

整份 `agent-default-model.spec.ts`（98 行）的 5 条 `it` 一条不落，落成 `tests/default-model.lisp`。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/default-model.lisp` | 5 | 用户层盖在组合入口之上（含带 effort 的保存）；没有 effort 的整份保存会清掉已存的 effort；手写的部分 section 盖在入口上（未重述的 provider 仍来自入口）；provider 释放后回落到组合入口；没有 provider 时保存被跳过、入口照旧 |

`tests/suite.lisp` 里的夹具：`memory-settings`（最小的可写 settings provider，`writable-p`／
`load`／`persist` 三个钩子，与 settings 套件自己的 `memory.lisp` 同形）与 `load-plugin`／`boot`／
`shutdown`。

### dsh.core.agent-loop（5a 投影层＋5b 流层＋5c 调度层，21 用例，99 个 check）

`runtime-context.spec.ts`（45 行）与 `inbox.spec.ts`（278 行）各 1 条与 7 条 `it`，一条不落。
`assistant-stream.ts` 上游没有常驻 spec，它的帧协议由这六条直接钉住（理由见第七节）。
`tool-calls.spec.ts`（780 行）整份经驱动测，随 5d／5e 落地；本批的七条直接钉调度器自己的契约。

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/runtime-context.lisp` | 1 | 恢复「最新的、仍在 surface 上的」owned 快照（被 replace 掉的那条跳过）；渲染文本未变时答 NIL，变了才答一条带 `form: snapshot` 与 sections 的消息；另一个 session 的 owned 消息不影响它 |
| `tests/inbox.lisp` | 7 | 两个 inbox 读同一个投影且不拥有注册（卸载注册后读报「registration is not active」）；重建时拒绝越界坐标与重复身份（各自点名 session seq）；分叉 session 继承父的待办事件且能继续追加；变更先更新投影单元、后通知观察者；按身份在两个列表里就地替换（「找不到」答假、替换成已存在的身份报错）；splice 坐标钳制（越界起点、负数起点）与重复身份拒绝；清空两个列表是两条 `canceled` 的持久账（先 next-step 后 next-turn），空 inbox 清空不落事件 |
| `tests/assistant-stream.lisp` | 6 | 一轮稠密尝试的帧协议（修订号连续、chunk 索引连续、终帧索引等于 chunk 数、结算结果带 eventType 与 seq、持久流展开逐 chunk 相同）；持久提交被拒时先放弃再抛；`abandon` 即终结；四个装配器访问器直答装配器；中断保留部分块的可见前缀；没 finish 的流读作 stop |
| `tests/tool-calls.lisp` | 7 | 并行组里夹一个独占调用形成三组（逐条记下的调用序）；结果按模型序；组开始前已 aborted 时每个调用都留下同序的合成 call/result 对；组中途取消时已启动的提交而余下的合成（含已启动者的 ABORTED 归一与跳过者的 ABORTED_BEFORE_DISPATCH）；已启动调用的 context 被收下；结果 context 按模型序；pre-execute 的拒绝与抛错有序、不派发、且拒绝仍收到 post-execute |

`tests/suite.lisp` 里的夹具：`same`（逐元素比向量）、`signals-p`／`signalled-with`／
`signalled-condition`／`contains`／`field`、`store-ctx`／`with-projections`／`full-ctx`／`store-of`／
`projections-of`／`create-session`／`register-inbox`、`user-text`／`stub-agent`／`inbox-agent`／
`reconstruct-persisted-inbox`／`watch`，以及 `+owned-source+`（在测试里字面拼写，不从模块读——
它与上游自己的用例一样，是一条会被恢复扫描比较的持久值）。5c 又加了调度器要用的：`loop-ctx`／
`tools-of`、`note-tool` 与 `make-journal`／`journal-add`／`journal-entries`（记录夹具改的是共享的
cons，理由见第七节）、`call-block`、`run-scheduled`（在新建的 initiator 边界下调用调度器），以及
读取会话工具行的 `event-call-ids`／`session-result`／`result-content`／`result-text`／
`result-error-p`／`result-error`。

