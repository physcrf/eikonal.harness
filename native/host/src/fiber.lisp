;;;; fiber.lisp --- the disposal boundary of a scope
;;;;
;;;; Every host context owns a fiber.  The fiber is where the scope's cleanup
;;;; lives: effects, listeners, provisions, and mounted services are recorded
;;;; as cleanup records, and disposing the fiber runs them newest first.  A
;;;; child scope disposes before its parent, so a group's services are torn down
;;;; while the realm that owns their dependencies is still running.
;;;
;;;; A service activation runs inside an EFFECT-FRAME.  Effects and provisions
;;;; it registers are collected in that frame first, which is what makes a
;;;; failed activation roll back exactly what it registered, even though the
;;;; service read and wrote the surrounding context.

(in-package #:eikonal.harness.native.host)

(defstruct (effect (:constructor make-effect (&key label)))
  "One disposed-once effect: the disposers its thunk returned."
  (label nil)
  (disposers '())
  (live t))

(defstruct (effect-frame (:constructor make-effect-frame))
  "The cleanup collected during one service activation."
  (disposers '()))

(defstruct (mount-record (:constructor make-mount-record (&key context service frame)))
  "One active service mount."
  (context nil)
  (service nil)
  (frame nil)
  (done nil))

(defvar *effect-frame* nil
  "The frame effects and provisions are collected in, when a service is activating.")

(defvar *current-entry* nil
  "The loader entry whose hosted rule is being instantiated.")

(defvar *fiber-uid-counter* 0
  "Source of the per-image fiber identity numbers.")

(defclass host-fiber ()
  ((uid :initform (incf *fiber-uid-counter*) :reader fiber-uid)
   (context :initarg :context :initform nil :accessor fiber-context)
   (parent :initarg :parent :initform nil :accessor fiber-parent)
   (state :initarg :state :initform :active :accessor fiber-state)
   (error :initarg :error :initform nil :accessor fiber-error)
   (cleanups :initform '() :accessor fiber-cleanups)
   (mounts :initform '() :accessor fiber-mounts))
  (:documentation
   "The lifecycle state and cleanup list of one host context.

STATE is one of :PENDING (a loader entry not yet mounted), :LOADING (activating),
:ACTIVE, :FAILED (activation signalled; FIBER-ERROR carries the cause), or
:DISPOSED."))

(defun host-fiber-p (value)
  (typep value 'host-fiber))

(defun fiber-ctx (value)
  "The context of VALUE: a fiber's context, or VALUE itself when it is already one.

A context and its fiber are two views of the same scope, so callers that hold
either can ask the same questions."
  (if (typep value 'host-fiber) (fiber-context value) value))

(defun fiber-assert-active (fiber)
  "Signal INACTIVE-EFFECT-ERROR unless FIBER can still acquire effects."
  (unless (member (fiber-state fiber) '(:pending :loading :active))
    (error 'inactive-effect-error))
  t)

(defun fiber-await (fiber)
  "Settle FIBER and re-signal the failure it recorded, if any.

A host is synchronous, so there is no transition to drive: a :PENDING entry was
already settled by the loader, and a :LOADING fiber can only be observed from
inside its own activation, where waiting would deadlock.  The one thing left is
the contract the caller relies on: a failed fiber re-signals its error."
  (when (and (eq (fiber-state fiber) :failed) (fiber-error fiber))
    (error (fiber-error fiber)))
  fiber)

(defun fiber-state-name (fiber)
  "FIBER's state as a lower-case string, for reports."
  (string-downcase (symbol-name (fiber-state fiber))))

;;; EFFECT-P is the DEFSTRUCT predicate below; it is exported so a caller that
;;; receives a cleanup record can tell an effect from a mount record.

(defun effect-live-p (effect)
  "Whether EFFECT has not run yet."
  (and (effect-p effect) (effect-live effect)))

(defun %normalize-effect (value)
  "VALUE as a list of disposers."
  (cond
    ((null value) '())
    ((functionp value) (list value))
    ((and (consp value) (every #'functionp value)) (copy-list value))
    (t (error 'invalid-effect-error :value value))))

(defun %effect-target (fiber)
  "Where the next cleanup of FIBER belongs."
  (or *effect-frame* fiber))

(defun %register-cleanup (fiber cleanup)
  "Record CLEANUP on FIBER, or on the activation frame when one is active."
  (let ((target (%effect-target fiber)))
    (if (eq target fiber)
        (push cleanup (fiber-cleanups fiber))
        (push cleanup (effect-frame-disposers target))))
  cleanup)

(defun %run-effect (effect)
  "Run EFFECT's disposers newest first, once."
  (when (effect-live effect)
    (setf (effect-live effect) nil)
    (dolist (disposer (reverse (effect-disposers effect)))
      (funcall disposer)))
  nil)

(defun run-effect (effect)
  "Run EFFECT's disposers newest first, once.  Answers NIL."
  (%run-effect effect))

(defun %run-effect-frame (frame)
  "Run the cleanup collected in FRAME newest first.

The frame's list is PUSH-ordered, so it is already newest first.  A frame holds
effect records (what CONTEXT-EFFECT and CONTEXT-PROVIDE register) and may hold a
plain disposer; both shapes are run here."
  (dolist (cleanup (effect-frame-disposers frame))
    (typecase cleanup
      (effect (%run-effect cleanup))
      (t (funcall cleanup))))
  nil)
