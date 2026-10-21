;;;; suite.lisp --- the Perplexity search provider

(in-package #:eikonal.harness.web.web-search-perplexity/tests)

(def-suite perplexity-suite :description "The Perplexity-backed search provider.")

(in-suite perplexity-suite)

(defun json-body (value)
  (eikonal.harness.util.json:json-stringify value))

(defun recording-transport (response)
  "A transport answering RESPONSE and recording the request it was given."
  (let ((requests '()))
    (values (lambda (request)
              (push request requests)
              response)
            (lambda () requests))))

(defun field (object name)
  (eikonal.harness.util.json:json-object-field object name))

(test a-structured-result-omits-blank-fields
  (let ((source (map-perplexity-result (list "url" "https://example.test/a"
                                             "title" ""
                                             "snippet" "s"
                                             "date" "2024-01-02"))))
    (is (equal "https://example.test/a" (web-search-source-url source)))
    (is (null (web-search-source-title source)))
    (is (equal "s" (web-search-source-snippet source)))
    (is (equal "2024-01-02" (web-search-source-published-at source)))))

(test a-response-prefers-structured-results-and-falls-back-to-citations
  (let* ((structured (map-perplexity-response
                      (list "choices" (vector (list "message" (list "content" "answer")))
                            "search_results" (vector (list "url" "https://example.test/a")
                                                     (list "url" "https://example.test/b")))))
         (sources (web-search-result-sources structured)))
    (is (equal "answer" (web-search-result-content structured)))
    (is (= 2 (length sources)))
    (is (equal "https://example.test/a" (web-search-source-url (aref sources 0))))
    ;; An empty answer is omitted rather than stated empty.
    (is (null (web-search-result-content
               (map-perplexity-response (list "choices" (vector (list "message" (list "content" "")))))))))
  ;; Without `search_results', citations carry only a URL.
  (let* ((fallback (map-perplexity-response
                    (list "citations" (vector "https://example.test/c"
                                              "https://example.test/d"))))
         (sources (web-search-result-sources fallback)))
    (is (= 2 (length sources)))
    (is (equal "https://example.test/c" (web-search-source-url (aref sources 0))))
    (is (null (web-search-source-title (aref sources 0))))))

(test the-request-carries-the-chat-completions-shape
  (multiple-value-bind (transport requests)
      (recording-transport (list :status 200 :body (json-body (list "search_results" (vector)))))
    (let ((provider (make-perplexity-search-provider
                     :options (make-perplexity-options :api-key "k" :model "sonar-pro"
                                                       :max-tokens 64
                                                       :search-recency "week"
                                                       :fetch transport))))
      (web-search-provider-search provider (make-web-search-request :query "q" :max-results 9))
      (let* ((request (first (funcall requests)))
             (body (eikonal.harness.util.json:json-parse (getf request :body)))
             (message (aref (field body "messages") 0)))
        (is (equal "https://api.perplexity.ai/chat/completions" (getf request :url)))
        (is (equal :post (getf request :method)))
        (is (equal "Bearer k" (field (getf request :headers) "authorization")))
        (is (equal "sonar-pro" (field body "model")))
        (is (= 64 (field body "max_tokens")))
        (is (equal "week" (field body "search_recency_filter")))
        (is (equal "user" (field message "role")))
        (is (equal "q" (field message "content")))))))

(test an-omitted-recency-keeps-the-body-member-absent
  (multiple-value-bind (transport requests)
      (recording-transport (list :status 200 :body (json-body (list "search_results" (vector)))))
    (let ((provider (make-perplexity-search-provider
                     :options (make-perplexity-options :api-key "k" :fetch transport))))
      (web-search-provider-search provider (make-web-search-request :query "q"))
      (let ((body (eikonal.harness.util.json:json-parse (getf (first (funcall requests)) :body))))
        (is (null (field body "search_recency_filter")))))))

(test an-http-error-carries-the-nested-or-string-detail
  (dolist (case (list (list (list "error" (list "message" "nested detail")) "nested detail")
                      (list (list "error" "string detail") "string detail")
                      (list (list "message" "flat detail") "flat detail")))
    (destructuring-bind (payload expected) case
      (let ((provider (make-perplexity-search-provider
                       :options (make-perplexity-options
                                 :api-key "k"
                                 :fetch (lambda (request)
                                          (declare (ignore request))
                                          (list :status 400 :body (json-body payload)))))))
        (handler-case
            (progn (web-search-provider-search provider (make-web-search-request :query "q"))
                   (is nil "expected a refusal"))
          (web-error (condition)
            (is (equal "WEB_PROVIDER_ERROR" (harness.error.code condition)))
            (is (equal expected (harness.error.message condition)))))))))

(test availability-needs-a-key-and-a-positive-token-bound
  (flet ((available-p (&rest options)
           (web-search-provider-available-p
            (make-perplexity-search-provider :options (apply #'make-perplexity-options options)))))
    (is (available-p :api-key "k"))
    (is (not (available-p :api-key "")))
    (is (not (available-p :api-key "k" :base-url "not a url")))
    (is (not (available-p :api-key "k" :max-tokens 0)))
    (is (available-p :api-key "k" :max-tokens 8))))

(test the-plugin-registers-into-the-web-seam
  (multiple-value-bind (transport requests)
      (recording-transport (list :status 200
                                 :body (json-body (list "choices" (vector (list "message" (list "content" "answer")))
                                                        "search_results" (vector (list "url" "https://example.test/a"))))))
    (let* ((ctx (cordis:make-context))
           (web (progn (cordis:context-plugin ctx 'web-runtime (list :search-provider "perplexity"))
                       (cordis:context-get ctx +web-service-name+)))
           (fiber (cordis:context-plugin ctx 'web-search-perplexity
                                         (list :api-key "k" :fetch transport))))
      (is (eq :active (cordis:fiber-state fiber)))
      (let ((result (web-runtime-search web (make-web-search-request :query "q"))))
        (is (equal "answer" (web-search-result-content result)))
        (is (= 1 (length (web-search-result-sources result))))
        (is (equal "https://api.perplexity.ai/chat/completions"
                   (getf (first (funcall requests)) :url)))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'perplexity-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness Perplexity search provider Common Lisp port~%"
            passed)
    (unless passed
      (error "The Perplexity search provider test suite failed."))
    passed))
