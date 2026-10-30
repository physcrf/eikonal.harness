;;;; service.lisp --- the seam contract
;;;;
;;;; Port of tests/service.spec.ts.
;;;;
;;;; No provider ships with the seam, so the contract is exercised through the
;;;; smallest concrete subclass that honors it.

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime/tests)

(in-suite ptc-runtime-suite)

;;; ---------------------------------------------------------------------------
;;; A minimal concrete runtime
;;; ---------------------------------------------------------------------------

(cordis:defservice stub-runtime (ptc-runtime)
    ((requests :initform '() :accessor stub-requests)
     (next-result :initform (list :logs (vector)) :accessor stub-next-result))
  :documentation
  "Records the specs it is given, \"executes\" by invoking every binding once in
declaration order, and lets a test script the outcome.

It implements both abstract descriptors and both abstract methods, so it is also
the shortest demonstration of what a backend owes.  PTC-RUNTIME-EXECUTION-
INSTRUCTIONS and PTC-RUNTIME-TIMEOUT keep the base class's defaults, which is what
the registration test pins.")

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
         (fiber (cordis:context-plugin ctx 'stub-runtime)))
    (is (typep (runtime-of ctx) 'stub-runtime))
    (cordis:fiber-dispose fiber)
    (is (null (runtime-of ctx)))))

(test a-second-implementation-in-the-same-context-is-refused
  ;; One implementation per context.  The original's `ctx.plugin' rejects; here
  ;; the framework reports a failed load on the fiber instead of signalling, so
  ;; the failure is read back from the fiber's state.
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (let ((second (cordis:context-plugin ctx 'stub-runtime)))
      (is (eq :failed (cordis:fiber-state second)))
      (is (typep (cordis:fiber-error second) 'cordis:duplicate-service-error))
      (is (search "registered" (princ-to-string (cordis:fiber-error second))))
      ;; the first implementation is still the one registered
      (is (typep (runtime-of ctx) 'stub-runtime)))))
