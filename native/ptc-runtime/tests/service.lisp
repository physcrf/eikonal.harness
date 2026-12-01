;;;; service.lisp --- the seam contract
;;;;
;;;; Port of tests/service.spec.ts.
;;;;
;;;; No provider ships with the seam, so the contract is exercised through the
;;;; smallest concrete subclass that honors it.
;;;;
;;;; Two native differences from the source spec:
;;;;
;;;;   The stub is mounted, not constructed into a context
;;;;     The source's `make-instance' of a `cordis:defservice' subclass registered
;;;;     it under `ptcRuntime' as a side effect.  The native subclass is a plain
;;;;     DEFINE-SERVICE service, so MOUNT-NATIVE-PTC-RUNTIME provides it through
;;;;     the compat adapter under the same key; both implementations then refuse a
;;;;     second mount at the tree's provide step.
;;;;
;;;;   The native service adds explicit lifecycle and bridge cases
;;;;     ACTIVATE collects the disposers DEACTIVATE runs in reverse (the native
;;;;     seam's own contract), and the two bridge directions are exercised against
;;;;     the legacy class the tree row still mounts.

(in-package #:eikonal.harness.native.ptc-runtime/tests)

(in-suite ptc-runtime-suite)

;;; ---------------------------------------------------------------------------
;;; A minimal concrete runtime
;;; ---------------------------------------------------------------------------

(defclass stub-runtime (ptc-runtime)
  ((requests :initform '() :accessor stub-requests)
   (next-result :initform (list :logs (vector)) :accessor stub-next-result))
  (:documentation
   "Records the specs it is given, \"executes\" by invoking every binding once in
declaration order, and lets a test script the outcome.

It implements both abstract descriptors and both abstract methods, so it is also
the shortest demonstration of what a backend owes.  PTC-RUNTIME-EXECUTION-
INSTRUCTIONS and PTC-RUNTIME-TIMEOUT keep the base class's defaults, which is what
the registration test pins.  The DEFINE-SERVICE default name is inherited, so the
adapter maps the stub onto the consumer-visible seam key."))

(defmethod ptc-runtime-language ((runtime stub-runtime))
  (declare (ignore runtime))
  "typescript")

(defmethod ptc-runtime-isolation ((runtime stub-runtime))
  (declare (ignore runtime))
  "in-process-stub")

(defmethod ptc-runtime-resolve ((runtime stub-runtime) request)
  "Supply the two choices the original's stub defaults, keeping the caller's own."
  (declare (ignore runtime))
  (list* :cwd (or (getf request :cwd) (uiop:native-namestring (uiop:getcwd)))
         :timeout-ms (or (getf request :timeout-ms) 120000)
         (%without request :cwd :timeout-ms)))

(defmethod ptc-runtime-run ((runtime stub-runtime) spec)
  (push spec (stub-requests runtime))
  (let ((signal (getf spec :signal)))
    (if (and signal (abort-signal-aborted-p signal))
        (list :logs (vector)
              :error (list :kind :abort
                           :message (princ-to-string (abort-signal-reason signal))))
        (progn
          ;; the namespaces are a vector, so ACROSS rather than DOLIST
          (loop for bindings across (getf spec :bindings)
                do (maphash (lambda (name function)
                              (declare (ignore name))
                              (funcall function (list :from "stub")))
                            (getf bindings :functions)))
          (stub-next-result runtime)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test it-registers-as-the-service-and-serves-the-abstract-api
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (let ((runtime (runtime-of ctx))
          (calls '()))
      (is (typep runtime 'stub-runtime))
      (is (string= "typescript" (ptc-runtime-language runtime)))
      (is (string= "in-process-stub" (ptc-runtime-isolation runtime)))
      ;; The base answers: function-body syntax, and no memory kept between runs.
      (is (eq :function-body (ptc-runtime-program-format runtime)))
      (is (null (ptc-runtime-retains-state runtime)))
      ;; the base class's default: a provider with no confinement support
      (is (null (ptc-runtime-sandbox-mode runtime)))
      (let ((result (ptc-runtime-run
                     runtime
                     (ptc-runtime-resolve
                      runtime
                      (list :program "return 1"
                            :bindings
                            (vector (namespace "tools"
                                               (callables "probe"
                                                          (lambda (args)
                                                            (push args calls)
                                                            nil)))))))))
        (is (zerop (length (getf result :logs))))
        (is (null (getf result :error)))
        (is (null (getf result :value))))
      (is (equal (list (list :from "stub")) calls))
      (is (= 1 (length (stub-requests runtime)))))))

(test a-failed-run-is-an-error-field-on-a-resolved-result-never-a-signal
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (let ((runtime (runtime-of ctx)))
      (setf (stub-next-result runtime)
            (list :logs (vector "boom")
                  :error (list :kind :exception :message "boom")))
      (let ((result (ptc-runtime-run
                     runtime
                     (ptc-runtime-resolve runtime
                                          (list :program "throw new Error(\"boom\")"
                                                :bindings (vector))))))
        (is (equal (list :kind :exception :message "boom") (getf result :error)))
        (is (null (getf result :value)))))))

(test a-pre-aborted-signal-is-reported-as-an-abort-failure
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (let ((runtime (runtime-of ctx))
          (signal (make-abort-signal)))
      (abort-signal-abort signal "cancelled")
      (let ((result (ptc-runtime-run
                     runtime
                     (ptc-runtime-resolve runtime
                                          (list :program "return 1"
                                                :bindings (vector)
                                                :signal signal)))))
        (is (equal (list :kind :abort :message "cancelled")
                   (getf result :error)))))))

(test the-service-goes-away-when-the-providing-fiber-disposes
  ;; The original's HMR safety: a reloaded provider must not leave the old one
  ;; registered.
  (let* ((ctx (cordis:make-context))
         (runtime (make-instance 'stub-runtime))
         (fiber (nth-value
                 1
                 (eikonal.harness.test-support.ptc-runtime-testkit:mount-native-ptc-runtime
                  ctx runtime))))
    (is (typep (runtime-of ctx) 'stub-runtime))
    (cordis:fiber-dispose fiber)
    (is (null (runtime-of ctx)))))

(test a-second-implementation-in-the-same-context-is-refused
  ;; One implementation per tree key.  Each native-context-plugin starts its own
  ;; native context, so the native side could hold two runtimes; what refuses the
  ;; second is the adapter's provide of +PTC-RUNTIME-SERVICE-NAME+, which is the
  ;; same one-provider-per-context rule the source got from Cordis' guard.
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (let ((second (nth-value
                   1
                   (eikonal.harness.test-support.ptc-runtime-testkit:mount-native-ptc-runtime
                    ctx (make-instance 'stub-runtime)))))
      (is (eq :failed (cordis:fiber-state second)))
      (is (typep (cordis:fiber-error second) 'cordis:duplicate-service-error))
      (is (search "registered" (princ-to-string (cordis:fiber-error second))))
      ;; the first implementation is still the one registered
      (is (typep (runtime-of ctx) 'stub-runtime)))))

;;; ---------------------------------------------------------------------------
;;; The native service's lifecycle
;;; ---------------------------------------------------------------------------

(test activate-collects-the-disposers-deactivate-runs-in-reverse
  ;; The abstract seam registers nothing, but a concrete provider does; ACTIVATE
  ;; resets the list and DEACTIVATE must unwind it newest-first so a partial start
  ;; rolls back in the opposite order.
  (let ((runtime (make-instance 'stub-runtime))
        (order '()))
    (activate runtime)
    (is (null (ptc-runtime-disposers runtime)))
    (setf (ptc-runtime-disposers runtime)
          (list (lambda () (push :first order))
                (lambda () (push :second order))))
    (deactivate runtime)
    (is (equal '(:first :second) order))
    (is (null (ptc-runtime-disposers runtime)))))

;;; ---------------------------------------------------------------------------
;;; Legacy bridge
;;; ---------------------------------------------------------------------------
;;; The tree row still mounts the legacy provider while consumers switch their
;;; imports, so the two directions are exercised here: the native generics over an
;;; object of the legacy seam class, and the legacy generics over a native runtime.

(defclass legacy-stub-runtime (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime)
  ((spec :initform nil :accessor legacy-stub-spec))
  (:documentation
   "A concrete runtime of the legacy seam class, which the native generics bridge onto.

The legacy base class pins the registered name to +PTC-RUNTIME-SERVICE-NAME+ and
registers the instance on construction, so this fixture is the shape the tree
provides while the row is not swapped."))

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-language
    ((runtime legacy-stub-runtime))
  (declare (ignore runtime))
  "typescript")

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-isolation
    ((runtime legacy-stub-runtime))
  (declare (ignore runtime))
  "legacy-in-process")

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-resolve
    ((runtime legacy-stub-runtime) request)
  (declare (ignore runtime))
  request)

(defmethod eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-run
    ((runtime legacy-stub-runtime) spec)
  (setf (legacy-stub-spec runtime) spec)
  (list :logs (vector)))

(test native-generics-run-over-the-legacy-provider
  "A native consumer holding the object the tree still provides sees no difference."
  (let* ((ctx (cordis:make-context))
         (runtime (make-instance 'legacy-stub-runtime :ctx ctx)))
    (is (eq runtime (runtime-of ctx)))
    (is (string= "typescript" (ptc-runtime-language runtime)))
    (is (string= "legacy-in-process" (ptc-runtime-isolation runtime)))
    (is (eq :function-body (ptc-runtime-program-format runtime)))
    (let ((result (ptc-runtime-run
                   runtime
                   (ptc-runtime-resolve runtime
                                        (list :program "return 1"
                                              :bindings (vector))))))
      (is (zerop (length (getf result :logs)))))))

(test legacy-generics-run-over-the-native-provider
  "A legacy caller holding a native runtime sees the same object."
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (let ((runtime (runtime-of ctx)))
      (is (string= "typescript"
                   (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-language
                    runtime)))
      (is (string= "in-process-stub"
                   (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-isolation
                    runtime)))
      (is (eq :function-body
              (eikonal.harness.ptc-runtime.ptc-runtime:ptc-runtime-program-format
               runtime))))))
