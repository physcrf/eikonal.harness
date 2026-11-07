;;;; helpers.lisp --- the private value helpers the three runtime files share
;;;;
;;;; There is no corresponding upstream file.  Upstream's three runtime files
;;;; each restate or import the handful of operations below from the `dsh-util-*'
;;;; packages and from JavaScript's own runtime; the sibling v0-to-v1 package
;;;; keeps its versions in `validation-helpers.lisp' and `payload-validation.lisp'
;;;; under the same private names, but does not export them, so this package
;;;; cannot import them and states them once here instead.
;;;;
;;;; What each helper answers on this port's JSON value model:
;;;;
;;;;   %MEMBER-PRESENT-P  is the original's `Object.hasOwn'.  NIL is JSON false
;;;;                      here, so an indexed read cannot tell a member that is
;;;;                      present and false from one that is absent, and the walk
;;;;                      is the presence test the whole module relies on.
;;;;   %ARRAY-P           is the original's `Array.isArray'.  An array is a
;;;;                      general vector, and a string is a vector too, so the
;;;;                      element type is what separates the two.
;;;;   %SAFE-INTEGER-P    is `Number.isSafeInteger'.  It is a predicate here
;;;;                      because a timestamp gap is admitted rather than
;;;;                      converted; the counting entry points are
;;;;                      SESSION-FORMAT-COUNT and SESSION-FORMAT-SAFE-INTEGER.
;;;;   %MEMBER-NAME       renders a member name the way the released log spells
;;;;                      it: lower camel case, recovered from the kebab keyword.
;;;;                      A refusal that names a runtime key uses it.
;;;;   %KEY-TEXT          renders a value the way `JSON.stringify' would, which
;;;;                      for an event type is its downcased name in quotes.
;;;;   %RENDER            renders a value the way a template literal would, which
;;;;                      is what a bare `${…}' interpolation in a refusal is.
;;;;   %EVENT-LABEL       is the original's `` `${type} ${seq}' '', downcased
;;;;                      because an event type is a keyword here.

(in-package #:eikonal.harness.session.session-format-v1-to-v2)

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.")

(defun %member-present-p (record key)
  "Whether RECORD carries KEY at all, whether or not its value is NIL."
  (loop for tail on record by #'cddr
        thereis (eq (car tail) key)))

(defun %array-p (value)
  "Whether VALUE is a JSON array here, which is a general vector."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %safe-integer-p (value)
  "Whether VALUE is an integer a JavaScript reader represents exactly."
  (and (integerp value)
       (<= (- +max-safe-integer+) value +max-safe-integer+)))

(defun %member-name (key)
  "KEY as the released log spells a member: lower camel case.

A member name is rendered for a refusal, and the released wire spells these
names `parentSession', `supportsTools', and so on — the camel case the original's
message templates interpolate.  This port's keys are kebab keywords, so the
kebab name is turned back into the lower camel case the log wrote, which is what
keeps a refusal's wording identical across the two implementations."
  (if (symbolp key)
      (%lower-camel (symbol-name key))
      (format nil "~a" key)))

(defun %lower-camel (name)
  "NAME, a kebab symbol name, as lower camel case."
  (with-output-to-string (out)
    (loop with start = 0
          for dash = (position #\- name :start start)
          for word = (subseq name start dash)
          do (write-string (if (zerop start)
                               (string-downcase word)
                               (string-capitalize (string-downcase word)))
                           out)
          while dash
          do (setf start (1+ dash)))))

(defun %key-text (value)
  "VALUE as `JSON.stringify' renders it, which quotes a string or keyword."
  (if (symbolp value)
      (format nil "~s" (string-downcase (symbol-name value)))
      (format nil "~s" value)))

(defun %render (value)
  "VALUE as a template literal renders it, which quotes nothing."
  (cond ((stringp value) value)
        ((eq value t) "true")
        ((null value) "false")
        ((json-null-p value) "null")
        ((integerp value) (format nil "~d" value))
        ((symbolp value) (string-downcase (symbol-name value)))
        (t (format nil "~a" value))))

(defun %event-label (type seq)
  "TYPE and SEQ as the original's `` `${event.type} ${event.seq}' ''."
  (format nil "~(~a~) ~a" type seq))
