;;;; helpers.lisp --- the private value helpers the runtime files share
;;;;
;;;; There is no corresponding upstream file.  Upstream's four runtime files each
;;;; restate or import the handful of operations below from the `dsh-util-*'
;;;; packages and from JavaScript's own runtime; the sibling v0-to-v1 and
;;;; v1-to-v2 packages keep theirs private and do not export them, so this
;;;; package cannot import them and states them once here instead.
;;;;
;;;; What each helper answers on this port's JSON value model:
;;;;
;;;;   %RECORD            is the original's own `record': a value must be a JSON
;;;;                      object.  The empty object is +EMPTY-OBJECT+, a keyword,
;;;;                      so the reader below never calls GETF on it.
;;;;   %MEMBER-PRESENT-P  is the original's `Object.hasOwn'.  NIL is JSON false
;;;;                      here, so an indexed read cannot tell a member that is
;;;;                      present and false from one that is absent, and the walk
;;;;                      is the presence test the whole module relies on.
;;;;   %ARRAY-P           is the original's `Array.isArray'.  An array is a
;;;;                      general vector, and a string is a vector too, so the
;;;;                      element type is what separates the two.
;;;;   %MEMBER-NAME       renders a member name the way the released wire spells
;;;;                      it: lower camel case, recovered from the kebab keyword.
;;;;   %KEY-TEXT          renders a value the way `JSON.stringify' would.
;;;;   %TEXT              renders a value the way a template literal would.
;;;;   %IDENTITY-DIGEST   is `createHash("sha256")' — MD5 here, see below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The generated system id digest is MD5, not SHA-256
;;;;     `emitSystem' names one generated system message after a digest of the
;;;;     session id, the anchor sequence, and the anchor type.  Nothing verifies
;;;;     that digest and it never leaves the process: it is a message identity
;;;;     that has to be stable and to scatter anchors, and 128 bits does both.
;;;;     SBCL ships MD5, which is the same substitution EIKONAL.HARNESS.SPILL.SPILL-LOCAL
;;;;     and EIKONAL.HARNESS.LLM.LLM-DEEPSEEK already make for their namespace digests.  A
;;;;     caller compares generated identities to each other, never to a value a
;;;;     released harness wrote, so the spelling is invisible.

(in-package #:eikonal.harness.session.session-format-v2-to-v3)

;;; The V2 runtime's surface vocabulary.  It used to be defined twice — in
;;; V2-PAYLOAD with four members and in RELATIONSHIPS with five — and every file
;;; compiled before either definition referenced it.  The five-member set is the
;;; value the runtime actually saw (RELATIONSHIPS loads last), so it is stated
;;; once here, before V2-VALIDATION and V2-PAYLOAD compile.
(alexandria:define-constant +surface-types+
    '(:system/message :user/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The V2 event types that extend or replace the current surface span.

This is the V2 package's set, stated once here so V2-VALIDATION (which compiles
before V2-PAYLOAD) sees a definition.  It is a different symbol from the
V3-TO-V4 package's own +SURFACE-TYPES+, which includes :DEVELOPER/MESSAGE.")

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.")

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

(defun %field (record key)
  "The value RECORD holds for KEY, or NIL when it holds none.

GETF cannot read +EMPTY-OBJECT+, so the empty object is answered here rather
than at every use site."
  (if (eq record +empty-object+) nil (getf record key)))

(defun %object-length (record)
  "How many entries RECORD carries.

An object is a plist here, so a record's element count is twice its entry
count; the empty object is +EMPTY-OBJECT+ and carries none."
  (if (eq record +empty-object+) 0 (ash (length record) -1)))

(defun %object-keys (record)
  "The member names RECORD carries, in order."
  (if (eq record +empty-object+)
      nil
      (loop for (key) on record by #'cddr collect key)))

(defun %array-p (value)
  "Whether VALUE is a JSON array here, which is a general vector."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %safe-integer-p (value)
  "Whether VALUE is an integer a JavaScript reader represents exactly."
  (and (integerp value)
       (<= (- +max-safe-integer+) value +max-safe-integer+)))

(defun %member-name (key)
  "KEY as the released log spells a member: lower camel case."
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

(defun %text (value)
  "VALUE as a template literal renders it, which quotes nothing."
  (cond ((stringp value) value)
        ((eq value t) "true")
        ((null value) "false")
        ((json-null-p value) "null")
        ((integerp value) (format nil "~d" value))
        ((symbolp value) (string-downcase (symbol-name value)))
        (t (format nil "~a" value))))

(defun %identity-digest (text)
  "The hexadecimal digest that names one generated system message.

See the file header for why this is MD5 rather than the original's SHA-256."
  (let ((digest (sb-md5:md5sum-sequence
                 (sb-ext:string-to-octets text :external-format :utf-8))))
    (with-output-to-string (out)
      (loop for byte across digest do (format out "~2,'0x" byte)))))
