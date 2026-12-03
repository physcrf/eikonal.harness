# 参考代码核对笔记：12 个 CL agent / harness / MCP 项目

> 状态：reading notes（2026-10-30）。配套文档：`platform-introspection-plan.md`（v2）。
> 范围：`~/.quicklisp/local-projects/_reference/cl-agents/` 下 12 个浅克隆。
> 目的：把 v1 规划里「按印象写的」结论逐条换成「按代码写的」结论；每条给出文件与行号。
> 约束：只读参考，未改动这些仓库。这些仓库多数是 MCP server；本文只取**机制**，
> 不取协议——eikonal 不做 MCP（见规划的 §3.3）。

读法：先看每个仓库自己声明的姿态（README / threat model / spec），再去代码里找**它实际强制了什么**。
两者不一致的地方单独列在 §13——这类偏差本身就是设计输入。

---

## 1. cl-mcp-server（`23322aa`，2026-10-30）

**它是什么**：持久 REPL 的 MCP server，37 个工具，全部挂在一条扁平命名空间里。

事实：

- 工具清单 37 条，`register-tool` 逐个注册（`src/tools.lisp`，全文 872 行）。**没有任何安全级、
  没有 scope、没有审批**：`evaluate-lisp` 与 `describe-symbol` 同等暴露。
- 求值默认 30 秒超时、输出上限 100000 字符（`src/evaluator.lisp:10,14`）。
- 超时用 `bt:with-timeout` 包住整个求值（`src/evaluator.lisp:193-218`）。这不是硬隔离：
  在 image 内打断计算依赖实现的中断机制，被打断的代码可能留下半截状态。
- 错误分两层：`format-error` 给「类型 + 消息 + backtrace」（`src/error-format.lisp`），
  另在信号点用 `handler-bind` 抓结构化错误（type / message / backtrace / restarts），
  因为 `handler-case` 展开后栈已经没了（`src/evaluator.lisp:260-275`）。
- 会话记录 `definitions`、`loaded-systems`、`last-error`（`src/session.lisp:10-16`）。
- `reset-session` 只解绑**记录过的**定义，且注释明说方法「skip for now」
  （`src/session.lisp:76-90`）。所以 reset 不等于回到干净 image。
- `stdio-guard.lisp` 用 `setf` 而不是 `let` 改全局流：用户代码起的线程继承的是全局
  `*standard-output*`，`let` 绑不住；同时替换 debugger hook，免得一个未处理错误
  `--disable-debugger` 直接退出整个 server（`src/stdio-guard.lisp:1-30`）。

取舍：

- 拿：错误的两层结构（默认简洁、细节按需）、信号点抓结构化错误、stdio 全局流护栏、
  输出截断与 `*print-length*`/`*print-level*` 上限（`src/evaluator.lisp:76-84`）。
- 不拿：扁平工具面（37 个工具全量暴露，schema 成本高、失败面大）；`bt:with-timeout`
  当作 eval 的 deadline 承诺。

## 2. agent-q（`ba4323d`，2026-02-04）

**它是什么**：Emacs/SLY 内的 REPL-aware agent，28 个工具，三档 safety-level。

事实：

- 注册表默认 `:default-safety-level :safe`（`src/tools/registry.lisp:19`）；
  暴露时按 `:max-safety-level`（缺省 `:moderate`）过滤（同文件 `:33-44`）。
- **执行时也传同一个上限**（`src/llm-integration.lisp:67`），所以过滤在暴露与调用两处都生效。
- 实际词汇是 `:safe` / `:moderate` / `:dangerous`：19 条 safe、8 条 moderate、1 条 dangerous。
  唯一 dangerous 是整文件覆盖写 `write_file`（`src/tools/buffer.lisp:68-73`）。
- 默认上限 `:moderate` 意味着 dangerous 工具**根本不出现**，不是「出现后问一下」。
  仓库里没有通用的逐次审批；真正的「问」只有 diff 复核那一件工具。
- `propose_file_edit` 被标成 `:moderate`（`src/tools/diff.lisp:12-20`），
  它把原文/新文交给 Emacs，用户在 hunk 级接受/拒绝，工具阻塞到决定返回
  （`src/tools/diff.lisp` 全文 59 行；契约见
  `canonical-specification/features/diff-approval/contracts/propose-file-edit.md`）。
  **有人复核的写，比无人复核的写低一档**——这是刻意的分级，不是笔误。
- `get-agent-q-tools` 的 `:categories` 过滤（`src/tools/registry.lisp:33-44`）说明
  工具分组是暴露维度之一。

取舍：

- 拿：三档 safety 作为**暴露上限**、暴露与执行两处都校验、diff 复核降低风险档位。
- 不拿：把 safety-level 当审批开关（它不触发任何询问）。

## 3. cl-chariot（`63a9107`，2026-10-03）

**它是什么**：库 + CLI 的完整 harness，带审批、评测、JSONL 落账、批次对比。

事实：

- 审批是一个**纯函数**：`decide-permission (tool-name readonly-p &key mode allowed-tools
  disallowed-tools ask-callback)`，返回 `(values :allow/:deny reason)`
  （`src/permission.lisp:17-42`）。优先级明确：禁用名单 > 白名单 > 模式 > 回调；
  没有回调时**拒绝**（库形态的安全默认）。
- 工具是**不可变数据**：`readonly-p`、`timeout`、`handler`，注册表就是普通列表
  （`src/tool.lisp:44-77`）。执行时 `execute-tool` 吃掉所有错误，变成可回喂模型的结果
  （`src/tool.lisp:182-190`）。
- 评测行带 `batch / policy / model / run_id / passed_p / reason / stop_reason / turns /
  tokens / duration_ms`（`src/eval.lisp:41-82`）。
- 指纹是 **FNV-1A**，不是 SHA-256（`src/policy.lisp:62-65`）；policy pack 只含
  提示词/预算/采样，明确不含 provider、工具实现与回调（`src/policy.lisp:5-7`）。
- `eval-diff` 只回答四件事：regressed / improved / stable_pass / stable_fail /
  only_old / only_new（`src/eval.lisp:141-185`）。没有统计显著性。

取舍：

- 拿：纯函数审批（模式 + 名单 + 回调，缺回调即拒）、评测行的字段集、diff 的最小语义、
  「工具是数据」。
- 不拿：把 FNV-1A 当内容指纹（跨实现对齐与抗碰撞都不如 SHA-256）；把「一轮 pass 变化」
  当成结论（无重复、无显著性）。

## 4. cl-harness（`e4ab6ff`，2026-07-18）

**它是什么**：完整的分层 harness（L0 事件日志 → L5 自改进），`cl-mcp` 作为运行时工具面。

事实：

- 事件词汇是**固定粗粒度**的九个：`:run-start :run-end :observation :action :decision
  :oracle-result :metric :checkpoint :note`；新需求靠 payload，不靠新类型
  （`src/agent/event.lisp:26-31`）。日志是追加式 JSONL，每次 emit 开/写/关，
  进程崩了也不丢已确认事件（`src/agent/event-log.lisp:1-7`）。
- 动作空间是**数据化白名单**，三档：`:file-only` / `:generic-mcp` / `:runtime-native`，
  规则支持精确名与尾部 `*` 前缀（`src/agent/action-space.lisp:24-45`）。
  策略包可以按 run 换规则。
- policy pack 用**硬化 reader** 读（`*read-eval* nil`、未限定符号读成 keyword），
  指纹是**规范化形式的 SHA-256**（`next/src/policy-pack.lisp:1-10, 96-115, 140-152`）。
- 评测是**配对设计 + 配对符号检验**：同一 trial index 先跑 champion 再跑 challenger，
  净胜 ≥ `min-net-wins`（默认 2）→ `:promote`，净负 → `:reject`，否则 `:inconclusive`
  （`next/src/bench.lisp:27-66`）。成本只作参考，不作判据。
- governor 把「动作数 / patch 数 / 连续失败 patch / 停滞 verify 周期」做成阈值干预
  （`src/agent/governor.lisp:40-80`）。

取舍：

- 拿：固定事件词汇 + payload 扩展、动作空间三档与规则语法、SHA-256 规范化指纹、
  配对符号检验与三态判决（含「不确定，继续跑」）。
- 不拿：整套 L0–L5 分层（对 eikonal 当前体量过重）；把 governor 阈值当产品功能。

## 5. dsmr-mcp（`d5424f1`，2026-10-29）

**它是什么**：attached / hermetic / auto 三模式的 MCP server，31 个 verb。

事实（这是 v1 规划错得最多的一份）：

- **默认是 `:attached`**，hermetic 是「没有活 image 时」的退路，`:auto` 是显式 opt-in
  （`docs/modes-and-transports.org:20, 33-60`）。
- **hermetic 只隔离崩溃，不隔离行为**：「isolates a /crash/, not a worker's /actions/」
  （同文件 `:76`）。worker 与 dispatcher 同权限、同文件系统。
- 威胁模型把这点写死了：`repl-eval` 的任意代码执行是 **accept**，不是漏洞；整个系统
  「不是对抗恶意 agent 的沙箱」（`docs/threat-model.org:24, 31, 107`）。
- **唯一真正对 agent 强制的边界是文件系统**：按会话 project root，写被 jail 在 root 下，
  读允许 root + 注册的 ASDF 源目录；符号链接先 truename 再判包含；`/`、`/home/`、`/tmp/`
  这类宽根直接拒；重定 root 到白名单外要 `human_approved: true`
  （`src/project-root.lisp:1-20`；`docs/threat-model.org` T-02/T-03）。
- hermetic 的两个真实机制：3 次崩溃 / 300 秒触发熔断，冷却 60 秒；软超时后再等
  5 秒宽限，父进程 **SIGKILL** worker（`src/hermetic/pool.lisp:1-25`）。
  注释特别说明：硬杀只对 worker，**attached 的 image 永不强杀**。
- 崩溃后只发一次「已重置」通知，下一次调用正常（`src/hermetic/pool.lisp:4-7`）。
- 注入的 form 必须是可移植 ANSI，字面量还必须能被对端 reader 原样读回；base-string 在
  `*print-readably*` 下会打成数组字面量、撑爆长度前缀、直接断开连接
  （`docs/architecture.org`「The target image belongs to someone else」一节，
  `src/wire-strings.lisp`）。

取舍：

- 拿：attached 优先的姿态、project root 的文件边界与 truename 顺序、熔断 + 硬杀只作用于
  worker、崩溃只通知一次、跨 image 注入的可移植性与字面量纪律。
- 不拿：把 hermetic 当安全边界；把「worker 池」当第一版必须做的能力。

## 6. slynkmcp（`334d86e`，2026-09-03）

事实：

- 调试器报告只回答一个问题：错误**从哪来**。所以它在栈还活着时向 Slynk 要最内层若干帧的
  源码位置，第一个解析出文件的帧放在最前面（`src/slynk/debug.ts:1-20`）。
- **restart 解析了但从不打印**：下游没有任何东西能调用 restart，列出来只是占版面
  （同文件 `:13-15`）。

取舍：

- 拿：错误报告「先给能定位的那一帧」；没有 `invoke-restart` 之前不打印 restart 清单。
- 不拿：把「解析了什么」等同于「该展示什么」。

## 7. lisp-dev-mcp（`678adc9`，2026-10-07）

事实：`eval-lisp-form` 的说明写了三条硬约束——一次只收一个 form、多 form 要自己包
`progn`、返回值按 `VALUE-1/2…` 分节；STDOUT/STDERR 分节；出错给 `## ERROR` + backtrace
（`src/core.lisp:40-90`）。

取舍：拿它的**输出契约写法**（分节标题稳定、一次一个 form、值逐条编号），
这比自由格式的 `prin1` 更容易被模型稳定解析。

## 8. operandi（`7d6068e`，2026-10-29）

事实：

- 评测的判分器是**外部命令 + 退出码**，断言写在 oracle 里、不在 agent 能改的文件里
  （`evals/suite.lisp:1-30`）。
- 任务按 `:easy` / `:hard` 分档，每个任务一个一次性目录；agent 的最终答复写到
  `.operandi-answer`，避免污染按文件扫描的 oracle（同文件 `:150-200`）。
- **注意**：一次性的是目录与 oracle 子进程，agent 本身仍跑在宿主 image 里，
  eval 能力不变。这不等于「agent 在沙箱里跑」。
- `evals/security.lisp` 是另一个用法：把检测器当成被测对象，用对抗/良性语料算检出率与
  误报率，只有零漏报零误报才 exit 0——「不可自欺的选择压力」。

取舍：

- 拿：oracle 外置、退出码判分、`.answer` 约定、难度分档、成本/token 记账、
  对抗语料作为安全回归。
- 不拿：「一次性目录」被说成「沙箱」；拿 agent 自己写的文本当判据（能判状态就判状态）。

## 9. sibyl（`1fa3eb6`，2026-03-02）

事实：

- `safe-redefine` 的四道闸：只允许 `defun/defmethod/defmacro/defgeneric`；只允许改
  `SIBYL`/`SIBYL.*` 包；body 里出现禁用符号（`sb-ext:exit`、`run-program` 等）就拒；
  求值前存下旧函数，用 `restart-case` 提供「恢复原定义」（`src/tools/lisp-tools.lisp:676-800`）。
- 默认还会查 `who-calls`，提醒「编译过的调用方可能仍持有旧函数对象」（同文件 `:713-724`）。
- `asdf-protection` 用 `asdf:perform :around` 跳过被标记文件的 compile/load，
  防止磁盘上的旧代码把内存里的新定义冲掉（`src/system/asdf-protection.lisp:1-20, 60-90`）。
- 注意它的注释：`:force t` 时 ASDF 仍会「处理」受保护文件，只是不真的重编译。

取舍：

- 拿：白名单算子 + 包限制 + 禁用符号 + 保存旧定义可回滚、ASDF 覆盖保护、
  「内存改了但没落盘」要显式提示。
- 不拿：把 ASDF 保护当万能（force 路径仍有洞）。

## 10. cl-sm-harness（`0add245`，2026-08-29）

事实：

- 工具定义带 MCP 风格四元标注：`:read-only-p / :destructive-p / :idempotent-p /
  :open-world-p`（`harness/sm-harness/src/tool-catalog.lisp:76, 222, 348`）。
  bash 明确是 `:read-only-p nil :destructive-p t`，理由写在旁边：一个工具里既能跑
  `grep` 也能跑 `git push`，没法区分（同文件 `:425-440`）。
- `reload_harness` 的真实代价被实测记录下来：**不兼容的 struct/class 重定义会让这个 image
  永久无法再 reload 该类型，回滚源码也没用，只能重启容器**
  （`harness/sm-harness/src/tool-catalog.lisp:875-890, 915-935`）。
- `*reload-harness-system*` 与 `*post-reload-hook*` 必须是 `defvar`：这个文件本身在每次
  reload 时被重载，`defparameter` 会把启动时的覆盖值冲掉（同文件 `:752-790`）。这是踩过的坑。

取舍：

- 拿：四元标注（只读/破坏/幂等/开放世界各一维，比单维 safety 更好用）、reload 的失败模式与
  「先编译后加载」、
  reload 后需要重装的钩子清单。
- 不拿：把 reload 当自举的唯一手段。

## 11. maxwell（`9d8a049`，2026-10-25）

事实：整个 agent 与对话活在一个可自检点的 SBCL image 里。保存时 **fork 子进程写临时文件，
父进程 rename 覆盖**，所以崩溃不会留下半个 image；另有 lock 文件挡第二个写者；
只存数据，API key 与 token 每次请求现读、不落盘（`src/image.lisp:1-12`）。

取舍：拿「子进程写 + 原子 rename + 锁」的快照方式，以及「密钥不进快照」的清单式排除。
这是 P6 自举回滚唯一可用的机制。

## 12. mcp（40ants，`54bd0a3`）与文档-代码偏差

- `define-tool` 只是 `openrpc-server:define-rpc-method` 加一次客户端通知
  （`mcp/src/tools.lisp:10-15`）：框架层很薄，**没有**审批、scope、安全级。
  这个框架层很薄，治理（审批、scope、安全级）必须自己做；本规划不引入 MCP，记在这里只为
  说明「别指望框架替你管权限」。
- 偏差登记（文档/规范落后于代码，规划不能照抄清单）：
  - agent-q `canonical-specification/features/tool-system/feature.yaml` 写 18 个工具、
    词汇 `safe/cautious/dangerous`；代码是 28 个工具、词汇 `safe/moderate/dangerous`。
  - dsmr-mcp README 说 hermetic 是「safe fallback」，威胁模型说它只隔离崩溃。
  - cl-chariot 的 policy pack 自我限定为「提示词/预算」，但 v1 规划把它当成完整指纹来源。

---

## 13. 从这 12 份代码里提炼的 8 条硬结论

1. **安全级是可用性上限，不是审批。** 参考实现里没有一个把 safety-level 变成「问一下」；
   真正的 ask 门只有 cl-chariot 的纯函数，和 agent-q 的 diff 复核。
2. **进程隔离与行为隔离是两件事。** hermetic 只挡崩溃；唯一被强制的行为边界是文件路径。
3. **image 内的 deadline 只能协作。** 硬超时只对 worker 成立；对 attached 只能记录、不能承诺。
4. **命令是 undo 与审计的自然单位。** M-x 已经走 `(cons command args)`；把 agent 挤进同一条
   路，比另造一套工具调用便宜得多，也自动拿到 undo 组。
5. **参考实现的评测都不是「agent 在沙箱里跑」。** 隔离的是 workspace 与 oracle，不是 image。
6. **自举的失败模式是 image 中毒。** 结构/类重定义不可逆；所以必须先外部编译，再决定是否
   在 image 内加载，并且要有 image 代际。
7. **reset 不是隔离。** 参考实现的 reset 都是尽力而为，方法/闭包/线程都收不回来。
8. **能被模型读到的就是契约。** 工具名、schema、错误文案、分节标题，都是要在评测里钉住的
   对外接口——参考仓库里文档落后于代码的例子已经很多，别再制造一个。
