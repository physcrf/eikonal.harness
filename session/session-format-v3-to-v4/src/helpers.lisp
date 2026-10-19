;;;; helpers.lisp --- the private readers the conversion files share
;;;;
;;;; There is no corresponding upstream file.  Its conversions import the handful
;;;; of readers below from the `dsh-session-format' package, and the sibling
;;;; v0-to-v1/v1-to-v2/v2-to-v3 packages keep their own copies private (see
;;;; `session-format-v2-to-v3/src/helpers.lisp'), so this package states its own.
;;;;
;;;; What each helper answers on this port's JSON value model:
;;;;
;;;;   %FIELD      is `record[key]'.  A logical event is a plist keyed by
;;;;               keywords, and the empty object is +EMPTY-OBJECT+, a keyword,
;;;;               so GETF is never called on it.
;;;;   %RECORD     is the original's `record': a value must be a JSON object.
;;;;   %ARRAY-P    is `Array.isArray'.  An array is a general vector; a string is
;;;;               a vector too, so the element type is what separates them.
;;;;   %TEXT       renders a value the way a template literal would, which is what
;;;;               the diagnostics name.
;;;;   %TYPE-TEXT  renders an event type the way the wire spells it: the released
;;;;               row's own slash-separated name, recovered from the keyword.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun %field (record key)
  "The value RECORD holds for KEY, or NIL when it holds none."
  (if (eq record +empty-object+) nil (getf record key)))

(defun %record (value label)
  "Admit VALUE as one plain JSON object, and answer it."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a must be an object" label)))
  value)

(defun %member-present-p (record key)
  "Whether RECORD carries KEY at all, whether or not its value is NIL.

+EMPTY-OBJECT+ carries no member, and CONSP is what tells it from a plist."
  (and (consp record)
       (loop for tail on record by #'cddr
             thereis (eq (car tail) key))))

(defun %array-p (value)
  "Whether VALUE is a JSON array here, which is a general vector."
  (and (vectorp value) (not (stringp value))))

(defun %object-keys (record)
  "The member names RECORD carries, in order."
  (if (eq record +empty-object+)
      nil
      (loop for (key) on record by #'cddr collect key)))

(defun %object-length (record)
  "How many entries RECORD carries.

An object is a plist here, so a record's element count is twice its entry count;
the empty object is +EMPTY-OBJECT+ and carries none."
  (if (eq record +empty-object+) 0 (ash (length record) -1)))

(defun %type-tag (value label)
  "VALUE as a keyword tag, accepting a nonempty wire string too.

A decoded row spells its block and chunk tags as keywords; a row that reached a
caller without decoding may still hold the wire string.  Both name the same tag,
so the answer is the keyword."
  (cond
    ((and (keywordp value) value) value)
    ((and (stringp value) (plusp (length value)))
     (intern (string-upcase value) :keyword))
    (t (error 'session-format-error
              :message (format nil "format v4 ~a requires a string with content"
                               label)))))

(defun %text (value)
  "VALUE rendered as a template literal would render it in the original's prose."
  (typecase value
    (string value)
    (null "undefined")
    (symbol (string-downcase (symbol-name value)))
    (t (format nil "~a" value))))

(defun %type-text (type)
  "TYPE as the released wire spells it, e.g. the keyword :SYSTEM/MESSAGE as
\"system/message\"."
  (%text type))
