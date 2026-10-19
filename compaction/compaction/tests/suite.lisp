;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.compaction.compaction/tests)

(def-suite compaction-suite
  :description "The compaction capability seam: a concrete subclass registers as `compaction', one implementation per context, the bare seam refuses to mount, and the tool-pairing fold classifies surface cuts.")

(in-suite compaction-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions and failure readers
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose type
;;; specifier SBCL evaluates, so a case that writes a bare condition name there
;;; compiles a variable reference and fails as an unbound variable.

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

;;; ---------------------------------------------------------------------------
;;; Content blocks, messages, and appends
;;; ---------------------------------------------------------------------------

(defun text-block (text)
  "One text content block holding TEXT."
  (list :type :text :text text))

(defun tool-call-block (id name)
  "One tool-call content block for ID, calling NAME with empty arguments."
  (list :type :tool-call :id id :name name :arguments "{}"))

(defun append-user (session content &optional source)
  "Append one user-role message over CONTENT to SESSION on the surface.

SOURCE defaults to a plain user attribution; a case that needs a plugin source
passes one, the way the original's fixtures do."
  (session-append session :user/message
                  (create-user-message content (or source (list :kind :user)))
                  :surface-op :append))

(defun append-assistant (session content &optional (turn 1) (step 1))
  "Append one assistant message carrying CONTENT to SESSION on the surface."
  (session-append session :assistant/message
                  (list :turn turn :step step :stream (vector)
                        :message (create-assistant-message content "mock" "mock"))
                  :surface-op :append))

(defun append-tool-result (session call-id &optional (turn 1) (step 1))
  "Append one tool result for CALL-ID to SESSION on the surface."
  (session-append session :tool/result
                  (list :turn turn :step step
                        :message (create-tool-result-message call-id (vector) nil))
                  :surface-op :append))

;;; ---------------------------------------------------------------------------
;;; Reading a surface back
;;; ---------------------------------------------------------------------------

(defun events-of-type (session type)
  "Every event of TYPE in SESSION's log, in log order."
  (loop for event across (session-events session)
        when (eq (event-type event) type)
          collect event))

(defun seq-of (session type &optional (nth 0))
  "The seq of the Nth event of TYPE in SESSION's log."
  (event-seq (nth nth (events-of-type session type))))

(defun surface-seq (session seq)
  "SEQ when it is on SESSION's current surface, otherwise an error.

The original's fixtures refuse a seq the surface no longer holds, so a case that
passes a stale tail fails loudly rather than querying something else."
  (or (find seq (surface-manager-nodes (session-surface session)))
      (error "surface seq ~a is not on the surface" seq)))

(defun before (session type &optional (nth 0))
  "Whether the cut before the Nth event of TYPE is tool-pairing balanced."
  (tool-pairing-balanced-before session (surface-seq session (seq-of session type nth))))

(defun after (session type &optional (nth 0))
  "Whether the cut after the Nth event of TYPE is tool-pairing balanced."
  (tool-pairing-balanced-after session (surface-seq session (seq-of session type nth))))

(defun closed-tool-step ()
  "A session holding one closed tool step: user, assistant call, result."
  (let ((session (session-create "closed-tool-step")))
    (append-user session (vector (text-block "go")))
    (append-assistant session (vector (tool-call-block "c1" "bash")))
    (append-tool-result session "c1")
    session))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'compaction-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness compaction capability seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness compaction capability seam test suite failed."))
    passed))