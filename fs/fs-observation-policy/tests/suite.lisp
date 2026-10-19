;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.fs.fs-observation-policy/tests)

(def-suite policy-suite
  :description "The filesystem observation policy: the three decisions over recorded state.")

(in-suite policy-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun target (path)
  "A target whose key and display path are both PATH, the way the original's helper spells it."
  (list :target-key path :display-path path))

(defun owner-exec (session)
  "A tool-execution actor acting for SESSION."
  (list :agent (list :session session)))

(defun present (version)
  "An observation reporting the target present at VERSION."
  (list :kind :present :version version))

(defun absent ()
  "An observation reporting the target confirmed absent."
  (list :kind :absent))

(defun setup ()
  "Mount the policy plugin and answer (VALUES CTX FIBER)."
  (let ((ctx (cordis:make-context)))
    (values ctx (cordis:context-plugin ctx 'fs-observation-policy))))

;;; ---------------------------------------------------------------------------
;;; Dispatching the three events
;;; ---------------------------------------------------------------------------
;;; The continuation takes the listener arguments followed by itself, so every
;;; dispatch below passes a thunk that accepts all three.

(defun write-intent (ctx target actor)
  "Dispatch the write-intent waterfall with the bare default thunk."
  (cordis:context-waterfall
   ctx 'fs/write-intent target actor
   (lambda (target actor next)
     (declare (ignore target actor next))
     nil)))

(defun edit-intent (ctx target actor)
  "Dispatch the edit-intent waterfall with the bare default thunk."
  (cordis:context-waterfall
   ctx 'fs/edit-intent target actor
   (lambda (target actor next)
     (declare (ignore target actor next))
     nil)))

(defun observed (ctx target observation actor)
  "Record one authoritative observation."
  (cordis:context-emit ctx 'fs/observed target observation actor))

;;; ---------------------------------------------------------------------------
;;; Failure observation
;;; ---------------------------------------------------------------------------

(defun signalled (thunk)
  "Call THUNK, answering the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defmacro is-fs-code (code &body body)
  "Assert that BODY signals an FS-ERROR carrying CODE, and answer the condition."
  `(let ((condition (signalled (lambda () ,@body))))
     (is (typep condition 'fs-error))
     (is (string= ,code (eikonal.harness.llm.llm:harness-error-code condition)))
     condition))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'policy-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness filesystem observation policy Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness filesystem observation policy test suite failed."))
    passed))
