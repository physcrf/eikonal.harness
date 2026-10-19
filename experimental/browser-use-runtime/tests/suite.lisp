;;;; suite.lisp --- the browser provider's configuration

(in-package #:eikonal.harness.experimental.browser-use-runtime/tests)

(def-suite browser-config-suite :description "The MCP browser provider's configuration.")

(in-suite browser-config-suite)

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

(test a-launch-selection-defaults-to-headless
  (is (equal '(:mode :launch :headless t)
             (resolve-browser-mcp-config (list :mode :launch))))
  ;; An explicit headless false is kept; a stated true is kept too.
  (is (null (getf (resolve-browser-mcp-config (list :mode :launch :headless nil)) :headless)))
  (is (getf (resolve-browser-mcp-config (list :mode :launch :headless t)) :headless))
  ;; The executable and the timeout travel with the selection.
  (let ((resolved (resolve-browser-mcp-config (list :mode :launch
                                                    :executable-path "/usr/bin/chromium"
                                                    :tool-call-timeout-ms 5000))))
    (is (equal "/usr/bin/chromium" (getf resolved :executable-path)))
    (is (= 5000 (getf resolved :tool-call-timeout-ms))))
  ;; A blank executable path is refused.
  (is (refused-p (lambda () (resolve-browser-mcp-config
                             (list :mode :launch :executable-path "   "))))))

(test an-attach-selection-needs-a-debugging-endpoint
  (is (equal "wss://browser.example/devtools"
             (getf (resolve-browser-mcp-config (list :mode :attach
                                                     :endpoint "wss://browser.example/devtools"))
                   :endpoint)))
  (is (equal "http://127.0.0.1:9222"
             (getf (resolve-browser-mcp-config (list :mode :attach
                                                     :endpoint "http://127.0.0.1:9222"))
                   :endpoint)))
  ;; A missing endpoint, a wrong scheme, and whitespace are refused with their own text.
  (is (refused-p (lambda () (resolve-browser-mcp-config (list :mode :attach)))))
  (dolist (endpoint '("ftp://browser.example" "browser.example" "file:///tmp/x"))
    (is (refused-p (lambda () (validate-browser-endpoint endpoint)))))
  (is (equal +browser-endpoint-whitespace-message+
             (handler-case (progn (validate-browser-endpoint "http://host/path with space") nil)
               (error (condition) (princ-to-string condition))))))

(test the-mode-and-timeout-are-judged-before-anything-else
  (is (refused-p (lambda () (resolve-browser-mcp-config (list :mode :connect)))))
  (is (refused-p (lambda () (resolve-browser-mcp-config (list :mode :launch
                                                              :tool-call-timeout-ms 0)))))
  (is (refused-p (lambda () (resolve-browser-mcp-config (list :mode :launch
                                                              :tool-call-timeout-ms -5))))))

(test a-blocked-attachment-yields-no-browser-tools
  (is (browser-tools-available-p :ready))
  (is (not (browser-tools-available-p :blocked))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'browser-config-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness browser provider Common Lisp port~%"
            passed)
    (unless passed
      (error "The browser provider test suite failed."))
    passed))
