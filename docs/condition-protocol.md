# 条件协议：`handler-case` 的合法边界与 restart 约定

> 状态：P4 起手（2026-12-03）。本文是 [`condition-outcome.md`](condition-outcome.md)
> 的**写法规则**：那一篇定义 condition / tool-result / outcome 三层与投影表，
> 本篇定义**生产代码里什么时候允许 `handler-case`、什么时候必须换成
> typed condition + `restart-case`/`with-simple-restart`**，以及条件的命名、
> `:code`、cause 链和 restart 导出约定。
>
> 分类真源：[`handler-case-inventory.md`](handler-case-inventory.md) /
> [`handler-case-inventory.tsv`](handler-case-inventory.tsv)（`tools/classify-handler-case.py`
> 生成）。restart 的生产用户表：[`recovery-policies.md`](recovery-policies.md)。
> 先例：[`history/RESTARTS-AND-TYPED-BOUNDARIES.md`](history/RESTARTS-AND-TYPED-BOUNDARIES.md)。

## 0. 一句话

**`handler-case` 只在五个地方合法：边界投影、清理回滚、有记录的隔离、断言、
以及测试替身。** 其余失败点必须先把失败变成**归属包导出的 typed condition**
（带 `:code`、带 cause），再在同一个动态范围内提供 restart；没有 handler 时
走文档写明的 fallback，**不允许把失败变成 NIL / 空串 / 状态位后继续**。

## 1. 五个合法形态（保留 `handler-case`）

| # | 形态 | 判据 | 写法要求 | 例子 |
|---|---|---|---|---|
| L1 | **边界投影** | 失败要跨出当前子系统，变成 wire / result / finish chunk / outcome | 投影函数是唯一出口；codec 保持纯 | `%adapter-stream` 把 adapter 抛出投影成 terminal `:finish` chunk |
| L2 | **清理回滚** | 捕获后要撤销部分写入、释放锁、收回注册，再原样重抛 | 处理体只做清理；最后 `(error condition)` 或聚合 | `%append-lines` 截断部分写入后重抛 |
| L3 | **有记录的隔离** | 一个子系统坏了，边界必须继续（loader 挂兄弟行、通知监听器） | 必须记录 typed 记录/状态，禁止 `(error () nil)` | host loader 把失败行记成 `:failed` 并继续；`%emit-adapters-updated` 逐监听器隔离 |
| L4 | **断言** | 只接 `type-error`/`program-error` 等编程错误，或只重抛 | 不得顺手吞掉业务失败 | `%is-directory-p` 的 `syscall-error → nil`（"不存在"语义） |
| L5 | **测试替身** | 测试夹具模拟故障 | 不进生产代码 | `test-support/fault-injection/` 的 storage / PTY / adapter double |

L3 是唯一允许"继续"的形态，但有两条硬约束：

1. 失败必须留下**能被读到的 typed 记录**（condition 对象、状态槽、聚合错误），
   不能只剩 `nil`；
2. 隔离点必须是**真正拥有该子系统生命周期**的边界（loader、dispatcher、
   teardown sweep、listener 列表），不是"懒得处理"。

## 2. 必须转换的形态

| 违反 | 现在的样子 | 为什么是协议层问题 |
|---|---|---|
| 恢复语义被吞掉 | `(handler-case (write ...) (error () nil))` | 调用方无法知道"没写成"，也无法重试 |
| 失败折叠成 nil | 查服务失败 → `nil` → 再报 `NO_ADAPTER` | 真正原因（坏 provider 链、坏 context）丢失 |
| 裸字符串错误 | `(error "write failed")` | 无类型、无 code、无法路由 |
| 状态位代替条件 | 只 `setf state :failed`，不给 handler 机会 | 无法重试 / 跳过 / 中止 |
| 错误类型不归属 | 在 A 包定义 B 包该拥有的条件 | re-home 而不是复制 |

## 3. 转换配方

```lisp
;;; 1) 条件在归属包（errors.lisp）里定义，带 :code 与 cause。
(define-condition write-failed-error (module-error)
  ((operation :initarg :operation :reader ...)
   (cause     :initarg :cause :reader ...))
  (:default-initargs :code :write-failed)
  (:report (lambda (c s) (format s "~a failed: ~a" ... ...))))

;;; 2) 在失败点包一层：把任意失败分类成 typed condition，再原样抛出。
(defun %classify (condition path)
  (if (typep condition 'write-failed-error)
      condition                                  ; 已 typed：re-home，别包第二层
      (make-condition 'write-failed-error :cause condition :path path)))

;;; 3) restart-case 包住会产生失败的调用；handler 在动态范围内看到 restart。
(defun write-boundary (...) 
  (let ((failure nil))
    (restart-case
        (handler-case (perform-write ...)
          (error (condition)
            (setf failure (%classify condition path))
            (error failure)))
      (retry-write ()
        :report "Retry writing this batch."
        (write-boundary ...))
      (abort-write ()
        :report "Abandon this write and report an explicit abort."
        (error 'write-aborted-error :cause failure)))))
```

规则：

- **可恢复通知用 `condition`，不继承 `error`。** `signal` 一个 `error` 子类会
  触发环境里所有 `handler-case`/`handler-bind`（测试框架就有一个），在边界
  决定之前被当成失败。工具重试三件套、`compaction-failed`、`checkpoint-failed`
  都是这个形状；host loader 的 `entry-mount-failed` 也必须是。
- **restart 与 handler 同域。** restart 必须建立在会 signal/error 的调用的外层
  动态范围内；handler 里的 `invoke-restart` 按**符号 EQ** 查找，跨包时必须用
  归属包的符号（协议包导出 restart 名）。
- **默认行为不回归。** 没 handler 时：`signal` 返回，随后走文档 fallback（例如
  投影成 finish chunk、把 entry 记成 `:failed`、重抛原 typed error）。不要因为
  加了 restart 就自动重试；自动重试是 policy 的决定（见 `recovery-policies.md`）。
- **重试的边界自己保证幂等。** `retry-append` 假定失败尝试没有留下已提交字节；
  `retry-service` 假定 `deactivate` 契约让部分激活可重入。
- **`abort-*` 要跟失败类区分开。** 若 `abort-*` 重抛同一个 error 条件，handler
  会再次看到它并可能再次 `invoke-restart`。终止结果用**另一个类**
  （`jsonl-append-aborted-error`）或重抛**cause**（`abort-start` 重抛 cause）。

## 4. 命名与 DB 约定

### 4.1 条件归属

- 条件由**拥有该失败点**的 native 系统定义并导出；跨系统只 import，不复制。
  例：`jsonl-append-failed-error` 在 `native.session-persistence-jsonl`，
  `pty-session-exited-error` 在 `native.terminal-bash`，
  `provider-request-failed` 在 `native.llm`，`entry-mount-failed` 在 `native.host`。
- 类名：`<subject>-<what-went-wrong>-error`；只用于可恢复通知的用 `-failed`
  （`compaction-failed`、`checkpoint-failed`、`entry-mount-failed`）。
- 基类按模块一个（`jsonl-error`、`llm-vocabulary-error`、`host-error`…）。
  只有要跨进程/跨仓投影的失败才继承 `harness.error`；模块内投影用模块基类。
- re-home 时**搬类不搬字符串**：类名、`:code`、report 一起搬，旧名字不保留别名
  （P3 已按这条清理）。

### 4.2 `:code`

- 每个**具体** `harness.error` 子类必须有 `:code`（`define-harness-error` 强制
  `:code` / `:abstract` / `:no-outcome` / `:dynamic-code` 四选一）。
- 跨界的 code 是 `SCREAMING_SNAKE` 字符串（`PROVIDER_ERROR`、`FS_NOT_FOUND`）；
  **只在本进程内路由**的 code 允许关键字（`jsonl-*`、`plan-mode`、`jobs`），
  见 `condition-outcome.md` §8；新 code 同时要声明、加族归属、加测试。
- 不新增 `GENERIC_ERROR` 之类的兜底同义词；兜底只有 `UNKNOWN`。

### 4.3 cause 链

- 每个包装条件带 `:cause`（`jsonl-append-failed-error-cause`、
  `service-activation-failed-cause`、`session-persistence-corruption-error-cause`…），
  report 必须把 cause 渲染出来。
- **每个边界只包一层。** 收到已 typed 的 cause 时 re-home（原样保留），不要
  `SAF(SAF(pty-exited))`。判定：`(if (typep condition 'our-typed) condition
  (make-condition ...))`。
- cause 是"原始失败"，不是"同一失败的第二份拷贝"。

### 4.4 restart

- 名字：`retry-<thing>` / `continue-<thing>` / `use-value` / `abort-<thing>`。
  `:report` 必写，给人读。
- restart 名是**归属包的符号**。调用方在别的包时：
  - 首选：归属包导出 restart 名（`retry-append`、`retry-model-request`、
    `retry-service`……），handler 里 `(invoke-restart 'pkg:retry-append)`；
  - 不要用 `(intern "RETRY-APPEND" ...)` 或关键字，名字不是数据。
- 新增 restart 必须同时更新 `condition-outcome.md` §5 的 restart → recovery
  投影表与 `recovery-policies.md` 的策略表（谁真的用了它）。

### 4.5 抽象协议成员的拒绝

- 能力 seam 的抽象成员（`file-system-*`、`shell-executor-*`、`subprocess-*` 等）
  被调用时，用 `native.service` 的 `unimplemented-operation-condition`：
  它提供 `object-class` / `operation` 两个 slot、两个 reader 和统一的
  “~a does not implement ~a” report。
- 各家族只写：
  `(define-condition <seam>-unimplemented-operation-error (unimplemented-operation-condition <seam>-error) () (:default-initargs :code :unimplemented-operation) ...)`。
  不再复制 slot 和 report；协议默认方法仍然在基类上，子类只覆盖自己实现的成员。

## 5. 判据表（写代码时对照）

| 问题 | 答案 | 形态 |
|---|---|---|
| 失败会跨出子系统吗？ | 是 | L1 投影（保留 `handler-case`） |
| 失败后要撤销部分副作用吗？ | 是 | L2 清理（保留 `handler-case` + 重抛） |
| 调用方需要重试/换值/跳过/中止吗？ | 是 | **typed condition + restart** |
| 边界必须继续跑兄弟吗？ | 是 | L3 隔离 + typed 记录 |
| 只是编程错误或"不存在"语义吗？ | 是 | L4 断言（窄类型） |
| 只是测试替身吗？ | 是 | L5（不进生产代码） |

补充：

- `ignore-errors` 只允许出现在**清理**和**卸载**路径（`dispose-context`、
  rollback）；协议边界禁止。
- 隔离边界的 logger 文案可以保留，但必须同时保留 typed 状态；`logger-warn` +
  `nil` 不算"有记录"。
- `condition-outcome.md` R2：**改类名等于改 wire 协议**；新条件不要复用旧名字。

## 6. P4 已转换的边界（2026-12-03）

| 边界 | 文件 | 条件 | restart | 无 handler 时 |
|---|---|---|---|---|
| JSONL 持久化追加 | `native/session-persistence-jsonl/src/storage.lisp`、`src/index.lisp` | `jsonl-append-failed-error`（`:code :append-failed`）、`jsonl-disk-full-error`（`:code :disk-full`，ENOSPC/EDQUOT）、`jsonl-append-aborted-error`（`:code :append-aborted`） | `retry-append`、`abort-append`（`%persist-contiguous`） | 抛 typed 失败，`%append-lines` 先回滚部分字节 |
| LLM 服务边界 | `native/llm/src/service.lisp`、`src/errors.lisp` | `provider-request-failed`（signal-only，带 `:failure`/`:cause`）、`llm-service-unavailable-error`（`:code :llm-service-unavailable`） | `retry-model-request`、`use-fallback-chunks`（`%stream-with-registration`） | 仍是 terminal `:finish` error chunk（投影不变）；查服务失败不再折叠成 NIL |
| host loader | `native/host/src/loader.lisp`、`src/conditions.lisp` | `entry-mount-failed`（signal-only，带 `:failure`；failure 是 `service-activation-failed`） | `retry-service`、`skip-service`、`abort-start`（`%mount-service-entry`） | 该 entry 记 `:failed`（含 typed `entry-error`），兄弟继续挂载 |
| llm-deepseek 传输层 | `native/llm-deepseek/src/chat-adapter.lisp`、`messages-adapter.lisp`、`errors.lisp` | `transport-failure` 一族：`transport-disconnect-error`（`TRANSPORT`）、`transport-timeout-error`（`TIMEOUT`，`:idle`/`:start`）、`transport-stream-truncated-error`（`STREAM_CLOSED`），都带 `cause`/`endpoint`/`operation` | `retry-transport-request`、`use-transport-fallback`（`%chat-dispatch`/`%messages-dispatch`） | 继续上抛 typed transport failure，由 `native.llm` 投影成 terminal `:finish` error chunk（投影不变） |
| JSONL reader | `native/session-persistence-jsonl/src/format.lisp`、`generation.lisp`、`index.lisp`、`storage.lisp` | `committed-event-error`/`session-log-corruption-error` 补 `:cause`；`zstd-torn-prefix-degraded`（signal-only，带 `offset`/`cause`）；读结果带 `:degradations`、log 带 `:torn-recovery` | 无（降级是显式记录，不是自动恢复） | 坏 committed row 记 typed issue（含 cause）；torn Zstandard 前缀无法恢复时保留已提交帧，并记录 recovered tail 为空的原因 |
| agent-loop driver | `native/agent-loop/src/agent.lisp`、`src/errors.lisp` | `agent-failure-contained`（signal-only，带 `turn`/`step`/`boundary`/`failure`） | 无（containment 是文档化降级；通知可被观察） | 未报告的 turn 边界失败仍被包含，但先记 `agent/error`，不再变成 NIL |
| subagent drain | `native/subagent/src/continuation-activation.lisp` | `activation-teardown-failed-error`（既有 typed 聚合） | 无；`dispose-roots` 收集每个分支 | 所有 target 的 teardown 失败进入一个 typed 聚合，不再吞非 root 失败 |
| job 事件监听器 | `native/jobs/src/events.lisp`、`src/errors.lisp` | `job-event-listener-failed`（signal-only，带 `:event`/`:cause`） | 无；投递继续给下一个监听器 | 监听器失败不再变成 NIL，先 `signal` typed 通知再继续 |
| spill 保留 | `native/spill-policy/src/index.lisp` | `spill-retention-failed`（signal-only，带 `:cause`/`:tool-name`/`:call-id`） | `retry-retention`、`use-inline-content`（`%bound`） | 没 handler 时记日志并保留 inline content（文档 fallback）；handler 可重试或显式放弃 |
| skill 发现跳过 | `native/skill-filesystem/src/index.lisp`、`src/errors.lisp` | `skill-file-skipped`（signal-only，带 `:path`/`:reason`/`:cause`） | 无；发现继续扫描兄弟文件 | 无效文件仍被 warning + 跳过，但现在有 typed 通知 |
| DeepSeek upload index 丢弃 | `native/llm-deepseek/src/upload-index.lisp` | `upload-index-discarded`（signal-only，带 `:path`/`:cause`） | 无；坏缓存仍按文档降级为空索引 | 空索引 fallback 保留，但不再是静默 NIL |
| schedule 后台 tick | `native/schedule-runtime/src/runtime.lisp` | `schedule-runtime-tick-failed`（signal-only，带 `:cause`） | 无；循环在下一个 interval 重试 | pass 级失败可被观察，不再静默杀死循环 |

新增的条件/restart 都有行为用例：provider 500、JSONL 头/已提交行损坏、磁盘满
（ENOSPC）、PTY 断连、token 预算耗尽（`turn/end :kind :max-tokens`）；传输层的
retry/fallback 在 `native/llm-deepseek/tests/adapter.lisp`，JSONL torn 降级在
`native/session-persistence-jsonl/tests/zstd.lisp`。本轮新增的五个通知各有断言：
`native/jobs/tests/events.lisp`、`native/spill-policy/tests/index.lisp`、
`native/skill-filesystem/tests/discovery.lisp`、`native/llm-deepseek/tests/files.lisp`、
`native/schedule-runtime/tests/suite.lisp`。

## 7. P4 review 桶复核结果（2026-12-03 第三轮）

上一轮 `review` 桶的 390 个站点已全部人工复核；复核以
`tools/handler-case-annotations.tsv` 为记录，`tools/classify-handler-case.py`
会把命中 `review` 的站点按标注移桶。分类结果：

| 类别 | 站点 | 处理 |
|---|---:|---|
| (a) 合法隔离/清理（L2/L3/L4） | 194 | 保留 `handler-case`；标注 `isolation`/`cleanup` |
| (b) codec/边界投影/重抛（L1/L2） | 184 | 保留；标注 `codec`/`resignal` |
| (c) **吞掉恢复** | 6 | 已转换（见 §6）：5 个边界、6 个站点 |
| (d) 测试替身（L5） | 6 | 保留；标注 `test` |
| **合计** | **390** | 剩余 `review` = 0 |

要点：

1. `native/tool-executor`、`native/tool-jobs`、`native/web-fetch-http` 在
   `review` 桶中没有站点；`native/tool-fs`、`native/tool-bash` 的站点都是
   fs-error/取消结果投影，`native/agent-loop` 的 `(error () nil)` 是 rollback
   清理（`%close-quietly`、`%prepare`、`%initialize-agent`、`%resume-with`）。
2. `native/subagent` 的 descriptor 折叠、cwd 探测、drain 前预处置均已逐条复核：
   descriptor 折叠到 `cl:null` 是文档化数据降级，cwd 探测是 L4 不存在语义，
   drain 的非 root 吞错在上一轮已改为 typed 聚合。
3. `native/session-format*` 的站点全部是 `%throw-unsupported-refusal` / typed
   header 分类 / codec 投影，没有裸吞；`native/session-persistence-jsonl` 的
   header 解析失败走既有 `session-log-corruption-error` 或 `:malformed` 状态。
4. `native/llm-deepseek` 的 JSON parse 站点是 provider body / tool input /
   upload index 的边界 codec；坏 upload index 现在有 `upload-index-discarded`
   signal（§6），空索引 fallback 不变。
5. `native/spill-policy`、`native/skill-filesystem`、`native/jobs`、`native/schedule-runtime`
   是仅有的 6 个真正静默吞失败的站点；已按 §6 转换并加行为断言。
6. `boot/` 与 `test-support/` 只做标注，不改行为：`boot` 的 `host-service`
   查找是可选服务解析（留给 P6 的启动门禁），测试替身按 L5 保留。
7. 新增站点仍会落入 `review`；不要先加标注再看代码——标注规则要写
   `reason`，未命中的规则会由脚本在 stderr 报出来。

## 8. 怎么验证

```sh
./run-tests.sh fault-injection          # 五条行为用例（含 token 预算耗尽）
./run-tests.sh llm-deepseek session-persistence-jsonl agent-loop subagent
./run-tests.sh debug-policy             # :debug 策略开关
python3 tools/classify-handler-case.py  # 重新生成 inventory（restart 桶应增加）
python3 tools/generate-umbrellas.py
python3 tools/check-asd-coverage.py
HOME=/home/crf ./tools/ci-test.sh       # 全量证据套件（PTY flake 有文档化重试）
HOME=/home/crf ./check-warnings.sh      # project=0
```
