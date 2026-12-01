;;;; tool.lisp --- the schema, the four commands, and the two fences
;;;;
;;;; Port of tests/tools.spec.ts.  The original is one `describe' block of
;;;; fourteen cases; the same cases are here, in the same order.
;;;;
;;;; Two upstream cases are expressed against a test backend rather than the
;;;; real one, and the reason is recorded on each: `reports invalid commands or
;;;; arguments …' stubs `stat' for its last three calls, and `maps unexpected
;;;; backend write failures …' stubs the write.  The original monkey-patches
;;;; `ctx.fs.stat' and `ctx.fs.writeText'; the port's backend is a CLOS service,
;;;; so the cases mount a subclass whose one method is overridden.

(in-package #:eikonal.harness.native.tool-str-replace-editor/tests)

(in-suite editor-suite)

;;; ---------------------------------------------------------------------------
;;; The schema and the presentation
;;; ---------------------------------------------------------------------------

(test registers-the-standalone-schema-and-configurable-description
  (let* ((bench (boot :config (list :description "custom editor description")))
         (ctx (getf bench :ctx)))
    (let ((schema (schema-of ctx "str_replace_editor")))
      (is (equal '("str_replace_editor") (schema-names ctx)))
      (is (string= "custom editor description" (getf schema :description)))
      (let* ((properties (json-object-field (getf schema :parameters) "properties")))
        (is (not (member "replace_all" (keys-of properties) :test #'equal)))
        (is (equal '("string" "null")
                   (one-of-types (json-object-field properties "file_text"))))
        (is (equal '("integer" "null")
                   (one-of-types (json-object-field properties "insert_line"))))
        (is (equal '("string" "null")
                   (one-of-types (json-object-field properties "new_str"))))
        (is (equal '("string" "null")
                   (one-of-types (json-object-field properties "old_str"))))
        (is (equal '("array" "null")
                   (one-of-types (json-object-field properties "view_range"))))
        (is (string= "integer"
                     (json-object-field
                      (json-object-field
                       (aref (json-object-field
                              (json-object-field properties "view_range")
                              "oneOf")
                             0)
                       "items")
                      "type"))))
      (let ((present (json-object-field (tool-runtime-get (registry-of ctx) "str_replace_editor")
                                        "present-call")))
        (is (same (list :card :generic :title "view /workspace/a.txt" :kind :read
                         :locations (vector (list :path "/workspace/a.txt")))
                   (funcall present
                            (list "command" "view" "path" "/workspace/a.txt"
                                  "file_text" 'null "insert_line" 'null "new_str" 'null
                                  "old_str" 'null "view_range" 'null))))
        (is (same (list :card :diff :title "create /workspace/a.txt"
                         :diffs (vector (list :path "/workspace/a.txt" :old-text 'null
                                              :new-text "hello"))
                         :locations (vector (list :path "/workspace/a.txt")))
                   (funcall present
                            (list "command" "create" "path" "/workspace/a.txt"
                                  "file_text" "hello" "insert_line" 'null "new_str" 'null
                                  "old_str" 'null "view_range" 'null))))
        (is (same (list :card :diff :title "str_replace /workspace/a.txt"
                         :diffs (vector (list :path "/workspace/a.txt" :old-text "old"
                                              :new-text "new"))
                         :locations (vector (list :path "/workspace/a.txt")))
                   (funcall present
                            (list "command" "str_replace" "path" "/workspace/a.txt"
                                  "old_str" "old" "new_str" "new" "file_text" 'null
                                  "insert_line" 'null "view_range" 'null))))
        (is (same (list :card :generic :title "insert /workspace/a.txt" :kind :edit
                         :locations (vector (list :path "/workspace/a.txt")))
                   (funcall present
                            (list "command" "insert" "path" "/workspace/a.txt"
                                  "insert_line" 'null "new_str" "x"))))
        (is (same (list :card :generic :title "insert /workspace/a.txt" :kind :edit
                         :locations (vector (list :path "/workspace/a.txt" :line 1)))
                   (funcall present
                            (list "command" "insert" "path" "/workspace/a.txt"
                                  "insert_line" 0 "new_str" "x" "file_text" 'null
                                  "old_str" 'null "view_range" 'null))))
        (is (equal (list :path "/workspace/empty.txt" :old-text 'null :new-text "")
                   (first (coerce (getf (funcall present
                                                 (list "command" "create"
                                                       "path" "/workspace/empty.txt"))
                                        :diffs)
                                  'list))))
        (is (equal (list :path "/workspace/a.txt" :old-text 'null :new-text "")
                   (first (coerce (getf (funcall present
                                                 (list "command" "str_replace"
                                                       "path" "/workspace/a.txt"))
                                        :diffs)
                                  'list))))
        (is (same (vector (list :path "/workspace/a.txt"))
                   (getf (funcall present (list "command" "insert" "path" "/workspace/a.txt"))
                         :locations)))))
    (fiber-dispose (getf bench :fiber))
    (is (equal '() (schema-names ctx)))
    (is (null (tool-runtime-get (registry-of ctx) "str_replace_editor")))))

;;; ---------------------------------------------------------------------------
;;; The four commands
;;; ---------------------------------------------------------------------------

(test creates-views-replaces-and-inserts-with-the-canonical-model-facing-output
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (sample (concatenate 'string (root-of bench) "/sample.txt")))
    (is (string= (format nil "New file created successfully at: ~a" sample)
                 (text (call ctx owner
                             (list "command" "create" "path" sample
                                   "file_text" (format nil "one~%two~%three~%")
                                   "insert_line" 'null "new_str" 'null
                                   "old_str" 'null "view_range" 'null)))))
    (is (search "     2  two"
                (text (call ctx owner (list "command" "view" "path" sample
                                            "file_text" 'null "insert_line" 'null
                                            "new_str" 'null "old_str" 'null
                                            "view_range" 'null)))))
    (is (string= (format nil "Here's the content of ~a with line numbers (which has a total of 4 lines) with view_range=[2, -1]:~%     2  two~%     3  three~%     4  ~%"
                         sample)
                 (text (call ctx owner (list "command" "view" "path" sample
                                             "view_range" (vector 2 -1))))))
    (is (string= (format nil "The file ~a has been edited successfully." sample)
                 (text (call ctx owner
                             (list "command" "str_replace" "path" sample
                                   "old_str" "two" "new_str" "TWO"
                                   "file_text" 'null "insert_line" 'null
                                   "view_range" 'null)))))
    (is (string= (format nil "The file ~a has been edited successfully." sample)
                 (text (call ctx owner
                             (list "command" "str_replace" "path" sample "old_str" "TWO")))))
    (is (string= (format nil "The file ~a has been edited successfully." sample)
                 (text (call ctx owner
                             (list "command" "insert" "path" sample "insert_line" 1
                                   "new_str" "between" "file_text" 'null
                                   "old_str" 'null "view_range" 'null)))))
    (is (string= (format nil "one~%between~%~%three~%") (read-text-file sample)))))

(test a-failed-view-records-absence-so-create-can-recover-after-external-deletion
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (sample (concatenate 'string (root-of bench) "/deleted.txt")))
    (write-text-file sample "original")
    (is (null (getf (call ctx owner (list "command" "view" "path" sample)) :is-error)))
    (sb-posix:unlink sample)
    (let ((missing (call ctx owner (list "command" "view" "path" sample))))
      (is (eq t (getf missing :is-error)))
      (is (string= "FS_NOT_FOUND" (error-code missing))))
    (let ((edit (call ctx owner (list "command" "str_replace" "path" sample
                                      "old_str" "original" "new_str" "edited"))))
      (is (eq t (getf edit :is-error)))
      (is (string= "FS_NOT_FOUND" (error-code edit))))
    (let ((created (call ctx owner (list "command" "create" "path" sample
                                         "file_text" "fresh"))))
      (is (null (getf created :is-error))))
    (is (string= "fresh" (read-text-file sample)))))

(test writes-replacement-text-literally
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (sample (concatenate 'string (root-of bench) "/literal.txt"))
         (replacement "$&|$`|$'|$$"))
    (write-text-file sample "before OLD after")
    (is (null (getf (call ctx owner (list "command" "str_replace" "path" sample
                                          "old_str" "OLD" "new_str" replacement))
                    :is-error)))
    (is (string= (concatenate 'string "before " replacement " after")
                 (read-text-file sample)))))

(test lists-visible-entries-to-depth-two-and-clips-at-the-configured-view-limit
  (let* ((bench (boot :config (list :max-output-chars 10000) :backend 'test-file-system))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (root (root-of bench))
         (fs (backend-of ctx))
         (dir (concatenate 'string root "/dir")))
    (ensure-directories-exist (concatenate 'string dir "/nested/third/"))
    (ensure-directories-exist (concatenate 'string dir "/node_modules/pkg/"))
    (ensure-directories-exist (concatenate 'string dir "/node_modules_old/"))
    (ensure-directories-exist (concatenate 'string dir "/__pycache__/"))
    (ensure-directories-exist (concatenate 'string dir "/__pycache__backup/"))
    (write-text-file (concatenate 'string dir "/visible.txt") "ok")
    (write-text-file (concatenate 'string dir "/.hidden") "hidden")
    (write-text-file (concatenate 'string dir "/nested/child.txt") "child")
    (write-text-file (concatenate 'string dir "/nested/third/too-deep.txt") "deep")
    (write-text-file (concatenate 'string dir "/node_modules/pkg/index.js") "hidden dependency")
    (write-text-file (concatenate 'string dir "/node_modules_old/kept.js") "visible source")
    (write-text-file (concatenate 'string dir "/__pycache__/module.pyc") "cache")
    (write-text-file (concatenate 'string dir "/__pycache__backup/kept.py") "visible source")
    (let ((other (concatenate 'string dir "/other")))
      (setf (test-list-override fs)
            (lambda (filesystem target signal next)
              (declare (ignore filesystem signal))
              (let ((entries (funcall next)))
                (if (string= (fs-target-display-path target) dir)
                    (coerce
                     (append (list (list :name "same-target" :type :other
                                         :target (list :target-key other :display-path other))
                                   (list :name "other" :type :other
                                         :target (list :target-key other :display-path other)))
                             (reverse (coerce entries 'list)))
                     'vector)
                    entries)))))
    (let ((listing (text (call ctx owner (list "command" "view" "path" dir)))))
      (is (not (search ".hidden" listing)))
      (is (not (search "too-deep.txt" listing)))
      (is (not (search "index.js" listing)))
      (is (not (search "module.pyc" listing)))
      (is (search "node_modules_old/kept.js" listing))
      (is (search "__pycache__backup/kept.py" listing))))
  (let* ((bench (boot :config (list :max-output-chars 10)))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (large (concatenate 'string (root-of bench) "/large.txt")))
    (write-text-file large (make-string 100 :initial-element #\x))
    (is (search "<response clipped>"
                (text (call ctx owner (list "command" "view" "path" large)))))))

(test matches-canonical-empty-line-range-and-end-insert-behavior
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (root (root-of bench))
         (empty (concatenate 'string root "/empty.txt"))
         (newline (concatenate 'string root "/newline.txt"))
         (plain (concatenate 'string root "/plain.txt")))
    (write-text-file empty "")
    (write-text-file newline (format nil "~%"))
    (write-text-file plain (format nil "one~%two"))
    (is (search (format nil "(which has a total of 1 lines):~%     1  ~%")
                (text (call ctx owner (list "command" "view" "path" empty)))))
    (is (search (format nil "(which has a total of 2 lines):~%     1  ~%     2  ~%")
                (text (call ctx owner (list "command" "view" "path" newline)))))
    (is (search "     2  two"
                (text (call ctx owner (list "command" "view" "path" plain
                                            "view_range" (vector 1 2))))))
    (is (search "     1  one"
                (text (call ctx nil (list "command" "view" "path" plain)))))
    (is (null (getf (call ctx nil (list "command" "create"
                                        "path" (concatenate 'string root "/ownerless.txt")
                                        "file_text" "ownerless"))
                    :is-error)))
    (call ctx owner (list "command" "insert" "path" plain
                          "insert_line" 2 "new_str" "three"))
    (is (string= (format nil "one~%two~%three") (read-text-file plain)))
    (write-text-file newline (format nil "one~%"))
    (call ctx owner (list "command" "insert" "path" newline
                          "insert_line" 2 "new_str" "three"))
    (is (string= (format nil "one~%~%three") (read-text-file newline)))))

(test uses-old-str-only-replacement-failures-and-rejects-relative-paths
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (root (root-of bench))
         (ambiguous (concatenate 'string root "/ambiguous.txt")))
    (write-text-file ambiguous (format nil "same~%other~%same"))
    (let ((missing (call ctx owner (list "command" "str_replace" "path" ambiguous
                                         "old_str" "absent" "new_str" "x"))))
      (is (eq t (getf missing :is-error)))
      (is (search (format nil "old_str `absent` did not appear verbatim in ~a" ambiguous)
                  (text missing)))
      (is (not (search "old_string" (text missing)))))
    (let ((repeated (call ctx owner (list "command" "str_replace" "path" ambiguous
                                          "old_str" "same" "new_str" "x"))))
      (is (eq t (getf repeated :is-error)))
      (is (search "Multiple occurrences of old_str `same` in lines [1, 3]" (text repeated)))
      (is (not (search "replace_all" (text repeated)))))
    (write-text-file ambiguous (format nil "alpha~%beta~%middle~%alpha~%beta"))
    (is (search (format nil "Multiple occurrences of old_str `alpha~%beta` in lines [1, 4]")
                (text (call ctx owner (list "command" "str_replace" "path" ambiguous
                                            "old_str" (format nil "alpha~%beta")
                                            "new_str" "x")))))
    (let ((mixed (concatenate 'string root "/mixed-eol.txt")))
      (write-text-file mixed (format nil "alpha~c~%beta~%middle~%alpha~%beta" #\Return))
      (is (null (getf (call ctx owner (list "command" "str_replace" "path" mixed
                                            "old_str" (format nil "alpha~c~%beta" #\Return)
                                            "new_str" "replaced"))
                      :is-error)))
      (is (string= (format nil "replaced~%middle~%alpha~%beta") (read-text-file mixed))))
    (let ((relative (call ctx owner (list "command" "view" "path" "ambiguous.txt"))))
      (is (eq t (getf relative :is-error)))
      (is (search "is not an absolute path" (text relative)))
      (is (string= (format nil "alpha~%beta~%middle~%alpha~%beta") (read-text-file ambiguous))))))

(test reports-invalid-commands-or-arguments-without-mutating-files
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (root (root-of bench))
         (ambiguous (concatenate 'string root "/ambiguous.txt"))
         (empty (concatenate 'string root "/empty.txt"))
         (three-lines (concatenate 'string root "/three-lines.txt"))
         (directory (concatenate 'string root "/directory")))
    (write-text-file ambiguous "same same")
    (write-text-file empty "")
    (write-text-file three-lines (format nil "one~%two~%three"))
    (sb-posix:mkdir directory #o700)
    (dolist (args (list
                   (list "command" 'null "path" ambiguous)
                   (list "command" "view" "path" 'null)
                   (list "command" "view" "path" "")
                   (list "command" "view" "path" (concatenate 'string root "/missing.txt"))
                   (list "command" "view" "path" ambiguous "view_range" (vector 1))
                   (list "command" "view" "path" ambiguous "view_range" (vector 0 1))
                   (list "command" "view" "path" ambiguous "view_range" (vector 1.5 2))
                   (list "command" "view" "path" three-lines "view_range" (vector 1 99))
                   (list "command" "view" "path" three-lines "view_range" (vector 2 1))
                   (list "command" "view" "path" directory "view_range" (vector 1 1))
                   (list "command" "create" "path" (concatenate 'string root "/new.txt"))
                   (list "command" "create" "path" (concatenate 'string root "/new.txt")
                         "file_text" 'null)
                   (list "command" "create" "path" ambiguous "file_text" "overwrite")
                   (list "command" "str_replace" "path" ambiguous "new_str" "x")
                   (list "command" "str_replace" "path" ambiguous "old_str" 'null "new_str" "x")
                   (list "command" "str_replace" "path" ambiguous "old_str" "same same"
                         "new_str" 'null)
                   (list "command" "str_replace" "path" ambiguous "old_str" "" "new_str" "x")
                   (list "command" "insert" "path" ambiguous "new_str" "x")
                   (list "command" "insert" "path" ambiguous "insert_line" 'null "new_str" "x")
                   (list "command" "insert" "path" ambiguous "insert_line" 0 "new_str" 'null)
                   (list "command" "insert" "path" ambiguous "insert_line" -1 "new_str" "x")
                   (list "command" "insert" "path" ambiguous "insert_line" 1.5 "new_str" "x")
                   (list "command" "insert" "path" ambiguous "insert_line" 99 "new_str" "x")
                   (list "command" "insert" "path" empty "insert_line" 2 "new_str" "x")
                   (list "command" "insert" "path" directory "insert_line" 0 "new_str" "x")))
      (is (eq t (getf (call ctx owner args) :is-error))))
    (is (string= "same same" (read-text-file ambiguous))))
  ;; The original stubs `ctx.fs.stat' to report a special type; the port mounts a
  ;; backend whose `stat' is overridden.
  (let* ((bench (boot :backend 'test-file-system
                      :stat-override (list :version "special" :type :other)))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (special (concatenate 'string (root-of bench) "/special")))
    (let ((view (call ctx owner (list "command" "view" "path" special))))
      (is (eq t (getf view :is-error)))
      (is (string= "FS_NOT_REGULAR_FILE" (error-code view))))
    (is (string= "FS_NOT_REGULAR_FILE"
                 (error-code (call ctx owner (list "command" "str_replace" "path" special
                                                   "old_str" "x" "new_str" "y")))))
    (is (string= "FS_NOT_REGULAR_FILE"
                 (error-code (call ctx owner (list "command" "insert" "path" special
                                                   "insert_line" 0 "new_str" "x")))))))

;;; ---------------------------------------------------------------------------
;;; The two fences
;;; ---------------------------------------------------------------------------

(test delegates-read-before-edit-decisions-to-fs-observation-policy
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (root (root-of bench))
         (existing (concatenate 'string root "/existing.txt"))
         (created (concatenate 'string root "/created.txt")))
    (write-text-file existing "before")
    (let ((blind (call ctx owner (list "command" "str_replace" "path" existing
                                       "old_str" "before" "new_str" "after"))))
      (is (string= "FS_NOT_OBSERVED" (error-code blind)))
      (is (string= "before" (read-text-file existing))))
    (call ctx owner (list "command" "view" "path" existing))
    (is (null (getf (call ctx owner (list "command" "str_replace" "path" existing
                                          "old_str" "before" "new_str" "after"))
                    :is-error)))
    (is (string= "after" (read-text-file existing)))
    (is (null (getf (call ctx owner (list "command" "insert" "path" existing
                                          "insert_line" 1 "new_str" "tail"))
                    :is-error)))
    (is (string= (format nil "after~%tail") (read-text-file existing)))
    (is (null (getf (call ctx owner (list "command" "create" "path" created
                                          "file_text" "new"))
                    :is-error)))
    (is (string= "new" (read-text-file created)))))

(test passes-the-session-sandbox-policy-to-every-mutation
  (let* ((bench (boot :backend 'test-file-system :sandbox-mode :read-only
                      :file-system-sandbox-mode :read-only :deny-writes t))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (root (root-of bench))
         (fs (backend-of ctx)))
    (let ((blocked (call ctx owner (list "command" "create"
                                         "path" (concatenate 'string root "/blocked.txt")
                                         "file_text" "blocked"))))
      (is (string= "FS_SANDBOX_DENIED" (error-code blocked)))
      (is (search "[sandbox: file access denied under read-only mode]" (text blocked)))
      (let ((policy (first (test-policy-log fs))))
        (is (eq :read-only (getf policy :mode)))
        (is (string= root (getf policy :workspace-root)))))
    (is (string= "FS_SANDBOX_DENIED"
                 (error-code (call ctx nil
                                   (list "command" "create"
                                         "path" (concatenate 'string root "/ownerless-blocked.txt")
                                         "file_text" "blocked")))))))

(test preserves-tabs-outside-the-edited-region
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (path (concatenate 'string (root-of bench) "/Makefile")))
    (write-text-file path (format nil "target:~%~aold~%remove~%" #\Tab))
    (is (search (format nil "     2  ~aold" #\Tab)
                (text (call ctx owner (list "command" "view" "path" path)))))
    (call ctx owner (list "command" "str_replace" "path" path
                          "old_str" (format nil "~aold" #\Tab)
                          "new_str" (format nil "~anew" #\Tab)))
    (call ctx owner (list "command" "str_replace" "path" path
                          "old_str" (format nil "remove~%")))
    (call ctx owner (list "command" "insert" "path" path
                          "insert_line" 1 "new_str" (format nil "~akept" #\Tab)))
    (is (string= (format nil "target:~%~akept~%~anew~%" #\Tab #\Tab)
                 (read-text-file path)))))

(test reports-missing-sandbox-policy-composition-during-service-startup
  (let ((root (make-scratch-dir))
        (ctx (make-context)))
    (plug ctx 'system-prompt)
    (plug ctx 'tool-runtime)
    (plug ctx 'test-file-system (list :cwd root))
    (setf (test-sandbox-mode-value (backend-of ctx)) :read-only)
    (is (signalled-with "the mounted filesystem confines but ctx.sandboxPolicy is missing"
                        (lambda () (mount-tool-str-replace-editor ctx))))))

(test maps-unexpected-backend-write-failures-for-replace-and-insert
  (let* ((bench (boot :backend 'test-file-system :write-failure t))
         (ctx (getf bench :ctx))
         (owner (owner-of bench))
         (path (concatenate 'string (root-of bench) "/backend-error.txt")))
    (write-text-file path (format nil "old~%"))
    (let ((replace (call ctx owner (list "command" "str_replace" "path" path
                                         "old_str" "old" "new_str" "new"))))
      (is (eq t (getf replace :is-error)))
      (is (search "backend write failed" (text replace))))
    (let ((insert (call ctx owner (list "command" "insert" "path" path
                                        "insert_line" 1 "new_str" "new"))))
      (is (eq t (getf insert :is-error)))
      (is (search "backend write failed" (text insert))))))

(defun mount-refused-config (config)
  "Mount the native tool in a minimal composition, re-signalling CONFIG's refusal.

The tool registry and the filesystem are mounted so the refusal can only come
from the configuration, which is resolved before anything registers."
  (let ((ctx (make-context)))
    (plug ctx 'system-prompt)
    (plug ctx 'tool-runtime)
    (plug ctx 'local-file-system (list :cwd (make-scratch-dir)))
    (mount-tool-str-replace-editor ctx config)))

(test rejects-invalid-service-config
  (is (signalled-with "maxOutputChars must be a positive safe integer"
                      (lambda () (mount-refused-config (list :max-output-chars 0)))))
  (is (signalled-with "description must be non-empty"
                      (lambda () (mount-refused-config (list :description " "))))))
