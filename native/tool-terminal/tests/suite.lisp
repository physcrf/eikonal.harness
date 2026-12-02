;;;; suite.lisp --- the terminal renderers

(in-package #:eikonal.harness.native.tool-terminal/tests)

(def-suite tool-terminal-suite :description "The tool-terminal renderers.")

(in-suite tool-terminal-suite)

(test byte-length-counts-utf-8-octets
  (is (= 0 (byte-length "")))
  (is (= 3 (byte-length "abc")))
  ;; "中" is three octets in UTF-8.
  (is (= 3 (byte-length "中")))
  (is (= 6 (byte-length "中文"))))

(test retention-never-splits-a-character
  (let ((text "中文中文"))
    ;; Four octets keeps one character ("中" is 3 bytes).
    (is (equal "中" (retain-text text 4 :head)))
    (is (equal "文" (retain-text text 4 :tail)))
    (is (equal "中文中文" (retain-text text 100 :head))))
  (is (equal "abc" (retain-text "abcdef" 3 :head)))
  (is (equal "def" (retain-text "abcdef" 3 :tail))))

(test bound-terminal-text-adds-the-marker-only-when-cut
  (is (equal "short" (bound-terminal-text "short" 100)))
  (let ((bounded (bound-terminal-text (make-string 100 :initial-element #\x) 30)))
    ;; The marker is kept whole and the rest is a head cut.
    (is (search "[output truncated]" bounded))
    (is (<= (byte-length bounded) 30)))
  ;; A budget smaller than the marker keeps the marker's tail, as upstream does.
  (let ((bounded (bound-terminal-text "abcdefghijklmnopqrstuvwxyz" 10)))
    (is (<= (byte-length bounded) 10))
    (is (equal "truncated]" bounded))))

(test render-spawn-names-the-session-and-bounds-the-motd
  (let ((text (render-spawn (list :session-id "t-1" :type "bash" :motd "welcome")
                            65536)))
    (is (equal (format nil "started terminal session t-1 [type: bash]~%welcome") text)))
  (let ((text (render-spawn (list :session-id "t-1" :name "build" :type "bash" :motd "")
                            65536)))
    (is (search "t-1 (build)" text))
    (is (search "(no startup output)" text)))
  ;; A tiny budget keeps the marker and cuts the MOTD.
  (let ((text (render-spawn (list :session-id "t-1" :type "bash"
                                  :motd (make-string 200 :initial-element #\x))
                            120)))
    (is (<= (byte-length text) 120))
    (is (search "started terminal session" text))))

(test render-send-reports-wait-reason-and-session-status
  (let ((text (render-send (list :viewport "hello"
                                 :session-status (list :kind :running)
                                 :wait-reason "output" :truncated nil)
                           65536)))
    (is (search "hello" text))
    (is (search (format nil "[wait: output]") text))
    (is (search "[session: running]" text)))
  (let ((text (render-send (list :viewport ""
                                 :session-status (list :kind :exited :exit-code 3)
                                 :wait-reason "exit" :truncated t)
                           65536)))
    (is (search "(no new output)" text))
    (is (search "exited code=3 signal=null" text))
    ;; An upstream truncation appends its own marker.
    (is (search "[output truncated]" text))))

(test render-send-read-separates-its-marker
  (is (equal "abc" (render-send-read (list :delta "abc" :truncated nil))))
  (is (equal (format nil "abc~%[output truncated]")
             (render-send-read (list :delta (format nil "abc~%") :truncated t))))
  ;; A delta that already ends in a newline needs no separator.
  (is (equal (format nil "abc~%[output truncated]")
             (render-send-read (list :delta (format nil "abc~%") :truncated t))))
  (is (equal "[output truncated]"
             (render-send-read (list :delta "" :truncated t)))))

(test render-read-shows-pagination
  (let ((text (render-read (list :text "page"
                                 :total-lines 100 :line-begin 10 :line-end 20
                                 :truncated nil)
                           65536)))
    (is (search "page" text))
    (is (search "[lines: 10-20 of 100]" text)))
  (is (search "(no retained output)"
              (render-read (list :text "" :total-lines 0 :line-begin 0 :line-end 0
                                 :truncated nil)
                           65536))))

(test render-list-renders-one-line-per-session
  (is (equal "(no terminal sessions)" (render-list '() 65536)))
  (let ((text (render-list (vector (list :session-id "t-1" :name "build" :type "bash"
                                         :status (list :kind :running) :pid 42)
                                   (list :session-id "t-2" :type "zsh"
                                         :status (list :kind :exited :signal "SIGTERM")))
                           65536)))
    (is (search "t-1 (build) [bash] running pid=42" text))
    (is (search "t-2 [zsh] exited code=null signal=SIGTERM" text))
    (is (= 2 (length (uiop:split-string text :separator (string #\Newline)))))))


;;; ---------------------------------------------------------------------------
;;; The tools
;;; ---------------------------------------------------------------------------

(test the-config-is-validated
  (let ((config (resolve-terminal-tools-config '())))
    (is (eq t (terminal-tools-config-enable-run-in-background config)))
    (is (= +default-max-result-bytes+ (terminal-tools-config-max-result-bytes config))))
  (let ((config (resolve-terminal-tools-config (list :enable-run-in-background nil
                                                     :max-result-bytes 1024))))
    (is (null (terminal-tools-config-enable-run-in-background config)))
    (is (= 1024 (terminal-tools-config-max-result-bytes config))))
  ;; The minimum is 64 bytes.
  (signals error (resolve-terminal-tools-config (list :max-result-bytes 63)))
  (signals error (resolve-terminal-tools-config (list :max-result-bytes "1024")))
  (signals error (resolve-terminal-tools-config (list :max-result-bytes 1.5))))

(test the-six-tool-builders-name-their-tools
  (let* ((ctx (cordis:make-context))
         (config (resolve-terminal-tools-config '()))
         (seams (list :context ctx))
         (definitions (mapcar (lambda (builder) (funcall builder seams config))
                              (terminal-tool-builders))))
    (is (equal '("terminal_open" "terminal_send" "terminal_read"
                 "terminal_signal" "terminal_close" "terminal_list")
               (mapcar (lambda (definition)
                         (eikonal.harness.util.json:json-object-field definition "name"))
                       definitions)))
    (dolist (definition definitions)
      (is (stringp (eikonal.harness.util.json:json-object-field definition "description")))
      (is (eikonal.harness.util.json:json-object-field definition "output")))))

(test the-background-description-follows-the-configuration
  (let* ((ctx (cordis:make-context))
         (seams (list :context ctx))
         (on (funcall #'%terminal-send-tool seams (resolve-terminal-tools-config '())))
         (off (funcall #'%terminal-send-tool
                       seams (resolve-terminal-tools-config (list :enable-run-in-background nil)))))
    (is (search "Background mode returns a job id"
                (eikonal.harness.util.json:json-object-field on "description")))
    (is (null (search "Background mode returns a job id"
                      (eikonal.harness.util.json:json-object-field off "description"))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(test the-native-service-registers-the-six-tools-and-the-guidance
  ;; The service is mounted through the compat adapter, as a composition row
  ;; mounts it; the tools and prompt registries are the instances the fixture
  ;; resolves with the toolkit and passes as constructor arguments.
  (let* ((ctx (cordis:make-context))
         (prompts (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx))
         (tools (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime
                 ctx :system-prompt prompts))
         (service (make-tool-terminal-service
                   :context ctx :terminals nil :tools tools
                   :system-prompt prompts :configuration '())))
    (cordis:context-plugin
     ctx 'eikonal.harness.native.compat:native-context-plugin
     (list :services (list service) :provide nil))
    (flet ((names ()
             (map 'list (lambda (schema) (getf schema :name))
                  (eikonal.harness.native.tools:tool-runtime-schemas tools))))
      (dolist (name '("terminal_open" "terminal_send" "terminal_read"
                      "terminal_signal" "terminal_close" "terminal_list"))
        (is (member name (names) :test #'equal))))
    ;; Six tool registrations and one prompt section.
    (is (= 7 (length (tool-terminal-service-disposers service))))
    (deactivate service)
    (is (null (tool-terminal-service-disposers service)))
    (is (notany (lambda (name) (member name (map 'list (lambda (schema) (getf schema :name))
                                                 (eikonal.harness.native.tools:tool-runtime-schemas tools))
                                    :test #'equal))
                '("terminal_open" "terminal_send")))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests tool-terminal-suite "Harness tool-terminal Common Lisp port")
