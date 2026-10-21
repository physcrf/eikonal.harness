;;;; suite.lisp --- the credential decision

(in-package #:eikonal.harness.llm.llm-deepseek-api-key/tests)

(def-suite api-key-suite :description "The DeepSeek API-key provider route.")

(in-suite api-key-suite)

(defun connection (&key (api-key-env "DEEPSEEK_API_KEY"))
  (list :protocol :messages :api-key-env api-key-env
        :base-url "https://api.deepseek.com"))

(defun code-of (thunk)
  "The LLM error code THUNK raises, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (llm-error (condition) (harness.error.code condition))))

(test the-configuration-defaults-to-the-documented-variable
  (is (equal "DEEPSEEK_API_KEY"
             (getf (plain-options '()) :api-key-env)))
  (is (equal "MY_KEY" (getf (plain-options (list :api-key-env "MY_KEY")) :api-key-env)))
  ;; The rest of the configuration is carried through untouched.
  (is (equal :messages (getf (plain-options (list :protocol :messages)) :protocol))))

(test the-credentials-service-wins-over-the-environment
  (let ((connection (connection)))
    (is (equal "from-service"
               (resolve-api-key connection
                                :credentials (lambda (ref)
                                               (declare (ignore ref))
                                               "from-service")
                                :environment (lambda (ref)
                                               (declare (ignore ref))
                                               "from-environment"))))))

(test the-launching-environment-is-the-fallback
  (is (equal "from-environment"
             (resolve-api-key (connection)
                              :credentials nil
                              :environment (lambda (ref)
                                             (is (equal "DEEPSEEK_API_KEY" ref))
                                             "from-environment"))))
  ;; An empty ambient value is not a key.
  (is (equal "MISSING_CREDENTIAL"
             (code-of (lambda ()
                        (resolve-api-key (connection)
                                         :credentials nil
                                         :environment (lambda (ref)
                                                        (declare (ignore ref))
                                                        "")))))))

(test a-missing-key-names-the-reference
  (let* ((caught (handler-case (progn (resolve-api-key (connection :api-key-env "TEAM_KEY")) nil)
                   (llm-error (condition) condition)))
         (message (harness.error.message caught)))
    (is (equal "MISSING_CREDENTIAL" (harness.error.code caught)))
    (is (search "deepseek-official" message))
    (is (search "TEAM_KEY" message))))

(test the-route-answers-one-header
  (is (equal '(("x-api-key" . "k"))
             (authentication-headers (connection)
                                     :environment (lambda (ref)
                                                    (declare (ignore ref))
                                                    "k")))))

(test the-provider-descriptor-names-its-settings-namespace
  (let ((registration (provider-registration)))
    (is (equal "deepseek-official" (getf registration :provider)))
    (is (equal "DeepSeek" (getf registration :display-name)))
    (is (equal "llm-deepseek-api-key" (getf registration :settings-ns)))
    (is (vectorp (getf registration :settings-path)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'api-key-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness DeepSeek API-key Common Lisp port~%"
            passed)
    (unless passed
      (error "The DeepSeek API-key test suite failed."))
    passed))
