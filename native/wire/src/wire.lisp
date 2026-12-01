;;;; wire.lisp --- the four exits as named, inspectable objects
;;;;
;;;; I1 of docs/native-architecture.md says the wire plist appears only at four
;;;; exits and that the codecs are generic functions, not scattered GETFs.  This
;;;; system makes an exit an object: a name, an encoder, an optional decoder, and
;;;; the documentation a reader needs to know which representation the exit owns.
;;;;
;;;; Registration is explicit (the composition root registers the exits it ships),
;;;; so a process can state exactly which wire formats it speaks.  The protocol
;;;; deliberately does not normalize representations: each exit owns its own wire
;;;; model (the session's keyword model, the tool result's string keys), because
;;;; normalizing across exits is how the two models get confused.

(in-package #:eikonal.harness.native.wire)

(defclass wire-exit ()
  ((name :initarg :name :reader wire-exit-name)
   (encode :initarg :encode :reader wire-exit-encode)
   (decode :initarg :decode :initform nil :reader wire-exit-decode)
   (documentation :initarg :documentation :initform nil
                  :reader wire-exit-documentation))
  (:documentation
   "One wire exit: a name, an ENCODE function from object to wire plist, and an
optional DECODE function from wire plist to object.

A name is a keyword, because it is a registry key and keywords are what the
composition's rows can state without a package dependency."))

(defvar *wire-exits* (make-hash-table :test #'eq)
  "Registered exits, keyed by name.  The composition root populates this once.")

(defun wire-exit-p (value)
  (typep value 'wire-exit))

(defun make-wire-exit (&key name encode decode documentation)
  "Build one wire exit, refusing a declaration that could not work."
  (unless (keywordp name)
    (error 'invalid-wire-exit :reason (format nil "name ~s is not a keyword" name)))
  (unless (functionp encode)
    (error 'invalid-wire-exit :reason (format nil "encode ~s is not a function" encode)))
  (when (and decode (not (functionp decode)))
    (error 'invalid-wire-exit :reason (format nil "decode ~s is not a function" decode)))
  (make-instance 'wire-exit :name name :encode encode :decode decode
                            :documentation documentation))

(defun register-wire-exit (exit &key replace)
  "Register EXIT under its name and answer it.

A duplicate is refused unless REPLACE is stated; replacing is a deliberate act
(after a wire change), never the default, because two exits for one format is how
a process starts writing bytes it cannot read back."
  (check-type exit wire-exit)
  (let ((name (wire-exit-name exit)))
    (when (and (nth-value 1 (gethash name *wire-exits*)) (not replace))
      (error 'duplicate-wire-exit :name name))
    (setf (gethash name *wire-exits*) exit)))

(defun find-wire-exit (name &key (errorp t))
  "The exit registered as NAME, or NIL when ERRORP is false."
  (multiple-value-bind (exit present-p) (gethash name *wire-exits*)
    (cond (present-p exit)
          (errorp (error 'unknown-wire-exit :name name))
          (t nil))))

(defun wire-exit-names ()
  "Every registered name, sorted for a stable report."
  (sort (loop for name being the hash-keys of *wire-exits* collect name)
        #'string< :key #'prin1-to-string))

(defun %resolve (exit-or-name)
  (if (wire-exit-p exit-or-name)
      exit-or-name
      (find-wire-exit exit-or-name)))

(defun encode-wire (exit-or-name object)
  "Answer OBJECT as the wire plist EXIT-OR-NAME produces."
  (let* ((exit (%resolve exit-or-name))
         (encoded (funcall (wire-exit-encode exit) object)))
    (unless (listp encoded)
      (error 'invalid-wire-exit
             :reason (format nil "~s answered ~s, not a plist"
                             (wire-exit-name exit) encoded)))
    encoded))

(defun decode-wire (exit-or-name plist)
  "Read PLIST into the object EXIT-OR-NAME owns."
  (let* ((exit (%resolve exit-or-name))
         (decode (wire-exit-decode exit)))
    (unless decode
      (error 'decode-not-supported :name (wire-exit-name exit)))
    (funcall decode plist)))
