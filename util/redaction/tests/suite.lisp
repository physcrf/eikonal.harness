;;;; suite.lisp --- the redaction utility's tests

(in-package #:eikonal.harness.util.redaction/tests)

(def-suite redaction-suite
  :description "Credential redaction for persisted text and JSON.")

(in-suite redaction-suite)

(defun contains-p (fragment text)
  "Whether TEXT contains FRAGMENT."
  (not (null (search fragment text))))

(test redacts-bearer-tokens
  (let ((result (redact-text "Authorization: Bearer abcdefghijklmnop"
                             :secrets nil)))
    (is (contains-p (format nil "Bearer ~a" +redacted-text+) result))
    (is (not (contains-p "abcdefghijklmnop" result)))))

(test redacts-sk-prefixed-keys
  (let ((result (redact-text "key sk-live-0123456789abcdef and tail"
                             :secrets nil)))
    (is (contains-p (format nil "key ~a and tail" +redacted-text+) result))
    (is (not (contains-p "sk-live-0123456789abcdef" result)))))

(test redacts-other-provider-key-shapes
  (dolist (secret '("AKIAABCDEFGHIJKLMNOP"
                    "ghp_0123456789abcdefghijklmnop"
                    "xoxb-0123456789-abcdefghij"
                    "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signature123"))
    (let ((result (redact-text (format nil "found ~a here" secret) :secrets nil)))
      (is (not (contains-p secret result)) "~a leaked" secret))))

(test leaves-ordinary-text-alone
  (let ((text "normal result: 42; ship the report; tokens: 100000"))
    (is (equal text (redact-text text :secrets nil)))))

(test redacts-the-values-of-secret-looking-environment-variables
  (let ((environment (list "DEEPSEEK_API_KEY=sd16-deepseek-value-9911"
                           "SOME_SERVICE_TOKEN=sd16-token-value-9911"
                           "PATH=/usr/bin:/bin"
                           "SHORT_TOKEN=x")))
    (is (equal (list "sd16-deepseek-value-9911" "sd16-token-value-9911")
               (secret-environment-values environment)))
    (is (secret-environment-variable-p "SOME_SERVICE_TOKEN"))
    (is (secret-environment-variable-p "DEEPSEEK_API_KEY"))
    (is (not (secret-environment-variable-p "PATH")))
    (let ((result (redact-text
                   "token sd16-token-value-9911 and path /usr/bin:/bin"
                   :secrets (secret-environment-values environment))))
      (is (not (contains-p "sd16-token-value-9911" result)))
      (is (contains-p "/usr/bin:/bin" result)))))

(test a-secret-value-that-occurs-inside-a-longer-value-is-removed
  (let* ((short "sd16-short-secret")
         (long (concatenate 'string short "-longer")))
    (is (equal (concatenate 'string +redacted-text+ "-longer")
               (redact-text long :secrets (list short long))))))

(test redaction-is-idempotent
  (let* ((text "Authorization: Bearer abcdefghijklmnop sk-live-0123456789abcdef")
         (once (redact-text text :secrets nil)))
    (is (equal once (redact-text once :secrets nil)))))

(test redacts-json-strings-without-mutating-the-value
  (let* ((value (list :type :tool/result
                      :arguments "curl -H 'Authorization: Bearer abcdefghijklmnop'"
                      :content (vector (list :type :text
                                             :text "normal text sk-live-0123456789abcdef"))))
         (original-text (getf value :arguments))
         (result (redact-json-value value :secrets nil)))
    (is (equal original-text (getf value :arguments)))
    (is (contains-p "normal text" (getf (aref (getf result :content) 0) :text)))
    (is (not (contains-p "sk-live-0123456789abcdef"
                         (getf (aref (getf result :content) 0) :text))))
    (is (not (contains-p "abcdefghijklmnop" (getf result :arguments))))))

(test redacts-secret-named-members-but-keeps-skipped-identity-members
  (let* ((value (list :id "sk-live-0123456789abcdef"
                      :api-key "plain-short-value"
                      :password "hunter2"
                      :usage (list :total-tokens 15)))
         (result (redact-json-value value
                                    :secrets nil
                                    :skip-keys '(:id))))
    (is (equal "sk-live-0123456789abcdef" (getf result :id)))
    (is (equal +redacted-text+ (getf result :api-key)))
    (is (equal +redacted-text+ (getf result :password)))
    (is (equal 15 (getf (getf result :usage) :total-tokens)))))

(test a-bound-override-replaces-the-environment-scan
  (let ((*redaction-secret-values* (list "sd16-bound-secret-9911")))
    (is (equal +redacted-text+
               (redact-text "sd16-bound-secret-9911")))
    (is (equal +redacted-text+
               (getf (redact-json-value (list :text "sd16-bound-secret-9911"))
                     :text)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests redaction-suite "Harness credential redaction utility")
