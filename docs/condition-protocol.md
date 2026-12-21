# 条件协议：`handler-case` 的合法边界与 restart 约定

> 状态：P4 起手（2026-12-03）；2026-12-21 按当前生成物复核 `review` 桶。本文是
> [`condition-outcome.md`](condition-outcome.md)
> 的**写法规则**：那一篇定义 condition / tool-result / outcome 三层与投影表；
> 本篇定义**生产代码里什么时候允许 `handler-case`、什么时候必须换成 typed condition
> + `restart-case`/`with-simple-restart`**，以及命名、`:code`、cause 链和 restart
> 导出约定。分类真源：[`handler-case-inventory.md`](handler-case-inventory.md) /
> [`handler-case-inventory.tsv`](handler-case-inventory.tsv)
> （`tools/classify-handler-case.py` 生成）。restart 的生产用户表：
> [`recovery-policies.md`](recovery-policies.md)。

## 0. 一句话

**`handler-case` 只在五个地方合法：边界投影、清理回滚、有记录的隔离、断言、
以及测试替身。** 其余失败点必须先把失败变成**归属包导出的 typed condition**
（带 `:code`、带 cause），再在同一个动态范围内提供 restart；没有 handler 时走
文档写明的 fallback，**不允许把失败变成 NIL / 空串 / 状态位后继续**。

## 1. 五个合法形态

| # | 形态 | 判据 | 写法要求 |
|---|---|---|---|
| L1 | **边界投影** | 失败要跨出当前子系统，变成 wire / result / finish chunk / outcome | 投影函数是唯一出口；codec 保持纯 |
| L2 | **清理回滚** | 捕获后撤销部分写入、释放锁、收回注册，再原样重抛 | 处理体只做清理；最后 `(error condition)` 或聚合 |
| L3 | **有记录的隔离** | 一个子系统坏了，边界必须继续（loader 挂兄弟行、通知监听器） | 必须记录 typed 记录/状态，禁止 `(error () nil)` |
| L4 | **断言** | 只接 `type-error`/`program-error` 等编程错误，或只重抛 | 不得顺手吞掉业务失败 |
| L5 | **测试替身** | 测试夹具模拟故障 | 不进生产代码 |

例子：`%adapter-stream` 把 adapter 抛出投影成 terminal `:finish` chunk；`%append-lines`
截断部分写入后重抛；host loader 把失败行记成 `:failed` 并继续；`%is-directory-p` 的
`syscall-error → nil`（不存在语义）；各系统 `tests/` 的 storage / PTY / adapter double。

L3 是唯一允许“继续”的形态，但失败必须留下**能被读到的 typed 记录**（condition 对象、
状态槽、聚合错误）；隔离点必须是**真正拥有该子系统生命周期**的边界（loader、
dispatcher、teardown sweep、listener 列表）。

## 2. 必须转换的形态

必须转换：`(handler-case (write ...) (error () nil))`（调用方无法知道没写成、也无法
重试）；查服务失败折叠成 `nil`（真正原因丢失）；裸字符串 `(error "write failed")`
（无类型、无 code、无法路由）；只 `setf state :failed` 不给 handler 机会（无法重试/
跳过/中止）；在 A 包定义 B 包该拥有的条件（应 re-home 而不是复制）。

## 3. 转换配方与规则

1. 条件在归属包的 `errors.lisp` 定义，带 `:code` 与 `cause`；失败点把任意失败分类成
   typed condition 后原样抛出；已 typed 的 cause 直接 re-home，不包第二层。
2. `restart-case` 包住会产生失败的调用；handler 在动态范围内看到 restart。
3. **可恢复通知用 `condition`，不继承 `error`。** `signal` 一个 `error` 子类会触发
   环境里所有 `handler-case`/`handler-bind`，在边界决定之前被当成失败。工具重试三件套、
   `compaction-failed`、`checkpoint-failed`、loader 的 `entry-mount-failed` 都是这个形状。
4. **restart 与 handler 同域。** restart 必须建立在会 signal/error 的调用的外层动态
   范围内；`invoke-restart` 按**符号 EQ** 查找，跨包时用归属包的符号。
5. **默认行为不回归。** 没 handler 时：`signal` 返回，随后走文档 fallback（投影成
   finish chunk、把 entry 记成 `:failed`、重抛原 typed error）。不因为加了 restart 就
   自动重试；自动重试是 policy 的决定（见 `recovery-policies.md`）。
6. **重试的边界自己保证幂等。** `retry-append` 假定失败尝试没有留下已提交字节；
   `retry-service` 假定 `deactivate` 契约让部分激活可重入。
7. **`abort-*` 要跟失败类区分开。** 若 `abort-*` 重抛同一个 error 条件，handler 会
   再次看到它并可能再次 `invoke-restart`。终止结果用另一个类
   （`jsonl-append-aborted-error`）或重抛 cause（`abort-start` 重抛 cause）。

## 4. 命名与 DB 约定

### 4.1 条件归属

- 条件由**拥有该失败点**的 native 系统定义并导出；跨系统只 import，不复制。例：
  `jsonl-append-failed-error` 在 `native.session-persistence-jsonl`，
  `pty-session-exited-error` 在 `native.terminal-bash`，`provider-request-failed` 在
  `native.llm`，`entry-mount-failed` 在 `native.host`。
- 类名：`<subject>-<what-went-wrong>-error`；只用于可恢复通知的用 `-failed`
  （`compaction-failed`、`checkpoint-failed`、`entry-mount-failed`）。
- 基类按模块一个（`jsonl-error`、`llm-vocabulary-error`、`host-error`…）。只有要跨
  进程/跨仓投影的失败才继承 `harness.error`。re-home 时**搬类不搬字符串**：类名、
  `:code`、report 一起搬，旧名字不保留别名。

### 4.2 `:code`

- 每个**具体** `harness.error` 子类必须有 `:code`（`define-harness-error` 强制
  `:code` / `:abstract` / `:no-outcome` / `:dynamic-code` 四选一）。
- 跨界的 code 是 `SCREAMING_SNAKE` 字符串；**只在本进程内路由**的 code 允许关键字，
  见 `condition-outcome.md` §8；新 code 同时要声明、加族归属、加测试。兜底只有 `UNKNOWN`。

### 4.3 cause 链

- 每个包装条件带 `:cause`，report 必须把 cause 渲染出来；**每个边界只包一层**，
  已 typed 的 cause 原样 re-home；cause 是原始失败，不是同一失败的第二份拷贝。

### 4.4 restart

- 名字：`retry-<thing>` / `continue-<thing>` / `use-value` / `abort-<thing>`；
  `:report` 必写，给人读。
- restart 名是**归属包的符号**；调用方首选归属包导出的名字，不要 `intern` 或关键字。
- 新增 restart 必须同时更新 `condition-outcome.md` §5 的投影表与
  `recovery-policies.md` 的策略表。

### 4.5 抽象协议成员的拒绝

能力 seam 的抽象成员（`file-system-*`、`shell-executor-*`、`subprocess-*` 等）被调用时，
用 `native.service` 的 `unimplemented-operation-condition`：统一提供 `object-class` /
`operation` slot、reader 与 “~a does not implement ~a” report；各家族只写子类并设
`:code :unimplemented-operation`，不复制 slot 和 report。

## 5. 判据（写代码时对照）

失败跨出子系统 → L1 投影；要撤销部分副作用 → L2 清理；调用方需要重试/换值/跳过/中止
→ **typed condition + restart**；边界必须继续跑兄弟 → L3 隔离 + typed 记录；只是编程
错误或“不存在”语义 → L4 断言；只是测试替身 → L5。`ignore-errors` 只允许出现在**清理**
和**卸载**路径，协议边界禁止。隔离边界的 logger 文案可以保留，但必须同时保留 typed
状态；`logger-warn` + `nil` 不算“有记录”。`condition-outcome.md` R2：**改类名等于改
wire 协议**；新条件不要复用旧名字。

## 6. P4 已转换的边界（2026-12-03）

转换覆盖 JSONL 追加、LLM 服务、host loader、DeepSeek 传输层、JSONL reader、
agent-loop、subagent、job 监听器、spill、skill 与 upload index；各边界均有行为用例
（provider 500、JSONL 损坏、磁盘满、PTY 断连、token 预算耗尽），细节见各系统的
`errors.lisp` 与测试。

## 7. review 桶：当前状态

2026-12-03 第三轮人工复核把原来的 390 个 `review` 站点全部归类：合法隔离/清理 194、
codec/边界投影/重抛 184、测试替身 6、**吞掉恢复 6**（已在 §6 转换）；那次复核后
`review` 桶为 0，这是历史结论。

2026-12-21 按当前生成物复核，`review` 桶为 **17**（待人工复核的新站点；总数 629、
restart 22、handler-case 619）。逐条见
[`handler-case-inventory.md`](handler-case-inventory.md) 与
[`handler-case-inventory.tsv`](handler-case-inventory.tsv)；已复核记录仍在
`tools/handler-case-annotations.tsv`。`tools/classify-handler-case.py` 按标注移桶；
`boot/` 与 `test-support/` 只做标注。新增站点仍会落入 `review`；标注必须写 `reason`。

## 8. 怎么验证

```sh
./run-tests.sh llm-deepseek session-persistence-jsonl agent-loop subagent
./run-tests.sh output-retention         # :debug 策略开关
python3 tools/classify-handler-case.py  # 重新生成 inventory（restart 桶应增加）
python3 tools/generate-umbrellas.py
python3 tools/check-asd-coverage.py
HOME=/home/crf ./tools/ci-test.sh       # 全量证据套件（PTY flake 有文档化重试）
HOME=/home/crf ./check-warnings.sh      # project=0
```
