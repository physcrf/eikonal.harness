# Deepseek Harness 核心的 Common Lisp 移植

> 2026-10-19：ASDF 系统名与包名已统一为 `eikonal.harness.*`（总入口
> `eikonal.harness`）；下文历史记录里的 `dsh.*` / `dsh` 是旧名。
>
> 2026-10-20：伞表改为生成物，并拆成无宿主核心与 host 两层；抽出 `boot/turn`，
> 把 minimal 档的 profile 与进程宿主分开。当前数字与口径见下面的「零」。

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，

## 零、2026-10-20 结构精简（当前口径）

四件事，都不改业务代码，只改边界与构建面：

1. **伞表改成生成物。** `eikonal.harness` 与新增的 `eikonal.harness.host` 由
   `tools/generate-umbrellas.py` 从目录树生成：前者 181 个无宿主系统，后者 22 个只服务
   进程外客户端（web 客户端的 HTTP 控制器、投影、检索、桌面集成、插件管理面、进程入口）。
   生成的伞不拉 `/tests`；`--check` 在伞表过期时失败。旧的手写伞表曾拉进 7 个
   `/tests`、漏掉 23 个源系统，头注还写着 122 个。
2. **抽出 `boot/turn`，把 minimal 档拆成 profile 与进程宿主。**
   `eikonal.harness.boot.turn` 是两档共用的「一次回合」API（preset 校验、建/续 agent、
   `run-turn`、`turn-transcript`）；`eikonal.harness.boot.minimal` 只剩 minimal 档的树、
   配置与装/拆；`eikonal.harness.boot.minimal-driver` 只剩 TCP socket、交互终端与
   `START`/`STOP`/`MAIN`。host 包不再 re-export profile/turn 的符号 —— 每档的 API 只从
   它自己的包出，本仓没有外部调用者。eikonal 的聊天后端因此不再依赖 minimal-driver：
   编辑器镜像里没有 socket、没有 terminal、没有 `sb-bsd-sockets`
   （`eikonal/dev/check-structure.lisp` 把这条钉住）。
3. **钩子三件套收敛。** 三个目录里曾各有一份「新代」`run-point` 实现与一份「旧代」
   `run-hook-point` 实现；新代从来没有编译通过（包名还是旧名、events 调用签名也对不上），
   却和旧代共用一个 src 目录、两个 `.asd` 各挑一半编译。删掉新代的 3 个 `.asd` 与
   `run-point.lisp` / `detached.lisp` / `tests/runner.lisp`，只保留实际在跑、91／106／92
   checks 全绿的旧代。
4. **修掉两处从未被构建暴露的缺口。** `speech-to-text` 没导出 `speech-snapshot` /
   `speech-resolve`（`api-speech-to-text` 引用它们，所以 host 伞第一次真正加载才炸）；
   `eikonal.mcclim/looks` 别名与 `eikonal.esclados` 死伞删除。eikonal 的 `chats.lisp`
   在 CHAT-BACKEND 与 STORE 的文档里写明是**显示缓存**，模型上下文的真源是后端自己的日志
   （harness standard 档的 JSONL），两者不是重复真源。

当前数字：203 个有源码系统 = 181 核心 + 22 宿主；202 个 `/tests`；205 个 `.asd`。
下面第一～七节按当前口径维护；逐批细节见 §七 的历史索引。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.2.1-rc.2`（commit `687f282e`）**，`deepseek-harness/`（实际在仓库外的 `../_reference/deepseek-harness/`，
  这里留符号链接）与 `.trae/` 一同排除在版本控制之外；0.1.6-alpha.2（`ddefc45f`）是上一轮的基线。下文每一处「上游 N 行」
  都是钉住的那个版本下 `wc -l` 出来的，换版本就要重核。
- 本仓库是 **203 个有源码的 ASDF 系统**（2026-10-20 重数；另有 202 个 `.../tests`
  系统，目录里共 205 个 `.asd`），`vendor/` 的七个系统各一个平级目录，`packages/` 的按上游
  路径镜像（如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`、
  `storage/storage/`），各有自己的 `.asd` 与 FiveAM 套件。总入口是两个**生成**的伞文件：
  `eikonal.harness`（无宿主核心，181 个系统）与 `eikonal.harness.host`（只服务进程外
  客户端的 22 个系统）；`(ql:quickload "eikonal.harness")` 一次编出核心那 181 个，它自己
  没有组件，也不拉任何套件。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。`dexador` 由 `util/http` 直接依赖（HTTP 传输），
  `plump`（20260101-git 分发版，经 `array-utils`／`documentation-utils`）由 `web/tool-web` 直接依赖
  （HTML 解析，替代上游的 turndown 自带 DOM）。`cl-quickcheck`（20200610-git）只由 `util/json`
  的套件依赖（随机性质测试），不进程运行时依赖图。


## 二、当前结构（203 个系统）

系统名与包名同形；每个系统目录一份 `.asd`，源系统在前、`.../tests` 在后。两个伞**由目录树生成**
（`tools/generate-umbrellas.py`；新增/删除系统后重跑，`--check` 在过期时失败）：

| 伞 | 系统数 | 内容 |
|---|---|---|
| `eikonal.harness` | 181 | 无宿主核心：vendor、util、llm、boot（app-boot／turn／minimal／standard-driver）、core、session、fs、tools、skill、web、subagent、ssh、lsp、mcp、workflow…… |
| `eikonal.harness.host` | 22 | 只服务进程外客户端：HTTP 控制器、web 客户端投影与检索、桌面集成、插件管理面、CLI 与 minimal-driver |

按目录（括号内为其中属于 host 伞的数量）：

| 目录 | 系统 | 目录 | 系统 | 目录 | 系统 |
|---|---|---|---|---|---|
| acp | 1 | api | 3 (3) | apps | 1 (1) |
| attachment | 2 | boot | 10 (6) | compaction | 5 |
| computer-use | 1 | context | 3 | core | 8 |
| credentials | 4 | deliverables | 2 (1) | experimental | 20 (5) |
| extensions | 1 | feedback | 1 | fs | 7 |
| goal | 4 | guard | 2 | host | 1 (1) |
| identity | 1 | interaction | 5 | jobs | 3 |
| llm | 7 | lsp | 3 | mcp | 2 |
| plan | 1 | preset | 4 | ptc-runtime | 2 |
| sandbox | 3 | schedule | 2 | sdk | 1 |
| session | 18 (1) | session-query | 2 (2) | settings | 1 |
| shell | 6 | skill | 5 | spill | 3 |
| ssh | 4 | storage | 4 | subagent | 7 |
| subprocess | 2 | telemetry | 1 | terminal | 2 |
| test-support | 1 | todo | 1 | util | 19 (1) |
| web | 6 | workflow | 3 | workspace | 1 (1) |
| vendor（cordis 等 7 个） | 7 | | | | |

六层依赖方向：`eikonal.sdl2` → `eikonal.mcclim` → `eikonal`（GUI）→ 可选
`eikonal.chat.harness` → `eikonal.harness`（核心）。harness 不依赖任何 GUI 系统。

逐系统的依赖、行数与 checks 不在本文件维护：`.asd` 的 long-description、各套件与 git 历史是来源。
2026-10-20 之前的覆盖总表（135 系统 × src/tests/checks）见该文件的旧版本（`git log -p -- log.md`）。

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

> 本节只保留**当前仍成立**的结论。行文里对旧 `§二` 逐系统行注、`§4.x`、`§7.x` 的引用
> 指向已压缩的逐批记录，可在 git 历史里按编号检索（见 §七）。

### 4.1 尚未修的既有缺陷

（本节 2026-10-12 按全仓审计的修复结果订正过一遍；每条都给出现在的状态与所在批次。）

- **`messages-images.lisp` 的 `request-files-resolve` 实参错位** —— **已修**（§4.17 ㉔.8）。
- **`boot/app-boot` 的测试把 `HTTP_PROXY` 留在进程环境里** —— **记录已过期**：`the-home-layer-may-still-set-a-proxy`
  现在只往 home 的 `.env` 写文件，全仓没有 `(setf (uiop:getenv "HTTP_PROXY") …)`，进程环境只剩 `DSH_HOME`
  且由 `unwind-protect` 还原。与代理有关的 HTTP 测试仍可自行绑掉 `*default-proxy*`（`util/http` 的
  deadline 线程现在会把调用方的动态绑定带进去，见 §4.21 ㉘.1）。
- **`core/agent-loop` 的分组失败纪律** —— **已评估，不改**：`core/tools` 确实把 dispatch 错误收成
  `:final-result`，该失败分支现在只能经**超时**路径到达，而超时路径上「不排干在途」是有意的（等一个已证明
  不会返回的 body 没有意义）；另在 §4.21 补记了「拆除会阻塞」这一面（`end-kernel :wait t` → `:wait nil`，
  §4.19 ㉖.3）。
- **兆字节级字符串写得出读不回** —— **仍未修**，理由不变（正解是分块，不能靠给写出侧加界消除）。
- **`web-fetch-http` 的响应上限过去不是内存上界** —— **已修**（§4.23 ㉚.1：上限交给传输，声明超限直接拒、
  否则最多读「上限 + 一元组」）。
- **`schemastery` 把 `{}` 读反（`+EMPTY-OBJECT+` 仍被 `resolve-dict`/`resolve-object` 拒）** —— **仍未修**；
  出货的两个驱动都不经过该边界（配置来自 Lisp 数据），见 §4.3。
- **`util/lazy-require` 的 specifier 失败不缓存、`home-paths` 的 `canonicalizeWatchPath` 等未移植项** —— 见 §4.3。


### 4.2 运行环境相关的门禁

- **沙箱对 `/dev/ptmx` 的放行按窗口翻转**：同一命令在不同窗口可能一个报
  `TRAE Sandbox Error: Not allow operate files: /dev/ptmx…`、另一个放行。整棵树的冷构建若在一个
  sbcl 镜像里从头跑，会拒掉 `/dev/ptmx`，真终端用例整批失败。跑 terminal 系列测试要
  带 `dangerouslyDisableSandbox`，并按当次输出里的门禁报文判断结果。
- **SBCL 的 `:pty t` 不执行 `setsid`**：需用 `setsid -c -w` 启动子进程，pty 才成为子进程的控制
  终端（否则 `tpgid` 恒 0、bash 报 "no job control"）；读 PTY 要直接读主端描述符，不用
  `process-pty` 流。
- **本机 bwrap 建不了 namespace，workspace-write 因此整体 fail-closed**（2026-10-07 实测）：
  `/proc/sys/kernel/unprivileged_userns_clone` 是 1、`max_user_namespaces` 也够，`unshare -U true`
  能过，但 `bwrap` 连 `bwrap --ro-bind / / -- true` 这种最小 profile 都报
  `No permissions to create a new namespace, likely because the kernel does not allow
  non-privileged user namespaces`（`apparmor_restrict_unprivileged_userns` = 1，bwrap 被 AppArmor 挡）。
  这不是移植缺陷：探测如实返回「不可用」，`sandbox-local` 于是以 `SANDBOX_UNAVAILABLE` 拒绝每一次
  `workspace-write` 包裹，绝不退回未受限 argv；standard 档真回合里 bash 工具把这条拒绝原样报给模型
  （见 §4.8）。要在本机真跑受限命令，需放开该 AppArmor 开关或补 Landlock 那一档；在此之前 eikonal
  侧靠 `~/.eikonalrc` 的 `DSH_PERMISSION_MODE=danger-full-access` 让工具可用（危险档按设计绕过沙箱）。
- **沙箱内 root 拥有的文件一律呈现为 uid/gid 65534，ssh 因此拒读系统配置**（2026-10-09 实测）。
  这次 bash 工具确实跑在 bwrap 里（`/proc/1/cmdline` = `bwrap --ro-bind / / --dev /dev --unshare-pid
  --proc /proc --die-with-parent --tmpfs /tmp --bind <workspace> <workspace> -- bash -c …`，与上游
  `bwrapProfileArgs` 一字不差），所以本机这条「建不了 namespace」的门禁**未必**每次都挡：能包裹时它
  包裹，包裹后就有下面这个副作用。沙箱里 `id -u` = 1000、自己建的文件也是 1000，但 `/etc/passwd`、
  `/usr/bin/ls`、`/usr/bin/env` 这些 root 拥有的文件全报 **65534**（`/proc/self/uid_map` 只映射一个
  uid，root 落进溢出值），宿主终端看则是正常的 0。后果是 **ssh 客户端读配置时的属主校验失败**：
  `Bad owner or permissions on /etc/ssh/ssh_config.d/20-systemd-ssh-proxy.conf` —— 该文件其实是
  `root:root`、`644`，而检查条件是 `(st_uid != 0 && st_uid != getuid()) || (st_mode & 022)`，沙箱里
  65534 与 0、1000 都不等，于是每一条走 ssh 的 `git push`/`fetch`（含 eikonal 聊天面板里那个 agent 的
  push）都在沙箱内报错，宿主终端完全不受影响。处置：`~/.gitconfig` 写
  `core.sshCommand = ssh -F /dev/null`（给了 `-F` 之后 OpenSSH 连系统级 `ssh_config` 一起忽略；本机没有
  `~/.ssh/config`，因此没有别的配置被跳过），2026-10-09 由用户确认保留。

- **`fs/fs-sandbox` 的 containment 用例需要一个可写的 home（2026-10-12 实测）**：夹具的
  `outside-temp-parent` 刻意把 scratch 放在临时授权之外——先取 `uiop:temporary-directory` 的父目录，若那就是
  文件系统根（本机 `/tmp` 正是如此）就退回 home。本机 home（`/home/crf`）在会话沙箱的 workspace 之外，只读，
  于是 `(sb-posix:mkdir …)` 报 `Read-only file system (30)`，该套件整批失败（**与代码无关**）。要在本机跑它，
  要么给 home 写权限，要么把 `TMPDIR` 指到一个其父目录可写的位置。

### 4.3 与上游的已知差异

移植覆盖了 0.2.1-rc.2 的非 GUI 决策面；逐系统差异写在各自文件头的
“Differences from the original”，2026-10-12 的逐条缺口表已归档在 git 历史里
（`git log -p -- log.md`）。这里只留跨系统的口径：

- **明确不做**：`client/*`、Windows 一族（`pwsh-*`、`win32`、`sandbox-windows-acl`）、
  `native/`、`apps/`、`website/`、桌面/Electron、`*invariant.ts` 伴随插件。
- **没有对应设施**：文件监视器（`settings`/`skill` 不带 watcher）、YAML 读取器、
  IANA 时区库、OTel SDK、Node link 模式与模块图、`AbortSignal`（用可轮询的
  `util/timeout` 代替）。需要这些的上游用例一并记档。
- **只做接缝、不落实现**：`llm-retry` 的决策核心、`compaction` 的计价接缝
  （`token-meter` 由组合方挂）、`profile` 的层组合；模块解析那一半不做，配置清单是
  Lisp 数据。
- **平台与语义差异**：JSON/整值浮点、目录排序（码点序）、摘要用 MD5、`fs-local` 的
  秒级版本令牌、同步而非事件循环的回合——细节见 §4.4、§4.5 与各文件头。
- **已补齐、不再列缺口**：`mcp-client`、`session-persistence-jsonl`、`token-meter`、
  `lsp`/`ssh`/`acp`/`workflow`/`session-query`/`storage-sqlite` 都已落地；旧表把它们
  记成“未移植”，以本仓系统目录为准。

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


### 4.6 standard 档的口径

目标：一个驱动把 host 面与 agent 面两棵树整棵挂起来，且 `inactive-entries` 为空。

- **成分**：host 面 53 行（52 行 + 本端口新增的 `agentPresets` 注册表行）、agent 面
  15 个顶层条目／19 行；行是 Lisp 数据，经 `boot.app-boot` 挂载。
- **2026-10-02 削减**：不做 webui（只取 `bundle/base` 的 host 面，不列 `bundle/web-app`
  那棵补丁）；不做 delegation／workflow（`agent.cordis.yml` 的 `delegation` 组与
  `workflow` 一族整块去掉）。`boot/standard-driver/src/tree.lisp` 里这些行标 `cut` ——
  **不是没移植**：subagent 一族与 workflow 系统后来都落了，只是标准档不组合它们。
- **运行**：`(asdf:test-system "eikonal.harness.boot.standard-driver")` 断言整树 0 inactive；
  `main` 打印 `standard driver: N rows declared, 0 inactive`。
- **判据**：任何一行 pending 都算失败；新增/删除行要同时改 `+omitted-host-rows+`／
  `+omitted-agent-rows+` 的理由表。

## 五、验证

- 伞：`python3 tools/generate-umbrellas.py --check`
- 全仓编译：`(asdf:load-system "eikonal.harness")` / `(asdf:load-system "eikonal.harness.host")`
- 单系统：`(asdf:test-system "…")`（失败以非零退出）
- 四仓结构门禁（含编辑器构建）：`eikonal/dev/check-all.sh`；`--full` 加聊天后端审计
- **2026-10-20 实测**：核心伞 181 与 host 伞 22 均加载通过；编辑器在 no-chat／standard／minimal
  三种配置下构建通过；结构 14/14；聊天后端审计 43/43；钩子 91／106／92；`boot/turn` 30；
  `boot/minimal-driver` 66；SDL2 自检与 McCLIM SDL2 后端 135 全过。
- 历史：批次①～㉓ 的 21625 checks 是 2026-10-12 前的口径，不再逐个复述；checks 以现跑为准。
- 环境门禁（`/dev/ptmx`、bwrap/AppArmor）见 §4.2。

## 六、版本控制

- 本 checkout 是独立 git 仓库（无 remote）；`deepseek-harness/` 与 `.trae/` 排除在版本控制之外。
- 2026-10-20 的结构改动在工作树里未提交，`git status` 可见；提交历史即逐批变更记录。
- 本文件只保留当前口径与里程碑索引；旧版本（含逐批细节）在 git 历史里。

## 七、历史索引

旧版按批次记录每次落地（§4.7～§4.53、§7.1～§7.329，约 7000 行）。压缩后只留里程碑；
按日期或关键词检索旧版本：

```sh
git log --oneline -- log.md          # 每次改动
git log -p -- log.md                 # 旧条目全文
git log -S "§4.48" -- log.md         # 按旧编号找
```

| 时间 | 里程碑 |
|---|---|
| 2026-09-29～10-02 | minimal driver；standard 档的削减口径（不做 delegation / webui） |
| 2026-10-03 | standard 档驱动落地；credentials-local、attachment-local、token-meter 复查 |
| 2026-10-07 | fs-sandbox／sandbox-local；bwrap 门禁判明 |
| 2026-10-08～12 | 全仓审计与 P0/P1/P2 修复；http 超时、连接池、SBCL 绑定栈 |
| 2026-10-13～16 | session V4 迁移链；真增量投递；传输失败原因；llm-retry |
| 2026-10-15～17 | delegation 一族（subagent 接缝、spawn/fork、codex/acp）；sdk/protocol |
| 2026-10-17～19 | 上游 0.2.1 跟进（working directory、presence/typed boundaries、restarts、线程词汇） |
| 2026-10-18～19 | session-query、mcp-client、lsp、ssh、acp、workflow、storage-sqlite；性能六批 |
| 2026-10-20 | 结构精简：生成伞、host 层拆出、boot/turn 抽取、钩子双代清理（§零） |
