# 可观测性（HA1.6）

> 状态：第一段（2026-12-29）。host logger 的可插拔 sink 已能通过
> standard/minimal driver 的启动配置暴露，日志渲染文本按会话写端同一规则脱敏；
> 结构化指标 sink、工具延迟聚合与 prompt/tool/model 版本标签留待后续。

## 0. 一句话

日志走 host logger 的 sink，指标另设结构化 sink；两者都只能看到脱敏后的文本或
派生字段，不把原始密钥写进遥测。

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

## 2. 现有会话遥测面

这些已经在 durable 会话里，日志/指标 sink 不能替代它们：

- `:request/header`：模型请求的 `config` 与 `tools` 规范，可用于还原工具集合与
  模型配置。
- `:request/context`：provider、model、context-window、system-prompt-update。
- `:assistant/message`：`usage`（input/output/cache read/write）。
- `:tool/call` / `:tool/result`：工具名、参数、结果与错误。

## 3. HA1.6 余项

- **结构化 metrics sink**：当前只有日志 sink；还需要一个接收 turn/tool/model
  数值记录的接口，而不是把指标拼成日志文本。
- **工具延迟**：现有 session 事件没有 wall-clock 延迟字段；需要显式计时（或在
  sink 侧按事件时间派生，但要与 durable 时钟区分）。
- **prompt/tool/model 版本标签**：现有 header/tools/context 足以重建请求形态，
  但还没有独立、可跨版本比较的版本号；若要长期聚合，需要定义标签。
- **指标导出**：先保持本机 pluggable sink；OpenTelemetry 等服务化后端以后单独
  决定，不绑进标准树。
- **脱敏**：日志文本已覆盖；未来 metrics 字段必须只含派生数值与脱敏标签，不带
  raw args 或工具内容。

## 4. 验证

- host logger 测试覆盖 level/threshold、sink 与凭据文本脱敏。
- standard/minimal driver 测试覆盖 sink 配置、threshold 过滤、脱敏文本与非法配置
  拒绝。具体数量以 `make test` / 驱动套件当前输出为准。
