;;;; context.lisp --- the sink a restore ends in
;;;;
;;;; Port of packages/session/session-format/src/context.ts.
;;;;
;;;; One migration context that retains what it is handed instead of passing it
;;;; on: the terminal sink of every restore, so the events a row decoder emitted
;;;; and the ones every stage settled are the restore's answer.
;;;;
;;;; One difference from the original.  A retained event is appended to a vector
;;;; with a fill pointer, and `vector-push-extend' may relocate the vector, so
;;;; the growth is done here and the answer stored back into the slot — the same
;;;; care EIKONAL.HARNESS.CORE.SESSION's own log vector takes.  The contract is therefore
;;;; about contents, not identity: a caller that holds the vector across further
;;;; emissions may be holding the old one.

(in-package #:eikonal.harness.session.session-format)

(defstruct (session-format-event-collector
            (:constructor make-session-format-event-collector ()))
  "Migration output context that expands compact runs into retained events.

VALUES is the retained events in source order, as a vector with a fill pointer.
It is never frozen: it is the caller's to read, and a restore answers it as the
current artifact's event list."
  (values (make-array 8 :adjustable t :fill-pointer 0)))

(defun %collector-retain (collector event)
  "Append EVENT to COLLECTOR's retained events, growing the vector if needed."
  (let ((values (session-format-event-collector-values collector)))
    (when (= (fill-pointer values) (array-dimension values 0))
      (setf values (adjust-array values (max 4 (* 2 (array-dimension values 0)))))
      (setf (session-format-event-collector-values collector) values))
    (vector-push event values)))

(defmethod emit-event ((collector session-format-event-collector) event)
  "Retain one settled event."
  (%collector-retain collector event)
  nil)

(defmethod emit-run ((collector session-format-event-collector) run)
  "Expand one compact run directly into retained events.

A run reaches this sink only when no stage had a handler for its type, so the
expansion is the whole of what can be done with it — and it is done event by
event, which is why the intermediate array the original's `Iterable' avoids
building is not built here either."
  (map nil (lambda (event) (%collector-retain collector event))
       (funcall (session-format-event-run-expand run)))
  nil)
