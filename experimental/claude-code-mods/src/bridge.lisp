;;;; bridge.lisp --- raising a mod's events from the harness's own
;;;;
;;;; Port of the session half of the bridge in
;;;; `packages/experimental/claude-code-mods/src/index.ts': `session.start' when an
;;;; agent is created, and `session.end' when it is disposed.  The turn half
;;;; (`prompt.submit' and `turn.start' on `agent/pre-step', `tool.call' around
;;;; `tools/execute', `turn.complete' on the turn end) is not ported: each one
;;;; rewrites a decision the model loop reads, and the rewrite contract needs the
;;;; pre-step and post-tool decision shapes this batch does not carry.
;;;;
;;;; Differences from the original:
;;;;   ROOT-P is a function
;;;;     `isRoot(agent)' reads runtime ownership from the agent registry; here the
;;;;     caller passes the predicate, so a bridge is installed wherever the
;;;;     registry is reachable and a case can decide for itself.
;;;;   `cwd' comes from the session header
;;;;     The original awaits the working-directory service; the port reads the
;;;;     committed header, which is the directory the session will start in.  A
;;;;     composition with the working-directory service passes CWD-OF instead.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun %bridge-root-p (agent)
  "Whether AGENT is a runtime root by durable lineage, the default predicate."
  (null (eikonal.harness.core.session:session-header-parent-session
         (eikonal.harness.core.session:session-header (agent-session agent)))))

(defun install-mods-bridge (engine ctx &key (root-p #'%bridge-root-p)
                                           (cwd-of (lambda (agent)
                                                     (eikonal.harness.core.session:session-header-cwd
                                                      (eikonal.harness.core.session:session-header
                                                       (agent-session agent)))))
                                           (is-interactive nil))
  "Install ENGINE's session lifecycle events on CTX, answering the two disposers.

`agent/created' raises `session.start' with the session's directory and answers
its cwd; `agent/disposed' raises `session.end' and then forgets the session's
`$.state' values and timers, exactly as the original's disposal path does."
  (flet ((started (payload)
           (let ((agent (getf payload :agent)))
             (when (and agent (funcall root-p agent))
               ;; The event input and its answer keep the wire spelling a mod
               ;; reads by field name, as the original's objects do.
               (engine-raise engine "session.start"
                             (list "cwd" (funcall cwd-of agent)
                                   "surface" nil
                                   "isInteractive" (and is-interactive t))
                             (lambda (input)
                               (list "cwd" (json-object-field input "cwd")))
                             :binding (list :agent agent)
                             :signal (getf payload :signal)))
             nil))
         (disposed (payload)
           (let ((agent (getf payload :agent)))
             (when agent
               (engine-raise engine "session.end"
                             (list "sessionId" (agent-id agent))
                             (lambda (input) (list "sessionId" (json-object-field input "sessionId")))
                             :binding (list :agent agent))
               (engine-forget-session engine (agent-id agent)))
             nil)))
    (list (cordis:context-on ctx 'agent/created #'started)
          (cordis:context-on ctx 'agent/disposed #'disposed))))
