;;;; suite.lisp --- suite definition, the test tree, and the entry point

(in-package #:cordis-loader/tests)

(def-suite loader-suite
  :description "Common Lisp port of the Cordis plugin loader.")

(in-suite loader-suite)

;;; ---------------------------------------------------------------------------
;;; A tree that resolves plugins without a loader
;;; ---------------------------------------------------------------------------
;;; ENTRY-TREE-IMPORT and ENTRY-TREE-PERSIST are generic so that the loader can
;;; implement them and so that a test does not need one.  This tree resolves a
;;; name to a plugin function and counts the writes, which is what lets a test
;;; observe that the tree persisted at the right moments.

(defvar *started* '()
  "Names of the plugins the test tree has started, most recent first.")

(defclass test-tree (entry-tree)
  ((writes :initform 0 :accessor test-tree-writes)
   (imports :initform '() :accessor test-tree-imports)))

(defmethod entry-tree-import ((tree test-tree) name &optional outer-stack)
  "Resolve NAME to a plugin, recording the attempt.

A name that is registered as a plugin resolves to it, which is what lets a test
load the real GROUP plugin; anything else becomes a recording function, since the
port's REGISTRY-RESOLVE accepts one."
  (declare (ignore outer-stack))
  (push name (test-tree-imports tree))
  (cond
    ((eq name :missing)
     (error "the test tree has no plugin named ~a" name))
    ((cordis:lookup-plugin name) name)
    (t (lambda (ctx config)
         (declare (ignore ctx))
         (push (list name config) *started*)))))

(defmethod entry-tree-persist ((tree test-tree))
  (incf (test-tree-writes tree)))

(defmacro with-tree ((variable &key (enable-logs nil)) &body body)
  "Bind VARIABLE to a fresh test tree over a fresh root context."
  `(let* ((root (cordis:make-context))
          (,variable (make-instance 'test-tree :ctx root :enable-logs ,enable-logs)))
     (declare (ignorable root))
     ,@body))

(defun plugin-start (name)
  "The recorded start of NAME, or NIL."
  (find name *started* :key #'car))

(defun read-expr (string)
  "Read STRING the way a configuration file would be read.

The form is read in the scope package, which is what makes ENV, CWD and CTX-GET
reachable without a package prefix.  Reading it anywhere else interns the symbols
elsewhere, and EVALUATE only binds the package rather than reinterning the form."
  (let ((*package* (find-package '#:cordis-loader/config)))
    (read-from-string string)))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'loader-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Cordis loader Common Lisp port~%" passed)
    (unless passed
      (error "cordis-loader test suite failed"))
    t))
