;;;; typed-message.lisp --- the typed message value and its wire codec
;;;;
;;;; Slice 3's first half (docs/messages-slice-plan.md): the message a provider,
;;;; the durable history, and one request all carry is an object with a role
;;;; subclass.  The constructors and every existing reader still speak the plist,
;;;; so DECODE-MESSAGE is an opt-in reader for the migration; ENCODE-MESSAGE
;;;; answers the plist a decoded object came from, byte for byte.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; The classes
;;; ---------------------------------------------------------------------------

(defclass typed-message ()
  ((id :initarg :id :initform nil :reader %message-id)
   (role :initarg :role :reader %message-role)
   (content :initarg :content :reader %message-content)
   (source :initarg :source :initform nil :reader %message-source)
   (tool-call-id :initarg :tool-call-id :initform nil :reader %message-tool-call-id)
   (is-error :initarg :is-error :initform nil :reader %message-is-error)
   (raw :initarg :raw :initform nil :reader message-raw))
  (:documentation
   "One provider-neutral message read into an object.

The plist this package still constructs holds the same members; RAW is the plist a
decoded object came from, and ENCODE-MESSAGE answers it unchanged while present.
A request-only user input carries no ID and no SOURCE, which is why both slots
default to NIL rather than being required."))

(defun message-p (value)
  "Whether VALUE is a typed MESSAGE object, the object half of the MESSAGE type."
  (typep value 'typed-message))

(defclass user-message (typed-message) () (:documentation "A :USER message."))
(defclass system-message (typed-message) () (:documentation "A :SYSTEM message."))
(defclass assistant-message (typed-message) () (:documentation "An :ASSISTANT message."))
(defclass developer-message (typed-message) () (:documentation "A :DEVELOPER message."))
(defclass tool-result-message (typed-message) ()
  (:documentation "A native V4 :TOOL answer, correlated with TOOL-CALL-ID."))

(defclass raw-message (typed-message) ()
  (:documentation
   "A message whose role this build does not know.

The envelope is still readable through the accessors; ENCODE-MESSAGE returns the
source plist unchanged."))

;;; ---------------------------------------------------------------------------
;;; Domain type (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; The durable log, one request, and every provider boundary carry a message; a
;;; decoded one is an object and a wire one is a plist, and both are one domain
;;; value to this package.  The class is TYPED-MESSAGE so the type name can name
;;; the union, the same split the session log uses for EVENT / SESSION-EVENT.

(deftype message ()
  "One provider-neutral message: the typed TYPED-MESSAGE or its wire plist."
  '(or typed-message list))

;;; ---------------------------------------------------------------------------
;;; Accessors, object side
;;; ---------------------------------------------------------------------------

(defmethod message-id ((message typed-message))
  (%message-id message))

(defmethod message-role ((message typed-message))
  (%message-role message))

(defmethod message-content ((message typed-message))
  (%message-content message))

(defmethod message-source ((message typed-message))
  (%message-source message))

(defgeneric message-tool-call-id (message)
  (:documentation "The call id a :TOOL message correlates with, or NIL."))

(defmethod message-tool-call-id (message)
  (%message-field message :tool-call-id))

(defmethod message-tool-call-id ((message typed-message))
  (%message-tool-call-id message))

(defgeneric message-is-error (message)
  (:documentation "Whether a :TOOL message states a failed result."))

(defmethod message-is-error (message)
  (%message-field message :is-error))

(defmethod message-is-error ((message typed-message))
  (%message-is-error message))

;;; ---------------------------------------------------------------------------
;;; The codec
;;; ---------------------------------------------------------------------------

(defparameter *message-classes*
  (let ((table (make-hash-table :test #'eq)))
    (setf (gethash :user table) 'user-message
          (gethash :system table) 'system-message
          (gethash :assistant table) 'assistant-message
          (gethash :developer table) 'developer-message
          (gethash :tool table) 'tool-result-message)
    table)
  "Role keyword to the class DECODE-MESSAGE builds.")

(declaim (inline %message-field))

(defun %message-field (plist key)
  "PLIST's value for KEY, the keyword-keyed member the wire uses here.

Pair walk for the same reason the stream reader has one: a member's value can
spell a key."
  (loop for (candidate value) on plist by #'cddr
        when (eq candidate key) return value))

(defun decode-message (plist)
  "Read the wire PLIST into the message object its `:role' names.

An unknown role answers a RAW-MESSAGE holding PLIST, so an out-of-repo role
survives a read/write round trip."
  (check-type plist message)
  (when (message-p plist)
    (return-from decode-message plist))
  (let* ((role (%message-field plist :role))
         (class (or (gethash role *message-classes*) 'raw-message)))
    (make-instance class
                   :id (%message-field plist :id)
                   :role role
                   :content (%message-field plist :content)
                   :source (%message-field plist :source)
                   :tool-call-id (%message-field plist :tool-call-id)
                   :is-error (%message-field plist :is-error)
                   :raw plist)))

(defgeneric encode-message (message)
  (:documentation
   "Answer MESSAGE as the wire plist this package's constructors build.

A decoded message answers its source plist unchanged; a constructed one is built
in the constructors' member order."))

(defmethod encode-message ((message typed-message))
  (or (message-raw message)
      (append (when (%message-id message) (list :id (%message-id message)))
              (list :role (%message-role message))
              (when (%message-tool-call-id message)
                (list :tool-call-id (%message-tool-call-id message)))
              (list :content (%message-content message))
              (when (%message-source message)
                (list :source (%message-source message)))
              (when (%message-is-error message)
                (list :is-error t)))))

(defmethod encode-message ((message raw-message))
  (or (message-raw message) (call-next-method)))

(defmethod encode-message (message)
  "Leave a non-message value alone.

The inbox and the request waterfall also carry context plists to the same splice
point; only a MESSAGE is converted, so the wire value passes through untouched."
  message)

;;; ENCODE-MESSAGE is a generic whose compatibility method passes a non-message
;;; value through untouched, so it carries no FTYPE: a proclamation narrower than
;;; the generic is clobbered when the DEFGENERIC loads, and §4 rule 1 says a
;;; generic's declaration must describe the generic's lambda list rather than the
;;; union of its methods.  Its typed method is the contract.

(declaim
 (ftype (function (t) boolean) message-p)
 (ftype (function ((or list typed-message))
                  (values &optional typed-message &rest t))
        decode-message)
 (ftype (function (t t) (values &optional typed-message &rest t))
        make-user-message)
 (ftype (function (t t) (values &optional typed-message &rest t))
        make-developer-message)
 (ftype (function (t t t &optional t) (values &optional typed-message &rest t))
        make-assistant-message)
 (ftype (function (string &optional t) (values &optional typed-message &rest t))
        make-system-message)
 (ftype (function (t t t) (values &optional typed-message &rest t))
        make-tool-result-message))

;;; ---------------------------------------------------------------------------
;;; Object constructors
;;; ---------------------------------------------------------------------------
;;; The create-* constructors answer the wire plist every existing caller reads;
;;; these answer the object over the same detached copy, so a caller migrating to
;;; the typed view keeps the byte-for-byte message the wire constructor built.

(defun make-user-message (content source)
  "Build one identified USER-MESSAGE over CONTENT and SOURCE."
  (decode-message (create-user-message content source)))

(defun make-developer-message (content source)
  "Build one identified DEVELOPER-MESSAGE over CONTENT and SOURCE."
  (decode-message (create-developer-message content source)))

(defun make-assistant-message (content provider model &optional replay-state)
  "Build one identified ASSISTANT-MESSAGE over CONTENT for the route."
  (decode-message (create-assistant-message content provider model replay-state)))

(defun make-system-message (text &optional plugin)
  "Build one identified SYSTEM-MESSAGE holding the rendered prompt TEXT."
  (decode-message (create-system-message text plugin)))

(defun make-tool-result-message (call-id content is-error)
  "Build one identified TOOL-RESULT-MESSAGE for CALL-ID."
  (decode-message (create-tool-result-message call-id content is-error)))

(defun %message-with-field (message key value)
  "MESSAGE with KEY bound to VALUE, as a fresh object that keeps its class.

The slots are read-only, so a replacement is a new instance; the source plist is
dropped because the object no longer equals it.  Only :CONTENT and :SOURCE are
used by the request projections today, and an unknown key leaves the message
unchanged."
  (let ((class (class-of message)))
    (case key
      (:content
       (make-instance class
                      :id (%message-id message)
                      :role (%message-role message)
                      :content value
                      :source (%message-source message)
                      :tool-call-id (%message-tool-call-id message)
                      :is-error (%message-is-error message)))
      (:source
       (make-instance class
                      :id (%message-id message)
                      :role (%message-role message)
                      :content (%message-content message)
                      :source value
                      :tool-call-id (%message-tool-call-id message)
                      :is-error (%message-is-error message)))
      (t message))))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------
;;; A message is the object a provider error and a REPL session both show first.
;;; The printer names the role, id, and block count and never the content: one
;;; message can hold the whole prompt or a tool result the user did not ask to
;;; see twice.

(defmethod print-object ((message typed-message) stream)
  "Print MESSAGE as its role, id, block count, and correlation, not its content."
  (print-unreadable-object (message stream :type t :identity t)
    (let ((content (%message-content message)))
      (format stream "~(~a~)~@[ id=~a~] blocks=~d~@[ call=~a~]~@[ error~]"
              (%message-role message)
              (%message-id message)
              (if (typep content 'sequence) (length content) 0)
              (%message-tool-call-id message)
              (%message-is-error message)))))

(defmethod describe-object ((message typed-message) stream)
  "Describe MESSAGE's identity, source, and block count for the REPL."
  (let ((content (%message-content message)))
    (format stream "~&~a~%  role: ~(~a~)~%  id: ~a~%  source: ~a~%"
            message
            (%message-role message)
            (or (%message-id message) "(none)")
            (or (%message-source message) "(none)"))
    (format stream "  blocks: ~d~%  tool-call-id: ~a~%  is-error: ~a~%  wire: ~a~%"
            (if (typep content 'sequence) (length content) 0)
            (or (%message-tool-call-id message) "(none)")
            (not (null (%message-is-error message)))
            (if (message-raw message) "source plist" "constructed"))))
