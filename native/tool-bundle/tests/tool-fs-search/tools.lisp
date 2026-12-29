;;;; tools.lisp --- the consumer surface over a scripted subprocess and spill seam
;;;;
;;;; Port of `tests/tools.spec.ts'.  The scripted provider makes every seam
;;;; outcome reproducible — spawn failure, truncated stdout, abort/timeout kills,
;;;; signal kills, ripgrep exit codes — so these cases pin schemas, argument
;;;; validation, argv construction, workdir derivation, signal forwarding,
;;;; SEARCH_* error classification, retention, formatted-result spill handoff,
;;;; and the no-background-job invariant.  Real-`rg' behavior is pinned separately
;;;; in integration.lisp.
;;;;
;;;; Two upstream cases are not ported, and why:
;;;;   - `rejects a grace beyond the Node timer range at load' checks `graceMs' above
;;;;     `MAX_TIMER_DELAY_MS', which LOG.MD §4.4 records this port does not carry;
;;;;     the positive-integer checks remain.
;;;;   - `resolves the packaged ripgrep path lazily, once per process' pins the
;;;;     `@vscode/ripgrep' module and its process-wide memoized promise; neither
;;;;     exists here.  A single case pins the PATH resolution instead, and another
;;;;     pins the missing-binary condition.

(in-package #:eikonal.harness.native.tool-fs-search/tests)

(in-suite fs-search-suite)

(defun prompts-of (ctx)
  "The prompt registry CTX provides."
  (host:context-get ctx +system-prompt-service-name+))

(defun current-directory-name ()
  "The working directory, as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun match-line (path line-number line-text)
  "One `rg --json' match record line."
  (json-stringify
   (list "type" "match"
         "data" (list "path" (list "text" path)
                      "lines" (list "text" line-text)
                      "line_number" line-number
                      "absolute_offset" 0
                      "submatches" (vector)))))

(defun set-handler (subprocess thunk)
  "Arm SUBPROCESS's handler with THUNK."
  (setf (fake-subprocess-handler subprocess) thunk))

(defun context-texts (result)
  "The texts of RESULT's additional contexts, in order."
  (map 'list (lambda (message)
               (getf (aref (message-content message) 0) :text))
       (getf result :additional-contexts)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-glob-and-grep-unconditionally-with-their-prompt-sections
  (multiple-value-bind (ctx subprocess) (setup)
    (is (= 0 (length (fake-subprocess-spawns subprocess))))
    (is (same '("glob" "grep") (sort (copy-list (schema-names ctx)) #'string<)))
    (let ((prompt (render-prompt (system-prompt-assemble (prompts-of ctx) ctx))))
      (is (search "Use the glob tool" prompt))
      (is (search "Use the grep tool" prompt))
      (is (search "sampled across top-level entries" prompt))
      (is (not (search "sampled across top-level directories" prompt))))
    (is (search "sampled across top-level entries"
                (getf (schema-of ctx "glob") :description)))))

(test refuses-to-mount-without-ctx-subprocess
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (is (and (signals-p (lambda () (mount-tool-fs-search ctx (merge-config)))) ; no subprocess service
             (= 0 (length (tool-runtime-schemas (registry-of ctx))))))))

(test unregisters-everything-on-fiber-disposal
  (multiple-value-bind (ctx subprocess spill fiber) (setup)
    (declare (ignore subprocess spill))
    (is (= 2 (length (tool-runtime-schemas (registry-of ctx)))))
    (host:fiber-dispose fiber)
    (is (= 0 (length (tool-runtime-schemas (registry-of ctx)))))
    (let ((sections (map 'list (lambda (section) (getf section :name))
                         (getf (system-prompt-assemble (prompts-of ctx) ctx) :sections))))
      (is (not (member "tool:glob" sections :test #'equal)))
      (is (not (member "tool:grep" sections :test #'equal))))))

(test attaches-the-configured-timeout-ms-to-both-tool-definitions
  (multiple-value-bind (ctx subprocess spill fiber) (setup :config (list :timeout-ms 5000))
    (declare (ignore subprocess spill fiber))
    (is (= 5000 (field (definition-of ctx "glob") "timeout-ms")))
    (is (= 5000 (field (definition-of ctx "grep") "timeout-ms")))))

(test defaults-the-timeout-budget-to-30-seconds
  (multiple-value-bind (ctx subprocess spill fiber) (setup)
    (declare (ignore subprocess spill fiber))
    (is (= 30000 (field (definition-of ctx "glob") "timeout-ms")))
    (is (= 30000 (field (definition-of ctx "grep") "timeout-ms")))))

(test describes-the-modification-time-head-when-over-cap-sampling-is-disabled
  (multiple-value-bind (ctx subprocess spill fiber)
      (setup :config (list :sample-over-cap-glob-results nil))
    (declare (ignore subprocess spill fiber))
    (let ((prompt (render-prompt (system-prompt-assemble (prompts-of ctx) ctx)))
          (description (getf (schema-of ctx "glob") :description)))
      (is (search "a larger one keeps the modification-time-ordered head" prompt))
      (is (not (search "sampled across top-level entries" prompt)))
      (is (search "a larger result returns the first 100 paths in modification-time order"
                  description))
      (is (not (search "sampled across top-level entries" description))))))

;;; ---------------------------------------------------------------------------
;;; Config validation
;;; ---------------------------------------------------------------------------

(test requires-an-explicit-over-cap-glob-sampling-choice
  (is (signals-p
       (lambda ()
         (make-tool-fs-search-config (list :glob-max-results 5)))))
  (let ((resolved (resolve-tool-fs-search-config
                   (make-tool-fs-search-config
                    (list :sample-over-cap-glob-results nil)))))
    (is (null (getf resolved :sample-over-cap-glob-results)))
    (is (= 100 (getf resolved :glob-max-results)))))

(test rejects-a-non-positive-or-fractional-cap-at-load
  (dolist (case '(("globMaxResults" (:glob-max-results 0))
                  ("grepMaxMatches" (:grep-max-matches -1))
                  ("grepMaxLineBytes" (:grep-max-line-bytes 1.5))
                  ("rawOutputMaxBytes" (:raw-output-max-bytes 0))
                  ("graceMs" (:grace-ms 0))
                  ("stderrMaxBytes" (:stderr-max-bytes -1))
                  ("timeoutMs" (:timeout-ms -100))))
    (destructuring-bind (name overrides) case
      (let ((ctx (host:make-context)))
        (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
        (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
        (mount-fake-subprocess ctx)
        (is (signalled-with
             (format nil "tool-fs-search: ~a must be a positive integer" name)
             (lambda () (mount-tool-fs-search ctx (merge-config overrides)))))))))

;;; ---------------------------------------------------------------------------
;;; Command construction (plain argv)
;;; ---------------------------------------------------------------------------

(defparameter +vcs-exclude-argv+
  '("--glob=!**/.git" "--glob=!**/.git/**"
    "--glob=!**/.svn" "--glob=!**/.svn/**"
    "--glob=!**/.hg" "--glob=!**/.hg/**"
    "--glob=!**/.bzr" "--glob=!**/.bzr/**"
    "--glob=!**/.jj" "--glob=!**/.jj/**"
    "--glob=!**/.sl" "--glob=!**/.sl/**")
  "The paired VCS excludes every `glob' argv carries.")

(test glob-fixed-argv-with-the-pattern-and-paired-vcs-excludes
  (is (same (append (list "--files" "--glob=**/*.ts" "--sort=modified"
                           "--no-ignore" "--hidden")
                     +vcs-exclude-argv+)
             (build-glob-command (list :pattern "**/*.ts")))))

(test glob-search-root-rides-behind----as-a-plain-element
  (is (same (append (list "--files" "--glob=*.md" "--sort=modified"
                           "--no-ignore" "--hidden")
                     +vcs-exclude-argv+
                     (list "--" "docs dir"))
             (build-glob-command (list :pattern "*.md" :path "docs dir")))))

(test grep-fixed-argv-with-the-pattern-in---regexp=-form
  (is (same '("--json" "--regexp=foo.*bar")
             (build-grep-command (list :pattern "foo.*bar")))))

(test grep-include-in---glob=-form-and-path-behind--
  (is (same '("--json" "--regexp=x" "--glob=*.{ts,tsx}" "--" "-leading-dash")
             (build-grep-command (list :pattern "x" :path "-leading-dash"
                                       :include "*.{ts,tsx}")))))

(test keeps-a-hostile-pattern-as-one-inert-argv-element
  (dolist (raw (list "$(rm -rf /)" "`touch pwned`" "say \"hi there\"" "it's"
                     (format nil "a~%b") "--flag" "*?[a-z]{x,y}"))
    (is (same (list "--json" (concatenate 'string "--regexp=" raw))
               (build-grep-command (list :pattern raw))))
    (is (same (concatenate 'string "--glob=" raw)
               (second (build-glob-command (list :pattern raw)))))))

;;; ---------------------------------------------------------------------------
;;; Workdir derivation and signal forwarding
;;; ---------------------------------------------------------------------------

(test forwards-the-session-cwd-as-the-spawn-cwd
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%"))))
    (call ctx "glob" (list "pattern" "*") :agent (make-fake-agent "session-1" :cwd "/sessions/s1"))
    (is (same "/sessions/s1" (spawn-spec-cwd (first (fake-subprocess-spawns subprocess)))))))

(test defaults-the-spawn-cwd-to-process-cwd-without-a-session-cwd
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%"))))
    (call ctx "glob" (list "pattern" "*") :agent (make-fake-agent "session-1"))
    (is (same (current-directory-name) (spawn-spec-cwd (first (fake-subprocess-spawns subprocess)))))
    (call ctx "grep" (list "pattern" "x"))
    (is (same (current-directory-name)
               (spawn-spec-cwd (second (fake-subprocess-spawns subprocess)))))))

(test spawns-the-ripgrep-binary-with---no-config-and-budgeted-collect-streams
  (multiple-value-bind (ctx subprocess) (setup :config (list :raw-output-max-bytes 1234
                                                             :grace-ms 5000
                                                             :stderr-max-bytes 4096))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code 1)))
    (call ctx "grep" (list "pattern" "needle"))
    (let* ((spec (first (fake-subprocess-spawns subprocess)))
           (stdio (spawn-spec-stdio spec)))
      (is (same (vector "rg" "--no-config" "--json" "--regexp=needle")
                 (spawn-spec-argv spec)))
      (is (eq :ignore (stdio-stdin stdio)))
      (is (= 1234 (collect-max-bytes (stdio-stdout stdio))))
      (is (= 4096 (collect-max-bytes (stdio-stderr stdio))))
      (is (= 5000 (spawn-spec-grace-ms spec))))))

(test defaults-the-stderr-tail-budget-and-grace-period
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code 1)))
    (call ctx "grep" (list "pattern" "needle"))
    (let ((spec (first (fake-subprocess-spawns subprocess))))
      (is (= (* 64 1024) (collect-max-bytes (stdio-stderr (spawn-spec-stdio spec)))))
      (is (= 3000 (spawn-spec-grace-ms spec))))))

(test forwards-exec-signal-into-the-spawn-spec
  (multiple-value-bind (ctx subprocess) (setup)
    (let ((controller (make-abort-signal)))
      (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "")))
      (let ((result (call ctx "grep" (list "pattern" "x") :signal controller)))
        (is (eq controller (spawn-spec-signal (first (fake-subprocess-spawns subprocess)))))
        (is (not (getf result :is-error)))))))

(test reports-an-abort-fired-during-the-run-as-search-aborted
  (multiple-value-bind (ctx subprocess) (setup)
    (let ((controller (make-abort-signal)))
      (set-handler subprocess
                   (lambda (spec)
                     (declare (ignore spec))
                     (abort-signal-abort controller "timeout")
                     (run-result "" :exit-code nil :signal :sigterm)))
      (let ((result (call ctx "glob" (list "pattern" "*") :signal controller)))
        (is (getf result :is-error))
        (is (same "SEARCH_ABORTED" (getf (getf (getf result :error) :info) :code)))
        (is (search "aborted before completion" (text result)))
        (is (fake-handle-terminated (first (fake-subprocess-handles subprocess))))))))

(test skips-a-pre-aborted-registry-call-before-spawn
  (multiple-value-bind (ctx subprocess) (setup)
    (let ((controller (make-abort-signal)))
      (abort-signal-abort controller)
      (set-handler subprocess (lambda (spec) (declare (ignore spec)) (error "aborted before spawn")))
      (let ((result (call ctx "grep" (list "pattern" "x") :signal controller)))
        (is (getf result :is-error))
        (is (same "AbortError" (getf (getf (getf result :error) :info) :name)))
        (is (same +tool-aborted-before-dispatch+ (getf (getf (getf result :error) :info) :code)))
        (is (= 0 (length (fake-subprocess-spawns subprocess))))))))

(test fails-a-pre-aborted-exec-signal-before-spawn-with-search-aborted
  (multiple-value-bind (ctx subprocess) (setup)
    (let* ((controller (make-abort-signal))
           (exec (list :signal controller :name "glob" :call-id "direct-pre-abort")))
      (abort-signal-abort controller)
      (let ((condition (signalled-condition
                        (lambda () (run-ripgrep subprocess exec "glob" '("--files")
                                                1000000 3000 (* 64 1024))))))
        (is (typep condition 'search-error))
        (is (same "SEARCH_ABORTED" (search-error-code condition)))))))

(test translates-a-provider-rejection-without-claiming-the-command-never-started
  (multiple-value-bind (ctx subprocess) (setup)
    (let ((controller (make-abort-signal)))
      (set-handler subprocess
                   (lambda (spec)
                     (declare (ignore spec))
                     (abort-signal-abort controller "cancel search")
                     (reject-result (make-condition 'simple-error
                                                    :format-control "spawn ENOENT"))))
      (let ((result (call ctx "grep" (list "pattern" "x") :signal controller)))
        (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
        (is (search "subprocess failed before reporting an outcome" (text result)))
        (is (not (search "could not start" (text result))))))))

(test classifies-a-synchronous-spawn-creation-throw-as-search-failed
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (error "spawn ERR_INVALID_ARG_VALUE")))
    (let ((result (call ctx "grep" (list "pattern" "x"))))
      (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
      (is (search "could not start" (text result))))))

(test classifies-a-synchronous-spawn-creation-throw-after-an-abort-as-search-aborted
  (multiple-value-bind (ctx subprocess) (setup)
    (let ((controller (make-abort-signal)))
      (set-handler subprocess
                   (lambda (spec)
                     (declare (ignore spec))
                     (abort-signal-abort controller "timeout")
                     (error "aborted during spawn")))
      (let ((result (call ctx "glob" (list "pattern" "*") :signal controller)))
        (is (same "SEARCH_ABORTED" (getf (getf (getf result :error) :info) :code)))
        (is (search "aborted before completion" (text result)))))))

(test resolves-the-ripgrep-path-through-the-seam
  (multiple-value-bind (ctx subprocess) (setup)
    (declare (ignore ctx))
    (is (same "rg" (resolve-rg-path subprocess)))
    (setf (fake-subprocess-resolved subprocess) "/opt/rg/bin/rg")
    (is (same "/opt/rg/bin/rg" (resolve-rg-path subprocess)))))

(test reports-a-missing-ripgrep-binary-clearly
  (multiple-value-bind (ctx subprocess) (setup)
    (declare (ignore ctx))
    (setf (fake-subprocess-unresolvable subprocess) t)
    (let ((condition (signalled-condition (lambda () (resolve-rg-path subprocess)))))
      (is (typep condition 'rg-not-found-error))
      (is (search "rg" (princ-to-string condition))))))

(test rejects-when-the-subprocess-implementation-drops-a-requested-collect-stream
  (multiple-value-bind (ctx subprocess) (setup)
    (setf (fake-subprocess-drop-readers subprocess) t)
    (let ((result (call ctx "glob" (list "pattern" "*"))))
      (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
      (is (search "no collected output streams" (text result))))))

;;; ---------------------------------------------------------------------------
;;; Exit semantics and failure classification
;;; ---------------------------------------------------------------------------

(test exit-1-is-a-successful-empty-search
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code 1)))
    (let ((glob (call ctx "glob" (list "pattern" "*.nope")))
          (grep (call ctx "grep" (list "pattern" "nope"))))
      (is (not (getf glob :is-error)))
      (is (same "No files found" (text glob)))
      (is (not (getf grep :is-error)))
      (is (same "No matches found" (text grep))))))

(test a-regex-parse-error-classifies-as-search-invalid-pattern
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec)
                   (declare (ignore spec))
                   (run-result "" :exit-code 2
                               :stderr (format nil "rg: regex parse error:~%    (~%error: unclosed group"))))
    (let ((result (call ctx "grep" (list "pattern" "("))))
      (is (same "SEARCH_INVALID_PATTERN" (getf (getf (getf result :error) :info) :code)))
      (is (search "regex parse error" (text result))))))

(test a-glob-parse-error-classifies-as-search-invalid-pattern
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec)
                   (declare (ignore spec))
                   (run-result "" :exit-code 2
                               :stderr "rg: error parsing glob '[': unclosed character class")))
    (let ((result (call ctx "glob" (list "pattern" "["))))
      (is (same "SEARCH_INVALID_PATTERN" (getf (getf (getf result :error) :info) :code))))))

(test other-nonzero-exits-are-search-failed-carrying-the-stderr-excerpt
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec)
                   (declare (ignore spec))
                   (run-result "" :exit-code 2
                               :stderr "rg: missing.dir: IO error: no such file or directory")))
    (let ((result (call ctx "grep" (list "pattern" "x" "path" "missing.dir"))))
      (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
      (is (search "IO error" (text result))))))

(test a-nonzero-exit-with-empty-stderr-still-reports-the-exit-code
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code 3)))
    (let ((result (call ctx "glob" (list "pattern" "*"))))
      (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
      (is (search "exit 3" (text result))))))

(test truncated-stderr-gains-a-truncation-note
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec)
                   (declare (ignore spec))
                   (run-result "" :exit-code 2
                               :stderr "tail of diagnostics" :stderr-lossy t
                               :stderr-spill "/does/not/exist-and-never-read")))
    (let ((result (call ctx "grep" (list "pattern" "x"))))
      (is (search "tail of diagnostics [stderr truncated]" (text result))))))

(test a-signal-kill-is-search-failed
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code nil :signal :sigkill)))
    (let ((result (call ctx "grep" (list "pattern" "x"))))
      (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
      (is (search "SIGKILL" (text result))))))

(test a-null-exit-with-no-signal-is-search-failed
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code nil :signal nil)))
    (let ((result (call ctx "glob" (list "pattern" "*"))))
      (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))
      (is (search "killed by signal (unknown)" (text result))))))

;;; ---------------------------------------------------------------------------
;;; Raw output acquisition
;;; ---------------------------------------------------------------------------

(test fails-with-raw-output-overflow-when-truncated-stdout-has-a-spill-path
  (multiple-value-bind (ctx subprocess) (setup :config (list :raw-output-max-bytes 16))
    (set-handler subprocess
                 (lambda (spec)
                   (declare (ignore spec))
                   (run-result "" :stdout-lossy t :stdout-spill "/does/not/get-read")))
    (let ((result (call ctx "glob" (list "pattern" "*"))))
      (is (same "SEARCH_RAW_OUTPUT_OVERFLOW" (getf (getf (getf result :error) :info) :code)))
      (is (search "narrow pattern, path, or include" (text result))))))

(test fails-with-raw-output-overflow-when-untruncated-inline-stdout-exceeds-the-cap
  (multiple-value-bind (ctx subprocess) (setup :config (list :raw-output-max-bytes 16))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~a~%" (make-string 64 :initial-element #\x)))))
    (let ((result (call ctx "grep" (list "pattern" "x"))))
      (is (same "SEARCH_RAW_OUTPUT_OVERFLOW" (getf (getf (getf result :error) :info) :code)))
      (is (search "narrow pattern, path, or include" (text result))))))

(test fails-with-raw-output-overflow-when-truncated-stdout-has-no-spill-path
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result "" :stdout-lossy t)))
    (let ((result (call ctx "grep" (list "pattern" "x"))))
      (is (same "SEARCH_RAW_OUTPUT_OVERFLOW" (getf (getf (getf result :error) :info) :code))))))

;;; ---------------------------------------------------------------------------
;;; Cross-directory sampling
;;; ---------------------------------------------------------------------------

(test gives-every-top-level-entry-a-slot-before-any-entry-gets-a-second
  (let ((paths '("v/a" "v/b" "v/c" "v/d" "src/e" "guide/f")))
    (let ((sample (sample-across-top-level paths 3)))
      (is (same '("v/a" "src/e" "guide/f") (getf sample :items)))
      (is (= 3 (getf sample :shown)))
      (is (= 3 (getf sample :total))))
    (let ((sample (sample-across-top-level paths 5)))
      (is (same '("v/a" "v/b" "v/c" "src/e" "guide/f") (getf sample :items)))
      (is (= 3 (getf sample :shown)))
      (is (= 3 (getf sample :total))))))

(test hands-an-exhausted-entrys-remaining-slots-to-entries-that-still-have-paths
  (let ((sample (sample-across-top-level '("solo/a" "many/b" "many/c" "many/d") 3)))
    (is (same '("solo/a" "many/b" "many/c") (getf sample :items)))
    (is (= 2 (getf sample :shown)))
    (is (= 2 (getf sample :total)))))

(test does-not-rescan-exhausted-entries-while-filling-a-skewed-page
  (let* ((singleton-count 12500)
         (paths (append (loop for index from 0 below singleton-count
                              collect (format nil "group-~d/only" index))
                        (loop for index from 0 below singleton-count
                              collect (format nil "late/~d" index))))
         (sample (sample-across-top-level paths (1- (length paths)))))
    (is (= (1+ singleton-count) (getf sample :shown)))
    (is (= (1+ singleton-count) (getf sample :total)))
    (is (= (1- (length paths)) (length (getf sample :items))))))

(test reports-the-entries-it-could-not-reach-when-the-page-is-smaller-than-the-top-level
  (let ((sample (sample-across-top-level '("a/1" "b/1" "c/1" "d/1") 2)))
    (is (same '("a/1" "b/1") (getf sample :items)))
    (is (= 2 (getf sample :shown)))
    (is (= 4 (getf sample :total)))))

(test groups-an-absolute-path-by-its-first-real-name
  (let ((sample (sample-across-top-level '("/out/a" "/out/b" "/away/c" "/away/d") 2)))
    (is (same '("/out/a" "/away/c") (getf sample :items)))
    (is (= 2 (getf sample :shown)))
    (is (= 2 (getf sample :total)))))

(test reproduces-the-modification-time-ordered-head-for-a-flat-result
  (let ((sample (sample-across-top-level '("a.ts" "b.ts" "c.ts") 2)))
    (is (same '("a.ts" "b.ts") (getf sample :items)))
    (is (= 2 (getf sample :shown)))
    (is (= 3 (getf sample :total)))))

(test groups-paths-relative-to-an-explicit-search-root
  (let ((sample (sample-across-top-level
                 '("workspace/vendor/a.ts" "workspace/vendor/b.ts"
                   "workspace/source/c.ts" "workspace/guides/d.md")
                 3 "workspace")))
    (is (same '("workspace/vendor/a.ts" "workspace/source/c.ts" "workspace/guides/d.md")
               (getf sample :items)))
    (is (= 3 (getf sample :shown)))
    (is (= 3 (getf sample :total))))
  (let ((sample (sample-across-top-level '("./vendor/a.ts" "./src/b.ts") 2 ".")))
    (is (same '("./vendor/a.ts" "./src/b.ts") (getf sample :items))))
  (let ((sample (sample-across-top-level '("/vendor/a.ts" "/src/b.ts") 2 "/")))
    (is (same '("/vendor/a.ts" "/src/b.ts") (getf sample :items))))
  (let ((rooted '("root/a/one" "root/a/two" "root/b/three")))
    (let ((sample (sample-across-top-level rooted 2 "root")))
      (is (same (list (first rooted) (third rooted)) (getf sample :items)))
      (is (= 2 (getf sample :shown)))
      (is (= 2 (getf sample :total)))))
  (let ((sample (sample-across-top-level '("other/a.ts") 1 "src")))
    (is (same '("other/a.ts") (getf sample :items)))
    (is (= 1 (getf sample :shown)))
    (is (= 1 (getf sample :total))))
  (let ((sample (sample-across-top-level '("src") 1 "src")))
    (is (same '("src") (getf sample :items)))
    (is (= 1 (getf sample :shown)))
    (is (= 1 (getf sample :total)))))

(test treats-posix-backslashes-as-filename-characters
  (let ((sample (sample-across-top-level '("old\\one" "old\\two" "src/a") 2)))
    (is (same '("old\\one" "old\\two") (getf sample :items)))
    (is (= 2 (getf sample :shown)))
    (is (= 3 (getf sample :total)))))

(test handles-more-top-level-groups-than-the-argument-limit
  (let* ((paths (loop for index from 0 below 125000
                      collect (format nil "dir-~d/file.txt" index)))
         (sample (sample-across-top-level paths 100)))
    (is (= 100 (getf sample :shown)))
    (is (= 125000 (getf sample :total)))))

;;; ---------------------------------------------------------------------------
;;; glob results
;;; ---------------------------------------------------------------------------

(test glob-lists-workdir-relative-paths
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "/sessions/s1/src/a.ts~%/elsewhere/b.ts~%rel/c.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*")
                        :agent (make-fake-agent "session-1" :cwd "/sessions/s1"))))
      (is (not (getf result :is-error)))
      (is (same (list "root" "." "paths" (vector "src/a.ts" "/elsewhere/b.ts" "rel/c.ts"))
                 (getf result :value)))
      (is (same (format nil "src/a.ts~%/elsewhere/b.ts~%rel/c.ts") (text result))))))

(test glob-validates-arguments
  (multiple-value-bind (ctx subprocess) (setup)
    (declare (ignore subprocess))
    (is (search "pattern must be a non-empty string"
                (text (call ctx "glob" (list "pattern" "  ")))))
    (is (search "path must be a non-empty string"
                (text (call ctx "glob" (list "pattern" "*" "path" " ")))))))

(test glob-threads-a-valid-path-through-to-the-spawn
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "sub/a.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*.ts" "path" "sub"))))
      (is (not (getf result :is-error)))
      (is (same (coerce (append (list "rg" "--no-config" "--files" "--glob=*.ts"
                                      "--sort=modified" "--no-ignore" "--hidden")
                                +vcs-exclude-argv+
                                (list "--" "sub"))
                        'vector)
                 (spawn-spec-argv (first (fake-subprocess-spawns subprocess))))))))

(test glob-caps-and-saves-the-full-sorted-list
  (multiple-value-bind (ctx subprocess spill) (setup :config (list :glob-max-results 2) :spill t)
    (host:context-on
     ctx 'tools/post-execute
     (lambda (exec result next)
       (declare (ignore exec result next))
       (list :kind :accept
             :additional-contexts
             (vector (create-user-message
                      (vector (list :type :text :text "glob context"))
                      (list :kind :plugin :plugin "test"))))))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%c.ts~%d.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*.ts")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (list "root" "." "paths" (vector "a.ts" "b.ts" "c.ts" "d.ts"))
                 (getf result :value)))
      (is (same (format nil "a.ts~%b.ts~%~%(Showing 2 of 4 paths. Full sorted result stored at: /spill/glob-results.txt. Use the fake retrieval hint.)")
                 (text result)))
      (is (= 1 (length (fake-spill-saves spill))))
      (let ((save (first (fake-spill-saves spill))))
        (is (same '("session-1") (list (getf (getf save :owner) :session-id))))
        (is (same "glob" (getf (getf save :source) :tool-name)))
        (is (same "result" (getf (getf save :source) :label)))
        (is (same "glob-results.txt" (getf save :suggested-name)))
        (is (same (format nil "a.ts~%b.ts~%c.ts~%d.ts") (getf save :content)))
        (is (stringp (getf (getf save :source) :call-id))))
      (is (same '("glob context") (context-texts result))))))

(test glob-samples-an-over-cap-result-across-top-level-entries
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 3))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       '("vendor/a.ts" "vendor/b.ts" "vendor/c.ts"
                                         "src/d.ts" "guide/e.md" "top.txt")))))
    (let ((result (call ctx "glob" (list "pattern" "*")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (same (concatenate
                  'string
                  (format nil "~{~a~^~%~}" '("vendor/a.ts" "src/d.ts" "guide/e.md"))
                  (format nil "~%~%(Showing 3 of 6 paths, sampled across 3 of the 4 top-level entries this pattern matched instead of taken in modification-time order. Narrow path to inspect a specific subtree. The complete result could not be saved; narrow pattern or path to see more.)"))
                 (text result))))))

(test glob-keeps-the-modification-time-head-when-over-cap-sampling-is-disabled
  (multiple-value-bind (ctx subprocess)
      (setup :config (list :glob-max-results 3 :sample-over-cap-glob-results nil))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       '("vendor/a.ts" "vendor/b.ts" "vendor/c.ts"
                                         "src/d.ts" "guide/e.md")))))
    (is (same (concatenate
                'string
                (format nil "~{~a~^~%~}" '("vendor/a.ts" "vendor/b.ts" "vendor/c.ts"))
                (format nil "~%~%(Showing 3 of 5 paths. The complete result could not be saved; narrow pattern or path to see more.)"))
               (text (call ctx "glob" (list "pattern" "*")
                           :agent (make-fake-agent "session-1" :cwd "/w")))))))

(test glob-samples-relative-to-the-explicit-search-root
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 3))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       '("workspace/vendor/a.ts" "workspace/vendor/b.ts"
                                         "workspace/source/c.ts" "workspace/guides/d.md")))))
    (let ((result (call ctx "glob" (list "pattern" "*" "path" "workspace")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (search (format nil "~{~a~^~%~}"
                          '("workspace/vendor/a.ts" "workspace/source/c.ts" "workspace/guides/d.md"))
                  (text result)))
      (is (search "sampled across 3 of the 3 top-level entries" (text result))))))

(test glob-samples-relative-to-an-absolute-search-root-after-display-conversion
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 3))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       '("/w/workspace/vendor/a.ts" "/w/workspace/vendor/b.ts"
                                         "/w/workspace/source/c.ts" "/w/workspace/guides/d.md")))))
    (let ((result (call ctx "glob" (list "pattern" "*" "path" "/w/workspace")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (search (format nil "~{~a~^~%~}"
                          '("workspace/vendor/a.ts" "workspace/source/c.ts" "workspace/guides/d.md"))
                  (text result)))
      (is (search "sampled across 3 of the 3 top-level entries" (text result))))))

(test glob-drops-the-narrowing-hint-when-the-sample-reaches-every-top-level-entry
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 3))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       '("vendor/a.ts" "vendor/b.ts" "vendor/c.ts" "src/d.ts")))))
    (is (same (concatenate
                'string
                (format nil "~{~a~^~%~}" '("vendor/a.ts" "vendor/b.ts" "src/d.ts"))
                (format nil "~%~%(Showing 3 of 4 paths, sampled across 2 of the 2 top-level entries this pattern matched instead of taken in modification-time order. The complete result could not be saved; narrow pattern or path to see more.)"))
               (text (call ctx "glob" (list "pattern" "*")
                           :agent (make-fake-agent "session-1" :cwd "/w")))))))

(test glob-keeps-modification-time-order-when-the-whole-result-fits
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 4))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "vendor/a.ts~%vendor/b.ts~%src/c.ts~%"))))
    (is (same (format nil "vendor/a.ts~%vendor/b.ts~%src/c.ts")
               (text (call ctx "glob" (list "pattern" "*")
                           :agent (make-fake-agent "session-1" :cwd "/w")))))))

(test glob-keeps-the-plain-footer-for-a-flat-result
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 2))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%c.ts~%"))))
    (is (same (format nil "a.ts~%b.ts~%~%(Showing 2 of 3 paths. The complete result could not be saved; narrow pattern or path to see more.)")
               (text (call ctx "glob" (list "pattern" "*")
                           :agent (make-fake-agent "session-1" :cwd "/w")))))))

(test glob-does-not-create-a-spill-file-when-the-result-fits-inline
  (multiple-value-bind (ctx subprocess spill) (setup :spill t)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (same (format nil "a.ts~%b.ts") (text result)))
      (is (= 0 (length (fake-spill-saves spill)))))))

(test glob-preserves-a-downstream-canonical-value-replacement
  (multiple-value-bind (ctx subprocess spill)
      (setup :config (list :glob-max-results 1) :spill t)
    (host:context-on
     ctx 'tools/post-execute
     (lambda (exec result next)
       (declare (ignore exec result next))
       (list :kind :accept
             :value (list "root" "." "paths" (vector "replacement-a.ts" "replacement-b.ts")))))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "old-a.ts~%old-b.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*.ts")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (list "root" "." "paths" (vector "replacement-a.ts" "replacement-b.ts"))
                 (getf result :value)))
      (is (search "replacement-a.ts" (text result)))
      (is (not (search "old-a.ts" (text result))))
      (is (= 0 (length (fake-spill-saves spill)))))))

(test glob-keeps-the-full-nested-code-value-without-a-top-level-spill
  (multiple-value-bind (ctx subprocess spill)
      (setup :config (list :glob-max-results 2) :spill t)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%c.ts~%d.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*.ts")
                        :agent (make-fake-agent "session-1" :cwd "/w")
                        :parent :run-code)))
      (is (not (getf result :is-error)))
      (is (same (list "root" "." "paths" (vector "a.ts" "b.ts" "c.ts" "d.ts"))
                 (getf result :value)))
      (is (same (format nil "a.ts~%b.ts~%~%(Showing 2 of 4 paths. The complete result could not be saved; narrow pattern or path to see more.)")
                 (text result)))
      (is (= 0 (length (fake-spill-saves spill)))))))

(test glob-keeps-the-inline-page-when-no-spill-backend-is-loaded
  (multiple-value-bind (ctx subprocess spill) (setup :config (list :glob-max-results 1))
    (declare (ignore spill))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (format nil "a.ts~%~%(Showing 1 of 2 paths. The complete result could not be saved; narrow pattern or path to see more.)")
                 (text result))))))

(test glob-keeps-the-inline-page-when-savetext-fails
  (multiple-value-bind (ctx subprocess spill) (setup :config (list :glob-max-results 1) :spill t)
    (setf (fake-spill-fail-with spill)
          (make-condition 'simple-error :format-control "disk full"))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (format nil "a.ts~%~%(Showing 1 of 2 paths. The complete result could not be saved; narrow pattern or path to see more.)")
                 (text result))))))

(test glob-keeps-the-inline-page-when-there-is-no-session-owner
  (multiple-value-bind (ctx subprocess spill) (setup :config (list :glob-max-results 1) :spill t)
    (declare (ignore spill))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*"))))
      (is (not (getf result :is-error)))
      (is (same (format nil "a.ts~%~%(Showing 1 of 2 paths. The complete result could not be saved; narrow pattern or path to see more.)")
                 (text result))))))

;;; ---------------------------------------------------------------------------
;;; grep results
;;; ---------------------------------------------------------------------------

(test grep-groups-matches-by-file-with-line-numbers
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       (list (json-stringify (list "type" "begin" "data" (list "path" (list "text" "a.ts"))))
                                             (match-line "a.ts" 3 (format nil "const x = 1~%"))
                                             (match-line "a.ts" 9 (format nil "const y = 2~%"))
                                             (json-stringify (list "type" "end" "data" (list "path" (list "text" "a.ts"))))
                                             (match-line "b.ts" 1 "const z = 3")
                                             (json-stringify (list "type" "summary" "data" +empty-object+))
                                             "")))))
    (let ((result (call ctx "grep" (list "pattern" "const"))))
      (is (not (getf result :is-error)))
      (is (same (list "matches" (vector
                                  (make-grep-match "a.ts" 3 "const x = 1")
                                  (make-grep-match "a.ts" 9 "const y = 2")
                                  (make-grep-match "b.ts" 1 "const z = 3")))
                 (getf result :value)))
      (is (same (format nil "Found 3 matches~%~%a.ts~%Line 3: const x = 1~%Line 9: const y = 2~%~%b.ts~%Line 1: const z = 3")
                 (text result))))))

(test grep-reports-a-single-match-in-the-singular
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec))
                              (run-result (format nil "~a~%" (match-line "a.ts" 1 "hit")))))
    (is (same (format nil "Found 1 match~%~%a.ts~%Line 1: hit")
               (text (call ctx "grep" (list "pattern" "hit")))))))

(test grep-relativizes-absolute-match-paths-against-the-resolved-workdir
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec))
                              (run-result (format nil "~a~%" (match-line "/sessions/s1/deep/a.ts" 2 "hit")))))
    (let ((result (call ctx "grep" (list "pattern" "hit" "path" "/sessions/s1")
                        :agent (make-fake-agent "session-1" :cwd "/sessions/s1"))))
      (is (search (format nil "deep/a.ts~%Line 2: hit") (text result))))))

(test grep-previews-a-long-matched-line-preserving-utf-8
  (multiple-value-bind (ctx subprocess) (setup :config (list :grep-max-line-bytes 7))
    (set-handler subprocess (lambda (spec) (declare (ignore spec))
                              (run-result (format nil "~a~%" (match-line "a.txt" 1 "aéaéaéaé")))))
    (let ((result (call ctx "grep" (list "pattern" "a"))))
      (is (not (getf result :is-error)))
      (is (same (list "matches" (vector (make-grep-match "a.txt" 1 "aéaéaéaé")))
                 (getf result :value)))
      (is (search "Line 1: aéaéa (line truncated)" (text result))))))

(test grep-renders-a-non-utf-8-line-as-a-placeholder
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result
                    (format nil "~a~%"
                            (json-stringify (list "type" "match"
                                                  "data" (list "path" (list "text" "bin.dat")
                                                               "lines" (list "bytes" "AAECww==")
                                                               "line_number" 4)))))))
    (is (search "Line 4: (line is not valid UTF-8)"
                (text (call ctx "grep" (list "pattern" "x")))))))

(test grep-strips-a-crlf-terminator
  (let ((matches (parse-grep-matches (format nil "~a~%" (match-line "a.txt" 1 (format nil "windows line~c~%" #\Return))))))
    (is (same "windows line" (grep-match-line (first matches))))))

(test grep-caps-and-spills-the-full-formatted-match-list
  (multiple-value-bind (ctx subprocess spill) (setup :config (list :grep-max-matches 2) :spill t)
    (host:context-on
     ctx 'tools/post-execute
     (lambda (exec result next)
       (declare (ignore exec result next))
       (list :kind :accept
             :additional-contexts
             (vector (create-user-message
                      (vector (list :type :text :text "grep context"))
                      (list :kind :plugin :plugin "test"))))))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       (list (match-line "a.ts" 1 "one")
                                             (match-line "a.ts" 2 "two")
                                             (match-line "b.ts" 3 "three")
                                             "")))))
    (let ((result (call ctx "grep" (list "pattern" "e")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (same (list "matches" (vector
                                  (make-grep-match "a.ts" 1 "one")
                                  (make-grep-match "a.ts" 2 "two")
                                  (make-grep-match "b.ts" 3 "three")))
                 (getf result :value)))
      (is (same (format nil "Found 2 of 3 matches~%~%a.ts~%Line 1: one~%Line 2: two~%~%(Full grep result stored at: /spill/grep-results.txt. Use the fake retrieval hint.)")
                 (text result)))
      (let ((save (first (fake-spill-saves spill))))
        (is (same "grep" (getf (getf save :source) :tool-name)))
        (is (same "grep-results.txt" (getf save :suggested-name)))
        (is (same (format nil "Found 3 matches~%~%a.ts~%Line 1: one~%Line 2: two~%~%b.ts~%Line 3: three")
                   (getf save :content))))
      (is (same '("grep context") (context-texts result))))))

(test grep-preserves-a-downstream-canonical-value-replacement
  (multiple-value-bind (ctx subprocess spill)
      (setup :config (list :grep-max-matches 1) :spill t)
    (host:context-on
     ctx 'tools/post-execute
     (lambda (exec result next)
       (declare (ignore exec result next))
       (list :kind :accept
             :value (list "matches" (vector (make-grep-match "replacement.ts" 7 "first")
                                            (make-grep-match "replacement.ts" 8 "second"))))))
    (set-handler subprocess (lambda (spec) (declare (ignore spec))
                              (run-result (format nil "~a~%" (match-line "old.ts" 1 "old")))))
    (let ((result (call ctx "grep" (list "pattern" "old")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (list "matches" (vector (make-grep-match "replacement.ts" 7 "first")
                                         (make-grep-match "replacement.ts" 8 "second")))
                 (getf result :value)))
      (is (search "replacement.ts" (text result)))
      (is (not (search "old.ts" (text result))))
      (is (= 0 (length (fake-spill-saves spill)))))))

(test grep-keeps-every-nested-code-match-in-the-value-without-a-top-level-spill
  (multiple-value-bind (ctx subprocess spill)
      (setup :config (list :grep-max-matches 1) :spill t)
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~a~%~a~%"
                                       (match-line "a.ts" 1 "one")
                                       (match-line "b.ts" 2 "two")))))
    (let ((result (call ctx "grep" (list "pattern" "o")
                        :agent (make-fake-agent "session-1" :cwd "/w")
                        :parent :run-code)))
      (is (not (getf result :is-error)))
      (is (same (list "matches" (vector (make-grep-match "a.ts" 1 "one")
                                         (make-grep-match "b.ts" 2 "two")))
                 (getf result :value)))
      (is (same (format nil "Found 1 of 2 matches~%~%a.ts~%Line 1: one~%~%(The complete result could not be saved; narrow pattern, path, or include to see more.)")
                 (text result)))
      (is (= 0 (length (fake-spill-saves spill)))))))

(test grep-reports-the-unsaved-remainder-when-capped-with-no-spill-backend
  (multiple-value-bind (ctx subprocess) (setup :config (list :grep-max-matches 1))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~a~%~a~%"
                                       (match-line "a.ts" 1 "one")
                                       (match-line "a.ts" 2 "two")))))
    (let ((result (call ctx "grep" (list "pattern" "o")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (format nil "Found 1 of 2 matches~%~%a.ts~%Line 1: one~%~%(The complete result could not be saved; narrow pattern, path, or include to see more.)")
                 (text result))))))

(test grep-validates-arguments
  (multiple-value-bind (ctx subprocess) (setup)
    (declare (ignore subprocess))
    (is (search "pattern must be a non-empty string" (text (call ctx "grep" (list "pattern" "")))))
    (is (search "path must be a non-empty string" (text (call ctx "grep" (list "pattern" "x" "path" "  ")))))
    (is (search "include must be a non-empty glob" (text (call ctx "grep" (list "pattern" "x" "include" "  ")))))
    (is (search "negated patterns" (text (call ctx "grep" (list "pattern" "x" "include" "!*.ts")))))
    (is (search "comma-separated list" (text (call ctx "grep" (list "pattern" "x" "include" "*.ts,*.js")))))))

(test grep-accepts-a-whitespace-only-pattern-and-brace-alternation
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code 1)))
    (let ((result (call ctx "grep" (list "pattern" "  " "include" "*.{ts,tsx}"))))
      (is (not (getf result :is-error))))))

;;; ---------------------------------------------------------------------------
;;; rg --json transport failures
;;; ---------------------------------------------------------------------------

(test grep-classifies-malformed-transport-lines-as-search-failed
  (dolist (line (list "not json at all"
                      "42"
                      (json-stringify (list "type" "match"))
                      (json-stringify (list "type" "match" "data" (list "path" (list) "lines" (list "text" "x") "line_number" 1)))
                      (json-stringify (list "type" "match" "data" (list "path" "a.ts" "lines" (list "text" "x") "line_number" 1)))
                      (json-stringify (list "type" "match" "data" (list "path" (list "text" "a.ts") "lines" (list "text" "x"))))
                      (json-stringify (list "type" "match" "data" (list "path" (list "text" "a.ts") "line_number" 1)))
                      (json-stringify (list "type" "match" "data" (list "path" (list "text" "a.ts") "lines" (list) "line_number" 1)))))
    (multiple-value-bind (ctx subprocess) (setup)
      (set-handler subprocess (lambda (spec) (declare (ignore spec))
                                (run-result (format nil "~a~%" line))))
      (let ((result (call ctx "grep" (list "pattern" "x"))))
        (is (getf result :is-error))
        (is (same "search-error" (getf (getf (getf result :error) :info) :name)))
        (is (same "SEARCH_FAILED" (getf (getf (getf result :error) :info) :code)))))))

;;; ---------------------------------------------------------------------------
;;; The no-background-job invariant
;;; ---------------------------------------------------------------------------

(test settles-every-spawned-search-handle
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%"))))
    (call ctx "glob" (list "pattern" "*"))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result "" :exit-code 2 :stderr "boom")))
    (call ctx "grep" (list "pattern" "x"))
    (is (= 2 (length (fake-subprocess-spawns subprocess))))
    (is (every #'fake-handle-settled (fake-subprocess-handles subprocess)))))

;;; ---------------------------------------------------------------------------
;;; Presentation
;;; ---------------------------------------------------------------------------

(test glob-titles-carry-the-pattern-and-optional-root
  (let ((call-view (present-glob-call (list "pattern" "**/*.ts"))))
    (is (same :generic (getf call-view :card)))
    (is (same "Glob **/*.ts" (getf call-view :title)))
    (is (eq :search (getf call-view :kind))))
  (is (same "Glob *.md in docs" (getf (present-glob-call (list "pattern" "*.md" "path" "docs")) :title))))

(test grep-titles-carry-the-pattern-target-and-include-filter
  (let ((call-view (present-grep-call (list "pattern" "todo"))))
    (is (same :generic (getf call-view :card)))
    (is (same "Grep todo" (getf call-view :title)))
    (is (eq :search (getf call-view :kind))))
  (is (same "Grep todo in src (*.ts)"
             (getf (present-grep-call (list "pattern" "todo" "path" "src" "include" "*.ts")) :title))))

(test grep-projects-a-search-card-from-a-real-execute
  (multiple-value-bind (ctx subprocess) (setup :config (list :grep-max-matches 2))
    (set-handler subprocess
                 (lambda (spec) (declare (ignore spec))
                   (run-result (format nil "~{~a~^~%~}"
                                       (list (match-line "a.ts" 1 "one")
                                             (match-line "a.ts" 2 "two")
                                             (match-line "b.ts" 3 "three")
                                             "")))))
    (let ((result (call ctx "grep" (list "pattern" "e")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (list "shape" "matches"
                       "files" (vector (list "path" "a.ts"
                                             "matches" (vector (list "lineNumber" 1 "line" "one")
                                                               (list "lineNumber" 2 "line" "two"))))
                       "truncated" t "total" 3)
                 (getf result :meta)))
      (is (same (list :card :search :shape :matches
                       :files (vector (list "path" "a.ts"
                                            "matches" (vector (list "lineNumber" 1 "line" "one")
                                                              (list "lineNumber" 2 "line" "two"))))
                       :truncated t :total 3)
                 (present-grep-result (list "pattern" "e") result))))))

(test glob-projects-a-search-card-from-a-real-execute
  (multiple-value-bind (ctx subprocess) (setup :config (list :glob-max-results 2))
    (set-handler subprocess (lambda (spec) (declare (ignore spec)) (run-result (format nil "a.ts~%b.ts~%c.ts~%"))))
    (let ((result (call ctx "glob" (list "pattern" "*.ts")
                        :agent (make-fake-agent "session-1" :cwd "/w"))))
      (is (not (getf result :is-error)))
      (is (same (list "shape" "paths" "paths" (vector "a.ts" "b.ts") "truncated" t "total" 3)
                 (getf result :meta)))
      (is (same (list :card :search :shape :paths :paths (vector "a.ts" "b.ts")
                       :truncated t :total 3)
                 (present-glob-result (list "pattern" "*.ts") result))))))

(test nested-code-dispatch-computes-no-meta
  (multiple-value-bind (ctx subprocess) (setup)
    (set-handler subprocess (lambda (spec) (declare (ignore spec))
                              (run-result (format nil "~a~%" (match-line "a.ts" 1 "one")))))
    (let ((result (call ctx "grep" (list "pattern" "o")
                        :agent (make-fake-agent "session-1" :cwd "/w")
                        :parent :run-code)))
      (is (not (getf result :is-error)))
      (is (not (member :meta result)))
      (is (null (present-grep-result (list "pattern" "o") result))))))

(test present-result-returns-undefined-for-a-failed-result-and-the-other-shape
  (let ((error-result (list :content (vector (list :type :text :text "boom")) :is-error t)))
    (is (null (present-grep-result (list "pattern" "x") error-result)))
    (is (null (present-glob-result (list "pattern" "*") error-result))))
  (let ((paths-result (list :content (vector) :is-error nil
                            :meta (list "shape" "paths" "paths" (vector "a.ts")
                                        "truncated" nil "total" 1)))
        (matches-result (list :content (vector) :is-error nil
                              :meta (list "shape" "matches" "files" (vector)
                                          "truncated" nil "total" 0))))
    (is (null (present-grep-result (list "pattern" "x") paths-result)))
    (is (null (present-glob-result (list "pattern" "*") matches-result)))))

(test present-result-falls-back-to-the-generic-card-on-malformed-replayed-meta
  (is (null (present-grep-result
             (list "pattern" "x")
             (list :content (vector) :is-error nil
                   :meta (list "shape" "matches" "files" "nope" "truncated" nil "total" 0)))))
  (is (null (present-glob-result
             (list "pattern" "*")
             (list :content (vector) :is-error nil :meta 42)))))

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(test to-workdir-relative-maps-inside-workdir-absolutes-and-passes-the-rest-through
  (is (same "a/b.ts" (to-workdir-relative "/w/a/b.ts" "/w")))
  (is (same "." (to-workdir-relative "/w" "/w")))
  (is (same "/other/b.ts" (to-workdir-relative "/other/b.ts" "/w")))
  (is (same "/w-sibling/b.ts" (to-workdir-relative "/w-sibling/b.ts" "/w")))
  (is (same "rel/b.ts" (to-workdir-relative "rel/b.ts" "/w")))
  (is (same "/w/../up.ts" (to-workdir-relative "/w/../up.ts" "/w"))))

(test preview-line-keeps-a-within-budget-line-untouched
  (is (same "short" (preview-line "short" 100))))

(test format-grep-matches-groups-by-first-seen-file-order
  (is (same (format nil "b.ts~%Line 2: x~%Line 5: z~%~%a.ts~%Line 1: y")
             (format-grep-matches (vector (make-grep-match "b.ts" 2 "x")
                                          (make-grep-match "a.ts" 1 "y")
                                          (make-grep-match "b.ts" 5 "z"))))))

;;; ---------------------------------------------------------------------------
;;; Scope-aware search guidance
;;; ---------------------------------------------------------------------------

(defparameter +original-glob-guidance+
  (concatenate 'string
               "Use the glob tool — not shell find — to discover files by path pattern. A pattern with no \"/\" matches basenames at any depth, so \"*\" matches every file in the tree rather than its top level. "
               "Results are files only, never directories, and include hidden and ignored files: a result that fits comes back in modification-time order, while a larger one is sampled across top-level entries, so it spans the tree instead of one subtree.")
  "The glob guidance a both-visible assembly renders, verbatim.")

(defparameter +original-grep-guidance+
  "Use the grep tool — not shell grep or rg — to search file contents. Use read on a matched file when you need surrounding context."
  "The grep guidance a read-visible assembly renders, verbatim.")

(defparameter +grep-guidance-bare+
  "Use the grep tool — not shell grep or rg — to search file contents."
  "The grep guidance an assembly without a visible read tool renders, verbatim.")

(defun with-persona (&rest sections)
  "The default persona followed by SECTIONS, joined with blank lines."
  (format nil "~{~a~^~%~%~}" (cons "You are an AI agent powered by DeepSeek Harness." sections)))

(defun mint-guidance-scope (ctx)
  "Mint a scope under CTX resolving the tool registry and the prompt registry.

Answers (VALUES KEY SCOPE-CONTEXT)."
  (let ((key (list :agent "search-guidance"))
        (scope-ctx nil))
    (host:context-inject
     ctx (list +tool-runtime-service-name+ +system-prompt-service-name+)
     (lambda (inner config)
       (declare (ignore config))
       (setf scope-ctx (scope-ctx (create-scope inner key)))))
    (values key scope-ctx)))

(test renders-only-visible-search-guidance
  (dolist (allow '(() ("glob") ("grep") ("glob" "grep")))
    (multiple-value-bind (ctx subprocess spill fiber) (setup)
      (declare (ignore subprocess spill fiber))
      (multiple-value-bind (key scope-ctx) (mint-guidance-scope ctx)
        (tool-runtime-restrict (registry-of ctx) scope-ctx (list :allow allow))
        (let* ((assembly (system-prompt-assemble (prompts-of ctx) ctx (list :scope key)))
               (expected (apply #'with-persona
                                (loop for name in allow
                                      collect (if (equal name "glob")
                                                  +original-glob-guidance+
                                                  +grep-guidance-bare+)))))
          (is (same (sort (copy-list allow) #'string<)
                     (sort (map 'list (lambda (tool) (getf tool :name))
                                (getf assembly :tools))
                           #'string<)))
          (is (same expected (render-prompt assembly))))))))

(test reuses-the-unchanged-grep-paragraph-when-read-is-visible
  (multiple-value-bind (ctx subprocess spill fiber) (setup)
    (declare (ignore subprocess spill fiber))
    (tool-runtime-register
     (registry-of ctx) ctx
     (define-tool (list :name "read" :description "read fixture" :parameters +empty-object+
                        :output (list :schema (list "type" "string")
                                      :render (lambda (args value)
                                                (declare (ignore args))
                                                (vector (list :type :text :text value))))
                        :execute (lambda (args exec) (declare (ignore args exec)) ""))))
    (multiple-value-bind (key scope-ctx) (mint-guidance-scope ctx)
      (is (same (with-persona +original-glob-guidance+ +original-grep-guidance+)
                 (render-prompt (system-prompt-assemble (prompts-of ctx) ctx (list :scope key)))))
      (tool-runtime-restrict (registry-of ctx) scope-ctx (list :deny '("read")))
      (let ((without-read (concatenate 'string
                                       "Use the grep tool — not shell grep or rg — to search file contents.")))
        (is (same (with-persona +original-glob-guidance+ without-read)
                   (render-prompt (system-prompt-assemble (prompts-of ctx) ctx (list :scope key)))))))))
