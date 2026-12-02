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
| restart | 10 | 调用 restart 或 `handler-bind`：可恢复失败，P4 优先看 |
| resignal | 147 | 处理体里重抛/包装 condition：断言与重抛的候选 |
| codec | 9 | 处理体构造/解析值：边界投影，保留 `handler-case` |
| isolation | 53 | 只记日志后继续：有意的隔离，保留 |
| review | 391 | 启发式判不出，需人工看 |
| **合计** | **610** | |

其中 `handler-bind` 4 处（全部归 restart 桶），`handler-case` 606 处。

## 按目录

| 目录 | 站点 |
|---|---:|
| `native` | 521 |
| `boot` | 53 |
| `util` | 15 |
| `session` | 14 |
| `test-support` | 4 |
| `core` | 2 |
| `experimental` | 1 |

## restart 桶（P4 的排期对象）

| 文件 | 站点 |
|---|---:|
| `native/tools/src/execution-pipeline.lisp` | 3 |
| `native/checkpoint-policy/src/index.lisp` | 2 |
| `native/compaction-basic/src/index.lisp` | 2 |
| `native/command-compact/src/index.lisp` | 1 |
| `native/host/src/loader.lisp` | 1 |
| `native/llm/src/service.lisp` | 1 |

## 站点最多的文件

| 文件 | 站点 |
|---|---:|
| `boot/standard-driver/src/tree.lisp` | 42 |
| `native/session-persistence-jsonl/src/index.lisp` | 22 |
| `native/agent-loop/src/index.lisp` | 17 |
| `native/session-persistence-jsonl/src/generation.lisp` | 17 |
| `native/terminal-bash/src/session.lisp` | 15 |
| `native/subagent/src/continuation-activation.lisp` | 14 |
| `native/fs-local/src/fsio.lisp` | 13 |
| `native/skill-filesystem/src/index.lisp` | 13 |
| `native/subprocess-local/src/terminal.lisp` | 12 |
| `native/agent-loop/src/agent.lisp` | 10 |
| `native/subprocess-local/src/spawn.lisp` | 10 |
| `native/tools/src/execution-pipeline.lisp` | 10 |
| `native/goal-round-driver/src/index.lisp` | 9 |
| `native/session-persistence-jsonl/src/lease.lisp` | 9 |
| `native/spill-local/src/cleanup.lisp` | 9 |

## P4 转换记录（2026-12-03）

以下三个边界已从裸 `handler-case` 迁到 typed condition + restart；每一条都有 `test-support/fault-injection/` 的行为用例。协议与判据见 `docs/condition-protocol.md` §6；这里记录的是**分类结果**，不是计划。

| 边界 | 文件 | 条件 | restart | 无 handler 时 |
|---|---|---|---|---|
| JSONL durable append | native/session-persistence-jsonl/src/storage.lisp, src/index.lisp | jsonl-append-failed-error, jsonl-disk-full-error, jsonl-append-aborted-error | retry-append, abort-append | %persist-contiguous classifies the failure and offers both; without a handler the typed failure is re-signalled after %append-lines rolls back |
| LLM service boundary | native/llm/src/service.lisp, src/errors.lisp | provider-request-failed (signal-only), llm-service-unavailable-error | retry-model-request, use-fallback-chunks | the terminal :finish error chunk is unchanged; a failed service lookup is no longer folded into NO_ADAPTER |
| host loader | native/host/src/loader.lisp, src/conditions.lisp | entry-mount-failed (signal-only), failure is service-activation-failed | retry-service, skip-service, abort-start | the entry is recorded :failed with its typed entry-error and siblings keep mounting |

## 完整清单

`docs/handler-case-inventory.tsv` 含每个站点的文件、行号、所属 def、条件类型、桶和正文摘要；复核时以它为准。
