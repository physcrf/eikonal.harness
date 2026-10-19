;;;; document.lisp --- the profile's patch layer as an editable document
;;;;
;;;; Port of the document half of `packages/boot/config-editor/src/index.ts': the
;;;; profile's patch layer is a sequence of loader patch rows, and one plugin's
;;;; configuration is the last row naming it.  Editing replaces, inserts, or
;;;; clears that row's `config' member, keeps every other layer row untouched, and
;;;; drops a row left with nothing but its identity.
;;;;
;;;; Differences from the original:
;;;;   The document is Lisp data, not YAML
;;;;     This port's profile patch file is `cordis.patch.lisp`, read by
;;;;     READ-DATA-TEXT and written pretty-printed, so the editor works on the
;;;;     parsed rows instead of a YAML document's node tree.  The `__jsExpr'
;;;;     round-trip therefore has no counterpart: an expression row is a `(:expr
;;;;     FORM)' value and is written back as data.
;;;;   The editing rules are the original's
;;;;     The last row naming the plugin (and, when it states one, the same name)
;;;;     is the one edited; a config equal to the inherited layer clears the
;;;;     member instead of writing it, and a cleared row that carries only
;;;;     identity is dropped.

(in-package #:eikonal.harness.boot.config-editor)

(defun patch-row-id (row)
  (getf row :id))

(defun patch-row-name (row)
  (getf row :name))

(defun patch-row-config (row)
  (getf row :config))

(defun patch-document (rows)
  "ROWS as the profile patch layer, with a fresh list around each row."
  (mapcar #'copy-list rows))

(defun read-patch-document (path)
  "Read the patch layer at PATH, answering `()` when the file does not exist.

A file that exists and cannot be read is a misconfiguration and signals, as the
profile loader itself treats it."
  (if (null (probe-file path))
      '()
      (let ((text (uiop:read-file-string path)))
        (let ((parsed (handler-case (read-data-text text)
                        (error (condition)
                          (error "config editor: ~a is not a patch list: ~a" path condition)))))
          (unless (listp parsed)
            (error "config editor: ~a must hold a list of patch rows" path))
          (patch-document parsed)))))

(defun write-patch-document (path rows)
  "Write ROWS to PATH atomically, pretty-printed and newline-terminated."
  (let ((text (with-output-to-string (out)
                (let ((*print-pretty* t))
                  (prin1 rows out))
                (terpri out))))
    (write-file-atomic (namestring path) text)
    rows))

(defun patch-row-index (rows id &optional name)
  "The index of the last row naming ID (and NAME, when stated), or NIL.

A row carrying `:insert' targets a list rather than an existing entry, so it is
never the row an edit owns."
  (let ((found nil))
    (loop for row in rows
          for index from 0
          when (and (consp row)
                    (equal (patch-row-id row) id)
                    (null (getf row :insert))
                    (or (null name) (equal (patch-row-name row) name)))
            do (setf found index))
    found))

(defun %with-config (row config)
  (let ((copy (copy-list row)))
    (if (member :config copy)
        (loop for (key value) on copy by #'cddr
              append (list key (if (eq key :config) config value)))
        (append copy (list :config config)))))

(defun %without-config (row)
  (loop for (key value) on row by #'cddr
        unless (eq key :config)
          append (list key value)))

(defun set-patch-config (rows id name config)
  "ROWS with the plugin's configuration set to CONFIG.

The row is the last one naming ID; a missing row is appended as a fresh one."
  (let* ((rows (copy-list rows))
         (index (patch-row-index rows id name)))
    (if index
        (setf (nth index rows) (%with-config (nth index rows) config))
        (setf rows (append rows (list (append (list :id id)
                                              (when name (list :name name))
                                              (list :config config))))))
    rows))

(defun clear-patch-config (rows id)
  "ROWS with every row naming ID stripped of its config.

A row left with only its identity is dropped: it would configure nothing."
  (let ((kept '()))
    (dolist (row rows)
      (if (not (and (consp row) (equal (patch-row-id row) id) (null (getf row :insert))))
          (push row kept)
          (let ((stripped (%without-config row)))
            (unless (null stripped)
              (push stripped kept)
              ;; A row that names only itself configures nothing; keep it only when
              ;; it states something else (a disable, a group member, …).
              (when (and (not (getf stripped :config))
                         (null (set-difference (loop for (key nil) on stripped by #'cddr collect key)
                                               '(:id :name))))
                (pop kept))))))
    (nreverse kept)))

;;; ---------------------------------------------------------------------------
;;; One edit's policy
;;; ---------------------------------------------------------------------------

(defun edit-patch-document (rows id name current inherited next)
  "ROWS after writing NEXT as the plugin's configuration.

CURRENT is the entry's raw configuration now; a NEXT equal to the inherited layer
clears the member instead of writing a row that only restates the layer.  Answers
the new rows; the caller decides when to write them."
  (declare (ignore current))
  (if (equal next inherited)
      (clear-patch-config rows id)
      (set-patch-config rows id name next)))
