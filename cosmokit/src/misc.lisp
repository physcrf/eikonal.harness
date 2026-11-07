;;;; misc.lisp --- nullability, object shape, and plist helpers
;;;;
;;;; The original operates on JavaScript plain objects.  That role is played here
;;;; by plists, for two reasons.  Cordis already hands configuration around as
;;;; plists (see PLIST-MERGE in cordis/src/utils.lisp), so schemas validating
;;;; plugin config must read the same shape.  And a plist keeps entry order,
;;;; which the schema type formatter needs to render a stable `{ a?: string }`.
;;;;
;;;; Arrays are vectors rather than lists, so that an empty array stays distinct
;;;; from NIL, which has to carry both `null` and the empty object.

(in-package #:cosmokit)

(defun is-nullable (value)
  "Return T when VALUE stands for JavaScript `null` or `undefined`.

`undefined' is spelled NIL here and JSON `null' is the symbol `NULL', so both
count: the original's `isNullable(value)' is `value === null || value ===
undefined', and a predicate that knew only NIL left a recorded `null' looking
like a value of its own rather than the missing one it stands for.  That is
also the one place where the object model leaks: an empty plist is also NIL, so
the empty object and the absent object are the same value.  Schemastery notes
the consequences wherever they show."
  (or (null value) (eq value 'null)))

(defun is-plain-object (data)
  "Return T when DATA is a plist, the shape plain objects take here.

Recognized when the first element is a symbol or a string, which is what tells a
configuration apart from a vector of scalars.  An alist is not recognized, and a
list of symbols is read as a plist; neither shape occurs in configuration."
  (and (consp data)
       (let ((key (car data)))
         (or (symbolp key) (stringp key)))))

(defgeneric empty-object-p (value)
  (:documentation
   "Whether VALUE is an explicit empty-object marker rather than a plist.

This port has two spellings for `{}': NIL, the empty plist every Lisp caller builds,
and a marker the JSON reader uses so an empty object stays distinct from the NIL
that also spells JSON `false' and an absent value.  A consumer that must accept
both cannot ask NIL alone; it asks this predicate and lets the marker's owner
register a method.  The default answers NIL, so a plain plist is never mistaken
for a marker.")
  (:method ((value t)) nil))

(defun plist-value (plist key)
  "Return the value KEY maps to in PLIST, or NIL when it has no such entry.

Keys are compared with EQUAL, so both symbols and strings work.  A container
that is not a plist has no entries at all, which is also what indexing a
JavaScript string or array by a name gives back.

This is what GETF would do were it not restricted to EQ, which would miss string
keys."
  (when (is-plain-object plist)
    (second (member key plist :test #'equal))))

(defun filter-keys (object predicate)
  "Return a fresh plist of OBJECT's entries that satisfy PREDICATE.

PREDICATE receives the key and the value, matching the original's callback.
Used to drop `$`-prefixed entries when merging schema descriptions."
  (loop for (key value) on object by #'cddr
        when (funcall predicate key value)
          append (list key value)))

(defun value-map (object function)
  "Return a fresh plist holding FUNCTION's result for every value of OBJECT.

FUNCTION receives the value and the key, matching the original's callback.  The
key set is preserved, which is what lets I18N walk a schema dictionary without
losing its entry names."
  (loop for (key value) on object by #'cddr
        append (list key (funcall function value key))))

(defun pick (source &optional keys forced)
  "Return a plist holding the entries of SOURCE named by KEYS.

An entry whose value is NIL is dropped unless FORCED is set, because the
original drops entries whose value is `undefined` and NIL is the only spelling
of that here.  An omitted KEYS copies SOURCE."
  (if (null keys)
      (copy-list source)
      (loop for key in keys
            for tail = (member key source :test #'equal)
            when (and tail (or forced (second tail)))
              append (list key (second tail)))))
