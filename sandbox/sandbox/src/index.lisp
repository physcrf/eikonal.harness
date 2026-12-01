;;;; index.lisp --- the process-confinement seam and its fail-closed error
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox (src/index.ts).
;;;;
;;;; The same-world process-confinement capability seam: wrap exact subprocess argv
;;;; under a host-path file policy.  Containers, microVMs, and remote execution
;;;; replace the surrounding capability seam instead; this service shares the host
;;;; kernel and filesystem.
;;;;
;;;; Eight differences from the original:
;;;;
;;;;   A mode is a keyword
;;;;     `SandboxMode' is three strings upstream and three keywords here, so `case'
;;;;     and `cond' can dispatch by EQL.  Every model-facing text needs the lowercase
;;;;     spelling back, which is what %MODE-NAME is for; it also accepts a string,
;;;;     because an escalation target arrives as a tool argument.
;;;;
;;;;   The service name is the symbol SANDBOX, not the string "sandbox"
;;;;     `super(ctx, 'sandbox')' names the service with a string and a consumer reads
;;;;     it as the property `ctx.sandbox'.  This port resolves a service by the name
;;;;     it was registered under, and its convention for a camelCase property is a
;;;;     kebab-case symbol, so the name is +SANDBOX-SERVICE-NAME+ and a consumer
;;;;     imports that constant rather than writing the spelling twice.  See
;;;;     EIKONAL.HARNESS.PTC-RUNTIME.PTC-RUNTIME for the same decision.
;;;;
;;;;   The abstract method is a generic function
;;;;     `confine' is abstract upstream and a generic function here, whose base
;;;;     method signals — which is what an unimplemented member does in this port.
;;;;
;;;;   `HarnessError' is this port's condition
;;;;     A condition's type IS its identity, so `this.name = "SandboxUnavailableError"'
;;;;     has no counterpart: TYPEP and the class name carry what the original's `name'
;;;;     field carried, and HARNESS.ERROR.CODE carries the code.
;;;;     MAKE-SANDBOX-UNAVAILABLE-ERROR is the constructor, as MAKE-FS-ERROR is
;;;;     EIKONAL.HARNESS.FS.FS's.
;;;;
;;;;   The interfaces have no runtime counterpart
;;;;     `SandboxExecutionPolicy', `SandboxPolicy', `ConfinedArgv',
;;;;     `RunnerFailureRule', `SandboxEnforcement', and `ConfinedSandboxMode' are
;;;;     shapes of plain objects crossing this seam.  Their members are recorded on
;;;;     SANDBOX-CONFINE and on the classifiers in diagnostics.lisp, which are the
;;;;     code that reads them, and accessors land with the first consumer that needs
;;;;     one.
;;;;
;;;;   `SessionId' is not imported
;;;;     The original imports it from `dsh-session' for one optional member of
;;;;     `SandboxExecutionPolicy'; a session id is a string here, and nothing in this
;;;;     file reads one.
;;;;
;;;;   `AbortSignal' is the timeout package's signal, named in docstrings only
;;;;     The cancellation argument is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL.  Nothing here
;;;;     reads it, so the type is named rather than imported, which keeps that
;;;;     dependency off this package — the choice EIKONAL.HARNESS.PTC-RUNTIME made as well.
;;;;
;;;;   The `declare module' augmentation is not ported
;;;;     `interface Context { sandbox: SandboxProvider }' is a compile-time
;;;;     declaration with no runtime counterpart; a consumer resolves the service by
;;;;     +SANDBOX-SERVICE-NAME+ instead.

(in-package #:eikonal.harness.sandbox.sandbox)

;;; ---------------------------------------------------------------------------
;;; Shared spellings
;;; ---------------------------------------------------------------------------
;;; The two helpers the rest of the module needs.  They live here because this is
;;; the first component loaded, and because the mode vocabulary they serve is
;;; declared in this file upstream.

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The characters STRING-TRIM strips where the original calls `trim()'.

JavaScript trims a wider class, including `\\v', `\\f', and Unicode spaces.  A
justification or a fatal signature made only of those characters is treated the
same way by both — as blank — which is the outcome the original reaches.  See
escalation.lisp's header.")

(defun %mode-name (mode)
  "MODE as the lowercase name the model-facing texts spell.

A mode is a keyword here and a string upstream, and every text this module renders
carries the upstream spelling, so a keyword's name is lowercased.  A string is
lowercased too: an escalation target arrives from a tool argument rather than from
the closed vocabulary, and `\"UNKNOWN-MODE\"' has to render as the caller spelled
it."
  (string-downcase (string mode)))

;;; ---------------------------------------------------------------------------
;;; The fail-closed error
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +sandbox-unavailable-code+ "SANDBOX_UNAVAILABLE"
  :test #'equalp
  :documentation "Error code for a requested confined mode when no backend is usable.

The provider fails closed, and the code travels on a HARNESS.ERROR through the
tool-result channel so callers can distinguish missing confinement from command
failure.  A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(define-condition sandbox-unavailable-error (eikonal.harness.native.llm:harness.error) ()
  (:documentation
   "Signalled when SANDBOX-CONFINE cannot enforce the requested mode.

Carries +SANDBOX-UNAVAILABLE-CODE+ through the structured error channel, so a tool
result keyed on the code can tell a host without usable confinement from a command
that failed.  Build one with MAKE-SANDBOX-UNAVAILABLE-ERROR, which composes the
message and the code together."))

(defun make-sandbox-unavailable-error (mode &optional detail)
  "Build the fail-closed error for MODE, with DETAIL when execution discovered it.

MODE is the confined mode that was requested.  DETAIL is the sandbox runner's own
first fatal stderr line, present when the failure surfaced at execution time rather
than at wrap time; the original appends it as one more sentence and omits that
sentence entirely when it is absent, which is why the message is built in two
pieces."
  (make-condition
   'sandbox-unavailable-error
   :code +sandbox-unavailable-code+
   :message
   (concatenate
    'string
    "sandbox mode \""
    (%mode-name mode)
    "\" is requested but no sandbox backend is usable on this host; "
    "refusing to run the command unconfined. Install bubblewrap or run a Landlock-enforcing "
    "kernel (Linux), ensure sandbox-exec is usable (macOS), or ensure the ACL "
    "restricted-token runner can start (Windows) — otherwise switch the consumer to "
    "danger-full-access."
    (if detail (format nil " Runner failure: ~a" detail) ""))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defconstant +sandbox-service-name+ 'sandbox
  "The name the sandbox provider registers under, as a context key.

The original names it with the string \"sandbox\", which is the property a consumer
reaches.  A symbol is what this port's service names are, and a consumer imports
this constant rather than writing the spelling a second time.")

(cordis:defservice sandbox-provider (cordis:service)
    ()
  :documentation
  "Abstract process-sandbox service, registered as the `sandbox' service.

SANDBOX-CONFINE must answer enforcing argv or fail closed at wrap or
runner-execution time; silent unconfined passthrough is forbidden.  Functional
probes arbitrate multi-runner chains and may be skipped for a sole candidate, whose
own refusal remains the fail-closed end.

One implementation per context: a second load fails, the framework's standard
duplicate-service behavior.")

(defmethod initialize-instance :before ((provider sandbox-provider)
                                        &key name &allow-other-keys)
  "Pin the name every provider registers under, whatever the provider is called.

The original hardcodes `'sandbox'` in the base constructor, so a subclass that calls
`super` is registered under it no matter what the subclass is named.  A DEFSERVICE
class would instead register under its own name, which would make a provider
reachable only as `my-sandbox' and would leave a consumer that reads
+SANDBOX-SERVICE-NAME+ unable to find any provider at all.

The name has to be pinned in a :BEFORE method on this base class rather than in an
:AFTER method: CLOS runs :AFTER methods least-specific first, so SERVICE's own
:AFTER — the one that registers — would run before any :AFTER written on a subclass.
See EIKONAL.HARNESS.PTC-RUNTIME.PTC-RUNTIME:INITIALIZE-INSTANCE for the long form.

The caller's NAME is read from the keyword arguments rather than from the slot,
because a :BEFORE method runs before the slot initargs are stored, so the slot is
still unbound there.  An explicit :NAME is left alone."
  (unless name
    (setf (cordis:service-name provider) +sandbox-service-name+)))

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(defgeneric sandbox-confine (provider argv policy &optional signal)
  (:documentation
   "Wrap ARGV so it executes confined under POLICY on this host.

The caller spawns the returned argv in place of its own.

ARGV is a vector of strings: the exact argv the caller is about to spawn (program
plus arguments), NOT a shell string — a shell-shaped consumer passes
`#(\"bash\" \"-c\" COMMAND)`.  POLICY is the file-effect policy this execution runs
under, carried per call rather than fixed on the provider, because two consumers may
confine under different policies at the same instant (bash under :READ-ONLY while a
confined child agent needs its state directory writable) and an approved escalated
retry is a new call with a wider policy.  Its members are the original's
`SandboxPolicy':

  (:MODE MODE :WORKSPACE-ROOT TEXT [:SESSION-ID TEXT])

:MODE is one of :READ-ONLY, :WORKSPACE-WRITE, or :DANGER-FULL-ACCESS.
:WORKSPACE-ROOT is the absolute directory :WORKSPACE-WRITE may write under, carried
even under modes that do not consume it so a caller can resolve the policy once
before choosing the enforcement path.  :SESSION-ID is the opaque identity of the
calling session, which backends key per-session state off; it is absent for
agentless calls, which fall back to per-call backend state.  Defaulting and
resolution are an explicit step at the consumer boundary; the provider treats the
policy as fully specified.

SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL for cancellation while the provider
resolves the policy and runner.

Answers the original's `ConfinedArgv' as a plist:

  (:ARGV #(TEXT…) :ENFORCEMENT KEYWORD :DENIAL-SIGNATURES #(TEXT…)
   :RUNNER-FAILURE-RULES #(PLIST…))

:ARGV is the wrapped argv — runner, profile, separator, then the caller's argv.
:ENFORCEMENT is :FULL or :PARTIAL, how completely the selected backend enforces the
policy's file effects on this host; a caller requiring an absolute boundary must not
treat :PARTIAL as :FULL.  :DENIAL-SIGNATURES is the selected backend's denial
DIALECT: the case-insensitive stderr substrings a file effect denied by THIS backend
produces (EROFS text under bwrap's read-only binds, EACCES under Landlock, EPERM
under Seatbelt).  A consumer that infers denials from a failed run's stderr matches
against exactly these rather than a cross-backend union, which would claim denials a
given backend never produces.  :RUNNER-FAILURE-RULES is the vector of structured
rules CLASSIFY-RUNNER-FAILURE applies, each
(:ALLOWED-EXIT-CODES #(N…) :FATAL-SIGNATURES #(TEXT…) :INFORMATIONAL-LINES
#(TEXT…)), where an absent :ALLOWED-EXIT-CODES permits any nonzero exit.

Signals SANDBOX-UNAVAILABLE-ERROR when no backend can enforce the requested mode,
rather than spawning unconfined.")
  (:method ((provider sandbox-provider) argv policy &optional signal)
    (declare (ignore argv policy signal))
    (%unimplemented provider 'confine)))

;;; ---------------------------------------------------------------------------
;;; The sandbox outcome a runtime reports
;;; ---------------------------------------------------------------------------
;;; A PTC runtime reports the facts of the confinement it actually applied:
;;; which mode ran, whether a file effect was denied, how completely the runner
;;; enforced the mode, and whether the runner itself failed.  The runtime seam is
;;; a plain-value boundary, so the wire spelling is a plist; CONSUMERS read the
;;; object this file returns instead of reaching into that plist by key.

(defstruct (sandbox-outcome
            (:constructor make-sandbox-outcome
                (&key mode denied enforcement runner-failed)))
  "One runtime-reported sandbox outcome.

MODE is the mode the program ran under, DENIED says a file effect was denied,
ENFORCEMENT is :FULL or :PARTIAL when the runtime reported it, and RUNNER-FAILED
says the sandbox runner failed before the program could run."
  (mode nil)
  (denied nil)
  (enforcement nil)
  (runner-failed nil))

(defun sandbox-outcome-from-plist (value)
  "Read VALUE (a SANDBOX-OUTCOME or the runtime's plist) into a SANDBOX-OUTCOME."
  (if (sandbox-outcome-p value)
      value
      (make-sandbox-outcome
       :mode (getf value :mode)
       :denied (getf value :denied)
       :enforcement (getf value :enforcement)
       :runner-failed (getf value :runner-failed))))

(defun sandbox-outcome-to-plist (outcome)
  "Answer OUTCOME as the runtime's wire plist."
  (if (not (sandbox-outcome-p outcome))
      outcome
      (append (list :mode (sandbox-outcome-mode outcome)
                    :denied (sandbox-outcome-denied outcome))
              (when (sandbox-outcome-enforcement outcome)
                (list :enforcement (sandbox-outcome-enforcement outcome)))
              (when (sandbox-outcome-runner-failed outcome)
                (list :runner-failed (sandbox-outcome-runner-failed outcome))))))
