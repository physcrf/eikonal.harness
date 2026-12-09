# 多操作系统下的 shell 能力层：可行性分析

> 结论先行，论证在后。本文只谈设计与代价，不含实现。
>
> 前提约束（据 2026-10-29 讨论确定）：**不追求 bash 语法兼容**，只要求覆盖 bash 提供的*能力*。

## 零、结论摘要

| 目标 | 判断 | 依据 |
|---|---|---|
| 用 Lisp 实现一个 bash **语法**解释器来替代 bash | ✗ 不合理 | 成本集中在解析与展开语义，换不来可移植性；见 §2 |
| 用 Lisp 实现一个**命令/编排能力层**，以结构化描述为输入 | ✓ 合理，且优于 bash | 引号地狱与注入面消失，可白名单、可审计；见 §6 |
| 该能力层在 Linux 上运行 | ✓ 现状 | `bash-local` + `sandbox-local`（bwrap/Landlock）已在用 |
| 该层在 macOS 上运行 | ✓ 基本可行，工作量小 | Seatbelt 路径已有设计；无 fork 相关障碍 |
| 该层在 \*BSD 上运行 | ✓ 基本可行，工作量小 | 需替换 `/proc` 与 Linux scope 依赖 |
| 该层在 Windows 上做**非交互命令执行**（A 档） | ✓ 可达，中等工作量 | 进程创建/管道/argv 都有原生对应；难点在进程树回收 |
| 该层在 Windows 上做**完整交互终端**（B 档） | △ 可行但不建议自研 | 必须 ConPTY + FFI（或 C shim），是单点最大风险 |
| 该层在 Windows 上做**沙箱**（C 档） | ✗ 无等价物 | AppContainer/受限令牌/Job 与 bwrap 不是同一抽象 |
| 该层在**多个 Lisp 实现**上运行 | △ 分层可行 | FFI 密集部分（PTY/job object）只有 SBCL/CCL 能承担 |
| 该层面向**远端异构主机** | ✓✓ 最高性价比 | 复用远端已有的 sh/bash，本地只做序列化；见 §5.5 |

一句话：**能力层值得做；把"多操作系统"理解为"Windows 原生完整终端"是把成本估错了方向。** 真正的可行性边界不是语言（Lisp 足够），而是三件事——PTY、进程树回收、沙箱执行体——且它们在 Windows 上都没有廉价的等价物。

---

## 一、问题陈述

### 1.1 现状（代码事实）

- `shell` 服务的契约里，请求是 `(:command "…" …)`，即 **bash 源码字符串**；见 `native/shell/src/shell-vocabulary.lisp` 的 `shell-exec-request-command`。
- `tool-bash` 把模型给的 `command` 原样交给 `bash -c`；持久变体用 `eval --` 维持会话状态（`native/tool-bundle/src/tool-bash-persistent-index.lisp:145`）。
- `bash-sandbox` 不做解析，只在 `bash -c COMMAND` 外面套 runner 的 argv（`native/shell/src/bash-sandbox-index.lisp:151`），因此它的可移植性取决于 runner。
- `sandbox-local` 已有三条后端：Linux 的 bwrap 与 Landlock、macOS 的 Seatbelt（`native/sandbox/src/index.lisp:127` 的错误文案即这三者）。
- `subprocess-local` 依赖 Linux 特征：`/proc`（`inspector.lisp`）、Linux user scope、进程组、`sb-ext:run-program`（`spawn.lisp:600`）。
- `ssh` 子系统已存在，但命令仍以字符串形式过线。

因此，"多系统"的第一道裂缝不在别处：**`:command` 是字符串，任何非 bash 提供者都必须先实现 bash 语义**。这是 §6 要改的第一件事。

### 1.2 "多操作系统"的四种读法

四种读法的工作量与风险差两个数量级，必须先选定：

1. **Linux + macOS + Windows 桌面/服务器**：主流情况，本文主要分析对象。
2. **再加 \*BSD**：差异主要是 `/proc`、`procctl`/`kqueue`、无 user namespace。
3. **远端异构主机**（Linux / macOS / Windows 各处的 SSH 目标）：本地只需处理"命令如何表达"，执行体由远端提供。
4. **多个 Lisp 实现**（SBCL/CCL/ECL/ABCL/CLISP）：与操作系统维度正交，但会显著约束 PTY 与沙箱的实现方式。

### 1.3 范围与非目标

- 目标：让"命令执行"这一能力在多个平台上有**一致的行为契约**（同输入 → 同输出/同退出码/同降级语义）。
- 非目标：`bash`/`.sh` 脚本的原样执行；`sed`/`awk` 完整语义；Windows 上的交互式行编辑体验对齐；跨平台二进制分发（另议）。

---

## 二、bash 能力分解：哪些是 bash 的，哪些不是

这一步决定"替代"这个词的真实工作量。bash 提供的东西归属五类：

| 类别 | 内容 | 归属 | Lisp 化的性价比 |
|---|---|---|---|
| 语言 | if/for/while/case/函数、参数展开、算术 | bash 自己 | **高**（纯赚）。Lisp 语言层更强，不需要字符串 `eval` |
| 内建命令 | `cd` `pwd` `echo` `printf` `test` `read` `export` `set` `exec` | bash 自己 | **高**。数量少、语义稳定 |
| 内核设施 | 管道、重定向、fork/exec、信号、进程组、终端会话 | **内核**，bash 只是调用者 | **零收益**。Lisp 只是把同样的系统调用包一层 |
| 外部工具 | `grep` `sed` `awk` `find` `xargs` `curl` `git` … | 独立程序 | **负收益**。这是"多系统"真正缺的东西 |
| 库职责 | 通配、路径解析、编码 | C 库 / 内核 / 各工具各自 | 中性。Lisp 侧需自建，但可控性更好 |

关键推论有三条：

1. **语言层与内建层（约 40%）用 Lisp 重写是净收益**，不是妥协。
2. **内核设施（约 20%）不会因为换语言而变简单**，跨平台难度全部在这里。
3. **外部工具（约 40%）与 bash 无关**。Lisp 解释 bash 不会让 `grep` 出现在 Windows 上；必须单独回答"命令从哪来"。

第 3 条是很多人估算失误的地方：以为"替代 bash"就解决了跨平台，实际只解决了最小的一层。

---

## 三、逐能力 × 平台可行性

记号：●=有原生对应且成熟；◐=有对应但需 FFI/自建；○=需第三方或降级；✗=无等价物。

### 3.1 进程创建与 PATH 查找

| 平台 | 机制 | 判断 | 备注 |
|---|---|---|---|
| Linux/macOS/BSD | `fork`+`execve`，或 `posix_spawn` | ● | `uiop:launch-program` 已封装 |
| Windows | `CreateProcessW` | ● | **不可**用单字符串命令行；必须逐参数转义（`CommandLineToArgvW` 的逆过程） |

要点：

- Windows 没有 `fork`。任何"先 fork 再在子进程里做点事"的设计（包括 subshell 语义、`exec` 替换、fd 继承技巧）都要重写。
- PATH 查找语义不同：Windows 用 `;` 分隔并叠加 `PATHEXT`（`.COM;.EXE;.BAT;.CMD`），且**当前目录也在搜索路径中**（这是一个安全隐患，见 §3.11）。POSIX 只按 `PATH`。
- `.bat`/`.cmd` 不能直接 `CreateProcess`，必须经 `cmd.exe /c`，其引号规则又是第三套。
- shebang 在 Windows 无效。带 `#!` 的脚本不能"直接执行"，只能按扩展名关联或显式调解释器。
- 结论：需要一层 `resolve-executable`（名字 → 绝对路径 + 启动方式），它必须按平台分支，且**这一层是安全边界**（模型给的名字不应能逃出 PATH 白名单）。

### 3.2 管道与重定向

| 平台 | 机制 | 判断 |
|---|---|---|
| POSIX | `pipe(2)` + `dup2` + `close-on-exec` | ● |
| Windows | 匿名管道 + 可继承句柄 + `STARTUPINFO` 的 `hStdInput/hStdOutput/hStdError` | ● |

差异点：

- Windows 句柄继承是**显式**的（`bInheritHandles` + `HANDLE_FLAG_INHERIT`），一旦写错就是句柄泄漏或子进程拿到不该拿的句柄。POSIX 侧靠 `O_CLOEXEC` 做默认关闭，语义相反。
- 重定向顺序语义（`>f 2>&1` vs `2>&1 >f`）在结构化表示下反而**消失了**，因为你表达的是"哪个流接到哪里"的图，而不是按顺序执行的副作用。这是结构化 spec 的一个真实收益。
- 管道背压：两侧都必须持续读，否则子进程阻塞。POSIX 靠多线程/`poll`；Windows 上管道是同步的，通常需要每流一个读线程（或 overlapped I/O）。这点在"读 stdout 同时读 stderr"的实现里最容易写出死锁。

### 3.3 流式 I/O、编码与换行

| 议题 | POSIX | Windows |
|---|---|---|
| 字节流 | 原生 | 原生 |
| 编码 | 通常 UTF-8，但不保证 | 控制台代码页（常为 936/65001 混杂），管道默认 ANSI 代码页 |
| 换行 | `\n` | 控制台 `\r\n`；管道多为 `\n` |
| 非法字节 | 无所谓（字节流） | 同左，但若用 Lisp 字符流会炸 |

要点：

- 若用 Lisp 的 **字符流**（`:external-format`）读取子进程输出，任一非 UTF-8 字节都会抛错。正确做法是**按字节收，再按需解码**，并且解码失败时降级到 `latin-1`。这与现有 `CollectedOutput`（文本）的契约冲突，需要增加字节视图或明确解码策略。
- Windows 下同一段中文输出，在控制台与管道中编码可能不同。**必须统一在字节层**，否则测试无法跨平台一致。
- `\r\n` 归一化要显式决定：按字节透传（推荐，交给上层）还是归一化。二者对 golden 测试影响很大。

### 3.4 信号与退出状态

这是"看起来对、实际不对"的重灾区。

| 概念 | POSIX | Windows |
|---|---|---|
| 终止请求 | `SIGTERM`，可捕获、可忽略 | **无**。`TerminateProcess` 是强杀，无清理机会 |
| 中断 | `SIGINT`（终端 `^C`） | `CTRL_C_EVENT` / `CTRL_BREAK_EVENT`，只能发给**控制台进程组** |
| 强杀 | `SIGKILL` | 同上，无区别 |
| 暂停/继续 | `SIGTSTP`/`SIGCONT` | 无（需调试 API `NtSuspendProcess`） |
| 退出码 | `wait` 状态：8 位退出码 或 信号号 | 32 位退出码，无信号概念 |
| 退出码范围 | 0–255 | 0–2³²−1 |

结论与设计影响：

- 现有的 `ShellRunResult` 已经把 `:exit-code` / `:signal` / `:timed-out` 分开表达，这个形状**天然可移植**，应保留为规范形式。
- Windows 上 `:signal` 恒为 `NIL`；超时统一走 `:timed-out T`，不要把 `TerminateProcess` 伪装成某个信号。
- 需要一张**归一化表**：把 32 位退出码折叠到有意义的域（例如 CLI 惯例 0/1/2，或保留原值并单独提供 `:raw-exit-code`）。
- 不要在跨平台契约里承诺"进程收到了 SIGTERM 并优雅退出"。Windows 做不到，承诺了就是不可移植的语义。

### 3.5 作业控制与进程树回收

| 平台 | 机制 | 判断 |
|---|---|---|
| POSIX | 进程组、会话、`setsid`、杀进程组 | ● |
| Windows | Job Object（`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`） | ◐ 需 FFI |

要点：

- "杀一棵进程树"在 POSIX 上是 `kill(-pgid)`，在 Windows 上是**先建 Job，把子进程放进去，再 `TerminateJobObject`**。两者都不是默认行为，都需要显式实现。
- Windows 上若不建 Job，子进程会逃逸：`cmd.exe` 启动的孙进程在父进程被杀后继续跑，这是长期占用与测试挂起的常见来源。
- CL 侧没有现成的 Job Object 绑定；`uiop`/`sb-ext` 都不管。这需要一小段 C 或 FFI（约 100–200 行）。
- 现有的 Linux 侧用了 user scope / 进程组两套机制，Windows 侧只能另起一套；**抽象上应统一为 "containment"**：给子进程一个可整体回收的容器。

### 3.6 伪终端（PTY）

| 平台 | 机制 | 判断 |
|---|---|---|
| Linux/macOS/BSD | `openpty`/`forkpty` + `termios` | ● 但 CL 无标准库，需 `sb-posix` 或 FFI |
| Windows | **ConPTY**（`CreatePseudoConsole`，Win10 1809+/Server 2019+）；更老系统用 winpty | ◐ 高风险 |

要点：

- PTY 是"完整交互终端"的必要条件，也是本方案**单点最大风险**。
- CL 生态没有可移植 PTY 库。ConPTY 要求：创建两个管道、调用 `CreatePseudoConsole`、把句柄塞进 `STARTUPINFOEX` 的属性列表、持续排空输出线程、处理 `ResizePseudoConsole`。这套东西用纯 FFI 写在 Lisp 里能做，但调试成本高，建议**做成独立 C shim**（几十行 C，接口稳定，Lisp 侧只调 4 个函数）。
- 若不做 PTY：仍有价值——非交互命令执行不需要 PTY；只是 `terminal` 子系统（现有 `terminal-bash`）无法在 Windows 上等价移植。
- 判断：**A 档（非交互）不需要 PTY；B 档（交互）建议外购（ConPTY shim）或直接用 WSL**，不建议把 PTY 当自研目标。

### 3.7 沙箱

| 平台 | 现有/可选机制 | 判断 |
|---|---|---|
| Linux | bwrap（user namespace）、Landlock、seccomp | ● 已有 |
| macOS | Seatbelt（`sandbox-exec` + SBPL） | ● 已有设计（注意该系统调用已标记废弃，但仍在用） |
| Windows | AppContainer、受限令牌、Job Object UI 限制、WDAC | ✗ 无同类抽象 |

要点：

- bwrap 的核心能力是**文件系统命名空间重映射**（只读绑定、隐藏路径、私有 `/tmp`）。Windows 没有"给进程一个不同的文件系统视图"的等价物；AppContainer 是能力/权限模型，不是路径重映射。
- 可行替代只有两种，且都不便宜：
  1. **策略层拦截**：不做内核强制，只在执行前检查 argv/路径，越界即拒绝。可移植、可测，但**不是安全边界**（`bash -c 'cat /etc/shadow'` 绕不过）。必须把 `:enforcement` 明确标为 `:partial` 或 `:none`，这正是现有 `(:sandbox … :enforcement :full|:partial)` 字段的用途。
  2. **换执行体**：在 Windows 上把命令送进 WSL2 或容器执行，沙箱由 Linux 侧提供。代价是路径与文件系统跨边界。
- 结论：**Windows 原生沙箱是"新写一个后端"，不是"移植一个后端"**。短期正确做法是显式降级（`enforcement: :none` + 明确告知），而不是假装有。
- 另一个隐含约束：沙箱要求**进程边界**。任何"在宿主进程内解释执行命令"的设计都会摧毁这个边界（无法 `TerminateJobObject`、无法 cgroup 限制、无法 `ulimit`）。这与 §6 的三层模型直接相关：**内建命令若在宿主进程内跑，就失去了沙箱能力**，必须让内建命令也在子进程里跑，或明确接受"内建命令不受沙箱约束"。

### 3.8 文件系统语义

跨平台 bug 的高发区，且**不会因换语言而消失**，但内建命令用 Lisp 实现时反而更容易统一。

| 议题 | POSIX | Windows | 影响 |
|---|---|---|---|
| 大小写 | 敏感 | 不敏感、保留 | 路径去重、glob、缓存键 |
| 分隔符 | `/` | `\`（`/` 也接受） | 输出归一化 |
| 可执行位 | 有 | 无 | "文件是否可执行"需另判（扩展名 + PATHEXT） |
| 符号链接 | 普通 | 需开发者模式/特权；有 junction | 遍历策略 |
| 保留名 | 无 | `CON` `PRN` `AUX` `NUL` `COM1`… | 文件名校验 |
| 路径长度 | 约 4096 | 默认 260（`MAX_PATH`），长路径需 `\\?\` 前缀或清单 | 深层目录 |
| 硬链接 | 有 | 有（NTFS） | 去重 |
| 权限 | rwx + ACL | ACL 为主，无 rwx | `chmod` 语义不可移植 |
| 时间戳精度 | ns 级（文件系统而定） | 100ns（NTFS） | 测试宽松度 |

**实践建议**：所有路径在能力层内统一为"规范化字符串 + 平台标签"，输出里的路径用 `/` 归一化，测试只比对归一化后的形式。这一步不做，跨平台 golden 测试必然失败。

### 3.9 通配与路径展开

- bash 做通配展开；Windows 的 `cmd` 不做（由程序自己展开），PowerShell 也不做同样的展开。
- 结构化 spec 的好处：**展开时机由你决定**，不再依赖"谁的 shell 展开"。
- 但要注意语义选择：POSIX 下不匹配的 glob 会**原样保留**（`*.log` 无匹配时传字面量），而很多程序期望"无匹配＝空"。这是个必须显式定契约的点。
- SBCL 的 `directory` 支持 `*` `?` `**`，**不支持** `[abc]` 与 `{a,b}`。若要这些，需要自己实现（用 `cl-ppcre` 把 glob 编译成正则即可，约 50 行），或收窄契约（推荐）。

### 3.10 环境变量

- Windows 名称大小写不敏感且不保留大小写（实际保留，但查找忽略大小写）；POSIX 敏感。
- 现有 `:dsh-env` 的注释已经注意到这一点（`native/subprocess/src/vocabulary.lisp:92` 提到"Windows environment names do"），说明这一层已有意识，但需要落实为**规范化函数**（Windows 上统一大写或大小写不敏感比较）。
- 变量名在 Windows 上不能含 `=`；值长度上限 32767。
- 结论：少工作量，但必须在抽象层就做，不能留给提供者各自处理。

### 3.11 交互与终端渲染

- ANSI 序列在 Windows 10+ 的 ConPTY 下可用（需 VT 处理开启）；老控制台需 `SetConsoleMode(ENABLE_VIRTUAL_TERMINAL_PROCESSING)`。
- 宽字符（CJK）、组合字符、emoji 的列宽计算在两边都不可靠；`wcwidth` 表需要自己带。
- `^C` 的处理路径完全不同（见 §3.4）。
- 判断：这是 B 档的事；A 档可以不碰。

### 3.12 命令供给（真正的问题）

| 方案 | 覆盖 | 一致性 | 成本 | 风险 |
|---|---|---|---|---|
| 依赖平台自带工具（Linux/macOS 天然有；Windows 无） | 高（POSIX） | 中（GNU/BSD 差异） | 0 | Windows 直接为零 |
| 随包分发 busybox-w32 / Git Bash | 高 | 中（busybox 是精简版，`grep`/`awk` 有差异） | 低 | 版本与行为差异，安全更新 |
| WSL2 | 极高 | 高（真 Linux） | 低（若已装） | 安装前置、跨文件系统慢、路径翻译 |
| Lisp 内建命令子集 | 低到中（取决于清单） | 高（自己定义） | 中到高 | 清单外的命令无人提供 |
| 远端 POSIX 主机（SSH） | 高 | 高 | 低 | 依赖网络与凭据 |

**这是"多系统"的核心问题，而且它与"用什么语言写 shell"几乎正交。** 选错这一项，shell 层做得再漂亮也没用。

---

## 四、Lisp 实现层可行性

平台功能最终要落在某个 Lisp 实现上。矩阵（●=成熟；◐=可用但有缺口；✗=不可行）：

| 能力 | SBCL | CCL | ECL | ABCL | CLISP |
|---|---|---|---|---|---|
| `fork`/`posix_spawn`（POSIX） | ● | ● | ✗ | ✗ | ◐ |
| `run-program` | ● | ● | ◐ | ◐（`Runtime.exec`） | ◐ |
| 线程 | ● | ● | ◐ | ●（JVM） | ✗（常见构建） |
| `sb-posix` | ● | n/a | n/a | n/a | n/a |
| PTY / termios | ◐（`sb-posix`） | ◐ | ✗ | ✗ | ◐ |
| Windows Job Object | ◐（FFI） | ◐（FFI） | ✗ | ✗ | ✗ |
| Windows ConPTY | ◐（FFI/shim） | ◐ | ✗ | ✗ | ✗ |
| 信号 | ● | ● | ◐ | ✗ | ◐ |
| 打包分发 | ●（core） | ● | ●（C） | ◐（JAR） | ● |

结论：

1. **若要求"多 Lisp 实现"**，则 PTY 与 Job Object 这类 FFI 必须**可缺席**：接口存在、能力探测失败时明确报"本实现不支持交互终端"，降级到 A 档。
2. **ABCL 与 ECL 不能作为交互终端宿主**。若支持它们，只能提供"结构化命令 + 子进程执行 + 无 PTY"。
3. 现有代码直接调 `sb-ext:run-program`（`native/subprocess/src/subprocess-local-spawn.lisp:600`）与 `/proc`，已是 SBCL+Linux 锁定。若要扩平台，第一件事是**把这层抽成 `process-provider` 协议**，SBCL 实现保留为默认，另加 `uiop` 实现（可移植但能力弱）。
4. 跨实现一致性还有一个隐藏成本：**浮点/字符串/打印格式**的差异会渗进错误消息与输出，测试要用"正则/归一化"而不是字面比对。

---

## 五、分平台结论

### 5.1 Linux（基线）

- 已有实现，判断 ●。剩余工作是**把 Linux 特性从通用路径里挤出去**（`/proc`、user scope、`sb-posix`），归入 `process-provider` / `containment-provider`。

### 5.2 macOS

- 判断 ●（小幅工作）。差异集中在：Seatbelt 而非 bwrap（已有设计）、无 `/proc`（用 `proc_pidinfo`/`libproc` 或直接放弃 inspector）、无 user namespace。
- 风险点：`sandbox-exec` 被标记废弃但仍在用；若未来移除，需要替代方案（目前无等价物）。
- 工作量估计：1–2 人周（不含 PTY，PTY 在 macOS 上经 `forkpty` 可实现）。

### 5.3 \*BSD

- 判断 ◐。主要差异：无 `procfs`、无 user namespace、`kqueue` 而非 `epoll`、`procctl` 用于进程树管理（FreeBSD）。
- 若目标只有"能跑命令"，可只实现 A 档 + 策略沙箱。
- 工作量：2–4 人周（FreeBSD 优先）。

### 5.4 Windows 原生

必须分档，因为三档风险差一个数量级。

**A 档：非交互命令执行（建议做）**

- 内容：结构化 spec → `CreateProcessW` → 管道收字节 → Job Object 回收 → 归一化退出码。
- 不需要：PTY、信号语义、VT 渲染。
- 工作量：3–6 人周（含 FFI/Job Object、PATH/PATHEXT 解析、路径与编码归一化、测试）。
- 风险：中。主要坑是命令行转义、句柄继承、进程树回收、代码页。

**B 档：交互式终端（不建议自研）**

- 内容：ConPTY + 输出线程 + 尺寸调整 + VT 处理。
- 工作量：6–12 人周（含调试），且需要 C shim 或高质量 FFI。
- 结论：**要么不做，要么用 WSL2 承载交互终端**，要么引入成熟实现（如第三方 ConPTY 封装）。
- 若坚持做：先做 spike（最小 ConPTY 跑通 `cmd.exe` 并正确回显），用 1 周验证可行性再决定。

**C 档：沙箱（不可移植）**

- 无等价物。选项：显式降级（`:enforcement :none`）、或把命令送进 WSL2/容器。
- 工作量：若走 WSL2 路线，工作量转移到"路径与文件系统桥接"，约 2–4 人周；若自研，**不封顶，不建议**。

**Windows 侧特有的额外风险**

- 杀毒软件/EDR 对 `CreateProcess` + 大内存写入的误报。
- 长路径（`MAX_PATH`）在深层 `node_modules` 上必然触发。
- 控制台代码页导致中文乱码（必须字节层处理）。
- 文件锁语义不同：Windows 上打开的文件不可删除/重命名，`rm -rf` 类操作在并发下会失败（POSIX 不会）。**这一条会直接改变内建 `rm`/`mv` 的实现与重试策略。**

### 5.5 远端异构主机（最高性价比）

若"多系统"的真实需求是"我的 agent 要能在多种机器上干活"，那么：

- 本地只负责把结构化 spec **序列化**（例如转成一段受控的 `sh` 调用，或一个 JSON 交给远端 helper）；
- 执行、沙箱、PTY 全部由**远端已有的能力**提供；
- 本地不需要任何平台分支。

这条路把"多操作系统"从"移植"变成"路由"，风险与成本都最低。**建议把它作为首选方案评估**，而不是最后才考虑。

约束：远端需有 `sh`；Windows 远端走 `pwsh -Command` 或 WSL；需要一份"远端能力探测"（有无 `sh`/`bash`/`pwsh`、有无 `bwrap`）。

### 5.6 多 Lisp 实现

- 若只支持 SBCL，A/B/C 三档都可以推进（B 档需 FFI）。
- 若要求 CCL/ECL/ABCL：只能承诺 A 档（且 ECL/ABCL 的 `run-program` 语义需逐个验证），PTY/Job 必须能力探测后拒绝。
- **建议明确写进契约**：能力探测失败 → 返回"不支持"的结构化错误，而不是抛底层异常。

---

## 六、架构建议

### 6.1 三层模型

```
┌─────────────────────────────────────────────┐
│ 编排层（Orchestration）                       │
│  管道 / 重定向 / 顺序 / 条件 / 变量 / 循环     │
│  输入：结构化数据（plist / AST），不是字符串    │
├─────────────────────────────────────────────┤
│ 内建命令层（Builtins）                        │
│  cd pwd echo printf test ls cat head wc …    │
│  用 Lisp 实现：跨平台一致、可白名单、可在沙箱内  │
├─────────────────────────────────────────────┤
│ 外部命令层（External）                        │
│  PATH 上的真实程序，按平台降低能力             │
│  缺失 → 结构化"命令不可用"错误                │
└─────────────────────────────────────────────┘
```

三层共用一个执行接口：`argv → {stdin, stdout, stderr, exit-code, signal}`。

### 6.2 能力探测与 provider 矩阵

需要显式建模的能力（不是"平台字符串"，而是**能力**）：

- `:exec`（总能满足）
- `:pty`（Linux/macOS 可；Windows 需 ConPTY；ECL/ABCL 无）
- `:process-tree-kill`（POSIX 进程组 / Windows Job / 其他降级）
- `:sandbox`（bwrap | landlock | seatbelt | policy-only | none）
- `:signals`（POSIX 有；Windows 只有 CTRL_*）
- `:long-paths`、`:symlinks`、`:case-insensitive-fs`

上层据此决定**降级行为**，并把降级事实放进结果（现有 `:sandbox (:enforcement …)` 已是这个模式，应推广到 pty/containment）。

### 6.3 对现有代码的具体改动点

1. **`shell` 服务的 spec 增加结构化形式**，保留 `:command` 作为兼容层（内部转成 `bash -c` 的 argv）。这样所有现有提供者与测试不动，新提供者按结构化实现。
   ```lisp
   (:pipeline ((:argv ("grep" "-rn" "foo" "src") :stdout :pipe)
               (:argv ("head" "-20"))
               (:argv ("wc" "-l")))
    :workdir "/abs" :timeout-ms 30000 :env (...) :sandbox-policy (...))
   ```
2. **`tool-bash` 的描述与 schema**：不要继续叫 `bash` 却收结构化参数；需要新工具名（如 `run`/`exec`）+ 明确的语法说明与示例。模型的 bash 先验在这里是负债。
3. **`subprocess-local` 抽出 `process-provider`**：SBCL/Linux 实现保留为默认，新增 `uiop` 实现（可移植、能力弱）。`/proc` 相关能力归入 `inspector-provider`，不可用时返回空事实而非报错。
4. **`bash-sandbox` 泛化为 `sandbox-provider`**：现有 bwrap/Landlock/Seatbelt 三个后端保持不变，新增 `policy-only` 后端（`enforcement: :partial`）与 `none` 后端（`enforcement: :none`），让 Windows 至少能诚实降级。
5. **结果结构补充**：`CollectedOutput` 增加字节视图（`(:bytes ...)`）或明确的解码策略；`ShellRunResult` 增加 `:raw-exit-code`（Windows 32 位）。
6. **错误模型**：三个新条件——`COMMAND-UNAVAILABLE`（平台无此命令）、`CAPABILITY-UNAVAILABLE`（如无 PTY）、`SANDBOX-UNAVAILABLE`（已有）。三者都要能被上层转成给模型看的可读消息，而不是内部异常。

### 6.4 一条容易忽略的约束

**内建命令若在宿主进程内执行，就脱离了沙箱与超时回收。** 因此：

- 内建命令要么也走子进程（牺牲一点性能，保留隔离），要么明确声明"内建命令不受沙箱约束"。
- 后者在安全上是不可接受的（读文件的内建命令正是最需要约束的）。
- 结论：**内建命令也应作为子进程运行**（或至少在沙箱化的执行体内），这会让"内建命令更快"的收益打折扣——收益主要来自"跨平台一致"而非"性能"。

---

## 七、内建命令分级

按"契约能否收窄"排序，而不是按"是否有库"排序。

| 命令 | 替代难度 | 语义风险 | 建议 |
|---|---|---|---|
| `cd` `pwd` `echo` `printf` `true` `false` `sleep` `test` | 极低 | 低 | 直接实现 |
| `env` `export`（会话内） | 低 | 中（大小写、继承） | 实现，注意 §3.10 |
| `mkdir` `rm` `mv` `cp` `touch` `ls` | 低–中 | 中（锁语义、权限、递归） | 实现，明确不支持 `-a`/ACL 等 |
| `cat` `head` `tail` `wc` | 低 | 低 | 实现；`tail -f` 需流式 |
| `grep` | 中 | 中 | 实现**收窄契约**（见 7.1） |
| `find` | 中 | 中 | 实现，收窄为 `-name`/`-type`/`-maxdepth` |
| `xargs` | 中 | 中 | 可不做，编排层已提供"逐项执行" |
| `sed` | 高 | 高 | **不做**；只做 `s///` + `-n p` 的极小集，或明确不支持 |
| `awk` | 极高 | 极高 | **不做** |
| `curl` `git` `python` `node` | — | — | 外部层，不做内建 |

### 7.1 `grep` 的收窄契约（示例）

```
支持：-i -n -r -l -c -v -w -F -o -m N -A/-B/-C N -H/-h --include/--exclude
退出码：0 有匹配 / 1 无匹配 / 2 出错（与 grep 一致）
正则：cl-ppcre 方言（无 lookaround）；-F 走字符串比较，不编译正则
I/O：按行流式；超长行策略显式（截断或整体扫描）；非法字节降级 latin-1
输出：<path>:<line>:<text>，路径统一用 /
```

要点：`cl-ppcre` 只覆盖"匹配"这一层，**约 20%**。剩下 80% 是流式读取、遍历、输出格式、退出码、编码、性能。可做，但必须承认这是"重新实现一个收窄的 grep"，而不是"调用一个库"。

性能预期：同目录树下，cl-ppcre 方案比 `ripgrep` 慢 1–2 个数量级。理性策略是**外部有 `rg`/`grep` 时优先外部，内建作兜底**——结果契约相同，任何时刻走哪条路都对。

### 7.2 `sed`/`awk` 为什么是另一回事

它们是**完整的脚本语言**（地址、保持空间、模式-动作、变量、函数、控制流），`s///` 只是冰山一角。把 `sed`/`awk` 列入"用库替代"的清单，等于低估了一个数量级。正确做法是：不提供，或在外部层缺失时给出明确错误，让模型改用内建的基本操作或换工具。

---

## 八、路线图与验收

估算为范围值，含测试，不含设计讨论时间。

| 阶段 | 内容 | 产出 | 验收 | 估算 |
|---|---|---|---|---|
| 0 | **统计真实命令分布** | 命令频率清单、参数模式 | 覆盖 ≥90% 调用 | 2–3 天 |
| 1 | 结构化 spec + 兼容层 | `:pipeline` 等形状；`bash -c` 提供者不动 | 现有测试全绿；字节级输出不变 | 1–2 周 |
| 2 | 内建命令集第一版 | `cd/pwd/echo/printf/test/ls/cat/head/wc/grep/find` | 每个命令有跨平台 golden 测试 | 3–5 周 |
| 3 | Windows A 档 provider | `CreateProcessW` + 管道 + Job Object | 超时后 2s 内进程树清零；无句柄泄漏 | 3–6 周 |
| 4 | 沙箱泛化与降级 | `policy-only`/`none` 后端；能力探测 | 每个平台都能报出真实 `:enforcement` | 2–3 周 |
| 5 | （可选）Windows B 档 | ConPTY shim | spike 先验证 1 周，失败即停 | 6–12 周 |

阶段 0 是硬前置：**用真实分布决定内建清单，而不是从 bash 的功能表自上而下抄**。没有这一步，后面的清单必然错配。

阶段 1 是关键分水岭：它把"字符串"换成"数据"，之后所有平台工作都变成加法；不做它，所有平台工作都变成"实现 bash 语义"的重复劳动。

### 验收标准（跨平台一致性）

1. 同一 spec 在 Linux/macOS/Windows(A 档) 上：退出码语义一致、stdout 字节一致（路径归一化后）、stderr 不承诺一致（系统错误文案本就不同）。
2. 超时：从 `:timed-out` 到进程树清零 ≤ 2 秒，三平台一致。
3. 能力缺失：返回结构化错误，且错误类型在同一 spec 下可预测。
4. 沙箱：`(:sandbox (:mode … :enforcement …))` 必须反映真实执行路径，不允许"声称 full 实际 none"。
5. 无泄漏：连续 1000 次调用后句柄/进程数回到基线（Windows 尤其重要）。

---

## 九、风险登记

| 风险 | 概率 | 影响 | 缓解 |
|---|---|---|---|
| Windows 进程树回收不彻底，残留进程 | 高 | 高 | Job Object + KILL_ON_JOB_CLOSE；测试用"孙进程"用例 |
| 编码/代码页导致输出不一致 | 高 | 中 | 全程字节层；解码策略显式；golden 用字节比对 |
| 命令行转义错误（Windows argv） | 中 | 高 | 不拼字符串；用数组 API；对 `"`、`\`、尾随反斜杠做专门用例 |
| PTY 自研超期（若选 B 档） | 高 | 高 | 先 1 周 spike，失败即改为 WSL 承载 |
| 内建命令语义与真实工具漂移 | 高 | 中 | 只承诺收窄契约；文档列明不支持项；测试对照真实工具 |
| 模型仍按 bash 习惯发命令 | 高 | 中 | 工具改名 + 明确示例 + 错误消息里给出正确写法 |
| Windows 文件锁导致删除/重命名偶发失败 | 中 | 中 | 重试 + 明确错误；不承诺 POSIX 语义 |
| 沙箱降级被误认为"有沙箱" | 中 | 高 | `:enforcement` 强制上报；UI 明示 |
| 多 Lisp 实现导致 FFI 分支爆炸 | 中 | 中 | 能力探测 + 拒绝；只对 SBCL 承诺完整能力 |
| 阶段 0 缺失导致清单错配 | 中 | 高 | 阶段 0 设为硬门禁 |

---

## 十、非目标

明确写下不做的事，比写下要做的事更能防止范围蔓延：

1. 不实现 bash 语法（`if`/`for`/`$()`/heredoc/`[[ ]]`）。
2. 不执行现成的 `.sh` 脚本；需要时走外部 `bash`/`sh`（POSIX）或明确报"不支持"。
3. 不实现 `sed`/`awk` 的完整语义。
4. 不自研 Windows 沙箱执行体。
5. 不承诺"信号语义跨平台一致"（Windows 没有）。
6. 不承诺 POSIX 文件权限语义（`chmod`/ACL）。
7. 不追求与 GNU coreutils 的输出逐字节一致（只承诺自己的契约）。

---

## 十一、待决问题

1. "多系统"的主目标是否包含 Windows **原生**（而非 WSL）？这决定 A/B 档是否要做。
2. 是否需要"多个 Lisp 实现"？若否，FFI 可以放开做；若是，PTY/Job 必须可缺席。
3. 是否接受"远端执行"作为 Windows 的替代方案（§5.5）？这可能直接把工作量降一个数量级。
4. 内建命令是否允许不在沙箱内执行？（§6.4，建议不允许）
5. 模型可见的工具名与语法是否愿意改？这是阶段 1 的隐含前提。

---

## 十二、附：一句话总结

**能力层可行，"语法替代"不可行，"Windows 原生完整终端"不划算。** 真正的杠杆依次是：把请求从字符串变成结构化数据（阶段 1）→ 用真实分布定内建清单（阶段 0）→ Windows 只做 A 档并诚实降级（阶段 3/4）→ 交互终端与沙箱交给 WSL 或远端。按这个顺序做，每一步都有独立价值且可回退；顺序反过来，就会先在 PTY 和沙箱上耗尽预算。
