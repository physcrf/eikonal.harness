# eikonal.harness.boot.turn

> 由 `tools/reference.lisp` 从已加载的 image 生成（`do-external-symbols`
> + `sb-introspect` + `sb-mop` + `documentation`）；不要手改。

## EIKONAL.HARNESS.BOOT.TURN

| 种类 | 名字 | 签名 / 槽 | 文档首行 |
| --- | --- | --- | --- |
| variable | `+agent-preset-keys+` |  | The members of agent-preset-key-p, in the order refusals list them. |
| function | `agent-preset-key-p` | (VALUE) | Whether VALUE is one of +agent-preset-keys+. |
| function | `create-agent` | (CTX CONFIG CWD &OPTIONAL ID &KEY PRESET) | Create one agent under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE). |
| function | `last-turn-checkpoint` | (SESSION &OPTIONAL EVENTS) | The data of the most recent `turn/checkpoint' row, or NIL. |
| function | `last-turn-checkpoint-seq` | (SESSION &OPTIONAL EVENTS) | The event seq of the most recent `turn/checkpoint' row, or NIL. |
| function | `normalize-agent-preset` | (PRESET CONFIG) | PRESET validated and merged over CONFIG, answering `(:options … :meta … :id …)'. |
| function | `resume-agent` | (CTX CONFIG ID &KEY PRESET) | Resume one persisted agent under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE). |
| function | `rollback-to-checkpoint` | (STORE CTX SESSION CHECKPOINT-SEQ &OPTIONAL CHILD-ID) | Fork SESSION at CHECKPOINT-SEQ (inclusive) and answer the child session. |
| function | `run-turn` | (AGENT PROMPT &KEY MAX-STEPS MAX-WALL-MS MAX-TOKENS MAX-COST PRICES CHECKPOINT RECOVERY-POLICY) | Send PROMPT to AGENT as one user message, drive the turn, and answer its session. |
| function | `session-answer` | (SESSION) | The final assistant message's text, read out of SESSION's derived history. |
| function | `turn-metrics` | (SESSION &OPTIONAL EVENTS &KEY TURN) | Read the last closed turn's observation: turn number, steps, wall time, reason. |
| function | `turn-transcript` | (SESSION SINCE &KEY SINCE-SEQ) | The rows SESSION's history gained from message index SINCE, oldest first. |

