;;;; chain.lisp --- one event through its hooks and the engine behavior
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/chain.ts': the running-time
;;;; budget, the two failure conditions, and the dispatch chain that runs each
;;;; matched hook around `next' and the engine's own behavior.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The chain is synchronous
;;;;     Upstream races every hook against a deadline promise.  This port has no
;;;;     promise and no interruption, so a hook's own code decides when to look at
;;;;     its budget (BUDGET-CLOCK-REMAINING-MS); the chain still treats a hook that
;;;;     returns after its budget as timed out, and the deadline bookkeeping is the
;;;;     same busy-time accounting.
;;;;   The budget clock has no timer
;;;;     `arm'/`disarm' only exist to fire the deadline; here the clock answers
;;;;     REMAINING-MS and EXPIRED-P, which is all a synchronous chain can use.
;;;;   `next' is a function, and the API is the caller's builder
;;;;     `Object.assign(next, {...})' attaches signal, origin, budget, and `to' to
;;;;     the callable.  A Lisp function can carry no members, so the chain passes
;;;;     the next function alone, and the caller's `:API' builder receives the hook
;;;;     and its clock — the same division the original's `request.api' makes.
;;;;   The beneath result is cached as a value
;;;;     A promise is shared by handing it back; here the computed result or the
;;;;     signalled failure is cached, so a second `next' call answers the same.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(define-condition hook-timeout-error (error)
  ((budget-ms :initarg :budget-ms :reader hook-timeout-error-budget-ms))
  (:report (lambda (condition stream)
             (format stream "ran past its ~a ms limit"
                     (hook-timeout-error-budget-ms condition)))))

(define-condition rewrite-refused-error (error)
  ()
  (:documentation
   "A hook asked `next' for a rewrite this host does not serve."))

(defstruct (budget-clock
            (:constructor make-budget-clock (ms &optional (now (lambda () (get-internal-real-time))))))
  "One hook's running-time budget: busy time counts, awaiting does not."
  (ms 0 :read-only t)
  (now nil :read-only t)
  (spent 0)
  (busy-since nil)
  (pauses 0)
  (stopped nil))

(defun budget-clock-remaining-ms (clock)
  "Milliseconds left before CLOCK's budget is spent."
  (let ((busy (if (budget-clock-busy-since clock)
                  (- (funcall (budget-clock-now clock)) (budget-clock-busy-since clock))
                  0)))
    (max 0 (- (budget-clock-ms clock) (budget-clock-spent clock) busy))))

(defun budget-clock-expired-p (clock)
  (zerop (budget-clock-remaining-ms clock)))

(defun budget-clock-start (clock)
  "Start counting; the hook is busy from now on."
  (unless (budget-clock-stopped clock)
    (setf (budget-clock-busy-since clock) (funcall (budget-clock-now clock))))
  nil)

(defun budget-clock-pause (clock)
  "Stop counting while the hook awaits; nested pauses are counted."
  (unless (budget-clock-stopped clock)
    (incf (budget-clock-pauses clock))
    (when (budget-clock-busy-since clock)
      (incf (budget-clock-spent clock)
            (- (funcall (budget-clock-now clock)) (budget-clock-busy-since clock)))
      (setf (budget-clock-busy-since clock) nil)))
  nil)

(defun budget-clock-resume (clock)
  "Resume counting once the awaited call settled."
  (unless (or (budget-clock-stopped clock) (zerop (budget-clock-pauses clock)))
    (decf (budget-clock-pauses clock))
    (when (zerop (budget-clock-pauses clock))
      (setf (budget-clock-busy-since clock) (funcall (budget-clock-now clock)))))
  nil)

(defun budget-clock-stop (clock)
  "The hook settled: no deadline can fire from now on."
  (when (budget-clock-busy-since clock)
    (incf (budget-clock-spent clock)
          (- (funcall (budget-clock-now clock)) (budget-clock-busy-since clock))))
  (setf (budget-clock-stopped clock) t
        (budget-clock-busy-since clock) nil)
  nil)

;;; ---------------------------------------------------------------------------
;;; Dispatch
;;; ---------------------------------------------------------------------------

(define-condition no-result-error (error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "returned no result" stream))))

(defun %failure-of (error)
  "Classify a failed hook and word the diagnostic line's tail."
  (cond
    ((typep error 'hook-timeout-error)
     (list :kind "timeout" :message (princ-to-string error)
           :line (format nil "timeout, ~a" error)))
    ((or (typep error 'no-result-error) (typep error 'rewrite-refused-error))
     (list :kind "throw" :message (princ-to-string error)
           :line (princ-to-string error)))
    (t (list :kind "throw" :message (princ-to-string error)
             :line (format nil "threw ~a" error)))))

(defun %report (request control &rest arguments)
  (let ((report (getf request :report)))
    (when report
      (funcall report (apply #'format nil control arguments)))))

(defun dispatch (request)
  "Run one event through its hooks and the engine behavior.

REQUEST is a plist of:

  :EVENT      the event name
  :INPUT      the event input
  :CORE       the engine behavior at the bottom of the chain
  :ORIGIN     who raised the event (diagnostics only here)
  :HOOKS      the selected registrations, outermost first
  :API        `(HOOK CLOCK)' answering the API the hook receives
  :BUDGET-MS  a hook's own running-time limit
  :CATCH-BUDGET-MS  a `.catch' handler's limit
  :SIGNAL     the operation's cancellation
  :REPORT     `(LINE)' receiving one diagnostic line per skipped hook and kind
  :VALIDATE-NEXT  optional `(INPUT HOOK)' checking a rewrite before it runs
  :NOW        the millisecond clock the budgets read (defaults to real time)

A hook that settles without an object is skipped; a hook that answers after its
budget is treated as timed out.  The engine's own failure is the event's failure,
not a hook's."
  (let ((hooks (coerce (getf request :hooks) 'vector)))
    (labels
        ((run-from (index input)
           (loop for position from index below (length hooks)
                 for hook = (aref hooks position)
                 do (let ((matcher (registered-hook-matcher hook)))
                      (when (or (null matcher) (matcher-matches matcher input))
                        (return-from run-from (run-hook hook position input))))
                 finally (return (funcall (getf request :core) input))))
         (run-hook (hook index input)
           (let* ((state (list :called nil :beneath-called nil :beneath nil :beneath-error nil
                               :abandoned nil :refused nil))
                  (clock (make-budget-clock (getf request :budget-ms)
                                            (or (getf request :now) #'get-internal-real-time)))
                  ;; The continuation's argument is the rewritten input; calling it
                  ;; with no argument continues the event unchanged, as the
                  ;; original's `next()' does.
                  (next (lambda (&optional (rewrite input))
                          (block next
                          (setf (getf state :called) t)
                          (when (getf state :beneath-called)
                            (return-from next (%beneath-answer state)))
                          (when (getf state :abandoned)
                            (return-from next nil))
                          (let ((validate (getf request :validate-next)))
                            (when validate
                              (handler-case (funcall validate rewrite hook)
                                (error (condition)
                                  (setf (getf state :refused) condition)
                                  (error condition)))))
                          (budget-clock-pause clock)
                          (unwind-protect
                               (progn
                                 (setf (getf state :beneath-called) t)
                                 (handler-case
                                     (setf (getf state :beneath) (run-from (1+ index) rewrite))
                                   (error (condition)
                                     (setf (getf state :beneath-error) condition)
                                     (error condition))))
                            (budget-clock-resume clock))
                          (%beneath-answer state)))))
             (budget-clock-start clock)
             (let ((result
                     (handler-case
                         (let ((value (funcall (registered-hook-hook hook)
                                               (funcall (getf request :api) hook clock)
                                               input next)))
                           (when (budget-clock-expired-p clock)
                             (error 'hook-timeout-error :budget-ms (getf request :budget-ms)))
                           ;; A `ui.render' hook answers an element, which is a
                           ;; struct rather than a wire object; the object test
                           ;; admits it beside lists, vectors, and `false'.
                           (unless (or (consp value) (vectorp value) (eq value :false)
                                       (element-p value))
                             (error 'no-result-error))
                           value)
                       (error (condition)
                         (setf (getf state :abandoned) t)
                         ;; The engine beneath failed: that is the event's failure.
                         (when (and (getf state :beneath-error)
                                    (eq condition (getf state :beneath-error)))
                           (budget-clock-stop clock)
                           (error condition))
                         (let* ((failure (%failure-of
                                          (if (and (getf state :refused)
                                                   (eq condition (getf state :refused)))
                                              (getf state :refused)
                                              condition)))
                                (kind (getf failure :kind)))
                           (unless (member kind (registered-hook-reported hook) :test #'equal)
                             (push kind (registered-hook-reported hook))
                             (%report request "~a: ~a hook skipped: ~a"
                                      (loaded-mod-name (registered-hook-mod hook))
                                      (getf request :event)
                                      (getf failure :line)))
                           (let ((answered (%run-catch request hook index input clock failure state)))
                             (when answered
                               (budget-clock-stop clock)
                               (return-from run-hook (values answered t))))
                           (when (getf state :beneath-called)
                             (budget-clock-stop clock)
                             (return-from run-hook
                               (values (%beneath-answer state) t)))
                           (budget-clock-stop clock)
                           (return-from run-hook
                             (values (run-from (1+ index) input) t)))))))
               (budget-clock-stop clock)
               ;; The hook answered; whatever it started beneath still runs.
               (when (getf state :beneath-called)
                 (handler-case (%beneath-answer state)
                   (error (condition)
                     (%report request "~a: ~a: the chain beneath failed after the hook answered: ~a"
                              (loaded-mod-name (registered-hook-mod hook))
                              (getf request :event) condition))))
               result)))
         (%beneath-answer (state)
           (if (getf state :beneath-error)
               (error (getf state :beneath-error))
               (getf state :beneath)))
         (%run-catch (request hook index input clock failure state)
           (declare (ignore clock))
           (let ((handler (registered-hook-catch-handler hook)))
             (unless handler
               (return-from %run-catch nil))
             (let ((catch-clock (make-budget-clock
                                 (getf request :catch-budget-ms)
                                 (or (getf request :now) #'get-internal-real-time)))
                   (handler-abandoned nil))
               (budget-clock-start catch-clock)
               (let ((next (lambda (&optional (rewrite input))
                             (block next
                             (when (getf state :beneath-called)
                               (return-from next (%beneath-answer state)))
                             (when handler-abandoned
                               (return-from next nil))
                             (let ((validate (getf request :validate-next)))
                               (when validate
                                 (funcall validate rewrite hook)))
                             (budget-clock-pause catch-clock)
                             (unwind-protect
                                  (progn
                                    (setf (getf state :beneath-called) t)
                                    (handler-case
                                        (setf (getf state :beneath) (run-from (1+ index) rewrite))
                                      (error (condition)
                                        (setf (getf state :beneath-error) condition)
                                        (error condition))))
                               (budget-clock-resume catch-clock))
                             (%beneath-answer state)))))
                 (handler-case
                     (let ((value (funcall handler
                                           (funcall (getf request :api) hook catch-clock)
                                           input next failure)))
                       (when (and value (or (consp value) (vectorp value)))
                         (return-from %run-catch value)))
                   (error (condition)
                     (%report request "~a: ~a .catch handler skipped: ~a"
                              (loaded-mod-name (registered-hook-mod hook))
                              (getf request :event)
                              (getf (%failure-of condition) :line))))
                 (setf handler-abandoned t)
                 (budget-clock-stop catch-clock)
                 nil)))))
      (run-from 0 (getf request :input)))))
