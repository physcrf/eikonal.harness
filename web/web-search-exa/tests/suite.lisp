;;;; suite.lisp --- the Exa search provider

(in-package #:eikonal.harness.web.web-search-exa/tests)

(def-suite exa-suite :description "The Exa-backed search provider.")

(in-suite exa-suite)

(defun json-body (value)
  (eikonal.harness.util.json:json-stringify value))

(defun recording-transport (response)
  "A transport answering RESPONSE and recording the request it was given."
  (let ((requests '()))
    (values (lambda (request)
              (push request requests)
              response)
            (lambda () requests))))

(defun last-request (transport)
  "The request TRANSPORT was last given."
  (funcall transport))

(test maps-a-result-and-drops-snippet-less-entries
  (let ((source (map-exa-result (list "url" "https://example.test/a"
                                      "title" "A"
                                      "publishedDate" "2024-01-02"
                                      "highlights" (vector "  " "first real")
                                      ))))
    (is (not (null source)))
    (is (equal "https://example.test/a" (web-search-source-url source)))
    (is (equal "A" (web-search-source-title source)))
    (is (equal "first real" (web-search-source-snippet source)))
    (is (equal "2024-01-02" (web-search-source-published-at source))))
  (is (null (map-exa-result (list "url" "https://example.test/b"
                                  "highlights" (vector "   "))))))

(test maps-a-response-envelope
  (let* ((response (list "results" (vector (list "url" "https://example.test/a"
                                                 "highlights" (vector "snippet"))
                                           (list "url" "https://example.test/b"))))
         (result (map-exa-response response))
         (sources (web-search-result-sources result)))
    (is (= 1 (length sources)))
    (is (equal "https://example.test/a" (web-search-source-url (aref sources 0))))
    ;; Exa returns no generated answer, and the seam owns truncation.
    (is (null (web-search-result-truncated result)))))

(test the-request-carries-the-configured-form
  (multiple-value-bind (transport requests)
      (recording-transport (list :status 200 :body (json-body (list "results" (vector)))))
    (let* ((provider (make-exa-search-provider
                      :options (make-exa-options :api-key "k" :num-results 3
                                                 :search-type "neural"
                                                 :highlights-per-result 2
                                                 :fetch transport))))
      (web-search-provider-search provider (make-web-search-request :query "q" :max-results 7))
      (let* ((request (first (funcall requests)))
             (body (eikonal.harness.util.json:json-parse (getf request :body))))
        (is (equal "https://api.exa.ai/search" (getf request :url)))
        (is (equal :post (getf request :method)))
        (is (equal "Bearer k" (eikonal.harness.util.json:json-object-field
                                (getf request :headers) "authorization")))
        (is (equal "q" (eikonal.harness.util.json:json-object-field body "query")))
        (is (equal "neural" (eikonal.harness.util.json:json-object-field body "type")))
        ;; A per-request bound wins over the configured default.
        (is (= 7 (eikonal.harness.util.json:json-object-field body "numResults")))
        (is (= 2 (eikonal.harness.util.json:json-object-field
                  (eikonal.harness.util.json:json-object-field
                   (eikonal.harness.util.json:json-object-field body "contents")
                   "highlights")
                  "highlightsPerUrl")))))))

(test a-missing-per-request-bound-falls-back-to-the-default
  (multiple-value-bind (transport requests)
      (recording-transport (list :status 200 :body (json-body (list "results" (vector))))) 
    (let ((provider (make-exa-search-provider
                     :options (make-exa-options :api-key "k" :num-results 3
                                                :fetch transport))))
      (web-search-provider-search provider (make-web-search-request :query "q"))
      (let ((body (eikonal.harness.util.json:json-parse (getf (first (funcall requests)) :body))))
        (is (= 3 (eikonal.harness.util.json:json-object-field body "numResults")))))
    ;; With neither stated the member is absent.
    (let ((provider (make-exa-search-provider
                     :options (make-exa-options :api-key "k" :fetch transport))))
      (web-search-provider-search provider (make-web-search-request :query "q"))
      (let ((body (eikonal.harness.util.json:json-parse (getf (first (funcall requests)) :body))))
        (is (null (eikonal.harness.util.json:json-object-field body "numResults")))))))

(test an-http-error-carries-the-json-detail-or-the-status
  (let ((provider (make-exa-search-provider
                   :options (make-exa-options
                             :api-key "k"
                             :fetch (lambda (request)
                                      (declare (ignore request))
                                      (list :status 429 :body (json-body (list "error" "rate limited"))))))))
    (handler-case
        (progn (web-search-provider-search provider (make-web-search-request :query "q"))
               (is nil "expected a refusal"))
      (web-error (condition)
        (is (equal "WEB_PROVIDER_ERROR" (harness.error.code condition)))
        (is (equal "rate limited" (harness.error.message condition))))))
  (let ((provider (make-exa-search-provider
                   :options (make-exa-options
                             :api-key "k"
                             :fetch (lambda (request)
                                      (declare (ignore request))
                                      (list :status 502 :body "<html>"))))))
    (handler-case
        (progn (web-search-provider-search provider (make-web-search-request :query "q"))
               (is nil "expected a refusal"))
      (web-error (condition)
        (is (search "HTTP 502" (harness.error.message condition)))))))

(test availability-needs-a-key-a-base-url-and-positive-limits
  (flet ((available-p (&rest options)
           (web-search-provider-available-p
            (make-exa-search-provider :options (apply #'make-exa-options options)))))
    (is (available-p :api-key "k"))
    (is (not (available-p :api-key "")))
    (is (not (available-p :api-key "k" :base-url "not a url")))
    (is (not (available-p :api-key "k" :highlights-per-result 0)))
    (is (not (available-p :api-key "k" :num-results 0)))
    (is (available-p :api-key "k" :num-results 5))))

(defun mount-web (ctx)
  "Mount the web seam expecting this provider's id."
  (cordis:context-plugin ctx 'web-runtime (list :search-provider "exa"))
  (cordis:context-get ctx +web-service-name+))

(test the-plugin-registers-into-the-web-seam
  (multiple-value-bind (transport requests)
      (recording-transport (list :status 200
                                 :body (json-body (list "results"
                                                        (vector (list "url" "https://example.test/a"
                                                                      "highlights" (vector "snippet"))))))) 
    (let* ((ctx (cordis:make-context))
           (web (mount-web ctx))
           (fiber (cordis:context-plugin ctx 'web-search-exa
                                         (list :api-key "k" :fetch transport))))
      (is (eq :active (cordis:fiber-state fiber)))
      (let ((result (web-runtime-search
                     web (make-web-search-request :query "q"))))
        (is (= 1 (length (web-search-result-sources result))))
        (is (equal "https://example.test/a"
                   (web-search-source-url (aref (web-search-result-sources result) 0))))
        (is (equal "https://api.exa.ai/search" (getf (first (funcall requests)) :url)))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'exa-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness Exa search provider Common Lisp port~%"
            passed)
    (unless passed
      (error "The Exa search provider test suite failed."))
    passed))
