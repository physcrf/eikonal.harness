;;;; suite.lisp --- the anonymous provider protocols

(in-package #:eikonal.harness.experimental.translator/tests)

(def-suite translator-suite :description "The translator's anonymous provider protocols.")

(in-suite translator-suite)

(defparameter +config+
  (list :google-endpoint "https://translate.example.com/translate_a/single?client=x&q=stale"
        :bing-endpoint "https://bing.example.com/ttranslatev3?from=stale"))

(test the-recipe-identifies-the-protocol-and-the-endpoint
  (let* ((google (anonymous-recipe "google" +config+))
         (bing (anonymous-recipe "bing" +config+)))
    (is (search "google-form-v1" google))
    (is (search "bing-edge-v1" bing))
    ;; The same endpoint answers the same fingerprint across calls…
    (is (equal google (anonymous-recipe "google" +config+)))
    ;; …and the query is not part of it.
    (is (equal google
               (anonymous-recipe "google" (list :google-endpoint "https://translate.example.com/translate_a/single"))))
    ;; The two protocols differ even on the same endpoint.
    (is (not (equal google bing)))))

(test chinese-tags-normalize-per-provider
  (dolist (tag '("zh" "zh-CN" "zh-sg" "zh-Hans"))
    (is (equal "zh-CN" (normalized-language tag "google")))
    (is (equal "zh-Hans" (normalized-language tag "bing"))))
  (dolist (tag '("zh-tw" "zh-HK" "zh-mo" "zh-Hant"))
    (is (equal "zh-TW" (normalized-language tag "google")))
    (is (equal "zh-Hant" (normalized-language tag "bing"))))
  ;; Anything else passes through unchanged, including its case.
  (is (equal "en" (normalized-language "en" "google")))
  (is (equal "FR" (normalized-language "FR" "bing")))
  (is (equal "auto" (normalized-language "auto" "google"))))

(test google-requests-post-a-form
  (let ((request (request-for (list :provider "google" :text "hello world"
                                    :source-language "auto" :target-language "zh")
                              +config+)))
    (is (equal "POST" (getf request :method)))
    (is (equal "application/x-www-form-urlencoded" (getf request :content-type)))
    (is (search "client=gtx" (getf request :url)))
    (is (search "tl=zh-CN" (getf request :url)))
    (is (search "q=hello%20world" (getf request :url)))
    (is (search "q=hello%20world" (getf request :body)))
    ;; The endpoint's own stale query members are gone.
    (is (null (search "client=x" (getf request :url))))
    (is (null (search "q=stale" (getf request :url))))))

(test bing-requests-post-json-and-omit-auto-from
  (let ((request (request-for (list :provider "bing" :text "hello"
                                    :source-language "auto" :target-language "zh-tw")
                              +config+)))
    (is (equal "POST" (getf request :method)))
    (is (equal "application/json" (getf request :content-type)))
    (is (equal "[\"hello\"]" (getf request :body)))
    (is (search "to=zh-Hant" (getf request :url)))
    (is (search "isEnterpriseClient=false" (getf request :url)))
    ;; `auto` means the key is absent rather than stated.
    (is (null (search "from=" (getf request :url)))))
  (let ((request (request-for (list :provider "bing" :text "hi"
                                    :source-language "en" :target-language "en")
                              +config+)))
    (is (search "from=en" (getf request :url)))))

(test google-responses-join-their-segments
  (let ((payload (json-parse "[[[\"Hello \",\"en\"],[\"world\",\"en\"]],null,\"en\"]")))
    (is (equal "Hello world" (translation-of payload "google"))))
  (dolist (bad '("null" "[]" "[[]]" "[[1]]" "[[[\"ok\"],3]]"))
    (handler-case
        (progn (translation-of (json-parse bad) "google") (is nil "expected a refusal"))
      (translation-error (condition)
        (is (equal "TRANSLATION_INVALID_RESPONSE" (translation-error-code condition)))))))

(test bing-responses-carry-their-first-translation
  (let ((payload (json-parse "[{\"translations\":[{\"text\":\"你好\",\"to\":\"zh-Hans\"}]}]")))
    (is (equal "你好" (translation-of payload "bing"))))
  (dolist (bad '("null" "[{}]" "[{\"translations\":[]}]" "[{\"translations\":[{\"text\":3}]}]"))
    (handler-case
        (progn (translation-of (json-parse bad) "bing") (is nil "expected a refusal"))
      (translation-error (condition)
        (is (equal "TRANSLATION_INVALID_RESPONSE" (translation-error-code condition)))))))

(test stored-requests-are-validated
  (let ((record (list "provider" "google" "text" "hi" "sourceLanguage" "auto"
                      "targetLanguage" "en" "recipe" "recipe-1")))
    (is (eq record (translation-request-data record)))
    (is (equal (append record (list "metadata" (list "k" "v")))
               (translation-request-data
                (append record (list "metadata" (list "k" "v")))))))
  (dolist (bad '((list "provider" "google" "text" "hi" "sourceLanguage" "auto" "targetLanguage" "en")
                 (list "provider" "google" "text" 3 "sourceLanguage" "auto" "targetLanguage" "en" "recipe" "r")
                 (list "provider" "google" "text" "hi" "sourceLanguage" "auto" "targetLanguage" "en"
                       "recipe" "r" "metadata" "not an object")))
    (handler-case
        (progn (translation-request-data bad) (is nil "expected a refusal"))
      (translation-error (condition)
        (is (equal "TRANSLATION_STORAGE_ERROR" (translation-error-code condition)))))))

(test the-identity-key-is-the-five-member-vector
  (let ((key (translation-identity-key (list :provider "google" :text "hi"
                                             :source-language "auto" :target-language "en"
                                             :recipe "r1"))))
    (is (equal "[\"google\",\"hi\",\"auto\",\"en\",\"r1\"]" key))
    ;; Order is part of the identity.
    (is (not (equal key (translation-identity-key (list :provider "google" :text "hi"
                                                        :source-language "en" :target-language "auto"
                                                        :recipe "r1")))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'translator-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness translator Common Lisp port~%"
            passed)
    (unless passed
      (error "The translator test suite failed."))
    passed))
