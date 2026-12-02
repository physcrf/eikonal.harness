;;;; result-plumbing.lisp --- results for failed and aborted calls
;;;;
;;;; Extracted from INDEX.LISP: the helpers that turn a condition or an abort
;;;; signal into a TOOL-RESULT, plus the fused signal one call carries.  Loaded
;;;; after INDEX and before REGISTRY; REGISTRY and EXECUTION-PIPELINE both use it.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Result plumbing
;;; ---------------------------------------------------------------------------

(defun %contexts (value)
  "VALUE as a general vector of additional contexts.

An array is a VECTOR in this port, so a caller — or a pipeline listener — that
hands over a list is normalized here rather than reaching a durable projection as
a cons chain, which the lossless walk would read as an object and refuse."
  (cond ((null value) (vector))
        ((vectorp value) value)
        (t (coerce value 'vector))))

(defun %merge-contexts (first second)
  "The additional contexts of FIRST followed by those of SECOND, as a vector."
  (coerce (append (coerce (%contexts first) 'list) (coerce (%contexts second) 'list))
          'vector))

(defun %with-field (plist key value)
  "A copy of PLIST with KEY bound to VALUE, an existing entry dropped.

The original spreads an overwritten member into a fresh object; a plist read by
GETF would answer the first of two equal keys, so the old entry has to go."
  (let ((copy (loop for (name item) on plist by #'cddr
                    unless (eq name key)
                      append (list name item))))
    (append copy (list key value))))

(defun %error-result (error)
  "The canonical failed result for an arbitrary thrown ERROR."
  (let ((info (%error-info error))
        (message (%error-message error)))
    (list :content (vector (list :type :text :text (format nil "Error: ~a" message)))
          :is-error t
          :error (list* :message message
                                (when info (list :info info))))))

(defun %aborted-result (message code prior)
  "The canonical cancellation result for MESSAGE and CODE, keeping PRIOR's contexts.

The info's name is the literal `\"AbortError\"' — see the file header for why the
one member upstream writes by hand is not derived from a condition here."
  (let ((additional (%contexts
                     (and prior
                          (tool-result-additional-contexts
                           (tool-result-from-plist prior))))))
    (list* :content (vector (list :type :text :text (format nil "Error: ~a" message)))
           :is-error t
           :error (list :message message
                        :info (list :name "AbortError" :code code))
           (when (plusp (length additional))
             (list :additional-contexts additional)))))

(defun tool-aborted-result (&optional prior)
  "Canonical result when cancellation supersedes success after body invocation."
  (%aborted-result "tool call aborted" +tool-aborted+ prior))

(defun tool-aborted-before-dispatch-result (&optional prior)
  "Canonical result when cancellation prevents tool body invocation."
  (%aborted-result "tool call aborted before dispatch" +tool-aborted-before-dispatch+ prior))

(defstruct (fused-signal (:constructor %make-fused-signal (signal dispose)))
  "One dispatch's fused cancellation: the signal and the quiescence disposer."
  (signal nil :read-only t)
  (dispose nil :read-only t))

(defun %fuse-tool-signals (caller wrapper)
  "Fuse caller and wrapper cancellation, answering a FUSED-SIGNAL.

The original avoids nesting `AbortSignal.any' so the relay is dispatch-scoped and
its listeners are removed when the work settles; the same relay is built here on
the port's own signal, and the disposer is what reaches that quiescence."
  (if (eq caller wrapper)
      (%make-fused-signal caller (lambda () nil))
      (let ((fused (make-abort-signal))
            (unsubscribes '())
            (listening nil))
        (labels ((dispose ()
                   (when listening
                     (setf listening nil)
                     (dolist (unsubscribe unsubscribes) (funcall unsubscribe))
                     (setf unsubscribes '())))
                 (abort-from (source)
                   (abort-signal-abort fused (abort-signal-reason source))
                   (dispose)))
          (cond ((abort-signal-aborted-p wrapper) (abort-from wrapper))
                ((abort-signal-aborted-p caller) (abort-from caller))
                (t (setf listening t)
                   (setf unsubscribes
                         (list (abort-signal-listen caller (lambda (reason) (declare (ignore reason)) (abort-from caller)))
                               (abort-signal-listen wrapper (lambda (reason) (declare (ignore reason)) (abort-from wrapper)))))))
          (%make-fused-signal fused #'dispose)))))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has aborted, the original's `throwIfAborted'."
  (when (abort-signal-aborted-p signal)
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition) (error reason) (error "~a" reason)))))

