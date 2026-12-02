;;;; options.lisp --- the image's command line and configuration file

(in-package #:eikonal.harness.boot.delivery/tests)

(in-suite delivery-suite)

(defun write-config-text (text)
  "Write TEXT to a fresh configuration file and answer its path."
  (let ((path (format nil "~a/config.lisp"
                      (make-scratch-dir "dsh-delivery-config"))))
    (with-open-file (out path :direction :output :if-exists :supersede
                              :if-does-not-exist :create :external-format :utf-8)
      (write-string text out))
    path))

(test parse-options-reads-the-documented-flags
  (let ((options (parse-options
                  '("--config" "/tmp/image-config.lisp"
                    "--workspace" "/work"
                    "--home" "/home"
                    "--permission-mode" "read-only"
                    "--provider" "deepseek-official"
                    "--model" "deepseek-flash"
                    "--api-key-env" "OTHER_KEY"
                    "--base-url" "http://127.0.0.1:9"
                    "--extra-root" "/one"
                    "--extra-root" "/two"
                    "--print-config"
                    "--debug"
                    "--once"
                    "--slynk-port" "4100"))))
    (is (equal "/tmp/image-config.lisp" (getf options :config)))
    (is (equal "/work" (getf options :workspace)))
    (is (equal "/home" (getf options :home)))
    (is (equal "read-only" (getf options :permission-mode)))
    (is (equal "deepseek-official" (getf options :provider)))
    (is (equal "deepseek-flash" (getf options :model)))
    (is (equal "OTHER_KEY" (getf options :api-key-env)))
    (is (equal "http://127.0.0.1:9" (getf options :base-url)))
    (is (equal '("/one" "/two") (getf options :extra-roots)))
    (is (eq t (getf options :print-config)))
    (is (eq t (getf options :debug)))
    (is (eq t (getf options :once)))
    (is (= 4100 (getf options :slynk-port)))))

(test parse-options-defaults-the-slynk-flag-to-4005
  (is (= 4005 (getf (parse-options '("--slynk")) :slynk-port)))
  (is (= 4200 (getf (parse-options '("--slynk" "--slynk-port" "4200"))
                    :slynk-port))))

(test parse-options-refuses-an-unknown-flag
  (signals error (parse-options '("--workspce" "/work"))))

(test parse-options-refuses-a-missing-value
  (signals error (parse-options '("--workspace")))
  (signals error (parse-options '("--slynk-port" "70000"))))

(test parse-options-refuses-conflicting-policies
  (signals error (parse-options '("--debug" "--prod")))
  (signals error (parse-options '("--hold" "--once"))))

(test help-and-version-answer-without-a-configuration
  (let ((help (with-output-to-string (out)
                (let ((*standard-output* out))
                  (is (= 0 (main (list "--help"))))))))
    (is (search "--config PATH" help))
    (is (search "--help" help)))
  (let ((version (with-output-to-string (out)
                   (let ((*standard-output* out))
                     (is (= 0 (main (list "--version"))))))))
    (is (search "eikonal-harness" version))))

(test configuration-file-is-read-as-data
  (let ((path (write-config-text
               "(:workspace \"/tmp/ws\"
                 :home \"/tmp/home\"
                 :permission-mode \"read-only\"
                 :extra-roots (\"/tmp/one\" \"/tmp/two\"))")))
    (let ((config (read-config-file path)))
      (is (equal "/tmp/ws" (getf config :workspace)))
      (is (equal "/tmp/home" (getf config :home)))
      (is (equal "read-only" (getf config :permission-mode)))
      (is (equal '("/tmp/one" "/tmp/two") (getf config :extra-roots))))))

(test a-configuration-file-is-never-evaluated
  (let ((path (write-config-text "(:workspace #.(error \"must not run\"))")))
    (signals error (read-config-file path))))

(test a-configuration-file-refuses-a-typo-and-a-second-form
  (let ((typo (write-config-text "(:workspce \"/tmp/ws\")"))
        (two (write-config-text "(:workspace \"/tmp/a\") (:workspace \"/tmp/b\")")))
    (signals error (read-config-file typo))
    (signals error (read-config-file two))))

(test the-command-line-overrides-the-configuration-file
  (let* ((path (write-config-text "(:workspace \"/from-file\" :home \"/home\")"))
         (options (parse-options (list "--config" path "--workspace" "/from-cli")))
         (config (config-options options)))
    (is (equal "/from-cli" (getf config :workspace)))
    (is (equal "/home" (getf config :home))))
  (let* ((path (write-config-text "(:workspace \"/from-file\" :home \"/home\")"))
         (config (config-options (parse-options (list "--config" path)))))
    (is (equal "/from-file" (getf config :workspace)))))

(test a-missing-configuration-file-is-refused
  (signals error
    (config-options (parse-options '("--config" "/nonexistent/image-config.lisp")))))

(test usage-and-configuration-errors-exit-2
  (let ((messages (make-string-output-stream)))
    (let ((*error-output* messages))
      (is (= 2 (main (list "--not-an-option"))))
      (is (= 2 (main (list "--config" "/nonexistent/image-config.lisp"))))
      (is (search "configuration error" (get-output-stream-string messages))))))
