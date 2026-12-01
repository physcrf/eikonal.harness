# 架构一页纸

> 状态：2026-12-01 建立。目标读者是新维护者：先读这一页，再按需进入
> [`log.md`](../log.md)、[`concurrency-contract.md`](concurrency-contract.md) 与各系统
> 文件头。当前数字以 [`../tools/stats.py`](../tools/stats.py) 为准。

## 0. 定位

`eikonal.harness` 是 eikonal 编辑器的 **无宿主 agent 内核**：agent loop、工具注册与
执行、session/JSONL 持久化、LLM 适配、cordis 插件、schemastery 配置、沙箱与权限。
它不依赖 GUI；GUI 在 eikonal 仓里，通过 `eikonal.chat.harness` 使用本仓。

- 平台：SBCL + Linux。
- 上游：TypeScript `deepseek-harness` 的语义参考；**不追 wire 兼容**。
- 两个入口：`eikonal.harness`（核心，164 个系统）与
  `eikonal.harness.host`（只服务进程外客户端，6 个系统）。
- 两把伞都是 `tools/generate-umbrellas.py` 的生成物，不要手改。

## 1. 分层

```text
eikonal (GUI) → eikonal.chat.harness → eikonal.harness (core)
                                      ↘ eikonal.harness.host (browser/desktop/CLI)
```

core 内部从下到上大致是：

1. **vendor/framework**：`cordis`（service/plugin/fiber/event）、`schemastery`（配置
   schema）、`cosmokit`。它们是 foreign runtime，D2 探针后决定保留 service 容器。
2. **util**：JSON 值模型（jzon 读、自写）、timeout、spawn、threads、home-paths、
   atomic-write、output-retention、spill 等。
3. **llm**：`llm` 服务、provider adapter、deepseek 适配、token-meter、retry。
4. **core**：`agent`、`agent-loop`、`session`、`tools`、`system-prompt`、`scope`。
5. **业务服务**：session persistence/projection、compaction、fs、shell、terminal、
   web、skill、subagent、schedule、goal、workflow、mcp、lsp、ssh、acp 等。

依赖方向由各 `.asd` 声明；`core/*` 不应反向依赖业务目录。

## 2. 一次回合

`boot/turn` 是两档驱动共用的入口：

```text
run-turn(agent, prompt)
  → agent-followup
  → agent-loop step
      → system-prompt assemble
      → llm stream (synchronous round trip)
      → tool-call batch
      → session append (turn/step/tool events)
  → turn/end
```

`boot.standard-driver:start` 挂 host face + preset 行；
`boot.minimal` 挂最小档。进程宿主（socket/terminal）在 minimal-driver，不在核心。

## 3. 工具调用

```text
agent-loop
  → executor (native / PTC)
  → tool-runtime-execute
  → create-execution（铸一个 EXECUTION 对象）
  → tools/pre-execute waterfall → scheduler
  → tools/execute waterfall → tool body
  → tools/post-execute waterfall
  → materialize → tools/result / tools/outcome observers
```

- **工具体**由 `define-tool` 生成：tool 类、args 类、`execute-tool` 方法、decoder、
  宏展开期参数 predicate、constructor。生产工具全部是 typed；
  `define-tool (list …)` 只保留给测试/旧注册。
- **EXECUTION** 是 scheduler→pipeline→body 的唯一形状；工具 body 读
  `execution-signal` / `-agent` / `-name` / `-arguments`，不读 plist。
- `tools/result` / `tools/outcome` 是观察者边界，接收 `EXECUTION-TO-PLIST` 的 wire
  plist；`tools/pre-execute` / `execute` / `post-execute` 接收对象。
- 失败在边界投影成 `tool-result`；恢复用 `handler-bind` + restart（见
  [`recovery-policies.md`](recovery-policies.md)）。

## 4. 四个 wire 出口

`plist` 只在四个出口合法出现（[`plist-boundary.md`](plist-boundary.md)）：

1. 工具结果：`tool-runtime-execute` ↔ `tool-result-to-plist` / `from-plist`。
2. 会话日志：JSONL 的 `encode-event` / `decode-event`。
3. LLM wire：provider 请求/响应。
4. 配置：settings/boot 的读入与 dump。

其余内部协议应传对象。2026-12-01 后 `exec getf` 为 0；`decision getf` 仍有 44 处，
属于 `agent/pre-step` 与 `tools/post-execute` 两套**另外的** decision 形状，不是审批
decision（见 [`deepening-roadmap.md`](deepening-roadmap.md) D1 记录）。

## 5. 并发

- **单写者**：context 树、插件激活、工具注册、session 日志写由 boot/driver 线程拥有。
- 工具 body 可在线程池并行；扇入端单线程，按模型序提交结果。
- 只有 cordis 事件钩子表是 `:synchronized`；其它容器哈希表无锁，跨线程写需调用方串行化。
- 取消是 `util/timeout` 的可轮询 signal，不是 `AbortSignal`。
- 规则与已知不支持项见 [`concurrency-contract.md`](concurrency-contract.md)。

## 6. 插件与配置

- 服务用 `cordis:defservice`，生命周期插件用 `cordis:defplugin-class`；
  `:inject` 声明依赖，`activate` 注册 effects，dispose 自动撤回。
- 配置用 schemastery schema；插件 config 是 `:config`。
- 框架层约 7.7k 行，但被 61 个 service / 48 个插件类使用；**成本在用法面**。
- D2 探针测量了不用框架写工具的成本（[`native-probe.md`](native-probe.md)）：工具
  authoring 可降 58%，但注册/投影/生命周期未测，因此决定只换 schema/authoring 层，
  不重写 service 容器。

## 7. 验证

```sh
./run-tests.sh                              # 168 个 /tests 套件
./check-warnings.sh                         # 两把伞，生产 WARNING=0
python3 tools/generate-umbrellas.py --check # 伞表是否过期
python3 tools/stats.py                      # 只打印规模与协议面
```

CI 在 [`.github/workflows/ci.yml`](../.github/workflows/ci.yml)：SBCL 2.6.0 +
pinned Quicklisp（`tools/quicklisp-dist.txt`）+ 全量测试 + 零 warning + 伞表检查。
`tools/ci-test.sh` 只对已知的 `terminal-bash` PTY flake 做一次重试，不掩盖其它失败。

## 8. 从哪里开始读

- 新工具作者：`core/tools/src/tool.lisp` 的 `define-tool`，再看一个真实工具
  （`fs/tool-fs/src/read.lisp` 或 `shell/tool-bash/src/index.lisp`）。
- 改 agent loop：`core/agent-loop/src/agent.lisp`、`core/agent-loop/src/index.lisp`。
- 改持久化：`session/session-persistence-jsonl/src/format.lisp`、
  `docs/session-event-boundary.md`。
- 改插件：`cordis/src/registry.lisp`、`cordis/src/service.lisp`、一个
  `defplugin-class` 实例。
- 大文件热点见 [`hotspots.md`](hotspots.md)。
- 三套 decision 的边界见 [`decision-protocols.md`](decision-protocols.md)。

## 9. 明确的非目标

流式、跨 Lisp 实现、跨 OS、上游 wire 兼容、GUI。见
[`README.md`](../README.md) 与 [`upstream-strategy.md`](upstream-strategy.md)。
