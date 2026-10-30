;;;; patch-plan.lisp --- the preflight an apply_patch body runs before any change

(in-package #:eikonal.harness.fs.tool-fs/tests)

(in-suite fs-suite)

(defun patch-lines (&rest lines)
  "LINES joined with newlines, the shape a patch body arrives in."
  (format nil "~{~a~^~%~}" lines))

(defun join (directory name)
  (format nil "~a/~a" (string-right-trim "/" directory) name))

(defun exists-p (path)
  (handler-case (progn (sb-posix:lstat path) t)
    (sb-posix:syscall-error () nil)))

(defun make-directory (path)
  (sb-posix:mkdir path #o700)
  path)

(defun plan-context ()
  "A context whose filesystem backend is rooted at a fresh scratch directory."
  (let* ((root (make-scratch-dir))
         (ctx (cordis:make-context)))
    (plug ctx 'local-file-system (list :cwd root))
    (values (backend-of ctx) root ctx)))

(defun plan-error-code (thunk)
  "The PATCH-TOOL-ERROR code THUNK signals, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (patch-tool-error (condition) (patch-tool-error-code condition))))

(defun plan-error-text (thunk)
  (handler-case (progn (funcall thunk) nil)
    (patch-tool-error (condition) (princ-to-string condition))))

(test a-plan-resolves-every-operation-without-touching-the-files
  (multiple-value-bind (fs root) (plan-context)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (write-text-file (join root "c.txt") "gone")
    (let* ((patch (patch-lines
                   "*** Begin Patch"
                   "*** Add File: b.txt"
                   "+new"
                   "*** Update File: a.txt"
                   "@@"
                   "-two"
                   "+TWO"
                   "*** Delete File: c.txt"
                   "*** End Patch"))
           (plan (plan-patch fs root patch))
           (operations (getf plan :operations)))
      (is (= 3 (length operations)))
      (is (equal '(:add :update :delete) (mapcar (lambda (op) (getf op :kind)) operations)))
      (is (string= (format nil "new~%") (getf (first operations) :after)))
      ;; The update is computed in memory, and the file is still the old text.
      (is (string= (format nil "one~%two~%") (getf (second operations) :before)))
      (is (string= (format nil "one~%TWO~%") (getf (second operations) :after)))
      (is (string= (format nil "one~%two~%") (read-text-file (join root "a.txt"))))
      (is (not (exists-p (join root "b.txt")))))))

(test a-plan-refuses-what-the-commit-would-refuse
  (multiple-value-bind (fs root) (plan-context)
    (write-text-file (join root "present.txt") "x")
    (make-directory (join root "folder"))
    (flet ((code-of (&rest lines)
             (plan-error-code
              (lambda ()
                (plan-patch fs root (apply #'patch-lines lines))))))
      ;; An add over an existing file, an update of a missing one, a delete of a
      ;; directory, a move, and a body that is not a patch at all.
      (is (equal "PATCH_ADD_EXISTS"
                 (code-of "*** Begin Patch" "*** Add File: present.txt" "+y" "*** End Patch")))
      (is (equal "PATCH_UPDATE_MISSING"
                 (code-of "*** Begin Patch" "*** Update File: absent.txt" "@@" "-a" "+b" "*** End Patch")))
      (is (equal "FS_NOT_REGULAR_FILE"
                 (code-of "*** Begin Patch" "*** Delete File: folder" "*** End Patch")))
      (is (equal "PATCH_DELETE_MISSING"
                 (code-of "*** Begin Patch" "*** Delete File: absent.txt" "*** End Patch")))
      (is (equal "PATCH_SYNTAX"
                 (code-of "not a patch"))))))

(test a-hunk-that-does-not-match-refuses-with-its-patch-line
  (multiple-value-bind (fs root) (plan-context)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let ((text (plan-error-text
                 (lambda ()
                   (plan-patch fs root
                               (patch-lines
                                "*** Begin Patch"
                                "*** Update File: a.txt"
                                "@@"
                                "-absent line"
                                "+replacement"
                                "*** End Patch"))))))
      (is (search "hunk at patch line 3" text))
      ;; The file is untouched: the plan refused before any write.
      (is (string= (format nil "one~%two~%") (read-text-file (join root "a.txt")))))))

;;; ---------------------------------------------------------------------------
;;; Committing a plan
;;; ---------------------------------------------------------------------------

(test a-commit-applies-every-operation-in-order
  (multiple-value-bind (fs root ctx) (plan-context)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (write-text-file (join root "c.txt") "gone")
    (let* ((plan (plan-patch fs root (patch-lines
                                      "*** Begin Patch"
                                      "*** Add File: b.txt"
                                      "+new"
                                      "*** Update File: a.txt"
                                      "@@"
                                      "-two"
                                      "+TWO"
                                      "*** Delete File: c.txt"
                                      "*** End Patch")))
           (report (commit-patch ctx fs '(:signal nil) plan)))
      (is (not (getf report :stopped)))
      (is (equal '(:completed :completed :completed)
                 (mapcar (lambda (outcome) (getf outcome :status))
                         (getf report :operations))))
      (is (string= (format nil "new~%") (read-text-file (join root "b.txt"))))
      (is (string= (format nil "one~%TWO~%") (read-text-file (join root "a.txt"))))
      (is (not (exists-p (join root "c.txt")))))))

(test a-commit-stops-at-the-first-failure-and-skips-the-rest
  (multiple-value-bind (fs root ctx) (plan-context)
    (write-text-file (join root "c.txt") "gone")
    (let* ((plan (plan-patch fs root (patch-lines
                                      "*** Begin Patch"
                                      "*** Delete File: c.txt"
                                      "*** Add File: d.txt"
                                      "+later"
                                      "*** End Patch"))))
      ;; The target moves on between the plan and the commit.
      (sb-posix:unlink (join root "c.txt"))
      (let ((report (commit-patch ctx fs '(:signal nil) plan)))
        (is (getf report :stopped))
        (is (equal '(:failed :skipped)
                   (mapcar (lambda (outcome) (getf outcome :status))
                           (getf report :operations))))
        (is (not (exists-p (join root "d.txt"))))
        ;; The failure is the remediated stale-version message.
        (is (search "re-read the file" (getf (first (getf report :operations)) :message)))))))

(test a-commit-is-gated-by-the-observation-policy
  ;; apply_patch runs through the same intent waterfalls as the single-file tools:
  ;; without a prior read the policy refuses the update and nothing is written.
  (multiple-value-bind (fs root ctx) (plan-context)
    (plug ctx 'eikonal.harness.fs.fs-observation-policy:fs-observation-policy)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let* ((plan (plan-patch fs root (patch-lines
                                      "*** Begin Patch"
                                      "*** Update File: a.txt"
                                      "@@"
                                      "-two"
                                      "+TWO"
                                      "*** End Patch")))
           (report (commit-patch ctx fs '(:signal nil) plan)))
      (is (equal '(:failed)
                 (mapcar (lambda (outcome) (getf outcome :status))
                         (getf report :operations))))
      (is (string= (format nil "one~%two~%") (read-text-file (join root "a.txt")))))))

;;; ---------------------------------------------------------------------------
;;; The tool
;;; ---------------------------------------------------------------------------

(test apply-patch-is-opt-in
  (let* ((off (getf (boot) :ctx))
         (on (getf (boot :config (list :apply-patch t)) :ctx)))
    (is (null (schema-of off "apply_patch")))
    (is (not (null (schema-of on "apply_patch")))))
  ;; The guidance follows the tool: present with it, absent without it.
  (flet ((guidance (ctx)
           (let* ((prompts (cordis:context-get ctx +system-prompt-service-name+))
                  (assembly (system-prompt-assemble prompts ctx)))
             (format nil "~{~a~^~%~}"
                     (map 'list (lambda (section) (getf section :text))
                          (coerce (getf assembly :sections) 'list))))))
    (is (search "Prefer apply_patch" (guidance (getf (boot :config (list :apply-patch t)) :ctx))))
    (is (not (search "Prefer apply_patch" (guidance (getf (boot) :ctx)))))))

(test apply-patch-commits-a-patch-and-renders-success
  (let* ((deployment (boot :config (list :apply-patch t)))
         (ctx (getf deployment :ctx))
         (root (getf deployment :root)))
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let ((result (call ctx "apply_patch"
                        (list "input"
                              (patch-lines
                               "*** Begin Patch"
                               "*** Add File: b.txt"
                               "+new"
                               "*** Update File: a.txt"
                               "@@"
                               "-two"
                               "+TWO"
                               "*** End Patch")))))
      (is (null (getf result :is-error)))
      (is (search "Success. Updated the following files:" (text result)))
      (is (string= (format nil "new~%") (read-text-file (join root "b.txt"))))
      (is (string= (format nil "one~%TWO~%") (read-text-file (join root "a.txt")))))))

(test apply-patch-refuses-a-bad-hunk-before-changing-anything
  (let* ((deployment (boot :config (list :apply-patch t)))
         (ctx (getf deployment :ctx))
         (root (getf deployment :root)))
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let ((result (call ctx "apply_patch"
                        (list "input"
                              (patch-lines
                               "*** Begin Patch"
                               "*** Update File: a.txt"
                               "@@"
                               "-absent"
                               "+replacement"
                               "*** End Patch")))))
      (is (getf result :is-error))
      (is (search "does not match" (text result)))
      (is (string= (format nil "one~%two~%") (read-text-file (join root "a.txt")))))))

;;; ---------------------------------------------------------------------------
;;; Moving files
;;; ---------------------------------------------------------------------------

(test a-move-is-planned-as-a-destination-write-plus-source-doom
  (multiple-value-bind (fs root ctx) (plan-context)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let* ((plan (plan-patch fs root (patch-lines
                                      "*** Begin Patch"
                                      "*** Update File: a.txt"
                                      "*** Move to: b.txt"
                                      "@@"
                                      "-two"
                                      "+TWO"
                                      "*** End Patch")))
           (operation (first (getf plan :operations))))
      (is (eq :move (getf operation :kind)))
      (is (string= "b.txt" (getf operation :destination)))
      (is (string= (format nil "one~%TWO~%") (getf operation :after)))
      ;; An existing destination is refused before anything is written.
      (write-text-file (join root "b.txt") "occupied")
      (is (equal "PATCH_MOVE_EXISTS"
                 (plan-error-code
                  (lambda ()
                    (plan-patch fs root (patch-lines
                                         "*** Begin Patch"
                                         "*** Update File: a.txt"
                                         "*** Move to: b.txt"
                                         "@@"
                                         "-two"
                                         "+TWO"
                                         "*** End Patch")))))))))

(test a-commit-moves-the-file-with-its-patched-content
  (multiple-value-bind (fs root ctx) (plan-context)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let* ((plan (plan-patch fs root (patch-lines
                                      "*** Begin Patch"
                                      "*** Update File: a.txt"
                                      "*** Move to: sub/b.txt"
                                      "@@"
                                      "-two"
                                      "+TWO"
                                      "*** End Patch")))
           (report nil))
      (make-directory (join root "sub"))
      (setf report (commit-patch ctx fs '(:signal nil) plan))
      (is (equal '(:completed)
                 (mapcar (lambda (outcome) (getf outcome :status))
                         (getf report :operations))))
      (is (not (exists-p (join root "a.txt"))))
      (is (string= (format nil "one~%TWO~%") (read-text-file (join root "sub/b.txt")))))))

(test a-move-whose-source-vanishes-reports-the-partial-pair
  (multiple-value-bind (fs root ctx) (plan-context)
    (write-text-file (join root "a.txt") (format nil "one~%two~%"))
    (let* ((plan (plan-patch fs root (patch-lines
                                      "*** Begin Patch"
                                      "*** Update File: a.txt"
                                      "*** Move to: b.txt"
                                      "@@"
                                      "-two"
                                      "+TWO"
                                      "*** End Patch"))))
      (sb-posix:unlink (join root "a.txt"))
      (let* ((report (commit-patch ctx fs '(:signal nil) plan))
             (outcome (first (getf report :operations))))
        (is (eq :failed (getf outcome :status)))
        ;; The destination was published; the message says the source remains.
        (is (exists-p (join root "b.txt")))
        (is (search "destination \"b.txt\" was written" (getf outcome :message)))))))
