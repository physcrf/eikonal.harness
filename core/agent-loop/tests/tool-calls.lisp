;;;; tool-calls.lisp --- one assistant step's tool-call scheduler
;;;;
;;;; `tool-calls.spec.ts' drives the scheduler entirely through the agent loop
;;;; (`ctx.agentLoop.create', `agent.followup', `waitForIdle'), so its cases land
;;;; with the driver and the factory that let them reach it.  What these cases pin
;;;; is the scheduler's own contract, called directly: grouping and barriers,
;;;; model-order commits, the two abort shapes, ordered contexts, and the ordered
;;;; denials and errors that never dispatch.  The pool-shaped families of that
;;;; spec do not survive the lane (see the sixth and seventh sections), and the
;;;; failure-quiescence case needs a patchable scheduler object this port does not
;;;; have.

(in-package #:dsh.core.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Grouping and barriers
;;; ---------------------------------------------------------------------------

(test an-exclusive-call-between-two-parallel-safe-calls-forms-a-barrier
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-barrier")))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "r" :journal journal :parallel t))
    (tool-runtime-register (tools-of ctx) ctx (note-tool "w" :journal journal))
    (run-scheduled ctx session
                   (vector (call-block "c1" "r" (list :id "A1"))
                           (call-block "c2" "w" (list :id "A2"))
                           (call-block "c3" "r" (list :id "A3"))))
    ;; The parallel group ends at `w', which then runs alone, and `r' opens a
    ;; third group: three groups from three calls.
    (is (equal '("r-start-A1" "r-end-A1" "w-start-A2" "w-end-A2"
                 "r-start-A3" "r-end-A3")
               (journal-entries journal)))
    (is (equal '("c1" "c2" "c3") (event-call-ids session :tool/call)))
    (is (equal '("c1" "c2" "c3") (event-call-ids session :tool/result)))))

(test commits-tool-results-in-model-order
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-order")))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2"))))
    (is (equal '("p-start-1" "p-end-1" "p-start-2" "p-end-2")
               (journal-entries journal)))
    ;; Every `tool/call' precedes its result, and the results are in model order.
    (is (equal '("c1" "c2") (event-call-ids session :tool/call)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/result)))
    (is (equal "p-1" (result-text session "c1")))
    (is (null (result-error-p session "c1")))))

;;; ---------------------------------------------------------------------------
;;; Abort
;;; ---------------------------------------------------------------------------

(test an-already-aborted-signal-starts-no-call-and-records-every-skipped-pair
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-aborted"))
         (signal (make-abort-signal)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (dsh.util.timeout:abort-signal-abort signal "user cancel")
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2")))
                   :signal signal)
    ;; No body ran, but every call is durably accounted for: the pair is what makes
    ;; the replay valid.
    (is (null (journal-entries journal)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/call)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/result)))
    (is (result-error-p session "c1"))
    (is (same (list :name "AbortError"
                    :code dsh.core.tools:+tool-aborted-before-dispatch+)
              (result-error session "c1")))
    (is (result-error-p session "c2"))
    (is (contains "aborted before dispatch" (result-text session "c2")))))

(test aborts-the-rest-of-a-group-and-parks-the-started-calls-contexts
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-mid-abort"))
         (signal (make-abort-signal)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t :abort signal))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (append (funcall next)
                          (list :additional-contexts
                                (vector (create-user-message
                                         (vector (list :type :text
                                                       :text (format nil "ctx-~a"
                                                                     (getf exec :call-id))))
                                         (list :kind :plugin :plugin "p")))))))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2")))
                   :signal signal)
    ;; The first call's body ran and was committed; the second never started and
    ;; got a synthetic result.  A signal aborted after the body already ran
    ;; normalizes that call's own result to the aborted outcome, which is the
    ;; registry's rule rather than the scheduler's.
    (is (equal '("p-start-1" "p-end-1") (journal-entries journal)))
    (is (result-error-p session "c1"))
    (is (same (list :name "AbortError" :code dsh.core.tools:+tool-aborted+)
              (result-error session "c1")))
    (is (result-error-p session "c2"))
    (is (same (list :name "AbortError"
                    :code dsh.core.tools:+tool-aborted-before-dispatch+)
              (result-error session "c2")))))

(test parks-the-started-calls-contexts-for-the-next-step
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-parked"))
         (signal (make-abort-signal)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t :abort signal))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (append (funcall next)
                          (list :additional-contexts
                                (vector (create-user-message
                                         (vector (list :type :text
                                                       :text (format nil "ctx-~a"
                                                                     (getf exec :call-id))))
                                         (list :kind :plugin :plugin "p")))))))
    (multiple-value-bind (result contexts)
        (run-scheduled ctx session
                       (vector (call-block "c1" "p" (list :id "1"))
                               (call-block "c2" "p" (list :id "2")))
                       :signal signal)
      (declare (ignore result))
      (let ((parked (funcall contexts)))
        (is (= 1 (length parked)))
        (is (equal "ctx-c1"
                   (content-block-text (aref (message-content (first parked)) 0))))))))

;;; ---------------------------------------------------------------------------
;;; Ordered middleware, contexts, and refusals
;;; ---------------------------------------------------------------------------

(test injects-additional-contexts-in-model-call-order
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-contexts")))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (append (funcall next)
                          (list :additional-contexts
                                (vector (create-user-message
                                         (vector (list :type :text
                                                       :text (format nil "ctx-~a"
                                                                     (getf exec :call-id))))
                                         (list :kind :plugin :plugin "p")))))))
    (multiple-value-bind (result contexts)
        (run-scheduled ctx session
                       (vector (call-block "c1" "p" (list :id "1"))
                               (call-block "c2" "p" (list :id "2"))))
      (declare (ignore result))
      (is (equal '("ctx-c1" "ctx-c2")
                 (mapcar (lambda (message)
                           (content-block-text (aref (message-content message) 0)))
                         (funcall contexts)))))))

(test orders-pre-execute-denials-and-errors-without-dispatching-them
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-refusals"))
         (post '()))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (let ((call-id (getf exec :call-id)))
                    (cond
                      ((equal call-id "c2")
                       (list :kind :deny
                             :reason "blocked by policy"
                             :info (list :name "AutoReviewDeniedError"
                                         :code "AUTO_REVIEW_DENIED"
                                         :reason "exact scope was not authorized")))
                      ((equal call-id "c3") (error "pre exploded"))
                      (t (funcall next))))))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (push (getf exec :call-id) post)
                  (funcall next)))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2"))
                           (call-block "c3" "p" (list :id "3"))))
    ;; Only the allowed call reached its body.
    (is (equal '("p-start-1" "p-end-1") (journal-entries journal)))
    ;; A denial still receives post-execute; a pre-execute failure does not.
    (is (equal '("c1" "c2") (reverse post)))
    ;; Every call is accounted for, in model order, without dispatching two of them.
    (is (equal '("c1" "c2" "c3") (event-call-ids session :tool/result)))
    (is (null (result-error-p session "c1")))
    (is (result-error-p session "c2"))
    (is (contains "blocked by policy" (result-text session "c2")))
    (is (same (list :name "AutoReviewDeniedError"
                    :code "AUTO_REVIEW_DENIED"
                    :reason "exact scope was not authorized")
              (result-error session "c2")))
    (is (result-error-p session "c3"))
    (is (contains "pre exploded" (result-text session "c3")))))