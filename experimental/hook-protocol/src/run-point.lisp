;;;; run-point.lisp --- run every matched hook for one point and fold the results
;;;;
;;;; Port of the shared body of both bridges' `runPoint' functions: select nothing
;;;; here (the caller passes the groups), run each command hook in configuration
;;;; order with the per-event payload on stdin, write the durable
;;;; `hook/invoked'/`hook/result' pair when the event lives inside an open turn, and
;;;; fold the decoded outcomes into one most-restrictive result.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The groups are already selected
;;;;     Upstream selects inside `runPoint' with its dialect's matcher mode.  The
;;;;     selection is the bridge's business and MATCHER/SELECT-HOOK-GROUPS is
;;;;     already the shared home for it, so here the caller passes the groups.
;;;;   The handler counter is the bridge's
;;;;     `nextHandlerId' prefixes the dialect name and counts within one bridge.
;;;;     The counter is passed in, so two bridges never share a sequence.
;;;;   `process.cwd()' is UIOP's
;;;;     The fallback working directory is the process's.

(in-package #:eikonal.harness.hook.hook-protocol)

(defun make-handler-counter ()
  "A fresh bridge-scoped handler-id counter."
  (list 0))

(defun next-handler-id (dialect point counter)
  "The next stable id for one hook invocation: `DIALECT:POINT:N'."
  (format nil "~a:~a:~d" dialect point (incf (car counter))))

(defun %process-directory ()
  (string-right-trim "/" (namestring (uiop:getcwd))))

(defun run-point (groups executor options)
  "Run every command hook in GROUPS and answer the merged outcome.

EXECUTOR is the shell executor RUN-HOOK uses.  OPTIONS is the invocation plist:

  :payload                the per-event payload, without the added `cwd'
  :default-timeout-ms     the timeout a hook without its own inherits
  :env                    extra environment for every hook
  :cwd                    the directory the hooks run in (defaults to the process's)
  :signal                 the operation's cancellation
  :trailing-newline       whether stdin gets a trailing newline
  :expected-event-name    the firing event, which gates `hookSpecificOutput'
  :session :turn          the open turn the durable pair is written into
  :point :dialect         the hook point and the bridge that runs it
  :counter                the bridge's handler-id counter
  :stderr-summary-max-chars  the persisted summary cap
  :plain-stdout-as-context   whether clean plain stdout becomes extra context
  :now                    the millisecond clock

An empty GROUPS answers the neutral merged outcome, which the caller treats as
`no hook had anything to say'."
  (when (null groups)
    (return-from run-point (merge-hook-outputs '())))
  (let ((outputs '())
        (session (getf options :session))
        (turn (getf options :turn))
        (point (getf options :point))
        (dialect (getf options :dialect))
        (cwd (or (getf options :cwd) (%process-directory))))
    (dolist (group groups)
      (dolist (hook (matcher-group-hooks group))
        (let ((handler-id (next-handler-id dialect point (getf options :counter))))
          (when (and session turn)
            (append-hook-invoked session
                                 (list :turn turn :point point :dialect dialect
                                       :handler-id handler-id
                                       :matcher (matcher-group-matcher group))))
          (let* ((payload (append (getf options :payload) (list "cwd" cwd)))
                 (result (run-hook executor hook
                                   (list :payload payload
                                         :default-timeout-ms (getf options :default-timeout-ms)
                                         :env (getf options :env)
                                         :cwd (getf options :cwd)
                                         :signal (getf options :signal)
                                         :trailing-newline (getf options :trailing-newline)
                                         :expected-event-name (getf options :expected-event-name))
                                   (getf options :now)))
                 (output (getf result :output)))
            ;; Clean plain stdout becomes context only when no structured context
            ;; exists; nonzero output and raw JSON never leak as prose.
            (when (and (getf options :plain-stdout-as-context)
                       (eql (hook-output-exit-code output) 0)
                       (null (hook-output-additional-context output))
                       (plusp (length (hook-output-stdout output)))
                       (not (char= (char (hook-output-stdout output) 0) #\{)))
              (setf (hook-output-additional-context output) (hook-output-stdout output)))
            (push output outputs)
            (when (and session turn)
              (append-hook-result session
                                  (list :turn turn :point point :handler-id handler-id
                                        :output output
                                        :stderr-summary-max-chars
                                        (getf options :stderr-summary-max-chars)
                                        :duration-ms (getf result :duration-ms))))))))
    (merge-hook-outputs (nreverse outputs))))
