# Deepseek Harness 核心的 Common Lisp 移植

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，
清理前的副本另存在 `/tmp/log.md.bak`。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**，`deepseek-harness/` 与 `.trae/`
  一同排除在版本控制之外。下文每一处「上游 N 行」都是这个版本下 `wc -l` 出来的，换版本就要重核。
- 本仓库是 86 个 ASDF 系统，`vendor/` 的六个系统各一个平级目录，`packages/` 的按上游路径镜像
  （如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`、`storage/storage/`），各有自己的
  `.asd` 与 FiveAM 套件。另加根目录的 `dsh.asd`，一个只列名字的总入口：`(ql:quickload "dsh")` 一次
  编出全部 86 个，它自己没有组件，也不拉任何套件。所以目录里有 87 个 `.asd`，而有源码的系统是 86 个。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。

## 二、覆盖总表（86 个系统）

src／tests 是 CL 侧行数，checks 是该系统 FiveAM 套件的断言数（全量串跑时累加）。下表只列有源码的
86 个系统；根目录的 `dsh.asd` 是它们的名字汇总，没有源码与套件，故不占一行。

| 系统 | 对应上游 | src | tests | checks |
|---|---|---|---|---|
| `cordis/` | `vendor/cordis` | 2828 行 | 1893 行 | 421 |
| `schemastery/` | `vendor/schemastery` | 1553 行 | 541 行 | 207 |
| `cosmokit/` | `vendor/cosmokit`（子集） | 421 行 | 280 行 | 104 |
| `cordis-loader/` | `vendor/loader` | 1882 行 | 852 行 | 145 |
| `cordis-include/` | `vendor/include` | 608 行 | 336 行 | 40 |
| `cordis-timer/` | `vendor/timer` | 452 行 | 259 行 | 30 |
| `cordis-logger-console/` | `vendor/logger-console` | 182 行 | 196 行 | 23 |
| `util/atomic-write/` | `packages/util/atomic-write` | 343 行 | 255 行 | 28 |
| `util/values/` | `packages/util/values` | 326 行 | 241 行 | 83 |
| `util/crypto/` | `packages/util/crypto` | 145 行 | 136 行 | 37 |
| `util/timeout/` | `packages/util/timeout` | 512 行 | 410 行 | 88 |
| `util/home-paths/` | `packages/util/home-paths` | 167 行 | 135 行 | 32 |
| `util/launch-environment/` | `packages/util/launch-environment` | 185 行 | 181 行 | 34 |
| `util/chunked-list/` | `packages/util/chunked-list` | 131 行 | 141 行 | 224 |
| `util/deque/` | `packages/util/deque` | 142 行 | 112 行 | 167 |
| `util/workspace-path/` | `packages/util/workspace-path` | 452 行 | 289 行 | 125 |
| `util/output-retention/` | `packages/util/output-retention` | 452 行 | 381 行 | 91 |
| `util/json/` | 上游没有，本项目新增 | 475 行 | 356 行 | 210 |
| `util/http/` | 上游没有，本项目新增 | 211 行 | 452 行 | 35 |
| `llm/llm/` | `packages/llm/llm` | 4641 行 | 2912 行 | 623 |
| `llm/llm-retry/` | `packages/llm/llm-retry`（决策核心） | 301 行 | 400 行 | 71 |
| `llm/deepseek-llm-api-extensions/` | `packages/llm/deepseek-llm-api-extensions` | 447 行 | 232 行 | 30 |
| `llm/llm-deepseek/` | `packages/llm/llm-deepseek` | 6670 行 | 2747 行 | 496 |
| `boot/app-boot/` | `packages/boot/app-boot` | 2272 行 | 1339 行 | 246 |
| `boot/cmdline/` | `packages/boot/cmdline` | 123 行 | 110 行 | 11 |
| `boot/plugin-manager/` | `packages/boot/plugin-manager` | 479 行 | 296 行 | 121 |
| `boot/minimal-driver/` | `packages/bundle/sdk-app`＋`packages/sdk/server`＋`packages/bundle/headless`（CL 侧自定的最小驱动形态：装树＋一行一帧的 JSON-RPC over TCP＋交互式终端入口） | 1012 行 | 946 行 | 63 |
| `spill/spill/` | `packages/spill/spill` | 258 行 | 92 行 | 12 |
| `spill/spill-policy/` | `packages/spill/spill-policy` | 190 行 | 103 行 | 25 |
| `spill/spill-local/` | `packages/spill/spill-local` | 856 行 | 936 行 | 94 |
| `identity/anonymous-user-id/` | `packages/identity/anonymous-user-id` | 192 行 | 218 行 | 12 |
| `credentials/credentials/` | `packages/credentials/credentials` | 592 行 | 399 行 | 79 |
| `settings/settings/` | `packages/settings/settings` | 1670 行 | 1011 行 | 134 |
| `settings/settings-file/` | `packages/settings/settings-file` | 433 行 | 456 行 | 50 |
| `storage/storage/` | `packages/storage/storage`（后端命名表＋数据形态挂载的存储枢纽） | 639 行 | 191 行 | 35 |
| `storage/storage-json/` | `packages/storage/storage-json`（JSON 文件 KV 后端，`single` 与 `per-record` 两种布局） | 1257 行 | 928 行 | 94 |
| `storage/storage-domain/` | `packages/storage/storage-domain`（schema 校验、发事件的数据形态） | 1183 行 | 905 行 | 72 |
| `fs/fs/` | `packages/fs/fs` | 894 行 | 332 行 | 37 |
| `fs/fs-local/` | `packages/fs/fs-local` | 1585 行 | 1768 行 | 371 |
| `fs/fs-observation-policy/` | `packages/fs/fs-observation-policy` | 237 行 | 348 行 | 41 |
| `core/scope/` | `packages/core/scope` | 551 行 | 599 行 | 83 |
| `core/session/` | `packages/core/session` | 4333 行 | 3415 行 | 1181 |
| `core/system-prompt/` | `packages/core/system-prompt` | 1118 行 | 1313 行 | 161 |
| `core/agent/` | `packages/core/agent` | 1545 行 | 924 行 | 103 |
| `core/agent-loop/` | `packages/core/agent-loop` | 3467 行 | 8421 行 | 2425 |
| `core/agent-tool-presentation/` | `packages/core/agent-tool-presentation` | 110 行 | 271 行 | 13 |
| `core/agent-default-model/` | `packages/core/agent-default-model` | 184 行 | 168 行 | 7 |
| `core/tools/` | `packages/core/tools` | 5005 行 | 4546 行 | 2010 |
| `compaction/compaction-image-offload/` | `packages/compaction/compaction-image-offload`（仅纯的那一半：投影与两个选择助手） | 618 行 | 513 行 | 174 |
| `session/session-projection/` | `packages/session/session-projection` | 1029 行 | 929 行 | 85 |
| `session/session-format/` | `packages/session/session-format` | 1344 行 | 880 行 | 126 |
| `session/session-format-v0-to-v1/` | `packages/session/session-format-v0-to-v1` | 3845 行 | 1224 行 | 108 |
| `session/session-format-v1-to-v2/` | `packages/session/session-format-v1-to-v2` | 1600 行 | 2043 行 | 218 |
| `session/session-format-v2-to-v3/` | `packages/session/session-format-v2-to-v3` | 1538 行 | 2040 行 | 520 |
| `session/session-format-catalog/` | `packages/session/session-format-catalog` | 305 行 | 572 行 | 171 |
| `session/session-persistence/` | `packages/session/session-persistence` | 911 行 | 379 行 | 61 |
| `session/session-persistence-jsonl/` | `packages/session/session-persistence-jsonl`（JSONL 持久化后端；未移植项见 §4.3） | 4458 行 | 3501 行 | 732 |
| `ptc-runtime/ptc-runtime/` | `packages/ptc-runtime/ptc-runtime` | 467 行 | 267 行 | 44 |
| `sandbox/sandbox/` | `packages/sandbox/sandbox` | 1037 行 | 586 行 | 100 |
| `sandbox/sandbox-policy/` | `packages/sandbox/sandbox-policy` | 475 行 | 478 行 | 43 |
| `interaction/user-approval/` | `packages/interaction/user-approval` | 446 行 | 793 行 | 94 |
| `interaction/commands/` | `packages/interaction/commands`（人的斜杠命令注册表；`invariant.ts` 不移植） | 852 行 | 1062 行 | 122 |
| `interaction/user-questions/` | `packages/interaction/user-questions`（人机问答接缝；评审通道） | 357 行 | 482 行 | 35 |
| `interaction/tool-ask-user/` | `packages/interaction/tool-ask-user`（面向模型的 `ask_user_question` 工具） | 327 行 | 437 行 | 37 |
| `subprocess/subprocess/` | `packages/subprocess/subprocess`（接缝） | 985 行 | 545 行 | 113 |
| `subprocess/subprocess-local/` | `packages/subprocess/subprocess-local`（自写 CL 后端；PTY 那一半见第四节） | 3017 行 | 1386 行 | 217 |
| `terminal/terminal/` | `packages/terminal/terminal`（接缝） | 1474 行 | 719 行 | 69 |
| `terminal/terminal-bash/` | `packages/terminal/terminal-bash`（常驻 shell 后端；`@xterm/headless` 以窄响应器替代，pwsh 不移植） | 2653 行 | 2303 行 | 979 |
| `shell/shell/` | `packages/shell/shell`（接缝，标准档的 shell 服务） | 664 行 | 232 行 | 19 |
| `shell/shell-env` | `packages/shell/shell-env` | 538 行 | 377 行 | 30 |
| `shell/bash-local/` | `packages/shell/bash-local` | 742 行 | 822 行 | 100 |
| `shell/bash-sandbox/` | `packages/shell/bash-sandbox` | 336 行 | 641 行 | 56 |
| `shell/tool-bash/` | `packages/shell/tool-bash`（标准档的 `bash` 工具） | 1131 行 | 1651 行 | 206 |
| `shell/tool-bash-persistent/` | `packages/shell/tool-bash-persistent`（minimal 档的 `bash` 工具） | 1071 行 | 909 行 | 115 |
| `jobs/jobs/` | `packages/jobs/jobs`（接缝） | 731 行 | 183 行 | 12 |
| `jobs/jobs-local/` | `packages/jobs/jobs-local` | 895 行 | 1407 行 | 195 |
| `preset/persona/` | `packages/preset/persona`（标准档 identity 段） | 140 行 | 311 行 | 27 |
| `fs/tool-str-replace-editor/` | `packages/fs/tool-str-replace-editor` | 968 行 | 820 行 | 113 |
| `context/agent-instructions/` | `packages/context/agent-instructions`（未移植项见 §4.3） | 1922 行 | 2047 行 | 260 |
| `test-support/agent-loop-testkit/` | `packages/test-support/agent-loop-testkit`（二十多个包的 spec 共用；见 §4.3） | 440 行 | 240 行 | 21 |
| `util/lazy-require/` | `packages/util/lazy-require` | 58 行 | 55 行 | 3 |
| `attachment/attachment/` | `packages/attachment/attachment`（接缝；提供者 `attachment-local` 见 §4.3） | 1164 行 | 651 行 | 82 |
| `fs/tool-fs-search/` | `packages/fs/tool-fs-search`（检索后端经子进程接缝调系统 `rg`；见 §4.3） | 1753 行 | 2055 行 | 369 |
| `fs/tool-fs/` | `packages/fs/tool-fs`（`read_image` 组合条件注册；provider 未移植，见 §4.3） | 2253 行 | 2528 行 | 419 |
| `plan/plan-mode/` | `packages/plan/plan-mode`（评审通道与 `/plan` 命令尚未接线，两个接缝已落，见 §4.3） | 807 行 | 1069 行 | 117 |
| `skill/skill/` | `packages/skill/skill`（技能 provider 注册表接缝；同批其余 skill／goal／tool-jobs 未落，见 §4.6） | 1373 行 | 1362 行 | 154 |
| 合计 | | 98435 行 | 82271 行 | 17170 |

上游覆盖面（逐步补齐的批次）：`vendor` 七系统、`packages/util` 十六目录中的十一个、
`packages/spill` 三个目录、`packages/llm` 七个目录中的四个、`packages/boot` 的三个、
`packages/core` 的六个、`packages/compaction` 的一个目录、`packages/session` 的六个、
`packages/fs` 七个目录中的六个（`tool-fs` 一族至此齐备，余 `fs-sandbox` 见 §4.3）、
`packages/preset` 的一个、`packages/context` 的一个、
`packages/attachment` 的一个（接缝）、`packages/plan` 的一个、`packages/test-support` 的一个、
`packages/settings` 与 `packages/credentials`、`packages/identity`、
`packages/interaction`（五目录中的四个，余 `permission-presets` 见 §4.6）、
`packages/ptc-runtime`、`packages/sandbox`、`packages/subprocess`、`packages/terminal`、
`packages/skill`（四目录中的接缝一件，见 §4.6）、
`packages/shell`（六目录，标准档 shell 一族与 `tool-bash` 已齐）、`packages/jobs`（两目录）、
`packages/storage`（三件套已齐），
以及本项目自造的两个地基 `util/json`、
`util/http` 与一个最小驱动 `boot/minimal-driver`。

## 三、关键约定

### 3.1 JSON 的值模型与 `util/json`

`util/json` 是本项目自造的包（上游 `JSON.parse`／`JSON.stringify` 是运行时的一部分）。**读那一半
用 `jzon`，写那一半仍是本包自己的**，这是两条独立的选择：

- **读用 jzon**。词法、字符串解码与转义、数字扫描、代理对、以及畸形文档抛什么条件全交给它，
  本包只把 jzon 的值模型翻成本项目的。装配走流式解析器（`jzon:make-parser`＋`parse-next`），
  不走 `parse`——plist 的次序就是文档的次序，而 `parse` 造的哈希表留不住插入顺序。
- **写仍自己写**，理由是一个调用者：`core/tools` 用 `json-stringify` 引 Python 字符串字面量，
  要求孤立代理转义成小写 `\uXXXX`（测试期望 `"a\ud800b"`），而 jzon 的写出器把代理原样写出、
  把控制字符写成大写十六进制。写出器的转义集是 `JSON.stringify` 的（C0 与未配对代理，小写）。

值模型是 jzon 的，全仓统一：

```
object    plist（键是字符串或符号）     array   一般向量
false     NIL                          true    T
null      符号 CL:NULL                  {}      +EMPTY-OBJECT+（关键字）
string    字符串                        number  整数或有限浮点
```

这样 Lisp 自己的真值判定与 JSON 一致（一个 false 载荷就是 `if` 的假支），而 `null` 是一个任何
真值判定都不会与 false 混淆的值。**后果是凡 `typeof === 'boolean'` 或 `!= undefined` 语义的字段
都必须显式问 presence**——`NIL` 无法再区分「缺席」与「false」，不改就会把 `{"x": false}` 静默当成
「没写 `x`」。已按此改过的例子：`additionalProperties`（`%closed-object-p`）、`has_more`、
`is-seeded`、`startsSeries`、`reasoningEffort`、`adapterDefaults`、`%member-present-p` 一族。

读法与上游运行时共有四处不一致：jzon 报行与列（本项目把行／列换算成字符偏移，jzon 的两个内部
访问器只在一处出现）；`-0` 读成浮点 `-0.0d0`（上游读法给整数 0）；孤立低代理 `\uDC00` 可读入
（SBCL 的 `character` 装得下，上游读法在入口拒绝，写回仍转义，故原样往返）；**单个字符串 token
超过 1 MiB 时 jzon 拒绝**（报 `Maximum string length exceeded`，实测 1,048,576 字符可读、
1,050,000 拒绝），而上游 `JSON.parse` 没有这个上限，本项目写出侧也没有。另有两处是照抄而不是
选的：重复键保留最后值（首位次、末值），字符串里的 C0 必须转义。

### 3.2 代码端与数据端的真假值

- **代码端的真假值一律用 `T`／`NIL`**（非 `NIL` 即真），现成的布尔直接用它的返回值。
- **JSON 的数据端**按 3.1 的模型：`T`／`NIL`／符号 `CL:NULL`。不再有 `:false` 这个布尔哨兵——
  它现在只是普通关键字，写作字符串 `"false"`。全仓 `*/src/*.lisp` 里已无 `:false`。
- 判 JSON 值用 `is-json-value`／`snapshot-json-value`（`util/values`），判对象用 `json-object-p`
  （`util/json`），读线键用 `json-object-field`（返回「值＋是否写明」两个值）。

### 3.3 命名与代码风格

- Lisp 命名一律 **kebab**（`seed-length`、`%member-present-p`），不用 camelCase。
- 关键词用于封闭词汇表与 wire 键；字符串键只用于上游就是字符串的 wire 字段。
- 裸 `(error "…")` 不写：错误走定义好的条件类（`define-condition`）。
- 测试里不用 `ignore-errors` 掩盖失败；收尾函数自行报告错误并返回布尔。
- 每个源文件头写「与上游的差异」清单；改动与说法不符时改说法（旧日志里多处「后续更正」据此而来）。

## 四、已知边界与未决事项

### 4.1 尚未修的既有缺陷

- **`messages-images.lisp` 的 `request-files-resolve` 实参错位**：调用处把实参传错位，
  修正方向已记明但未改。
- **`boot/app-boot` 的测试把 `HTTP_PROXY` 留在进程环境里**：`the-home-layer-may-still-set-a-proxy`
  写 `(setf (uiop:getenv "HTTP_PROXY") …)` 且不还原。在它之后加载且读环境代理的包（如 `dexador`）
  会把这个值快照进 `*default-proxy*`，影响后续测试。涉及 HTTP 的测试因此需自行绑掉 `*default-proxy*`。
- **`core/agent-loop` 的分组失败纪律**（上游失败后不再起新 dispatch 并 `allSettled` 排干在途）：
  当前 `core/tools` 把 dispatch 错误收成 `:final-result`，该分支近乎不可达，故存疑未动。
- **兆字节级字符串写得出读不回**：写出侧不限，读取侧被 jzon 的 1 MiB 单 token 上限拒绝（见 3.1），
  于是一条超过 1 MiB 的载荷——会话行、工具结果、spill 产物——本机写得出却读不回。这与已修的嵌套
  深度那条同一形状，但不能靠给写出侧加界消除，那会拒掉合法载荷；正解是分块，未做。

### 4.2 运行环境相关的门禁

- **沙箱对 `/dev/ptmx` 的放行按窗口翻转**：同一命令在不同窗口可能一个报
  `TRAE Sandbox Error: Not allow operate files: /dev/ptmx…`、另一个放行。整棵树的冷构建若在一个
  sbcl 镜像里从头跑，会拒掉 `/dev/ptmx`，真终端用例整批失败。跑 terminal 系列测试要
  带 `dangerouslyDisableSandbox`，并按当次输出里的门禁报文判断结果。
- **SBCL 的 `:pty t` 不执行 `setsid`**：需用 `setsid -c -w` 启动子进程，pty 才成为子进程的控制
  终端（否则 `tpgid` 恒 0、bash 报 "no job control"）；读 PTY 要直接读主端描述符，不用
  `process-pty` 流。

### 4.3 未移植或只做一半的部分

- `vendor/hmr`（要文件监视器）；`util/brand`、`util/package-manifest`（纯类型层或无调用方）；
  `util/http-proxy` 只做策略那一半；`util/native-command` 暂缓；
  `util/values` 的 `WeakMapWithValues` 暂缓。
- `util/lazy-require` 已落（3 checks，58 行 src）：本仓没有运行时模块解析，故加载器改为直接给出
  已加载的值（上游那个「失败不缓存、可重试」的语义无对应），`specifier`／`parent-url` 声明但不起作用；
  其 spec 的「失败不缓存」一条因此不移植。
- `schemastery` 的 `schema-date` 定不移植（时间在本仓库按层分三种表示，历法机器归 `schedule/`）。
- `llm/token-meter`、`llm/llm-pi-ai`、`plugin-package-inventory-deepseek` 定不移植；
  `llm/llm-retry` 只落决策核心，插件不落。
- 各包的 `invariant.ts` 与其 spec 一律不移植（要 `dsh-invariants`）。
- `profile` 的层组合已做，模块解析那一半不做（无模块图）。配置清单随之改成 Lisp 数据
  （`manifest.lisp`、`cordis.patch.lisp`）。
- `fs` 的三个工具已全部落齐（`tool-fs`／`tool-fs-search`／`tool-str-replace-editor`），连同 `fs`／
  `fs-local`／`fs-observation-policy` 三件服务；**`fs-sandbox` 未移植**（223 源行／300 测试行），故
  文件系统写操作的沙箱围栏整体缺席——`fs-local` 的沙箱参数与上游一样是 `(declare (ignore sandbox-policy))`，
  围栏本该由 `fs-sandbox` 的 `SandboxedFileSystem`（`extends LocalFileSystem`、只给 `writeText`／
  `editText` 两个变更加上策略检查、拒绝时抛 `FS_SANDBOX_DENIED`）提供。host 面若挂该后端需补。
  `fs-local` 的 `win32.ts` 与四个 `invariant.ts` 不移植。
- `credentials/authorization`、`credentials/credentials-local` 留在上游；
  `settings-file` 没有文件监视器（`chokidar`）也没有 YAML。
- `llm-deepseek` 的 Messages `types.ts` 不移植（纯类型）。
- `boot/cmdline` 的 `exitOnStdinEnd` 不移植（CL 的流没有可订阅的 EOF 事件，stdio 应用尚未做）。
- `packages/compaction` 只落了 `compaction-image-offload` 的**纯的那一半**：`image/offload` 消息投影
  （`projection.ts`＋`project-message.ts`）与 `offloadOldestImages`（`image-offload.ts`）。插件
  `index.ts` 要 `@deepseek-ai/dsh-compaction`（`compaction` 事件词表与摘要接缝），该接缝未移植，故
  插件与其用例一并留下；这半套是 jsonl 后端读含 `image/offload` 日志所必需的，因为
  `dsh.core.session` 的 `+message-projection-event-types+` 把 `image/offload` 列为「没有解释器就拒绝
  折叠」，缺了它整条日志读不回来。
- `packages/session` 的**迁移链与目录已齐全**：`session-format-v0-to-v1`（含修掉的 10 处缺陷）、
  `session-format-v1-to-v2`、`session-format-v2-to-v3`、`session-format-catalog`（把四级 codec 与三级
  相邻迁移装成一张目录，给出 `restoreCurrent`／`restoreTransformedCurrent`／`restoreCurrentHeader`，
  并注册 `compaction-image-offload` 的 `image/offload` 投影）。这一族只差 `session-persistence-jsonl`
  后端本身。
  一处台账订正：`session-format-v0-to-v1` 的**迁移本体（`migration.ts` 448 行）与它的 spec（415 行）
  此前并未移植**，而 §二 曾把它记成已落。catalog 的移植作业先发现「兄弟包不导出 `session-format-v0-to-v1`」，
  核实后把这段搬回兄弟包并补了 spec（该套件 74 → 108 checks）；catalog 只从兄弟包导入，不带私有副本。
- 同名冲突与重命名（catalog 一族）：上游 `sessionFormatCatalog` 的值名与已落接缝里的结构体类型
  `session-format-catalog` 同名易混，故值导出为 `+session-format-catalog+`（与
  `+image-offload-projection+` 同一读法）；`+current-session-message-projections+` 同此。
- `session-persistence-jsonl` 已两阶段落齐（上游 4742 源行／7723 测试行，是全仓单体最大的一件）：
  `format`（文件名、行格式、日志扫描）、`lease`、`storage`（存储运行时：句柄＋后端簿记）、
  `generation`（世代层：适配器、迁移准备、发布、期望前缀）、`migration-verifier` 与 `index`
  （插件本体：配置、世代选择与发布、冷日志备忘、发现、实时路由），732 checks。
  **未移植项**（照例记明理由）：`win32.spec.ts`、`built-migration-worker.e2e.ts`、
  `lease.two-process.e2e.ts`（Windows、需构建出的 worker、需两个 OS 进程）；断言定时器／竞态／mock／
  注入 fsync／注入 flock／注入 `scheduler.yield`／`AbortSignal` 的用例（同步后没有对应接缝）；
  Node 私有解码器那一支（`zstd-private-decoder` 探入流句柄复用原生上下文，本仓只有一个解码器实现，
  故「两条路对等」的用例并成一条）；三个驱动 `ensureJsonlGenerationCurrent` 的 zstd 用例（本仓没有
  这个独立入口，其主题改由迁移路径与 `tests/zstd.lisp` 覆盖，见该两文件文件头）；以及
  `v3-event-admission` 里靠 mock 让存储失败的那圈畸形载荷；
  以及 `jsonl.spec.ts` 的两条 nested-v3 Assistant 后端用例——**这一条是待补的缺口而非
  不可表达**：它要的 llm assistant-stream 夹具是可造的（已落的 v2-to-v3 就在用 `expand-assistant-stream`
  与 `BlockAssembler`），记在此处待补。
  移植中查出的源码缺陷（已修并反映在用例上）：`+discriminant-keys+` 漏了 `:target`，使
  `agent/inbox/spliced` 的 `target` 读回成字符串，而 v2/v3 的代码用 `EQ` 把它与 `:next-step` 比较，
  于是每一个 inbox-splice 的迁移都被误拒；另有扫描器检查点早于正文写入导致 stage 校验误报
  `torn physical tail`、`%list-directory` 把「已存在的非目录」当空目录列举、发现逻辑因
  `uiop:directory-files` 需要目录路径名而返回空。
- jsonl 后端的压缩层**已改为真压缩**（本条推翻早先「只落不压缩那一路」的决定）：新增
  `src/zstd.lisp`，经 **CFFI 直连进程内 libzstd**（`ZSTD_compress2`／`ZSTD_decompressStream`），
  不启子进程、不调 `/usr/bin/zstd`——对位上游的 `node:zlib`，写出的是同一种 libzstd 帧，上游读得回来
  且反之亦然。容器语义照上游：materialize 为「头帧＋首批帧」，每次 append 各成一帧，迁移文件为
  「头帧＋正文一帧」；帧带 `ZSTD_c_checksumFlag` 校验和；末帧被截断时用前缀解恢复已刷盘的完整记录，
  由写路径截断重写。库在加载时惰性载入，载不到只拒 `:zstd`（`zstd-unsupported-error` 带上载入失败
  原因）而不影响不压缩部署；因此上游默认值 `:zstd` 在本仓**可直接用**，部署配置不再必须写
  `:compression :none`。`.asd` 为此新依赖 `cffi`。
  一个实现上的坑：CFFI 的 `with-foreign-objects` 把缓冲区分配在控制栈上，原先 1 MiB 的解码窗口直接
  把 SBCL 的绑定栈打爆（`Binding stack exhausted`，表现为整进程 fatal），故压缩界与解码窗口改为
  `foreign-alloc` 堆分配＋`unwind-protect` 释放，窗口取 `ZSTD_DStreamOutSize()` 的 128 KiB。
  另一个语义要点：libzstd 的块上限是 128 KiB，只有跨多块的帧才能在截断处恢复出完整记录——上游的
  torn 夹具用 30 万字符的噪声记录正是为此，故本仓的恢复用例也用同样大小的记录构造末帧。
- `session-persistence-jsonl` 的三处平台件按仓库惯例替换：`flock` 独占锁改用 `O_EXCL` 锁文件、
  迁移校验的 worker 线程改同步、`win32.ts` 不移植。
- host 面 `shell` 一族已落（标准档 `tool-bash` 的前置）：`shell`（接缝：服务名、退出状态解析、
  渲染）、`shell-env`（额外环境变量的注册表）、`bash-local`（本地 bash 执行器）、`bash-sandbox`
  （经 sandbox 策略受限的执行器），19／30／100／56 checks。`tool-bash` 本身还需 `jobs` 接缝与
  `jobs-local` 提供者，排在下一批；pwsh 那一族（`pwsh-local`／`pwsh-sandbox`／`tool-pwsh*`）按惯例不移植。
  `shell-env` 有一条用例是**改写**而非照搬：上游靠 cordis 的动态 fiber 作用域让「父作用域上注册的插件」
  在子作用域销毁时撤下贡献，本仓的 `context-effect` 归属被交付的那个 context 的 fiber，故用例改写成
  「子作用域上的注册表随该作用域销毁而撤下贡献」，契约相同（已记在 `registry.lisp`）。
- `subprocess-local` 的 `%retained-octets` 修掉一处**数据损坏级**缺陷（由 shell 族的移植作业报出）：
  它用 `loop … for offset = 0 then (+ offset (length chunk))`，而 `loop` 在本次迭代末尾先推进 `chunk`
  再按**新** chunk 计算 `offset`，于是除第一块外每块都落在错误偏移上——任何真实命令（块长由内核决定、
  长度不等）的保留输出都会被插 NUL、丢字节。既有夹具全用等长块（`hello`/`world`、`abcde`/`fghij`），
  错算术恰好得到正确答案，所以全绿也照样漏。已改为显式 `dolist` ＋ `incf` 并补不等长用例（含丢弃队首后
  的窗口），该套件 212 → 217 checks；全仓审计该写法，仅此一处。修好后 `bash-local` 当初被它挡住的
  三条用例（含上游的两写命令）得以照原样移植，该套件 96 → 100 checks。
- `jobs` 接缝＋`jobs-local` 提供者与 `shell/tool-bash` 已落（12／195／206 checks），标准档的 shell
  工具至此齐备。`jobs` 依赖的 `dsh-brand`（编译期幻影类型，无运行时对应）与 `dsh-invariants`
  （诊断服务）按本仓既有先例记为不移植，与其 `invariant.ts` 整文件一道留下。`tool-bash` 的
  `apply` 因与 `CL:APPLY` 同符号而改名 `register-bash`；`JobHooks.done` 在同步化后用带锁的
  `job-completion`（settle／listen／await）表达，`wait` 阻塞、`process-job` 把上游的 async IIFE
  放到工作线程上跑；未移植的用例是那 4 条要真 `job_output`／`job_kill` 工具（`tool-jobs` 未落）与
  4 条要循环 append 钩子的升级用例，以及整份 `integration.spec.ts`（它跑 agent 循环）。
- `schemastery` 修掉一处**横切所有插件配置**的缺陷（由 `tool-bash` 的移植作业报出）：声明的默认值会
  顶掉显式 `false`。根因是结构性的——`resolve-dict` 用 `getf` 取值，而本模型里 `false` 与「缺失」都是
  NIL，`schema-resolve` 只看值便无从分辨，于是 `z.boolean().default(true)` 的「保留 false」语义丢失，
  **显式关掉的开关会被打开**。修法是把 presence 问在**容器**上：新增 `%ENTRY-PRESENT-P`（plist 用
  `member`，数组按下标范围——`schema-property` 两处都走它），`schema-property` 把答案以 `:present`
  带进解析，`schema-resolve` 的默认值替换改为只对「数据未持有的成员」生效；直接调用（不带 `:present`）
  仍是原来的读法。该套件 204 → 207 checks，新增用例同时钉住对象成员与数组元素两条路径。修好后
  `tool-bash` 撤掉绕行、恢复上游声明的默认值（202 → 206 checks）。
- `preset/persona`、`fs/tool-str-replace-editor`、`context/agent-instructions` 已落（27／113／260 checks）。
  三条都是标准档的行（identity 段与文件系统工具），也是 agent 面工具族的先行者。
  `agent-instructions` 初版 136 checks，其余用例当初因缺 `agent-loop-testkit` 而被跳过；testkit 落地后
  全部请回（动态嵌套上下文的一整组：attach／replace／remove／dedup、tombstone 重载、符号链接到目录的
  移除、不可用作用域、按会话隔离的版本缓存、版本／SHA-1 快路径、压缩重整、恢复后的历史派生、
  已关闭步的 seed、被忽略的失败／中止／无 agent 结果、监听器释放，以及 inbox 同步与插件导出形状），
  达 260 checks，并因此挖出 **6 处源码缺陷**（`probe-scope-instruction` 把缺失目标报成存在；
  `reconcile-instruction-context` 的收尾错落在逐目录 `dolist` 之内致其恒返 nil；该 `continue` 处用了
  `(return)` 而中断整个目录；pre-step 的 `member` 作用在向量上；被取消的 pre-step 未保留 pending
  context；两个导出名不匹配）。仍留在外的只有 `.e2e.ts`（要真模型）、`MockAdapter` 脚本化的中止用例、
  logger mock、`tools/post-execute`／嵌套派发，与跨会话 inbox 恢复。
- **基础设施决定（本批新立）**：`test-support/agent-loop-testkit` 上游只有 167 行 src，却被**二十多个包**
  的 spec 引用（`subagent/*`、`tool-subagent*`、`todo/tool-todo`、`workflow/workflow-ptc`、`goal/*`、
  `schedule/*`、`api/session-controller`，以及本仓**已落**的 `terminal-bash` 与 `tool-bash-persistent`
  ——它们当初正因缺它而丢了用例）。逐个包绕开不划算，故先把它作为一套系统落下来，供后续各批使用；
  它挂载的服务（agent、agent-loop、llm、session、session-projection、system-prompt、tools、cordis）全都已移植。
- `attachment-local`（图像附件提供者）的原生图像库 `sharp` 按 **zstd 同一先例**处置：不引入外部二进制，
  需要该库的路径（元数据探测与解码上限校验、归一化缩放、编码阶梯）**明确拒绝并记档**（专用条件 +
  `code`），不需要它的路径照常实现（逐字节的文件存储、压缩上限判据、编码阶梯的判据逻辑等）。
  依据有二：其一是既有先例（zstd 那一层就是这么定的——本机有 `/usr/bin/zstd` 也不用）；其二是
  `tool-fs` 的 `read_image` 是**组合条件注册**的（`fs/tool-fs/src/index.ts` 只在 `attachments` 服务
  已挂载时才注册它），所以 `attachment-local` 并不是 `tool-fs` 的前置，`read`／`write`／`edit` 不受影响。
- `llm` 的接缝修掉一处**跨包**缺陷（由 `attachment` 接缝的移植作业报出，核实后修）：上游的附件存储有
  **两个**宿主路径操作——`imageHostPath`（归一化图像对象）与 `fileHostPath`（逐字节存储的文件对象），
  两者 ref 类型与语义都不同，后端可以只对其中之一是宿主文件支撑的。本仓把它们压成了一个
  `attachment-store-file-host-path`，且**图像那条路径也走了它**（`llm-deepseek` 的
  `resolve-image-access`）。后果：只存图像的后端会被读成「无路径」，两者都存的后端会解析到错对象；
  因为默认方法答 NIL，所以不会报错，只会静默降级。已补 `attachment-store-image-host-path` 并改图像
  调用点，`llm-deepseek` 的夹具拆成图像／文件两个槽位、新增用例钉住「图像只认图像操作」（496 checks，
  +2）；这条用例在修前必然失败。
- `fs/tool-fs-search` 的检索后端：上游 `@vscode/ripgrep` 自带 `rg` 二进制，本仓改为**经子进程接缝调系统
  的 `rg`**（`subprocess-resolve-executable` 查 `PATH`，绝对路径作 `argv[0]`），与 `bash-local` 调系统
  `bash` 同一读法；不 vendor 二进制、不移植其下载／版本逻辑，sidecar／Electron-ASAR 的两条 spec
  （`rg-path`／`rg-sidecar`）与那个进程级记忆化 promise 一并留下。代价已记在文件头：**没有 `rg` 的部署
  会以 `rg-not-found-error`（`code SEARCH_FAILED`，报告指名 `"rg"`）失败**，而上游自带副本不会。
- `fs/tool-fs` 已落（419 checks）：`read`／`write`／`edit` 三个工具加组合条件注册的 `read_image`。
  **未移植项**：`read_image` 提供宿主文件路径的那一条（要 `imageHostPath` 为真的 provider，而
  `attachment-local` 未落，故图像用例挂内存记录型 store）；嵌套 PTC-mode 一条（经假 PTC runtime 驱动
  `run_code`，该传输本身归 `core/tools` 自己的套件）；并发两改一条（本仓 dispatch 同步，无 barrier 可
  竞争，陈旧版本用例已从单线程覆盖同一守卫）。结果是 `diff` 以**行级 Myers O(ND)＋三行上下文 hunk
  分组**替代 `diff` npm 包，唯一已知分歧已记在 `src/diff.lisp` 文件头。
- `plan/plan-mode` 已落（117 checks）：按 agent 记的协作状态、指导段、`exit_plan_mode` 与 `plan` 投影。
  两个上游接缝当初未移植——`/plan` 命令（`@deepseek-ai/dsh-commands` 的 `ctx.commands`）与评审通道
  （`@deepseek-ai/dsh-user-questions` 的 `ctx.get('userQuestions')`）——故命令贡献整体略去，exit 工具经
  上游自身的缺席拒绝降级（`degrades-to-the-manual-exit-when-no-user-questions-seam-is-composed` 钉住
  该路径）。**这两个接缝现已落地**（见下一条），降级理由随之失效，但接线与那批未移植用例尚未做，
  故 `%execute-exit-plan-mode` 仍以 `plan-review-unavailable-error` 收尾：这是一件**待接线**的事，
  不是移植缺口。待接的用例：`/plan` 命令整块、五条 PTC 软层，以及需评审通道的 exit 用例（NO_PROVIDER
  降级、runtime-owned-agent 拒绝、批准路径、PTC 评审、批准退出投影、退出刷新叙述、四种
  keep-planning 形状、presentation intent、dismiss／abort 失败、中止信号转发、评审中 disposed）。
- `packages/interaction` 的命令与问答三件本批已落（122／35／37 checks）：`commands`（人的斜杠命令注册表）、
  `user-questions`（人机问答接缝，即上条的评审通道）、`tool-ask-user`（面向模型的 `ask_user_question`）。
  三者的偏差逐条记在各自 `src/index.lisp` 的文件头，要点是：`commands` 的 Typert Remote 面照本仓先例
  不移植（`list`／`execute` 两个 `@Remote` 成员是普通本地函数 `command-runtime-list`／
  `command-runtime-execute`），`brand.ts` 的两个幻影构造子是恒等函数，无事件循环下把 promise 竞速改为
  同步 handler 契约（信号在 lifecycle 开启前与 handler 返回后各查一次，正是上游 `withAbort` 的两个
  检查点），`commands/change` 的「返回被拒 promise」那条警告臂在 CL 无对应（没有 rejection 通道）；
  `user-questions` 的 `restoreUserQuestionError` 没有跨边界的对象可复原，故 `user-question-error`
  原样透传；`tool-ask-user` 不自造条件类（转交接缝的 `user-question-error`，由工具运行时结构化）。
  三包的 `invariant.ts`（要 `dsh-invariants`）与其 spec 照本文件首条不移植。
- **待修的潜在偏差：`schemastery` 的对象型 schema 把 `{}` 读反了**。实测：
  `(schema-validate (schema-object (list :a (schema-default (schema-number) 1))) dsh.util.json:+empty-object+)`
  → `issues = (("expected object but got EMPTY-OBJECT"))`，而同一个 schema 对 `NIL` 会解出 `(:a 1)`。
  两个方向都与本仓的 JSON 值模型相反——`{}` 的拼法是 `+EMPTY-OBJECT+`，且
  `dsh.util.json:json-object-p` 明确认它是对象；而 `NIL` 在本模型里是 `false`。根因是
  `schemastery/src/types.lisp` 的 `resolve-dict` 用 `(or (null data) (cosmokit:is-plain-object data))`
  准入，而 `is-plain-object` 要求 `consp`，于是「空 plist 就是空对象」（该文件注释里的前提）与
  「JSON 的空对象是个关键字」对不上。
  修点不在 schemastery 内部：它是 vendor 移植，只依赖 `cosmokit`／`cl-ppcre`／`closer-mop`，而
  `dsh.util.json` 是本项目自造的地基，从 vendor 反向依赖它会形成层次倒置。当前**不可达**——
  插件 Config 来自 loader 的 Lisp 数据文件（空对象读作 `()`），没有调用方把 JSON 解码出的 `{}` 交给
  schema。故记在此处待修，修法是**在 JSON→config 边界把 `+EMPTY-OBJECT+` 归一为 `NIL`**（standard
  档驱动会引入这条边界，届时一并做掉并补用例）。
- `packages/storage` 三件套已齐全：`storage` 枢纽、`storage-json` 后端（含枢纽的
  `tests/contract.ts` 共享 KV 契约套件，后端 spec 调用它跑）、`storage-domain` 数据形态。该形态
  有两处刻意的偏差。其一是**记录 schema 用 `schemastery`**，上游在这个文件里用 zod（插件 `Config`
  仍是 schemastery），本仓只有一套校验器，第二套会留两个漂移点，故域 spec 的 schema 一律
  schemastery。其二是**插件函数的符号**：上游的插件名 `storage-domain` 在枢纽里已是它的
  `ctx.storage.domain` 取值器的导出符号，两者不能同为一个导出符号（同时使用两套系统的包会在
  `defpackage` 处被拒，而 `defplugin` 直接覆写枢纽的泛函数），故函数写作 `storage-domain-plugin`，
  登记时显式写出上游的插件名 `storage-domain`，配置行照旧拼 `storage-domain`。

### 4.4 同步化与并发带来的差异

- **没有事件循环**：驱动在 `followup` 返回前就跑完收敛，取消只能在回调里落地（chunk 帧之后、
  瀑布监听器里、会话事件观察者里、工具体里、被脚本化的模型调用里）。上游若干「睡眠后从用例体
  里取消」的用例因此没有对应物。
- **取消原语是可轮询的信号**（`util/timeout`），不是 `AbortSignal`；工具调度的取消判断落在几处
  明确窗口里。
- **只有 dispatch 段真并发**（`lparallel`）：一组并行调用里只有工具体的那次 `funcall dispatch`
  交给工作线程，扇入端单线程，所以「按模型序提交结果」不需要锁。容器哈希表与 fiber store 仍
  全无锁，多线程使用需自行串行化；唯一例外是 cordis 的事件钩子表（`:synchronized t`）。
- SBCL 的计时器回调是**中断**而不是另一个线程，会抢占武装它的线程；
  `MAX_TIMER_DELAY_MS` 不移植。
- `flush` 是同步的；`spill-local` 的启动 sweep 是同步的；`settings` 没有写队列与观察者串行化。
- `storage-domain` 的**写入没有队列也没有排干窗口**：上游为每个域维护一条 promise 写链，写入排队、
  `close` 以链为排干屏障、链节以 `then(noop, noop)` 落定以防毒化。本仓每次后端操作直接答值，写入
  在发起它的那次调用里跑完，两次写入不可能交错，故链与屏障无事可做；它们保证的「按调用序落地、
  失败不留残渣」由构造保证。`disposing` 与 `closed` 两个标志也因此并成一个。
- SSE 分帧自写（上游用 `eventsource-parser`）；流式与空闲看门狗整体缺席，两个协议适配器因此
  只剩一次同步调用。
- 未挂持久化后端时 disposal 不关写路径，这与上游「恒有 handle」的差异是一处挂载差异而非缺陷。

### 4.5 摘要算法与格式偏差

- 会话目录名与上传索引的命名空间摘要用 **MD5**，不是上游的 SHA-256（前者只是本机表里的键／
  目录名，无外发语义）。
- `settings-file` 写紧凑 JSON（上游 `JSON.stringify(root, undefined, 2)` 缩进）。
- 目录列举排序是码点序（上游 `localeCompare` 依赖 locale）。
- `fs-local` 的版本令牌降到秒级（上游带纳秒）。

### 4.6 「standard mode」的判据（目标 `实现 dsh 的 standard mode`）

上游把这个模式定义在 `packages/preset/agent-presets/presets/standard/`：`preset.yml` 的名字是
**标准模式**，描述为「功能完整的编码 Agent，支持文件编辑、Shell、文件与网页检索、Skills、计划、目标、
子代理和工作流」；组成是 **agent 面** `agent.cordis.yml` 的行，加上 **host 面**
`base.cordis.yml`＋`web.cordis.yml`（注册表本身、sandbox 与审批栈、持久化、模型路由归 host，不进
preset）。宿主 bundle 里 `agent-presets` 那一行把它设为 `default: standard`。

**所以这个目标 = 让一个 standard 档驱动把 host 面与 agent 面整棵树挂起来，且每一行都解析得到。**
按行清点（`- id:` 共 20 余行）：

- **已具备**：`sandbox`／`sandbox-policy`、`interaction/user-approval`、`ptc-runtime`、`terminal` 一族、
  `fs`＋`fs-local`＋`fs-observation-policy`（`fs` 服务与策略）、`llm-deepseek` 与 `llm-runtime`、
  session 一族（含 `session-persistence-jsonl`）、host 面 `shell` 一族（`shell`／`shell-env`／
  `bash-local`／`bash-sandbox`）与 `jobs` 一族，本批加入的 agent 面 `persona`、
  `agent-instructions`、`tool-bash`、`tool-fs`、`tool-fs-search`、`tool-str-replace-editor`、`plan-mode`，
  以及本批加入的 host 面 `interaction/commands`（`/plan`、`/goal`、`/compact` 三条命令的落点）、
  `interaction/user-questions`（评审通道）、`interaction/tool-ask-user`（提供上者），
  以及本批加入的 agent 面接缝 `skill`（技能 provider 注册表）。
- **未移植（agent 面）**：`tool-jobs`、`skill-filesystem`＋`tool-skill`（接缝 `skill` 已落，见 §二）、
  `goal`＋
  `command-goal`＋`tool-goal`（`goal-round-driver` 是否入树待核）、`compaction`＋
  `compaction-basic`＋`command-compact`＋`compaction-tool-result-pruner`、
  `tool-subagent`＋`tool-subagent-control`、`workflow`＋`workflow-ptc`＋`tool-workflow`＋`tool-ralph`。
- **未移植（host 面与非 agent 面）**：`fs-sandbox`（写操作的沙箱围栏，见 §4.3）、`agent-presets`
  名册机制本身，以及标准档还用到而本仓没有的 `interaction/permission-presets`、`todo/tool-todo`、
  `web/tool-web`、`plugin-manager/tools`。（`interaction/commands`／`user-questions`／`tool-ask-user`
  三件本批已落，见上条；`plan-mode` 的 `/plan` 命令与评审通道因此只是**待接线**，见 §4.3。）
- **Windows 专属，不移植**：`tool-pwsh`、`pwsh-local`／`pwsh-sandbox`、`terminal-pwsh`、
  `tool-pwsh-persistent`——上游这些行以 `process.platform` 判定，本仓按既有惯例不落。

规模（上游 `src` 行数，仅顶层；tests 是各包 spec 之和）：上列未移植包合计 **16223 源行／25802 测试行**
（`skill` 一族余 1480，`goal` 一族 2660，`compaction` 一族 2915，`tool-subagent` 一族 1563，
`workflow` 一族 2882，`agent-presets` 2511，`interaction/permission-presets` 597，`tool-todo` 384、
`tool-web` 1008、`fs-sandbox` 223），与本仓已有总量同量级。依赖顺序（据各行 inject 的服务）：
agent 面 `goal` 一族／`skill` 一族／`tool-jobs` → `compaction` 一族 → `tool-subagent` 一族／
`workflow` 一族 → `tool-todo`／`tool-web` → `agent-presets` 名册 → standard 档驱动本身。（host 面的
`interaction/commands`／`user-questions`／`tool-ask-user` 已在本批落齐，`persona`／
`agent-instructions`／工具类／`plan-mode` 在上一批落齐，`fs-sandbox` 按需补。）

驱动落地的形态已定：照 `boot/minimal-driver/src/tree.lisp` 的做法——行是 Lisp 数据（loader entry 的
option plist），写进临时文件后由 `dsh.boot.app-boot` 挂载；standard 档驱动默认走 host 面＋agent 面两棵树。
（原先要求它把 `:compression :none` 明写进配置，是因为压缩层只落不压缩那一路；`zstd` 已真落地后
这条限制取消，配置留空即取上游默认的 `:zstd`，见 4.3。）未移植的行要么不列，要么列出并在文件头说明为何它不会有
活跃实例——minimal 档里 `llm-retry` 与 `sessions` 两行就是这么处理的。

驱动还要顺手做掉 §4.4 记的那件事：若它从 JSON 读配置，**必须在交给 schema 之前把 `+EMPTY-OBJECT+`
归一为 `NIL`**（或在同处补上「空对象」的准入），否则 `{}` 会被 `schemastery` 的对象型 schema 拒绝。

## 五、验证现状

- **全量**：86 个测试系统串在一个 sbcl 镜像里跑（未删 fasl），**17170 个 check、Pass 17170、
  Skip 0、Fail 0**（加入 `skill/skill` 后重跑，输出存 `/tmp/sweep-full.log`，无 `SYSTEM FAILURE`），
  逐系统的 check 数即该次串跑的累加，与 §二 合计一致。跑 terminal 系列需
  `dangerouslyDisableSandbox`（见 4.2）。
- **本批查出并修掉 `session-format-v0-to-v1` 的 10 处既有缺陷**，该套件 49 → 74 checks，全部补了
  回归用例（其后补入的迁移 spec 又把它带到 108）。这 10 处都不在上游 spec 的夹具覆盖之内，所以此前全绿也照样漏。按族分：早退缺失 1
  （`%finish-reason-value` 的两个分支不返回，末行的非空字符串检查吃掉了每个合法 `:finish` 块）；
  `(minusp nil)` 2（`%apply-surface` 与 `%assert-current-surface-span`：`position` 缺位返回 NIL，
  比大小即 type error，把「不在当前 surface」的拒绝变成类型错误）；**JSON 数组当 Lisp 列表** 3
  （`sourceEventSeqs`、`messageSeqs`、`inserted`——数组在本仓是一般向量，`dolist`/`listp` 读不到）；
  列表交给写入器 1（`selected` 是 `push` 出来的列表，`json-stringify` 把它的首元素当对象键）；
  `(return)` 结束整条走查 1（扩展步事件分支跳的是 `loop` 而非当次事件的 `block continue`，其后的
  事件全不校验）；默认支要求字符串 1（源 `kind` 是本仓 intern 的关键字，later generation 新增的
  `agent-message` 因此被拒）；字符串比较写成 `EQ` 1（`plugin` 是插件名而非 intern 的判别式，
  `:compact` 与字符串永不相等，紧凑插件源的 `compactionId` 永远被判为「多余成员」）。
  发现方式：两处由 v1-to-v2 的移植作业撞上，其余由「找出所有 `cond` 非所在体末式的位置」与
  「逐点对照上游的 `for...of`/`Array.isArray`/`indexOf` 与本仓的 `dolist`/`across`/`position`」两次
  定向审计补齐。另有一条被报为缺陷实则不成立：`string=` 走 CL 的 string designator 协议，
  `(string= nil "x")` 返回 NIL 而不报错，与上游可选链同为假。
- **本批修掉 `plan/plan-mode` 的 10 处失败**（107 → 117 checks，现全过），根因四类：`first-heading`
  的 `multiple-value-bind` 少绑一个值（`cl-ppcre:scan` 返回四值，少绑一个会把整数当成寄存器向量，报
  `TYPE-ERROR expected-type VECTOR datum 16`）；两条配置拒绝的 `:report` 收尾引号与上游不符（应为
  反引号而非撇号，靠 `princ-to-string` 打印实际文本才看出，spec 的片段对不上文字）；测试夹具把
  `:parameters` 写成 `'()`（应为 `+empty-object+`，7 处）；`call-tool` 的 `:arguments` 同理（3 处）。
  前两类是源码缺陷，后两类是 §3.1 那条 JSON 值模型的误用（`{}` 与 `false` 不同）。
- **本批（批次①：host 面 `interaction` 三件）已落并复核**：`commands`（122 checks）、`user-questions`
  （35 checks）、`tool-ask-user`（37 checks），三个套件各自单跑通过，再并入全量串跑。复核方式是逐文件读
  源码与文件头「Differences from the original」、对着上游 `src/index.ts` 逐点核接口与语义、最后做
  `:force t` 强编。强编在 `commands/src/index.lisp` 里挖出一处**读取器级源码缺陷**：
  `command-runtime-register` 的文档字符串里混着未转义的双引号（字段名 `name` 与 `hint` 那两处），
  字符串在那里提前闭合、其后正文被读成代码，编译器报 `undefined variable: NAME` 与 `HINT`——这类缺陷
  只污染编译期，用例照样全绿。已改用反引号夹注。修后三个系统强编（含依赖共 32 个文件）零诊断。
- **编译期诊断**：既有 7 条，未新增——`llm/llm` 的 `SERVICE`、`messages-images.lisp` 的 `FILES`、
  `spill-local/cleanup.lisp` 的 `MODE`、`spill-policy/tests` 的 `INDEX` 三处、`redefining
  %UNIMPLEMENTED`。上述冷构建已逐条核对归属。一处订正：`session-format-v0-to-v1` 的
  `%assert-no-unresolved-tools` 另有一条 `; note: deleting unreachable code`（`(error …)` 之后的死
  `(return)`，HEAD 就有），它是一条 `note` 而非 `WARNING`，此前未被计入这 7 条；本轮顺手删掉死形式
  （上游该函数本没有尾句），该系统的 src 强编现已零诊断，计数仍为 7。本批三个新系统强编同样零诊断，
  未添新条目。
- 单系统可用 `asdf:test-system`；每个系统的套件在通过时逐条报告，失败时以非零退出。
- 上游对照：`deepseek-harness/` 是只读参考副本，测试夹具与用例名尽量与被移植的 spec 一一对应。

## 六、版本控制状态

- 最近一次提交：`4df03ce dsh.asd：载入总入口，一条命令编出全部 58 个系统`，已推送至 `origin/master`；
  该提交信息里的 58 是当时的计数，现在这条命令编出的是 86 个（见 §一）。在它之前依次是 `6755a96`
  的两处收尾、`e00b996` 的两处对齐与 `e909c45` 的 jzon 值模型收口。
- **未提交**：`storage/` 三件套（枢纽、JSON 后端、数据形态，三套系统 201 个 check）、
  `compaction/compaction-image-offload`（纯的一半，174 个 check）、`session/session-format-v1-to-v2`
  （218 个 check）、`session-format-v2-to-v3`（520 个 check）、`session-format-catalog`（171 个 check，
  含对兄弟包迁移本体的补齐）、`session-format-v0-to-v1` 的 10 处缺陷修复＋迁移本体＋两个 spec 的用例
  （49 → 108）、`session/session-persistence-jsonl`（638 → 732 个 check，含 4 处新查出的源码缺陷修复、
  新增的 `src/zstd.lisp` 真压缩层与 `tests/zstd.lisp`、以及掺入 `tests/generation.lisp` 的 zstd 迁移用例，
  见 4.3）、
  `shell/` 的 `shell`／`shell-env`／`bash-local`／`bash-sandbox`／`tool-bash`、`jobs/` 的 `jobs`／
  `jobs-local`（六套新系统 530 个 check）、`schemastery` 的显式 `false` 被默认值顶掉这一横切缺陷修复
  （204 → 207）、`subprocess-local` 的数据损坏修复（212 → 217）、`llm` 的附件图像／文件宿主路径接缝
  修复（`llm-deepseek` 494 → 496）、`preset/persona`、`fs/tool-str-replace-editor`、
  `context/agent-instructions`（136 → 260）、`fs/tool-fs-search`（369 个 check，检索后端经子进程接缝调系统 `rg`，见 §4.3）、
  `test-support/agent-loop-testkit`（21 个 check，见 §4.3 的基础设施决定）、
  `util/lazy-require`（3 个 check）与 `attachment/attachment`（82 个 check）、
  `fs/tool-fs`（419 个 check，`read_image` 组合条件注册，见 §4.3）、
  `plan/plan-mode`（117 个 check，含本批修掉的 10 处失败，见 §五）、
  本批的 `interaction/commands`／`interaction/user-questions`／`interaction/tool-ask-user`
  （三套新系统 194 个 check，含 `commands` 文档字符串未转义引号的读取器级缺陷修复，见 §五），
  上一轮把 jsonl 压缩层改成真 zstd（`session/session-persistence-jsonl/` 的 `src/zstd.lisp`、
  `tests/zstd.lisp`、`src/errors.lisp`、`.asd` 与 `tests/` 下四个文件头的改写，见 4.3）、
  本批的 `skill/skill`（新系统 154 个 check：按作用域分层的技能 provider 注册表、目录缓存与
  重试边界、模型可读的 `<skill_content>` 渲染，含一处 `string<` 返回失配下标被当作真值的修复，
  见 §二）、
  随之更新的 `dsh.asd`（85 → 86 个系统）与 `log.md`。工作区里 `storage/`、`compaction/`、
  `shell/shell/`、`jobs/`、
  `preset/`、`context/`、`test-support/`、`attachment/`、`util/lazy-require/`、`fs/tool-fs/`、
  `plan/`、`skill/`、`interaction/commands/`／`interaction/user-questions/`／`interaction/tool-ask-user/` 等仍是未跟踪目录，
  `session/`、`subprocess/`、`schemastery/`、`llm/`、`shell/tool-bash-persistent/` 的既有系统有改动。
  standard 档的其余行（见 §4.6）与 standard 档驱动尚未完工。
- 上一版记的 `subprocess-local/tests/terminal.lisp` 未转义引号修复在 `6755a96`：它曾让该文件报出一条
  清单外的 undefined variable——读取器在文档字符串的内嵌双引号处截断，正文多出一个裸符号与一段字符串
  常量，编译器把两者当无副作用丢掉，故只污染编译期；修后诊断回到既有 7 条。