# handler-case 清单（生成物）

> 由 `python3 tools/classify-handler-case.py` 生成，不要手改。
> 口径：生产 `.lisp`（去掉 `tests/`、`docs/`、`tools/` 与缓存目录）。
> 分类是启发式的，只有 `restart` 桶可直接排期；其余四桶是 P4 复核队列，
> 不是结论。复核以 `handler-case-inventory.tsv` 为准。
> 统计单位是 form：注释与字符串里的示例不计，同一行的两个 form 计两次，
> 所以和 `grep -c` 的行数不同。

## 汇总

| 桶 | 站点 | 含义 |
|---|---:|---|
| restart | 9 | 调用 restart 或 `handler-bind`：可恢复失败，P4 优先看 |
| resignal | 137 | 处理体里重抛/包装 condition：断言与重抛的候选 |
| codec | 8 | 处理体构造/解析值：边界投影，保留 `handler-case` |
| isolation | 72 | 只记日志后继续：有意的隔离，保留 |
| review | 331 | 启发式判不出，需人工看 |
| **合计** | **557** | |

其中 `handler-bind` 5 处（全部归 restart 桶），`handler-case` 552 处。

## 按目录

| 目录 | 站点 |
|---|---:|
| `session` | 89 |
| `core` | 64 |
| `subagent` | 41 |
| `llm` | 38 |
| `subprocess` | 38 |
| `fs` | 30 |
| `terminal` | 25 |
| `boot` | 21 |
| `skill` | 18 |
| `storage` | 16 |
| `compaction` | 15 |
| `util` | 14 |
| `spill` | 13 |
| `goal` | 11 |
| `cordis` | 10 |
| `interaction` | 10 |
| `shell` | 10 |
| `attachment` | 9 |
| `web` | 9 |
| `schedule` | 8 |
| `schemastery` | 8 |
| `credentials` | 7 |
| `settings` | 7 |
| `sdk` | 6 |
| `context` | 5 |
| `jobs` | 5 |
| `workflow` | 5 |
| `experimental` | 4 |
| `cordis-include` | 3 |
| `ptc-runtime` | 3 |
| `sandbox` | 3 |
| `cordis-loader` | 2 |
| `mcp` | 2 |
| `preset` | 2 |
| `session-query` | 2 |
| `deliverables` | 1 |
| `guard` | 1 |
| `identity` | 1 |
| `plan` | 1 |

## restart 桶（P4 的排期对象）

| 文件 | 站点 |
|---|---:|
| `core/tools/src/execution-pipeline.lisp` | 3 |
| `compaction/compaction-basic/src/index.lisp` | 2 |
| `session/session-checkpoint-policy/src/index.lisp` | 2 |
| `compaction/command-compact/src/index.lisp` | 1 |
| `cordis/src/registry.lisp` | 1 |

## 站点最多的文件

| 文件 | 站点 |
|---|---:|
| `session/session-persistence-jsonl/src/index.lisp` | 21 |
| `session/session-persistence-jsonl/src/generation.lisp` | 17 |
| `core/agent-loop/src/index.lisp` | 16 |
| `terminal/terminal-bash/src/session.lisp` | 15 |
| `skill/skill-filesystem/src/index.lisp` | 14 |
| `fs/fs-local/src/fsio.lisp` | 13 |
| `subagent/subagent/src/continuation-activation.lisp` | 13 |
| `subprocess/subprocess-local/src/terminal.lisp` | 12 |
| `core/agent-loop/src/agent.lisp` | 10 |
| `core/tools/src/execution-pipeline.lisp` | 10 |
| `subprocess/subprocess-local/src/spawn.lisp` | 10 |
| `goal/goal-round-driver/src/index.lisp` | 9 |
| `session/session-persistence-jsonl/src/lease.lisp` | 9 |
| `spill/spill-local/src/cleanup.lisp` | 9 |
| `attachment/attachment-local/src/store.lisp` | 8 |

## 完整清单

`docs/handler-case-inventory.tsv` 含每个站点的文件、行号、所属 def、条件类型、桶和正文摘要；复核时以它为准。
