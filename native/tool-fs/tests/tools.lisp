;;;; tools.lisp --- the four tools' consumer API
;;;;
;;;; Port of `tests/tools.spec.ts'.  Registration, validation, formatting, typed
;;;; errors, intent dispatch, presentation, and observation-driven authorization.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The original's in-memory `FakeFs' is the real local backend
;;;;     The original resolves every path to `/abs/<path>' and stubs `stat',
;;;;     `readText', and `streamText' in a map.  The port mounts the real local
;;;;     backend in a scratch directory and observes it through a recording
;;;;     subclass, so the display paths are the resolved absolute ones and the
;;;;     routing assertions read counters instead of spies.  The properties are
;;;;     the same; the port additionally proves the world the tool wrote.
;;;;   `Number.NaN' has no counterpart
;;;;     The registry's lossless-arguments case passes a non-JSON value (a
;;;;     function) where the original passes `NaN', and the config cases use a
;;;;     fractional or negative cap where the original passes `NaN'.
;;;;   `has no default export (namespace plugin export shape)' is not ported
;;;;     A Common Lisp DEFPLUGIN has no default export to collapse.
;;;;   The two scope-aware guidance blocks keep their own cases.

(in-package #:eikonal.harness.native.tool-fs/tests)

(in-suite fs-suite)

(defun display (root name)
  "The backend-resolved display path of NAME under ROOT."
  (concatenate 'string root "/" name))

;;; ---------------------------------------------------------------------------
;;; session cwd resolution
;;; ---------------------------------------------------------------------------

(test session-cwd-preserves-the-spelling-so-the-provider-resolves-traversal
  (let* ((cwd (strip-slashes (namestring (uiop:getcwd))))
         (through-parent (concatenate 'string cwd "/..")))
    (is (null (session-cwd '())))
    (is (equal cwd (session-cwd (list :agent (list :session (list :header (list :cwd cwd)))))))
    (is (equal through-parent
               (session-cwd (list :agent (list :session
                                               (list :header (list :cwd through-parent)))))))
    (let* ((root (make-scratch-dir))
           (physical (concatenate 'string root "/physical"))
           (link (concatenate 'string root "/link")))
      (sb-posix:mkdir physical #o700)
      (sb-posix:symlink physical link)
      (is (equal link (session-cwd (list :agent (list :session
                                                      (list :header (list :cwd link))))))))))

;;; ---------------------------------------------------------------------------
;;; registration
;;; ---------------------------------------------------------------------------

(test registers-read-write-and-edit
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (equal '("edit" "read" "write") (sort (copy-list (schema-names ctx)) #'string<)))))

(test omits-a-tool-whose-switch-is-off-and-its-guidance
  "A stated NIL switch removes the tool, its guidance, and its schema together."
  (let* ((bench (boot :config (list :read nil :edit nil)))
         (ctx (getf bench :ctx))
         (prompts (cordis:context-get ctx +system-prompt-service-name+))
         (prompt (render-prompt (system-prompt-assemble prompts ctx))))
    (is (equal '("write") (sort (copy-list (schema-names ctx)) #'string<)))
    (is (not (search "Use the read tool" prompt)))
    (is (not (search "Use the edit tool" prompt)))
    (is (search "Use the write tool" prompt))))

(test can-disable-every-tool
  "All four switches may be off; the plugin then registers nothing."
  (let* ((bench (boot :config (list :read nil :read-image nil :write nil :edit nil)))
         (ctx (getf bench :ctx)))
    (is (zerop (length (tool-runtime-schemas (registry-of ctx)))))))

(test declares-read-parallel-safe-while-write-and-edit-remain-exclusive
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (registry (registry-of ctx)))
    (is (same (list :kind :parallel)
              (tool-runtime-execution-mode
               registry (list :name "read" :arguments (list "file_path" "a.txt")
                              :signal (make-abort-signal)))))
    (is (same (list :kind :exclusive)
              (tool-runtime-execution-mode
               registry (list :name "write"
                              :arguments (list "file_path" "a.txt" "content" "x")
                              :signal (make-abort-signal)))))
    (is (same (list :kind :exclusive)
              (tool-runtime-execution-mode
               registry (list :name "edit"
                              :arguments (list "file_path" "a.txt" "old_string" "x"
                                               "new_string" "y")
                              :signal (make-abort-signal)))))))

(test registers-prompt-sections-for-each-tool
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (prompts (cordis:context-get ctx +system-prompt-service-name+)))
    (let ((prompt (render-prompt (system-prompt-assemble prompts ctx))))
      (is (search "Use the read tool" prompt))
      (is (search "Use the write tool" prompt))
      (is (search "Use the edit tool" prompt)))))

(test a-composition-without-a-filesystem-registers-nothing
  ;; The Cordis plugin waited for `ctx.fs' and stayed pending without it.  A
  ;; native service states the dependency as a constructor argument, so the
  ;; composition is refused at mount and nothing reaches the registry.
  (let* ((ctx (cordis:make-context))
         (prompts (progn (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
                         (cordis:context-get ctx +system-prompt-service-name+)))
         (registry (progn (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
                          (registry-of ctx)))
         (services (list :tools registry
                         :prompts prompts
                         :working-directory :stub)))
    (let ((fiber (cordis:context-plugin
                  ctx 'eikonal.harness.native.compat:native-context-plugin
                  (list :services
                        (list (make-tool-fs-service
                               :context ctx :services services :configuration nil))
                        :provide nil))))
      ;; One check, as the plugin's pending-state case had: a failed mount names
      ;; the missing dependency and leaves the registry untouched.
      (is (and (eq :failed (cordis:fiber-state fiber))
               (search "the FS service was not supplied"
                       (princ-to-string (cordis:fiber-error fiber)))
               (zerop (length (tool-runtime-schemas registry))))))))

(test unregisters-everything-on-fiber-disposal
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (fiber (getf bench :fiber))
         (prompts (cordis:context-get ctx +system-prompt-service-name+)))
    (is (= 3 (length (tool-runtime-schemas (registry-of ctx)))))
    (let ((names (lambda ()
                   (sort (map 'list (lambda (section) (getf section :name))
                              (getf (system-prompt-assemble prompts ctx) :sections))
                         #'string<))))
      (is (same '("deployment:persona-prefix" "deployment:persona-suffix"
                  "harness:identity" "tool:edit" "tool:read" "tool:write")
                (funcall names)))
      (cordis:fiber-dispose fiber)
      (is (zerop (length (tool-runtime-schemas (registry-of ctx)))))
      (is (same '("deployment:persona-prefix" "deployment:persona-suffix"
                  "harness:identity")
                (funcall names))))))

;;; ---------------------------------------------------------------------------
;;; read tool
;;; ---------------------------------------------------------------------------

(test read-formats-line-numbered-content-with-a-footer
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "a.txt")))
    (write-text-file path (format nil "hello~%world"))
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (not (getf result :is-error)))
      (is (same (list "path" path "offset" 1
                      "lines" (vector (list "number" 1 "text" "hello")
                                      (list "number" 2 "text" "world"))
                      "totalLines" 2)
                (getf result :value)))
      (is (string= (format nil "<path>~a</path>~%<type>file</type>~%<content>~%1: hello~%2: world~%~%(End of file - total 2 lines)~%</content>"
                           path)
                   (text result))))))

(test read-returns-an-explicit-empty-canonical-line-window-for-an-empty-file
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "empty.txt")))
    (write-text-file path "")
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (same (list "path" path "offset" 1 "lines" (vector) "totalLines" 0)
                (getf result :value)))
      (is (search "(End of file - total 0 lines)" (text result))))))

(test read-rejects-a-non-positive-offset-via-arg-validation
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "read" (list "file_path" "a.txt" "offset" 0))))
      (is (getf result :is-error))
      (is (search "offset must be a positive integer" (text result))))))

(test read-rejects-a-fractional-offset-and-a-zero-or-negative-limit
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (dolist (args (list (list "file_path" "a.txt" "offset" 1.5)
                        (list "file_path" "a.txt" "limit" 0)
                        (list "file_path" "a.txt" "limit" -3)))
      (let ((result (call ctx "read" args)))
        (is (getf result :is-error))
        (is (search "must be a positive integer" (text result)))))))

(test read-rejects-a-non-json-argument-before-tool-specific-validation
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    ;; A function stands in for the original's `NaN': neither is losslessly
    ;; JSON-serializable, which is what the registry refuses first.
    (let ((result (call ctx "read" (list "file_path" "a.txt" "offset" #'identity))))
      (is (getf result :is-error))
      (is (search "losslessly JSON-serializable" (text result))))))

(test read-rejects-a-limit-above-the-cap
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "read" (list "file_path" "a.txt" "limit" 99999))))
      (is (getf result :is-error))
      (is (search "less than or equal to 2000" (text result))))))

(test read-rejects-a-blank-file-path
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "read" (list "file_path" "   "))))
      (is (getf result :is-error))
      (is (search "file_path must be a non-empty string" (text result))))))

(test read-records-observed-state-so-a-follow-up-edit-is-authorized
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (fs (backend-of ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path "hello")
    (is (not (getf (call ctx "read" (list "file_path" path) :agent owner) :is-error)))
    (is (not (getf (call ctx "edit" (list "file_path" path
                                          "old_string" "hello" "new_string" "bye")
                          :agent owner)
                   :is-error)))
    (let ((intent (first (%edit-intents fs))))
      (is (consp intent))
      (is (stringp (getf intent :version))))))

(test read-propagates-fs-not-found-for-an-absent-file
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "read" (list "file_path" (display (getf bench :root) "missing.txt")))))
      (is (getf result :is-error))
      (is (string= "FS_NOT_FOUND" (error-code result))))))

(test read-rejects-a-non-regular-target
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "d")))
    (sb-posix:mkdir path #o700)
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (getf result :is-error))
      (is (string= "FS_NOT_REGULAR_FILE" (error-code result))))))

(test read-streams-a-large-file-instead-of-reading-it-whole
  (let* ((bench (boot :config (list :read-stream-min-size 5)))
         (ctx (getf bench :ctx))
         (fs (backend-of ctx))
         (path (display (getf bench :root) "big.txt")))
    (write-text-file path (format nil "alpha~%beta"))
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (not (getf result :is-error)))
      (is (search "1: alpha" (text result)))
      (is (plusp (%stream-count fs)))
      (is (zerop (%read-count fs))))))

(test read-streams-when-the-backend-reports-no-size
  (let* ((bench (boot :stat-override (list :version "v" :type :file)))
         (ctx (getf bench :ctx))
         (fs (backend-of ctx))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path "alpha")
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (not (getf result :is-error)))
      (is (plusp (%stream-count fs))))))

(test read-surfaces-a-byte-capped-read-as-a-truncated-footer
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "big.txt")))
    (write-text-file path (big-lines 2000 100))
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (not (getf result :is-error)))
      (is (search "Output capped." (text result))))))

(test read-attaches-the-structured-window-as-meta-and-present-result-narrows-it
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "a.ts")))
    (write-text-file path (format nil "const x = 1~%const y = 2"))
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (not (getf result :is-error)))
      (is (same (list "path" path "offset" 1
                      "lines" (vector (list "number" 1 "text" "const x = 1")
                                      (list "number" 2 "text" "const y = 2"))
                      "totalLines" 2 "lang" "ts")
                (getf result :meta)))
      (let ((view (present-result-of ctx "read" (list "file_path" path) result)))
        (is (same (list :card :read :path path :offset 1
                        :lines (vector (list "number" 1 "text" "const x = 1")
                                       (list "number" 2 "text" "const y = 2"))
                        :total-lines 2 :lang "ts"
                        :content (vector (list :type :text
                                               :text (format nil "1: const x = 1~%2: const y = 2~%~%(End of file - total 2 lines)"))))
                  view))))))

(test read-omits-the-lang-hint-in-meta-for-an-extension-that-maps-to-no-language
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "notes")))
    (write-text-file path "plain")
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (same (list "path" path "offset" 1
                      "lines" (vector (list "number" 1 "text" "plain"))
                      "totalLines" 1)
                (getf result :meta))))))

;;; ---------------------------------------------------------------------------
;;; write tool
;;; ---------------------------------------------------------------------------

(test write-formats-a-create-result-and-uses-create-if-absent
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (fs (backend-of ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (let ((result (call ctx "write" (list "file_path" path "content" "hi") :agent owner)))
      (is (not (getf result :is-error)))
      (is (same (list "path" path "operation" "create" "before" 'null "after" "hi")
                (getf result :value)))
      (is (search "Created file" (text result)))
      (is (same (list (list :kind :create-if-absent)) (%write-intents fs))))))

(test write-rejects-a-blank-file-path
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "   " "content" "hi"))))
      (is (getf result :is-error))
      (is (search "file_path must be a non-empty string" (text result))))))

(test write-propagates-a-backend-fs-error-carrying-its-code-and-remedy
  (let* ((bench (boot :reject-with (make-fs-error "blocked" +fs-stale-version-code+)))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "hi"))))
      (is (getf result :is-error))
      (is (string= "FS_STALE_VERSION" (error-code result)))
      (is (string= "fs-error" (error-name result)))
      (is (search "re-read the file, then retry" (text result))))))

;;; ---------------------------------------------------------------------------
;;; edit tool
;;; ---------------------------------------------------------------------------

(test edit-formats-a-single-replacement-success-after-a-read
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path "a")
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "a" "new_string" "b")
                          :agent owner)))
      (is (not (getf result :is-error)))
      (is (same (list "path" path "before" "a" "after" "b") (getf result :value)))
      (is (string= (format nil "The file ~a has been updated successfully." path)
                   (text result))))))

(test edit-formats-the-replace-all-success-message-distinctly
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path "a a a")
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path "old_string" "a"
                                         "new_string" "b" "replace_all" t)
                          :agent owner)))
      (is (string= (format nil "The file ~a has been updated. All occurrences were successfully replaced."
                           path)
                   (text result))))))

(test edit-rejects-identical-old-and-new-strings
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "edit" (list "file_path" "a.txt"
                                         "old_string" "x" "new_string" "x"))))
      (is (getf result :is-error))
      (is (search "must differ" (text result))))))

(test edit-rejects-an-empty-old-string
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "edit" (list "file_path" "a.txt"
                                         "old_string" "" "new_string" "x"))))
      (is (getf result :is-error))
      (is (search "old_string must be a non-empty string" (text result))))))

(test edit-rejects-a-blank-file-path
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "edit" (list "file_path" "  "
                                         "old_string" "a" "new_string" "b"))))
      (is (getf result :is-error))
      (is (search "file_path must be a non-empty string" (text result))))))

(test edit-propagates-fs-not-observed-when-the-file-was-never-read
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path "hello")
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "a" "new_string" "b")
                          :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_NOT_OBSERVED" (error-code result))))))

;;; ---------------------------------------------------------------------------
;;; tool-owned presentation (pure presentCall)
;;; ---------------------------------------------------------------------------

(defun present-call-of (ctx name args)
  "The pending-state card CTX's NAME presenter renders for ARGS, or NIL."
  (funcall (field (definition-of ctx name) "present-call") args))

(test present-read-is-a-generic-card-titled-by-file-with-the-read-window
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (same (list :card :generic :title "Read src/a.ts (12 - 51)" :kind :read
                    :locations (vector (list :path "src/a.ts" :line 12)))
              (present-call-of ctx "read" (list "file_path" "src/a.ts"
                                                "offset" 12 "limit" 40))))))

(test present-read-is-a-bare-title-and-line-1-location-when-unset
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (same (list :card :generic :title "Read a.txt" :kind :read
                    :locations (vector (list :path "a.txt" :line 1)))
              (present-call-of ctx "read" (list "file_path" "a.txt"))))))

(test present-read-uses-a-from-line-window-when-only-offset-is-set
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (same (list :card :generic :title "Read a.txt (from line 5)" :kind :read
                    :locations (vector (list :path "a.txt" :line 5)))
              (present-call-of ctx "read" (list "file_path" "a.txt" "offset" 5))))))

(test present-read-windows-from-line-1-when-only-a-limit-is-set
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (same (list :card :generic :title "Read a.txt (1 - 10)" :kind :read
                    :locations (vector (list :path "a.txt" :line 1)))
              (present-call-of ctx "read" (list "file_path" "a.txt" "limit" 10))))))

(test present-write-is-a-diff-card-in-the-new-file-style
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (same (list :card :diff :title "Write out.txt"
                    :diffs (vector (list :path "out.txt" :old-text 'null
                                         :new-text "hello"))
                    :locations (vector (list :path "out.txt")))
              (present-call-of ctx "write" (list "file_path" "out.txt" "content" "hello"))))))

(test present-edit-maps-an-empty-old-string-to-oldtext-null
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (same (list :card :diff :title "Edit a.txt"
                    :diffs (vector (list :path "a.txt" :old-text 'null
                                         :new-text "seed"))
                    :locations (vector (list :path "a.txt")))
              (present-call-of ctx "edit" (list "file_path" "a.txt"
                                                "old_string" "" "new_string" "seed"))))))

;;; ---------------------------------------------------------------------------
;;; result-time contextual diff
;;; ---------------------------------------------------------------------------

(defparameter *with-context* (format nil "a~%b~%c~%OLD~%d~%e~%f~%")
  "The seven-line file the applied-hunk cases edit.")

(defun present-result-of (ctx name args result)
  "The completed-state card CTX's NAME presenter renders, or NIL."
  (funcall (field (definition-of ctx name) "present-result") args result))

(test edit-execute-attaches-the-applied-hunk-as-meta
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path *with-context*)
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "OLD" "new_string" "NEW")
                          :agent owner)))
      (is (not (getf result :is-error)))
      (is (same (list "diffs" (vector (list "path" path
                                            "oldText" (format nil "a~%b~%c~%OLD~%d~%e~%f")
                                            "newText" (format nil "a~%b~%c~%NEW~%d~%e~%f"))))
                (getf result :meta))))))

(test edit-present-result-turns-the-meta-into-a-diff-result-card
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path *with-context*)
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "OLD" "new_string" "NEW")
                          :agent owner)))
      (is (same (list :card :diff :title (format nil "Edit ~a" path)
                      :diffs (vector (list :path path
                                           :old-text (format nil "a~%b~%c~%OLD~%d~%e~%f")
                                           :new-text (format nil "a~%b~%c~%NEW~%d~%e~%f"))))
                (present-result-of ctx "edit"
                                   (list "file_path" path "old_string" "OLD"
                                         "new_string" "NEW")
                                   result))))))

(test write-overwrite-attaches-a-contextual-hunk-and-presents-a-diff-card
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path *with-context*)
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "write" (list "file_path" path
                                          "content" (format nil "a~%b~%c~%NEW~%d~%e~%f~%"))
                          :agent owner)))
      (is (not (getf result :is-error)))
      (is (same (list "operation" "update"
                      "diffs" (vector (list "path" path
                                            "oldText" (format nil "a~%b~%c~%OLD~%d~%e~%f")
                                            "newText" (format nil "a~%b~%c~%NEW~%d~%e~%f"))))
                (getf result :meta)))
      (is (same (list :card :diff :title (format nil "Write ~a" path)
                      :diffs (vector (list :path path
                                           :old-text (format nil "a~%b~%c~%OLD~%d~%e~%f")
                                           :new-text (format nil "a~%b~%c~%NEW~%d~%e~%f"))))
                (present-result-of ctx "write" (list "file_path" path "content" "x")
                                   result))))))

(test write-create-keeps-the-whole-file-diff-card
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "new.txt")))
    (let ((result (call ctx "write" (list "file_path" path
                                          "content" (format nil "fresh~%")))))
      (is (not (getf result :is-error)))
      (is (same (list "operation" "create" "diffs" (vector)) (getf result :meta)))
      (is (same (list :card :diff :title (format nil "Write ~a" path)
                      :diffs (vector (list :path path :old-text 'null
                                           :new-text (format nil "fresh~%"))))
                (present-result-of ctx "write"
                                   (list "file_path" path "content" (format nil "fresh~%"))
                                   result))))))

(test write-identical-overwrite-falls-back-to-the-whole-file-diff-card
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path (format nil "same~%"))
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "write" (list "file_path" path
                                          "content" (format nil "same~%"))
                          :agent owner)))
      (is (not (getf result :is-error)))
      (is (same (list "operation" "update" "diffs" (vector)) (getf result :meta)))
      (is (same (list :card :diff :title "Write a.txt"
                      :diffs (vector (list :path "a.txt" :old-text 'null
                                           :new-text (format nil "same~%"))))
                (present-result-of ctx "write"
                                   (list "file_path" "a.txt" "content" (format nil "same~%"))
                                   result))))))

(test present-result-declines-an-error-result
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (error-result (list :content (vector (list :type :text :text "Error: boom"))
                             :is-error t)))
    (is (null (present-result-of ctx "edit"
                                 (list "file_path" "a.txt" "old_string" "x"
                                       "new_string" "y")
                                 error-result)))
    (is (null (present-result-of ctx "write"
                                 (list "file_path" "a.txt" "content" "y")
                                 error-result)))))

(test present-result-declines-malformed-meta
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (bad (list :content (vector (list :type :text :text "ok")) :is-error nil
                    :meta (list "diffs" "nope"))))
    (is (null (present-result-of ctx "edit"
                                 (list "file_path" "a.txt" "old_string" "x"
                                       "new_string" "y")
                                 bad)))
    (is (same (list :card :diff :title "Write a.txt"
                    :diffs (vector (list :path "a.txt" :old-text 'null :new-text "y")))
              (present-result-of ctx "write" (list "file_path" "a.txt" "content" "y")
                                 bad)))))

;;; ---------------------------------------------------------------------------
;;; read caps are plugin config
;;; ---------------------------------------------------------------------------

(test a-configured-read-limit-is-both-the-default-and-the-cap
  (let* ((bench (boot :config (list :read-limit 2)))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path (format nil "one~%two~%three~%four"))
    (is (search "(Showing lines 1-2 of 4. Use offset=3 to continue.)"
                (text (call ctx "read" (list "file_path" path)))))
    (let ((over (call ctx "read" (list "file_path" path "limit" 3))))
      (is (getf over :is-error))
      (is (search "less than or equal to 2" (text over))))
    (is (search "Defaults to 2." (json-stringify (schema-of ctx "read"))))))

(test a-configured-read-max-line-length-truncates-lines
  (let* ((bench (boot :config (list :read-max-line-length 4)))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path "abcdefgh")
    (is (search "1: abcd... (line truncated to 4 chars)"
                (text (call ctx "read" (list "file_path" path)))))))

(test a-configured-read-max-bytes-caps-the-window
  (let* ((bench (boot :config (list :read-max-bytes 9)))
         (ctx (getf bench :ctx))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path (format nil "aaaa~%bbbb~%cccc"))
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (not (getf result :is-error)))
      (is (= 3 (field (getf result :value) "totalLines")))
      (is (search "Output capped." (text result)))
      (is (not (search "cccc" (text result)))))))

(test a-configured-read-stream-min-size-routes-smaller-files-to-streaming
  (let* ((bench (boot :config (list :read-stream-min-size 5)))
         (ctx (getf bench :ctx))
         (fs (backend-of ctx))
         (path (display (getf bench :root) "a.txt")))
    (write-text-file path (format nil "alpha~%beta"))
    (is (not (getf (call ctx "read" (list "file_path" path)) :is-error)))
    (is (plusp (%stream-count fs)))
    (is (zerop (%read-count fs)))))

(test rejects-a-non-positive-or-fractional-cap-at-load
  (dolist (config (list (list :read-limit 0)
                        (list :read-limit 2.5)
                        (list :read-max-line-length -1)
                        (list :read-max-bytes 2.5)
                        (list :read-stream-min-size 0)))
    (let ((ctx (cordis:make-context)))
      (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
      (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
      (mount-local-backend ctx :cwd (make-scratch-dir))
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
      (mount-native-working-directory ctx)
      (is (signalled-with "must be a positive integer"
                          (lambda () (mount-tool-fs ctx config)))))))

;;; ---------------------------------------------------------------------------
;;; sandbox escalation API
;;; ---------------------------------------------------------------------------

(defun escalation-owner (&optional root)
  "An agent whose session sits inside an open turn with the test workspace cwd."
  (let* ((id (format nil "tool-fs-esc-~d" (incf *agent-counter*)))
         (session (session-create
                   id :header (list :version +session-format-version+ :id id
                                    :created-at 0 :is-seeded nil
                                    :cwd (or root "/session-project")))))
    (session-append session :turn/start (list :turn 1))
    (make-instance 'test-agent :id id :session session :ctx nil :inbox nil)))

(defun fs-schema-of (ctx name)
  "The parameter property map NAME's schema advertises."
  (json-object-field (getf (schema-of ctx name) :parameters) "properties"))

(test fails-load-when-a-confining-filesystem-has-no-policy-resolver
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-local-backend ctx :cwd (make-scratch-dir) :recording t)
    ;; The row requires the working-directory service, so it is mounted here too.
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-native-working-directory ctx)
    (setf (%sandbox-mode-value (backend-of ctx)) :read-only)
    (is (signalled-with "the mounted filesystem confines but ctx.sandboxPolicy is missing"
                        (lambda () (mount-tool-fs ctx))))))

(test advertises-no-escalation-fields-under-a-non-confining-backend
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (is (null (file-system-sandbox-mode (backend-of ctx))))
    (dolist (name '("write" "edit"))
      (let ((properties (fs-schema-of ctx name)))
        (is (null (json-object-field properties "sandbox_permissions")))
        (is (null (json-object-field properties "justification")))))))

(test advertises-the-closed-target-vocabulary-under-a-confining-backend
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write))
         (ctx (getf bench :ctx)))
    (dolist (name '("write" "edit"))
      (let ((properties (fs-schema-of ctx name)))
        (is (same (vector "workspace-write" "danger-full-access")
                  (json-object-field (json-object-field properties "sandbox_permissions")
                                     "enum")))
        (is (not (null (json-object-field properties "justification"))))))))

(test a-plain-write-stamps-the-default-mode-with-the-calling-session-root
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (fs (backend-of ctx)))
    (call ctx "write" (list "file_path" "a.txt" "content" "x")
          :agent (escalation-owner root))
    (let ((policy (first (%policy-log fs))))
      (is (eq :workspace-write (getf policy :mode)))
      (is (string= root (getf policy :workspace-root))))))

(test a-denied-write-maps-to-the-shared-marker-plus-the-escalation-hint
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write
                      :deny-writes t))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "x")
                        :agent (escalation-owner (getf bench :root)))))
      (is (getf result :is-error))
      (is (search "[sandbox: file access denied under workspace-write mode]" (text result)))
      (is (search "retry this exact operation once with sandbox_permissions" (text result))))))

(test a-non-sandbox-denied-provider-error-passes-through-unchanged
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write
                      :reject-with (make-fs-error "boom" "FS_IO_ERROR")))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "x")
                        :agent (escalation-owner (getf bench :root)))))
      (is (getf result :is-error))
      (is (search "boom" (text result)))
      (is (not (search "[sandbox:" (text result)))))))

(test rejects-the-escalation-argument-pairing
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "x"
                                          "sandbox_permissions" "workspace-write")
                        :agent (escalation-owner (getf bench :root)))))
      (is (getf result :is-error))
      (is (search "sandbox_permissions requires a justification" (text result))))))

(test sandbox-permissions-under-a-non-confining-backend-fails-closed
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "x"
                                          "sandbox_permissions" "workspace-write"
                                          "justification" "why")
                        :agent (escalation-owner (getf bench :root)))))
      (is (getf result :is-error))
      (is (search "not available in this composition" (text result))))))

(test escalation-without-an-approval-service-fails-closed
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "x"
                                          "sandbox_permissions" "danger-full-access"
                                          "justification" "why")
                        :agent (escalation-owner (getf bench :root)))))
      (is (getf result :is-error))
      (is (search "no approval service is composed" (text result))))))

(test an-approved-escalation-grants-the-wider-mode-for-that-call
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write
                      :approval t))
         (ctx (getf bench :ctx)))
    (cordis:context-on ctx 'approval/request
                       (lambda (request next)
                         (declare (ignore request next))
                         :allowed-once))
    (let ((result (call ctx "write" (list "file_path" "a.txt" "content" "x"
                                          "sandbox_permissions" "danger-full-access"
                                          "justification" "the test needs it")
                        :agent (escalation-owner (getf bench :root)))))
      (is (not (getf result :is-error))))))

(test a-rejected-escalation-fails-closed-with-its-own-text
  (let* ((bench (boot :sandbox-mode :workspace-write :backend-sandbox-mode :workspace-write
                      :approval t))
         (ctx (getf bench :ctx)))
    (cordis:context-on ctx 'approval/request
                       (lambda (request next)
                         (declare (ignore request next))
                         :rejected))
    (let ((result (call ctx "edit" (list "file_path" "a.txt" "old_string" "x"
                                         "new_string" "y"
                                         "sandbox_permissions" "danger-full-access"
                                         "justification" "the test needs it")
                        :agent (escalation-owner (getf bench :root)))))
      (is (getf result :is-error))
      (is (search "the user rejected escalating this operation to \"danger-full-access\""
                  (text result))))))
