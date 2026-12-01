# 切片 3（messages）：typed message / provider codec

> 状态：**完成（2026-11-07）**。M0 协议、M1 DeepSeek 入口、M2a 生产调用点、
> M2b 构造器对象化、M2c 流式 chunk 全部落地；五个 create-* 都答 typed message，
> `create-message` / `create-tool-message` 保留为 wire 内部构造器。对应
> [`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.4 切片 3；
> 数值出口见 [`plist-boundary.md`](plist-boundary.md) §5。
> 消息 payload 的类型化是切片 2 events 之后的第一步；工具值与事件信封已经在 M0–M3/E0–E3 完成。

## 0. 一句话

消息现在是 plist 加一组 `getf` accessor；先立 `message` 类与 `encode-message`/`decode-message`，
让 DeepSeek 的编解码在边界上接对象，wire JSON 一个字节不变。

## 1. 现状

- 形状：`(:id "uuid" :role :user :content (BLOCK…) :source SOURCE)`；`:tool` 另有
  `:tool-call-id` 和可选 `:is-error`（`message.lisp` 文件头有完整词表）。
- 构造器（已完成）：`create-user-message` / `create-assistant-message` /
  `create-system-message` / `create-developer-message` /
  `create-tool-result-message` 全部返回 typed message；detachment 仍由
  `create-message` / `create-tool-message` 的 wire 步骤完成。
- 读取：`message-id/role/content/source` 等 `defun` + `getf`；直接 `getf message` 的调用点
  在 llm / agent-loop 约 37 处。
- provider：DeepSeek 的 `chat-*` 与 `messages-*` 两套 adapter 自己把 message plist 编成
  provider JSON，边界上还有 replay state。
- 棘轮基线：`llm/` **950 getf / 395 plist**。

## 2. 目标协议

```text
message                 id / role / content / source / tool-call-id / is-error / raw
user-message            角色子类
system-message
assistant-message
developer-message
tool-result-message
raw-message             未知 role，原 plist 保留

message-id / message-role / message-content / message-source   泛型：
  对象读槽，plist 默认方法读 getf（现有调用零改动）
message-tool-call-id / message-is-error                        同上
decode-message (plist)  → 对象；未知 role → raw-message
encode-message (object) → 源 plist 或按构造器顺序重建
```

- M0 已完成：`typed-message.lisp`、六个类、accessor 泛型、codec、5 个往返测试。
- `encode-message` 是 LLM wire 出口：plist 预算 395 → 401 按 §5 的出口例外登记。
- provider 只负责自己的 JSON：`encode-message` 产出 provider-neutral plist，
  DeepSeek 的 adapter 再把 plist 编成 `messages`/`chat` 的 wire 形状；反过来先解 provider
  JSON 到 neutral plist，再 `decode-message`。

## 3. 分步

1. **M0 协议**——已完成（2026-11-06）：类、accessor 泛型、`decode-message`/`encode-message`、
   5 个测试；生产路径零迁移。
2. **M1 DeepSeek 入口**——已完成（2026-11-06）：`chat-serialize` 的
   `serialize-messages` / `serialize-messages-with-images` 与 `messages-serialize`
   在历史循环入口 `decode-message`；`%message-blocks` 的 tool 分支改读
   `message-tool-call-id` / `message-is-error`。provider JSON 形状不变。
   DeepSeek 套件 622 checks 0/0；`llm/` getf 950 → 947。
3. **M2a accessor 迁移**——已完成（2026-11-06）：`llm/llm/src/{message,tool-updates}.lisp`
   与 `core/session/src/{envelope,tool-history,surface}.lisp` 的生产 `(getf message …)`
   全部改 `message-id/role/content/source/tool-call-id/is-error`；`message-role` 等泛型
   对 plist 仍然工作。`llm/` getf 947 → 939，`core/session/` 169 → 155。
4. **M2b 构造器对象化**——**进行中**。切片 4 的 P3 已让三类消息事件接 typed payload，
   现在：
   - 第一步（2026-11-06）已完成：`make-user-message` / `make-developer-message` /
     `make-assistant-message` / `make-system-message` / `make-tool-result-message`
     对象构造器（以 detached wire 为 raw），agent 的 assistant 路径改用
     `make-assistant-message`。llm 755 checks 0/0。
   - 第二步（2026-11-06）已完成：`encode-message` 增加非 message 的直通方法；
     `%inbox-mutate` 在写 `:agent/inbox/spliced` 前对 inserted 逐条 `encode-message`，
     所以 `agent-followup` / `agent-steer` / `agent-inject` 可以直接收 typed message，
     inbox 与事件仍是 wire。agent 套件 2446 checks 0/0。
   - 第三步（2026-11-06）已完成：`llm-prepare-call` 与 `llm-stream` 入口用
     `%normalize-request-messages` 把 typed message 编成 wire；请求 waterfall、
     adapter、`%for-adapter` 仍只见 plist。llm 758 checks 0/0。
   - 第四步（2026-11-06）已完成：`%wire-event-data` 在 `session-append` 里成对/向量
     递归走一遍，把 data 内嵌的 typed message 编成 wire；环检测让既有「拒绝不可序列化
     数据」的测试仍走快照失败而不是栈溢出。working-directory 的 notice 与
     session-title-llm 的请求消息改用 `make-user-message`（notice 的 decision 形状仍
     是 plist，model-selection 暂不迁）。WD 39、TITLE 57、agent-core 103 checks 0/0。
   - 第五步（2026-11-06）已完成：`%message-with-field` 让 `%plist-set` / `%plist-put`
     对 typed message 生成新实例（丢弃 source）；`freeze-message` 对对象答回自身；
     `project-files-to-text` / `project-offloaded-images` / `project-images-for-text-model`
     因此可接对象。llm 763 checks 0/0。
   - **`create-tool-result-message` 已翻转为对象**（2026-11-07）：
     `create-tool-message` 仍是 wire，结果构造器返回 typed 对象；batch 的
     `tool-result-event` 与 session 测试的 raw event 构造都改用
     `encode-message`。
   - **`create-assistant-message` 已翻转为对象**（2026-11-07）：session 测试的
     assistant 事件构造统一 `encode-message`；llm/agent/agent-core 无需改动。
   - **`create-system-message` 已翻转为对象**（2026-11-07）：session 与 agent-loop
     测试的 system 事件/期望统一 `encode-message`；llm 无需改动。
   - **`create-user-message` 与 `create-developer-message` 已翻转为对象**
     （2026-11-07）：session/agent/subagent/presets/core-tools 的测试 helper 与
     raw event 构造统一 `encode-message`；model-selection notice 与 PTC context
     在跨 waterfall 前显式 encode。
   - **M2b 构造器翻转完成**：`create-user-message` / `create-assistant-message` /
     `create-system-message` / `create-developer-message` /
     `create-tool-result-message` 都答 typed 对象；`create-message` /
     `create-tool-message` 保留为 wire 内部构造器（`create-tool-result-message`
     在其上 decode）。
   - 第六步（2026-11-06）：尝试翻转 `create-message`/`create-assistant-message` 后
     回退——session/agent 的 seed、adoption、validation 仍按 plist 断言，一次翻转
     会牵动十几个套件。保留的成果是 seed 路径的 `%wire-event-data` 走查，以及
     `%tree-has-message-p` 的「无消息树保持身份」优化（否则 seed 的 `eq` 断言会失败）。
5. **M2c 流式 chunk**——已完成（2026-11-06）：`typed-stream.lisp` 给七个 streaming
   成员立类，`decode-stream-chunk` 在 `assembler-push` 入口解一次；`stream-chunk-*`
   accessor 改泛型（plist 默认方法保留）。已知 tag 之外落 `raw-stream-chunk`。
   `encode-stream-chunk` 暂只答回源 plist（adapter 仍生产 wire plist），所以 llm/
   的 plist 预算不变。llm 套件 735 checks 0/0。
4. **M3 agent-loop / session**：消息历史的折叠与持久化只在边界 `encode-message`。

M1 与 M2 不同时做：M1 改 provider 边界，M2 改全仓调用点，混在一起回归面太大。

## 4. 文件所有权

| 文件 | 动作 |
|---|---|
| `llm/llm/src/typed-message.lisp`（新） | 类、accessor 方法、codec |
| `llm/llm/src/message.lisp` | M0 已把四个 accessor 改泛型；M2 构造器 |
| `llm/llm-deepseek/src/{chat,messages}-*.lisp` | M1 的 provider 边界 |
| `core/agent-loop/src/*`、`session/*` | M3 |
| `llm/llm/tests/typed-message.lisp`（新） | 往返、未知 role、request-only 输入 |

## 5. 出口

- `decode-message`/`encode-message` 对全量 5 种 role 逐字节往返；未知 role 原样保留。
- DeepSeek `chat-*` 与 `messages-*` 两套 suite 全绿，请求/响应 wire 快照不变。
- `llm/` 的 getf 在 M2 后才允许下降；plist 预算只按出口例外上调一次（M0 的 codec）。
- M2 完成后 `grep '(getf message'` 在 llm / agent-loop / agent 为 0 ✅
  （message.lisp 的 plist 默认方法改用 `json-object-field`）。

## 6. 不做什么

- 不重写 DeepSeek 的 provider JSON 形状；只换它和 neutral 层之间的边界。
- 不把 content block 也类化（属于同一切片的后续窗口，先做 envelope）。
- 不把 replay state 变成对象；它是 adapter 私有的 JSON。
- 不动 KEEP 桶的 `llm-deepseek` 传输代码，只动 message 编解码的入口。
