# Deepseek Harness 核心的 Common Lisp 移植

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，
清理前的副本另存在 `/tmp/log.md.bak`。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**，`deepseek-harness/` 与 `.trae/`
  一同排除在版本控制之外。下文每一处「上游 N 行」都是这个版本下 `wc -l` 出来的，换版本就要重核。
- 本仓库是 58 个 ASDF 系统，`vendor/` 的六个系统各一个平级目录，`packages/` 的按上游路径镜像
  （如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`），各有自己的 `.asd` 与 FiveAM 套件。
  另加根目录的 `dsh.asd`，一个只列名字的总入口：`(ql:quickload "dsh")` 一次编出全部 58 个，它自己
  没有组件，也不拉任何套件。所以目录里有 59 个 `.asd`，而有源码的系统仍是 58 个。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。

## 二、覆盖总表（58 个系统）

src／tests 是 CL 侧行数，checks 是该系统 FiveAM 套件的断言数（全量串跑时累加）。下表只列有源码的
58 个系统；根目录的 `dsh.asd` 是它们的名字汇总，没有源码与套件，故不占一行。

| 系统 | 对应上游 | src | tests | checks |
|---|---|---|---|---|
| `cordis/` | `vendor/cordis` | 2828 行 | 1893 行 | 421 |
| `schemastery/` | `vendor/schemastery` | 1529 行 | 527 行 | 204 |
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
| `llm/llm/` | `packages/llm/llm` | 4621 行 | 2912 行 | 623 |
| `llm/llm-retry/` | `packages/llm/llm-retry`（决策核心） | 301 行 | 400 行 | 71 |
| `llm/deepseek-llm-api-extensions/` | `packages/llm/deepseek-llm-api-extensions` | 447 行 | 232 行 | 30 |
| `llm/llm-deepseek/` | `packages/llm/llm-deepseek` | 6670 行 | 2716 行 | 494 |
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
| `session/session-projection/` | `packages/session/session-projection` | 1029 行 | 929 行 | 85 |
| `session/session-format/` | `packages/session/session-format` | 1344 行 | 880 行 | 126 |
| `session/session-format-v0-to-v1/` | `packages/session/session-format-v0-to-v1` | 3194 行 | 559 行 | 49 |
| `session/session-persistence/` | `packages/session/session-persistence` | 911 行 | 379 行 | 61 |
| `ptc-runtime/ptc-runtime/` | `packages/ptc-runtime/ptc-runtime` | 467 行 | 267 行 | 44 |
| `sandbox/sandbox/` | `packages/sandbox/sandbox` | 1037 行 | 586 行 | 100 |
| `sandbox/sandbox-policy/` | `packages/sandbox/sandbox-policy` | 475 行 | 478 行 | 43 |
| `interaction/user-approval/` | `packages/interaction/user-approval` | 446 行 | 793 行 | 94 |
| `subprocess/subprocess/` | `packages/subprocess/subprocess`（接缝） | 979 行 | 545 行 | 113 |
| `subprocess/subprocess-local/` | `packages/subprocess/subprocess-local`（自写 CL 后端；PTY 那一半见第四节） | 2965 行 | 1350 行 | 212 |
| `terminal/terminal/` | `packages/terminal/terminal`（接缝） | 1474 行 | 719 行 | 69 |
| `terminal/terminal-bash/` | `packages/terminal/terminal-bash`（常驻 shell 后端；`@xterm/headless` 以窄响应器替代，pwsh 不移植） | 2653 行 | 2303 行 | 979 |
| `shell/tool-bash-persistent/` | `packages/shell/tool-bash-persistent`（minimal 档的 `bash` 工具） | 1071 行 | 909 行 | 115 |
| 合计 | | 68633 行 | 52400 行 | 12708 |

上游覆盖面（逐步补齐的批次）：`vendor` 七系统、`packages/util` 十六目录中的十个、
`packages/spill` 三个目录、`packages/llm` 七个目录中的四个、`packages/boot` 的三个、
`packages/core` 的六个、`packages/session` 的两个、`packages/fs` 的三个、
`packages/settings` 与 `packages/credentials`、`packages/identity`、`packages/interaction`、
`packages/ptc-runtime`、`packages/sandbox`、`packages/subprocess`、`packages/terminal`、
`packages/shell`，以及本项目自造的两个地基 `util/json`、`util/http` 与一个最小驱动
`boot/minimal-driver`。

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

读法与上游运行时有三处不一致：jzon 报行与列（本项目把行／列换算成字符偏移，jzon 的两个内部
访问器只在一处出现）；`-0` 读成浮点 `-0.0d0`（上游读法给整数 0）；孤立低代理 `\uDC00` 可读入
（SBCL 的 `character` 装得下，上游读法在入口拒绝，写回仍转义，故原样往返）。另有两处是照抄
而不是选的：重复键保留最后值（首位次、末值），字符串里的 C0 必须转义。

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

### 4.2 运行环境相关的门禁

- **沙箱对 `/dev/ptmx` 的放行按窗口翻转**：同一命令在不同窗口可能一个报
  `TRAE Sandbox Error: Not allow operate files: /dev/ptmx…`、另一个放行。整棵树的冷构建若在一个
  sbcl 镜像里从头跑，会拒掉 `/dev/ptmx`，真终端用例整批失败。跑 terminal 系列测试要
  带 `dangerouslyDisableSandbox`，并按当次输出里的门禁报文判断结果。
- **SBCL 的 `:pty t` 不执行 `setsid`**：需用 `setsid -c -w` 启动子进程，pty 才成为子进程的控制
  终端（否则 `tpgid` 恒 0、bash 报 "no job control"）；读 PTY 要直接读主端描述符，不用
  `process-pty` 流。

### 4.3 未移植或只做一半的部分

- `vendor/hmr`（要文件监视器）；`util/brand`、`util/package-manifest`、`util/lazy-require`
  （纯类型层或无调用方）；`util/http-proxy` 只做策略那一半；`util/native-command` 暂缓；
  `util/values` 的 `WeakMapWithValues` 暂缓。
- `schemastery` 的 `schema-date` 定不移植（时间在本仓库按层分三种表示，历法机器归 `schedule/`）。
- `llm/token-meter`、`llm/llm-pi-ai`、`plugin-package-inventory-deepseek` 定不移植；
  `llm/llm-retry` 只落决策核心，插件不落。
- 各包的 `invariant.ts` 与其 spec 一律不移植（要 `dsh-invariants`）。
- `profile` 的层组合已做，模块解析那一半不做（无模块图）。配置清单随之改成 Lisp 数据
  （`manifest.lisp`、`cordis.patch.lisp`）。
- `fs` 的 `fs-sandbox` 与三个工具（`tool-fs`、`tool-fs-search`、`tool-str-replace-editor`）未做；
  `fs-local` 的 `win32.ts` 与四个 `invariant.ts` 不移植。
- `credentials/authorization`、`credentials/credentials-local` 留在上游；
  `settings-file` 没有文件监视器（`chokidar`）也没有 YAML。
- `llm-deepseek` 的 Messages `types.ts` 不移植（纯类型）。
- `boot/cmdline` 的 `exitOnStdinEnd` 不移植（CL 的流没有可订阅的 EOF 事件，stdio 应用尚未做）。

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
- SSE 分帧自写（上游用 `eventsource-parser`）；流式与空闲看门狗整体缺席，两个协议适配器因此
  只剩一次同步调用。
- 未挂持久化后端时 disposal 不关写路径，这与上游「恒有 handle」的差异是一处挂载差异而非缺陷。

### 4.5 摘要算法与格式偏差

- 会话目录名与上传索引的命名空间摘要用 **MD5**，不是上游的 SHA-256（前者只是本机表里的键／
  目录名，无外发语义）。
- `settings-file` 写紧凑 JSON（上游 `JSON.stringify(root, undefined, 2)` 缩进）。
- 目录列举排序是码点序（上游 `localeCompare` 依赖 locale）。
- `fs-local` 的版本令牌降到秒级（上游带纳秒）。

## 五、验证现状

- **全量**：58 个测试系统串在一个 sbcl 镜像里跑，**12708 个 check、Pass 12708、Skip 0、Fail 0**。
  本行数字取一次删净 fasl 的全树冷构建（583 个文件），逐系统的 check 数即该次串跑的累加。
  跑 terminal 系列需 `dangerouslyDisableSandbox`（见 4.2）。
- **编译期诊断**：既有 7 条，未新增——`llm/llm` 的 `SERVICE`、`messages-images.lisp` 的 `FILES`、
  `spill-local/cleanup.lisp` 的 `MODE`、`spill-policy/tests` 的 `INDEX` 三处、`redefining
  %UNIMPLEMENTED`。上述冷构建已逐条核对归属。
- 单系统可用 `asdf:test-system`；每个系统的套件在通过时逐条报告，失败时以非零退出。
- 上游对照：`deepseek-harness/` 是只读参考副本，测试夹具与用例名尽量与被移植的 spec 一一对应。

## 六、版本控制状态

- 最近一次提交：`6755a96 收尾两处：log.md 的账目订正，subprocess-local/tests 文档字符串里未转义的引号`，
  已推送至 `origin/master`。在它之前依次是 `e00b996` 的两处对齐与 `e909c45` 的 jzon 值模型收口。
- 本文件随本次收尾一并更新，记根目录新增的 `dsh.asd`，并把 §一 与 §二的系统计数说成「58 个有源码的
  系统加一个总入口」，免得目录里的 59 个 `.asd` 被读成 59 个移植系统。
- 上一版记的 `subprocess-local/tests/terminal.lisp` 未转义引号修复在 `6755a96`：它曾让该文件报出一条
  清单外的 undefined variable——读取器在文档字符串的内嵌双引号处截断，正文多出一个裸符号与一段字符串
  常量，编译器把两者当无副作用丢掉，故只污染编译期；修后诊断回到既有 7 条。