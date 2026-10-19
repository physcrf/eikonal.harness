;;;; point.lisp --- running every hook configured for one hook point
;;;;
;;;; Port of the `runPoint' closure both bridges define: select the groups whose
;;;; matcher selects the event's subject, run their command hooks in order with the
;;;; per-event payload, record the invoked/result pair when an open turn is being
;;;; served, and fold the outcomes into one most-restrictive answer.
;;;;
;;;; Differences from the original:
;;;;   The seams are arguments
;;;;     The executor, the clock, the warn sink, the session, the handler-id
;;;;     generator, and the workdir are all passed in, so this function needs no
;;;;     context and a test can drive one point without a running composition.
;;;;   Plain stdout can become context
;;;;     Codex's `plainStdoutAsContext' rule is an option: a clean exit whose stdout
;;;;     is not JSON and that carried no structured context contributes that text.
;;;;   The stdin payload gains `cwd'
;;;;     Both bridges add it to the payload before framing, so the hook sees the
;;;;     directory it runs in.

(in-package #:eikonal.harness.experimental.hook-protocol)

(defun %plain-stdout-context-p (output plain-stdout-as-context)
  "Whether OUTPUT's plain stdout becomes additional context."
  (and plain-stdout-as-context
       (eql (hook-output-exit-code output) 0)
       (null (hook-output-additional-context output))
       (plusp (length (hook-output-stdout output)))
       (not (char= (char (hook-output-stdout output) 0) #\{))))

(defun %payload-with-cwd (payload cwd)
  "PAYLOAD with its `cwd' member set to CWD."
  (append (remove-if (lambda (name) (equal name "cwd"))
                     (loop for (name value) on payload by #'cddr append (list name value)))
          (list "cwd" cwd)))

(defun run-hook-point (groups point match-query mode payload options)
  "Run every hook in GROUPS for POINT and fold their outcomes.

MODEs is `:claude-code' or `:codex'; MATCH-QUERY is the event's matcher subject.
OPTIONS carries the seams and framing:

  :executor             the shell executor the hooks run through (required)
  :now                  a millisecond clock (required)
  :default-timeout-ms   the fallback timeout (required)
  :trailing-newline     whether the dialect frames stdin with a newline (required)
  :signal               the owning operation's cancellation signal
  :session              the session to record invoked/result pairs in, when a turn is served
  :turn                 the open turn number, when one is being served
  :handler-id           a function of POINT answering a stable id (required)
  :workdir              the directory the hooks run in, also stated in the payload
  :project-dir          the value CLAUDE_PROJECT_DIR is exported as
  :plain-stdout-as-context  whether clean plain stdout becomes context (Codex)
  :warn                 a function of a message, for the warnings a hook cannot surface
  :stderr-summary-max-chars  the bound on a recorded summary

Answers the merged outcome; an empty selection is the neutral `:none' outcome."
  (let ((selected (select-hook-groups groups match-query mode)))
    (if (null selected)
        (merge-hook-outputs '())
        (let ((outputs '())
              (executor (getf options :executor))
              (now (getf options :now))
              (session (getf options :session))
              (turn (getf options :turn))
              (workdir (getf options :workdir))
              (warn (getf options :warn)))
          (dolist (group selected)
            (dolist (hook (matcher-group-hooks group))
              (let ((handler-id (funcall (getf options :handler-id) point)))
                (when (and session turn)
                  (append-hook-invoked session
                                       :turn turn :point point :dialect mode
                                       :matcher (matcher-group-matcher group)
                                       :handler-id handler-id))
                (let* ((run-options
                         (list :payload (%payload-with-cwd payload (or workdir ""))
                               :env (when (getf options :project-dir)
                                      (list "CLAUDE_PROJECT_DIR" (getf options :project-dir)))
                               :cwd workdir
                               :signal (getf options :signal)
                               :trailing-newline (getf options :trailing-newline)
                               :default-timeout-ms (getf options :default-timeout-ms)
                               :expected-event-name point))
                       (result (run-hook executor hook run-options now))
                       (output (run-hook-result-output result)))
                  (when (%plain-stdout-context-p output (getf options :plain-stdout-as-context))
                    (setf (hook-output-additional-context output)
                          (hook-output-stdout output)))
                  (push output outputs)
                  ;; A requested input rewrite is parsed but not honored; the record
                  ;; and the warning are what a consumer gets for now.
                  (when (and warn (hook-output-updated-input output))
                    (funcall warn (format nil "~a hook requested updatedInput, which is not yet honored (ignored)"
                                          point)))
                  (when (and warn (hook-output-system-message output))
                    (funcall warn (format nil "~a hook emitted a systemMessage, which is not yet surfaced (ignored)"
                                          point)))
                  (when (and session turn)
                    (append-hook-result session
                                        :turn turn :point point :handler-id handler-id
                                        :decision (hook-decision-name output)
                                        :exit-code (hook-output-exit-code output)
                                        :stderr (hook-output-stderr output)
                                        :duration-ms (run-hook-result-duration-ms result)
                                        :stderr-summary-max-chars
                                        (or (getf options :stderr-summary-max-chars)
                                            +default-stderr-summary-max-chars+)))))))
          (merge-hook-outputs (nreverse outputs))))))
