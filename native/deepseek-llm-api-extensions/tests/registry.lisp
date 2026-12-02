;;;; registry.lisp --- the DeepSeek top-level request-field registry

(in-package #:eikonal.harness.native.deepseek-llm-api-extensions/tests)

(in-suite api-extensions-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun mount-api-extensions (ctx)
  "Mount the native registry over CTX, as the tree's row does.

The adapter provides the instance under the package's key and nothing else: no
service above this row reads the registry object, but a provider must resolve it
through that key, which is why the `:provide' mapping names the exact symbol.
Answers the adapter's fiber, whose disposal stops the native context."
  (let ((fiber
          (cordis:context-plugin
           ctx 'eikonal.harness.native.compat:native-context-plugin
           (list :services
                 (list (make-deepseek-llm-api-extensions-service :context ctx))
                 :provide
                 (list (cons :deepseek-llm-api-extensions-service
                             'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions))))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defun registry-of (ctx)
  "The registry instance CTX provides, resolved the way a consumer resolves it."
  (eikonal.harness.native.compat:host-service ctx 'deepseek-llm-api-extensions))

(defun setup ()
  "A root context carrying the native registry service, provided under its key."
  (let ((ctx (cordis:make-context)))
    (mount-api-extensions ctx)
    ;; The key is what every provider and the tree resolve; a mapping that names
    ;; another symbol would leave the service unreachable even though it started.
    (assert (typep (registry-of ctx) 'deepseek-llm-api-extensions-service))
    ctx))

(defun fresh-signal ()
  "A fresh request signal that has not aborted."
  (eikonal.harness.util.timeout:make-abort-signal))

(defun request (&key (body '()) (signal (fresh-signal)) session-id purpose)
  "One base request, carrying SESSION-ID and PURPOSE only when given.

The original's spec builds the object literal inline; naming the two optional
members here is what lets a test state a request that omits them."
  (let ((request (list :body body :signal signal)))
    (when session-id (setf request (append request (list :session-id session-id))))
    (when purpose (setf request (append request (list :purpose purpose))))
    request))

(defun signal-of (thunk)
  "The condition THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Preparation and acceptance
;;; ---------------------------------------------------------------------------

(test prepares-detached-fields-and-accepts-every-provider-exactly-once
  (let* ((ctx (setup))
         (first-commits 0)
         (second-commits 0)
         (mutable (list :value "original")))
    (api-extension-register
     ctx "test_alpha"
     (lambda (request)
       (declare (ignore request))
       (list :value mutable :accept (lambda () (incf first-commits)))))
    (api-extension-register
     ctx "test_beta"
     (lambda (request)
       (list :value (if (api-extension-field (api-extension-request-body request) "messages")
                        1
                        0)
             :accept (lambda () (incf second-commits)))))
    (let ((prepared (api-extensions-prepare
                     ctx (request :body (list "messages" #()) :session-id "s"))))
      ;; The provider's own object is unreachable from the prepared fields, so a
      ;; later write to it cannot reach the outgoing request.
      (setf (getf mutable :value) "changed")
      (is (equal (list "test_alpha" (list :value "original") "test_beta" 1)
                 (api-extensions-fields prepared)))
      (is (equal "original"
                 (getf (api-extension-field (api-extensions-fields prepared) "test_alpha")
                       :value)))
      ;; Repeated acceptance joins the same settlement rather than committing twice.
      (funcall (api-extensions-accept prepared))
      (funcall (api-extensions-accept prepared))
      (is (= 1 first-commits))
      (is (= 1 second-commits)))))

(test reads-the-request-facts-a-provider-is-given
  (let* ((ctx (setup))
         (seen nil)
         (signal (fresh-signal)))
    (api-extension-register ctx "test_alpha"
                            (lambda (request) (setf seen request) nil))
    (api-extensions-prepare ctx (request :body (list "model" "deepseek-chat")
                                         :signal signal :session-id "s" :purpose :compaction))
    (is (equal (list "model" "deepseek-chat") (api-extension-request-body seen)))
    (is (equal "deepseek-chat"
               (api-extension-field (api-extension-request-body seen) "model")))
    ;; A key the body does not state reads as NIL, which is how a provider tells
    ;; "no value for this request" from a stated one.
    (is (null (api-extension-field (api-extension-request-body seen) "messages")))
    (is (equal "s" (api-extension-request-session-id seen)))
    (is (eq :compaction (api-extension-request-purpose seen)))
    (is (eq signal (api-extension-request-signal seen)))
    ;; Both optional members are absent when the caller states neither.
    (api-extensions-prepare ctx (request :signal signal))
    (is (null (api-extension-request-session-id seen)))
    (is (null (api-extension-request-purpose seen)))))

(test runs-a-commit-that-takes-no-arguments
  ;; The original binds a commit to its own answer so that a commit can be a
  ;; method receiver; here the provider's closure is what carries that state, and
  ;; the registry hands it nothing.
  (let* ((ctx (setup))
         (commits 0)
         (answer (list :value (list :value "receiver"))))
    (setf (getf answer :accept) (lambda () (incf commits)))
    (api-extension-register ctx "test_alpha"
                            (lambda (request) (declare (ignore request)) answer))
    (let ((prepared (api-extensions-prepare ctx (request))))
      (is (equal (list :value "receiver") (api-extension-value answer)))
      (is (functionp (api-extension-accept answer)))
      (funcall (api-extensions-accept prepared))
      (is (= 1 commits)))))

(test rejects-duplicate-fields-and-releases-ownership-with-the-registering-fiber
  (let* ((ctx (setup))
         (owner (cordis:context-extend ctx)))
    (let ((dispose (api-extension-register owner "test_alpha"
                                           (lambda (request)
                                             (declare (ignore request))
                                             (list :value (list :value "one"))))))
      (is (search "already registered"
                  (error-text (lambda ()
                                (api-extension-register ctx "test_alpha"
                                                        (lambda (request)
                                                          (declare (ignore request))
                                                          (list :value (list :value "two"))))))))
      (funcall dispose))
    (api-extension-register ctx "test_alpha"
                            (lambda (request)
                              (declare (ignore request))
                              (list :value (list :value "replacement"))))
    (is (equal (list "test_alpha" (list :value "replacement"))
               (api-extensions-fields (api-extensions-prepare ctx (request)))))))

(test settles-every-acceptance-callback-before-reporting-one-or-several-failures
  (let* ((ctx (setup))
         (later 0)
         (alpha (make-condition 'simple-error :format-control "alpha failed"))
         (beta (make-condition 'simple-error :format-control "beta failed")))
    (api-extension-register ctx "test_alpha"
                            (lambda (request)
                              (declare (ignore request))
                              (list :value (list :value "x")
                                    :accept (lambda () (error alpha)))))
    (api-extension-register ctx "test_beta"
                            (lambda (request)
                              (declare (ignore request))
                              (list :value 2
                                    :accept (lambda () (incf later) (error beta)))))
    (let* ((prepared (api-extensions-prepare ctx (request)))
           (signalled (signal-of (lambda () (funcall (api-extensions-accept prepared))))))
      (is (typep signalled 'api-extension-acceptance-error))
      ;; Every commit ran, and the failures come back in registration order.
      (is (= 1 later))
      (is (equal (list alpha beta) (api-extension-acceptance-errors signalled)))
      ;; A later call joins the same settlement: nothing commits again, and the
      ;; same failure is reported.
      (is (eq signalled (signal-of (lambda () (funcall (api-extensions-accept prepared))))))
      (is (= 1 later)))))

(test reports-a-single-acceptance-failure-verbatim-and-omits-an-undefined-contribution
  (let* ((ctx (setup))
         (failure (make-condition 'simple-error :format-control "single failure")))
    (api-extension-register ctx "test_alpha"
                            (lambda (request)
                              (declare (ignore request))
                              (list :value (list :value "x")
                                    :accept (lambda () (error failure)))))
    (api-extension-register ctx "test_beta"
                            (lambda (request) (declare (ignore request)) nil))
    (let ((prepared (api-extensions-prepare ctx (request))))
      (is (equal (list "test_alpha" (list :value "x")) (api-extensions-fields prepared)))
      (is (eq failure (signal-of (lambda () (funcall (api-extensions-accept prepared)))))))))

(test rejects-invalid-field-names-and-preparation-failures-before-returning-fields
  (let ((ctx (setup)))
    (dolist (field (list "" " padded "))
      (is (search "non-blank trimmed"
                  (error-text (lambda () (api-extension-register ctx field (lambda (request) request)))))
          (format nil "~s should be refused" field)))
    (api-extension-register ctx "test_alpha"
                            (lambda (request)
                              (declare (ignore request))
                              (error "prepare failed")))
    (is (equal "prepare failed"
               (error-text (lambda () (api-extensions-prepare ctx (request))))))))

(test refuses-a-request-whose-signal-already-aborted
  (let* ((ctx (setup))
         (aborted (fresh-signal))
         (calls 0))
    (api-extension-register ctx "test_alpha"
                            (lambda (request) (declare (ignore request)) (incf calls) nil))
    (eikonal.harness.util.timeout:abort-signal-abort aborted "cancelled before preparation")
    (is (equal "cancelled before preparation"
               (error-text (lambda () (api-extensions-prepare ctx (request :signal aborted))))))
    (is (= 0 calls))
    ;; A reason that is a condition keeps its identity, which is what a caller
    ;; that aborted with one is entitled to match on.
    (let* ((second (fresh-signal))
           (reason (make-condition 'simple-error :format-control "cancelled by condition")))
      (eikonal.harness.util.timeout:abort-signal-abort second reason)
      (is (eq reason (signal-of (lambda () (api-extensions-prepare ctx (request :signal second)))))))))
