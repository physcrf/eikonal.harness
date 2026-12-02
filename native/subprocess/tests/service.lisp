;;;; service.lisp --- the seam's service contract
;;;;
;;;; Port of tests/service.spec.ts.  The original's `StubSubprocessRuntime' is a
;;;; minimal concrete provider — the seam is spawn-only, so a hand-built handle is
;;;; all an implementation owes the abstract class — and the cases here are its
;;;; registration, the duplicate-service refusal, the base class's refusals, and
;;;; the scrub.
;;;;
;;;; The source mounted its stub as a Cordis service whose base class pinned the
;;;; `subprocess' name.  The native stub is a plain native service, so a fixture
;;;; mounts it through the compat adapter and maps its own service name onto
;;;; +SUBPROCESS-SERVICE-NAME+ — the key a consumer reads.  The rest of the suite
;;;; therefore reads the same `subprocess' key the source did.

(in-package #:eikonal.harness.native.subprocess/tests)

(in-suite subprocess-suite)

;;; ---------------------------------------------------------------------------
;;; A minimal concrete provider
;;; ---------------------------------------------------------------------------

(defclass stub-runtime (subprocess-runtime) ()
  (:documentation
   "A concrete provider with the canned answers the service contract needs.

It subclasses the abstract seam, which is a plain native service here, so the
provider is constructed with the seam's own constructor protocol and mounted
through the compat adapter."))

(defmethod subprocess-terminal-environment ((runtime stub-runtime) &optional signal)
  (declare (ignore runtime signal))
  (list :platform :posix))

(defmethod subprocess-resolve-executable ((runtime stub-runtime) command
                                          &optional env signal)
  (declare (ignore runtime env signal))
  (format nil "/bin/~a" command))

(defclass stub-handle (subprocess-handle) ())

(defmethod subprocess-handle-done ((handle stub-handle))
  (declare (ignore handle))
  (list :exit-code 0 :signal nil))

(defmethod subprocess-handle-terminate ((handle stub-handle))
  (declare (ignore handle))
  nil)

(defmethod subprocess-handle-wait-for-exit ((handle stub-handle) &optional signal)
  (declare (ignore handle signal))
  t)

(defclass stub-output-reader (subprocess-output-reader) ())

(defmethod subprocess-output-reader-read-from ((reader stub-output-reader) from-byte)
  (declare (ignore reader from-byte))
  (list :text "" :next-offset 0 :lossy nil))

(defmethod subprocess-spawn ((runtime stub-runtime) spec)
  "A hand-built handle: the seam is spawn-only, so this is all an implementation owes."
  (declare (ignore runtime))
  (make-instance
   'stub-handle
   :collected (when (collect-mode-p (stdio-stdout (spawn-spec-stdio spec)))
                (list :stdout (make-instance 'stub-output-reader)))))

(defclass stub-runtime-twin (stub-runtime) ()
  (:documentation "A second provider, which the one-service rule must refuse."))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-runtime (ctx runtime)
  "Mount RUNTIME over CTX, provided under the seam's key, and answer the fiber.

The adapter's `:PROVIDE' alist maps the native service's own name onto
+SUBPROCESS-SERVICE-NAME+, the key a consumer resolves.  A fixture that used to
load a Cordis plugin directly calls this instead."
  (let ((name (eikonal.harness.native.service:service-name runtime)))
    (unless name
      (error "mount-runtime: ~a has no service name" runtime))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list runtime)
           :provide (list (cons name +subprocess-service-name+))))))

(defun runtime-of (ctx)
  "The `subprocess' service CTX provides, read by the name a consumer would use."
  (eikonal.harness.native.compat:host-service ctx +subprocess-service-name+))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test a-concrete-provider-registers-as-subprocess-and-serves-the-abstract-api
  (let* ((ctx (cordis:make-context))
         (runtime (make-instance 'stub-runtime :name :stub-runtime))
         (fiber (mount-runtime ctx runtime)))
    (is (eq :active (cordis:fiber-state fiber)))
    (let ((service (runtime-of ctx)))
      ;; The service name is the base class's, so a consumer reading the seam's
      ;; own constant finds a provider whatever the provider is called.
      (is (typep service 'stub-runtime))
      (is (string= "/bin/true" (subprocess-resolve-executable service "true")))
      (is (equal (list :platform :posix)
                 (subprocess-terminal-environment service)))
      (let ((handle (subprocess-spawn service (sample-spec))))
        (is (typep handle 'subprocess-handle))
        (is (null (subprocess-handle-stdin handle)))
        (is (equal (list :text "" :next-offset 0 :lossy nil)
                   (subprocess-output-reader-read-from
                    (subprocess-collected-stdout
                     (subprocess-handle-collected handle))
                    0)))
        (subprocess-handle-terminate handle)
        (is (subprocess-handle-wait-for-exit handle))
        (is (equal (list :exit-code 0 :signal nil)
                   (subprocess-handle-done handle)))))))

(test a-piped-output-mode-yields-no-collected-reader
  ;; The reader is present exactly when the stream asked for collect mode; a
  ;; caller that asked for a raw stream gets the stream and nothing here.
  (let* ((ctx (cordis:make-context))
         (handle (progn
                   (mount-runtime ctx (make-instance 'stub-runtime
                                                     :name :stub-runtime))
                   (subprocess-spawn
                    (runtime-of ctx)
                    (list :argv #("true") :cwd "/stub"
                          :stdio (list :stdin :ignore
                                       :stdout :pipe
                                       :stderr :inherit)
                          :grace-ms 1)))))
    (is (null (subprocess-handle-collected handle)))))

(test a-second-implementation-is-refused
  ;; One implementation per tree key.  Each native-context-plugin starts its own
  ;; native context, so the native side could hold two; what refuses the second is
  ;; the adapter's provide of +SUBPROCESS-SERVICE-NAME+, which is the same
  ;; one-implementation-per-context rule the source got from Cordis' own guard.
  (let ((ctx (cordis:make-context)))
    (is (eq :active
            (cordis:fiber-state
             (mount-runtime ctx (make-instance 'stub-runtime :name :stub-runtime)))))
    (let ((second (mount-runtime ctx (make-instance 'stub-runtime-twin
                                                    :name :stub-runtime-twin))))
      (is (eq :failed (cordis:fiber-state second)))
      (is (typep (cordis:fiber-error second) 'cordis:duplicate-service-error)))
    ;; the first implementation is still the one registered
    (is (typep (runtime-of ctx) 'stub-runtime))))

(test disposal-releases-the-service
  (let* ((ctx (cordis:make-context))
         (fiber (mount-runtime ctx (make-instance 'stub-runtime :name :stub-runtime))))
    (is (typep (runtime-of ctx) 'stub-runtime))
    (cordis:fiber-dispose fiber)
    (is (null (runtime-of ctx)))))

;;; ---------------------------------------------------------------------------
;;; The abstract members
;;; ---------------------------------------------------------------------------

(test the-base-service-implements-nothing
  (let* ((ctx (cordis:make-context))
         (fiber (mount-runtime ctx (make-subprocess-runtime))))
    (is (eq :active (cordis:fiber-state fiber)))
    (let ((runtime (runtime-of ctx)))
      (is (signals-p (lambda () (subprocess-resolve-executable runtime "true"))))
      (is (signals-p (lambda () (subprocess-terminal-environment runtime))))
      (is (signals-p (lambda () (subprocess-spawn runtime (sample-spec)))))
      (is (signals-p (lambda () (subprocess-spawn-terminal
                                  runtime (list :argv #("bash")))))))))
