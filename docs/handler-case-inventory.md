# handler-case 清单（生成物）

> 由 `python3 tools/classify-handler-case.py` 生成，不要手改。
> 口径：生产 `.lisp`（去掉 `tests/`、`docs/`、`tools/` 与缓存目录）。
> 分类是启发式的，只有 `restart` 桶可直接排期；其余桶是 P4 复核队列，
> 不是结论。复核以 `handler-case-inventory.tsv` 与 `tools/handler-case-annotations.tsv` 为准。
> 统计单位是 form：注释与字符串里的示例不计，同一行的两个 form 计两次，
> 所以和 `grep -c` 的行数不同。

## 汇总

| 桶 | 站点 | 含义 |
|---|---:|---|
| restart | 22 | 调用 restart 或 `handler-bind`：可恢复失败，P4 优先看 |
| resignal | 251 | 处理体里重抛/包装 condition：断言与重抛的候选 |
| codec | 76 | 处理体构造/解析值：边界投影，保留 `handler-case` |
| isolation | 171 | 只记日志后继续：有意的隔离，保留 |
| cleanup | 90 | 只做清理/回滚后继续或重抛：合法形态 L2 |
| test | 2 | 测试替身：不进生产代码 |
| review | 17 | 启发式判不出，需人工看 |
| **合计** | **629** | |

其中 `handler-bind` 10 处（全部归 restart 桶），`handler-case` 619 处；人工复核标注 372 处（`tools/handler-case-annotations.tsv`）。

## 按目录

| 目录 | 站点 |
|---|---:|
| `native` | 551 |
| `util` | 26 |
| `boot` | 18 |
| `eval` | 16 |
| `session` | 14 |
| `core` | 2 |
| `test-support` | 2 |

## restart 桶（P4 的排期对象）

| 文件 | 站点 |
|---|---:|
| `native/tools/src/execution-pipeline.lisp` | 3 |
| `native/commands/src/checkpoint-policy-index.lisp` | 2 |
| `native/compaction-basic/src/index.lisp` | 2 |
| `native/skill/src/skill-filesystem-index.lisp` | 2 |
| `boot/turn/src/turn.lisp` | 1 |
| `eval/ab/run-eikonal.lisp` | 1 |
| `eval/real-smoke.lisp` | 1 |
| `eval/scenario.lisp` | 1 |
| `eval/turn-bench.lisp` | 1 |
| `native/commands/src/command-compact-index.lisp` | 1 |
| `native/host/src/loader.lisp` | 1 |
| `native/jobs/src/jobs-events.lisp` | 1 |
| `native/llm-deepseek/src/upload-index.lisp` | 1 |
| `native/llm/src/service.lisp` | 1 |
| `native/session-persistence-jsonl/src/format.lisp` | 1 |
| `native/spill/src/spill-policy-index.lisp` | 1 |
| `native/tools/src/recovery-policy.lisp` | 1 |

## 站点最多的文件

| 文件 | 站点 |
|---|---:|
| `native/session-persistence-jsonl/src/index.lisp` | 24 |
| `native/session-persistence-jsonl/src/generation.lisp` | 21 |
| `native/agent-loop/src/index.lisp` | 16 |
| `native/shell/src/terminal-bash-session.lisp` | 15 |
| `native/fs/src/fs-local-fsio.lisp` | 14 |
| `native/skill/src/skill-filesystem-index.lisp` | 13 |
| `native/subprocess/src/subprocess-local-terminal.lisp` | 13 |
| `native/subagent/src/continuation-activation.lisp` | 12 |
| `native/attachment/src/attachment-local-store.lisp` | 11 |
| `util/http/src/http.lisp` | 11 |
| `native/agent-loop/src/agent.lisp` | 10 |
| `native/session-persistence-jsonl/src/lease.lisp` | 10 |
| `native/subprocess/src/subprocess-local-spawn.lisp` | 10 |
| `native/tools/src/execution-pipeline.lisp` | 10 |
| `native/goal/src/goal-round-driver-index.lisp` | 9 |

## P4 转换记录（2026-12-03）

以下边界已从裸 `handler-case` 迁到 typed condition/restart；有行为用例的记在当时的 `test-support/fault-injection/`（后合并进各模块 tests）。表中的文件路径是 2026-12-03 当时的位置，模块合并后部分路径已移动或删除；当前模块以 ASDF 为准。协议与判据见 `docs/condition-protocol.md` §6；这里记录的是**分类结果**，不是计划。

| 边界 | 文件 | 条件 | restart | 无 handler 时 |
|---|---|---|---|---|
| JSONL durable append | native/session-persistence-jsonl/src/storage.lisp, src/index.lisp | jsonl-append-failed-error, jsonl-disk-full-error, jsonl-append-aborted-error | retry-append, abort-append | %persist-contiguous classifies the failure and offers both; without a handler the typed failure is re-signalled after %append-lines rolls back |
| LLM service boundary | native/llm/src/service.lisp, src/errors.lisp | provider-request-failed (signal-only), llm-service-unavailable-error | retry-model-request, use-fallback-chunks | the terminal :finish error chunk is unchanged; a failed service lookup is no longer folded into NO_ADAPTER |
| host loader | native/host/src/loader.lisp, src/conditions.lisp | entry-mount-failed (signal-only), failure is service-activation-failed | retry-service, skip-service, abort-start | the entry is recorded :failed with its typed entry-error and siblings keep mounting |
| llm-deepseek transport | native/llm-deepseek/src/chat-adapter.lisp, messages-adapter.lisp, errors.lisp | transport-failure family: transport-disconnect-error (TRANSPORT), transport-timeout-error (TIMEOUT, :idle/:start), transport-stream-truncated-error (STREAM_CLOSED) | retry-transport-request, use-transport-fallback | the typed condition propagates to the LLM service, which still projects it into the terminal :finish error chunk |
| JSONL reader | native/session-persistence-jsonl/src/format.lisp, generation.lisp, index.lisp, storage.lisp | committed-event-error/session-log-corruption-error now carry :cause; zstd-torn-prefix-degraded (signal-only) records an unrecoverable torn frame | none (the degradation is a SIGNALled notification plus :torn-recovery on the result) | a corrupt committed row is a typed issue with a cause; an unrecoverable torn Zstandard prefix keeps the committed frames and records why the recovered tail is empty |
| agent-loop driver containment | native/agent-loop/src/agent.lisp, src/errors.lisp | agent-failure-contained (signal-only) for a failure that escaped a turn boundary unreported; the step cleanup records instead of swallowing | none (containment is the documented degradation; the notification is observable) | an unhandled failure still converges and is recorded through agent/error instead of becoming NIL |
| subagent drain | native/subagent/src/continuation-activation.lisp | activation-teardown-failed-error aggregate (existing typed condition) | none: dispose-roots reports every branch instead of swallowing non-root failures | all target teardown failures are reported in one typed aggregate |
| job event listener containment | native/jobs/src/events.lisp, src/errors.lisp | job-event-listener-failed (signal-only, with :event/:cause) | none (delivery keeps the remaining listeners; the notification is observable) | a listener failure no longer disappears as NIL; it is signalled before the next listener runs |
| spill retention | native/spill-policy/src/index.lisp | spill-retention-failed (signal-only, with :cause/:tool-name/:call-id) | retry-retention, use-inline-content (%bound) | the handler chooses retry or the documented inline fallback; without one the failure is logged and inline content stays |
| skill discovery skip | native/skill-filesystem/src/index.lisp, src/errors.lisp | skill-file-skipped (signal-only, with :path/:reason/:cause) | none (discovery keeps scanning siblings; the skip is observable) | an invalid file still drops out with its warning, but now has a typed notification |
| DeepSeek upload index discard | native/llm-deepseek/src/upload-index.lisp | upload-index-discarded (signal-only, with :path/:cause) | none (a corrupt cache is still discarded; the discard is observable) | the documented empty-index fallback remains, without a silent NIL |
| schedule runtime tick containment | native/schedule-runtime/src/runtime.lisp | schedule-runtime-tick-failed (signal-only, with :cause) | none (the background loop retries at the next interval) | a pass-level failure stays observable instead of killing the loop silently |

## 人工复核标注

`tools/handler-case-annotations.tsv` 是 P4 的复核记录：`file` + `owner` + `match`（正文正则）+ `bucket` + `reason`。命中 `review` 的站点按标注移桶；已由启发式归入其他桶的站点不会被标注改写。未命中的规则会在 stderr 报告，便于删掉过期条目。

## 完整清单

`docs/handler-case-inventory.tsv` 含每个站点的文件、行号、所属 def、条件类型、桶和正文摘要；复核时以它为准。
