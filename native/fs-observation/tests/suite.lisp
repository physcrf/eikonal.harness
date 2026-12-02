;;;; suite.lisp --- the native gate's checks
;;;;
;;;; The decisions are the ported policy's, so the cases mirror the states it
;;;; distinguishes: unseen, present at a version, confirmed absent, and ownerless.
;;;; The last two cases wire the service to a real cordis context through the
;;;; listener capability, which is the part that actually changed.

(in-package #:eikonal.harness.native.fs-observation/tests)

(def-suite fs-observation-suite
  :description "Native observed-state gate: decisions, listener wiring, disposal.")

(in-suite fs-observation-suite)

(defun target (path)
  (list :target-key path :display-path path))

(defun owner-exec (session)
  (list :agent (list :session session)))

(defun present (version)
  (list :kind :present :version version))

(defun absent ()
  (list :kind :absent))

(defun error-code-of (thunk)
  (handler-case (progn (funcall thunk) :no-error)
    (eikonal.harness.native.fs:fs-error (condition)
      (harness.error.code condition))))

;;; ---------------------------------------------------------------------------
;;; The decisions
;;; ---------------------------------------------------------------------------

(test an-unseen-target-is-created-not-replaced
  (let ((gate (make-observed-state-gate)))
    (is (equal '(:kind :create-if-absent)
               (gate-write-intent gate (target "a") (owner-exec "s"))))))

(test an-observed-target-is-replaced-at-its-version
  (let ((gate (make-observed-state-gate))
        (actor (owner-exec "s")))
    (gate-observe gate (target "a") (present 7) actor)
    (is (equal '(:kind :replace-if-version :version 7)
               (gate-write-intent gate (target "a") actor)))))

(test editing-what-was-never-read-is-refused
  (let ((gate (make-observed-state-gate)))
    (is (equal "FS_NOT_OBSERVED"
               (error-code-of (lambda ()
                                (gate-edit-intent gate (target "a") (owner-exec "s"))))))))

(test editing-a-confirmed-absence-is-not-found
  (let ((gate (make-observed-state-gate))
        (actor (owner-exec "s")))
    (gate-observe gate (target "a") (absent) actor)
    (is (equal "FS_NOT_FOUND"
               (error-code-of (lambda ()
                                (gate-edit-intent gate (target "a") actor)))))))

(test editing-an-observed-target-answers-its-version
  (let ((gate (make-observed-state-gate))
        (actor (owner-exec "s")))
    (gate-observe gate (target "a") (present 3) actor)
    (is (equal '(:version 3) (gate-edit-intent gate (target "a") actor)))))

(test deleting-what-was-never-read-is-refused
  (let ((gate (make-observed-state-gate)))
    (is (equal "FS_NOT_OBSERVED"
               (error-code-of (lambda ()
                                (gate-delete-intent gate (target "a") (owner-exec "s"))))))))

(test an-ownerless-actor-records-nothing
  (let ((gate (make-observed-state-gate)))
    (gate-observe gate (target "a") (present 1) nil)
    (is (equal '(:kind :create-if-absent)
               (gate-write-intent gate (target "a") nil)))))

(test observations-are-per-owner
  (let ((gate (make-observed-state-gate))
        (one (owner-exec "one"))
        (two (owner-exec "two")))
    (gate-observe gate (target "a") (present 5) one)
    (is (equal '(:kind :create-if-absent)
               (gate-write-intent gate (target "a") two)))
    (is (equal '(:kind :replace-if-version :version 5)
               (gate-write-intent gate (target "a") one)))))

;;; ---------------------------------------------------------------------------
;;; The wiring: a real cordis context through the listener capability
;;; ---------------------------------------------------------------------------

(test the-service-registers-the-four-decisions-and-withdraws-them
  (let* ((ctx (cordis:make-context))
         (service (make-fs-observation :on (listener-capability ctx)))
         (native (make-service-context :services (list service)))
         (actor (owner-exec "s"))
         (dispatch (lambda ()
                     (cordis:context-waterfall
                      ctx 'fs/write-intent (target "a") actor
                      (lambda (target actor next)
                        (declare (ignore target actor next))
                        :default)))))
    (context-start native)
    (is (equal '(:kind :create-if-absent) (funcall dispatch)))
    (cordis:context-emit ctx 'fs/observed (target "a") (present 4) actor)
    (is (equal '(:kind :replace-if-version :version 4) (funcall dispatch)))
    (context-stop native)
    (is (eq :default (funcall dispatch)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests fs-observation-suite "Native fs observation gate")
