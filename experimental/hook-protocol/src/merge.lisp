;;;; merge.lisp --- folding matched hooks into one most-restrictive outcome
;;;;
;;;; Port of `merge.ts': permission precedence is deny > ask > allow; the first
;;;; `continue:false' stop is sticky; reasons for the winning rank are joined; and
;;;; context and system messages accumulate in hook order.
;;;;
;;;; Differences from the original:
;;;;   The outcome is a struct
;;;;     `MERGED-HOOK-OUTCOME' holds the decision, reason, stop flags, and the two
;;;;     accumulating lists with the same names.

(in-package #:eikonal.harness.experimental.hook-protocol)

(defparameter +merged-decisions+ '(:allow :ask :deny :none)
  "The single decision a hook point resolves to after merging.")

(defstruct (merged-hook-outcome (:constructor make-merged-hook-outcome
                                   (&key decision reason stop stop-reason
                                         additional-context system-messages)))
  "The folded outcome of every hook that matched one point."
  (decision :none)
  (reason nil)
  (stop nil)
  (stop-reason nil)
  (additional-context '())
  (system-messages '()))

(defun %decision-rank (decision)
  "The precedence rank of DECISION: deny > ask > allow > none."
  (case decision
    ((:deny :block) 3)
    (:ask 2)
    ((:approve :allow) 1)
    (t 0)))

(defun %decision-for-rank (rank)
  (case rank
    (3 :deny)
    (2 :ask)
    (1 :allow)
    (t :none)))

(defun merge-hook-outputs (outputs)
  "Fold OUTPUTS, every matched hook's decoded outcome in hook order.

An empty list yields the neutral `(:decision :none)` outcome."
  (let ((max-rank 0)
        (reasons (make-hash-table))
        (stop nil)
        (stop-reason nil)
        (additional-context '())
        (system-messages '()))
    (dolist (output outputs)
      (let ((rank (%decision-rank (hook-output-decision output))))
        (when (> rank max-rank)
          (setf max-rank rank))
        ;; Only objections that explain a blocking or asking decision surface.
        (when (and (member rank '(2 3))
                   (hook-output-reason output)
                   (plusp (length (hook-output-reason output))))
          (setf (gethash rank reasons)
                (append (gethash rank reasons) (list (hook-output-reason output)))))
        (when (and (eq (hook-output-continue output) :false) (not stop))
          (setf stop t)
          (when (hook-output-stop-reason output)
            (setf stop-reason (hook-output-stop-reason output))))
        (let ((context (hook-output-additional-context output)))
          (when (and context (plusp (length context)))
            (setf additional-context (append additional-context (list context)))))
        (let ((message (hook-output-system-message output)))
          (when (and message (plusp (length message)))
            (setf system-messages (append system-messages (list message)))))))
    (make-merged-hook-outcome
     :decision (%decision-for-rank max-rank)
     :reason (let ((winner (gethash max-rank reasons)))
               (when winner
                 (format nil "~{~a~^~%~%~}" winner)))
     :stop stop
     :stop-reason stop-reason
     :additional-context additional-context
     :system-messages system-messages)))

;;; Short readers, the way the original's outcome object is read.

(defun merged-decision (outcome) (merged-hook-outcome-decision outcome))
(defun merged-reason (outcome) (merged-hook-outcome-reason outcome))
(defun merged-stop (outcome) (merged-hook-outcome-stop outcome))
(defun merged-stop-reason (outcome) (merged-hook-outcome-stop-reason outcome))
(defun merged-additional-context (outcome) (merged-hook-outcome-additional-context outcome))
(defun merged-system-messages (outcome) (merged-hook-outcome-system-messages outcome))
