;;;; suite.lisp --- the GitHub webhook adapter

(in-package #:eikonal.harness.experimental.webhook-github/tests)

(def-suite webhook-github-suite :description "The GitHub webhook adapter.")

(in-suite webhook-github-suite)

(defun octets (text)
  (eikonal.harness.util.crypto:string-to-octets text))

(defmacro refusal (expected-status &body body)
  "Assert BODY signals a webhook refusal of EXPECTED-STATUS, and answer it."
  `(handler-case (progn ,@body (fail "expected a webhook refusal"))
     (webhook-http-error (condition)
       (is (= ,expected-status (webhook-http-error-status condition)))
       condition)))

(test a-bounded-body-is-read-and-refused-by-its-ceilings
  (is (equal "{\"a\":1}"
             (read-bounded-utf8-body (list :body (octets "{\"a\":1}")) 100)))
  (refusal 413
    (read-bounded-utf8-body (list :headers (list "content-length" "200")
                                  :body (octets "x"))
                            100))
  ;; An undeclared body that is too long is refused too.
  (refusal 413 (read-bounded-utf8-body (list :body (octets "0123456789")) 4))
  ;; An invalid declared length and an aborted stream are 400.
  (refusal 400
    (read-bounded-utf8-body (list :headers (list "content-length" "1e3")
                                  :body (octets "x"))
                            100))
  (refusal 400 (read-bounded-utf8-body (list :body (octets "x") :complete-p nil) 100))
  ;; Invalid UTF-8 is refused rather than replaced.
  (refusal 400 (read-bounded-utf8-body (list :body (vector #xC3 #x28)) 100)))

(test a-content-type-must-name-json
  (is (is-json-content-type "application/json"))
  (is (is-json-content-type "Application/JSON"))
  (is (is-json-content-type "application/json; charset=utf-8"))
  (is (is-json-content-type "application/json;charset=\"utf-8\""))
  (is (not (is-json-content-type "application/json; charset=utf-16")))
  (is (not (is-json-content-type "application/json; charset=utf-8; extra=1")))
  (is (not (is-json-content-type "text/plain")))
  (is (not (is-json-content-type nil))))

(test a-header-must-be-present-exactly-once-and-non-empty
  (is (equal "pull_request"
             (required-header (list "x-github-event" "pull_request") "x-github-event")))
  (refusal 400 (required-header '() "x-github-event"))
  (refusal 400 (required-header (list "x-github-event" "  ") "x-github-event")))

(test a-signature-is-verified-in-constant-time
  (let* ((body "{\"action\":\"opened\"}")
         (octets (octets body))
         (digest (eikonal.harness.util.crypto:octets-to-hex
                  (eikonal.harness.util.crypto:hmac-sha256 "secret" octets))))
    (is (verify-github-signature "secret" octets (format nil "sha256=~a" digest)))
    ;; A different secret, a tampered body, a missing prefix, and a short digest all fail.
    (is (not (verify-github-signature "other" octets (format nil "sha256=~a" digest))))
    (is (not (verify-github-signature "secret" (octets "{\"action\":\"closed\"}")
                                      (format nil "sha256=~a" digest))))
    (is (not (verify-github-signature "secret" octets digest)))
    (is (not (verify-github-signature "secret" octets "sha256=abc")))))

(test a-payload-must-be-one-json-object
  (is (equal "opened"
             (eikonal.harness.util.json:json-object-field
              (parse-github-payload "{\"action\":\"opened\"}") "action")))
  (refusal 400 (parse-github-payload "not json"))
  (refusal 400 (parse-github-payload "[]"))
  (refusal 400 (parse-github-payload "null")))

(test a-delivery-names-its-provider-source-and-event
  (let ((delivery (github-webhook-delivery "repo" "d-1" "pull_request"
                                           (list "action" "opened") 123)))
    (is (equal "github" (getf delivery :kind)))
    (is (equal "repo" (getf delivery :source)))
    (is (equal "d-1" (getf delivery :delivery-id)))
    (is (equal "pull_request" (getf (getf delivery :event) :name)))
    (is (= 123 (getf delivery :received-at)))))

(test config-validation-refuses-a-bad-source-or-path
  (is (null (assert-github-config "repo" "/webhook/github")))
  (signals error (assert-github-config "" "/x"))
  (signals error (assert-github-config " repo" "/x"))
  (signals error (assert-github-config "repo" "webhook"))
  (signals error (assert-github-config "repo" "/"))
  (signals error (assert-github-config "repo" "/webhook/"))
  (signals error (assert-github-config "repo" "/webhook?x=1"))
  (signals error (assert-github-config "repo" "/webhook#frag")))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'webhook-github-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness webhook-github Common Lisp port~%"
            passed)
    (unless passed
      (error "The webhook-github test suite failed."))
    passed))
