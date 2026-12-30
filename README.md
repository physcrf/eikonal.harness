# eikonal.harness

DeepSeek Harness 无宿主核心的 Common Lisp 重写：agent loop、工具注册与执行、会话与
JSONL 持久化、LLM 适配、原生 host 运行时（context / loader / 生命周期）、原生配置
schema、沙箱与权限，以及 prod/dev image。它是 eikonal 编辑器的 agent 内核；上游是
TypeScript 的 `deepseek-harness`（分叉点 `dsh-0.2.2-alpha.2-351`）。

**当前没有 Cordis、Cordis-loader、Schemastery 或 `native.compat`。** 服务、配置、
loader 与事件都跑在本仓的 `native/host` 上；文档入口是
[`docs/README.md`](docs/README.md)，迁移史见
[`docs/history/`](docs/history/README.md)。

## 平台支持

**只支持 SBCL + Linux。** 这不是暂未测试，而是明确的范围：

- **实现**：SBCL only；生产代码有 500+ 处 `sb-*`，没有 reader conditional 兜底；
  CCL / ECL / CLISP 不支持。测试基线 SBCL 2.6。
- **系统**：Linux only。沙箱只有 bubblewrap 一档（`sandbox-local`），没有 seatbelt /
  landlock / Windows 路径；`MULTI-OS-SHELL.md` 是可行性设计，不是支持声明。
- 依赖面同样钉在 Linux：`/proc`、PTY、`bwrap`、`setsid`。

## 当前架构

| 层 | 位置 | 职责 |
|---|---|---|
| 部署 | `boot/delivery/` | CLI 与配置文件、`save-lisp-and-die` 入口、debug policy 选择 |
| 组合根 | `boot/standard-driver/`、`boot/minimal/` | 标准 76 行树 / 最小 17 行树；树是 Lisp 数据，由 host loader 挂载 |
| 回合 | `boot/turn/` | 两档驱动共用的 `run-turn` |
| 运行时 | `native/host/` | 服务注册表、parent/root 链、loader、事件总线、fiber/effect、logger、启动诊断 |
| 服务协议 | `native/service/` | `define-service`、`activate` / `deactivate` / `migrate-state` / `reload-service`、失败与 recovery restart |
| 配置 | `native/config/` | `defconfig`、schema 对象、CLOS 配置视图与校验 |
| wire codec | `native/session/`、`native/tools/`、`native/llm-deepseek/`、`native/config/` | 四个出口（event/JSONL、tool-result、LLM、config）各自的具名对象与 codec；没有独立的 wire 系统 |
| 业务 | `native/*/` | agent、session、tools、tool-bundle、commands、fs、shell、llm、subagent、web、skill、goal、workflow 等；数量见 [`docs/facts.sexp`](docs/facts.sexp) |
| 模块清单 | `native/*/` | 全部模块目录（数量与清单见 [`docs/facts.sexp`](docs/facts.sexp) 的 `:native-modules`，由 `tools/report.lisp` 从 ASDF 生成）：`agent`、`agent-loop`、`agent-preset-registry`、`attachment`、`commands`、`compaction-basic`、`config`、`credentials`、`fs`、`goal`、`host`、`jobs`、`llm`、`llm-deepseek`、`metrics`、`sandbox`、`service`、`session`、`session-persistence`、`session-persistence-jsonl`、`session-projection`、`session-query`、`session-title`、`settings`、`shell`、`skill`、`spill`、`storage`、`subagent`、`subprocess`、`system-prompt`、`token-meter`、`tool-bundle`、`tools`、`user-approval`、`web`、`workflow`、`workspace` |
| 测试支撑 | `util/test-support/`、`test-support/*/` | `mount-test-plugin`、fixture 与测试 kit |

读顺序：本表 → [`docs/architecture.md`](docs/architecture.md)（一页纸）→
[`docs/native-architecture.md`](docs/native-architecture.md)（七不变量）→
[`docs/image-deployment.md`](docs/image-deployment.md)（部署）。`core/` 只剩 `scope`；
`session/`、`util/` 等目录里是格式转换或原生工具，不再是并行运行时。

## 加载与验证

```lisp
(asdf:load-system "eikonal.harness")       ; 无宿主核心，不拉 /tests
(asdf:load-system "eikonal.harness.host")  ; 服务进程外客户端的宿主层
```

```sh
HOME=/home/crf ./run-tests.sh              # 120 个 /tests 套件
HOME=/home/crf ./tools/ci-test.sh           # /tests + wire fixtures + bench-native + warnings + doc-drift + image 探针
HOME=/home/crf ./check-warnings.sh          # 空缓存构建两把伞；生产 WARNING 目标为 0
python3 tools/check-doc-drift.py            # 文档链接、源码路径与生成计数必须一致
python3 tools/audit-native.py               # 七不变量的可数观察面（只报告）
```

本地全量包装器是 [`tools/ci-test.sh`](tools/ci-test.sh)：只对已知的 `terminal-bash`
PTY flake 重试一次；全绿后回放 `fixtures/wire/`、跑 `tools/bench-native.lisp`（超预算
exit 1）、`check-warnings.sh` 与 `tools/check-doc-drift.py`，再跑 prod image 探针
（受限机器用 `CI_SKIP_IMAGE=1` 跳过）。没有托管 CI，也不设行数预算。

**验证哲学**：harness 是库，全量套件是**证据/探针**，不是提交/合并门禁；红了先修、
记账或删，不要为了绿放宽断言。编辑器一侧更严格：
[`eikonal/documentation/no-gates.md`](../eikonal/documentation/no-gates.md) 明确不设
检查门禁。`tools/ci-install-quicklisp.sh` 与
[`tools/quicklisp-dist.txt`](tools/quicklisp-dist.txt) 固定本地 Quicklisp 与依赖。
评测骨架在 [`eval/README.md`](eval/README.md)。

## 非目标

**事件循环 / 并行会话**：没有宿主事件循环，`run-turn` 同步跑到回合结束；非阻塞回合
句柄已有（`start-turn` 返回可等待/取消的 `turn-job`，回合提交到 agent 自己的 runner
线程，同一 agent 的回合由命令邮箱串行化），缺的是事件循环与并行会话。provider 的 SSE
分片经 adapter 的 `:on-chunk` 变成 `:agent/assistant-stream` 事件，宿主可在回合进行中
重绘。**跨 Lisp 实现 /
跨操作系统**：见上。**兼容上游**：不追 dsh 的会话/工具结果格式，也不拿它做 golden
fixture；上游只作语义参考。

## 结构与文档

主体在 `native/`：每个 ASDF system 一个目录，自带 `.asd`、`package.lisp`、`src/` 与
FiveAM 套件。`boot/` 只有四个组合根（delivery、standard-driver、minimal、turn）；`util/`
是原生工具库；`session/` 是 wire 格式迁移 codec；`core/` 只剩 `scope`。两把伞由
`tools/generate-umbrellas.py` 生成，不要手改。

完整索引与常读入口见 [`docs/README.md`](docs/README.md)；迁移记录与归档计划在
[`docs/history/README.md`](docs/history/README.md)。

## License

MIT，见 [`LICENSE`](LICENSE)。
