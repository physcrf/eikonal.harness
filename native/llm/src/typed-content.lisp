;;;; typed-content.lisp --- the typed tool-call content block
;;;;
;;;; Slice 4's tool-call half (docs/agent-loop-slice-plan.md): a scheduled call has
;;;; an object with the provider-issued id, the tool name, and the raw argument
;;;; string.  The scheduler already reads calls through CONTENT-BLOCK-* accessors,
;;;; so decoding at the agent loop's selection is enough; the other block tags stay
;;;; their wire plists until their own slice.

(in-package #:eikonal.harness.native.llm)

(defclass tool-call-block ()
  ((id :initarg :id :initform nil :reader %tool-call-block-id)
   (name :initarg :name :initform nil :reader %tool-call-block-name)
   (arguments :initarg :arguments :initform nil :reader %tool-call-block-arguments)
   (raw :initarg :raw :initform nil :reader tool-call-block-raw))
  (:documentation
   "One assistant tool call, read from its wire block.

RAW is the block plist this object was read from; ENCODE-TOOL-CALL-BLOCK answers
it unchanged.  The class is only the scheduler's view of a call -- the durable
event and the provider request still carry the block's wire shape."))

(defun tool-call-block-p (value)
  "Whether VALUE is a TOOL-CALL-BLOCK."
  (typep value 'tool-call-block))

(defmethod content-block-type ((block tool-call-block))
  :tool-call)

(defmethod content-block-id ((block tool-call-block))
  (%tool-call-block-id block))

(defmethod content-block-name ((block tool-call-block))
  (%tool-call-block-name block))

(defmethod content-block-arguments ((block tool-call-block))
  (%tool-call-block-arguments block))

(defun decode-tool-call-block (block)
  "Read the wire BLOCK into a TOOL-CALL-BLOCK, answering an object unchanged."
  (if (tool-call-block-p block)
      block
      (make-instance 'tool-call-block
                     :id (content-block-id block)
                     :name (content-block-name block)
                     :arguments (content-block-arguments block)
                     :raw block)))

(defun encode-tool-call-block (block)
  "Answer BLOCK as the wire block plist, or NIL when it has no source."
  (if (tool-call-block-p block)
      (tool-call-block-raw block)
      block))
