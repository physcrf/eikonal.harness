;;;; diagnostics.lisp --- runner-failure and denial classification
;;;;
;;;; Port of tests/diagnostics.spec.ts.

(in-package #:eikonal.harness.sandbox.sandbox/tests)

(in-suite sandbox-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defparameter *runner-forms*
  #(("absolute" . "/usr/bin/node")
    ("bare" . "node")
    ("relative" . "./runner"))
  "The three runner spellings the spawn attribution has to handle, paired with the
name the case reads them by.

An absolute path under /usr/bin stands in for the original's `process.execPath': the
classification is a string comparison, so what matters is that the spelling differs
from the missing runner's.")

(defun spawn-failure (code &optional (syscall :absent) (path :absent))
  "A Node spawn rejection as this port's plist.

`:ABSENT' means the property is not there at all, which is the original's
`undefined' — the one distinction IS-RUNNER-SPAWN-FAILURE draws between a missing
path and a null one."
  (list* :code code
         (append (unless (eq syscall :absent) (list :syscall syscall))
                 (unless (eq path :absent) (list :path path)))))

(defun cwd ()
  "The caller-owned spawn cwd, as a string."
  (namestring (uiop:getcwd)))

;;; ---------------------------------------------------------------------------
;;; is-runner-spawn-failure
;;; ---------------------------------------------------------------------------

(test attributes-executable-class-spawn-code-to-argv0-once-cwd-ambiguity-is-eliminated
  (let ((runner (namestring (merge-pathnames "runner" (make-scratch-dir)))))
    (dolist (code '("EACCES" "ENOENT"))
      (is (is-runner-spawn-failure
           (spawn-failure code (format nil "spawn ~a" runner) runner)
           runner
           (cwd))))))

(test keeps-unproven-executable-code-ordinary-despite-synthetic-argv0-fields
  (let ((runner (namestring (merge-pathnames "runner" (make-scratch-dir)))))
    (dolist (code '("ENOEXEC" "ENOTDIR" "EPERM"))
      (is (not (is-runner-spawn-failure
                (spawn-failure code (format nil "spawn ~a" runner) runner)
                runner
                (cwd)))))))

(test requires-a-usable-caller-cwd-before-classifying-absolute-bare-or-relative-runners
  (let* ((scratch (make-scratch-dir))
         (missing-workdir (namestring (merge-pathnames "missing-workdir" scratch)))
         (file-workdir (namestring (merge-pathnames "not-a-workdir" scratch))))
    (loop for form across *runner-forms*
          for runner = (cdr form)
          do (is (not (is-runner-spawn-failure
                       (spawn-failure "ENOENT" (format nil "spawn ~a" runner) runner)
                       runner
                       missing-workdir))))
    (with-open-file (stream file-workdir :direction :output
                                           :if-exists :supersede)
      (write-string "" stream))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOTDIR" "spawn node" "node")
              "node"
              file-workdir)))))

(test rejects-resource-non-spawn-mismatched-program-and-unstructured-failures
  (let* ((scratch (make-scratch-dir))
         (missing (namestring (merge-pathnames "definitely-missing-runner" scratch))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "EMFILE" (format nil "spawn ~a" missing) missing)
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOMEM" (format nil "spawn ~a" missing) missing)
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure 2 (format nil "spawn ~a" missing) missing)
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "open" missing)
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" 1 missing)
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "spawn" "/usr/bin/other-runner")
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "spawn" 1)
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "spawn" "")
              missing (cwd))))
    ;; the syscall-only shape: no path key at all
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "spawn")
              missing (cwd))))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "spawn other-runner")
              missing (cwd))))
    ;; the original's `undefined' and `null' are both NIL here
    (is (not (is-runner-spawn-failure nil missing (cwd))))
    (is (not (is-runner-spawn-failure (spawn-failure "ENOENT") nil (cwd))))))

(test accepts-only-syscall-and-error-path-facts-that-identify-the-exact-runner-program
  (let* ((scratch (make-scratch-dir))
         (runner (concatenate 'string
                              (string-right-trim "/" (namestring scratch))
                              "/runner with spaces")))
    (is (is-runner-spawn-failure
         (spawn-failure "ENOENT" "spawn" runner) runner (cwd)))
    (is (is-runner-spawn-failure
         (spawn-failure "ENOENT" (format nil "spawn ~a" runner) runner) runner (cwd)))
    (is (is-runner-spawn-failure
         (spawn-failure "ENOENT" (format nil "spawn ~a" runner)) runner (cwd)))
    (is (not (is-runner-spawn-failure
              (spawn-failure "ENOENT" "spawn other-runner" runner) runner (cwd))))))

;;; ---------------------------------------------------------------------------
;;; classify-runner-failure
;;; ---------------------------------------------------------------------------

(defparameter +landlock-notice+
  "landlock-run: partial enforcement (older Landlock ABI)"
  "The informational stderr line every Landlock rule excludes.")

(defun landlock-rule (&key (allowed-exit-codes #(125))
                           (fatal-signatures #("landlock-run: "))
                           (informational-lines (vector +landlock-notice+)))
  "One structured runner-failure rule, as SANDBOX-CONFINE reports it."
  (list :allowed-exit-codes allowed-exit-codes
        :fatal-signatures fatal-signatures
        :informational-lines informational-lines))

(test ignores-empty-and-whitespace-only-fatal-signatures-instead-of-treating-exit-status-or-notice-text-as-evidence
  (let ((empty-rule (vector (landlock-rule
                             :fatal-signatures (vector "" " " (string #\Tab))
                             :informational-lines #()))))
    (is (null (classify-runner-failure 125 "" empty-rule)))
    (is (null (classify-runner-failure 125 +landlock-notice+ empty-rule)))))

(test keeps-valid-fatal-signatures-active-beside-an-ignored-empty-entry
  (let* ((fatal "landlock-run: ruleset creation failed")
         (rules (vector (landlock-rule
                         :fatal-signatures (vector "" " " "landlock-run: ")))))
    (is (equal (list :detail fatal)
               (classify-runner-failure
                125
                (format nil "~a~%child diagnostic~%~a" +landlock-notice+ fatal)
                rules)))))

(test requires-landlock-exit-125-plus-a-non-notice-fatal-line-and-returns-that-original-line
  (let ((rules (vector (landlock-rule))))
    (is (null (classify-runner-failure 1 +landlock-notice+ rules)))
    (is (null (classify-runner-failure 2 +landlock-notice+ rules)))
    (is (null (classify-runner-failure 125 +landlock-notice+ rules)))
    (is (null (classify-runner-failure 125 (string-upcase +landlock-notice+) rules)))
    (is (equal (list :detail (format nil "~a: extra detail" +landlock-notice+))
               (classify-runner-failure
                125 (format nil "~a: extra detail" +landlock-notice+) rules)))
    (is (equal (list :detail "landlock-run: exec failed: No such file or directory")
               (classify-runner-failure
                125
                (format nil "~a~%landlock-run: exec failed: No such file or directory"
                        +landlock-notice+)
                rules)))))

(test keeps-known-and-future-landlock-fatal-diagnostics-fail-closed
  (let ((rules (vector (landlock-rule))))
    (dolist (fatal '("landlock-run: usage error: missing `-- <argv>...` command"
                     "landlock-run: landlock is not enforced by this kernel (ABI unsupported or disabled)"
                     "landlock-run: cannot open rule path: /gone: No such file or directory"
                     "landlock-run: landlock ruleset error: Invalid argument"
                     "landlock-run: exec failed: Permission denied"
                     "landlock-run: out of memory"
                     "landlock-run: future fatal diagnostic"))
      (is (equal (list :detail fatal)
                 (classify-runner-failure 125 fatal rules))))))

(test ignores-clean-or-signal-exits-and-accepts-an-ungated-fatal-rule
  (let ((rules (vector (list :fatal-signatures #("runner failed")))))
    (is (null (classify-runner-failure 0 "runner failed" rules)))
    (is (null (classify-runner-failure nil "runner failed" rules)))
    (is (null (classify-runner-failure 1 "ordinary text" rules)))
    (is (equal (list :detail "RUNNER FAILED: detail")
               (classify-runner-failure 1 "RUNNER FAILED: detail" rules)))))

;;; ---------------------------------------------------------------------------
;;; matches-signature
;;; ---------------------------------------------------------------------------

(test matches-selected-denial-signatures-only-on-failed-exits
  (dolist (row (list (list nil "Permission denied" nil)
                     (list 0 "Permission denied" nil)
                     (list 1 "PERMISSION DENIED" t)
                     (list 1 "ordinary output" nil)))
    (destructuring-bind (code stderr expected) row
      (is (eq expected (matches-signature code stderr #("permission denied")))))))
