;;;; index.lisp --- the PTC execution seam and its exclusion tables
;;;;
;;;; Port of @deepseek-ai/dsh-ptc-runtime (src/index.ts), and of the Cordis
;;;; service shape into a native one.
;;;;
;;;; The service definition for running one model-written program against host
;;;; async bindings.  Runtimes know nothing about tools or sessions; consumers own
;;;; those concerns.
;;;;
;;;; The four exclusion tables and +PTC-RUNTIME-SERVICE-NAME+ are imported from the
;;;; legacy package and re-exported (see PACKAGE.LISP), not copied: a backend
;;;; imports one shared table rather than re-declaring it, and a consumer resolves
;;;; one shared key.  Everything else in this file is the seam this package owns.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service is a plain native service, not a `cordis:service'
;;;;     The tree still mounts the legacy provider, so the adapter maps this class
;;;;     onto +PTC-RUNTIME-SERVICE-NAME+; a framework service would be activated a
;;;;     second time by that provide (see docs/migration-playbook.md section 2.8).
;;;;     ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse, which
;;;;     is the same contract the sibling native seams keep even when the list is
;;;;     empty.
;;;;
;;;;   The members are generic functions
;;;;     `language' and `isolation' are abstract readonly members upstream and
;;;;     `executionInstructions', `sandboxMode', and `timeout' are getters with
;;;;     defaults.  Each is a generic function here: the three with defaults keep
;;;;     them in their base method, and the two without signal, which is what an
;;;;     unimplemented member does in this port.  `language', `isolation',
;;;;     `resolve', and `run' are the abstract members; a provider states which it
;;;;     implements by overriding them and inherits the refusal for the rest,
;;;;     through UNIMPLEMENTED-OPERATION-ERROR.
;;;;
;;;;   There is no asynchrony
;;;;     `run' answers a promise upstream and its value here.  What the promise
;;;;     bought is that a provider may perform I/O before answering, and a
;;;;     synchronous function leaves that same freedom.  Program failures are
;;;;     result fields in both, never a signal out of `run'.
;;;;
;;;;   `AbortSignal' is the timeout package's signal
;;;;     The cancellation field of a request or spec is a
;;;;     EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, read with ABORT-SIGNAL-ABORTED-P and
;;;;     ABORT-SIGNAL-REASON.  The type is named in the docstrings rather than
;;;;     imported, because nothing in this file reads a signal.
;;;;
;;;; The legacy protocol is bridged both ways at the end of this file: the legacy
;;;; generic functions are specialized on this class, and this file's generics on
;;;; the legacy class, so a consumer that has not switched its imports (and the
;;;; tree row that still mounts the legacy provider) and a native consumer meet
;;;; whichever object they hold.  The bridge goes away with the legacy package.

(in-package #:eikonal.harness.native.ptc-runtime)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +PTC-RUNTIME-SERVICE-NAME+ and the four exclusion tables are imported from the
;;; legacy package: the row's `:provide' alist maps this service onto the exact
;;; symbol a consumer already resolves, and one shared table is what makes the
;;; portability promise real.  They are re-exported above.

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service ptc-runtime
    (:documentation
     "One PTC execution backend, as a consumer and a deployment see it.

Subclass it, implement RESOLVE and RUN plus the two abstract descriptors, and
mount the subclass as a native service.  The adapter's `:provide' entry maps the
instance's own name onto +PTC-RUNTIME-SERVICE-NAME+, which is the key a consumer
resolves, so a composition cannot mount two providers under one tree key.

A native provider's own service name is what the native context knows it by; the
DEFINE-SERVICE default is the seam keyword and every subclass inherits it, which is
the native form of the source's constructor pinning every backend to the same
name.  An explicit `:name' is left alone.

DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.  The abstract
seam owns no registration of its own, so the list starts empty; a concrete
provider that registers something pushes each disposer here.

Program, budget, abort, and substrate failures resolve in the result; only
service-definition contract misuse signals.  An implementation bridges
structured-cloneable bindings, materializes each declared namespace rejection
class, treats programs as hostile peers, isolates runs from one another, and
terminates and awaits in-flight runs during disposal.")
  ((disposers :initform '() :accessor ptc-runtime-disposers)))

(defmethod activate ((runtime ptc-runtime))
  "Start RUNTIME and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete provider that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which is
what makes a partial ACTIVATE safe to roll back."
  (setf (ptc-runtime-disposers runtime) '())
  runtime)

(defmethod deactivate ((runtime ptc-runtime))
  "Run every disposer RUNTIME owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete provider's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (ptc-runtime-disposers runtime)))
    (funcall dispose))
  (setf (ptc-runtime-disposers runtime) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; What a deployment can tell apart
;;; ---------------------------------------------------------------------------

(defgeneric ptc-runtime-program-format (runtime)
  (:documentation
   "Whether RUNTIME evaluates a program as a function body, a REPL, or a script.

`:FUNCTION-BODY' means the program may `return` a result and is type-stripped;
`:REPL' means it is evaluated as a program and prints its output; `:SCRIPT' means
it is evaluated as a sequence of statements with top-level await and no `return'
position.  The value selects the model-facing syntax contract and the `run_code'
schema flavor, so a runtime whose evaluation differs MUST override this reader
rather than let the model be told about a `return` position it does not have.")
  (:method ((runtime t))
    (declare (ignore runtime))
    :function-body))

(defgeneric ptc-runtime-retains-state (runtime)
  (:documentation
   "Whether RUNTIME keeps memory between one program and the next.

The base answer is NIL: a per-call runtime starts each program clean.  A provider
that keeps state for the state owner overrides this and continues to implement
RELEASE, which is what the original's `retainsState' getter plus `release(owner)'
pair states.  Consumers ask this reader instead of inferring retention from
`PROGRAM-FORMAT', because `:REPL' and `:SCRIPT' do not by themselves say whether
the backend keeps memory.")
  (:method ((runtime t))
    (declare (ignore runtime))
    nil))

(defgeneric ptc-runtime-language (runtime)
  (:documentation
   "The source language PTC-RUNTIME-RUN expects a program to be written in.

A lowercase identifier.  Informational, not gating: a consumer that generates
language-specific presentation (typed SDK stubs, usage instructions) switches on
it and fails loud on a language it cannot present.  Well-known values are
\"typescript\" and \"python\", the two the tool layer presents; the TypeScript
backend is released, the Python backend is experimental and private.")
  (:method ((runtime ptc-runtime))
    (%unimplemented runtime 'language)))

(defgeneric ptc-runtime-isolation (runtime)
  (:documentation
   "The execution substrate RUNTIME uses, as a lowercase identifier.

Informational, not gating: a descriptor so deployments and diagnostics can tell
backends apart, not a security claim.  Well-known values are \"worker-thread\",
\"process\", and \"container\".")
  (:method ((runtime ptc-runtime))
    (%unimplemented runtime 'isolation)))

(defgeneric ptc-runtime-execution-instructions (runtime)
  (:documentation
   "Provider-owned program usage guidance, for consumers to present alongside the
source language, or an empty string when the provider offers none.")
  (:method ((runtime ptc-runtime))
    (declare (ignore runtime))
    ""))

(defgeneric ptc-runtime-sandbox-mode (runtime)
  (:documentation
   "The deployment file-policy mode RUNTIME confines with, or NIL.

NIL means the provider has no confinement support at all, which is a capability
fact rather than a policy choice.  Otherwise one of :READ-ONLY,
:WORKSPACE-WRITE, or :DANGER-FULL-ACCESS, the original's `SandboxMode'.")
  (:method ((runtime ptc-runtime))
    (declare (ignore runtime))
    nil))

(defgeneric ptc-runtime-timeout (runtime)
  (:documentation
   "The configured numeric elapsed-time defaults and cap, or NIL.

A plist (:default-ms N :max-ms N), or NIL when the provider supports no per-call
timeout override.")
  (:method ((runtime ptc-runtime))
    (declare (ignore runtime))
    nil))

;;; ---------------------------------------------------------------------------
;;; One program
;;; ---------------------------------------------------------------------------

(defgeneric ptc-runtime-resolve (runtime request)
  (:documentation
   "Resolve supported options and provider defaults before execution.

REQUEST is the caller's input, a plist:

  (:program TEXT
   :bindings #(NAMESPACE…)
   [:cwd TEXT] [:timeout-ms N|NIL] [:sandbox-policy PLIST] [:signal SIGNAL])

PROGRAM is the source, in RUNTIME's PTC-RUNTIME-LANGUAGE.  It runs as the body of
an async function: top-level await and return are available, and the completion
value becomes the result's :VALUE.

BINDINGS is a vector of namespace plists, each
(:global TEXT :functions TABLE [:error-class PLIST]).  GLOBAL is the identifier
the program sees: it must match the language-portable subset
`[A-Za-z_][A-Za-z0-9_]*' and no language's reserved words (+PORTABLE-RESERVED-
WORDS+), so the same namespace list works against every backend — a JavaScript-
only spelling like `$tools' is refused by design, not just by the Python backend.
A name that satisfies the identifier rule but names a backend-owned slot
(+RESERVED-BINDING-GLOBALS+) is refused everywhere too.  FUNCTIONS is a hash
table, tested with EQUAL, whose keys are the exact names the program calls and
whose values are functions of one argument (the args plist) answering a lossless
JSON value; names like `__proto__' or `constructor' are ordinary own properties.
ERROR-CLASS, when given, is (:name TEXT :member-name-property TEXT) and declares
a program-visible typed rejection for the namespace: the runtime injects a real
error constructor under :NAME, rejected member calls become its instances, and
the member name is exposed through :MEMBER-NAME-PROPERTY.  Both strings follow
the same portable-identifier rule, and the property name is refused when it is in
+RESERVED-ERROR-MEMBERS+ or a dunder form.

CWD is the working directory in the mounted filesystem and subprocess execution
world.  TIMEOUT-MS is the elapsed execution budget in milliseconds: omitting it
uses provider defaults, and NIL requests no deadline.  SANDBOX-POLICY is the
resolved authority for this execution; a provider without confinement refuses an
explicit policy.  SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that aborts the run:
the runtime stops the program hard, even mid-loop, and resolves with a failure of
kind :ABORT.  In-flight binding calls are the CALLER's to settle — the runtime
only stops asking.

Answers the spec PTC-RUNTIME-RUN takes, which is REQUEST with :CWD an absolute
directory, :TIMEOUT-MS a positive finite budget after provider capping or NIL for
no deadline, and every unsupported choice either removed or refused.  Signals
when an explicit choice is invalid or unsupported by this provider.")
  (:method ((runtime ptc-runtime) request)
    (declare (ignore request))
    (%unimplemented runtime 'resolve)))

(defgeneric ptc-runtime-run (runtime spec)
  (:documentation
   "Execute SPEC and answer the run's outcome.

SPEC is PTC-RUNTIME-RESOLVE's answer, so it never carries a missing directory or
deadline choice.

The outcome is a plist, and a program's failure is a FIELD on it rather than a
signal out of this method — reporting a failed program is the caller's job, not
an exception path:

  (:logs #(TEXT…) [:value JSON] [:sandbox PLIST] [:error PLIST])

:LOGS is the captured text, one entry per emission; each source channel preserves
emission order and interleaving across independent channels is backend-dependent.
:VALUE is the program's completion value (its top-level return), present when it
ran to completion and the value crossed the runtime's lossless-JSON boundary;
invalid or over-limit completions fail the run instead of substituting a rendered
string, so a failed or value-less run leaves it absent.  :SANDBOX, when the
provider enforces file policy, is (:mode MODE :denied BOOLEAN [:enforcement X]):
the file-effect mode used, whether program failure text matched backend
diagnostics (not enforcement proof or an exhaustive denial record), and the
completeness the confining backend reported, which is absent for full access.

:ERROR, present exactly when the run failed, is (:kind KEYWORD :message TEXT).
MESSAGE is human-readable detail suitable for feeding back to a model to
self-correct, and :KIND is one of the eight orthogonal outcomes, reported
independently because a budget expiry is not an exception and an abort is not a
timeout:

  :EXCEPTION           the program threw, or failed to parse or transform
  :TIMEOUT             an implementation-owned budget expired; MESSAGE says which
  :ABORT               the request's signal fired
  :WORKER-EXIT         the execution substrate died without settling (e.g. OOM)
  :INVALID-OUTPUT      the completion value was not lossless JSON
  :OUTPUT-LIMIT        the serialized logs, value, or diagnostic exceeded the cap
  :PROTOCOL            the program sent invalid or over-budget control traffic
  :SANDBOX-UNAVAILABLE required confinement could not be established")
  (:method ((runtime ptc-runtime) spec)
    (declare (ignore spec))
    (%unimplemented runtime 'run)))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, legacy provider -> native consumer
;;; ---------------------------------------------------------------------------
;;; The tree row still mounts the legacy PTC-RUNTIME provider while consumers
;;; switch their imports, so a native consumer may hold the legacy object.  Every
;;; native generic therefore dispatches the legacy class through the legacy generic
;;; of the same role, so both spellings see one runtime and no call shape moves.
;;; The legacy package stays a dependency for exactly this reason: it owns
;;; +PTC-RUNTIME-SERVICE-NAME+, the exclusion tables, the class, and the operations
;;; being forwarded.  The bridge goes away with it.

(defmethod ptc-runtime-program-format
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-program-format runtime))

(defmethod ptc-runtime-retains-state
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-retains-state runtime))

(defmethod ptc-runtime-language
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-language runtime))

(defmethod ptc-runtime-isolation
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-isolation runtime))

(defmethod ptc-runtime-execution-instructions
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-execution-instructions runtime))

(defmethod ptc-runtime-sandbox-mode
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-sandbox-mode runtime))

(defmethod ptc-runtime-timeout
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime))
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-timeout runtime))

(defmethod ptc-runtime-resolve
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime) request)
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-resolve runtime request))

(defmethod ptc-runtime-run
    ((runtime eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime) spec)
  (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-run runtime spec))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native provider -> legacy consumer
;;; ---------------------------------------------------------------------------
;;; The other direction, so a legacy consumer that has not switched its imports
;;; sees a native provider the way it saw a legacy one: the row is not swapped
;;; yet, but a composition may already provide a native runtime and a legacy
;;; caller must keep working.  Each legacy generic dispatches the native class
;;; through the native generic above.  Both directions are one file because they
;;; are one seam, and both go away with the legacy package.

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-program-format
    ((runtime ptc-runtime))
  (ptc-runtime-program-format runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-retains-state
    ((runtime ptc-runtime))
  (ptc-runtime-retains-state runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-language
    ((runtime ptc-runtime))
  (ptc-runtime-language runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-isolation
    ((runtime ptc-runtime))
  (ptc-runtime-isolation runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-execution-instructions
    ((runtime ptc-runtime))
  (ptc-runtime-execution-instructions runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-sandbox-mode
    ((runtime ptc-runtime))
  (ptc-runtime-sandbox-mode runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-timeout
    ((runtime ptc-runtime))
  (ptc-runtime-timeout runtime))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-resolve
    ((runtime ptc-runtime) request)
  (ptc-runtime-resolve runtime request))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-run
    ((runtime ptc-runtime) spec)
  (ptc-runtime-run runtime spec))
