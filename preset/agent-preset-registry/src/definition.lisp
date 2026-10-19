;;;; definition.lisp --- declarative preset configuration and entry-list validation
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/definition.ts.
;;;;
;;;; A preset's composition is a Cordis entry list: a list of plugin rows, each
;;;; naming a plugin and optionally carrying its config, with a `group' row whose
;;;; config is itself a nested entry list.  The structure is validated before any
;;;; plugin activates, so a malformed preset is refused as a whole rather than
;;;; half-mounted.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Rows are parsed JSON values
;;;;     A row is an object plist, its `group' is T, and its nested list is the
;;;;     `:config' member; an empty object is +EMPTY-OBJECT+, which fails the
;;;;     name check like any other object without one.
;;;;   The diagnostic is returned, not thrown
;;;;     `entryListProblem' answers the first problem string or `undefined'; so
;;;;     does this, which keeps the caller free to wrap it with the preset id.
;;;;   A composition may be a list or a vector
;;;;     Parsed YAML arrays are vectors, while a composition built in Lisp (the
;;;;     standard driver's `preset-rows') naturally holds lists.  Both are the
;;;;     same JSON array, so the check accepts either; a string stays invalid
;;;;     because it is a sequence but not a row list.

(in-package #:eikonal.harness.preset.agent-preset-registry)

(defun %entry-row-p (row)
  "Whether ROW is a JSON object, which is what a plugin row must be."
  (json-object-p row))

(defun %entry-list-p (rows)
  "Whether ROWS is a composition: a proper list or a non-string vector."
  (or (and (listp rows) (not (stringp rows)))
      (and (vectorp rows) (not (stringp rows)))))

(defun entry-list-problem (rows &optional (at ""))
  "Validate a parsed Cordis entry list, including nested groups.

ROWS is the parsed YAML value (or an equivalent composition built in Lisp) and
AT the diagnostic prefix naming the enclosing group.  Answers the first invalid
row's sentence, or NIL when the list is well-formed."
  (unless (%entry-list-p rows)
    (return-from entry-list-problem
      (if (equal at "")
          "the composition must be a top-level list of plugin rows"
          (format nil "group ~a must hold a list of plugin rows" at))))
  (loop for index below (length rows)
        for row = (elt rows index)
        for label = (if (equal at "")
                        (format nil "row ~d" (1+ index))
                        (format nil "~a row ~d" at (1+ index)))
        do (unless (%entry-row-p row)
             (return-from entry-list-problem
               (format nil "~a is not a plugin row (expected a map with a \"name\")" label)))
           (let ((name (getf row :name)))
             (unless (and (stringp name) (plusp (length name)))
               (return-from entry-list-problem
                 (format nil "~a names no plugin (a \"name\" string is required)" label))))
           (when (eq (getf row :group) t)
             (let ((nested (entry-list-problem (getf row :config) label)))
               (when nested (return-from entry-list-problem nested)))))
  nil)
