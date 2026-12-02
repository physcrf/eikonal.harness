;;;; integration.lisp --- the tools over the real local subprocess seam and real rg
;;;;
;;;; Port of `tests/integration.spec.ts'.  These verify the WORLD through
;;;; `ctx.tools.execute': actual files on disk are discovered and grepped, hostile
;;;; patterns stay inert (they are plain argv elements; there is no shell layer to
;;;; escape), and real ripgrep stderr classifies into the SEARCH_* vocabulary.
;;;;
;;;; One upstream case is not expressed as written, and why:
;;;;   - `an unusable session cwd provider rejection is SEARCH_FAILED' expects the
;;;;     provider to report the bad working directory through `done' (Node's spawn
;;;;     semantics).  This port's local provider refuses a bad directory
;;;;     SYNCHRONOUSLY at launch, so the failure is classified from the spawn
;;;;     creation instead; the case pins that synchronous classification, the same
;;;;     divergence `shell/bash-local/tests/executor.lisp' records.

(in-package #:eikonal.harness.native.tool-fs-search/tests)

(in-suite fs-search-suite)

(defun integration-boot (&key config)
  "Mount the real local subprocess provider, the registries, and the native service."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.subprocess-testkit:make-native-subprocess ctx)
    (mount-tool-fs-search ctx (merge-config config))
    ctx))

(defun make-workspace ()
  "A scratch workspace with the fixture tree integration.spec.ts builds."
  (let ((dir (make-scratch-dir)))
    (ensure-directories-exist (concatenate 'string dir "/src/"))
    (ensure-directories-exist (concatenate 'string dir "/.git/"))
    (ensure-directories-exist (concatenate 'string dir "/spaced dir/"))
    (write-file-text (concatenate 'string dir "/src/alpha.ts")
                     (format nil "export const alpha = 1~%// TODO: refit alpha~%"))
    (write-file-text (concatenate 'string dir "/src/beta.ts") (format nil "export const beta = 2~%"))
    (write-file-text (concatenate 'string dir "/notes.md") (format nil "alpha appears here too~%"))
    (write-file-text (concatenate 'string dir "/.hidden.ts") (format nil "export const hidden = 3~%"))
    (write-file-text (concatenate 'string dir "/.git/config.ts") (format nil "never listed~%"))
    (write-file-text (concatenate 'string dir "/spaced dir/wei'rd name.ts")
                     (format nil "const inside = true~%"))
    ;; Deterministic --sort=modified order: alpha oldest, beta newest.
    (sb-posix:utime (concatenate 'string dir "/src/alpha.ts") 946684800 946684800)
    (sb-posix:utime (concatenate 'string dir "/src/beta.ts") 1577836800 1577836800)
    dir))

(defun workspace-agent (dir)
  "The fixture workspace as a session cwd, so relative paths resolve inside DIR."
  (make-fake-agent "session-int" :cwd dir))

(defun split-lines (text)
  "TEXT split on newlines, keeping empty fields."
  (let ((lines '())
        (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) #\Newline)
            do (push (subseq text start index) lines)
               (setf start (1+ index)))
    (push (subseq text start) lines)
    (nreverse lines)))

(test glob-discovers-files-sorted-by-modification-time-with-hidden-and-no-git
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (result (call ctx "glob" (list "pattern" "**/*.ts") :agent (workspace-agent dir)))
         (paths (split-lines (text result))))
    (is (not (getf result :is-error)))
    (is (< (position "src/alpha.ts" paths :test #'equal)
           (position "src/beta.ts" paths :test #'equal)))
    (is (member ".hidden.ts" paths :test #'equal))
    (is (member "spaced dir/wei'rd name.ts" paths :test #'equal))
    (is (not (member ".git/config.ts" paths :test #'equal)))
    (is (not (member "notes.md" paths :test #'equal)))))

(test glob-scopes-to-a-directory-search-root
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (result (call ctx "glob" (list "pattern" "*.ts" "path" "src")
                       :agent (workspace-agent dir))))
    (is (same '("src/alpha.ts" "src/beta.ts")
               (sort (split-lines (text result)) #'string<)))))

(test glob-reports-zero-discoveries
  (let* ((dir (make-workspace))
         (ctx (integration-boot)))
    (is (same "No files found"
               (text (call ctx "glob" (list "pattern" "*.nomatch")
                           :agent (workspace-agent dir)))))))

(test glob-excludes-vcs-internals-even-when-the-root-is-the-vcs-directory
  (let* ((dir (make-workspace))
         (ctx (integration-boot)))
    (is (same "No files found"
               (text (call ctx "glob" (list "pattern" "*" "path" ".git")
                           :agent (workspace-agent dir)))))))

(test glob-classifies-an-invalid-glob
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (result (call ctx "glob" (list "pattern" "[") :agent (workspace-agent dir))))
    (is (getf result :is-error))
    (is (same "search-error" (getf (getf (getf result :error) :info) :name)))
    (is (same "SEARCH_INVALID_PATTERN" (getf (getf (getf result :error) :info) :code)))))

(test grep-greps-a-directory-tree-with-grouped-line-numbered-output
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (result (call ctx "grep" (list "pattern" "alpha") :agent (workspace-agent dir)))
         (output (text result)))
    (is (not (getf result :is-error)))
    (is (search "Found 3 matches" output))
    (is (search (format nil "src/alpha.ts~%Line 1: export const alpha = 1~%Line 2: // TODO: refit alpha")
                output))
    (is (search (format nil "notes.md~%Line 1: alpha appears here too") output))))

(test grep-greps-a-single-file-target
  (let* ((dir (make-workspace))
         (ctx (integration-boot)))
    (is (same (format nil "Found 1 match~%~%notes.md~%Line 1: alpha appears here too")
               (text (call ctx "grep" (list "pattern" "alpha" "path" "notes.md")
                           :agent (workspace-agent dir)))))))

(test grep-greps-a-directory-target-with-an-include-filter
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (output (text (call ctx "grep" (list "pattern" "alpha" "path" "." "include" "*.ts")
                             :agent (workspace-agent dir)))))
    (is (search "alpha.ts" output))
    (is (not (search "notes.md" output)))))

(test grep-a-hostile-pattern-stays-inert
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (canary (concatenate 'string dir "/pwned"))
         (result (call ctx "grep" (list "pattern" "$(touch pwned)") :agent (workspace-agent dir))))
    (is (not (getf result :is-error)))
    (is (same "No matches found" (text result)))
    (is (null (probe-file canary)))))

(test grep-a-leading-dash-pattern-is-a-pattern-not-a-flag
  (let* ((dir (make-workspace))
         (ctx (integration-boot)))
    (write-file-text (concatenate 'string dir "/dashes.txt") (format nil "value --flag value~%"))
    (is (same (format nil "Found 1 match~%~%dashes.txt~%Line 1: value --flag value")
               (text (call ctx "grep" (list "pattern" "--flag" "path" "dashes.txt")
                           :agent (workspace-agent dir)))))))

(test grep-classifies-a-real-regex-error
  (let* ((ctx (integration-boot))
         (result (call ctx "grep" (list "pattern" "(unclosed"))))
    (is (getf result :is-error))
    (is (same "SEARCH_INVALID_PATTERN" (getf (getf (getf result :error) :info) :code)))))

(test grep-classifies-a-missing-target
  (let* ((ctx (integration-boot))
         (result (call ctx "grep" (list "pattern" "x" "path" "dsh-no-such-dir-integration"))))
    (is (getf result :is-error))
    (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))))

(test resolves-the-search-in-the-session-workspace-not-the-process-cwd
  (let ((session-dir (make-scratch-dir)))
    (write-file-text (concatenate 'string session-dir "/only-here.ts")
                     (format nil "const sessionFile = true~%"))
    (let* ((ctx (integration-boot))
           (agent (workspace-agent session-dir)))
      (is (same "only-here.ts"
                 (text (call ctx "glob" (list "pattern" "*.ts") :agent agent))))
      (is (search (format nil "only-here.ts~%Line 1: const sessionFile = true")
                  (text (call ctx "grep" (list "pattern" "sessionFile") :agent agent)))))))

(test a-pre-aborted-registry-call-is-aborted-before-dispatch
  (let* ((ctx (integration-boot))
         (controller (make-abort-signal)))
    (abort-signal-abort controller)
    (let ((result (call ctx "grep" (list "pattern" "x") :signal controller)))
      (is (getf result :is-error))
      (is (same "AbortError" (getf (getf (getf result :error) :info) :name)))
      (is (same +tool-aborted-before-dispatch+ (getf (getf (getf result :error) :info) :code))))))

(test an-unusable-session-cwd-is-search-failed
  (let* ((dir (make-workspace))
         (ctx (integration-boot))
         (gone (concatenate 'string dir "/deleted-session-dir"))
         (result (call ctx "glob" (list "pattern" "*")
                       :agent (make-fake-agent "session-int" :cwd gone))))
    (is (getf result :is-error))
    (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))))
