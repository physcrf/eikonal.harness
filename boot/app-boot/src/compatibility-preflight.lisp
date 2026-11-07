;;;; compatibility-preflight.lisp --- the row policy that denies incompatible plugins
;;;;
;;;; Port of `packages/boot/app-boot/src/compatibility-preflight.ts': walk the
;;;; effective entry rows before the owning tree imports them, deny the rows whose
;;;; declared dsh requirements the running version does not meet, recurse into
;;;; group rows, and deny an Include whose included file reaches a denied plugin.
;;;;
;;;; Differences from the original:
;;;;   Manifest resolution is a function
;;;;     The original resolves each row's `package.json` through Node or the package
;;;;     service and evaluates it itself.  This port takes a DENIAL function of
;;;;     `(ROW BASE)' answering a reason or NIL, so the decision stays with the
;;;;     caller that can read a manifest.  The plugin-compatibility service that
;;;;     used to supply that decision was retired on 2026-11-07; an embedder that
;;;;     still needs the check supplies its own denial function.
;;;;   The Include walk is a function too
;;;;     `INCLUDES' reads one included file's child rows; a nil answer means the
;;;;     walk cannot judge that Include (an unreadable or dynamic one), which the
;;;;     original reports the same way.
;;;;   Rows and reports are plists and functions
;;;;     A row is the loader's options plist; REPORT receives `(ROW REASON)'.

(in-package #:eikonal.harness.boot.app-boot)

(defparameter +include-row-names+
  '("cordis:include" "@deepseek-ai/cordis-plugin-include")
  "The row names that mount an included entry list.")

(defparameter +group-row-names+
  '("cordis:group" "@deepseek-ai/cordis-plugin-group")
  "The row names that carry another tree's rows in their config.")

(defun %row-name (row)
  (getf row :name))

(defun %row-disabled-p (row)
  (let ((disabled (getf row :disabled)))
    (and disabled (not (null disabled)) t)))

(defun %row-group-p (row)
  (and (getf row :group) t))

(defun %deny-row (row reason report)
  "Deny ROW: a denied ordinary row gains `disabled', a group loses its flag.

Answers the row to keep, which may be a fresh list when the member was absent —
a plist cannot grow in place, so the caller replaces its slot."
  (let ((denied (if (member :disabled row)
                    row
                    (append (copy-list row) (list :disabled t)))))
    (setf (getf denied :disabled) t)
    (when (%row-group-p denied)
      (setf (getf denied :group) nil))
    (when report
      (funcall report denied reason))
    denied))

(defun %include-row-p (row)
  (member (%row-name row) +include-row-names+ :test #'equal))

(defun prepare-profile-entries (entries denial &key (report nil) (includes nil))
  "Deny the ENTRIES whose declared dsh requirements the running version lacks.

DENIAL is a function of `(ROW BASE)' answering a reason or NIL.  INCLUDES, when
given, answers the included file's child rows, or NIL when the row cannot be
judged.  Answers the detached rows and whether any row was denied."
  (let ((blocked nil))
    (labels ((reason-of (row base)
               (handler-case (funcall denial row base)
                 (error (condition)
                   (format nil "its declared dsh requirements cannot be validated: ~a"
                           condition))))
             (check (rows base)
               (loop for index from 0 below (length rows)
                     do (let ((row (nth index rows)))
                          (unless (and (%row-disabled-p row)
                                       (not (%row-group-p row)))
                            (let ((conflict (reason-of row base)))
                              (if conflict
                                  (progn
                                    (setf (nth index rows)
                                          (%deny-row row conflict report))
                                    (setf blocked t))
                                  (progn
                                    (when (and (or (%row-group-p row)
                                                   (member (%row-name row)
                                                           +group-row-names+
                                                           :test #'equal))
                                               (listp (getf row :config)))
                                      (when (check (getf row :config) base)
                                        (setf blocked t)))
                                    (when (and includes (%include-row-p row))
                                      (let ((reached (funcall includes row base)))
                                        (when (and reached
                                                   (check (copy-list reached) base))
                                          (setf (nth index rows)
                                                (%deny-row
                                                 row
                                                 "its included file reaches an incompatible plugin, and that file is never rewritten"
                                                 report)
                                                blocked t))))))))))
               blocked))
      (let ((detached (mapcar #'copy-list entries)))
        (check detached "")
        (values detached (not (null blocked)))))))
