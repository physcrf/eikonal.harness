;;;; suite.lisp --- the launcher's argument parsing

(in-package #:eikonal.harness.apps.cli/tests)

(def-suite cli-suite :description "The dsh launcher's argument parsing.")

(in-suite cli-suite)

(defun usage-message (argv &key manage-desktop-profile)
  (handler-case (progn (parse-dsh-args argv "1.0.0" :manage-desktop-profile manage-desktop-profile) nil)
    (cli-usage-error (condition) (cli-usage-error-message condition))))

(test a-bare-name-abbreviates-the-profile-flag
  (let ((invocation (parse-dsh-args (list "web") "1.0.0")))
    (is (eq :profile (eikonal.harness.invocation-mode invocation)))
    (is (equal "web" (eikonal.harness.invocation-profile invocation))))
  ;; Tokens after the name go to the app, including its own -h.
  (let ((invocation (parse-dsh-args (list "tui" "--resume" "abc") "1.0.0")))
    (is (equal '("--resume" "abc") (eikonal.harness.invocation-args invocation))))
  (let ((invocation (parse-dsh-args (list "web" "-h") "1.0.0")))
    (is (equal '("-h") (eikonal.harness.invocation-args invocation)))))

(test launcher-flags-come-before-the-app-arguments
  (let ((invocation (parse-dsh-args (list "--profile" "tui" "--patch" "a.yml"
                                          "--patch" "b.yml" "--resume" "x")
                                    "1.0.0")))
    (is (equal "tui" (eikonal.harness.invocation-profile invocation)))
    (is (equal '("a.yml" "b.yml") (eikonal.harness.invocation-patches invocation)))
    (is (equal '("--resume" "x") (eikonal.harness.invocation-args invocation)))))

(test help-and-version-are-modes
  (is (eq :help (eikonal.harness.invocation-mode (parse-dsh-args (list "--help") "1.0.0"))))
  (is (eq :help (eikonal.harness.invocation-mode (parse-dsh-args (list "-h") "1.0.0"))))
  (let ((invocation (parse-dsh-args (list "--version") "2.3.4")))
    (is (eq :version (eikonal.harness.invocation-mode invocation)))
    (is (equal "2.3.4" (getf invocation :version)))))

(test a-profile-is-required-and-selected-once
  (is (equal "error: --profile <name> is required" (usage-message (list))))
  (is (equal "error: select a profile only once"
             (usage-message (list "--profile" "a" "--profile" "b"))))
  (is (equal "error: --profile needs a name" (usage-message (list "--profile" "")))))

(test desktop-is-reserved-for-the-electron-app
  (is (equal "error: profile \"desktop\" is managed exclusively by the Electron application"
             (usage-message (list "Desktop"))))
  ;; The carrier that manages it may pass.
  (is (eq :profile (eikonal.harness.invocation-mode
                    (parse-dsh-args (list "desktop") "1.0.0" :manage-desktop-profile t))))
  ;; The plugin forwarder refuses it too, except for that carrier.
  (is (equal "error: profile \"desktop\" is managed exclusively by the Electron application"
             (usage-message (list "plugin" "--profile" "desktop" "add" "x"))))
  (is (eq :plugin (eikonal.harness.invocation-mode
                   (parse-dsh-args (list "plugin" "--profile" "desktop" "add" "x")
                                   "1.0.0" :manage-desktop-profile t)))))

(test a-patch-needs-a-path
  (is (equal "error: --patch needs a path"
             (usage-message (list "--profile" "a" "--patch" ""))))
  (is (equal "error: --from-default-profile needs a name"
             (usage-message (list "--profile" "a" "--from-default-profile" "")))))

(test the-dumps-are-mutually-exclusive-and-boot-free
  (is (equal "error: --dump-config, --dump-default-config, and --dump-config-schema are mutually exclusive"
             (usage-message (list "--profile" "a" "--dump-config" "--dump-config-schema"))))
  ;; A dump takes no app arguments.
  (is (equal "error: config dumps take no app arguments, got \"--resume\" \"x\""
             (usage-message (list "--profile" "a" "--dump-config" "--resume" "x"))))
  ;; The default-only dump prints bundle layers only.
  (is (equal "error: --dump-default-config prints the bundle layers and takes no --patch"
             (usage-message (list "--profile" "a" "--dump-default-config" "--patch" "p.yml"))))
  (let ((invocation (parse-dsh-args (list "--profile" "a" "--dump-config-schema") "1.0.0")))
    (is (eq :dump-config-schema (eikonal.harness.invocation-mode invocation))))
  (let ((invocation (parse-dsh-args (list "--profile" "a" "--dump-default-config") "1.0.0")))
    (is (eq :dump-config (eikonal.harness.invocation-mode invocation)))
    (is (eikonal.harness.invocation-default-only invocation))))

(test the-plugin-forwarder-forwards-verbatim
  (let ((invocation (parse-dsh-args (list "plugin" "--profile" "tui" "add" "some-pkg")
                                    "1.0.0")))
    (is (eq :plugin (eikonal.harness.invocation-mode invocation)))
    (is (equal "tui" (eikonal.harness.invocation-profile invocation)))
    (is (equal '("add" "some-pkg") (eikonal.harness.invocation-args invocation))))
  ;; Its own flags are pnpm's once forwarding starts.
  (let ((invocation (parse-dsh-args (list "plugin" "--profile" "tui" "why" "--json" "pkg")
                                    "1.0.0")))
    (is (equal '("why" "--json" "pkg") (eikonal.harness.invocation-args invocation))))
  ;; A profile is required, and so is something to forward.
  (is (equal "error: --profile <name> is required for plugin"
             (usage-message (list "plugin" "add" "x"))))
  (is (equal "error: plugin needs pnpm arguments to forward (e.g. add <package>)"
             (usage-message (list "plugin" "--profile" "tui")))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'cli-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness dsh launcher Common Lisp port~%"
            passed)
    (unless passed
      (error "The dsh launcher test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; The schema dump
;;;

(defun schema-document ()
  (eikonal.harness.boot.app-boot:config-schema-document
   "web"
   (list (list :path (vector "a") :id "a" :name "tool-bash"
               :native (schemastery:schema-object (list :x (schemastery:schema-string)))))
   '()))

(test the-schema-dump-is-one-json-document-with-a-newline
  (let ((text (render-config-schema-dump (schema-document))))
    (is (char= #\Newline (char text (1- (length text)))))
    ;; The text parses back as a JSON object with the document's own members.
    (let ((parsed (eikonal.harness.util.json:json-parse text)))
      (is (stringp (eikonal.harness.util.json:json-object-field parsed "$schema")))
      (is (equal "array" (eikonal.harness.util.json:json-object-field parsed "type")))
      (is (eikonal.harness.util.json:json-object-field parsed "$defs")))))

(test a-broken-schema-document-is-not-printed
  (let ((document (list :$schema "https://json-schema.org/draft/2020-12/schema"
                        :type "array"
                        :items (list :$ref "#/$defs/missing")
                        :$defs (list "other" (list :type "object")))))
    (let ((caught nil))
      (handler-case (render-config-schema-dump document)
        (error () (setf caught t)))
      (is (not (null caught))))))
