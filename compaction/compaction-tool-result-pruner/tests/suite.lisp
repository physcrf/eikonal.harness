;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixture is a budgeted pruner over a stub estimator and one closed tool
;;;; step appended to a detached session, which is what the original's `service'
;;;; and `appendToolStep' assemble.  The estimator stands in for the original's
;;;; `TokenMeter.estimateMessage' — `@deepseek-ai/dsh-token-meter' is recorded as
;;;; not ported throughout this repository — and is a real function of the priced
;;;; message, so a case that checks a logged shadow price checks that the price
;;;; belongs to the node the event names.

(in-package #:eikonal.harness.compaction.compaction-tool-result-pruner/tests)

(def-suite pruner-suite
  :description "The tool-result pruner: the budgets and their refusals, the content transform, and the session transaction.")

(in-suite pruner-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled a condition naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Text helpers
;;; ---------------------------------------------------------------------------

(defun repeat (text times)
  "TEXT repeated TIMES times."
  (with-output-to-string (out)
    (dotimes (index times)
      (write-string text out))))

;;; ---------------------------------------------------------------------------
;;; The pruner over a stub estimator
;;; ---------------------------------------------------------------------------

(defparameter +small+ (list :threshold-chars 50 :head-chars 4 :tail-chars 3)
  "The original's `SMALL' budget: enough room for a four-and-a-three-character
head and tail around the marker.")

(defun stub-estimate (message)
  "A deterministic price for MESSAGE, standing in for `TokenMeter.estimateMessage'.

It is a real function of the priced message — every text block's code-point count —
so a logged shadow price is checked against the node the event names rather than
against a constant."
  (let ((chars 0))
    (loop for block across (getf message :content)
          when (eq (getf block :type) :tool-result)
            do (loop for inner across (getf block :content)
                     when (eq (getf inner :type) :text)
                       do (incf chars (code-point-length (getf inner :text)))))
    chars))

(defun pruner (&optional (config +small+) estimator)
  "A pruner over CONFIG and ESTIMATOR, which defaults to the stub.

The context carries nothing: the service reads only its budgets and its estimator,
and its registrations are its own."
  (make-instance 'tool-result-pruner
                 :ctx (make-context)
                 :config config
                 :estimate-message (or estimator #'stub-estimate)))

;;; ---------------------------------------------------------------------------
;;; The image-offload projection
;;; ---------------------------------------------------------------------------

(defun projection-list ()
  "A projection list holding the one definition a `image/offload' log needs."
  (make-projection-list (list +image-offload-projection+)))

;;; ---------------------------------------------------------------------------
;;; One closed tool step
;;; ---------------------------------------------------------------------------

(defparameter +model+ "test-model"
  "The route every appended assistant message names.")

(defun append-tool-step (session turn call content &optional extra)
  "Append one closed tool step with CALL's result over CONTENT to SESSION.

Answers the result event's seq, which is the node a later pass prunes.  EXTRA is
spread into the result event's data, which is what the original's `extra' argument
does — the pass must preserve every member it does not itself replace."
  (session-append session :turn/start (list :turn turn))
  (session-append session :step/start (list :turn turn :step 1))
  (session-append session :assistant/message
                  (list :turn turn :step 1 :stream (vector)
                        :message (create-assistant-message
                                  (vector (list :type :tool-call :id call :name "bash"
                                                :arguments "{}"))
                                  +model+ +model+))
                  :surface-op :append)
  (session-append session :tool/call
                  (list :turn turn :step 1 :call-id call :name "bash" :arguments "{}"))
  (let ((result (session-append session :tool/result
                                (append (list :turn turn :step 1
                                              :message (create-tool-result-message
                                                        call content
                                                        (and (member :error extra) t)))
                                        extra)
                                :surface-op :append)))
    (session-append session :step/end (list :turn turn :step 1))
    (session-append session :turn/end (list :turn turn :reason (list :kind :completed)))
    (event-seq result)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'pruner-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness tool-result pruner Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness tool-result pruner test suite failed."))
    passed))