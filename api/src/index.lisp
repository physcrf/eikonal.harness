;;;; index.lisp --- the embedding API (RH1.2 first slice; HN1.1 driver/turn entries)

(in-package #:eikonal.harness.api)

(defun open-session (ctx config cwd &key preset)
  "Create one agent/session under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE)."
  (eikonal.harness.boot.turn:create-agent ctx config cwd nil :preset preset))

(declaim (ftype (function (t t
                           &key (:max-steps t) (:max-wall-ms t)
                                (:max-tokens t) (:max-cost t) (:prices t)
                                (:checkpoint t) (:recovery-policy t)
                                (:budget-continue-limit t)
                                (:budget-continue-prompt t)
                                (:turn-wrapper t))
                          (values t t t))
                run-turn))

(defun run-turn (agent prompt &key max-steps max-wall-ms max-tokens
                                max-cost prices checkpoint recovery-policy
                                budget-continue-limit budget-continue-prompt
                                turn-wrapper)
  "Drive one synchronous turn (or a budget-continuation chain) with explicit
keywords (no &REST pass-through).

The explicit lambda list is what makes the FTYPE above checkable: a misspelled
keyword is a compile-time warning at the caller, not a silently ignored argument
the old APPLY shape would have passed through.  TURN-WRAPPER, when stated, runs
around each turn on the thread that drives it; it is how a host installs its own
handler-bind across the agent-thread boundary."
  (eikonal.harness.boot.turn:run-turn
   agent prompt
   :max-steps max-steps
   :max-wall-ms max-wall-ms
   :max-tokens max-tokens
   :max-cost max-cost
   :prices prices
   :checkpoint checkpoint
   :recovery-policy recovery-policy
   :budget-continue-limit budget-continue-limit
   :budget-continue-prompt budget-continue-prompt
   :turn-wrapper turn-wrapper))

(declaim (ftype (function (t t
                           &key (:max-steps t) (:max-wall-ms t)
                                (:max-tokens t) (:max-cost t) (:prices t)
                                (:checkpoint t) (:recovery-policy t)
                                (:budget-continue-limit t)
                                (:budget-continue-prompt t)
                                (:turn-wrapper t))
                          t)
                start-turn))

(defun start-turn (agent prompt &key max-steps max-wall-ms max-tokens
                                  max-cost prices checkpoint recovery-policy
                                  budget-continue-limit budget-continue-prompt
                                  turn-wrapper)
  "Start RUN-TURN on the agent's own thread and answer a turn job.

The explicit keyword list mirrors RUN-TURN, so a misspelled keyword is the same
compile-time warning.  The job answers the same three values through
TURN-JOB-WAIT; TURN-JOB-DONE-P reports whether it has settled and TURN-JOB-CANCEL
cancels its agent."
  (eikonal.harness.boot.turn:start-turn
   agent prompt
   :max-steps max-steps
   :max-wall-ms max-wall-ms
   :max-tokens max-tokens
   :max-cost max-cost
   :prices prices
   :checkpoint checkpoint
   :recovery-policy recovery-policy
   :budget-continue-limit budget-continue-limit
   :budget-continue-prompt budget-continue-prompt
   :turn-wrapper turn-wrapper))

(defun resolve-config (profile options)
  "Resolve OPTIONS for PROFILE (:MINIMAL or :STANDARD).

HN1.1: hosts embed a driver without naming its boot system.  The two-profile
shape is still the current deployment fact; HN1.4 will replace the tree rows
with native composition.  Answers the profile's configuration object; read a
field or a composition option with CONFIGURATION-OPTION."
  (ecase profile
    (:minimal (eikonal.harness.boot.minimal:resolve-config options))
    (:standard (eikonal.harness.boot.standard-driver:resolve-config options))))

(defun configuration-option (config key)
  "Read the named option KEY from CONFIG, a resolved configuration object.

Declared fields and composition options (extra rows, patches, and deployment
policies) are both reached here.  CONFIG may also be a configuration plist, so
a caller that still holds one keeps working."
  (eikonal.harness.native.config:config-option config key))

(defun boot-tree (profile config)
  "Mount CONFIG's tree for PROFILE and answer (VALUES CTX PATH)."
  (let ((rows (configuration-option config :extra-rows))
        (patches (configuration-option config :patches)))
    (ecase profile
      (:minimal (eikonal.harness.boot.minimal:boot-tree
                 config :extra-rows rows :patches patches))
      (:standard (eikonal.harness.boot.standard-driver:boot-tree
                  config :extra-rows rows :patches patches)))))

(defun dispose-tree (profile ctx path)
  "Dispose PROFILE's tree CTX and its temporary PATH; idempotent."
  (ecase profile
    (:minimal (eikonal.harness.boot.minimal:dispose-tree ctx path))
    (:standard (eikonal.harness.boot.standard-driver:dispose-tree ctx path))))

(defun resume-agent (ctx config id &key preset)
  "Resume the persisted agent ID under CTX for CONFIG.

Answers (VALUES AGENT ID DISPOSE), the same shape as OPEN-SESSION.  Failures
such as an already-owned session are signalled as their domain conditions."
  (eikonal.harness.boot.turn:resume-agent ctx config id :preset preset))

(defun turn-transcript (session since &key since-seq)
  "The settled rows SESSION's history gained from SINCE (see BOOT.TURN)."
  (eikonal.harness.boot.turn:turn-transcript session since :since-seq since-seq))

(defun default-recovery-policy ()
  "The standard deployment's default turn recovery policy instance."
  (eikonal.harness.boot.standard-driver:default-recovery-policy))

(defun register-tool (runtime ctx tool)
  "Register TOOL in RUNTIME for CTX."
  (eikonal.harness.native.tools:tool-runtime-register runtime ctx tool))

(defun on-event (ctx name listener &key prepend global)
  "Subscribe LISTENER to the event NAME on CTX's host event bus.

PREPEND/GLOBAL have the same meaning as the host's CONTEXT-ON."
  (eikonal.harness.native.host:context-on ctx name listener
                                          :prepend prepend :global global))

(defun set-approval-policy (session policy)
  "Set SESSION's approval policy (:ask or :never, see the approval vocabulary)."
  (eikonal.harness.native.user-approval:set-approval-policy session policy))

(defun flush-session-store (store session)
  "Flush SESSION through STORE; answers whether a persistence listener took part."
  (eikonal.harness.native.session:session-store-flush store session))

(defmacro define-context-provider (name &rest arguments)
  "Register an editor context provider (see EIKONAL.HARNESS.NATIVE.CONTEXT-PROVIDER)."
  `(eikonal.harness.native.context-provider:define-context-provider
       ,name ,@arguments))


;;; ---------------------------------------------------------------------------

(defun context-sections (ctx &rest arguments)
  "Read CTX's context sections (see the context-provider subsystem)."
  (apply #'eikonal.harness.native.context-provider:context-sections ctx arguments))

(defun context-prompt (sections &rest arguments)
  "Render SECTIONS as a prompt (see the context-provider subsystem)."
  (apply #'eikonal.harness.native.context-provider:context-prompt sections arguments))
