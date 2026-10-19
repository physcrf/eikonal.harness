;;;; deque.lisp --- a circular deque for queues that retain entries
;;;;
;;;; Port of packages/util/deque/src/index.ts.
;;;;
;;;; Storage is a circular vector with a head index and a live count.  PUSH-BACK
;;;; writes at head + count, PUSH-FRONT moves the head back, and POP-FRONT clears
;;;; the slot it removed, so a popped entry is released at once instead of being
;;;; kept alive by the storage until something overwrites it.  The storage
;;;; doubles when it fills and halves once the live count falls to a quarter of
;;;; it, so a queue that drains and refills does not hold a peak-size vector
;;;; forever.
;;;;
;;;; The original's `undefined` is NIL here, which is why a deque holding NIL
;;;; and an empty deque both answer NIL to POP-FRONT: SIZE is what tells them
;;;; apart, as the original's own comment says.  Its `buffer` is private and so
;;;; is this one; the tests that pin retention read it through the package's own
;;;; accessor rather than through a public query.

(in-package #:eikonal.harness.util.deque)

(defconstant +min-capacity+ 16
  "Slots the storage falls back to, and never goes below.")

(defclass deque ()
  ((buffer :initform (make-array +min-capacity+ :initial-element nil)
           :accessor deque-buffer
           :documentation "The circular storage, of which COUNT slots hold entries.")
   (head :initform 0
         :accessor deque-head
         :documentation "The slot holding the oldest entry.")
   (count :initform 0
          :accessor deque-size
          :documentation "How many entries are available to remove."))
  (:documentation
   "A circular deque with amortized constant-time insertion and removal.

Entries are held by reference and never copied, and a removed one is cleared
before the storage is compacted, so the storage cannot keep a dead entry alive."))

(defmethod print-object ((deque deque) stream)
  "Print DEQUE as how many entries it holds and how much storage it uses."
  (print-unreadable-object (deque stream :type t :identity t)
    (format stream "~d entr~:@p in ~d slot~:p"
            (deque-size deque) (length (deque-buffer deque)))))

;;; ---------------------------------------------------------------------------
;;; Storage
;;; ---------------------------------------------------------------------------

(defun %resize (deque capacity)
  "Copy DEQUE's live entries into fresh storage of CAPACITY slots.

The entries are copied oldest first, so the head moves to slot 0 and the ring
becomes contiguous again."
  (let ((buffer (deque-buffer deque))
        (length (length (deque-buffer deque)))
        (next (make-array capacity :initial-element nil))
        (source (deque-head deque)))
    (dotimes (index (deque-size deque))
      (setf (aref next index) (aref buffer source))
      (incf source)
      (when (= source length) (setf source 0)))
    (setf (deque-buffer deque) next
          (deque-head deque) 0)))

(defun %ensure-capacity (deque)
  "Double DEQUE's storage when every slot is taken.

Called before an insertion, so a full storage is one whose count equals its
length."
  (when (= (deque-size deque) (length (deque-buffer deque)))
    (%resize deque (* 2 (length (deque-buffer deque))))))

(defun %compact (deque)
  "Halve DEQUE's storage once its live entries fall to a quarter of it.

Called after a removal.  An empty deque drops its head as well, so the next
entry starts at slot 0 rather than wherever the last one left off."
  (let ((count (deque-size deque))
        (capacity (length (deque-buffer deque))))
    (cond ((zerop count) (setf (deque-head deque) 0))
          ((and (> capacity +min-capacity+)
                (<= count (floor capacity 4)))
           (%resize deque (max +min-capacity+ (floor capacity 2)))))))

;;; ---------------------------------------------------------------------------
;;; Operations
;;; ---------------------------------------------------------------------------

(defun deque-push-back (deque value)
  "Append VALUE after the current tail."
  (%ensure-capacity deque)
  (let* ((buffer (deque-buffer deque))
         (length (length buffer))
         (tail (+ (deque-head deque) (deque-size deque))))
    (setf (aref buffer (if (< tail length) tail (- tail length))) value)
    (incf (deque-size deque)))
  (values))

(defun deque-push-front (deque value)
  "Insert VALUE before the current head."
  (%ensure-capacity deque)
  (let ((buffer (deque-buffer deque)))
    (setf (deque-head deque)
          (if (zerop (deque-head deque)) (1- (length buffer)) (1- (deque-head deque))))
    (setf (aref buffer (deque-head deque)) value)
    (incf (deque-size deque)))
  (values))

(defun deque-pop-front (deque)
  "Remove and return the oldest entry, or NIL when DEQUE is empty.

The slot is cleared before the storage is compacted, so a value the caller still
holds is not kept reachable by the deque.  A deque whose entries include NIL
answers NIL here too; DEQUE-SIZE is what tells the two apart."
  (when (plusp (deque-size deque))
    (let* ((buffer (deque-buffer deque))
           (value (aref buffer (deque-head deque))))
      (setf (aref buffer (deque-head deque)) nil)
      (setf (deque-head deque)
            (if (= (1+ (deque-head deque)) (length buffer)) 0 (1+ (deque-head deque))))
      (decf (deque-size deque))
      (%compact deque)
      value)))

(defun deque-clear (deque)
  "Drop every entry and release the storage the deque had grown into."
  (setf (deque-buffer deque) (make-array +min-capacity+ :initial-element nil)
        (deque-head deque) 0
        (deque-size deque) 0)
  (values))
