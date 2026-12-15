;;;; index.lisp --- the seven-entry embedding API (RH1.2 first slice)

(in-package #:eikonal.harness.api)

(defun open-session (ctx config cwd &key preset)
  "Create one agent/session under CTX for CONFIG and answer (VALUES AGENT ID DISPOSE)."
  (eikonal.harness.boot.turn:create-agent ctx config cwd nil :preset preset))

(declaim (ftype (function (t t
                           &key (:max-steps t) (:max-wall-ms t)
                                (:max-tokens t) (:max-cost t) (:prices t)
                                (:checkpoint t) (:recovery-policy t)
                                (:budget-continue-limit t)
                                (:budget-continue-prompt t))
                          (values t t t))
                run-turn))

(defun run-turn (agent prompt &key max-steps max-wall-ms max-tokens
                                max-cost prices checkpoint recovery-policy
                                budget-continue-limit budget-continue-prompt)
  "Drive one synchronous turn (or a budget-continuation chain) with explicit
keywords (no &REST pass-through).

The explicit lambda list is what makes the FTYPE above checkable: a misspelled
keyword is a compile-time warning at the caller, not a silently ignored argument
the old APPLY shape would have passed through."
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
   :budget-continue-prompt budget-continue-prompt))

(defun register-tool (runtime ctx tool)
  "Register TOOL in RUNTIME for CTX."
  (eikonal.harness.native.tools:tool-runtime-register runtime ctx tool))

(defun on-event (ctx name listener &key prepend global)
  "Subscribe LISTENER to the event NAME on CTX's host event bus.

PREPEND/GLOBAL have the same meaning as the host's CONTEXT-ON."
  (eikonal.harness.native.host:context-on ctx name listener
                                          :prepend prepend :global global))

(defun set-approval-policy (session policy)
  "Set SESSION's approval policy (:always/:never/:on-write/…, see the approval vocabulary)."
  (eikonal.harness.native.user-approval:set-approval-policy session policy))

(defun flush-session-store (store session)
  "Flush SESSION through STORE; answers whether a persistence listener took part."
  (eikonal.harness.native.session:session-store-flush store session))

;;; Approved-but-misnamed entries kept for the editor's existing calls.  The
;;; names say something they do not do (APPROVE does not decide a pending
;;; request; CHECKPOINT does not mark a checkpoint), so new code uses the two
;;; functions above and these will be removed once the editor migrates.

(defun approve (session policy)
  "Deprecated alias for SET-APPROVAL-POLICY; APPROVE does not answer a request."
  (set-approval-policy session policy))

(defun checkpoint (store session)
  "Deprecated alias for FLUSH-SESSION-STORE; CHECKPOINT does not mark a point."
  (flush-session-store store session))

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
