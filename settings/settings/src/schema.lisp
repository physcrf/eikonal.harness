;;;; schema.lisp --- editable forms and plain values from a Config schema
;;;;
;;;; Port of `packages/settings/settings/src/schema.ts': the projections a form
;;;; renders — which fields may be edited live (a volatile field or one beneath a
;;;; volatile node), what a form may show of a value, and what a plain snapshot of
;;;; a resolved config is.
;;;;
;;;; Differences from the original:
;;;;   Volatility is this package's protocol
;;;;     `isVolatile(value)' asks cosmokit; the port has no volatile primitive, so
;;;;     SETTINGS-VOLATILE-P and SETTINGS-VOLATILE-VALUE are generics the
;;;;     composition implements, and the default reads an ordinary value.  A
;;;;     schema marks a node with a `:volatile' meta entry.
;;;;   Schema dictionaries are plists
;;;;     `schema.dict' is `SCHEMA-DICT-ENTRIES', a plist of key to schema, so a
;;;;     walk is a loop over pairs rather than `Object.entries'.

(in-package #:eikonal.harness.settings.settings)

;;; ---------------------------------------------------------------------------
;;; Volatile values
;;; ---------------------------------------------------------------------------

(defgeneric settings-volatile-p (value)
  (:documentation
   "Whether VALUE is a live configuration carrier rather than plain data.

The original asks cosmokit's `isVolatile'; this port has no such primitive, so a
composition implements this reader over whatever carrier it uses.")
  (:method ((value t)) nil))

(defgeneric settings-volatile-value (value)
  (:documentation
   "VALUE's current ordinary value, for a carrier SETTINGS-VOLATILE-P accepts.")
  (:method ((value t)) value))

;;; ---------------------------------------------------------------------------
;;; Plain snapshots and forms
;;; ---------------------------------------------------------------------------

(defun plain-config (value)
  "Remove runtime references from a configuration snapshot.

A volatile carrier contributes its current value, an array maps element-wise, and
an object maps member-wise; everything else is already plain."
  (cond
    ((settings-volatile-p value) (plain-config (settings-volatile-value value)))
    ;; Strings are vectors; a string maps member-wise into an array of characters,
    ;; which is not a plain snapshot of the text.
    ((stringp value) value)
    ((vectorp value) (map 'vector #'plain-config value))
    ((and (consp value) (not (stringp value)))
     (loop for (key member) on value by #'cddr
           append (list key (plain-config member))))
    (t value)))

(defun plain-schema (schema)
  "SCHEMA with its volatility removed and its defaults made safe to show.

A secret field loses its default and required marker, because a form must not
learn either; any other default is redacted the way a value is."
  (let ((copy (schemastery:schema-copy schema)))
    (let ((meta (copy-list (schemastery:schema-meta copy))))
      (setf meta (loop for (key member) on meta by #'cddr
                       unless (eq key :volatile) append (list key member)))
      (cond
        ((eq (object-field meta :role) :secret)
         (setf meta (loop for (key member) on meta by #'cddr
                          unless (member key '(:default :required))
                            append (list key member))))
        ((not (null (object-field meta :default)))
         (setf meta (loop for (key member) on meta by #'cddr
                          append (list key (if (eq key :default)
                                               (object-field (redact-secrets copy member) :value)
                                               member))))))
      (setf (schemastery:schema-meta copy) meta))
    (loop for (key child) on (schemastery:schema-dict-entries copy) by #'cddr
          do (setf (schemastery:schema-dict-entries copy)
                   (let ((entries (copy-list (schemastery:schema-dict-entries copy))))
                     (setf (getf entries key) (plain-schema child))
                     entries)))
    (when (schemastery:schema-inner copy)
      (setf (schemastery:schema-inner copy) (plain-schema (schemastery:schema-inner copy))))
    (loop for child in (schemastery:schema-list copy)
          do (setf (schemastery:schema-list copy)
                   (mapcar (lambda (member)
                             (if (eq member child) (plain-schema child) member))
                           (schemastery:schema-list copy))))
    copy))

(defun volatile-form (schema)
  "The editable form of SCHEMA: its volatile fields, or NIL when none is live.

A volatile node contributes itself; an object contributes an object of its
volatile subfields; anything else contributes nothing."
  (cond
    ((object-field (schemastery:schema-meta schema) :volatile) (plain-schema schema))
    ((eq (schemastery:schema-type schema) :object)
     (let ((fields '()))
       (loop for (key child) on (schemastery:schema-dict-entries schema) by #'cddr
             for field = (volatile-form child)
             when field
               do (setf fields (append fields (list key field))))
       (when fields (schemastery:schema-object fields))))
    (t nil)))

(defun %expression-p (value)
  "Whether VALUE is an unevaluated `!!js' expression, kept whole."
  (and (consp value)
       (= 2 (length value))
       (eq (car value) :__js-expr)
       (stringp (cadr value))))

(defun project-form (schema value)
  "Project VALUE onto the fields SCHEMA declares, excluding ordinary configuration."
  (if (and (eq (schemastery:schema-type schema) :object)
           (consp value)
           (not (stringp value))
           (not (%expression-p value)))
      (let ((projected '()))
        (loop for (key child) on (schemastery:schema-dict-entries schema) by #'cddr
              do (let ((field (object-field value key)))
                   (when field
                     (setf projected (append projected
                                             (list key (project-form child field)))))))
        projected)
      value))

(defun is-volatile-path (schema path)
  "Whether PATH, from SCHEMA's root, lies beneath a declared volatile node."
  (if (object-field (schemastery:schema-meta schema) :volatile)
      t
      (let ((key (first path)))
        (when key
          (let ((child (object-field (schemastery:schema-dict-entries schema) key)))
            (when child
              (is-volatile-path child (rest path))))))))
