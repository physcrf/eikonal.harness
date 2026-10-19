;;;; events.lisp --- durable hook invocation and result records
;;;;
;;;; Port of `events.ts': the log-only `hook/invoked' and `hook/result' session
;;;; events, their correlation by handler id, and the bounded stderr summary.
;;;;
;;;; Differences from the original:
;;;;   The records are appended through a session
;;;;     A bridge passes the session it writes to; this port's session exposes
;;;;     SESSION-APPEND for that.
;;;;   The summary is counted in characters
;;;;     The original bounds the summary by characters after collapsing whitespace;
;;;;     the same rule applies here.

(in-package #:eikonal.harness.experimental.hook-protocol)

(defparameter +default-stderr-summary-max-chars+ 2000
  "Default bound on a recorded stderr summary, in characters.")

(defun summarize-stderr (stderr &optional (max-chars +default-stderr-summary-max-chars+))
  "Collapse STDERR's whitespace and keep at most MAX-CHARS of it."
  (let ((collapsed (string-trim '(#\Space #\Tab #\Newline #\Return)
                                (with-output-to-string (out)
                                  (let ((space nil))
                                    (loop for char across stderr
                                          do (if (member char '(#\Space #\Tab #\Newline #\Return))
                                                 (setf space t)
                                                 (progn
                                                   (when space (write-char #\Space out))
                                                   (setf space nil)
                                                   (write-char char out)))))))))
    (if (> (length collapsed) max-chars)
        (subseq collapsed 0 max-chars)
        collapsed)))

(defun append-hook-invoked (session &key turn point dialect matcher handler-id)
  "Append the log-only `hook/invoked' record that a `hook/result' pairs with."
  (session-append
   session :hook/invoked
   (append (list :turn turn :point point :dialect dialect :handler-id handler-id)
           (when matcher (list :matcher matcher)))))

(defun append-hook-result (session &key turn point handler-id decision exit-code
                                 stderr duration-ms
                                 (stderr-summary-max-chars +default-stderr-summary-max-chars+))
  "Append the log-only `hook/result' record paired to HANDLER-ID's invocation.

DECISION is the parsed decision as a string, `stop' for `continue:false', or
`pass'; STDERR contributes a bounded summary rather than the whole stream."
  (let ((summary (and stderr
                      (plusp (length stderr))
                      (summarize-stderr stderr stderr-summary-max-chars))))
    (session-append
     session :hook/result
     (append (list :turn turn :point point :handler-id handler-id
                   :decision decision
                   :duration-ms duration-ms)
             (when exit-code (list :exit-code exit-code))
             (when summary (list :stderr-summary summary))))))

(defun hook-decision-name (output)
  "OUTPUT's decision as the string a `hook/result' record states.

`stop' is the halted form (a `continue:false' outcome), and `pass' is what a hook
that expressed no decision wrote."
  (cond
    ((eq (hook-output-continue output) :false) "stop")
    ((hook-output-decision output)
     (string-downcase (symbol-name (hook-output-decision output))))
    (t "pass")))
