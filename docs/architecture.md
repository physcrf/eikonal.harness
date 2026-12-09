# 架构一页纸

> 状态：2026-12-03 按 P7 当前形态重写。目标读者是新维护者：先读这一页，再按需进入
> [`native-architecture.md`](native-architecture.md)（七不变量）、[`image-deployment.md`](image-deployment.md)
> 与各系统文件头。数字以 [`../tools/stats.py`](../tools/stats.py) 与
> [`../tools/audit-native.py`](../tools/audit-native.py) 为准。

## 0. 定位

`eikonal.harness` 是 eikonal 编辑器的 **无宿主 agent 内核**：agent loop、工具注册与
执行、session/JSONL 持久化、LLM 适配、沙箱与权限。它不依赖 GUI；GUI 在 eikonal 仓
里，通过 `eikonal.chat.harness` 使用本仓。

- 平台：SBCL + Linux。
- 上游：TypeScript `deepseek-harness` 的语义参考；**不追 wire 兼容**。
- 两个入口：`eikonal.harness`（核心伞）与 `eikonal.harness.host`（只服务进程外
  客户端）。两把伞都是 `tools/generate-umbrellas.py` 的生成物。
- 运行时是 **`native/host`**：全仓只有这一套容器，没有第二套框架或兼容层。

## 1. 当前架构

```text
eikonal (GUI) → eikonal.chat.harness → eikonal.harness (core)
                                      ↘ eikonal.harness.host (browser/desktop/CLI)
```

| 层 | 系统 | 职责 |
|---|---|---|
| 部署 | `boot/delivery` | image toplevel、CLI、配置文件、debug policy 选择 |
| 组合根 | `boot/standard-driver`、`boot/minimal` | 标准 76 行 / 最小 17 行；行表是部署清单，直接 `mount-tree`。minimal 全量、两档全部组合行（minimal 17、host face 55、agent face 18、preset 1）均携带构造函数（RH3.1）；`define-hosted-service` 规则只保留给 extra-rows 追加行 |
| 回合 | `boot/turn` | 两档驱动共用的 `run-turn` 与预设合并 |
| 运行时 | `native/host` | context、服务注册表、parent/root 链、loader、事件总线、fiber/effect、logger、启动诊断 |
| 服务协议 | `native/service` | `define-service`、四个生命周期泛函、失败类与 recovery restart |
| 配置 | `native/config` | `defconfig`、schema 对象、CLOS 配置视图与校验 |
| wire codec | `native/session`、`native/tools`、`native/llm-deepseek`、`native/config` | 四个出口各自的 plist ↔ 对象 codec，没有独立的 wire 系统 |
| 业务 | `native/*` | agent、session、tools、fs、shell、terminal、llm、subagent、web、skill、schedule、goal、workflow、mcp 等 |
| 测试支撑 | `util/test-support`、`test-support/*` | `mount-test-plugin`、fixture 与测试 kit |

依赖方向自上而下，禁止反向：

```text
        ┌──────────────────────────────────────────────┐
  boot  │ 组合根：数据树 + image 入口                   │
        ├──────────────────────────────────────────────┤
 native │ host / service / config（CLOS+MOP）           │
        ├──────────────────────────────────────────────┤
  caps  │ fs / shell / terminal / llm wire / storage     │
        └──────────────────────────────────────────────┘
              ↑ 只有这里允许 plist（codec 内部）
```

`core/` 现在只剩 `scope`；`session/` 是 wire 格式迁移 codec；`util/` 是原生工具库。
其余业务目录都已是 `native/*` 的原生实现。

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

`boot.standard-driver:start` 挂 host face + preset 行；`boot.minimal:boot-tree`
挂最小档。进程宿主（socket/terminal）在 minimal 驱动/宿主层，不在核心。

`run-turn` 是同步入口；同一个系统里的 `start-turn` 是**加性**的非阻塞包装：它在
一条新线程上驱动同一个回合，返回 `turn-job`，`turn-job-wait` 给出与 `run-turn`
相同的三个值并重抛回合内的失败，`turn-job-cancel` 转调 `agent-cancel`。它不把
agent loop 变成并发对象——一个 agent 仍由调用方串行化——只把等待移出宿主线程。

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

- **工具体**由 `native/tools` 的 `define-tool` 生成：tool 类、args 类、`execute-tool`
  方法、decoder、宏展开期参数 predicate、constructor。生产工具全部是 typed；
  `define-tool (list …)` 只保留给测试/旧注册。
- **EXECUTION** 是 scheduler→pipeline→body 的唯一形状；工具 body 读
  `execution-signal` / `-agent` / `-name` / `-arguments`，不读 plist。
- `tools/result` / `tools/outcome` 是观察者边界，接收 `EXECUTION-TO-PLIST` 的 wire
  plist；`tools/pre-execute` / `execute` / `post-execute` 接收对象。
- 失败在边界投影成 `tool-result`；恢复用 `handler-bind` + restart（见
  [`recovery-policies.md`](recovery-policies.md)）。
- **每次 dispatch 都有 timeout 预算**（B3）：工具自己的 `timeout-ms` 优先；
  没声明的用 `timeout-policy` 的默认值（10 分钟），工具体仍按协作式 signal
  收尾/杀进程组；默认值设 NIL 才退回「不设 deadline」。

## 4. 四个 wire 出口

`plist` 只在四个出口合法出现（迁移期的详细规则见
[`history/plist-boundary.md`](history/2026-12-harness-history.tar.gz)；R1–R5 仍是评审准则）：

1. 工具结果：`tool-runtime-execute` ↔ `tool-result-to-plist` / `from-plist`。
2. 会话日志：JSONL 的 `encode-event` / `decode-event`。
3. LLM wire：provider 请求/响应。
4. 配置：settings/boot 的读入与 dump。

四个出口的 codec 在各自的 owner 系统里：`native/session`（事件）、`native/tools`
（tool-result）、`native/llm-deepseek`（provider wire）、`native/config`（配置）。
没有独立的 `native/wire` 系统。`fixtures/wire/` 的冻结字节由
`tools/wire-fixtures.lisp` 回放。其余内部协议传对象。
`agent/pre-step` 与 `tools/post-execute` 的 decision plist 是显式例外，见
[`decision-protocols.md`](decision-protocols.md)。

## 5. 并发

- **单写者**：context 树、服务激活、工具注册、session 日志写由 boot/driver 线程拥有。
- 工具 body 可在线程池并行；扇入端单线程，按模型序提交结果。
- 事件监听器表按 host context 的 fiber 所有权管理，跨线程写由调用方串行化。
- 取消是 `util/timeout` 的可轮询 signal，不是 `AbortSignal`。流式 HTTP 把请求的
  `:SIGNAL` 带到 transport，在每个 mailbox 等待点检查；中止时关闭响应流、回收
  reader 线程，并抛 `HTTP_REQUEST_ABORTED`（不包装成可重试的 transport failure）。
- 规则与已知不支持项见 [`concurrency-contract.md`](concurrency-contract.md)。

## 6. 服务、配置与生命周期

- 服务是 `define-service` 生成的 CLOS 类；依赖是构造参数（`:initarg`），
  `activate` / `deactivate` / `migrate-state` / `reload-service` 是泛型函数。
- 服务自己拥有的注册用 `disposable-service-mixin`：
  `(define-service ... (:mixins disposable-service-mixin) ...)`，`activate` 里通过
  `service-add-disposer` / `service-add-disposers` 记录；mixin 的 `activate :before`
  清空列表，`deactivate` 按 newest-first drain。需要额外 teardown 的方法在原来
  drain 的位置调用 `call-next-method`。
- 组合根（driver）持有 `native/host` 的 context；context 的哈希表就是服务表。
  loader 接受内存里的 Lisp 数据行，支持 group、`:inject`、`:provide`、patch 与
  hosted-service 构造规则；`write-tree-file` 只用于部署清单/diff，不在启动路径上。
- 配置用 `native/config` 的 `defconfig`：schema 对象 → 校验 → CLOS 视图，没有
  resolver 字符串。
- 插件 reload 显式走 `reload-service`；live session 的 `session-store` 身份由
  `boot/delivery/tests` 与 `tools/smoke-reload.lisp` 钉住。
- 规则：服务之间不通过 `context-get` 互取；需要宿主服务的 hosted rule 用
  `host-service`，tool body 用构造注入。`native/*/src` 仍有 2 处边界例外（见
  [`native-architecture.md`](native-architecture.md) §1.1）。

## 7. 部署

- prod image：`tools/build-image.sh --prod`，`save-lisp-and-die`，启动不读 ASDF、
  不编译；冷启动 232 ms（10 次 median，min 226/max 239；源码 warm-fasl
  6.7 s），80.6 MiB（84,488,632 bytes）。构建与 CLI 契约见
  [`image-deployment.md`](image-deployment.md)。
- dev image：`--dev`，构建机有 Slynk 时装进 image；默认 debug + hold。
- 配置优先级：命令行 > `--config` 单个 plist > 环境变量；`#.`/未知键拒绝。

## 8. 验证

```sh
HOME=/home/crf ./tools/nightly.sh           # 全量：/tests + scenario + audit + bench + 生成物检查
HOME=/home/crf ./tools/ci-test.sh           # /tests + wire fixtures + bench-native + image 构建探针
python3 tools/check-asd-coverage.py         # 每个 src 文件都在某个 system 里
python3 tools/generate-umbrellas.py --check # 伞表是否过期
python3 tools/check-port-shape.py           # RH3.0 分流清单与代码一致
python3 tools/check-doc-drift.py            # 文档链接与源码路径
HOME=/home/crf ./check-warnings.sh          # 空缓存构建两把伞，生产 WARNING=0
python3 tools/audit-native.py               # 七个不变量的可数观察面（只报告）
```

`tools/pre-commit.sh` 是秒级检查的唯一实现（doc-drift、umbrella、asd-coverage、
port-shape）；`tools/install-hooks.sh` 把它装成 git hook，`lefthook.yml` 只是
另一种投递方式。`tools/nightly.sh` 跑全量并把失败步骤列在最后一行。

本地全量包装器只对已知的 `terminal-bash` PTY flake 重试一次，不掩盖其它失败；
`tools/ci-install-quicklisp.sh` 与 `tools/quicklisp-dist.txt` 固定 Quicklisp 依赖。

## 9. 从哪里开始读

- 组合与行：`boot/standard-driver/src/tree.lisp`、`boot/minimal/src/tree.lisp`、
  `native/host/src/loader.lisp`。
- 新工具作者：`native/tools/src/tool.lisp` 的 `define-tool`，再看一个真实工具
  （`native/tool-bundle/src/tool-fs-read.lisp` 或 `native/tool-bundle/src/tool-bash-index.lisp`）。
- 改 agent loop：`native/agent-loop/src/agent.lisp`、`native/agent-loop/src/index.lisp`。
- 改持久化：`native/session-persistence-jsonl/src/format.lisp`、
  [`history/session-event-boundary.md`](history/2026-12-harness-history.tar.gz)（迁移期决定）。
- 改服务/生命周期：`native/service/src/service.lisp`、`native/host/src/lifecycle.lisp`。
- 大文件热点跑 `python3 tools/stats.py`（旧清单已归档为
  [`history/hotspots.md`](history/2026-12-harness-history.tar.gz)）。

## 10. 明确的非目标

流式、跨 Lisp 实现、跨 OS、上游 wire 兼容、GUI。见
[`README.md`](../README.md) 与 [`history/upstream-strategy.md`](history/2026-12-harness-history.tar.gz)。
