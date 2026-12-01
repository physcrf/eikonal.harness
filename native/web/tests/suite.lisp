;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `packages/web/web/tests/web.spec.ts'.  The cases follow the
;;;; original's five groups one for one: registration, execution resolution,
;;;; maxResults enforcement, the fetch capability, and the error type.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Providers are classes, and their operations are function values
;;;;     The original's `makeSearchProvider' and `makeFetchProvider' build object
;;;;     literals over a scripted operation.  Here SCRIPTED-SEARCH-PROVIDER and
;;;;     SCRIPTED-FETCH-PROVIDER carry the availability flag and the operation,
;;;;     and the two generic functions dispatch to them.
;;;;   Execution is synchronous
;;;;     `await expect(...).rejects' becomes a call that either answers or
;;;;     signals; SIGNALS-CODE is the one helper every failure case reads.
;;;;   The abort signal is a value forwarded unchanged
;;;;     The original asserts the provider saw the very AbortController's signal
;;;;     object; here the provider records the ABORT-SIGNAL structure it was
;;;;     handed and the case compares identity, which is the same contract.
;;;;   The registering context is passed explicitly
;;;;     The registration entries take the caller's context in place of the
;;;;     original's traceable `this.ctx'.  The cases read it from MOUNT-WEB for
;;;;     the root-level registrations and mount a real injecting plugin for the
;;;;     fiber-disposal case, whose `{ inject: [\'web\'] }' becomes `:inject'.
;;;;   The service is mounted as a native service
;;;;     The original loads the Cordis plugin `web-runtime'.  MOUNT-WEB constructs
;;;;     the native WEB-RUNTIME and mounts it through the compat bridge, provided
;;;;     under the consumer-visible +WEB-SERVICE-NAME+, so the tests read it from
;;;;     the same key production consumers use.  That the bridge maps the native
;;;;     name onto the legacy key is itself what the fixture exercises.

(in-package #:eikonal.harness.native.web/tests)

(def-suite web-suite
  :description "The web capability seam: registration, provider selection, result capping, and refusal.")

(in-suite web-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-code (expected thunk)
  "Whether THUNK signalled a WEB-ERROR carrying the code EXPECTED.

A different condition, or one with another code, answers NIL so the case fails."
  (handler-case (progn (funcall thunk) nil)
    (web-error (condition) (equal (harness.error.code condition) expected))
    (error () nil)))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass scripted-search-provider (web-search-provider)
  ((available :initarg :available :accessor scripted-search-provider-available)
   (search :initarg :search :accessor scripted-search-provider-search))
  (:documentation "A search provider whose availability and operation are scripted."))

(defmethod web-search-provider-available-p ((provider scripted-search-provider))
  (scripted-search-provider-available provider))

(defmethod web-search-provider-search ((provider scripted-search-provider)
                                       request &optional signal)
  (funcall (scripted-search-provider-search provider) request signal))

(defclass scripted-fetch-provider (web-fetch-provider)
  ((available :initarg :available :accessor scripted-fetch-provider-available)
   (fetch :initarg :fetch :accessor scripted-fetch-provider-fetch))
  (:documentation "A fetch provider whose availability and result are scripted."))

(defmethod web-fetch-provider-available-p ((provider scripted-fetch-provider))
  (scripted-fetch-provider-available provider))

(defmethod web-fetch-provider-fetch ((provider scripted-fetch-provider)
                                     request &optional signal)
  (funcall (scripted-fetch-provider-fetch provider) request signal))

(defun make-search-provider (id available search)
  "A search provider answering SEARCH, available when AVAILABLE."
  (make-instance 'scripted-search-provider :id id :available available :search search))

(defun make-fetch-provider (id available result)
  "A fetch provider answering RESULT, available when AVAILABLE."
  (make-instance 'scripted-fetch-provider
                 :id id
                 :available available
                 :fetch (lambda (request signal)
                          (declare (ignore request signal))
                          result)))

(defun search-result (marker &key ((:content content) nil content-p)
                                   (sources (vector)) (truncated nil))
  "A result whose content is CONTENT when given, else MARKER."
  (make-web-search-result :content (if content-p content marker)
                          :sources sources
                          :truncated truncated))

(defun fetch-result (marker)
  "A 200 text result carrying MARKER."
  (make-web-fetch-result :url "https://example.com"
                         :status-code 200
                         :body (make-web-fetch-text marker)
                         :truncated nil))

(defun mount-web (&optional config)
  "Mount the native web runtime through the compat bridge.

The service is constructed with the registration context and the row's
configuration, then provided to the surrounding tree under +WEB-SERVICE-NAME+,
which is the legacy symbol a consumer resolves it by.  Answers (VALUES CTX WEB)."
  (let* ((ctx (make-context))
         (web (make-web-runtime :context ctx :configuration config)))
    (context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list web)
           :provide (list (cons :web-runtime +web-service-name+))))
    (values ctx (context-get ctx +web-service-name+))))

(defplugin web-contributing-plugin
    (:inject (list +web-service-name+))
    (ctx config)
  ;; Registers a scripted search provider through its own context, which is the
  ;; original's function plugin carrying `{ inject: [\'web\'] }'.  The inject
  ;; declaration is what lets the body read the `web' service.
  (declare (ignore config))
  (web-runtime-register-search-provider
   (context-get ctx +web-service-name+) ctx
   (make-search-provider "exa" t
                         (lambda (request signal)
                           (declare (ignore request signal))
                           (search-result "exa"))))
  ;; Answer NIL rather than the disposer, matching the original's brace-bodied
  ;; arrow.  The registration's own effect owns the cleanup.
  nil)

(defun search-of (web &key (query "q") max-results)
  "Run one search on WEB."
  (web-runtime-search web (make-web-search-request :query query :max-results max-results)))

(defun fetch-of (web &key (url "https://example.com"))
  "Run one fetch on WEB."
  (web-runtime-fetch web (make-web-fetch-request :url url)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-a-search-provider-and-unregisters-via-the-disposer
  (multiple-value-bind (ctx web) (mount-web)
    (let ((dispose (web-runtime-register-search-provider
                    web ctx
                    (make-search-provider
                     "exa" t
                     (lambda (request signal)
                       (declare (ignore request signal))
                       (search-result "exa"))))))
      (is (equal "exa" (web-search-result-content (search-of web))))
      (funcall dispose)
      (is (signals-code "WEB_PROVIDER_UNAVAILABLE" (lambda () (search-of web)))))))

(test signals-duplicate-provider-on-a-duplicate-search-id
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (is (signals-code
         "WEB_DUPLICATE_PROVIDER"
         (lambda ()
           (web-runtime-register-search-provider
            web ctx (make-search-provider "exa" t
                                          (lambda (request signal)
                                            (declare (ignore request signal))
                                            (search-result "exa")))))))))

(test keeps-search-and-fetch-id-namespaces-independent
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider "shared" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "shared"))))
    (is (typep (web-runtime-register-fetch-provider
                web ctx (make-fetch-provider "shared" t (fetch-result "shared")))
               'function))))

(test disposes-provider-registrations-when-the-contributing-fiber-is-disposed
  (multiple-value-bind (ctx web) (mount-web)
    (let ((fiber (context-plugin ctx 'web-contributing-plugin)))
      (is (equal "exa" (web-search-result-content (search-of web))))
      (fiber-dispose fiber)
      (is (signals-code "WEB_PROVIDER_UNAVAILABLE" (lambda () (search-of web)))))))

;;; ---------------------------------------------------------------------------
;;; Execution resolution
;;; ---------------------------------------------------------------------------

(test a-provider-without-an-opinion-is-ready
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-fetch-provider
     web ctx
     (make-instance 'scripted-fetch-provider
                    :id "http" :available t
                    :fetch (lambda (request signal)
                             (declare (ignore request signal))
                             nil)))
    ;; Selection succeeds, and the provider has no readiness method of its own, so
    ;; the shipped default admits it.
    (is (eq t (web-runtime-fetch-ready-p web nil)))
    (is (eq t (web-runtime-search-ready-p web nil)))))

(test a-selection-failure-is-ready-because-the-call-reports-it
  (multiple-value-bind (ctx web) (mount-web)
    (declare (ignore ctx))
    ;; Nothing is registered: fetch() would answer WEB_PROVIDER_UNAVAILABLE, which
    ;; is a better answer to the model than hiding the tool.
    (is (eq t (web-runtime-fetch-ready-p web nil)))))

(test signals-provider-unavailable-when-nothing-is-registered
  (multiple-value-bind (ctx web) (mount-web)
    (declare (ignore ctx))
    (is (signals-code "WEB_PROVIDER_UNAVAILABLE" (lambda () (search-of web))))))

(test signals-provider-unavailable-when-providers-exist-but-none-are-usable
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" nil
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (is (signals-code "WEB_PROVIDER_UNAVAILABLE" (lambda () (search-of web))))))

(test signals-configured-missing-for-an-unregistered-configured-id
  (multiple-value-bind (ctx web) (mount-web (list :search-provider "perplexity"))
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (is (signals-code "WEB_PROVIDER_CONFIGURED_MISSING" (lambda () (search-of web))))))

(test signals-configured-unavailable-for-an-unusable-configured-id
  (multiple-value-bind (ctx web) (mount-web (list :search-provider "exa"))
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" nil
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (is (signals-code "WEB_PROVIDER_CONFIGURED_UNAVAILABLE" (lambda () (search-of web))))))

(test signals-ambiguous-rather-than-picking-by-order
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (web-runtime-register-search-provider
     web ctx (make-search-provider "perplexity" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "perplexity"))))
    (is (signals-code "WEB_PROVIDER_AMBIGUOUS" (lambda () (search-of web))))))

(test runs-the-configured-provider-even-when-another-is-registered
  (multiple-value-bind (ctx web) (mount-web (list :search-provider "perplexity"))
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (web-runtime-register-search-provider
     web ctx (make-search-provider "perplexity" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "perplexity"))))
    (is (equal "perplexity" (web-search-result-content (search-of web))))))

(test ignores-unusable-providers-when-auto-selecting
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (web-runtime-register-search-provider
     web ctx (make-search-provider "perplexity" nil
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "perplexity"))))
    (is (equal "exa" (web-search-result-content (search-of web))))))

(test does-not-let-registration-order-change-auto-selection
  (multiple-value-bind (ctx-a web-a) (mount-web)
    (web-runtime-register-search-provider
     web-a ctx-a (make-search-provider "exa" nil
                                       (lambda (request signal)
                                         (declare (ignore request signal))
                                         (search-result "exa"))))
    (web-runtime-register-search-provider
     web-a ctx-a (make-search-provider "perplexity" t
                                       (lambda (request signal)
                                         (declare (ignore request signal))
                                         (search-result "perplexity"))))
    (is (equal "perplexity" (web-search-result-content (search-of web-a)))))
  (multiple-value-bind (ctx-b web-b) (mount-web)
    (web-runtime-register-search-provider
     web-b ctx-b (make-search-provider "perplexity" t
                                       (lambda (request signal)
                                         (declare (ignore request signal))
                                         (search-result "perplexity"))))
    (web-runtime-register-search-provider
     web-b ctx-b (make-search-provider "exa" nil
                                       (lambda (request signal)
                                         (declare (ignore request signal))
                                         (search-result "exa"))))
    (is (equal "perplexity" (web-search-result-content (search-of web-b))))))

(test runs-the-selected-provider-and-returns-its-result
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider
              "exa" t
              (lambda (request signal)
                (declare (ignore request signal))
                (search-result "exa" :content "answer"
                                     :sources (vector (make-web-search-source :url "https://a"))))))
    (let ((result (search-of web)))
      (is (equal "answer" (web-search-result-content result)))
      (is (equal 1 (length (web-search-result-sources result))))
      (is (equal "https://a" (web-search-source-url
                              (aref (web-search-result-sources result) 0)))))))

(test forwards-the-abort-signal-to-the-provider
  (multiple-value-bind (ctx web) (mount-web)
    (let ((seen nil))
      (web-runtime-register-search-provider
       web ctx (make-search-provider
                "exa" t
                (lambda (request signal)
                  (declare (ignore request))
                  (setf seen signal)
                  (search-result "exa"))))
      (let ((signal (make-abort-signal)))
        (search-of web) ; without a signal first, to prove the next call's value is recorded
        (web-runtime-search web (make-web-search-request :query "q") signal)
        (is (eq signal seen))))))

;;; ---------------------------------------------------------------------------
;;; maxResults enforcement
;;; ---------------------------------------------------------------------------

(test truncates-sources-and-sets-truncated-when-a-provider-over-returns
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider
              "exa" t
              (lambda (request signal)
                (declare (ignore request signal))
                (search-result "exa"
                               :sources (vector (make-web-search-source :url "https://1")
                                                (make-web-search-source :url "https://2")
                                                (make-web-search-source :url "https://3"))))))
    (let ((result (search-of web :max-results 2)))
      (is (= 2 (length (web-search-result-sources result))))
      (is (web-search-result-truncated result)))))

(test leaves-truncated-false-when-within-the-bound
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider
              "exa" t
              (lambda (request signal)
                (declare (ignore request signal))
                (search-result "exa" :sources (vector (make-web-search-source :url "https://1"))))))
    (let ((result (search-of web :max-results 8)))
      (is (= 1 (length (web-search-result-sources result))))
      (is (not (web-search-result-truncated result))))))

(test does-not-bound-when-max-results-is-omitted
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider
              "exa" t
              (lambda (request signal)
                (declare (ignore request signal))
                (search-result "exa" :sources (vector (make-web-search-source :url "https://1")
                                                      (make-web-search-source :url "https://2"))))))
    (let ((result (search-of web)))
      (is (= 2 (length (web-search-result-sources result))))
      (is (not (web-search-result-truncated result))))))

;;; ---------------------------------------------------------------------------
;;; The fetch capability
;;; ---------------------------------------------------------------------------

(test resolves-and-runs-the-fetch-provider-independently-of-search
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-fetch-provider
     web ctx (make-fetch-provider "http" t (fetch-result "http")))
    (let ((result (fetch-of web)))
      (is (equal "http" (web-fetch-body-content (web-fetch-result-body result))))
      (is (= 200 (web-fetch-result-status-code result))))))

(test signals-provider-unavailable-for-fetch-when-none-is-registered
  (multiple-value-bind (ctx web) (mount-web)
    (web-runtime-register-search-provider
     web ctx (make-search-provider "exa" t
                                   (lambda (request signal)
                                     (declare (ignore request signal))
                                     (search-result "exa"))))
    (is (signals-code "WEB_PROVIDER_UNAVAILABLE" (lambda () (fetch-of web))))))

;;; ---------------------------------------------------------------------------
;;; The error type
;;; ---------------------------------------------------------------------------

(test web-error-is-a-harness-error-carrying-its-code
  (let ((condition (make-condition 'web-error :message "boom" :code "WEB_INVALID_URL")))
    (is (typep condition 'web-error))
    (is (equal "WEB_INVALID_URL" (harness.error.code condition)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests web-suite "Native web capability seam")
