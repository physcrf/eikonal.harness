;;;; search-core.lisp --- the shared execution plumbing for the search tools
;;;;
;;;; Port of `fs/tool-fs-search/src/search-core.ts'.  One spawn helper runs the
;;;; ripgrep binary through `ctx.subprocess' with a plain argv vector and returns
;;;; complete raw stdout, the best-effort formatted-result spill handoff, and the
;;;; workdir-relative path display.  Both tools execute as ordinary foreground
;;;; spawns, never through `ctx.shell' and never as a model-visible background
;;;; task.
;;;;
;;;; The one external dependency, and how this port reaches it
;;;;
;;;;   Upstream imports the `@vscode/ripgrep' npm package, which ships a platform
;;;;   `rg' binary, and that package's absolute path is the executable.  This port
;;;;   does not vendor a binary and does not reproduce upstream's binary-download
;;;;   or version logic: it resolves the system's own `rg' from PATH through the
;;;;   subprocess seam's SUBPROCESS-RESOLVE-EXECUTABLE, exactly as
;;;;   `shell/bash-local' resolves `bash'.  The resolver is the seam's own
;;;;   executable lookup, run in the provider's execution world against the same
;;;;   scrubbed PATH a child would get.
;;;;
;;;;   The cost is a deployment requirement upstream does not have: a composition
;;;;   without `rg' on PATH fails where upstream's bundled copy would not.  It
;;;;   fails with RG-NOT-FOUND-ERROR naming the binary, not with a confusing spawn
;;;;   error, because the resolution is attempted (and classified) before any
;;;;   spawn.
;;;;
;;;;   Upstream's `resolveRgPath' also prefers an executable sidecar under a
;;;;   single-file runtime and rewrites an Electron ASAR path; both are
;;;;   package-layout answers this port has no counterpart for, and their specs
;;;;   (`rg-path.spec.ts', `rg-sidecar.spec.ts') are not ported.  Its process-wide
;;;;   memoized promise is not reproduced either: each search resolves through the
;;;;   seam, so a resolution failure fails every call exactly as the memoized
;;;;   rejection would.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A spawn outcome and the completed run are plists
;;;;     `SubprocessOutcome' is `(:exit-code N :signal KEYWORD)', and the answer is
;;;;     `(:stdout TEXT :no-matches BOOL :workdir TEXT)'.
;;;;   A promise is its value, and a rejection is a condition
;;;;     `await resolveRgPath()' is a call, `handle.done' is a blocking read, and a
;;;;     rejection is caught with HANDLER-CASE.
;;;;   `process.cwd()' is the working directory without its trailing separator
;;;;     UIOP hands back a directory pathname whose namestring ends in a separator.
;;;;   The `stderr.spillPath' member is never read
;;;;     The tools request no stderr spill file, so the collector answers none; the
;;;;     field is not even carried onto the excerpt.

(in-package #:eikonal.harness.fs.tool-fs-search)

(alexandria:define-constant +raw-output-max-bytes+ 20000000
  :test #'equalp
  :documentation "Default cap on the complete raw ripgrep stdout the tools will parse.")

(alexandria:define-constant +search-timeout-ms+ 30000
  :test #'equalp
  :documentation "Default cooperative tool-call timeout budget in milliseconds.")

(defparameter +search-stderr-max-bytes+ (* 64 1024)
  "Default cap in bytes on the retained stderr diagnostic tail of one run.")

(alexandria:define-constant +search-grace-ms+ 3000
  :test #'equalp
  :documentation "Default terminate grace period for a search process, in milliseconds.")

(alexandria:define-constant +search-meta-max-bytes+ 65536
  :test #'equalp
  :documentation "Default cap in bytes on one search's serialized presentation metadata.")

(alexandria:define-constant +rg-binary-name+ "rg"
  :test #'equalp
  :documentation "The ripgrep executable this port resolves from PATH.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The characters a blank argument is trimmed of, the original's `trim()'.")

(alexandria:define-constant +raw-output-narrow-hint+ "narrow pattern, path, or include and retry"
  :test #'equalp
  :documentation "The recovery sentence an over-cap search appends, verbatim.")

;;; ---------------------------------------------------------------------------
;;; Small string helpers
;;; ---------------------------------------------------------------------------

(defun %split-lines (text)
  "TEXT split on newlines, keeping empty fields, the original's `split('\\n')'."
  (let ((lines '())
        (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) #\Newline)
            do (push (subseq text start index) lines)
               (setf start (1+ index)))
    (push (subseq text start) lines)
    (nreverse lines)))

(defun %utf8-length (string)
  "STRING's length in UTF-8 octets, the original's `Buffer.byteLength(…, 'utf8')'."
  (length (sb-ext:string-to-octets string :external-format :utf-8)))

(defun %current-directory ()
  "The working directory, as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun %agent-cwd (exec)
  "EXEC's calling agent's session cwd, or NIL, the original's `exec.agent?.session.header.cwd'."
  (let ((agent (execution-agent exec)))
    (when agent
      (session-header-cwd (session-header (agent-session agent))))))

;;; ---------------------------------------------------------------------------
;;; Resolving the ripgrep binary
;;; ---------------------------------------------------------------------------

(defun resolve-rg-path (runtime)
  "The absolute path of the `rg' executable in RUNTIME's execution world.

Resolved through the subprocess seam's own executable lookup, so a bare name is
searched through the provider's scrubbed PATH.  Signals RG-NOT-FOUND-ERROR naming
the binary when the lookup fails.

A resolution failure is a search failure rather than a load failure: upstream
resolves lazily at the first call for the same reason, so a deployment missing the
binary fails the search, not the composition."
  (handler-case
      (subprocess-resolve-executable runtime +rg-binary-name+)
    (subprocess-executable-not-found-error ()
      (error (make-rg-not-found-error)))))

;;; ---------------------------------------------------------------------------
;;; Running one search
;;; ---------------------------------------------------------------------------

(defun %stderr-excerpt (stderr-text truncated)
  "The trimmed STDERR-TEXT, with a truncation note when bytes were dropped."
  (let ((text (string-trim +whitespace+ stderr-text)))
    (if (zerop (length text))
        ""
        (if truncated
            (concatenate 'string text " [stderr truncated]")
            text))))

(defun %classify-run-failure (tool-name exit-code stderr-text stderr-truncated)
  "Classify a nonzero-exit run into the search error vocabulary."
  (let ((stderr (%stderr-excerpt stderr-text stderr-truncated)))
    (if (or (search "regex parse error" stderr :test #'char-equal)
            (search "error parsing glob" stderr :test #'char-equal))
        (error 'search-error :code +search-invalid-pattern+
                             :message (format nil "~a pattern rejected by ripgrep: ~a"
                                              tool-name stderr))
        (error 'search-error :code +search-failed+
                             :message (format nil "~a search failed (exit ~d)~@[: ~a~]"
                                              tool-name exit-code
                                              (if (plusp (length stderr)) stderr nil))))))

(defun %complete-stdout (tool-name stdout-read raw-output-max-bytes)
  "The complete raw stdout of a run, enforcing the in-memory cap."
  (if (not (getf stdout-read :lossy))
      (let ((inline-bytes (%utf8-length (getf stdout-read :text))))
        (if (> inline-bytes raw-output-max-bytes)
            (error 'search-error :code +search-raw-output-overflow+
                                 :message (format nil
                                                  "~a produced ~d bytes of raw output, over the ~d-byte cap; ~a"
                                                  tool-name inline-bytes raw-output-max-bytes
                                                  +raw-output-narrow-hint+))
            (getf stdout-read :text)))
      (error 'search-error :code +search-raw-output-overflow+
                           :message (format nil
                                            "~a produced more raw output than the subprocess seam retained within the ~d-byte cap; ~a"
                                            tool-name raw-output-max-bytes
                                            +raw-output-narrow-hint+))))

(defun run-ripgrep (ctx exec tool-name argv raw-output-max-bytes grace-ms stderr-max-bytes)
  "Run the ripgrep binary with ARGV and return its complete raw stdout.

TOOL-NAME is `glob' or `grep'.  The working directory is the calling agent's
session cwd when available, else the process working directory.  EXEC's signal is
forwarded so the cooperative tool timeout and caller cancellation terminate the
process tree.  `--no-config' is prepended so a host RIPGREP_CONFIG_PATH cannot make
ripgrep run an arbitrary preprocessor for every matched file.

Answers `(:stdout TEXT :no-matches BOOL :workdir TEXT)'.  Exit 0 is success with
results, exit 1 success with none, anything else a SEARCH-* failure."
  (when (abort-signal-aborted-p (execution-signal exec))
    (error 'search-error :code +search-aborted+
                         :message (format nil "~a was aborted before completion (tool timeout or caller cancellation)"
                                          tool-name)))
  (let* ((runtime (cordis:context-get ctx +subprocess-service-name+))
         (workdir (or (%agent-cwd exec) (%current-directory)))
         ;; Resolved OUTSIDE the handler below: a missing `rg' raises the actionable
         ;; RG-NOT-FOUND-ERROR, and the spawn guard would otherwise rewrite it into a
         ;; generic SEARCH_FAILED that names no remedy.
         (program (resolve-rg-path runtime))
         (handle
           (handler-case
               (subprocess-spawn
                runtime
                (list :argv (concatenate 'vector
                                         (list program "--no-config")
                                         (coerce argv 'vector))
                      :cwd workdir
                      :stdio (list :stdin :ignore
                                   :stdout (list :max-bytes raw-output-max-bytes)
                                   :stderr (list :max-bytes stderr-max-bytes))
                      :grace-ms grace-ms
                      :signal (execution-signal exec)))
             (error (condition)
               ;; A synchronous spawn-creation throw, an abort racing the
               ;; pre-check, or a resolution failure: the command could not start.
               (if (abort-signal-aborted-p (execution-signal exec))
                   (error 'search-error :code +search-aborted+
                                        :message (format nil "~a was aborted before completion (tool timeout or caller cancellation)"
                                                         tool-name))
                   (error 'search-error :code +search-failed+
                                        :message (format nil "~a could not start its search command (ripgrep launch failed)"
                                                         tool-name)
                                        :cause condition))))))
    (let ((outcome (handler-case (subprocess-handle-done handle)
                     (error (condition)
                       (error 'search-error :code +search-failed+
                                            :message (format nil "~a subprocess failed before reporting an outcome (ripgrep provider failure)"
                                                             tool-name)
                                            :cause condition)))))
      (let* ((collected (subprocess-handle-collected handle))
             (stdout-reader (subprocess-collected-stdout collected))
             (stderr-reader (subprocess-collected-stderr collected)))
        (when (or (null stdout-reader) (null stderr-reader))
          (error 'search-error :code +search-failed+
                               :message (format nil "~a search command produced no collected output streams"
                                                tool-name)))
        (let ((stdout-read (subprocess-output-reader-read-from stdout-reader 0))
              (stderr-read (subprocess-output-reader-read-from stderr-reader 0)))
          (when (abort-signal-aborted-p (execution-signal exec))
            (error 'search-error :code +search-aborted+
                                 :message (format nil "~a was aborted before completion (tool timeout or caller cancellation)"
                                                  tool-name)))
          (when (or (getf outcome :signal) (null (getf outcome :exit-code)))
            (error 'search-error :code +search-failed+
                                 :message (format nil "~a search command was killed by signal ~a"
                                                  tool-name
                                                  (if (getf outcome :signal)
                                                      (string-upcase (string (getf outcome :signal)))
                                                      "(unknown)"))))
          (unless (member (getf outcome :exit-code) '(0 1))
            (%classify-run-failure tool-name (getf outcome :exit-code)
                                   (getf stderr-read :text) (getf stderr-read :lossy)))
          (list :stdout (%complete-stdout tool-name stdout-read raw-output-max-bytes)
                :no-matches (eql (getf outcome :exit-code) 1)
                :workdir workdir))))))

;;; ---------------------------------------------------------------------------
;;; Display-path conversion
;;; ---------------------------------------------------------------------------

(defun to-workdir-relative (path workdir)
  "Map one ripgrep output PATH to its workdir-relative display form.

An absolute path inside WORKDIR becomes workdir-relative (or `.' when equal);
everything else — a relative path, a path outside the workdir, or one whose
relative form would step above it — passes through unchanged.  Display only."
  (if (not (absolute-path-p path))
      path
      (let* ((root (string-right-trim "/" workdir))
             (prefix (concatenate 'string root "/")))
        (cond ((string= path root) ".")
              ((and (plusp (length root)) (uiop:string-prefix-p prefix path))
               (let ((rel (subseq path (length prefix))))
                 (if (or (string= rel "..") (uiop:string-prefix-p "../" rel))
                     path
                     rel)))
              ((and (zerop (length root)) (plusp (length path)))
               ;; The workdir is `/': strip just the leading separator.
               (subseq path 1))
              (t path)))))

;;; ---------------------------------------------------------------------------
;;; Retention
;;; ---------------------------------------------------------------------------

(defun preview-line (line max-bytes)
  "Bound one matched-line preview to MAX-BYTES, preserving UTF-8 boundaries.

Answers the preview, suffixed with ` (line truncated)' when bytes were cut."
  (let ((retainer (make-text-retainer (list :kind :head :max-bytes max-bytes))))
    (text-retainer-push retainer line)
    (let ((kept (text-retainer-finish retainer)))
      (if (retained-text-truncated kept)
          (concatenate 'string (retained-text-text kept) " (line truncated)")
          (retained-text-text kept)))))

(defun make-grep-match (path line-number line)
  "One canonical match object: the file, the 1-based line number, and the line text."
  (list "path" path "lineNumber" line-number "line" line))

(defun grep-match-path (match)
  "MATCH's display path."
  (json-object-field match "path"))

(defun grep-match-line-number (match)
  "MATCH's 1-based line number."
  (json-object-field match "lineNumber"))

(defun grep-match-line (match)
  "MATCH's (possibly previewed) line text."
  (json-object-field match "line"))

(defun retain-grep-matches (matches max-matches max-line-bytes)
  "Apply the shared inline cap to a canonical match list, previewing each line.

Answers the retention outcome: each retained match previewed to MAX-LINE-BYTES,
keeping the first MAX-MATCHES."
  (let ((retainer (make-item-retainer (list :kind :head :max-items max-matches))))
    (loop for match across (coerce matches 'vector)
          do (item-retainer-push
              retainer
              (make-grep-match (grep-match-path match)
                               (grep-match-line-number match)
                               (preview-line (grep-match-line match) max-line-bytes))))
    (item-retainer-finish retainer)))

(defun retain-glob-paths (paths max-results)
  "Apply the shared inline cap to a canonical path list, keeping the first MAX-RESULTS."
  (let ((retainer (make-item-retainer (list :kind :head :max-items max-results))))
    (loop for path across (coerce paths 'vector)
          do (item-retainer-push retainer path))
    (item-retainer-finish retainer)))

;;; ---------------------------------------------------------------------------
;;; Formatted-result spill
;;; ---------------------------------------------------------------------------

(defun try-save-formatted-result (ctx exec suggested-name content)
  "Best-effort save of one complete formatted search result through `spillStore'.

The spill owner is the calling agent's session id and the source the tool
execution's identity.  A missing backend, a call with no session owner, or a
storage failure logs a warning and answers NIL — the caller keeps the inline
result.  Search success never turns into a failure because spill storage is
unavailable."
  (let* ((agent (execution-agent exec))
         (session-id (and agent
                          (session-header-id (session-header (agent-session agent))))))
    (if (null session-id)
        (progn
          (cordis:logger-warn
           (cordis:context-logger ctx)
           "tool-fs-search: no session owner for ~a result; complete result not saved"
           (execution-name exec))
          nil)
        (let ((store (cordis:context-get (cordis:context-root ctx) 'spill-store)))
          (if (null store)
              (progn
                (cordis:logger-warn
                 (cordis:context-logger ctx)
                 "tool-fs-search: no spillStore backend loaded; complete ~a result not saved"
                 (execution-name exec))
                nil)
              (let ((save (list :owner (list :session-id session-id)
                                :source (list :kind :tool
                                              :tool-name (execution-name exec)
                                              :call-id (execution-call-id exec)
                                              :label "result")
                                :suggested-name suggested-name
                                :content content)))
                (handler-case
                    (save-text store save)
                  (error (condition)
                    (cordis:logger-warn
                     (cordis:context-logger ctx)
                     "tool-fs-search: saveText failed for ~a: ~a; complete result not saved"
                     (execution-name exec) condition)
                    nil))))))))
