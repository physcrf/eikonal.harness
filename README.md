# eikonal.harness

DeepSeek Harness 无宿主核心的 Common Lisp 重写：agent loop、工具注册与执行、会话与
JSONL 持久化、LLM 适配、原生 host 运行时（context / loader / 生命周期）、原生配置
schema、沙箱与权限，以及 prod/dev image。它是 eikonal 编辑器的 agent 内核；上游是
TypeScript 的 `deepseek-harness`（分叉点 `dsh-0.2.2-alpha.2-351`）。

**当前没有 Cordis、Cordis-loader、Schemastery 或 `native.compat`。** 服务、配置、
loader 与事件都跑在本仓的 `native/host` 上；下面一节是当前结构，迁移史见
[`docs/history/`](docs/history/README.md)，当前文档入口是
[`docs/README.md`](docs/README.md)。

## 平台支持

**只支持 SBCL + Linux。** 这不是暂未测试，而是明确的范围：

- **实现**：SBCL only。生产代码有 500+ 处 `sb-*`（线程、PTY、posix、计时器），
  没有 reader conditional 兜底；CCL / ECL / CLISP 不支持。测试基线 SBCL 2.6。
- **系统**：Linux only。沙箱只有 bubblewrap 一档（`sandbox-local`），没有
  seatbelt / landlock / Windows 路径；`MULTI-OS-SHELL.md` 是可行性设计，不是支持声明。
- 依赖面同样钉在 Linux：`/proc`、PTY、`bwrap`、`setsid`。

## 当前架构

| 层 | 位置 | 职责 |
|---|---|---|
| 部署 | `boot/delivery/` | CLI 与配置文件、`save-lisp-and-die` 入口、debug policy 选择 |
| 组合根 | `boot/standard-driver/`、`boot/minimal/` | 标准 76 行树 / 最小 17 行树；树是 Lisp 数据，由 host loader 挂载 |
| 回合 | `boot/turn/` | 两档驱动共用的 `run-turn` |
| 运行时 | `native/host/` | host context：服务注册表、parent/root 链、Lisp 数据 loader、事件总线、fiber/effect、logger、启动诊断 |
| 服务协议 | `native/service/` | `define-service`、`activate` / `deactivate` / `migrate-state` / `reload-service`、失败与 recovery restart |
| 配置 | `native/config/` | `defconfig`、schema 对象、CLOS 配置视图与校验 |
| wire | `native/wire/` | 四个出口（tool-result、event/JSONL、LLM、config）的具名对象与 codec |
| 业务 | `native/*/` | `native/*/` 模块目录（数量与系统/文件数见 [`docs/facts.sexp`](docs/facts.sexp)，由 `tools/report.lisp` 从 ASDF 生成）：agent、session、tools、fs、shell、terminal、llm、subagent、web、skill、schedule、goal、workflow、mcp 等 |
| 测试支撑 | `util/test-support/`、`test-support/*/` | `mount-test-plugin`、fixture 与测试 kit |

读代码的顺序：本表 → [`docs/architecture.md`](docs/architecture.md)（一页纸）→
[`docs/native-architecture.md`](docs/native-architecture.md)（七不变量）→
[`docs/image-deployment.md`](docs/image-deployment.md)（部署）。
`core/` 现在只剩 `scope`；`session/`、`util/`、`fs/` 等目录里是格式转换或原生工具，
不再是并行运行时。

## 加载与验证

```lisp
(asdf:load-system "eikonal.harness")       ; 无宿主核心，不拉 /tests
(asdf:load-system "eikonal.harness.host")  ; 服务进程外客户端的宿主层
```

```sh
HOME=/home/crf ./run-tests.sh              # 118 个 /tests 套件（2026-12-08；含 RF1.2 重新接回的 5 个）
HOME=/home/crf ./tools/ci-test.sh           # 上面这些 + wire fixtures + bench-native + image 构建探针
HOME=/home/crf ./check-warnings.sh          # 空缓存构建两把伞；生产 WARNING 目标为 0
python3 tools/check-asd-coverage.py         # 每个 src 文件都在某个 system 里
python3 tools/check-doc-drift.py            # 文档链接与源码路径必须能落地（历史目录除外）
python3 tools/generate-umbrellas.py --check # 伞表是否过期
python3 tools/audit-native.py               # 七不变量的可数观察面（只报告）
python3 tools/stats.py                      # 系统数 / 行数 / getf / 大文件（只是打印）
```

本地可复跑的全量包装器是 [`tools/ci-test.sh`](tools/ci-test.sh)：先跑全量，只对
已知的 `terminal-bash` PTY flake 重试一次，不掩盖其它失败；全绿后回放
`fixtures/wire/`、跑 `tools/bench-native.lisp`（超预算 exit 1），再由
`tools/gate-image.sh` 跑 prod image 探针（启动与体积预算；失败是证据，不是合并
门禁；受限机器用 `CI_SKIP_IMAGE=1` 跳过）。没有托管 CI，也不设行数预算。

RH1 重规划（2026-12）见 [`docs/replan-2026-12.md`](docs/replan-2026-12.md)：
冻结基线、回合事务、收窄 API、活上下文与信任边界；评测骨架在
[`eval/README.md`](eval/README.md)。

**验证哲学**：harness 是库，这套全量套件是**证据/探针**（ported semantics 还在不在），
不是提交/合并门禁；红了先修、记账或删，不要为了绿放宽断言。编辑器一侧更严格：
[`eikonal/documentation/no-gates.md`](../eikonal/documentation/no-gates.md) 明确不设任何
检查门禁，验收靠活窗口使用。两边共享同一条口径——检查是信息，不是判决。
`tools/ci-install-quicklisp.sh`、
[`tools/quicklisp-dist.txt`](tools/quicklisp-dist.txt) 与
[`tools/ci-setup.lisp`](tools/ci-setup.lisp) 固定本地 Quicklisp 与依赖。

## 非目标

- **事件循环 / 异步回合**：没有事件循环，`run-turn` 同步跑到回合结束。provider 的
  SSE 分片经 adapter 的 `:on-chunk` 变成 `:agent/assistant-stream` 事件，宿主可以在
  回合进行中重绘（逐字输出已可用）；缺的是非阻塞的回合句柄与并行会话，取消/并发
  仍由宿主线程自己管。
- **跨 Lisp 实现 / 跨操作系统**：见上。
- **兼容上游**：不追 dsh 的会话/工具结果格式，也不拿它做 golden fixture；
  上游只作为语义参考（迁移期的 [`upstream-strategy.md`](docs/history/2026-12-harness-history.tar.gz) §6）。

## 结构

主体在 `native/`：每个 ASDF system 一个目录（`native/<name>/`），自带 `.asd`、
`package.lisp`、`src/` 与 FiveAM 套件。`boot/` 只有四个组合根（delivery、
standard-driver、minimal、turn）；`util/` 是原生工具库；`session/` 是 wire 格式
迁移 codec；`core/` 只剩 `scope`；`test-support/` 是跨系统的测试 kit。两把伞由
`tools/generate-umbrellas.py` 生成，不要手改。

## 文档

完整索引（按“架构 → 契约 → 操作”排序）见 [`docs/README.md`](docs/README.md)。

**架构**

- [`docs/architecture.md`](docs/architecture.md)：一页纸架构与阅读路径
- [`docs/native-architecture.md`](docs/native-architecture.md)：Lisp 化的终态（七个不变量）
- [`docs/native-roadmap.md`](docs/native-roadmap.md)：P0–P7 的阶段与完成证据，P8 语义加固的计划
- [`docs/migration-playbook.md`](docs/migration-playbook.md)：当前形态下的纵切/加行配方

**契约**

- [`docs/condition-outcome.md`](docs/condition-outcome.md)：condition / tool-result / outcome 三层
- [`docs/condition-protocol.md`](docs/condition-protocol.md)：`handler-case` 边界与 restart 约定
- [`docs/recovery-policies.md`](docs/recovery-policies.md)：restart 的生产用户与策略表
- [`docs/error-projection.md`](docs/error-projection.md)：条件家族 → code → 出口
- [`docs/decision-protocols.md`](docs/decision-protocols.md)：三套 decision 的边界决定
- [`docs/concurrency-contract.md`](docs/concurrency-contract.md)：单写者、锁与快照读
- [`docs/type-conventions.md`](docs/type-conventions.md)：`deftype` / `ftype` / 热循环声明
- [`docs/package-api.md`](docs/package-api.md)：生产只用导出符号，测试可白盒
- [`docs/platform-contract.md`](docs/platform-contract.md)：跨仓平台契约与四档动作空间

**操作**

- [`docs/image-deployment.md`](docs/image-deployment.md)：prod/dev image、CLI、配置与热更新
- [`docs/debug-policy.md`](docs/debug-policy.md)：`DSH_DEBUG` 与可选 Slynk
- [`docs/bench-baseline.md`](docs/bench-baseline.md)：行为基线与热路径预算

**生成物与历史**

- [`docs/handler-case-inventory.md`](docs/handler-case-inventory.md) / [`docs/handler-case-inventory.tsv`](docs/handler-case-inventory.tsv)：handler 分桶清单（`tools/classify-handler-case.py` 生成）
- [`docs/capabilities.sexp`](docs/capabilities.sexp)：`tools/export-capabilities.lisp` 导出的工具能力表
- [`docs/command-scan-0.2.0.tsv`](docs/command-scan-0.2.0.tsv)：v0.2.0 的 91 条命令扫描（冻结附录）
- [`docs/history/README.md`](docs/history/README.md)：2026-11 → 2026-12 迁移记录（非当前架构）；30 份原文在 [`docs/history/2026-12-harness-history.tar.gz`](docs/history/2026-12-harness-history.tar.gz)

## License

MIT，见 [`LICENSE`](LICENSE)。
