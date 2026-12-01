# eikonal.harness

[![CI](https://github.com/physcrf/eikonal.harness/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/physcrf/eikonal.harness/actions/workflows/ci.yml)

DeepSeek Harness 无宿主核心的 Common Lisp 重写：agent loop、工具注册与执行、会话与
JSONL 持久化、LLM 适配、cordis 插件、schemastery 配置、沙箱与权限。它是 eikonal
编辑器的 agent 内核；上游是 TypeScript 的 `deepseek-harness`（分叉点
`dsh-0.2.2-alpha.2-351`）。

## 平台支持

**只支持 SBCL + Linux。** 这不是暂未测试，而是明确的范围：

- **实现**：SBCL only。生产代码有 500+ 处 `sb-*`（线程、PTY、posix、计时器），
  没有 reader conditional 兜底；CCL / ECL / CLISP 不支持。测试基线 SBCL 2.6。
- **系统**：Linux only。沙箱只有 bubblewrap 一档（`sandbox-local`），没有
  seatbelt / landlock / Windows 路径；`MULTI-OS-SHELL.md` 是可行性设计，不是支持声明。
- 依赖面同样钉在 Linux：`/proc`、PTY、`bwrap`、`setsid`。

## 加载与验证

```lisp
(asdf:load-system "eikonal.harness")       ; 无宿主核心，不拉 /tests
(asdf:load-system "eikonal.harness.host")  ; 服务进程外客户端的宿主层
```

```sh
./run-tests.sh                              # 168 个 /tests 套件；先跑 asd coverage 预检
./check-warnings.sh                         # 空缓存构建两把伞，生产 WARNING 必须为 0
python3 tools/generate-umbrellas.py --check # 伞表是否过期
python3 tools/stats.py                      # 系统数 / 行数 / getf / 大文件（只是打印）
```

2026-12-01 起本仓没有静态门禁：不设预算、不跑 12 个守卫。验证就是上面四条，
外加 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：SBCL 2.6.0、pinned
Quicklisp（[`tools/quicklisp-dist.txt`](tools/quicklisp-dist.txt)）、全量测试、
零 warning 与伞表检查。`tools/ci-test.sh` 只对已知的 `terminal-bash` PTY flake
做一次重试，不掩盖其它失败。决定与理由见
[`docs/lispification-status.md`](docs/lispification-status.md) §11。

## 非目标

- **流式**：没有事件循环、没有 SSE 增量。provider 请求是一次同步往返，
  `llm/llm-deepseek/src/sse.lisp` 只做分帧。界面若要逐字输出，需要在
  `llm-deepseek` 增加 chunk 回调并单独开一个 slice——当前不在计划内。
- **跨 Lisp 实现 / 跨操作系统**：见上。
- **兼容上游**：不追 dsh 的会话/工具结果格式，也不拿它做 golden fixture；
  上游只作为语义参考（[`docs/upstream-strategy.md`](docs/upstream-strategy.md) §6）。

## 结构

`core/`（agent、agent-loop、session、tools）、`session/`、`llm/`、`fs/`、
`shell/`、`terminal/`、`subagent/`、`boot/` 等；每个 ASDF system 一个目录，
自带 `.asd`、`package.lisp` 与 FiveAM 套件。两把伞由
`tools/generate-umbrellas.py` 生成，不要手改。

## 文档

- [`docs/architecture.md`](docs/architecture.md)：一页纸架构与阅读路径
- [`docs/hotspots.md`](docs/hotspots.md)：19 个 >800 行文件与拆分候选
- [`docs/decision-protocols.md`](docs/decision-protocols.md)：三套 decision 的边界决定
- [`log.md`](log.md)：当前状态、已知边界、未修缺陷
- [`docs/lispification-status.md`](docs/lispification-status.md)：迁移终态与门禁撤销决定
- [`docs/deepening-roadmap.md`](docs/deepening-roadmap.md)：协议对象化 → 框架探针 → 恢复 → REPL
- [`docs/concurrency-contract.md`](docs/concurrency-contract.md)：单写者与锁规则
- [`docs/upstream-strategy.md`](docs/upstream-strategy.md)：与上游的关系
- [`docs/repl-workflow.md`](docs/repl-workflow.md)：起树、inspect、用 restart 恢复
- [`docs/native-probe.md`](docs/native-probe.md)：D2 探针与决策门
- 其它切片计划多数已是历史，顶部有 banner。

## License

MIT，见 [`LICENSE`](LICENSE)。
