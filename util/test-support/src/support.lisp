;;;; support.lisp --- the helpers every suite was writing for itself
;;;;
;;;; This is not a port: no upstream package corresponds to it.  It exists because the same six
;;;; lines appeared in twenty-odd test files — catching a refusal's text, catching a condition's
;;;; code, building UTF-8 octets, and the `run-tests' epilogue.  Keeping them in one place means a
;;;; suite's failure output is the same everywhere, and a new suite starts with the helpers rather
;;;; than a copy of somebody else's.
;;;;
;;;; The helpers deliberately catch `error' rather than a specific condition: a test that expects a
;;;; refusal must fail loudly when the call *succeeds*, and `refusal-of' answering NIL is how that
;;;; shows up in an `is' assertion.

(in-package #:eikonal.harness.util.test-support)

(defun condition-of (thunk)
  "The condition THUNK signalled, or NIL when it returned normally."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun refusal-of (thunk)
  "The report THUNK signalled, or NIL when it returned normally.

The report is the string a caller would see, so an assertion can search for the member it expects
without depending on the condition's class."
  (let ((condition (condition-of thunk)))
    (and condition (princ-to-string condition))))

(defun code-of (thunk accessor)
  "ACCESSOR's value on the condition THUNK signalled, or NIL.

ACCESSOR is the condition's own reader (`workflow-error-code', `session-query-sqlite-error-code'),
so the assertion names the code without repeating the class."
  (let ((condition (condition-of thunk)))
    (when (and condition (typep condition 'error))
      (funcall accessor condition))))

(defun octets (text)
  "TEXT as its UTF-8 octets."
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun octet-vector (&rest values)
  "VALUES as an octet vector."
  (make-array (length values) :element-type '(unsigned-byte 8) :initial-contents values))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all.

P8.6: the tool suites each carried a copy of this pair; it lives here now."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defmacro define-test-runner (name suite label &key cleanup)
  "Define NAME as the epilogue every suite runs: run SUITE, explain, print, and fail loudly.

The failure block is what a batch runner greps for, so it is written once here instead of once per
system with a different label.  CLEANUP, when given, runs once after the suite even when it
signals; a non-zero answer fails the run, so a suite that leaves scratch roots behind cannot pass
silently."
  (unless (and (symbolp name) (symbolp suite) (stringp label))
    (error "DEFINE-TEST-RUNNER ~s: NAME and SUITE must be symbols, LABEL a string" name))
  ;; The FiveAM names are written out, not read in this package: a bare `run' here would intern
  ;; `eikonal.harness.util.test-support::run', which is not the function the expansion needs.
  `(defun ,name ()
     (let ((passed nil)
           (cleanup-failures 0))
       (unwind-protect
            (let ((results (fiveam:run ',suite)))
              (setf passed (fiveam:results-status results))
              (fiveam:explain! results))
         (when ,cleanup
           (setf cleanup-failures (funcall ,cleanup))))
       (let ((ok (and passed (zerop cleanup-failures))))
         (format t "~&~:[FAILED~;PASSED~]: ~a~%" ok ,label)
         (unless ok
           (error "~a failed." ,label))
         ok))))

;;; ---------------------------------------------------------------------------
;;; Mounting a fixture into a native host context
;;; ---------------------------------------------------------------------------
;;; A suite used to mount its fixtures with `(context-plugin ctx PLUGIN CONFIG)'.
;;; That call shape survives, over the host, because a fixture needs the same
;;; three things a composition row does.  PLUGIN is one of:
;;;
;;;   * a function, the body of an anonymous scope: `(lambda (ctx config) ...)';
;;;   * the symbol AGENT-REGISTRY, the one plugin row that builds a service from
;;;     the surrounding context;
;;;   * the symbol NATIVE-CONTEXT-PLUGIN, whose CONFIG is
;;;     `(:services S :provide P [:config C])' — the bundle shape the loader
;;;     reads;
;;;   * any other symbol naming a `DEFINE-HOSTED-SERVICE' rule, with CONFIG the
;;;     rule's own configuration;
;;;   * a service instance.
;;;
;;; The answer is the scope fiber, as before: disposing it withdraws everything
;;; the fixture registered.

(defun %test-mount-in (scope thunk)
  "Run THUNK in SCOPE and answer its fiber; a failure leaves a failed fiber.

The fixture shapes record a failed activation on the scope, as the loader does,
so a case that means to observe the failure reads FIBER-STATE and
FIBER-ERROR, and one that means to be loud calls FIBER-AWAIT."
  (handler-case
      (progn (funcall thunk) (host:context-fiber scope))
    (error (condition)
      (handler-case (progn (host:dispose-context scope)) (error (condition) (declare (ignore condition)) nil))
      (let ((fiber (host:context-fiber scope)))
        (setf (host:fiber-state fiber) :failed
              (host:fiber-error fiber) condition)
        fiber))))

(defun %mount-test-agent-registry (ctx)
  "Mount the native agent registry in a transparent child scope of CTX."
  (let ((scope (host:context-scope ctx :name "agent-registry" :share t)))
    (%test-mount-in
     scope
     (lambda () (eikonal.harness.native.agent:mount-agent-registry scope)))))

(defun %test-bundle-services (items config host)
  "ITEMS as service instances, constructing a hosted rule for CONFIG."
  (mapcar (lambda (item)
            (if (host:service-p item)
                item
                (let ((result
                        (host:instantiate-hosted-service
                         (if (keywordp item)
                             item
                             (intern (symbol-name item) :keyword))
                         host config)))
                  (if (host:service-p result) result (first result)))))
          items))

(defun %test-bundle-mount (ctx config)
  "Mount a `(:services … :provide …)' bundle in a transparent child scope."
  (let ((scope (host:context-scope ctx :name "bundle" :share t)))
    (%test-mount-in
     scope
     (lambda ()
       (let* ((services (%test-bundle-services
                         (coerce (getf config :services) 'list)
                         (getf config :config) scope))
              (provide (if (member :provide config)
                           (getf config :provide)
                           :all)))
         (host:context-mount-services scope services)
         (flet ((service-for (native)
                  (or (find native services :key #'host:service-name :test #'equal)
                      (host:context-service scope native))))
           (cond
             ((null provide) nil)
             ((eq provide :all)
              (dolist (service services)
                (host:context-provide scope (host:service-name service) service)))
             (t
              (dolist (item provide)
                (if (consp item)
                    (host:context-provide scope (cdr item) (service-for (car item)))
                    (host:context-provide scope item (service-for item))))))))))))

(defun mount-test-plugin (ctx plugin &optional config)
  "Mount a test fixture PLUGIN under the host context CTX and answer its fiber.

See the section header for the accepted shapes.  CONFIG is the bundle or rule
configuration; it is ignored for a function and for AGENT-REGISTRY.  A failed
mount answers a failed fiber rather than signalling, which is the shape the
fixture cases assert on."
  (cond
    ((functionp plugin)
     ;; A function plugin is a scope body: it runs in a fresh child scope, and a
     ;; disposer it answers becomes an effect of that scope.  A non-disposer
     ;; return (a fixture that sets a variable, or the scope itself) is ignored,
     ;; as the fixture convention has always ignored it.
     (let ((scope (host:context-scope ctx :name "plugin")))
       (%test-mount-in
        scope
        (lambda ()
          (let ((result (funcall plugin scope nil)))
            (when (or (functionp result)
                      (and (consp result) (every #'functionp result)))
              (host:context-effect scope (lambda () result) "plugin")))))))
    ((eq plugin 'eikonal.harness.native.agent:agent-registry)
     (%mount-test-agent-registry ctx))
    ((host:service-p plugin)
     (let ((scope (host:context-scope ctx :name "bundle" :share t)))
       (%test-mount-in
        scope (lambda () (host:context-mount-services scope (list plugin))))))
    ((and (consp config) (getf config :services))
     (%test-bundle-mount ctx config))
    ((and (symbolp plugin) (find-class plugin nil))
     (let ((scope (host:context-scope
                   ctx :name (string-downcase (symbol-name plugin))
                   :share t)))
       (%test-mount-in
        scope
        (lambda ()
          (let ((service
                  (if config
                      (host:instantiate-hosted-service
                       (intern (symbol-name plugin) :keyword) scope config)
                      (make-instance plugin))))
            (host:context-mount-service scope service)
            ;; A class whose constructor pins its own name (the sandbox seam does)
            ;; is the key a consumer resolves; otherwise the class keyword is.
            (let ((name (or (host:service-name service)
                            (intern (symbol-name plugin) :keyword))))
              (host:context-provide scope name service)))))))
    (t
     (error "mount-test-plugin: cannot mount ~s under a host context"
            plugin))))
