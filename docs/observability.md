# 可观测性（HA1.6）

> 状态：第四段（2026-12-29）；2026-12-30 校正构造入口来源。host logger 的可插拔
> sink 与文本脱敏（第一段）、
> `native.metrics` 的派生指标（第二段）、`:request/versions` 版本标签（第三段）
> 之上，新增 `:tool/timing` 事件记录工具体 dispatch→settle 的真实墙钟；metrics
> 把它合并为 `:body-duration-ms`。OTel 等服务化后端留待后续。

## 0. 一句话

日志走 host logger 的 sink，指标走 native.metrics 的 sink；两者都只看到脱敏后的文本
或派生字段，不接收原始密钥、工具参数或工具输出。

## 1. 日志 sink

- [`context.lisp`](../native/host/src/context.lisp) 的 `make-host-context` 接受
  `:log-sink`（一个接收 `message` 的函数）、`:log-threshold`（四个 level 常量
  之一）与 `:log-buffer-size`（正整数）；它把这三个值交给
  [`logger.lisp`](../native/host/src/logger.lisp) 的 `make-logger-service`。这些本来
  就在 host 层可插拔，只是标准树与 minimal 树以前总是用默认值。
- standard/minimal driver 现在从 `:config-overrides` 读取这三个值，验证后传给
  `make-host-context`；未声明选项仍走 composition 通道。一个 standard 例子：

  ```lisp
  (eikonal.harness.boot.standard-driver:start
   (list :workspace "/path/to/ws"
         :home "/path/to/home"
         :config-overrides
         (list :log-sink #'my-sink
               :log-threshold
               eikonal.harness.native.host:+log-warn+)))
  ```

- 非法值在 `resolve-config` 以 `config-type-error` 拒绝：sink 必须是函数
  designator 或 NIL，threshold 必须是 host 的四个 level 之一（或 NIL），
  buffer-size 必须是正整数（或 NIL）。不配置时保持原默认：不接 sink，buffer
  保留最近 1000 条。
- 渲染后的 `message-text` 在进入 buffer 与 sink 前经过 `redact-text`；凭据形状
  的文本（例如 `sk-...`、Bearer token）不会进入日志。`message-args` 仍保留原始
  format 输入，供进程内 facade 使用；外部 sink 应读 `message-text`，或自行导出
  脱敏后的结构化字段，不要把 `message-args` 原样序列化出去。

## 2. 指标 sink

- 新系统 `eikonal.harness.native.metrics`（[`native/metrics/`](../native/metrics/)）。
  - `make-session-metrics :sink` 建一个折叠器；`session-metrics-observe` 接受一条
    typed 或 wire 的 `session/event`，更新状态并把派生记录交给 sink。
  - `attach-session-metrics context sink` 在 host context 的 `session/event` 上注册
    **global** listener，返回 disposer；dispose context 时 listener 也一并移除。
    global 是因为 session 事件由各自的 carrier scope 发出，root diagnostic 上的
    普通 listener 会被 scope filter 拦掉。
- 记录是 plist，`:kind` 取值：
  - `:tool`：`session-id`、`turn`、`step`、`tool`、`call-id`、`duration-ms`、`error`；
    日志带 `:tool/timing` 时还有 `body-duration-ms`；失败时还有 `failure-code` /
    `failure-name`。
  - `:tokens`：四个 usage 计数、`total-tokens`、`provider`、`model`。
  - `:turn`：闭合 turn 的 `duration-ms` 与 `reason-kind`。
  - `:retry`：`provider`、`mode`、`retry` / `max-retries`、`delay-ms` 与失败类别。
  - `:versions`：`prompt-version`、`tools-version`、`model-version`；随后的
    `:tokens` 记录会带上当前的 `prompt-version` / `tools-version`。
- `duration-ms` 是 durable `tool/call` 行到 `tool/result` 行的时间差：并行组的
  call 行先于 body 写入、result 行按模型顺序提交，所以它包含调度与队头等待，是
  上界。`body-duration-ms` 来自 `:tool/timing`：batch 在 dispatch 前开始、settle
  后停止，测的是工具体自身的墙钟（队列等待与 post-result 阶段不计入）。
- 记录只含派生字段，不带工具参数、工具输出、消息正文或 system prompt，因此 sink
  无法经由 metric 拿到原始凭据或内容。
- Driver 配置：standard/minimal 的 `:config-overrides` 接受 `:metrics-sink`（函数
  designator 或 NIL）；`resolve-config` 用 `config-type-error` 指名拒绝非法值；
  `boot-tree` 建好 host 后调用 `attach-session-metrics`。不配置时没有 listener。

  ```lisp
  (eikonal.harness.boot.standard-driver:start
   (list :workspace "/path/to/ws"
         :home "/path/to/home"
         :config-overrides
         (list :metrics-sink
               (lambda (record) (send-to-collector record)))))
  ```

## 3. 现有会话遥测面

这些已经在 durable 会话里，日志/指标 sink 不能替代它们：

- `:request/header`：模型请求的 `config` 与 `tools` 规范，可用于还原工具集合与
  模型配置。
- `:request/context`：provider、model、context-window、system-prompt-update。
- `:assistant/message`：`usage`（input/output/cache read/write）。
- `:tool/call` / `:tool/result`：工具名、参数、结果与错误。
- `:turn/start` / `:turn/end` 与 `:llm/retry`：回合时间、结束原因与重试失败类别。
- `:request/versions`：prompt（渲染后 system prompt 的 SHA-256 前 16 位）、工具
  （规范工具声明的 JSON 摘要前 16 位）与模型（`provider/model`）标签；标签变化时
  才追加。它是原生独有事件，dsh 导出时标 `ignorable`。
- `:tool/timing`：工具体 dispatch→settle 的实测毫秒数，随 `:tool/result` 之前的
  提交写入（字段为 `turn`、`step`、`call-id`、`name`、`duration-ms`）。它也是
  原生独有事件，dsh 导出时标 `ignorable`；没有经过 dispatch 的调用（如
  post-result 阶段）不写该事件。

## 4. HA1.6 余项

- **指标导出**：先保持本机 pluggable sink；OpenTelemetry 等服务化后端以后单独
  决定，不绑进标准树。
- **脱敏**：日志文本与派生 metric 已覆盖；新增 metric 字段必须继续保持只含派生
  数值与脱敏标签，不带 raw args 或工具内容。

## 5. 验证

- host logger 测试覆盖 level/threshold、sink 与凭据文本脱敏。
- standard/minimal driver 测试覆盖 sink 配置、threshold 过滤、脱敏文本、非法配置
  拒绝，以及 `:metrics-sink` 接线与拒绝。
- `native.metrics` 套件覆盖 tool 延迟与失败类别、token 用量、turn 时长/原因、
  retry 失败类别、版本记录与 token 版本标签、非法 sink 与 live attach/dispose。
- agent-loop 的请求重建套件覆盖 `:request/versions` 的首次写入、未变化去重与
  prompt 变化后的新标签；batch 套件覆盖内联与 worker 派发的 `:tool/timing` 记录。
  具体数量以当前套件输出为准。
