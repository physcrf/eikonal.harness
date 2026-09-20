;;;; patches.lisp --- the patch semantics an included entry list is read through
;;;;
;;;; Port of `applyEntryPatches` from vendor/include/src/index.ts.
;;;;
;;;; A patch list is one configuration layer: it inserts rows, or overrides the
;;;; fields of a row already in the list.  The same function serves mounting and
;;;; whatever tooling dumps a configuration, so a dump can never drift from what
;;;; boots, which is why it lives apart from the tree.
;;;;
;;;; The original walks `Object.keys` of a JavaScript object.  A row is a plist
;;;; here, so the fields are read with COSMOKIT:PLIST-VALUE, and a patch's own
;;;; fields are read the same way; a field a patch does not name is absent rather
;;;; than undefined, which is how the port tells "leave this alone" from "set it
;;;; to NIL".

(in-package #:cordis-include)

(defun %warn (warn control &rest arguments)
  "Report a skipped patch through WARN, which is a printf-style sink."
  (when warn
    (apply warn control arguments)))

(defun %index-entries (entries table)
  "Record ENTRIES and every nested group row in TABLE, keyed by id.

The original indexes as it goes so a later patch in the same list can target a row
an earlier patch inserted, which is what lets one layer configure what another
added."
  (dolist (entry entries)
    (let ((id (getf entry :id)))
      (when id
        (setf (gethash id table) entry))
      (when (getf entry :group)
        (let ((config (getf entry :config)))
          (when (listp config)
            (%index-entries config table))))))
  table)

(defun %patch-fields (patch)
  "The fields PATCH overrides, as a plist without :ID, :NAME and :INSERT."
  (loop for (key value) on patch by #'cddr
        unless (member key '(:id :name :insert))
          append (list key value)))

(defun %set-field (row key value)
  "Set KEY to VALUE on ROW, appending a key ROW does not carry yet.

The original assigns into a JavaScript object, which appends a new key at the end.
`(setf (getf row key) value)` would put it at the front instead, which would reorder
a configuration written back out."
  (if (member key row :test #'equal)
      (setf (getf row key) value)
      (setf (cdr (last row)) (list key value)))
  row)

(defun %insert-patch (data patch table warn)
  "Apply an insert PATCH to DATA, returning nothing.

An insert with an id targets a group row and appends to its config list; without
one it appends to the list itself.  The rows it adds are indexed so a later patch
can reach them."
  (let ((insert (getf patch :insert))
        (id (getf patch :id)))
    (if (null id)
        (setf data (nconc data insert))
        (let ((target (gethash id table)))
          (cond
            ((null target)
             (%warn warn "patch insert: entry %C not found" id))
            ((not (getf target :group))
             (%warn warn "patch insert: entry %C is not a group" id))
            (t
             (setf (getf target :config)
                   (nconc (getf target :config) insert))))))
    (%index-entries insert table)
    data))

(defun %override-patch (patch table warn)
  "Apply an override PATCH to the row it names, returning nothing.

A patch that names no row, or names one whose plugin is not the one it expected, is
reported and skipped: a configuration layer that no longer matches the file it
patches must say so rather than write into whatever now holds that id."
  (let ((id (getf patch :id))
        (name (getf patch :name)))
    (when (null id)
      (%warn warn "patch: id is required for non-insert patches")
      (return-from %override-patch nil))
    (let ((target (gethash id table)))
      (cond
        ((null target)
         (%warn warn "patch: entry %C not found" id))
        ((and name (not (equal name (getf target :name))))
         (%warn warn "patch: name mismatch for %C (expected %C, got %C), skipping"
                id (getf target :name) name))
        (t
         (loop for (key value) on (%patch-fields patch) by #'cddr
               do (%set-field target key value)))))
    nil))

(defun apply-entry-patches (data patches &optional warn)
  "Return a detached copy of DATA with every applicable PATCH applied.

DATA is a list of entry option plists and PATCHES a list of patch plists; WARN is a
printf-style sink for the patches that matched nothing, which the original logs
through the loader's own logger.

DATA is never mutated.  Patching the parsed rows in place would bake an earlier
layer's values into the cache a repeated read hands back, so a configuration edit
could never take a removed or changed patch back out."
  (if (null patches)
      (copy-list data)
      (let ((result (cosmokit:clone data))
            (table (make-hash-table :test 'equal)))
        (%index-entries result table)
        (dolist (patch patches)
          (if (getf patch :insert)
              (setf result (%insert-patch result patch table warn))
              (%override-patch patch table warn)))
        result)))
