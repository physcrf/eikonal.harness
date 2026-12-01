;;;; integration.lisp --- end-to-end tool-registry tests against the real backend
;;;;
;;;; Port of `tests/integration.spec.ts'.  The policy deployment verifies
;;;; observed-state and guarded mutation; the bare deployment proves unconditional
;;;; tools have no policy-service dependency.  Assertions read files back
;;;; byte-for-byte rather than trusting tool messages.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The registry runs synchronously
;;;;     The port's dispatch is sequential, so the original's two-concurrent-edits
;;;;     case has no barrier to race against and is not ported; the stale-version
;;;;     cases below cover the same guard from one thread.
;;;;   `vi.spyOn(ctx.fs, "stat")' is the recording backend's counter
;;;;     The stat budget is observed through the same fixture SUITE.LISP mounts
;;;;     for the other cases.

(in-package #:eikonal.harness.native.tool-fs/tests)

(in-suite fs-suite)

(defun bare (root name)
  "The display path of NAME under ROOT."
  (display root name))

;;; ---------------------------------------------------------------------------
;;; Default deployment (with the observation policy)
;;; ---------------------------------------------------------------------------

(test default-write-creates-a-file-with-exactly-the-requested-bytes
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (bare root "new.txt")))
    (let ((result (call ctx "write" (list "file_path" path
                                          "content" (format nil "line one~%line two~%")))))
      (is (not (getf result :is-error)))
      (is (string= (format nil "line one~%line two~%") (read-text-file path))))))

(test default-write-rejects-overwriting-without-reading-first
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "original")
    (let ((result (call ctx "write" (list "file_path" path "content" "clobber")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_NOT_OBSERVED" (error-code result)))
      (is (string= (format nil "Error: cannot modify \"~a\": file has not been read — read the file, then retry"
                           path)
                   (text result)))
      (is (string= "original" (read-text-file path))))))

(test default-write-allows-overwriting-after-a-read
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "original")
    (is (not (getf (call ctx "read" (list "file_path" path) :agent owner) :is-error)))
    (let ((result (call ctx "write" (list "file_path" path "content" "replaced")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "replaced" (read-text-file path))))))

(test default-write-rejects-a-full-overwrite-when-the-file-changed-since-the-read
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "original")
    (call ctx "read" (list "file_path" path) :agent owner)
    (write-text-file path "changed-externally")
    (let ((result (call ctx "write" (list "file_path" path "content" "replaced")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_STALE_VERSION" (error-code result)))
      (is (search "file changed since it was read" (text result)))
      (is (search "re-read the file, then retry" (text result))))))

(test default-the-stale-remedy-unblocks-the-retried-write
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "original")
    (call ctx "read" (list "file_path" path) :agent owner)
    (write-text-file path "changed-externally")
    (let ((stale (call ctx "write" (list "file_path" path "content" "replaced")
                       :agent owner)))
      (is (string= "FS_STALE_VERSION" (error-code stale))))
    (is (not (getf (call ctx "read" (list "file_path" path) :agent owner) :is-error)))
    (let ((retried (call ctx "write" (list "file_path" path "content" "replaced")
                         :agent owner)))
      (is (not (getf retried :is-error)))
      (is (string= "replaced" (read-text-file path))))))

(test default-read-returns-line-numbered-content-and-paginates
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "one~%two~%three~%four"))
    (let ((all (call ctx "read" (list "file_path" path))))
      (is (search "1: one" (text all)))
      (is (search "4: four" (text all)))
      (is (search "(End of file - total 4 lines)" (text all))))
    (let ((page (call ctx "read" (list "file_path" path "offset" 2 "limit" 2))))
      (is (search "2: two" (text page)))
      (is (search "3: three" (text page)))
      (is (search "(Showing lines 2-3 of 4. Use offset=4 to continue.)" (text page))))))

(test default-read-reports-a-binary-file-as-an-error
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "bin")))
    (write-bytes path #(0 1 2))
    (let ((result (call ctx "read" (list "file_path" path))))
      (is (getf result :is-error))
      (is (string= "FS_NOT_TEXT" (error-code result))))))

(test default-edit-applies-a-unique-literal-replacement-after-a-read
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "world" "new_string" "there")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "hello there" (read-text-file path))))))

(test default-edit-with-an-anchored-old-string-is-allowed-without-a-read
  ;; The guard exists to stop a blind edit, not to punish a model that quoted the
  ;; file's current text verbatim (a shell look — `sed`/`cat`/`grep` — does not
  ;; count as a read, so this is the common slip).  The tool reads the target
  ;; itself and retries once; see %OBSERVE-ANCHORED-EDIT-TARGET.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "world" "new_string" "there")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "hello there" (read-text-file path))))))

(test default-edit-still-refuses-when-the-old-string-is-not-in-the-file
  ;; The anchor is what makes the allowance safe: an `old_string' the file does
  ;; not contain means the model's picture of the file is wrong, and that is the
  ;; blind edit the guard stops.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "goodbye" "new_string" "there")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_NOT_OBSERVED" (error-code result)))
      (is (string= (format nil "Error: cannot modify \"~a\": file has not been read — read the file, then retry"
                           path)
                   (text result)))
      (is (string= "hello world" (read-text-file path))))))

(test default-an-anchored-edit-survives-a-stale-version
  ;; FS_STALE_VERSION is the not-observed story one step later: the model read the
  ;; file, the file moved on, and the text it quoted is still there.  The same
  ;; anchored retry covers it — the re-read records the observation at the version
  ;; the file has now — so a model that quoted current text is not forced to
  ;; re-read by hand.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "keep this~%change me~%"))
    (call ctx "read" (list "file_path" path) :agent owner)
    ;; The file changes underneath the read; the quoted line is untouched.
    (write-text-file path (format nil "keep this~%change me~%arrived later~%"))
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "change me"
                                         "new_string" "changed")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= (format nil "keep this~%changed~%arrived later~%")
                   (read-text-file path))))))

(test default-an-anchored-edit-still-refuses-a-stale-version-without-the-anchor
  ;; The allowance is the anchor: when the file moved on AND no longer holds the
  ;; quoted text, the model's picture is wrong and the refusal must stand.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "keep this~%change me~%"))
    (call ctx "read" (list "file_path" path) :agent owner)
    (write-text-file path (format nil "keep this~%something else~%"))
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "change me"
                                         "new_string" "changed")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_STALE_VERSION" (error-code result)))
      (is (string= (format nil "keep this~%something else~%")
                   (read-text-file path))))))

(test default-an-edit-tolerates-a-wrong-indentation-in-the-quote
  ;; A quote transcribed with one extra leading space per line matches nothing
  ;; literally, but a reader sees the same block.  The provider's literal edit
  ;; falls back to ignoring each line's leading whitespace, so the edit lands on
  ;; the file's own lines; see %INDENT-INSENSITIVE-SPANS in fs-local.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "(defun f ()~%  (one)~%  (two))~%"))
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit"
                        (list "file_path" path
                              "old_string" (format nil "   (one)~%   (two))")
                              "new_string" (format nil "   (ONE)~%   (TWO))"))
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= (format nil "(defun f ()~%   (ONE)~%   (TWO))~%")
                   (read-text-file path))))))

(test default-an-edit-takes-an-anchored-near-match-in-the-quote
  ;; The quote's first and last lines are exact; one interior word drifted.  The
  ;; provider's anchored fuzzy fallback still lands on the file's own block; see
  ;; %ANCHORED-FUZZY-SPANS in fs-local.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "start~%middle with 等用户选选项 here~%end~%"))
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit"
                        (list "file_path" path
                              "old_string" (format nil "start~%middle with 选选项 here~%end")
                              "new_string" (format nil "START~%middle with 选选项 here~%END"))
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= (format nil "START~%middle with 选选项 here~%END~%")
                   (read-text-file path))))))

(test default-an-edit-not-found-names-the-closest-region
  ;; Nothing in the file is close enough to edit safely, so the refusal stands --
  ;; but the message now carries the file's own nearest block, numbered.
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "alpha~%0123456789~%delta~%"))
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit"
                        (list "file_path" path
                              "old_string" (format nil "alpha~%abcdefghij~%delta")
                              "new_string" "gamma")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_EDIT_NOT_FOUND" (error-code result)))
      (is (search "closest text in the file is at lines 1-3" (text result))))))

(test default-a-windowed-read-authorizes-an-edit-outside-the-window
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt"))
         (lines (format nil "~{~a~^~%~}"
                        (loop for index from 1 to 20 collect (format nil "line ~d" index)))))
    (write-text-file path lines)
    (let ((read (call ctx "read" (list "file_path" path "offset" 1 "limit" 1)
                      :agent owner)))
      (is (not (getf read :is-error)))
      (is (search "(Showing lines 1-1 of 20" (text read))))
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "line 12" "new_string" "LINE 12")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (search "LINE 12" (read-text-file path))))))

(test default-rejects-an-ambiguous-match-without-replace-all
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "a a a")
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "a" "new_string" "b")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_AMBIGUOUS_EDIT" (error-code result)))
      (is (string= "a a a" (read-text-file path))))))

(test default-replaces-all-matches-with-replace-all
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "a a a")
    (call ctx "read" (list "file_path" path) :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path "old_string" "a"
                                         "new_string" "b" "replace_all" t)
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "b b b" (read-text-file path))))))

(test default-supports-a-full-write-then-edit-cycle-without-an-intervening-read
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (call ctx "write" (list "file_path" path "content" "one two") :agent owner)
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "two" "new_string" "three")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "one three" (read-text-file path))))))

(test default-a-direct-provider-read-records-no-observed-state
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    ;; Reach AROUND the tool: the read did not emit fs/observed.
    (let ((fs (backend-of ctx)))
      (file-system-read-text fs (eikonal.harness.native.fs:file-system-resolve fs path)))
    ;; An anchored `edit' no longer needs the prior observation (the tool reads the
    ;; target and retries once — see the anchored-edit tests), so the unobserved
    ;; state is pinned with a full overwrite: `write' quotes nothing, so it has no
    ;; anchor to check and still requires its own read.
    (let ((result (call ctx "write" (list "file_path" path "content" "clobber")
                        :agent owner)))
      (is (getf result :is-error))
      (is (string= "FS_NOT_OBSERVED" (error-code result)))
      (is (string= "hello world" (read-text-file path))))))

(test default-a-failed-reread-records-absence-so-write-can-recreate
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "original")
    (call ctx "read" (list "file_path" path) :agent owner)
    (sb-posix:unlink path)
    (let ((edit (call ctx "edit" (list "file_path" path
                                       "old_string" "original" "new_string" "x")
                      :agent owner)))
      (is (string= "FS_STALE_VERSION" (error-code edit))))
    (let ((write (call ctx "write" (list "file_path" path "content" "premature")
                       :agent owner)))
      (is (string= "FS_STALE_VERSION" (error-code write))))
    (let ((reread (call ctx "read" (list "file_path" path) :agent owner)))
      (is (getf reread :is-error))
      (is (string= "FS_NOT_FOUND" (error-code reread))))
    (let ((retried (call ctx "edit" (list "file_path" path
                                          "old_string" "original" "new_string" "x")
                         :agent owner)))
      (is (getf retried :is-error))
      (is (string= "FS_NOT_FOUND" (error-code retried))))
    (let ((recovered (call ctx "write" (list "file_path" path "content" "fresh")
                           :agent owner)))
      (is (not (getf recovered :is-error)))
      (is (string= "fresh" (read-text-file path))))))

(test default-read-stats-once-while-write-and-edit-never-stat
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (owner (make-owner))
         (fs (backend-of ctx))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    (call ctx "read" (list "file_path" path) :agent owner)
    (is (= 1 (%stat-count fs)))
    (setf (%stat-count fs) 0)
    (is (not (getf (call ctx "edit" (list "file_path" path "old_string" "world"
                                          "new_string" "there")
                          :agent owner)
                   :is-error)))
    (is (zerop (%stat-count fs)))
    (is (not (getf (call ctx "write" (list "file_path" path "content" "fresh")
                          :agent owner)
                   :is-error)))
    (is (zerop (%stat-count fs)))))

;;; ---------------------------------------------------------------------------
;;; Bare deployment (no observation policy)
;;; ---------------------------------------------------------------------------

(test bare-read-works-and-write-unconditionally-creates-and-overwrites
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path (format nil "alpha~%beta"))
    (is (not (getf (call ctx "read" (list "file_path" path)) :is-error)))
    (is (not (getf (call ctx "write" (list "file_path" path "content" "clobbered"))
                   :is-error)))
    (is (string= "clobbered" (read-text-file path)))
    (is (not (getf (call ctx "write" (list "file_path" path "content" "fresh"))
                   :is-error)))))

(test bare-edit-edits-an-unread-existing-file
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "world" "new_string" "there"))))
      (is (not (getf result :is-error)))
      (is (string= "hello there" (read-text-file path))))))

(test bare-edit-of-a-missing-target-reports-stale-version-with-the-remedy
  (let* ((bench (boot))
         (ctx (getf bench :ctx)))
    (let ((result (call ctx "edit" (list "file_path" (bare (getf bench :root) "missing.txt")
                                         "old_string" "a" "new_string" "b"))))
      (is (getf result :is-error))
      (is (string= "FS_STALE_VERSION" (error-code result)))
      (is (search "re-read the file, then retry" (text result))))))

(test bare-edit-still-enforces-the-literal-match-code
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "a.txt")))
    (write-text-file path "hello world")
    (let ((result (call ctx "edit" (list "file_path" path
                                         "old_string" "absent" "new_string" "x"))))
      (is (string= "FS_EDIT_NOT_FOUND" (error-code result))))))

;;; ---------------------------------------------------------------------------
;;; Per-session cwd
;;; ---------------------------------------------------------------------------

(test a-relative-path-resolves-against-the-calling-session-cwd
  (let* ((bench (boot))
         (ctx (getf bench :ctx))
         (session-dir (make-scratch-dir "dsh-tool-fs-session-"))
         (owner (make-owner session-dir)))
    (let ((result (call ctx "write" (list "file_path" "note.txt" "content" "hi")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "hi" (read-text-file (display session-dir "note.txt"))))
      (is (not (probe-file (display (getf bench :root) "note.txt")))))))

(test a-windowed-read-and-edit-both-resolve-against-the-session-cwd
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (session-dir (make-scratch-dir "dsh-tool-fs-session-"))
         (owner (make-owner session-dir)))
    (write-text-file (display session-dir "code.txt") "alpha")
    (is (not (getf (call ctx "read" (list "file_path" "code.txt") :agent owner)
                   :is-error)))
    (let ((result (call ctx "edit" (list "file_path" "code.txt"
                                         "old_string" "alpha" "new_string" "beta")
                        :agent owner)))
      (is (not (getf result :is-error)))
      (is (string= "beta" (read-text-file (display session-dir "code.txt")))))))

;;; ---------------------------------------------------------------------------
;;; Cancellation and the fs/observed contract
;;; ---------------------------------------------------------------------------

(test a-pre-aborted-registry-call-skips-the-tool-body
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "a.txt"))
         (signal (make-abort-signal)))
    (write-text-file path "hello")
    (abort-signal-abort signal :cancelled)
    (let ((result (call ctx "read" (list "file_path" path) :signal signal)))
      (is (getf result :is-error))
      (is (string= +tool-aborted-before-dispatch+
                   (error-code result))))))

(test a-throwing-fs-observed-listener-surfaces-but-the-mutation-hit-disk
  (let* ((bench (boot :fs-policy t))
         (ctx (getf bench :ctx))
         (path (bare (getf bench :root) "w.txt")))
    (cordis:context-on ctx 'fs/observed
                       (lambda (&rest ignored)
                         (declare (ignore ignored))
                         (error "recording bug")))
    (let ((result (call ctx "write" (list "file_path" path "content" "durable"))))
      (is (getf result :is-error))
      (is (string= "durable" (read-text-file path))))))
