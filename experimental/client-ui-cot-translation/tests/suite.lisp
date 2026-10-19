;;;; suite.lisp --- the reasoning-translation preferences

(in-package #:eikonal.harness.experimental.client-ui-cot-translation/tests)

(def-suite cot-translation-suite :description "The reasoning-translation preferences.")

(in-suite cot-translation-suite)

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

(test the-preference-grammars
  (dolist (provider '("bing" "google" "deepseek-account" "deepseek-official"))
    (is (provider-preference-p provider)))
  (is (not (provider-preference-p "deepl")))
  (is (not (provider-preference-p nil)))
  (dolist (language '("auto" "en" "zh" "pt-BR" "zh-Hant-TW"))
    (is (language-preference-p language)))
  ;; `auto-en' is valid: the second alternative is any 2-8 letter code plus subtags.
  (is (language-preference-p "auto-en"))
  (dolist (language '("" "e" "en_US" "123"))
    (is (not (language-preference-p language)))))

(test the-configuration-defaults-to-bing-and-auto
  (is (equal '(:provider "bing" :target-language "auto")
             (resolve-cot-translation-config '())))
  (is (equal '(:provider "google" :target-language "zh-Hant")
             (resolve-cot-translation-config (list :provider "google"
                                                   :target-language "zh-Hant"))))
  ;; A value outside either grammar is refused before it is stored.
  (is (refused-p (lambda () (resolve-cot-translation-config (list :provider "deepl")))))
  (is (refused-p (lambda () (resolve-cot-translation-config (list :target-language "en_US"))))))

(test a-request-must-match-the-accepted-selection
  (let ((accepted (resolve-cot-translation-config (list :provider "bing"
                                                        :target-language "zh"))))
    ;; An omitted provider uses the accepted one.
    (let ((spec (resolve-selected-spec (list :text "hello" :target-language "zh") accepted)))
      (is (equal "bing" (getf spec :provider)))
      (is (equal "hello" (getf spec :text))))
    ;; Another provider is refused.
    (is (refused-p (lambda () (resolve-selected-spec (list :text "hello"
                                                            :provider "google"
                                                            :target-language "zh")
                                                     accepted))))
    ;; A different language is refused while the preference is explicit.
    (is (refused-p (lambda () (resolve-selected-spec (list :text "hello"
                                                            :target-language "en")
                                                     accepted))))
    ;; With `auto' the request's language passes through.
    (let* ((auto-accepted (resolve-cot-translation-config (list :provider "bing")))
           (spec (resolve-selected-spec (list :text "hello" :target-language "ja") auto-accepted)))
      (is (equal "ja" (getf spec :target-language))))))

(test a-failure-carries-no-source-or-answer
  (is (equal '(:code "cotTranslation/failed" :message "Translation failed")
             (translation-failure))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'cot-translation-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness COT translation Common Lisp port~%"
            passed)
    (unless passed
      (error "The COT translation test suite failed."))
    passed))
