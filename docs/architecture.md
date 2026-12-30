# 架构一页纸

> 状态：2026-12-03 按 P7 形态重写；2026-12-17 清理历史指向；2026-12-20 对齐文档检查说明；2026-12-30 对齐 agent runner 写归属与回合提交模型。目标读者是新维护者：
> 先读这一页，再按需进入 [`native-architecture.md`](native-architecture.md)（七不变量）、
> [`image-deployment.md`](image-deployment.md) 与各系统文件头。数字以
> [`../tools/stats.py`](../tools/stats.py) 与 [`../tools/audit-native.py`](../tools/audit-native.py) 为准。

## 0. 定位

`eikonal.harness` 是 eikonal 编辑器的**无宿主 agent 内核**：agent loop、工具注册与
执行、session/JSONL 持久化、LLM 适配、沙箱与权限。它不依赖 GUI；GUI 在 eikonal 仓，
通过 `eikonal.chat.harness` 使用本仓。平台是 SBCL + Linux；上游 TypeScript
`deepseek-harness` 是语义参考，**不追 wire 兼容**。两个入口是 `eikonal.harness`（核心
伞）与 `eikonal.harness.host`（进程外客户端），都是 `tools/generate-umbrellas.py` 的
生成物。运行时是 **`native/host`**，全仓只有这一套容器。

## 1. 当前架构

| 层 | 系统 | 职责 |
|---|---|---|
| 部署 | `boot/delivery` | image toplevel、CLI、配置文件、debug policy 选择 |
| 组合根 | `boot/standard-driver`、`boot/minimal` | 标准 76 行 / 最小 17 行；行表是部署清单，直接 `mount-tree`（组合行带构造函数，RH3.1） |
| 回合 | `boot/turn` | 两档驱动共用的 `run-turn` 与预设合并 |
| 运行时 | `native/host` | context、服务注册表、loader、事件总线、fiber/effect、logger |
| 服务协议 | `native/service` | `define-service`、四生命周期泛函、失败类与 recovery restart |
| 配置 | `native/config` | `defconfig`、schema 对象、CLOS 配置视图与校验 |
| wire codec | `native/session`、`native/tools`、`native/llm-deepseek`、`native/config` | 四出口各自的 plist ↔ 对象 codec，没有独立 wire 系统 |
| 业务 | `native/*` | agent、session、tools、tool-bundle、commands、fs、shell、llm、subagent、web、skill、goal、workflow 等 |
| 模块清单 | `native/*` | 全部模块目录（数量与清单见 [`facts.sexp`](facts.sexp) 的 `:native-modules`，由 `tools/report.lisp` 生成）：`agent`、`agent-loop`、`agent-preset-registry`、`attachment`、`commands`、`compaction-basic`、`config`、`credentials`、`fs`、`goal`、`host`、`jobs`、`llm`、`llm-deepseek`、`metrics`、`sandbox`、`service`、`session`、`session-persistence`、`session-persistence-jsonl`、`session-projection`、`session-query`、`session-title`、`settings`、`shell`、`skill`、`spill`、`storage`、`subagent`、`subprocess`、`system-prompt`、`token-meter`、`tool-bundle`、`tools`、`user-approval`、`web`、`workflow`、`workspace` |
| 测试支撑 | `util/test-support`、`test-support/*` | `mount-test-plugin`、fixture 与测试 kit |

GUI 通过 `eikonal.chat.harness` 使用 core，host 伞服务 browser/desktop/CLI。依赖方向
自上而下：`boot`（数据树 + image 入口）→ `native`（host / service / config）→ `caps`
（fs / shell / llm wire / storage）；**只有 codec 内部允许 plist**。`core/` 只剩
`scope`；`session/` 是 wire 格式迁移 codec；`util/` 是原生工具库。

## 2. 一次回合

`run-turn`（`boot/turn`）是两档驱动共用的同步入口：`agent-followup` → `agent-loop`
step（system-prompt assemble → 同步 LLM 往返 → tool-call batch → session append）→
`turn/end`。`boot.standard-driver:start` 挂 host face + preset 行；`boot.minimal:boot-tree`
挂最小档；进程宿主（socket/terminal）在 minimal 驱动/宿主层，不在核心。

同系统的 `start-turn` 是**加性**非阻塞入口：把回合提交到该 agent 自己的 runner 线程
（没有 runner 时先建一个并复用），返回 `turn-job`；`turn-job-wait` 给出与 `run-turn`
相同的三个值并重抛回合内失败，`turn-job-cancel` 转调 `agent-cancel`。同一 agent 的
回合由 runner 的命令邮箱串行化，不需要调用方串行化；`run-turn` 是同一路径的同步等待。

## 3. 工具调用

`agent-loop` → executor（native / PTC）→ `tool-runtime-execute` → `create-execution`
（铸 EXECUTION 对象）→ `tools/pre-execute` waterfall → scheduler → `tools/execute`
waterfall → tool body → `tools/post-execute` waterfall → `tools/result` /
`tools/outcome` observers。

- **工具体**由 `define-tool` 生成：tool 类、args 类、`execute-tool` 方法、decoder、宏
  展开期参数 predicate、constructor。生产工具全部 typed；`define-tool (list …)` 只留给
  测试/旧注册。
- **EXECUTION** 是 scheduler→pipeline→body 的唯一形状；工具 body 读
  `execution-signal` / `-agent` / `-name` / `-arguments`，不读 plist。
- `tools/result` / `tools/outcome` 是观察者边界，接收 `EXECUTION-TO-PLIST` 的 wire
  plist；`tools/pre-execute` / `execute` / `post-execute` 接收对象。
- 失败在边界投影成 `tool-result`；恢复用 `handler-bind` + restart（见
  [`recovery-policies.md`](recovery-policies.md)）。
- **每次 dispatch 都有 timeout 预算**：工具自己的 `timeout-ms` 优先，否则用
  `timeout-policy` 默认值（10 分钟）；默认值设 NIL 才退回“不设 deadline”。

## 4. 四个 wire 出口

`plist` 只在四个出口合法出现：工具结果（`tool-result-to-plist` / `from-plist`）、
会话日志（`encode-event` / `decode-event`）、LLM wire（provider 请求/响应）、配置
（settings/boot 读入与 dump）。codec 在各自 owner 系统：`native/session`、
`native/tools`、`native/llm-deepseek`、`native/config`；没有独立的 `native/wire` 系统。
`fixtures/wire/` 的冻结字节由 `tools/wire-fixtures.lisp` 回放。`agent/pre-step` 与
`tools/post-execute` 的 decision plist 是显式例外，见
[`decision-protocols.md`](decision-protocols.md)。

## 5. 并发

**单写者**：context 树、服务激活、工具注册由 boot/driver 线程拥有；每个 agent 的
session 日志写由该 agent 的 runner 线程拥有（回合经该线程的命令邮箱串行提交，见
[`agent-thread.md`](agent-thread.md)）；工具 body 可在线程池并行，扇入端单线程、按
模型序提交结果；事件监听器表按 host context 的 fiber 所有权管理。取消是
`util/timeout` 的可轮询 signal，不是 `AbortSignal`；流式 HTTP 在每个 mailbox 等待点
检查，中止时关闭响应流、回收 reader 线程并抛 `HTTP_REQUEST_ABORTED`。规则与已知
不支持项见 [`concurrency-contract.md`](concurrency-contract.md)。

## 6. 服务、配置与生命周期

服务是 `define-service` 生成的 CLOS 类；依赖是构造参数（`:initarg`），`activate` /
`deactivate` / `migrate-state` / `reload-service` 是泛型函数。服务自己拥有的注册用
`disposable-service-mixin`：`activate` 里通过 `service-add-disposer(s)` 记录，`activate
:before` 清空列表，`deactivate` 按 newest-first drain。组合根持有 `native/host` 的
context；context 的哈希表就是服务表。loader 接受内存里的 Lisp 数据行，支持 group、
`:inject`、`:provide`、patch 与 hosted-service 构造规则。配置用 `defconfig`（schema
对象 → 校验 → CLOS 视图）；插件 reload 显式走 `reload-service`。规则：服务之间不通过
`context-get` 互取；需要宿主服务的 hosted rule 用 `host-service`，tool body 用构造
注入。`native/*/src` 仍有 2 处边界例外（见
[`native-architecture.md`](native-architecture.md) §1.1）。

## 7. 部署与验证

prod image：`tools/build-image.sh --prod`，`save-lisp-and-die`，启动不读 ASDF、不编译；
冷启动 232 ms，体积 80.6 MiB。dev image：`--dev`，构建机有 Slynk 时装进 image，默认
debug + hold。配置优先级：命令行 > `--config` 单个 plist > 环境变量；`#.`/未知键拒绝。
契约见 [`image-deployment.md`](image-deployment.md)。

```sh
HOME=/home/crf ./tools/ci-test.sh           # /tests + wire fixtures + bench-native + warnings + doc-drift + image 探针
HOME=/home/crf ./tools/nightly.sh           # 全量：/tests + scenario + audit + bench + 生成物检查
python3 tools/check-doc-drift.py            # 文档链接、源码路径与生成计数
HOME=/home/crf ./check-warnings.sh          # 生产 WARNING=0
python3 tools/audit-native.py               # 七不变量的可数观察面（只报告）
```

秒级检查的其余入口（asd-coverage、伞表、port-shape）在 `tools/pre-commit.sh`；本地
全量包装器只对已知的 `terminal-bash` PTY flake 重试一次。

## 8. 从哪里开始读与非目标

组合与行看 `boot/standard-driver/src/tree.lisp`、`boot/minimal/src/tree.lisp`、
`native/host/src/loader.lisp`；新工具从 `native/tools/src/tool.lisp` 的 `define-tool`
看起，样板在 `native/tool-bundle/src/tool-fs-read.lisp`；改 agent loop / 持久化 / 服务看
`native/agent-loop/src/agent.lisp`、`native/session-persistence-jsonl/src/format.lisp`、
`native/service/src/service.lisp`、`native/host/src/lifecycle.lisp`；大文件热点跑
`python3 tools/stats.py`。非目标：流式、跨 Lisp 实现、跨 OS、上游 wire 兼容、GUI。
