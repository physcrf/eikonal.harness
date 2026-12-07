;;;; inbox.lisp --- the two structural Inbox placeholders
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop-testkit (src/inbox.ts).
;;;;
;;;; A mutable in-memory Inbox stub for tests that exercise only the public queue
;;;; operations, and a fail-fast placeholder for Agent stubs whose tests do not
;;;; exercise Inbox behavior at all.  Neither writes to a Session: durable events,
;;;; projection validation, and live Inbox notifications require an Agent created
;;;; by the AgentLoop test harness.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class per stub, not an object literal
;;;;     `Inbox' is an interface upstream and an abstract class here
;;;;     (EIKONAL.HARNESS.CORE.AGENT:INBOX), so each stub is a subclass of it rather than an
;;;;     anonymous object: a forgotten operation fails at the call instead of
;;;;     being silently absent.
;;;;
;;;;   The backing store is two lists, and readers answer a general vector
;;;;     `pending' is a record of two `UserMessage[]'.  A JSON array is a general
;;;;     vector in this port, so each reader coerces its list to a vector — the
;;;;     same value type the production `react-loop-inbox' answers — and the
;;;;     splice arithmetic works on the list.
;;;;
;;;;   The target is a keyword
;;;;     `InboxTarget' is the closed union `'next-turn' | 'next-step'', which this
;;;;     port spells as the keywords `:NEXT-TURN' and `:NEXT-STEP'.
;;;;
;;;;   The fail-fast stub signals a condition
;;;;     `rejectMutation' threw a bare `Error'; here it is
;;;;     UNSUPPORTED-INBOX-MUTATION-ERROR, so a caller can catch the refusal by
;;;;     class rather than by matching text.
;;;;
;;;;   The splice arithmetic is unchanged
;;;;     A negative start counts back from the end and every bound clamps to the
;;;;     list, exactly as `Array.prototype.splice' does; the answer is the removed
;;;;     messages as a vector.

(in-package #:eikonal.harness.test-support.agent-loop-testkit)

;;; ---------------------------------------------------------------------------
;;; The mutable in-memory stub
;;; ---------------------------------------------------------------------------

(defclass inbox-stub (inbox)
  ((pending-next-turn :initform '() :accessor %pending-next-turn)
   (pending-next-step :initform '() :accessor %pending-next-step))
  (:documentation
   "A process-local mutable Inbox backed by two lists.

The base class's own two slots go unused, as the production inbox's do: this
implementation keeps the queue itself, and the readers answer a snapshot vector."))

(defun %stub-pending (box target)
  "BOX's pending list for TARGET."
  (if (eq target :next-turn)
      (%pending-next-turn box)
      (%pending-next-step box)))

(defun %stub-set-pending (box target value)
  "Replace BOX's pending list for TARGET with VALUE."
  (if (eq target :next-turn)
      (setf (%pending-next-turn box) value)
      (setf (%pending-next-step box) value)))

(defun %stub-locate (box id)
  "Locate ID across BOX's two queues, answering (:TARGET T :INDEX I) or NIL."
  (dolist (target '(:next-turn :next-step))
    (let ((index (position id (%stub-pending box target)
                           :key #'message-id :test #'equal)))
      (when index
        (return (list :target target :index index))))))

(defmethod inbox-next-turn ((box inbox-stub))
  "The prompts awaiting individual turns."
  (coerce (%pending-next-turn box) 'vector))

(defmethod inbox-next-step ((box inbox-stub))
  "The input awaiting the next step boundary."
  (coerce (%pending-next-step box) 'vector))

(defmethod inbox-clear ((box inbox-stub))
  "Drop both pending lists."
  (setf (%pending-next-step box) '()
        (%pending-next-turn box) '())
  nil)

(defmethod inbox-append ((box inbox-stub) target message)
  "Append MESSAGE to the pending list TARGET names."
  (%stub-set-pending box target (append (%stub-pending box target) (list message)))
  nil)

(defmethod inbox-prepend ((box inbox-stub) target message)
  "Prepend MESSAGE to the pending list TARGET names."
  (%stub-set-pending box target (cons message (%stub-pending box target)))
  nil)

(defmethod inbox-replace ((box inbox-stub) id new-message)
  "Replace one pending message in place, answering whether it was still pending."
  (let ((location (%stub-locate box id)))
    (if (null location)
        nil
        (let* ((target (getf location :target))
               (index (getf location :index))
               (list (copy-list (%stub-pending box target))))
          (setf (nth index list) new-message)
          (%stub-set-pending box target list)
          t))))

(defmethod inbox-remove ((box inbox-stub) id)
  "Remove one pending message, answering whether it was still pending."
  (let ((location (%stub-locate box id)))
    (if (null location)
        nil
        (let* ((target (getf location :target))
               (index (getf location :index))
               (list (%stub-pending box target)))
          (%stub-set-pending box target
                             (append (subseq list 0 index)
                                     (subseq list (1+ index))))
          t))))

(defmethod inbox-splice ((box inbox-stub) target start delete-count inserted)
  "Apply standard splice semantics, answering the removed messages."
  (let* ((list (%stub-pending box target))
         (offset (truncate start))
         (actual-start (if (minusp offset)
                           (max (+ (length list) offset) 0)
                           (min offset (length list))))
         (actual-delete (min (max (truncate delete-count) 0)
                             (- (length list) actual-start)))
         (removed (subseq list actual-start (+ actual-start actual-delete))))
    (%stub-set-pending box target
                       (append (subseq list 0 actual-start)
                               (coerce inserted 'list)
                               (subseq list (+ actual-start actual-delete))))
    (coerce removed 'vector)))

(defun create-inbox-stub ()
  "One mutable in-memory Inbox backed by two process-local lists."
  (make-instance 'inbox-stub))

;;; ---------------------------------------------------------------------------
;;; The fail-fast placeholder
;;; ---------------------------------------------------------------------------

(defclass unsupported-inbox (inbox)
  ()
  (:documentation
   "An Inbox whose pending lists are empty and whose every mutation refuses.

For Agent stubs whose tests never exercise Inbox behavior: any unexpected
dependency fails at the first touch rather than altering a queue."))

(defun %reject-mutation ()
  "Refuse a mutation of the fail-fast stub."
  (error 'unsupported-inbox-mutation-error))

(defmethod inbox-next-turn ((box unsupported-inbox))
  (declare (ignore box))
  (vector))

(defmethod inbox-next-step ((box unsupported-inbox))
  (declare (ignore box))
  (vector))

(defmethod inbox-clear ((box unsupported-inbox))
  (declare (ignore box))
  (%reject-mutation))

(defmethod inbox-append ((box unsupported-inbox) target message)
  (declare (ignore box target message))
  (%reject-mutation))

(defmethod inbox-prepend ((box unsupported-inbox) target message)
  (declare (ignore box target message))
  (%reject-mutation))

(defmethod inbox-replace ((box unsupported-inbox) id new-message)
  (declare (ignore box id new-message))
  (%reject-mutation))

(defmethod inbox-remove ((box unsupported-inbox) id)
  (declare (ignore box id))
  (%reject-mutation))

(defmethod inbox-splice ((box unsupported-inbox) target start delete-count inserted)
  (declare (ignore box target start delete-count inserted))
  (%reject-mutation))

(defun unsupported-inbox ()
  "One fail-fast Inbox placeholder whose every mutation refuses."
  (make-instance 'unsupported-inbox))
