# eikonal.harness.native.session

> 由 `tools/reference.lisp` 从已加载的 image 生成（`do-external-symbols`
> + `sb-introspect` + `sb-mop` + `documentation`）；不要手改。

## EIKONAL.HARNESS.NATIVE.SESSION

| 种类 | 名字 | 签名 / 槽 | 文档首行 |
| --- | --- | --- | --- |
| variable | `+empty-object+` |  | The empty JSON object, which the plist model cannot otherwise spell. |
| variable | `+known-session-event-types+` |  | Every session event type this build understands, keyed by type. |
| variable | `+message-projection-event-types+` |  | Event types whose model-visible effects require an explicit pure interpreter. |
| variable | `+session-format-version+` |  | The logical session format version stamped into every new header. |
| variable | `+sessions-service-name+` |  | The name the store registers under, as a context key. |
| variable | `+tool-not-started+` |  | Recovery code for an assistant tool request that never reached a recorded call start. |
| variable | `+tool-outcome-unknown+` |  | Recovery code for a recorded tool call whose completed outcome was not durably recorded. |
| function | `adopt-session-event` | (EVENT) | Validate an exclusively owned event and freeze its identified message. |
| generic | `agent-preset-selected-event-agent-preset` | (OBJECT) |  |
| condition | `append-reentered-error` |  | An append was started while another append of the same session was still being |
| generic | `approval-policy-event-policy` | (OBJECT) |  |
| class | `assistant-attempt-event` |  |  |
| generic | `assistant-attempt-event-step` | (OBJECT) |  |
| generic | `assistant-attempt-event-step-present-p` | (OBJECT) |  |
| generic | `assistant-attempt-event-stream` | (OBJECT) |  |
| generic | `assistant-attempt-event-stream-present-p` | (OBJECT) |  |
| generic | `assistant-attempt-event-turn` | (OBJECT) |  |
| generic | `assistant-attempt-event-turn-present-p` | (OBJECT) |  |
| class | `assistant-message-event` |  |  |
| condition | `assistant-message-source-stream-error` |  | An `assistant/message' cites earlier events, which duplicates the source stream |
| function | `canonical-header` | (HEADER) | Normalize HEADER to the one canonical form. |
| function | `close-unanswered-tool-calls` | (SESSION TURN STEP) | Append an interrupted result for every TURN/STEP call still unanswered. |
| function | `decode-event` | (PLIST) | Read the wire PLIST into the object its `:type' names. |
| function | `decode-seq-ranges` | (VALUE &OPTIONAL (MAX-ENTRIES +MAX-SAFE-INTEGER+)) | Expand a stored source-sequence array back into the in-memory sequence list. |
| generic | `delivery-accepted-event-session-format-version` | (OBJECT) |  |
| function | `derive-event-message` | (EVENT &OPTIONAL PROJECTED-MESSAGES) | The LLM message EVENT derives to, or NIL when it produces none. |
| generic | `encode-event` | (EVENT) | Answer EVENT as the wire plist a session log carries. |
| function | `encode-seq-ranges` | (VALUES) | Replace profitable consecutive runs of VALUES with inclusive pairs. |
| generic | `event-data` | (EVENT) | EVENT's payload, whose shape EVENT-TYPE decides. |
| condition | `event-data-not-record-error` |  | A checked event's payload is not a JSON record. |
| generic | `event-data-not-record-error-subject` | (CONDITION) |  |
| condition | `event-header-not-record-error` |  | A request-header event's `header' field is not a JSON record. |
| generic | `event-header-not-record-error-subject` | (CONDITION) |  |
| generic | `event-ignorable` | (EVENT) | Whether a reader may safely skip EVENT when it does not recognize its type. |
| generic | `event-message` | (EVENT) | The typed MESSAGE EVENT carries, or NIL when it carries none. |
| condition | `event-payload-not-serializable-error` |  | An appended event's payload or surface metadata has no lossless JSON copy. |
| generic | `event-payload-not-serializable-error-part` | (CONDITION) |  |
| generic | `event-payload-not-serializable-error-type` | (CONDITION) |  |
| generic | `event-seq` | (EVENT) | EVENT's monotonic sequence number within its session. |
| condition | `event-seq-not-contiguous-error` |  | An event reached the fold at a position other than the one the fold expected, |
| generic | `event-seq-not-contiguous-error-actual` | (CONDITION) |  |
| generic | `event-seq-not-contiguous-error-expected` | (CONDITION) |  |
| generic | `event-source-event-seqs` | (EVENT) | The earlier events EVENT derives from, or NIL when it cites none. |
| generic | `event-surface-op` | (EVENT) | How EVENT entered the ordered surface, or NIL for a log-only event. |
| generic | `event-time` | (EVENT) | EVENT's Unix epoch milliseconds. |
| generic | `event-type` | (EVENT) | EVENT's event type, the discriminant every reader switches on. |
| function | `fold-request-header` | (EVENTS &OPTIONAL FROM) | Fold the header events of EVENTS into the header in force after the last one. |
| function | `fold-surface` | (EVENTS &OPTIONAL PROJECTIONS) | Replay a complete session log through the canonical surface fold. |
| generic | `handle-event` | (EVENT HANDLER) | Hand EVENT to HANDLER. |
| condition | `header-empty-adapter-defaults-error` |  | A request header states an adapter-default record that marks nothing. |
| generic | `header-empty-adapter-defaults-error-subject` | (CONDITION) |  |
| condition | `header-empty-tools-error` |  | A request header states an empty tool list rather than omitting it. |
| generic | `header-empty-tools-error-subject` | (CONDITION) |  |
| function | `header-equals` | (A B) | Whether two canonical headers state the same request. |
| condition | `header-system-present-error` |  | A request header states `system', which belongs to a `system/message' event. |
| generic | `header-system-present-error-subject` | (CONDITION) |  |
| generic | `inbox-spliced-event-inserted` | (OBJECT) |  |
| generic | `inbox-spliced-event-outcome` | (OBJECT) |  |
| generic | `inbox-spliced-event-removed-count` | (OBJECT) |  |
| generic | `inbox-spliced-event-removed-count-present-p` | (OBJECT) |  |
| condition | `inherited-count-exceeds-log-error` |  | The inherited prefix length is longer than the event log itself. |
| function | `inspect-session` | (SESSION &OPTIONAL (STREAM *STANDARD-OUTPUT*) (LIMIT 20)) | Print SESSION's header, event count, and the last LIMIT events. |
| function | `inspect-turn` | (SESSION &OPTIONAL (STREAM *STANDARD-OUTPUT*)) | Print SESSION's most recent turn/start and the events that follow it. |
| function | `interrupted-turn-closers` | (EVENTS) | Return the synthetic events that close an open tail turn, in order. |
| condition | `invalid-log-position-error` |  | A claimed log position is not a non-negative safe integer. |
| generic | `invalid-log-position-error-role` | (CONDITION) |  |
| generic | `invalid-log-position-error-value` | (CONDITION) |  |
| function | `is-append-surface-event` | (EVENT) | Whether EVENT entered the surface at its own log position. |
| function | `is-replacement-surface-event` | (EVENT) | Whether EVENT shadowed an existing surface range instead of appending. |
| function | `is-surface-event` | (EVENT) | Whether EVENT is surface-eligible and carries its required marker. |
| function | `known-session-event-type-p` | (TYPE) | Whether TYPE is one of the event types this build declares. |
| function | `make-assistant-attempt-event` | (&KEY (TURN NIL TURN-P) (STEP NIL STEP-P) (STREAM NIL STREAM-P) (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-message-envelope-event` | (CLASS TYPE DATA &KEY SURFACE-OP SOURCE-EVENT-SEQS) | Build one message-envelope event of CLASS and TYPE over the wire DATA plist. |
| function | `make-message-projection` | (TYPE PROJECT) | Build one pure interpreter for the plugin-owned events of TYPE. |
| function | `make-projection-list` | (&OPTIONAL PROJECTIONS) | Build a projection list holding PROJECTIONS, a plain list of definitions. |
| function | `make-recovery-decision-event` | (&KEY (TURN NIL TURN-P) KIND DECISION (ATTEMPT NIL ATTEMPT-P) (DETAIL NIL DETAIL-P) (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-replace-surface-op` | (START-SEQ END-SEQ) | Build the surface operation that shadows a range of current surface nodes. |
| function | `make-session-end-seed-event` | (&KEY (INHERITED NIL INHERITED-P) (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-session-preparation` | (SESSION &OPTIONAL RELEASE) | Wrap an unpublished SESSION in one preparation lifetime. |
| function | `make-session-store` | (&REST INITARGS) | Construct a SESSION-STORE from INITARGS. |
| function | `make-step-end-event` | (&KEY TURN STEP (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-step-start-event` | (&KEY TURN STEP (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-surface-manager` | (LOG &OPTIONAL (BASE-SEQ 0) (PROJECTIONS (MAKE-PROJECTION-LIST))) | Build a surface view over LOG, whose first event is at absolute BASE-SEQ. |
| function | `make-tool-call-event` | (&KEY TURN STEP CALL-ID NAME ARGUMENTS (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-tool-history-projection` |  |  |
| function | `make-turn-end-event` | (&KEY TURN REASON (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-turn-start-event` | (&KEY TURN (SURFACE-OP NIL) (SOURCE-EVENT-SEQS NIL) (IGNORABLE NIL)) |  |
| function | `make-user-message-event` | (MESSAGE &KEY SURFACE-OP SOURCE-EVENT-SEQS) | Build one USER-MESSAGE-EVENT over MESSAGE, a typed object or a wire plist. |
| condition | `message-content-error` |  | A message's content is not an array, which is what a JSON content list is. |
| generic | `message-content-error-subject` | (CONDITION) |  |
| class | `message-envelope-event` |  | A message-bearing event whose DATA wraps the message beside turn metadata. |
| generic | `message-event-message` | (OBJECT) |  |
| generic | `message-event-step` | (OBJECT) |  |
| generic | `message-event-stream` | (OBJECT) |  |
| generic | `message-event-turn` | (OBJECT) |  |
| condition | `message-missing-id-error` |  | A message-producing event lacks a message with a non-empty identity. |
| generic | `message-missing-id-error-subject` | (CONDITION) |  |
| condition | `message-model-source-error` |  | An `assistant/message' is not attributed to a provider and model. |
| generic | `message-model-source-error-subject` | (CONDITION) |  |
| condition | `message-plugin-source-error` |  | A `system/message' is not attributed to a named plugin. |
| generic | `message-plugin-source-error-subject` | (CONDITION) |  |
| function | `message-projection-event-type-p` | (TYPE) | Whether TYPE needs a message projection to be interpreted. |
| function | `message-projection-p` | (VALUE) | Whether VALUE is a message-projection definition. |
| function | `message-projection-project` | (PROJECTION) | PROJECTION's interpreter function. |
| function | `message-projection-type` | (PROJECTION) | The event type PROJECTION interprets. |
| condition | `message-role-error` |  | A message's role is not the one its event type requires. |
| generic | `message-role-error-role` | (CONDITION) |  |
| generic | `message-role-error-subject` | (CONDITION) |  |
| condition | `message-source-error` |  | A message's source is not an identified record. |
| generic | `message-source-error-subject` | (CONDITION) |  |
| condition | `message-tool-call-id-error` |  | A `tool/result' block names a different call from the one its source states. |
| generic | `message-tool-call-id-error-subject` | (CONDITION) |  |
| condition | `message-tool-result-block-error` |  | A `tool/result' carries something other than exactly one tool-result block. |
| generic | `message-tool-result-block-error-subject` | (CONDITION) |  |
| condition | `message-tool-source-error` |  | A `tool/result' does not name the call it answers. |
| generic | `message-tool-source-error-subject` | (CONDITION) |  |
| generic | `model-selection-policy-event-allowed-models` | (OBJECT) |  |
| function | `projection-context-base-seq` | (CONTEXT) | The absolute sequence number of the window's first event. |
| function | `projection-context-events` | (CONTEXT) | The contiguous event window the projection is reading. |
| function | `projection-context-messages` | (CONTEXT) | Previously projected messages, keyed by their original event sequences. |
| function | `projection-context-nodes` | (CONTEXT) | The current message-producing event sequences, in model-visible order. |
| class | `projection-list` |  | A shared, mutable list of message-projection definitions. |
| function | `projection-list-add` | (LIST PROJECTION) | Append PROJECTION to LIST and answer it. |
| function | `projection-list-empty-p` | (LIST) | Whether LIST holds no definitions. |
| function | `projection-list-find` | (LIST TYPE) | The first definition in LIST that interprets TYPE, or NIL. |
| function | `projection-list-length` | (LIST) | How many definitions LIST holds. |
| function | `projection-list-p` | (OBJECT) |  |
| function | `projection-list-remove` | (LIST PROJECTION) | Remove PROJECTION from LIST by identity, answering whether it was there. |
| function | `projection-list-values` | (LIST) | LIST's definitions as a fresh list. |
| condition | `projection-registered-error` |  | Another definition already interprets this event type, and two would make the |
| generic | `projection-registered-error-type` | (CONDITION) |  |
| condition | `projection-removed-error` |  | A read needs an interpreter that was removed while it was caching messages the |
| generic | `projection-removed-error-type` | (CONDITION) |  |
| condition | `projection-required-error` |  | A plugin-owned message-producing event reached the fold with no interpreter |
| generic | `projection-required-error-type` | (CONDITION) |  |
| class | `raw-session-event` |  | An event whose type this build does not know. |
| class | `recovery-decision-event` |  |  |
| generic | `recovery-decision-event-attempt` | (OBJECT) |  |
| generic | `recovery-decision-event-attempt-present-p` | (OBJECT) |  |
| generic | `recovery-decision-event-decision` | (OBJECT) |  |
| generic | `recovery-decision-event-decision-present-p` | (OBJECT) |  |
| generic | `recovery-decision-event-detail` | (OBJECT) |  |
| generic | `recovery-decision-event-detail-present-p` | (OBJECT) |  |
| generic | `recovery-decision-event-kind` | (OBJECT) |  |
| generic | `recovery-decision-event-kind-present-p` | (OBJECT) |  |
| generic | `recovery-decision-event-turn` | (OBJECT) |  |
| generic | `recovery-decision-event-turn-present-p` | (OBJECT) |  |
| condition | `replace-bounds-not-earlier-error` |  | A replacement names a range that reaches to or past the replacing event. |
| generic | `replace-bounds-not-earlier-error-seq` | (CONDITION) |  |
| condition | `replace-range-reversed-error` |  | A replacement's declared start lies after its declared end on the surface. |
| generic | `replace-range-reversed-error-end` | (CONDITION) |  |
| generic | `replace-range-reversed-error-end-index` | (CONDITION) |  |
| generic | `replace-range-reversed-error-start` | (CONDITION) |  |
| generic | `replace-range-reversed-error-start-index` | (CONDITION) |  |
| condition | `replace-seq-not-found-error` |  | A replacement names an end that is not on the current surface. |
| generic | `replace-seq-not-found-error-seq` | (CONDITION) |  |
| generic | `replace-seq-not-found-error-which` | (CONDITION) |  |
| function | `replace-surface-op-p` | (OP) | Whether OP is exactly the positional-replacement shape. |
| generic | `request-header-event-header` | (OBJECT) |  |
| generic | `sandbox-mode-event-mode` | (OBJECT) |  |
| condition | `seed-adapter-defaults-error` |  | An imported adapter-default marker is malformed or claims a provenance the |
| generic | `seed-adapter-defaults-error-index` | (CONDITION) |  |
| condition | `seed-contiguity-error` |  | A seed event's sequence number is not the position it occupies in the seed. |
| generic | `seed-contiguity-error-actual` | (CONDITION) |  |
| generic | `seed-contiguity-error-expected` | (CONDITION) |  |
| generic | `seed-contiguity-error-index` | (CONDITION) |  |
| condition | `seed-envelope-error` |  | A seed event is not the fixed envelope: an unknown own key, a missing `data', |
| generic | `seed-envelope-error-index` | (CONDITION) |  |
| condition | `seed-event-invalid-error` |  | A seed event failed the surface fold that would admit it. |
| generic | `seed-event-invalid-error-cause` | (CONDITION) |  |
| generic | `seed-event-invalid-error-index` | (CONDITION) |  |
| condition | `seed-event-serialization-error` |  | A borrowed seed event has no lossless JSON copy, so it cannot be detached. |
| generic | `seed-event-serialization-error-index` | (CONDITION) |  |
| condition | `seed-prefix-mismatch-error` |  | A fresh seeded child's constructor seed is not as long as the prefix the header |
| condition | `seed-provider-model-error` |  | An imported request header names no complete provider and model route. |
| generic | `seed-provider-model-error-index` | (CONDITION) |  |
| condition | `seed-reason-error` |  | An imported request header does not state one of the four header reasons. |
| generic | `seed-reason-error-index` | (CONDITION) |  |
| condition | `seed-reasoning-effort-error` |  | An imported request header states a reasoning effort that is not a non-empty |
| generic | `seed-reasoning-effort-error-index` | (CONDITION) |  |
| condition | `seed-settlement-fields-error` |  | A restored assistant settlement does not name its turn and step, or carries no |
| generic | `seed-settlement-fields-error-index` | (CONDITION) |  |
| generic | `seed-settlement-fields-error-type` | (CONDITION) |  |
| condition | `seed-starts-series-error` |  | An imported starts-series marker is stated as something other than T. |
| generic | `seed-starts-series-error-index` | (CONDITION) |  |
| condition | `seeded-without-inherited-count-error` |  | A seeded header was supplied with no fork-inherited prefix length. |
| condition | `seeded-without-seed-error` |  | A seeded header was supplied with no constructor seed to fill its prefix. |
| condition | `seq-ranges-exceeds-limit-error` |  | A stored source list names more entries than the owning event permits. |
| condition | `seq-ranges-malformed-entry-error` |  | A stored entry is neither a bare number nor a two-element range. |
| condition | `seq-ranges-not-array-error` |  | A stored source-sequence value is not an array. |
| condition | `seq-ranges-not-increasing-error` |  | Expanded ranges and bare entries together are not strictly increasing. |
| condition | `seq-ranges-not-safe-integers-error` |  | A stored source-sequence entry does not spell a position. |
| condition | `seq-ranges-range-exceeds-limit-error` |  | A stored pair would expand to more entries than the owning event permits. |
| condition | `seq-ranges-reversed-error` |  | A stored `[start, end]' pair runs backwards. |
| class | `session` |  | An event-sourced session: an append-only log of session events. |
| condition | `session-announced-error` |  | `session/created' has already been emitted for this entry, or its emission is |
| generic | `session-announced-error-id` | (CONDITION) |  |
| function | `session-append` | (SESSION TYPE-OR-EVENT &OPTIONAL DATA &KEY SURFACE-OP SOURCE-EVENT-SEQS) | Append one typed event to SESSION's log and synchronously notify observers. |
| function | `session-at` | (SESSION SEQ &KEY (DECODE T)) | The immutable event SESSION stores at one exact sequence number, or NIL. |
| condition | `session-attached-error` |  | The exact session object already belongs to some store's live table. |
| generic | `session-attached-error-id` | (CONDITION) |  |
| function | `session-create` | (ID &KEY (SEED NIL SEED-P) HEADER (INHERITED-EVENT-COUNT NIL INHERITED-P) (SEED-SUPPLIED-P SEED-P) (INHERITED-SUPPLIED-P INHERITED-P) PROJECTIONS) | Create a detached session from borrowed SEED events and storage metadata. |
| function | `session-derive-event-message` | (SESSION EVENT) | Project EVENT with every committed message projection applied. |
| function | `session-derive-message-entries` | (SESSION) | The derived messages paired with the durable event seq each came from. |
| function | `session-derive-messages` | (SESSION) | Derive the LLM message history from the ordered surface. |
| class | `session-end-seed-event` |  |  |
| generic | `session-end-seed-event-inherited` | (OBJECT) |  |
| generic | `session-end-seed-event-inherited-present-p` | (OBJECT) |  |
| condition | `session-error` |  | Base for every refusal this module authors itself. |
| generic | `session-error-code` | (CONDITION) |  |
| class | `session-event` |  | One session event read into an object. |
| condition | `session-event-not-serializable-error` |  | A borrowed event has no lossless JSON copy, so it cannot be adopted. |
| function | `session-event-p` | (VALUE) | Whether VALUE is a SESSION-EVENT. |
| function | `session-events` | (SESSION &OPTIONAL (FROM 0) (TO-EXCLUSIVE NIL) &KEY (DECODE T)) | A snapshot of a half-open range of SESSION's events. |
| condition | `session-exists-error` |  | A session with this id is already live in the store. |
| generic | `session-exists-error-id` | (CONDITION) |  |
| generic | `session-first-live-seq` | (OBJECT) |  |
| condition | `session-fork-error` |  | A rejected fork, with the code that says which rule refused it. |
| generic | `session-fork-error-code` | (CONDITION) |  |
| function | `session-from-restore` | (ID SEED HEADER INHERITED-EVENT-COUNT EVENT-STATE &KEY PROJECTIONS) | Restore a detached session by adopting an exclusively owned or frozen seed. |
| generic | `session-header` | (OBJECT) |  |
| function | `session-header-agent-preset` | (HEADER) | The agent preset HEADER's session was composed from, when the deployment |
| condition | `session-header-agent-preset-error` |  | The header's stated agent preset is not a string. |
| function | `session-header-created-at` | (HEADER) | Unix epoch milliseconds HEADER records the session as created at. |
| condition | `session-header-created-at-error` |  | The header's creation time is not a non-negative safe integer. |
| function | `session-header-cwd` | (HEADER) | The absolute working directory HEADER names, or NIL for none. |
| condition | `session-header-cwd-path-error` |  | The header's stated cwd is not an absolute path. |
| generic | `session-header-cwd-path-error-value` | (CONDITION) |  |
| condition | `session-header-cwd-type-error` |  | The header's stated cwd is not a string. |
| function | `session-header-delegation-depth` | (HEADER) | HEADER's delegation depth: NIL for a top-level session, parent depth + 1 below. |
| condition | `session-header-delegation-depth-error` |  | The header's stated delegation depth is not a non-negative safe integer. |
| function | `session-header-id` | (HEADER) | The session id HEADER mirrors. |
| condition | `session-header-id-error` |  | The header's id does not mirror the session identity it belongs to. |
| generic | `session-header-id-error-actual` | (CONDITION) |  |
| generic | `session-header-id-error-expected` | (CONDITION) |  |
| condition | `session-header-is-seeded-error` |  | The header's `isSeeded' field is not a stated JSON boolean. |
| function | `session-header-is-seeded-p` | (HEADER) | Whether the session HEADER belongs to contains a fork-inherited prefix. |
| condition | `session-header-not-record-error` |  | A creation or restored header is not a plain JSON record. |
| condition | `session-header-not-serializable-error` |  | A header holds a value with no lossless JSON spelling, so it cannot be stored. |
| function | `session-header-origin` | (HEADER) | HEADER's coarse product classification, :SUBAGENT for a delegated child. |
| condition | `session-header-origin-error` |  | The header's stated origin is not the one delegated child spelling. |
| function | `session-header-parent-session` | (HEADER) | The session HEADER was forked from, or NIL for a root session. |
| condition | `session-header-parent-session-error` |  | The header's stated parent session is not a string. |
| condition | `session-header-unknown-field-error` |  | A header states a field this reader does not know. |
| function | `session-header-version` | (HEADER) | HEADER's logical format version. |
| condition | `session-header-version-error` |  | The header's format version is not the one this build writes. |
| generic | `session-header-version-error-actual` | (CONDITION) |  |
| generic | `session-header-version-error-expected` | (CONDITION) |  |
| function | `session-id` | (SESSION) | SESSION's identity, from its durable header's single copy. |
| generic | `session-inherited-event-count` | (OBJECT) |  |
| function | `session-is-own-seq` | (SESSION SEQ) | Whether SEQ is an event position outside SESSION's fork-inherited prefix. |
| function | `session-log-offset` | (VALUE) | Admit VALUE as a session log gap, prefix length, or read offset. |
| function | `session-next-seq` | (SESSION) | The sequence number the next appended event will get. |
| condition | `session-not-live-error` |  | The session is not one this store entered and still holds, so it has no |
| generic | `session-not-live-error-id` | (CONDITION) |  |
| condition | `session-not-published-error` |  | A Store-owned session was written before its `session/created' dispatch |
| generic | `session-not-published-error-id` | (CONDITION) |  |
| function | `session-own-events` | (SESSION) | SESSION's events after its fork-inherited prefix, in log order. |
| function | `session-p` | (VALUE) | Whether VALUE is a session. |
| class | `session-preparation` |  | One exact unpublished session and the provider state that keeps it usable. |
| function | `session-preparation-dispose` | (PREPARATION) | Release PREPARATION's provider state, once. |
| function | `session-preparation-p` | (OBJECT) |  |
| function | `session-preparation-session` | (INSTANCE) |  |
| function | `session-request-context` | (SESSION) | The latest resolved route metadata, or NIL before the first record. |
| function | `session-request-header` | (SESSION) | The request header in force after SESSION's last header event, or NIL. |
| function | `session-seq` | (VALUE) | Admit VALUE as the sequence number of one existing event in a session log. |
| class | `session-store` |  | The in-memory session store, registered as the `sessions' service. |
| function | `session-store-announce` | (STORE SESSION) | Emit `session/created' exactly once for an entered SESSION. |
| function | `session-store-create` | (STORE CTX &OPTIONAL ID OPTIONS) | Create a session owned by CTX's fiber, and answer it live. |
| function | `session-store-enter` | (STORE CTX SESSION) | Enter a prepared SESSION into STORE and answer its detach disposer. |
| function | `session-store-flush` | (STORE SESSION) | Run every `session/flush' listener and report whether any took part. |
| function | `session-store-fork` | (STORE CTX SOURCE &OPTIONAL BOUNDARY CHILD-SESSION-ID) | Create a live child session from a stable prefix of a live SOURCE. |
| function | `session-store-get` | (STORE ID) | The live session named ID, or NIL when no live session has that id. |
| function | `session-store-list` | (STORE) | All live sessions, in creation order, as a fresh list. |
| function | `session-store-message-projections` | (STORE) | The borrowed message-projection definitions. |
| function | `session-store-prepare` | (STORE &OPTIONAL ID OPTIONS) | Build a session WITHOUT entering it into the store. |
| function | `session-store-register-message-projection` | (STORE CTX PROJECTION) | Register one event interpreter for live creation, restore, and fork. |
| function | `session-surface` | (SESSION) | The ordered surface over SESSION's event log. |
| generic | `session-title-event-title` | (OBJECT) |  |
| function | `session-tool-history` | (SESSION) | The tool history folded from SESSION's committed headers and developer messages. |
| function | `snapshot-session-event` | (EVENT) | Detach EVENT while preserving deep immutability for its identified message. |
| condition | `source-seqs-duplicate-error` |  | A citation list names the same event twice. |
| condition | `source-seqs-empty-error` |  | An event states an empty `sourceEventSeqs', which cites nothing. |
| condition | `source-seqs-missing-shadowed-error` |  | A replacement does not cite every surface node it shadows, so a replay could |
| generic | `source-seqs-missing-shadowed-error-missing` | (CONDITION) |  |
| condition | `source-seqs-not-array-error` |  | An event states `sourceEventSeqs' as something other than an array. |
| generic | `source-seqs-not-array-error-seq` | (CONDITION) |  |
| condition | `source-seqs-not-earlier-error` |  | An event cites a position at or after its own, which no reader could follow. |
| generic | `source-seqs-not-earlier-error-seq` | (CONDITION) |  |
| generic | `source-seqs-not-earlier-error-source` | (CONDITION) |  |
| condition | `source-seqs-not-safe-integers-error` |  | A citation is not a densely stated non-negative safe integer position. |
| generic | `source-seqs-not-safe-integers-error-type` | (CONDITION) |  |
| class | `step-end-event` |  |  |
| generic | `step-end-event-step` | (OBJECT) |  |
| generic | `step-end-event-step-present-p` | (OBJECT) |  |
| generic | `step-end-event-turn` | (OBJECT) |  |
| generic | `step-end-event-turn-present-p` | (OBJECT) |  |
| class | `step-start-event` |  |  |
| generic | `step-start-event-step` | (OBJECT) |  |
| generic | `step-start-event-step-present-p` | (OBJECT) |  |
| generic | `step-start-event-turn` | (OBJECT) |  |
| generic | `step-start-event-turn-present-p` | (OBJECT) |  |
| function | `surface-eligible-type-p` | (TYPE) | Whether TYPE is one of the four message-producing event types. |
| function | `surface-fold-nodes` | (RESULT) | The current surface event sequences of a fold result, in model-visible order. |
| function | `surface-fold-projected-messages` | (RESULT) | The projected messages a fold result holds, keyed by original event sequence. |
| function | `surface-fold-replacement-end` | (REPLACEMENT) | The declared inclusive end sequence of the replaced range. |
| function | `surface-fold-replacement-seq` | (REPLACEMENT) | The sequence number of the event that replaced a prior surface range. |
| function | `surface-fold-replacement-shadowed-seqs` | (REPLACEMENT) | The surface entries the operation actually removed, in surface order. |
| function | `surface-fold-replacement-start` | (REPLACEMENT) | The declared inclusive start sequence of the replaced range. |
| function | `surface-fold-replacements` | (RESULT) | The replacement operations a fold result observed, in event order. |
| class | `surface-manager` |  | Incremental ordered surface view and append-boundary validator. |
| function | `surface-manager-content-generation` | (MANAGER) | The monotonic count of committed replacements and plugin-owned message changes. |
| function | `surface-manager-derive-event-message` | (MANAGER EVENT) | Project EVENT with every committed message projection applied. |
| function | `surface-manager-nodes` | (MANAGER) | The current surface event sequences, in model-visible order. |
| function | `surface-manager-replace-generation` | (MANAGER) | The monotonic count of committed positional replacements. |
| function | `surface-manager-validate-next` | (MANAGER EVENT) | Validate the next candidate without mutating the committed surface. |
| condition | `surface-marker-missing-error` |  | A message-producing event carries no surface marker, so it never entered the |
| generic | `surface-marker-missing-error-type` | (CONDITION) |  |
| condition | `surface-not-eligible-error` |  | An event type that produces no message carries one of the surface markers. |
| generic | `surface-not-eligible-error-marker` | (CONDITION) |  |
| generic | `surface-not-eligible-error-type` | (CONDITION) |  |
| function | `surface-op-end-seq` | (OP) | The inclusive last sequence number a replace operation shadows. |
| condition | `surface-op-invalid-error` |  | A surface marker is neither `:append' nor a replacement record. |
| generic | `surface-op-invalid-error-type` | (CONDITION) |  |
| condition | `surface-op-replace-invalid-error` |  | A replacement marker is a record but not the exact positional-replacement |
| generic | `surface-op-replace-invalid-error-type` | (CONDITION) |  |
| function | `surface-op-start-seq` | (OP) | The inclusive first sequence number a replace operation shadows. |
| condition | `system-head-rewrite-error` |  | A replacement covers surface node 0 while that node is the system prompt, which |
| class | `system-message-event` |  |  |
| class | `todo-write-event` |  |  |
| generic | `todo-write-event-todos` | (OBJECT) |  |
| class | `tool-call-event` |  |  |
| generic | `tool-call-event-arguments` | (OBJECT) |  |
| generic | `tool-call-event-call-id` | (OBJECT) |  |
| generic | `tool-call-event-name` | (OBJECT) |  |
| generic | `tool-call-event-step` | (OBJECT) |  |
| generic | `tool-call-event-turn` | (OBJECT) |  |
| function | `tool-history-apply` | (PROJECTION EVENT) | Consume the next committed EVENT, in log order, into PROJECTION. |
| class | `tool-history-projection` |  | The incrementally folded tool history of one session. |
| function | `tool-history-snapshot` | (PROJECTION) | The immutable `:TOOLS'/`:UPDATES' snapshot PROJECTION currently describes. |
| condition | `tool-result-error-block-error` |  | A `tool/result' states `error' but its first content block does not mark the |
| generic | `tool-result-error-block-error-subject` | (CONDITION) |  |
| class | `tool-result-event` |  |  |
| condition | `tool-rewrite-arity-error` |  | A `tool/result' replacement does not shadow exactly one current node. |
| condition | `tool-rewrite-content-error` |  | A `tool/result' replacement changes more than the content block, so two events |
| condition | `tool-rewrite-target-error` |  | A `tool/result' replacement targets a node that is not a current `tool/result'. |
| class | `turn-end-event` |  |  |
| generic | `turn-end-event-reason` | (OBJECT) |  |
| generic | `turn-end-event-reason-present-p` | (OBJECT) |  |
| generic | `turn-end-event-turn` | (OBJECT) |  |
| generic | `turn-end-event-turn-present-p` | (OBJECT) |  |
| class | `turn-start-event` |  |  |
| generic | `turn-start-event-turn` | (OBJECT) |  |
| generic | `turn-start-event-turn-present-p` | (OBJECT) |  |
| condition | `unseeded-inherited-count-error` |  | An unseeded session was given a nonzero inherited prefix length. |
| class | `user-message-event` |  | A `:user/message' event whose payload is the typed message. |
| generic | `user-message-event-message` | (OBJECT) |  |
| function | `validate-session-event-data` | (EVENT SUBJECT) | Reject noncanonical request-header fields and contradictory tool failures. |
| function | `validate-surface-metadata` | (EVENT) | Validate EVENT's surface metadata without checking it against any log. |
| generic | `working-directory-change-event-cwd` | (OBJECT) |  |

