;;;; suite.lisp --- suite definition, helpers, and entry point

(in-package #:cordis/tests)

(def-suite cordis-suite
  :description "Common Lisp port of the Cordis plugin framework core.")

;; Select the suite so the tests defined in this file join it too.
(in-suite cordis-suite)

(defmacro with-root ((variable) &body body)
  "Bind VARIABLE to a fresh root context."
  `(let ((,variable (make-context)))
     ,@body))

(defun catch-cordis-error (thunk)
  "Call THUNK and return the CORDIS-ERROR it signals, or NIL.

Lets a test inspect the condition's slots, which `signals` alone does not.
A NIL result means nothing was signalled."
  (handler-case (progn (funcall thunk) nil)
    (cordis-error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; End-to-end scenario
;;; ---------------------------------------------------------------------------
;;; One service class, one plugin that injects it, and a reversible effect, run
;;; through provide -> start -> release -> restart.  This is the shape every
;;; harness plugin has, so it is worth pinning down as a single narrative.

(defservice integration-counter (service) ((value :initform 0))
  :documentation "Counter service used by the end-to-end scenario.")

(defmethod integration-counter-next ((instance integration-counter))
  (incf (slot-value instance 'value)))

(defvar *integration-log* '()
  "Chronological record of the end-to-end scenario, most recent first.")

(defplugin integration-consumer (:inject '(integration-counter)) (ctx config)
  (declare (ignore config))
  (context-effect
   ctx
   (lambda ()
     (push :effect-registered *integration-log*)
     (lambda () (push :effect-disposed *integration-log*)))
   "integration-consumer/effect")
  (context-on ctx 'integration/ready
              (lambda (message)
                (push (list message
                            (integration-counter-next
                             (context-get ctx 'integration-counter)))
                      *integration-log*))))

(test end-to-end-service-lifecycle
  (with-root (root)
    (setf *integration-log* '())
    (let* ((counter (context-plugin root 'integration-counter))
           (consumer nil))
      (is (eq :active (fiber-state counter)))
      (setf consumer (context-plugin root 'integration-consumer))
      ;; the dependency is satisfied, so both run
      (is (eq :active (fiber-state consumer)))
      (is (member :effect-registered *integration-log*))
      ;; the plugin reaches its own injected service and its listener fires
      (context-emit root 'integration/ready "started")
      (is (equal '("started" 1) (first *integration-log*)))
      ;; releasing the service parks the dependent and unwinds its effects
      (registry-delete (context-registry root) 'integration-counter)
      (is (eq :pending (fiber-state consumer)))
      (is (member :effect-disposed *integration-log*))
      (is (null (context-get root 'integration-counter)))
      ;; the plugin no longer observes the event
      (setf *integration-log* '())
      (context-emit root 'integration/ready "ignored")
      (is (null *integration-log*))
      ;; providing the service again restarts the same fiber
      (is (eq :active (fiber-state (context-plugin root 'integration-counter))))
      (is (eq :active (fiber-state consumer)))
      (context-emit root 'integration/ready "again")
      (is (equal '("again" 1) (first *integration-log*))))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'cordis-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Cordis Common Lisp port~%" passed)
    (unless passed
      (error "cordis test suite failed"))
    t))
