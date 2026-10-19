;;;; service.lisp --- one profile entry's configuration edit
;;;;
;;;; Port of the service half of `packages/boot/config-editor/src/index.ts' minus
;;;; its Loader/YAML plumbing: read the profile's patch layer, ask the caller's
;;;; change function for the next configuration, validate it through the entry's
;;;; own fiber, write the layer atomically, and reconcile the profile — restoring
;;;; the previous layer text when reconciliation fails.
;;;;
;;;; Differences from the original:
;;;;   The seams are struct members
;;;;     ENTRY-INFO, INHERITED-OF, RECONCILE, and WRITE are the four operations the
;;;;     original reaches through the loader, the profile context, and app-boot.
;;;;     Here they are members so the editing transaction can run — and be
;;;;     tested — without a live Loader tree.
;;;;   The edit holds the profile's writer lock, inside the reloader's transaction
;;;;     The original serializes the edit with the hot-reload hub and, behind it, the
;;;;     profile's own file lock.  Both are here: an edit takes the writer lock on the
;;;;     profile directory's `package.json' — the one lock every other profile writer also
;;;;     takes — and, when the composition supplies an HMR hub, runs the whole cycle as
;;;;     one exclusive transaction, so a reload cannot start inside an edit.

(in-package #:eikonal.harness.boot.config-editor)

(defstruct (config-editor
            (:constructor make-config-editor
                (&key document-path entry-info inherited-of reconcile write lock-path hmr)))
  "One editable profile: its patch layer and the four seams an edit needs."
  (document-path nil)
  (entry-info (lambda (entry) entry))
  (inherited-of (lambda (editor entry) (declare (ignore editor entry)) '()))
  (reconcile nil)
  (write #'write-patch-document)
  ;; LOCK-PATH is the profile's `package.json', which every profile writer locks.
  ;; NIL means the caller supplies its own serialization.
  (lock-path nil)
  ;; HMR, when the composition supplies one, runs the transaction as its exclusive
  ;; operation: a reload cannot start inside an edit.
  (hmr nil))

(defun config-editor-edit (editor entry change)
  "Validate, persist, and reconcile one entry's next configuration.

ENTRY is whatever ENTRY-INFO understands; CHANGE is a function of the current and
inherited configurations answering the next one.  The edit is refused before any
write when the entry's own fiber rejects the configuration; a reconciliation
failure restores the layer text that was there before."
  ;; One lock spans the whole read-modify-commit cycle, reconciliation included: a
  ;; contender must not read the layer between the write and its rollback.
  (let ((lock-path (config-editor-lock-path editor))
        (hmr (config-editor-hmr editor)))
    (flet ((transaction ()
             (if lock-path
                 (eikonal.harness.util.atomic-write:with-file-lock (lock-path)
                   (%config-editor-edit editor entry change))
                 (%config-editor-edit editor entry change))))
      (if hmr
          (funcall hmr #'transaction)
          (transaction)))))

(defun %config-editor-edit (editor entry change)
  "The edit TRANSACTION `CONFIG-EDITOR-EDIT' runs under the profile's lock."
  (let* ((info (funcall (config-editor-entry-info editor) entry))
         (id (getf info :id))
         (name (getf info :name))
         (current (copy-list (or (getf info :config) '())))
         (inherited (copy-list (funcall (config-editor-inherited-of editor) editor entry)))
         (next (funcall change current inherited)))
    (when (getf info :fiber)
      ;; The entry's own validation runs before the layer is touched; a refusal
      ;; here leaves the file exactly as it was.
      (cordis::fiber-resolve-config (getf info :fiber) next))
    (let* ((path (config-editor-document-path editor))
           (rows (read-patch-document path))
           (edited (edit-patch-document rows id name current inherited next)))
      (funcall (config-editor-write editor) path edited)
      (when (config-editor-reconcile editor)
        (handler-case (funcall (config-editor-reconcile editor) edited)
          (error (condition)
            ;; The layer is restored to the rows the edit started from, and the
            ;; failure stands: a half-applied profile is worse than a refusal.
            (funcall (config-editor-write editor) path rows)
            (error condition))))
      nil)))
