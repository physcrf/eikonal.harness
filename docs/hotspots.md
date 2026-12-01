# 大文件热点清单

> 状态：2026-12-01。口径：生产 `.lisp`（去掉 `tests/`、`docs/`、`tools/`），按行数
> 降序；当前 19 个文件 >800 行。数字由 `tools/stats.py` 与一段同口径的 `wc -l`
> 统计，只用于定位，不作为拆分承诺。

| 行数 | 文件 | 为什么是热点 | 下次拆分建议 |
|---:|---|---|---|
| 1492 | `session/session-format-v0-to-v1/src/payload-validation.lisp` | 旧格式迁移的逐字段校验，规则密集、改动风险高 | 按事件族拆 validator，保留一个调度表 |
| 1450 | `fs/fs-local/src/fsio.lisp` | POSIX 文件操作与错误映射集中在一处 | 按 read/write/stat/rename 拆，错误映射单独文件 |
| 1291 | `web/tool-web/src/html-to-markdown.lisp` | 自带 HTML→Markdown 转换器，纯函数但分支极多 | 按块级/行内/表格拆，测试已按行为覆盖 |
| 1233 | `llm/llm/src/service.lisp` | provider 路由、stream 生命周期、错误投影 | 路由选择与 stream 状态机分离 |
| 1147 | `core/agent-loop/src/index.lisp` | 循环装配、监听器、step 边界 | 把装配与运行时状态拆开 |
| 1106 | `terminal/terminal-bash/src/session.lisp` | PTY 生命周期、readiness、I/O 线程 | readiness 与 I/O 缓冲拆出 |
| 1060 | `skill/skill/src/index.lisp` | catalog 扫描、匹配、注册 | catalog 与匹配器分文件 |
| 1013 | `session/session-persistence-jsonl/src/index.lisp` | JSONL 后端入口与恢复策略 | 锁/租约与恢复拆出 |
| 1008 | `subagent/tool-subagent/src/index.lisp` | 子代理工具面与路由解析 | 路由解析独立 |
| 987 | `core/agent-loop/src/agent.lisp` | turn/step 对象与 pre-step 协议 | pre-step 决策对象化后可再拆 |
| 967 | `session/session-title/src/index.lisp` | 标题生成与版本/回放 | provider 请求与 fold 分离 |
| 950 | `core/session/src/errors.lisp` | 会话错误家族集中 | 按 persistence/format/lease 分族 |
| 921 | `subagent/subagent/src/continuation-activation.lisp` | continuation 激活与所有权 | 激活与消息队列分离 |
| 845 | `session/session-persistence-jsonl/src/generation.lisp` | 分代、恢复、压缩帧 | 恢复算法独立 |
| 841 | `cordis-loader/src/entries.lisp` | 插件树条目与 loader 解析 | 解析与运行时分离 |
| 822 | `session/session-projection/src/index.lisp` | 投影注册与缓存 | 注册表与 cache 分离 |
| 817 | `core/system-prompt/src/index.lisp` | prompt waterfall 与变量 | waterfall 调度独立 |
| 812 | `core/tools/src/registry.lisp` | registry、视图、注册与 schema 投影集中 | 视图/注册/投影三分；D1.5 已决定 definition 不再对象化 |
| 812 | `jobs/tool-jobs/src/index.lisp` | 工具面与轮询/steer | 轮询循环独立 |

## 怎么用

- 不要为了“行数”拆文件；先看该文件是否已经有清晰的接缝（上面的建议只是候选）。
- 拆之前先补一条行为测试；拆之后 `./run-tests.sh` 必须全绿。
- 新增 >800 行文件时，在本表加一行；`tools/stats.py` 只打印，不阻断。
