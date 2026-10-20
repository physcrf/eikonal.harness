# Deepseek Harness 核心的 Common Lisp 移植

> 2026-10-19：ASDF 系统名与包名已统一为 `eikonal.harness.*`（总入口
> `eikonal.harness`）；下文历史记录里的 `dsh.*` / `dsh` 是旧名。
>
> 2026-10-20：伞表改为生成物，并拆成无宿主核心与 host 两层；抽出 `boot/turn`，
> 把 minimal 档的 profile 与进程宿主分开。当前数字与口径见下面的「零」。

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，
清理前的副本另存在 `/tmp/log.md.bak`。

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

- 上游副本钉在 **`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**，`deepseek-harness/` 与 `.trae/`
  一同排除在版本控制之外。下文每一处「上游 N 行」都是这个版本下 `wc -l` 出来的，换版本就要重核。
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

### 4.3 未移植或只做一半的部分

- **`mcp/mcp-client` 整件未移植（2026-10-12 审计补记）**：上游的 JSON-RPC 分帧与 id 关联、initialize
  握手、stdio 进程生命周期与超时、错误对象映射、`McpResourceProvider` 实现，在本仓**没有对应系统**——
  `eikonal.harness.asd` 只列 `dsh.mcp.mcp-resources`，而这条此前既不在本节的清单里、也没有别的记录。后果是
  `mcp-resources` 的三件工具端到端不可用：本仓没有任何组件能创建 provider。要接上得先把 client 那一半
  移植进来（或由一个宿主提供等价的 provider）。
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
- `fs` 的四个后端已全部落齐（`fs`／`fs-local`／`fs-observation-policy` 三件服务，加 **`fs-sandbox`**：
  沙箱围栏的文件系统后端，继承 `fs-local`，只给 `writeText`／`editText` 两个变更加上按次调用的策略检查、
  拒绝时抛 `FS_SANDBOX_DENIED`，并在委托前重新规范化目标、用新目标写入，避免「此处检查、彼处写入」的窗口；
  住 `/tmp` 与用户临时区则在 `sandbox` 服务的 `writableRoots` 里，两个执行方言共用同一份可写根，故
  「写工具不能写 `/tmp` 而 bash 能」的不对称不会出现），连同三个 `fs` 工具
  （`tool-fs`／`tool-fs-search`／`tool-str-replace-editor`）齐备。
  它读 `ctx.shell.sandboxMode` 式的部署默认模式，per-call 的加宽由审批升级盖一个更宽的策略；
  包含判定先用词法快路，拼写不同时用设备/索引节点身份兜底（识别别名等价根），residual TOCTOU 与上游一样收紧
  到委托前重算、并对该威胁模型接受。`fs-local` 的 `win32.ts` 与四个 `invariant.ts` 不移植。
- `credentials/authorization` 留在上游；`credentials/credentials-local` 已随批次⑫ 落地（见 §二 行注与 §六），
  理由是 standard 档 host 面的 `credentials` 行就指向它；与 `settings-file` 一样，它没有文件监视器
  （`chokidar`）也没有 YAML。
- **`web/tool-web` 的 HTML→Markdown 不是直接移植**：上游用 `turndown`（自带 domino DOM）＋
  `@joplin/turndown-plugin-gfm`，本仓没有 DOM 库也没有 turndown，经用户裁定改为引入 quicklisp 的
  `plump`（2.0.0 分发版，直接依赖 `array-utils`／`documentation-utils`）做解析，再自写 Markdown
  序列化器复刻上游配置的 turndown 行为——ATX 标题、围栏代码块、`-` 列表标记、GFM 表格与删除线、
  `removeNonVisibleContent` 规则（`script`／`style`／`noscript`／`template`／`iframe`／`object`／`embed`、
  `hidden` 属性、`aria-hidden=true`、`input[type=hidden]`、内联 `display:none`／`visibility:hidden|collapse`）、
  以及两条自定义表格规则（单元格不自展 `colspan`、行尾按 `align` 或 `style.text-align` 生成 `:---`／`---:`／
  `:---:` 分隔行）。`exceedsConversionDepth` 的深度预检是纯字符串扫描，逐行照搬。凡因 plump 与 domino
  对畸形 HTML 的纠正规则不同而输出有出入处，记在该系统 `html-to-markdown.lisp` 的文件头。
  **未移植的用例**：`integration.spec.ts` 中依赖 `dsh-tool-call-timeout-policy`（未移植）的超时用例、
  `spill.spec.ts`（依赖未移植的 `spill-policy` 自动留存插件）、以及三条 `vi.spyOn(TurndownService…)`
  用例（改为断言可观察输出）；集成用例的 loopback HTTP 服务器改由两个提供方自己的传输接缝代替。
- `llm-deepseek` 的 Messages `types.ts` 不移植（纯类型）。
- `boot/cmdline` 的 `exitOnStdinEnd` 不移植（CL 的流没有可订阅的 EOF 事件，stdio 应用尚未做）。
- `packages/compaction` 已五件齐备：接缝 `compaction`（事件词表、`CompactionEngine`、checkpoint 来源、
  tool-pairing 平衡）、后端 `compaction-basic`、`compaction-image-offload`、`compaction-tool-result-pruner`、
  人的 `/compact` 命令。`compaction-image-offload` 的投影那半是 jsonl 后端读含 `image/offload` 日志所必需
  的（`dsh.core.session` 的 `+message-projection-event-types+` 把 `image/offload` 列为「没有解释器就拒绝
  折叠」），插件那半（`index.ts`：注册投影＋两个恢复监听器）随接缝一并落地。三处按本仓惯例留的口子：
  `compaction` 的 `invariant.ts`（要 `dsh-invariants`）与 `client.ts`（只有线格式）不移植；
  `compaction-image-offload` 的两个端到端 spec 需真实 agent-loop＋`token-meter`，未移植，两个恢复决策
  改为可直调的函数（照 `llm-retry` 先例）；`compaction-tool-result-pruner` 与 `compaction-basic` 都真依赖
  `@deepseek-ai/dsh-token-meter` 的计价（每条 `compaction/prune` 与每个 checkpoint 的价格都要写进日志），
  该包未移植，故把「谁来计价」做成**显式接缝**而不是自造估算器：pruner 取一个 `:estimate-message` 参数、
  缺它就报 `missing-estimator-error`；basic 后端在 `meter.lisp` 里定义 `token-meter` 服务名与
  `token-meter-measure`／`token-meter-estimate-message` 两个泛型，由组合方实现（同 `llm-retry` 的
  ENVIRONMENT 做法）。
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
- `attachment-local`（图像附件提供者）**已随批次⑫ 第三件落地**（见 §二 行注、§4.6 与 §六）：原生图像库
  `sharp` 按 **zstd 同一先例**处置——不引入外部二进制，需要它的四条路径（解码与元数据探测、归一化重编码、
  请求图变换，以及读回时的头探测）以专用条件 + 可路由 `code` 明确拒绝并记档，不需要它的路径全部实现
  （不可变对象发布协议、逐字节文件存储、压缩上限判据、编码阶梯的判据逻辑、规范化透传判据、请求图身份）。
  另有一处本仓新增：内容寻址要 SHA-256，而本仓没有 crypto 库，故手写了 SHA-256（同 `context/agent-instructions`
  对 SHA-1 的处理）。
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
- **`skill/skill-filesystem` 已落（142 checks），两处按本仓惯例不做**。其一是**文件监视器**：上游
  `src/index.ts` 里约三分之一的篇幅是 `SkillWatchManager`（Chokidar 句柄、缺失根探测、按项目数上限、
  合并失效），本仓没有文件监视器——`util/home-paths` 因此不移植 `canonicalizeWatchPath`，
  `settings-file` 同样不带 watcher——故监视器、`watch` 一族配置字段（含 `watchUsePolling`／稳定性窗口／
  间隔／项目上限／链接跟随）与整份 `tests/skill-filesystem-watcher.spec.ts` 及 spec 里五条驱动监视器的
  用例一并留下；留下的是目录真正依赖的那一半：发现、解析、取数，以及**首方 `fs/observed` 的同步失效
  通路**（正是上游自己那条 `without a watcher` 用例走的路径）。其二是 **`yaml` 依赖**：上游用 `yaml`
  包解析 frontmatter，本仓没有 YAML 库（`settings-file` 同样「没有 YAML」），故新增 `src/yaml.lisp`
  读一个**记档的子集**（块映射与嵌套、标量块 `|`／`>`、单双引号标量、流集合、核心 schema 的
  标量与整数解析；锚点／别名／标签／多文档／合并键／复杂键／跨行标量一律**报错**而非读成别的东西），
  子集之外只丢该文件一个，与上游「解析失败丢该文件」的结局相同。另有三处形态差异记在文件头：
  provider 同步（信号在入出两侧各查一次）、`dispose` 只落一个标志位（无监视器可关）、以及无 fs 服务时
  的宿主回退改为走 `dsh.fs.fs-local` 的 `directory-entry-names` 与 `read-whole-text`（故该路径下二进制
  样本也是 `FS_NOT_TEXT`，上游 `readFile(…, "utf8")` 会替换非法字节）。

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
