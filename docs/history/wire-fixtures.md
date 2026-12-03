# Wire fixtures：冻结四个出口的字节

> 状态：P0 收尾（2026-12-01）。配套 [`native-architecture.md`](native-architecture.md)
> 的 I1 与 [`migration-playbook.md`](migration-playbook.md) §2.1。
> 记录与回放：`tools/wire-fixtures.lisp`；样本在 `fixtures/wire/`。

## 0. 一句话

在动任何表示层之前，先把每个出口**今天**吐出的字节钉住：7 条 fixture，改变任一
字节就是 wire 变更，必须走 `session-format-*` 迁移 codec，而不是重新录制。

## 1. 冻结了什么

| fixture | 出口 | 覆盖 |
|---|---|---|
| `event-user-message.json` | event / JSONL | 带 payload 的消息事件（`user/message`，固定 id 保证可复现） |
| `event-tool-call.json` | event / JSONL | 工具调用事件（turn/step/call-id/name/arguments） |
| `event-turn-start.json` | event / JSONL | 最小事件（只有一个必填 slot） |
| `event-turn-end.json` | event / JSONL | 带 reason 的事件 |
| `event-unknown-type.json` | event / JSONL | 本 build 不认识的类型：必须原样透传 |
| `tool-result-success.json` | tool-result | 成功结果的 plist 与 key 顺序 |
| `tool-result-error.json` | tool-result | 失败结果 + 结构化 error |

还没冻结：LLM provider 请求/响应、session header、config schema。前两者随 P2 的
provider 切片补，config 随 P1 的 `native.config` 补。

## 2. 每个 fixture 验三件事

`tools/wire-fixtures.lisp` 的 check 模式对每条样本做：

1. **新鲜编码**：用构造函数重建样本，编码出的文本必须与文件逐字节相同
   （编码器没有改形状或 key 顺序）；
2. **往返**：文件 → JSON 解析 → 归一化成内存 wire（keyword key、keyword `:type`）
   → `decode-event` / `tool-result-from-plist` → 再编码，必须与文件相同；
3. **类型**：event 样本解码后必须是期望的类（`user-message-event`、`raw-session-event`
   等），防止 decoder 表回归成“全部走 raw”。

## 3. 怎么跑

```sh
# 回放（默认）：任何不一致退出码 1
HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/wire-fixtures.lisp

# 录制：只在**确认 wire 变更**后使用，并人工 review diff
WIRE_FIXTURES=record HOME=$PWD/.scratch-home \
  sbcl --non-interactive --load tools/wire-fixtures.lisp
```

输出每条一行 `ok <name>`，最后一行 `WIRE-FIXTURES ok (7 samples)`。

## 4. 重录的规则

- 重录不是刷新快照，是**声明 wire 变了**。提交信息要写清哪个出口、哪个字段、
  为什么。
- 如果变的是本仓的历史格式，必须同时写 `session-format-*` 迁移 codec 与旧日志
  往返测试；fixture 只是新格式的钉子，不是替代品。
- 如果只是 key 顺序变了，也算变更：JSONL 的字节序是 durable 契约的一部分。

## 4.1 原生回放

`native/wire` 的测试把同一批 fixture 再跑一遍，但走的是原生出口对象
（`encode-wire` / `decode-wire`）：`:event` 与 `:tool-result` 必须逐字节复现
文件内容。两条独立路径（`tools/wire-fixtures.lisp` 与 `native.wire/tests`）
钉同一份字节，任何一条改了口径都会红。

## 5. 局限

- fixture 由公开构造函数构造，不是从真实会话日志抓的样本；形状是真实的，但不是
  “线上流量”。P2 的回放夹具会补录制样本。
- 目前只覆盖 event 与 tool-result 两个出口；LLM 与 config 的字节尚未钉住。
- 没有接进 `run-tests.sh`：它是独立脚本，P2 起并入测试套件（届时需要新增一个
  `/tests` 系统并重新生成伞表）。
