;;;; validation-helpers.lisp --- the two shape checks every validator shares
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/validation-helpers.ts.
;;;;
;;;; Two predicates used by every file in this module.  One requires a value to
;;;; be a JSON object at all, and the other requires an object to carry exactly
;;;; the members a released generation declared — no more, and nothing missing.
;;;; They live together because the second is what the first is always followed
;;;; by, and because all three generations of the released validators read the
;;;; same two rules.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Presence is walked, not asked of the object
;;;;     `Object.hasOwn(record, key)' distinguishes an absent member from one
;;;;     whose value is false.  NIL is JSON false here, and `(getf record key)'
;;;;     answers NIL for both, so the walk is explicit: a required member that is
;;;;     present and false is admitted, which is what the original admits too.
;;;;   A member name renders as the wire spells it
;;;;     `${JSON.stringify(key)}' renders the string key the original indexed
;;;;     with.  Keys are keywords here, so the rendering downcases the name and
;;;;     adds the quotes, which is what the JSON writer of this port spells that
;;;;     same key as.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

(defun %key-text (key)
  "KEY as a quoted JSON member name, which is how a refusal names a member.

A keyword renders by its downcased name, because that is the spelling
EIKONAL.HARNESS.UTIL.JSON writes it as and reads it back from; anything else is printed as it
stands, having no wire spelling to honour."
  (if (symbolp key)
      (format nil "~s" (string-downcase (symbol-name key)))
      (format nil "~s" key)))

(defun %member-present-p (record key)
  "Whether RECORD carries KEY at all, whether or not its value is NIL.

A plist walk rather than an indexed read, because NIL is JSON false here and the
indexed read cannot tell a member that is present and false from one that is
absent."
  (loop for tail on record by #'cddr
        thereis (eql (car tail) key)))

(defun released-v0-record (value label)
  "Admit VALUE as one plain JSON object, and answer it.

LABEL names the subject in the refusal."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a must be a JSON object" label)))
  value)

(defun assert-released-v0-keys (record required &optional optional label)
  "Require every member in REQUIRED and no member outside REQUIRED and OPTIONAL.

LABEL names the subject in either refusal.  The unexpected member is reported
before the missing one, which is the order the original checks them in."
  (let ((unexpected (loop for tail on record by #'cddr
                          for key = (car tail)
                          unless (or (member key required :test #'eq)
                                     (member key optional :test #'eq))
                            return key)))
    (when unexpected
      (error 'session-format-error
             :message (format nil "~a has unexpected member ~a" label (%key-text unexpected)))))
  (let ((missing (loop for key in required
                       unless (%member-present-p record key) return key)))
    (when missing
      (error 'session-format-error
             :message (format nil "~a lacks required member ~a" label (%key-text missing)))))
  nil)
