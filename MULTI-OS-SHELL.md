# 多操作系统下的 shell 能力层：可行性分析

> 结论先行，论证在后。本文是**可行性设计**，不是支持声明；当前实现仍只支持
> SBCL + Linux（见 [`README.md`](README.md) 的平台支持）。只谈设计与代价，不含实现。
> 前提约束：**不追求 bash 语法兼容**，只要求覆盖 bash 提供的*能力*。

## 零、结论摘要

| 目标 | 判断 |
|---|---|
| 用 Lisp 实现 bash **语法**解释器 | ✗ 不合理：成本集中在解析与展开语义，换不来可移植性 |
| 用 Lisp 实现**命令/编排能力层**，以结构化描述为输入 | ✓ 合理：注入面消失，可白名单、可审计 |
| 在 Linux / macOS / \*BSD 上运行 | ✓ 现状（仅 Linux）/ 基本可行：macOS Seatbelt 是上游设计、BSD 需替换 `/proc` 等 |
| Windows 非交互命令执行（A 档） | ✓ 可达，中等工作量；难点在进程树回收 |
| Windows 完整交互终端（B 档） | △ 可行但不建议自研：ConPTY + FFI 是单点最大风险 |
| Windows 沙箱（C 档） | ✗ 无等价物：AppContainer/受限令牌/Job 与 bwrap 不是同一抽象 |
| 多个 Lisp 实现 | △ 分层可行：FFI 密集部分（PTY/job object）只有 SBCL/CCL 能承担 |
| 远端异构主机 | ✓✓ 最高性价比：复用远端已有的 sh/bash，本地只做序列化 |

**能力层值得做；把“多操作系统”理解为“Windows 原生完整终端”是把成本估错了方向。**
可行性边界不是语言，而是 PTY、进程树回收、沙箱执行体——它们在 Windows 上都没有廉价
的等价物。

## 一、问题陈述

现状：`shell` 服务的请求是 `(:command "…" …)`，即 **bash 源码字符串**（见
`native/shell/src/shell-vocabulary.lisp`）；`tool-bash` 把 `command` 原样交给 `bash -c`，
持久变体用 `eval --` 维持会话（`native/tool-bundle/src/tool-bash-persistent-index.lisp`）；
`bash-sandbox` 不做解析，只在 `bash -c COMMAND` 外罩 argv
（`native/shell/src/bash-sandbox-index.lisp`）；`sandbox-local` 当前只有 Linux bwrap
一档（`native/sandbox/src/sandbox-policy-local-index.lisp` 的 `+platform-chains+`；
Landlock / Seatbelt 是上游设计、本移植未实现）；`subprocess-local` 依赖 `/proc`、
user scope、进程组、`sb-ext:run-program`；上游的 `ssh` 子系统在本移植中尚未存在。

因此“多系统”的第一道裂缝是：**`:command` 是字符串，任何非 bash 提供者都必须先实现
bash 语义**。这是 §5 要改的第一件事。四种读法（Linux/macOS/Windows；加 \*BSD；远端
主机；多个 Lisp 实现）工作量差两个数量级，必须先选定。目标：让“命令执行”在多平台有
**一致的行为契约**（同输入 → 同输出/同退出码/同降级语义）；非目标：`.sh` 脚本原样
执行、`sed`/`awk` 完整语义、Windows 交互式行编辑体验、跨平台二进制分发。

## 二、bash 能力分解

| 类别 | 内容 | 归属 | Lisp 化性价比 |
|---|---|---|---|
| 语言 | if/for/while/case/函数、参数展开、算术 | bash 自己 | **高**（纯赚） |
| 内建命令 | `cd` `pwd` `echo` `printf` `test` `read` `export` `set` `exec` | bash 自己 | **高** |
| 内核设施 | 管道、重定向、fork/exec、信号、进程组、终端会话 | 内核 | **零收益** |
| 外部工具 | `grep` `sed` `awk` `find` `xargs` `curl` `git` … | 独立程序 | **负收益** |
| 库职责 | 通配、路径解析、编码 | C 库/内核/各工具 | 中性 |

推论：语言层与内建层（约 40%）用 Lisp 重写是净收益；内核设施（约 20%）不会因换
语言而变简单，跨平台难度全在这里；外部工具（约 40%）与 bash 无关，必须单独回答
“命令从哪来”。以为“替代 bash”就解决了跨平台，实际只解决最小的一层。

## 三、逐能力 × 平台可行性

- **进程创建与 PATH**：POSIX 用 `fork`+`execve`/`posix_spawn`；Windows 用
  `CreateProcessW`，**不可**用单字符串命令行，必须逐参数转义，且没有 fork
  （subshell/exec 替换/fd 继承技巧要重写）；PATH 用 `;` 叠加 `PATHEXT`、当前目录也在
  搜索路径中；`.bat`/`.cmd` 必须经 `cmd.exe /c`，shebang 无效。需要按平台分支的
  `resolve-executable`，且**这一层是安全边界**。
- **管道、重定向与 I/O**：Windows 句柄继承是显式的，写错就是泄漏或子进程拿到不该拿的
  句柄；两侧都必须持续读，否则子进程阻塞（Windows 常需每流一个读线程）。用 Lisp
  **字符流**读子进程时任一非 UTF-8 字节都会抛错；正确做法是**按字节收，再按需解码**
  （失败降级 `latin-1`），与文本 `CollectedOutput` 契约冲突。`\r\n` 归一化要显式决定。
- **信号与退出状态**：POSIX `SIGTERM` 可捕获；Windows **无**（`TerminateProcess` 是
  强杀），`CTRL_C_EVENT`/`CTRL_BREAK_EVENT` 只能发给控制台进程组，退出码 32 位且无
  信号概念。`ShellRunResult` 的 `:exit-code` / `:signal` / `:timed-out` 分开表达，天然
  可移植；Windows 上 `:signal` 恒 NIL，超时走 `:timed-out T`。需要归一化表（或
  `:raw-exit-code`）；不要承诺“进程收到了 SIGTERM 并优雅退出”。
- **作业控制与进程树回收**：POSIX `kill(-pgid)`；Windows 先建 Job Object、放入子进程、
  再 `TerminateJobObject`（需 FFI，约 100–200 行）。不建 Job 时 `cmd.exe` 的孙进程会
  逃逸。抽象上统一为 “containment”。
- **PTY**：POSIX `openpty`/`forkpty` + `termios`；Windows ConPTY 要求创建管道、
  `CreatePseudoConsole`、`STARTUPINFOEX` 属性列表、持续排空输出、`ResizePseudoConsole`，
  调试成本高，建议独立 C shim。**A 档不需要 PTY**；B 档建议外购 shim 或直接用 WSL。
- **沙箱**：bwrap 的核心是**文件系统命名空间重映射**；Windows 没有等价物（AppContainer
  是能力/权限模型）。替代只有策略层拦截（可移植但**不是安全边界**，须把 `:enforcement`
  标为 `:partial`/`:none`）或换执行体（WSL2/容器）。**Windows 原生沙箱是“新写一个
  后端”**；短期正确做法是显式降级。沙箱还要求**进程边界**：内建命令若在宿主进程内跑
  就失去沙箱能力（§5.4）。
- **文件系统、通配与环境**：大小写、分隔符、可执行位、符号链接、保留名、路径长度、权限、时间戳精度都影响跨平台测试；路径统一为“规范化字符串 + 平台标签”，输出用 `/`
  归一化。bash 做通配，Windows `cmd`/PowerShell 不做同样展开；POSIX 不匹配的 glob
  原样保留，必须显式定契约；SBCL `directory` 支持 `*` `?` `**`，**不支持** `[abc]`
  与 `{a,b}`。Windows 环境变量大小写不敏感、变量名不能含 `=`、值上限 32767，应在抽象
  层规范化；ANSI 需 VT 处理开启，宽字符列宽不可靠（`wcwidth` 表自带），`^C` 路径不同。

### 3.12 命令供给（真正的问题）

可选方案：依赖平台自带工具（Windows 为零）、随包分发 busybox-w32 / Git Bash、WSL2
（覆盖最高但需安装且跨文件系统慢）、Lisp 内建命令子集、远端 POSIX 主机（SSH）。
**这是“多系统”的核心问题，且与“用什么语言写 shell”几乎正交。**

## 四、Lisp 实现与分平台结论

`fork`/`posix_spawn`、线程、`sb-posix`、PTY/termios、Windows Job Object/ConPTY、信号
在 SBCL/CCL 上相对成熟，在 ECL/ABCL/CLISP 上多有缺口；PTY 与 Job 类 FFI 必须
**可缺席**：接口存在、能力探测失败时明确报“本实现不支持交互终端”，降级到 A 档。
**ABCL 与 ECL 不能作为交互终端宿主**。现有代码直接调 `sb-ext:run-program`
（`native/subprocess/src/subprocess-local-spawn.lisp`）与 `/proc`，已是 SBCL+Linux
锁定；扩平台第一件事是抽成 `process-provider` 协议。跨实现一致性还有隐藏成本：
浮点/字符串/打印格式差异会渗进错误消息与输出，测试要用“正则/归一化”。

- **Linux**：已有实现；剩余工作是把 Linux 特性从通用路径挤出去（`/proc`、user scope、
  `sb-posix`），归入 `process-provider` / `containment-provider`。
- **macOS**：小幅工作；Seatbelt 而非 bwrap、无 `/proc`、无 user namespace；
  `sandbox-exec` 已标记废弃但仍在用。约 1–2 人周。
- **\*BSD**：无 procfs、无 user namespace、`kqueue` 而非 `epoll`、`procctl` 管进程树；
  若只需“能跑命令”，可只做 A 档 + 策略沙箱。约 2–4 人周（FreeBSD 优先）。
- **Windows A 档（建议做）**：结构化 spec → `CreateProcessW` → 管道收字节 → Job Object
  回收 → 归一化退出码；不需要 PTY/信号语义/VT。约 3–6 人周，风险中。
- **Windows B 档（不建议自研）**：ConPTY + 输出线程 + 尺寸调整 + VT，约 6–12 人周；
  要么不做，要么用 WSL2 或成熟 ConPTY 封装。
- **Windows C 档（不可移植）**：显式降级（`:enforcement :none`）或送进 WSL2/容器；
  自研不封顶，不建议。
- **Windows 额外风险**：杀毒/EDR 误报；长路径；代码页导致中文乱码；打开的文件不可
  删除/重命名，并发 `rm -rf` 会失败（改变内建 `rm`/`mv` 的实现与重试策略）。
- **远端异构主机（最高性价比）**：本地只把结构化 spec 序列化（受控 `sh` 调用或 JSON
  给远端 helper），执行/沙箱/PTY 全由远端提供；这把“移植”变成“路由”，建议首选
  评估。约束：远端需有 `sh`；Windows 远端走 `pwsh -Command` 或 WSL；需要能力探测。
- **多 Lisp 实现**：只支持 SBCL 时三档都可推进（B 需 FFI）；要求 CCL/ECL/ABCL 时只能
  承诺 A 档，PTY/Job 必须能力探测后拒绝。探测失败返回“不支持”的结构化错误。

## 五、架构建议

### 5.1 三层模型

三层：**编排层**（管道/重定向/顺序/条件/变量/循环，输入是结构化数据而不是字符串）→
**内建命令层**（`cd`/`pwd`/`echo`/`printf`/`test`/`ls`/`cat`/`head`/`wc` 等，用 Lisp
实现：跨平台一致、可白名单、可在沙箱内）→ **外部命令层**（PATH 上的真实程序；缺失 →
结构化“命令不可用”错误）。三层共用执行接口
`argv → {stdin, stdout, stderr, exit-code, signal}`。

### 5.2 能力探测

显式建模能力（不是“平台字符串”）：`:exec`、`:pty`、`:process-tree-kill`、`:sandbox`
（bwrap | landlock | seatbelt | policy-only | none）、`:signals`、`:long-paths`、
`:symlinks`、`:case-insensitive-fs`。上层据此决定**降级行为**，并把降级事实放进结果
（现有 `:sandbox (:enforcement …)` 已是这个模式，应推广到 pty/containment）。

### 5.3 对现有代码的改动点

1. **`shell` 服务的 spec 增加结构化形式**，保留 `:command` 作兼容层（内部转成
   `bash -c` 的 argv）。
2. **`tool-bash` 的描述与 schema**：不要继续叫 `bash` 却收结构化参数；需要新工具名
   （如 `run`/`exec`）+ 明确语法说明与示例。
3. **`subprocess-local` 抽出 `process-provider`**：SBCL/Linux 实现保留为默认，新增
   `uiop` 实现；`/proc` 能力归入 `inspector-provider`。
4. **`bash-sandbox` 泛化为 `sandbox-provider`**：现有 bwrap 后端不变，Landlock / Seatbelt 按上游设计补，
   新增 `policy-only`（`:partial`）与 `none`（`:none`）后端。
5. **结果结构补充**：`CollectedOutput` 增加字节视图或明确解码策略；`ShellRunResult`
   增加 `:raw-exit-code`。
6. **错误模型**：`COMMAND-UNAVAILABLE`、`CAPABILITY-UNAVAILABLE`、`SANDBOX-UNAVAILABLE`；
   都能被转成给模型看的可读消息。

### 5.4 一条容易忽略的约束

**内建命令若在宿主进程内执行，就脱离了沙箱与超时回收。** 内建命令要么也走子进程
（牺牲一点性能，保留隔离），要么明确声明“不受沙箱约束”——后者在安全上不可接受。
结论：**内建命令也应作为子进程运行**，收益主要来自“跨平台一致”而非“性能”。

## 六、内建命令分级与路线图

按“契约能否收窄”排序：`cd`/`pwd`/`echo`/`printf`/`true`/`false`/`sleep`/`test`
直接实现；`env`/`export` 注意大小写与继承；`mkdir`/`rm`/`mv`/`cp`/`touch`/`ls` 明确
不支持 `-a`/ACL 等；`cat`/`head`/`tail`/`wc` 实现（`tail -f` 需流式）；`find` 收窄为
`-name`/`-type`/`-maxdepth`；`xargs` 可不做；`sed` 只做极小集或明确不支持；`awk`
不做；`curl`/`git`/`python`/`node` 是外部层。`grep` 收窄契约：`-i -n -r -l -c -v -w
-F -o -m N -A/-B/-C N -H/-h --include/--exclude`；退出码 0/1/2；cl-ppcre 方言；`-F`
字符串比较；按行流式、非法字节降级 latin-1；输出 `<path>:<line>:<text>`。预期比
`ripgrep` 慢 1–2 个数量级，理性策略是**外部有 `rg`/`grep` 时优先外部，内建作兜底**；
`sed`/`awk` 是完整脚本语言，不提供。

| 阶段 | 内容 | 验收 | 估算 |
|---|---|---|---|
| 0 | **统计真实命令分布** | 覆盖 ≥90% 调用 | 2–3 天 |
| 1 | 结构化 spec + 兼容层 | 现有测试全绿；字节级输出不变 | 1–2 周 |
| 2 | 内建命令集第一版 | 每个命令有跨平台 golden 测试 | 3–5 周 |
| 3 | Windows A 档 provider | 超时后 2s 内进程树清零；无句柄泄漏 | 3–6 周 |
| 4 | 沙箱泛化与降级 | 每个平台报出真实 `:enforcement` | 2–3 周 |
| 5 | （可选）Windows B 档 | 1 周 spike，失败即停 | 6–12 周 |

阶段 0 是硬前置（用真实分布决定内建清单）；阶段 1 是把“字符串”换成“数据”的分水岭。
验收：同一 spec 在 Linux/macOS/Windows(A 档) 上退出码语义一致、stdout 字节一致（路径
归一化后）、stderr 不承诺一致；超时到进程树清零 ≤ 2 秒；能力缺失返回可预测的结构化
错误；`:sandbox` 的 `:enforcement` 反映真实执行路径；连续 1000 次调用后句柄/进程数回到
基线。

## 七、非目标与待决问题

非目标：不实现 bash 语法；不执行现成 `.sh` 脚本；不实现 `sed`/`awk` 完整语义；不自研
Windows 沙箱执行体；不承诺信号语义跨平台一致；不承诺 POSIX 文件权限语义；不追求与
GNU coreutils 输出逐字节一致。

待决：1) 主目标是否包含 Windows **原生**（而非 WSL）？2) 是否需要多个 Lisp 实现？
3) 是否接受“远端执行”作为 Windows 替代方案？4) 内建命令是否允许不在沙箱内执行？
（建议不允许）5) 模型可见的工具名与语法是否愿意改？
