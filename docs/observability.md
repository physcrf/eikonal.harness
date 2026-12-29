# 可观测性（HA1.6）

> 状态：第二段（2026-12-29）。host logger 的可插拔 sink 与文本脱敏（第一段）之上，
> 新增 `native.metrics`：从 durable session 事件派生 tool 延迟、token、失败类别与
> retry 记录，交给可插拔 metrics sink；standard/minimal driver 可用 `:metrics-sink`
> 接线。prompt/tool/model 版本标签与 OTel 等服务化后端留待后续。

## 0. 一句话

日志走 host logger 的 sink，指标走 native.metrics 的 sink；两者都只看到脱敏后的文本
或派生字段，不接收原始密钥、工具参数或工具输出。

## 1. 日志 sink

- [`logger.lisp`](../native/host/src/logger.lisp) 的 `make-host-context` 接受
  `:log-sink`（一个接收 `message` 的函数）、`:log-threshold`（四个 level 常量
  之一）与 `:log-buffer-size`（正整数）。这些本来就在 host 层可插拔，只是标准树
  与 minimal 树以前总是用默认值。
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
    失败时还有 `failure-code` / `failure-name`。
  - `:tokens`：四个 usage 计数、`total-tokens`、`provider`、`model`。
  - `:turn`：闭合 turn 的 `duration-ms` 与 `reason-kind`。
  - `:retry`：`provider`、`mode`、`retry` / `max-retries`、`delay-ms` 与失败类别。
- `duration-ms` 是 durable `tool/call` 行到 `tool/result` 行的时间差，不是工具体
  自身的执行时间：并行组的 call 行先于 body 写入、result 行按模型顺序提交，所以
  它包含调度与队头等待，是上界。工具体自身的 wall-clock 另见余项。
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

## 4. HA1.6 余项

- **prompt/tool/model 版本标签**：现有 header/tools/context 足以重建请求形态，
  但还没有独立、可跨版本比较的版本号；若要长期聚合，需要定义标签。
- **工具体自身计时**：当前按 durable 行时间派生；要区分 dispatch/settle 的真实
  wall-clock，需要在 batch 的调度点显式计时。
- **指标导出**：先保持本机 pluggable sink；OpenTelemetry 等服务化后端以后单独
  决定，不绑进标准树。
- **脱敏**：日志文本与派生 metric 已覆盖；新增 metric 字段必须继续保持只含派生
  数值与脱敏标签，不带 raw args 或工具内容。

## 5. 验证

- host logger 测试覆盖 level/threshold、sink 与凭据文本脱敏。
- standard/minimal driver 测试覆盖 sink 配置、threshold 过滤、脱敏文本、非法配置
  拒绝，以及 `:metrics-sink` 接线与拒绝。
- `native.metrics` 套件覆盖 tool 延迟与失败类别、token 用量、turn 时长/原因、
  retry 失败类别、非法 sink 与 live attach/dispose。具体数量以当前套件输出为准。
