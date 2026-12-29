# eikonal.harness.native.host

> 由 `tools/reference.lisp` 从已加载的 image 生成（`do-external-symbols`
> + `sb-introspect` + `sb-mop` + `documentation`）；不要手改。

## EIKONAL.HARNESS.NATIVE.HOST

| 种类 | 名字 | 签名 / 槽 | 文档首行 |
| --- | --- | --- | --- |
| variable | `*dispatch-context*` |  | The context the event currently being dispatched was dispatched from. |
| variable | `+log-debug+` |  |  |
| variable | `+log-error+` |  |  |
| variable | `+log-info+` |  |  |
| variable | `+log-warn+` |  |  |
| variable | `+required-startup-entry-ids+` |  | Entry ids whose presence defines a usable application. |
| generic | `activate` | (SERVICE) | Start SERVICE. The context calls this in dependency order. |
| function | `activation-diagnostic` | (BIN-NAME FAILURES) | Render optional-only failures as one warning, without changing policy. |
| condition | `aggregate-error` |  |  |
| generic | `aggregate-error-detail` | (CONDITION) |  |
| generic | `aggregate-error-errors` | (CONDITION) |  |
| function | `apply-entry-patches` | (DATA PATCHES &OPTIONAL WARN) | Return a detached copy of DATA with every applicable PATCH applied. |
| function | `audit-startup-entries` | (THING BIN-NAME &KEY REQUIRED (WARN NIL)) | Apply startup policy to THING, a mounted tree or its host context. |
| macro | `cleanup-ignoring-errors` | (&BODY BODY) | Run BODY as a teardown step; its failure must not mask the condition being |
| function | `context-bail` | (CONTEXT NAME &REST ARGUMENTS) | Run listeners for NAME until one returns a non-NIL value. |
| generic | `context-children` | (OBJECT) |  |
| function | `context-effect` | (CONTEXT EXECUTE &OPTIONAL (LABEL anonymous)) | Run EXECUTE now and own the disposers it returns. |
| function | `context-emit` | (CONTEXT NAME &REST ARGUMENTS) | Dispatch NAME synchronously; listener return values are ignored. |
| generic | `context-events` | (OBJECT) |  |
| function | `context-extend` | (CONTEXT &KEY NAME (SHARE NIL) (FILTER NIL FILTER-SUPPLIED-P)) | Create a child scope of CONTEXT. |
| generic | `context-fiber` | (OBJECT) |  |
| generic | `context-filter` | (OBJECT) |  |
| function | `context-get` | (CONTEXT NAME &KEY (STRICT T)) | Read NAME as seen from CONTEXT. |
| function | `context-inject` | (CONTEXT DEPENDENCIES CALLBACK &KEY (NAME inject)) | Run CALLBACK in a child scope once every name in DEPENDENCIES resolves. |
| function | `context-log-error` | (CONTEXT CONDITION) | Report CONDITION through CONTEXT's logger without letting logging escape. |
| function | `context-logger` | (CONTEXT &OPTIONAL NAME) | A named logger facade over CONTEXT's logging service. |
| generic | `context-logger-service` | (OBJECT) |  |
| function | `context-mount-bundle` | (CONTEXT SERVICES &KEY (NAME bundle) PROVIDE CONFIG) | Mount SERVICES in one shared child scope of CONTEXT and answer its fiber. |
| function | `context-mount-service` | (CONTEXT SERVICE) | Register and activate SERVICE, in that order. |
| function | `context-mount-services` | (CONTEXT SERVICES) | Register and activate SERVICES in dependency order. |
| generic | `context-name` | (OBJECT) |  |
| function | `context-on` | (CONTEXT NAME CALLBACK &KEY PREPEND GLOBAL) | Register CALLBACK for event NAME, owned by CONTEXT's fiber. |
| function | `context-once` | (CONTEXT NAME CALLBACK &KEY PREPEND GLOBAL) | Register CALLBACK for NAME and dispose the listener before its first call. |
| function | `context-p` | (VALUE) |  |
| function | `context-parallel` | (CONTEXT NAME &REST ARGUMENTS) | Run every listener for NAME, then signal AGGREGATE-ERROR if any failed. |
| generic | `context-parent` | (OBJECT) |  |
| function | `context-provide` | (CONTEXT NAME VALUE &OPTIONAL CHECK) | Register VALUE as service NAME, owned by CONTEXT's fiber. |
| function | `context-reload` | (CONTEXT NAME) | Reload the active service registered as NAME. |
| generic | `context-root` | (OBJECT) |  |
| function | `context-scope` | (CONTEXT &KEY NAME (SHARE NIL) (FILTER NIL FILTER-SUPPLIED-P)) | A new scope under CONTEXT, CONTEXT-EXTEND with an optional FILTER. |
| function | `context-serial` | (CONTEXT NAME &REST ARGUMENTS) | Run listeners for NAME until one returns a non-NIL value. |
| function | `context-service` | (CONTEXT NAME &KEY (ERRORP T)) | The service NAME as seen from CONTEXT, or NIL when ERRORP is false. |
| function | `context-service-names` | (CONTEXT &KEY LOCAL) | Every service name visible from CONTEXT, sorted for a stable report. |
| function | `context-set` | (CONTEXT NAME VALUE) | Replace the value CONTEXT provides for NAME. |
| generic | `context-tree` | (OBJECT) |  |
| function | `context-unmount-service` | (CONTEXT SERVICE) | Deactivate SERVICE and withdraw its registration. |
| function | `context-waterfall` | (CONTEXT NAME &REST ARGUMENTS) | Compose listeners for NAME around the innermost continuation. |
| generic | `deactivate` | (SERVICE) | Stop SERVICE. The context calls this in reverse dependency order. |
| macro | `defharness` | (NAME LAMBDA-LIST &BODY BODY) | Define NAME as a harness composition tree over LAMBDA-LIST's configuration. |
| macro | `define-hosted-service` | (CLASS (HOST CONFIG) &BODY INITARGS) | State how CLASS is constructed against HOST from a row's CONFIG. |
| macro | `define-service` | (NAME (&KEY (DEPENDENCIES 'NIL) REQUIRES DOCUMENTATION (MIXINS 'NIL)) &BODY SLOTS) | Define NAME as a SERVICE subclass, plus a MAKE-NAME constructor. |
| condition | `dependency-cycle` |  |  |
| generic | `dependency-cycle-services` | (CONDITION) |  |
| function | `dispose-context` | (CONTEXT) | Dispose CONTEXT and every scope below it. Answers CONTEXT. |
| function | `dispose-tree` | (TREE) | Dispose the host a tree was mounted into. |
| condition | `duplicate-service` |  |  |
| generic | `duplicate-service-name` | (CONDITION) |  |
| function | `effect-disposers` | (INSTANCE) |  |
| function | `effect-label` | (INSTANCE) |  |
| function | `effect-live` | (INSTANCE) |  |
| function | `effect-live-p` | (EFFECT) | Whether EFFECT has not run yet. |
| function | `effect-p` | (OBJECT) |  |
| function | `emitter-capability` | (CONTEXT) | A function (NAME &REST ARGUMENTS) emitting event NAME from CONTEXT. |
| function | `entry-children` | (INSTANCE) |  |
| function | `entry-enabled-p` | (INSTANCE) |  |
| function | `entry-error` | (INSTANCE) |  |
| function | `entry-fiber` | (INSTANCE) |  |
| function | `entry-group-p` | (INSTANCE) |  |
| function | `entry-id` | (INSTANCE) |  |
| function | `entry-inject` | (INSTANCE) |  |
| function | `entry-injections` | (INSTANCE) |  |
| function | `entry-missing` | (INSTANCE) |  |
| condition | `entry-mount-failed` |  | One loader entry failed to mount; RETRY-SERVICE, SKIP-SERVICE, and ABORT-START |
| generic | `entry-mount-failed-failure` | (CONDITION) |  |
| generic | `entry-mount-failed-name` | (CONDITION) |  |
| function | `entry-name` | (INSTANCE) |  |
| function | `entry-options` | (INSTANCE) |  |
| function | `entry-outcome` | (ENTRY) | The STARTUP-OUTCOME of ENTRY, or NIL when it is active or disabled. |
| function | `entry-parent` | (INSTANCE) |  |
| function | `entry-phase` | (INSTANCE) |  |
| function | `entry-scope` | (INSTANCE) |  |
| function | `entry-service` | (INSTANCE) |  |
| function | `entry-services` | (INSTANCE) |  |
| function | `entry-state` | (INSTANCE) |  |
| function | `entry-tree` | (INSTANCE) |  |
| class | `event-bus` |  | The listeners of one host, keyed by canonical event name. |
| function | `event-bus-p` | (OBJECT) |  |
| function | `event-key` | (NAME) | Canonical hash key for the event NAME: a keyword. |
| function | `events-add-hook` | (BUS NAME LISTENER &KEY OWNER CONTEXT GLOBAL PREPEND) | Register LISTENER for NAME on BUS, appending unless PREPEND is set. |
| function | `events-dispatch` | (BUS MODE NAME ARGS CONTEXT) | The listener functions of BUS for NAME that CONTEXT admits, in dispatch order. |
| function | `events-listeners` | (BUS NAME) | The listener functions of BUS for NAME, in dispatch order. |
| function | `events-remove-hook` | (BUS NAME LISTENER) | Remove the first listener EQ to LISTENER for NAME on BUS. |
| function | `failure-detail` | (OUTCOME) | Render a failed OUTCOME's phase and original error. |
| function | `fiber-assert-active` | (FIBER) | Signal INACTIVE-EFFECT-ERROR unless FIBER can still acquire effects. |
| function | `fiber-await` | (FIBER) | Settle FIBER and re-signal the failure it recorded, if any. |
| generic | `fiber-cleanups` | (OBJECT) |  |
| generic | `fiber-context` | (OBJECT) |  |
| function | `fiber-ctx` | (VALUE) | The context of VALUE: a fiber's context, or VALUE itself when it is already one. |
| function | `fiber-dispose` | (FIBER-OR-CONTEXT) | Dispose a fiber, or the fiber of a context, and everything the scope owns. |
| generic | `fiber-error` | (OBJECT) |  |
| generic | `fiber-mounts` | (OBJECT) |  |
| generic | `fiber-parent` | (OBJECT) |  |
| generic | `fiber-state` | (OBJECT) |  |
| generic | `fiber-uid` | (OBJECT) |  |
| class | `host-context` |  | One scope of a native host: a registry, a fiber, and the realm above it. |
| function | `host-context-p` | (VALUE) |  |
| class | `host-entry` |  | One row of a mounted entry tree. |
| function | `host-entry-p` | (OBJECT) |  |
| condition | `host-error` |  |  |
| generic | `host-error-message` | (CONDITION) |  |
| class | `host-fiber` |  | The lifecycle state and cleanup list of one host context. |
| function | `host-fiber-p` | (VALUE) |  |
| function | `host-service` | (HOST NAME &KEY (ERRORP NIL)) | The service NAME as HOST sees it, or NIL when nothing provides it. |
| class | `host-tree` |  | One mounted entry tree. |
| function | `host-tree-p` | (OBJECT) |  |
| function | `inactive-diagnostic` | (FAILURE) | Stable per-entry text for a reload comparison or an optional warning. |
| condition | `inactive-effect-error` |  |  |
| function | `inactive-entries` | (THING) | Every entry of THING that is neither active nor disabled, with its reason. |
| class | `inactive-entry` |  | One inactive entry and the reason it is inactive. |
| function | `inactive-entry-entry` | (INSTANCE) |  |
| function | `inactive-entry-outcome` | (INSTANCE) |  |
| function | `inactive-entry-p` | (OBJECT) |  |
| function | `injected` | (NAME &KEY (ERRORP T)) | The value NAME had in the loader entry currently being constructed. |
| generic | `instantiate-hosted-service` | (NAME HOST CONFIG) | Construct the native service(s) NAME denotes against HOST from CONFIG. |
| condition | `invalid-effect-error` |  |  |
| generic | `invalid-effect-error-value` | (CONDITION) |  |
| function | `listener-capability` | (CONTEXT) | A function (NAME HANDLER) registering HANDLER on CONTEXT for event NAME. |
| class | `logger` |  | A named view of one logging service. |
| generic | `logger-context` | (OBJECT) |  |
| function | `logger-debug` | (LOGGER CONTROL &REST ARGUMENTS) | Log CONTROL at DEBUG level. CONTROL is a format control string. |
| function | `logger-error` | (LOGGER CONTROL &REST ARGUMENTS) | Log CONTROL at ERROR level. CONTROL is a format control string. |
| function | `logger-info` | (LOGGER CONTROL &REST ARGUMENTS) | Log CONTROL at INFO level. CONTROL is a format control string. |
| generic | `logger-level` | (OBJECT) |  |
| generic | `logger-name` | (OBJECT) |  |
| function | `logger-p` | (VALUE) |  |
| generic | `logger-service` | (OBJECT) |  |
| generic | `logger-service-messages` | (OBJECT) |  |
| function | `logger-service-p` | (VALUE) |  |
| generic | `logger-service-sink` | (OBJECT) |  |
| generic | `logger-service-threshold` | (OBJECT) |  |
| function | `logger-warn` | (LOGGER CONTROL &REST ARGUMENTS) | Log CONTROL at WARN level. CONTROL is a format control string. |
| function | `make-context` | (&REST ARGUMENTS) | MAKE-HOST-CONTEXT under the short name services and tests use. |
| function | `make-event-bus` | (&KEY ((HOOKS HOOKS) (MAKE-HASH-TABLE TEST 'EQUAL)) ((LOCK LOCK) (MAKE-MUTEX NAME native host event bus))) |  |
| function | `make-host-context` | (&KEY (NAME host) LOG-SINK (LOG-THRESHOLD +LOG-DEBUG+) (LOG-BUFFER-SIZE 1000) LOGGER EVENTS) | Create a root host context. |
| function | `make-logger` | (&KEY (NAME host) LEVEL SERVICE CONTEXT) | A logger facade over SERVICE, named NAME. |
| function | `make-logger-service` | (&KEY SINK (THRESHOLD +LOG-DEBUG+) (BUFFER-SIZE 1000)) | A fresh logging service. |
| class | `message` |  | One rendered log record. |
| function | `message-args` | (INSTANCE) |  |
| function | `message-fiber` | (INSTANCE) |  |
| function | `message-level` | (INSTANCE) |  |
| function | `message-name` | (INSTANCE) |  |
| function | `message-p` | (OBJECT) |  |
| function | `message-sn` | (INSTANCE) |  |
| function | `message-text` | (INSTANCE) |  |
| function | `message-ts` | (INSTANCE) |  |
| function | `message-type` | (INSTANCE) |  |
| generic | `migrate-state` | (SERVICE) | Carry SERVICE's live state across a RELOAD-SERVICE. |
| condition | `missing-dependency` |  |  |
| generic | `missing-dependency-dependency` | (CONDITION) |  |
| generic | `missing-dependency-service` | (CONDITION) |  |
| function | `mount-host` | (&KEY ROWS PATCHES (NAME host) LOG-SINK (LOG-THRESHOLD +LOG-DEBUG+)) | Create a host, mount ROWS into it, and answer the host. |
| function | `mount-tree` | (HOST ROWS &KEY PATCHES) | Mount ROWS, a Lisp-data entry tree, into HOST. |
| generic | `reload-service` | (SERVICE) | Deactivate, migrate, and activate SERVICE in place. |
| function | `run-effect` | (EFFECT) | Run EFFECT's disposers newest first, once. Answers NIL. |
| class | `service` |  | One unit of the composition. |
| condition | `service-activation-failed` |  |  |
| generic | `service-activation-failed-cause` | (CONDITION) |  |
| generic | `service-activation-failed-service` | (CONDITION) |  |
| generic | `service-active-p` | (OBJECT) |  |
| generic | `service-config` | (SERVICE) | The raw configuration SERVICE was constructed with, or NIL. |
| generic | `service-ctx` | (SERVICE) | The context SERVICE was registered in. |
| generic | `service-dependencies` | (OBJECT) |  |
| condition | `service-entry-error` |  |  |
| generic | `service-entry-error-name` | (CONDITION) |  |
| condition | `service-error` |  |  |
| generic | `service-error-message` | (CONDITION) |  |
| generic | `service-name` | (OBJECT) |  |
| condition | `service-not-active` |  |  |
| generic | `service-owner` | (OBJECT) |  |
| function | `service-p` | (VALUE) | Whether VALUE is a SERVICE. |
| function | `startup-diagnostic` | (BIN-NAME FAILURES REQUIRED) | Group startup failures and pending services, marking every required entry. |
| class | `startup-entry-diagnostic` |  | An inactive entry's metadata, without the context or fiber behind it. |
| function | `startup-entry-diagnostic-fiber-state` | (INSTANCE) |  |
| function | `startup-entry-diagnostic-id` | (INSTANCE) |  |
| function | `startup-entry-diagnostic-module` | (INSTANCE) |  |
| function | `startup-entry-diagnostic-outcome` | (INSTANCE) |  |
| function | `startup-entry-diagnostic-p` | (OBJECT) |  |
| function | `startup-entry-diagnostic-required` | (INSTANCE) |  |
| condition | `startup-error` |  |  |
| generic | `startup-error-cause` | (CONDITION) |  |
| generic | `startup-error-entries` | (CONDITION) |  |
| class | `startup-outcome` |  | Why one entry is not active. |
| function | `startup-outcome-error` | (INSTANCE) |  |
| function | `startup-outcome-kind` | (INSTANCE) |  |
| function | `startup-outcome-missing` | (INSTANCE) |  |
| function | `startup-outcome-p` | (OBJECT) |  |
| function | `startup-outcome-phase` | (INSTANCE) |  |
| function | `tree-entries` | (INSTANCE) |  |
| function | `tree-host` | (INSTANCE) |  |
| function | `tree-patches` | (INSTANCE) |  |
| function | `tree-rows` | (INSTANCE) |  |
| condition | `unknown-service` |  |  |
| generic | `unknown-service-name` | (CONDITION) |  |

