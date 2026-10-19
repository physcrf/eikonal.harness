;;;; suite.lisp --- the profile patch document

(in-package #:eikonal.harness.boot.config-editor/tests)

(def-suite config-editor-suite :description "The profile configuration editor's document.")

(in-suite config-editor-suite)

(defun scratch-file (&optional (text nil))
  "A fresh scratch path, holding TEXT when one is given."
  (let ((dir (merge-pathnames (format nil "dsh-config-editor-~a/" (random 1000000))
                              (uiop:temporary-directory))))
    (ensure-directories-exist dir)
    (let ((path (merge-pathnames "cordis.patch.lisp" dir)))
      (when text
        (with-open-file (out path :direction :output :if-exists :supersede)
          (write-string text out)))
      path)))

(test an-absent-document-reads-as-no-rows-and-a-written-one-round-trips
  (is (null (read-patch-document (scratch-file))))
  (is (null (read-patch-document (scratch-file "()"))))
  (let* ((path (scratch-file "()"))
         (rows (list (list :id "llm" :config (list :model "deepseek"))
                     (list :id "tools" :disabled t))))
    (write-patch-document path rows)
    (is (equal rows (read-patch-document path)))))

(test the-row-an-edit-owns-is-the-last-one-naming-the-plugin
  (let ((rows (list (list :id "llm" :config (list :model "a"))
                    (list :id "llm" :name "second" :config (list :model "b"))
                    (list :id "llm" :insert '("group" "x")))))
    (is (= 1 (patch-row-index rows "llm")))
    (is (= 1 (patch-row-index rows "llm" "second")))
    (is (null (patch-row-index rows "missing")))
    (is (= 0 (patch-row-index (list (list :id "llm" :config '())) "llm")))))

(test setting-a-configuration-replaces-or-appends-one-row
  (let ((rows (list (list :id "llm" :config (list :model "a")))))
    (let ((next (set-patch-config rows "llm" nil (list :model "b"))))
      (is (equal (list :model "b") (patch-row-config (first next))))
      (is (= 1 (count :config (first next)))))
    (let ((next (set-patch-config rows "tools" "named" (list :on t))))
      (is (= 2 (length next)))
      (is (equal "tools" (patch-row-id (second next))))
      (is (equal "named" (patch-row-name (second next))))
      (is (equal (list :on t) (patch-row-config (second next)))))))

(test clearing-a-configuration-drops-identity-only-rows
  (let ((rows (list (list :id "llm" :config (list :model "a"))
                    (list :id "llm" :name "second" :config (list :model "b"))
                    (list :id "tools" :disabled t)
                    (list :id "other" :insert '("list" "x") :config '()))))
    (let ((next (clear-patch-config rows "llm")))
      (is (equal '("tools" "other") (mapcar #'patch-row-id next)))
      (is (equal '() (patch-row-config (second next)))))
    (let* ((mixed (list (list :id "llm" :name "l" :disabled t :config '())))
           (next (clear-patch-config mixed "llm")))
      (is (= 1 (length next)))
      (is (null (patch-row-config (first next))))
      (is (eq t (getf (first next) :disabled))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'config-editor-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness config editor Common Lisp port~%"
            passed)
    (unless passed
      (error "The config editor test suite failed."))
    passed))

(test an-edit-whose-value-restates-the-layer-clears-the-member
  (let ((rows (list (list :id "llm" :config (list :model "a")))))
    ;; A different value is written.
    (let ((next (edit-patch-document rows "llm" nil (list :model "a") (list :model "base")
                                     (list :model "b"))))
      (is (equal (list :model "b") (patch-row-config (first next)))))
    ;; The inherited value clears the user row instead of restating it.
    (let ((next (edit-patch-document rows "llm" nil (list :model "a") (list :model "b")
                                     (list :model "b"))))
      (is (null next)))))

(test an-edit-writes-the-layer-and-restores-it-when-reconciliation-fails
  (let* ((path (scratch-file "()"))
         (reconciled '())
         (rows (list (list :id "llm" :config (list :model "a"))) ))
    (write-patch-document path rows)
    (let ((editor (make-config-editor
                   :document-path path
                   :entry-info (lambda (entry) entry)
                   :inherited-of (lambda (editor entry)
                                   (declare (ignore editor entry))
                                   (list :model "base"))
                   :reconcile (lambda (edited) (push edited reconciled)))))
      ;; A different value is written and reconciled.
      (config-editor-edit editor (list :id "llm" :config (list :model "a"))
                          (lambda (current inherited)
                            (declare (ignore current inherited))
                            (list :model "b")))
      (is (equal (list :model "b")
                 (patch-row-config (first (read-patch-document path)))))
      (is (= 1 (length reconciled)))
      ;; A reconciliation failure restores the previous layer.
      (let ((editor (make-config-editor
                     :document-path path
                     :entry-info (lambda (entry) entry)
                     :inherited-of (lambda (editor entry)
                                     (declare (ignore editor entry))
                                     (list :model "base"))
                     :reconcile (lambda (edited)
                                  (declare (ignore edited))
                                  (error "reconcile failed")))))
        (signals error
          (config-editor-edit editor (list :id "llm" :config (list :model "b"))
                              (lambda (current inherited)
                                (declare (ignore current inherited))
                                (list :model "c"))))
        (is (equal (list :model "b")
                   (patch-row-config (first (read-patch-document path)))))))))

;;; ---------------------------------------------------------------------------
;;; The profile writer lock
;;;

(test an-edit-holds-the-profile-lock-for-its-whole-transaction
  (let* ((document (namestring (scratch-file)))
         (directory (uiop:pathname-directory-pathname document))
         (lock (namestring (merge-pathnames "package.json" directory)))
         (editor (make-config-editor
                  :document-path document
                  :lock-path lock
                  :entry-info (lambda (entry) entry)
                  :write (lambda (path rows) (declare (ignore path rows)) nil))))
    ;; The lock file exists while the change function runs, which is what makes the
    ;; read-modify-commit cycle exclusive.
    (let ((seen nil))
      (config-editor-edit editor (list :id "a" :name "tool-fs" :config '())
                          (lambda (current inherited)
                            (declare (ignore current inherited))
                            ;; The writer lock is a sidecar of the locked file.
                            (setf seen (uiop:file-exists-p (format nil "~a.lock" lock)))
                            '()))
      (is (not (null seen)))))
  ;; Without a lock path the transaction runs unserialized, which is what a caller
  ;; that owns its own serialization asks for.
  (let* ((editor (make-config-editor
                  :document-path "/tmp/x.yml"
                  :entry-info (lambda (entry) entry)
                  :write (lambda (path rows) (declare (ignore path rows)) nil))))
    (is (null (config-editor-lock-path editor)))
    (config-editor-edit editor (list :id "a" :name "tool-fs" :config '())
                        (lambda (current inherited)
                          (declare (ignore current inherited))
                          '()))))


;;; ---------------------------------------------------------------------------
;;; The reloader's exclusive transaction
;;;

(test an-edit-runs-inside-the-reloaders-transaction
  (let* ((directory (uiop:pathname-directory-pathname (namestring (scratch-file))))
         (lock (namestring (merge-pathnames "package.json" directory)))
         (hub (eikonal.harness.boot.hmr:make-hmr-hub))
         (editor (make-config-editor
                  :document-path (namestring (scratch-file))
                  :lock-path lock
                  :hmr (lambda (thunk) (eikonal.harness.boot.hmr:hmr-run-exclusive hub thunk))
                  :entry-info (lambda (entry) entry)
                  :write (lambda (path rows) (declare (ignore path rows)) nil))))
    (config-editor-edit editor (list :id "a" :name "tool-fs" :config '())
                        (lambda (current inherited)
                          (declare (ignore current inherited))
                          '()))
    ;; The hub ran exactly one transaction, and it is not left disposed.
    (is (= 1 (eikonal.harness.boot.hmr::hmr-hub-runs hub)))
    (is (not (eikonal.harness.boot.hmr:hmr-disposed-p hub)))
    ;; A second edit is a second transaction, not a nested one.
    (config-editor-edit editor (list :id "a" :name "tool-fs" :config '())
                        (lambda (current inherited)
                          (declare (ignore current inherited))
                          '()))
    (is (= 2 (eikonal.harness.boot.hmr::hmr-hub-runs hub)))))

(test an-edit-refuses-to-start-on-a-disposed-hub
  (let* ((hub (eikonal.harness.boot.hmr:make-hmr-hub))
         (editor (make-config-editor
                  :document-path (namestring (scratch-file))
                  :hmr (lambda (thunk) (eikonal.harness.boot.hmr:hmr-run-exclusive hub thunk))
                  :entry-info (lambda (entry) entry)
                  :write (lambda (path rows) (declare (ignore path rows)) nil))))
    (eikonal.harness.boot.hmr:hmr-dispose hub)
    (let ((caught nil))
      (handler-case
          (config-editor-edit editor (list :id "a" :name "tool-fs" :config '())
                              (lambda (current inherited)
                                (declare (ignore current inherited))
                                '()))
        (eikonal.harness.boot.hmr:hmr-disposed-error () (setf caught t)))
      (is (not (null caught))))))
