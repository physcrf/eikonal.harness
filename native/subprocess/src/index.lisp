;;;; index.lisp --- the subprocess capability seam
;;;;
;;;; Port of `packages/subprocess/subprocess/src/index.ts'.
;;;;
;;;; The capability seam registered as the `subprocess' service: execution-world
;;;; executable lookup, fully specified provider-managed process ranges with raw
;;;; or collected stdio, and one terminal-process primitive.  Command defaulting,
;;;; shell semantics, deadlines, protocol framing, terminal readiness, and
;;;; presentation belong to consumers; the local implementation lives in
;;;; `eikonal.harness.native.subprocess-local' as it lives in
;;;; `@deepseek-ai/dsh-subprocess-local' upstream.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The service name is the symbol SUBPROCESS, not the string "subprocess"
;;;;     `super(ctx, 'subprocess')' names the service with a string and a consumer
;;;;     reads it as the property `ctx.subprocess'.  This port resolves a service
;;;;     by the name it was registered under, and its convention for a camelCase
;;;;     property is a kebab-case symbol, so the name is +SUBPROCESS-SERVICE-NAME+
;;;;     and a consumer imports that constant rather than writing the spelling
;;;;     twice.  See EIKONAL.HARNESS.SANDBOX.SANDBOX and EIKONAL.HARNESS.PTC-RUNTIME.PTC-RUNTIME for the
;;;;     same decision.
;;;;
;;;;   The abstract methods are generic functions
;;;;     `resolveExecutable', `terminalEnvironment', `spawn', and
;;;;     `spawnTerminal' are abstract upstream and generic functions here, whose
;;;;     base method signals — which is what an unimplemented member does in this
;;;;     port.
;;;;
;;;;   `dsh-http-proxy' is not imported, and the overlay it supplies is not ported
;;;;     `scrubbedParentEnv' ends by applying `proxyEnvironmentForChild()' over the
;;;;     scrub: the names the user exported, restored over this process's own
;;;;     normalization, plus `NODE_USE_ENV_PROXY', the flag a child Node needs to
;;;;     honor them at all.  Both halves are answers to problems this port does
;;;;     not have.  The flag is Node's — it tells a Node child to read the
;;;;     variables, and a Common Lisp child reads them by itself.  The restore
;;;;     undoes a normalization that belongs to the absent `dsh-http-proxy' port:
;;;;     nothing here rewrites a proxy name, so what the user exported is already
;;;;     what the scrub passes through, and a name the user never set is never
;;;;     added.  Should a proxy port arrive, this is where its answers get applied.
;;;;
;;;;   The `declare module' augmentation is not ported
;;;;     `interface Context { subprocess: SubprocessRuntime }' is a compile-time
;;;;     declaration with no runtime counterpart; a consumer resolves the service
;;;;     by +SUBPROCESS-SERVICE-NAME+ instead.
;;;;
;;;;   The environment is read from the process, not from a snapshot
;;;;     `process.env' is the live environment of the running process, including
;;;;     names the boot layer set after the process started.  SB-EXT:POSIX-ENVIRON
;;;;     reads the same thing, and it is what EIKONAL.HARNESS.UTIL.LAUNCH-ENVIRONMENT reads for
;;;;     its process layer.

(in-package #:eikonal.harness.native.subprocess)

;;; ---------------------------------------------------------------------------
;;; The credential scrub
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +sensitive-env-fragments+ '("KEY" "PASSWORD" "SECRET" "TOKEN")
  :test #'equalp
  :documentation "The fragments whose presence in an environment name makes it credential-shaped.

The original tests `/KEY|PASSWORD|SECRET|TOKEN/i' against the whole name, so the
match is a substring one and ignores case.  A name is dropped when it contains
any of the four, which is the one heuristic every in-repo spawner shares.")

(defun sensitive-env-name-p (name)
  "Whether NAME is credential-shaped and must not reach a child implicitly.

The harness's own `DEEPSEEK_API_KEY' and every other secret must not leak into a
spawned process.  A deliberately forwarded entry survives anyway, because explicit
environment layers merge after the scrub."
  (some (lambda (fragment)
          (search fragment name :test #'char-equal))
        +sensitive-env-fragments+))

(defun %process-environment ()
  "The inherited environment as a (NAME . VALUE) alist, in the order it is stored.

Only the first `=' separates the name, since a value may contain more."
  (loop for entry in (sb-ext:posix-environ)
        for separator = (position #\= entry)
        when separator
          collect (cons (subseq entry 0 separator)
                        (subseq entry (1+ separator)))))

(defun scrubbed-parent-env ()
  "The ambient parent environment minus credential-shaped names and DSH_* names.

This is the canonical base every harness child starts from.  `PATH', `HOME',
locale, and proxy variables survive, so a child CLI runs normally; harness identity
never leaks implicitly, and a deliberately forwarded credential or current `DSH_*'
fact goes through the spec's explicit environment, which merges after this scrub.
Both scrubs match case-insensitively; see SENSITIVE-ENV-NAME-P and
EIKONAL.HARNESS.ENVIRONMENT-NAME-P.

The answer is a fresh alist, so a caller may merge onto it without disturbing the
process environment.  The original ends by applying a Node-shaped proxy overlay
here; see the file header for why this port does not.
  "
  (loop for (name . value) in (%process-environment)
        unless (or (sensitive-env-name-p name)
                   (eikonal.harness.environment-name-p name))
          collect (cons name value)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defconstant +subprocess-service-name+ 'subprocess
  "The name the subprocess runtime registers under, as a context key.

The original names it with the string \"subprocess\", which is the property a
consumer reaches.  A symbol is what this port's service names are, and a consumer
imports this constant rather than writing the spelling a second time.")

(define-service subprocess-runtime
    (:documentation
     "Abstract subprocess service, provided to the surrounding tree as `subprocess'.

Subclass it, implement SUBPROCESS-SPAWN, and mount the subclass as one native
service.  One implementation per tree key: the adapter's `:provide' step fails on
a duplicate, which is the same one-provider-per-context rule the source got from
Cordis' duplicate-service guard.  A native provider's own service name is what the
native context knows it by, so the adapter's `:provide' entry maps that name onto
+SUBPROCESS-SERVICE-NAME+.

DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.  The abstract
seam owns no registration of its own, so the list starts empty; a concrete
provider that registers something pushes each disposer here.

Semantics every implementation must honor:

  - Executable paths belong to one execution world, shared with the filesystem
    provider mounted alongside this service.
  - SUBPROCESS-SPAWN answers a live handle; it does not wait.  Target identity
    remains provider-private, SUBPROCESS-HANDLE-DONE answers the spawned command's
    exit facts, and a spawn or provider failure is signalled there or from the
    spawn itself.
  - Collect-mode readers are offset-based and non-consuming, so independent
    readers never consume one another's output; a lossy read reports truncation and
    the spill file holding the complete stream when one exists.  Piped streams are
    handed to the caller raw and are never buffered here.
  - SUBPROCESS-HANDLE-TERMINATE, and the spec's abort signal, start the
    provider's documented procedure against its managed range;
    SUBPROCESS-HANDLE-WAIT-FOR-EXIT observes that same range, so a
    consumer-owned teardown ladder can hold each tier on real quiescence.  Each
    provider documents its signalling and observability limits.
  - Disposing the service terminates every still-running managed process and
    awaits its exit.
  - SUBPROCESS-SPAWN-TERMINAL owns terminal allocation, text transport, foreground
    groups, signalling, and whole-session quiescence behind one termination method;
    readiness and persistent-shell policy stay in the PTY consumer.  Its output
    stream ends after queued terminal output when the top-level process exits.")
  ((disposers :initform '() :accessor subprocess-runtime-disposers)))

(defmethod activate ((runtime subprocess-runtime))
  "Start RUNTIME and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete provider that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which is
what makes a partial ACTIVATE safe to roll back."
  (setf (subprocess-runtime-disposers runtime) '())
  runtime)

(defmethod deactivate ((runtime subprocess-runtime))
  "Run every disposer RUNTIME owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete provider's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (subprocess-runtime-disposers runtime)))
    (funcall dispose))
  (setf (subprocess-runtime-disposers runtime) '())
  (values))

(defgeneric subprocess-resolve-executable (runtime command &optional env signal)
  (:documentation
   "Resolve COMMAND to a canonical executable path in RUNTIME's execution world.

An absolute COMMAND is verified; a bare name is searched through the provider's
scrubbed PATH together with ENV, the explicit environment entries used for the
lookup.  A relative COMMAND containing a separator is refused rather than guessed
at, because the resolution base would be undefined.

SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that aborts the lookup.

Signals SUBPROCESS-EXECUTABLE-NOT-FOUND-ERROR when no executable file is found.")
  (:method ((runtime subprocess-runtime) command &optional env signal)
    (declare (ignore command env signal))
    (%unimplemented runtime 'resolve-executable)))

(defgeneric subprocess-terminal-environment (runtime &optional signal)
  (:documentation
   "Inspect the shell-selection facts of RUNTIME's execution environment.

Answers `(:platform :POSIX|:WINDOWS [:default-shell TEXT])', where the default
shell is present only when the provider can resolve one.  Looking an executable up
and allocating a terminal remain separate operations.

SIGNAL, a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, cancels the inspection.")
  (:method ((runtime subprocess-runtime) &optional signal)
    (declare (ignore signal))
    (%unimplemented runtime 'terminal-environment)))

(defgeneric subprocess-spawn (runtime spec)
  (:documentation
   "Start one managed child process from the fully specified SPEC.

Answers the live handle: its streams and readers, its signalling members, and
SUBPROCESS-HANDLE-DONE.  This seam applies no defaults, so every disposition,
limit, and directory is explicit in SPEC.

Signals synchronously when the spec is pre-aborted or when its argv, directory,
environment, or grace period is invalid, before any handle exists.")
  (:method ((runtime subprocess-runtime) spec)
    (declare (ignore spec))
    (%unimplemented runtime 'spawn)))

(defgeneric subprocess-spawn-terminal (runtime spec)
  (:documentation
   "Allocate a real terminal and start one owned process session from SPEC.

This is the only non-pipe process primitive: the implementation owns terminal byte
I/O, foreground groups, signals, and whole-session quiescence.  Answers the live
handle once allocation has succeeded; where the original answers a promise, this
call has already waited.")
  (:method ((runtime subprocess-runtime) spec)
    (declare (ignore spec))
    (%unimplemented runtime 'spawn-terminal)))
