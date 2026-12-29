;;;; tool-calls.lisp --- one assistant step's tool-call scheduler
;;;;
;;;; `tool-calls.spec.ts' drives the scheduler entirely through the agent loop
;;;; (`ctx.agentLoop.create', `agent.followup', `waitForIdle'), so its cases land
;;;; with the driver and the factory that let them reach it.  What these cases pin
;;;; is the scheduler's own contract, called directly: grouping and barriers,
;;;; overlap within the cap, model-order commits, the abort shapes, ordered
;;;; contexts, and the ordered denials and errors that never dispatch.
;;;;
;;;; Upstream gates a body from the test thread (`gatedParallelTool', `release').
;;;; A synchronous scheduler blocks the thread that would do the releasing, so a
;;;; rendezvous between the bodies themselves stands in for the gate: the bodies
;;;; reach it, and whether a full set met is what a case reads.  One family is
;;;; still not ported — failure quiescence, which needs the patchable scheduler
;;;; object this port does not have.

(in-package #:eikonal.harness.native.agent-loop/tests)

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

(test runs-parallel-safe-siblings-concurrently
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-concurrent"))
         (meeting (make-meeting 3)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t
                                      :meeting meeting))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2"))
                           (call-block "c3" "p" (list :id "3")))
                   :cap 3)
    ;; A rendezvous of three is what a full set of three passes, and a body reaches
    ;; it before recording its end: every sibling therefore started before any of
    ;; them completed.  Which of the three crosses the line first is the scheduler's
    ;; business, not the rule's, so the two groups are compared as sets.
    (let* ((entries (journal-entries journal))
           (first-end (or (position-if (lambda (entry) (search "-end-" entry)) entries)
                          (length entries))))
      (is (equal '("p-start-1" "p-start-2" "p-start-3")
                 (sort (subseq entries 0 first-end) #'string<)))
      (is (equal '("p-end-1-joined" "p-end-2-joined" "p-end-3-joined")
                 (sort (subseq entries first-end) #'string<))))
    (is (equal '("c1" "c2" "c3") (event-call-ids session :tool/result)))))

(test commits-tool-results-in-model-order-even-when-a-later-call-settles-first
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-order"))
         ;; Only the FIRST call waits at a rendezvous no sibling ever joins, so it
         ;; gives up a moment after the second call already returned: the later
         ;; call settles first, every time.  The two calls name one tool each
         ;; because a tool-level rendezvous would be reached by both bodies.
         (meeting (make-meeting 2 :timeout 0.05)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t
                                      :meeting meeting))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "q" :journal journal :parallel t))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "q" (list :id "2")))
                   :cap 2)
    (let ((entries (journal-entries journal)))
      (is (equal '("p-end-1-alone" "p-start-1" "q-end-2" "q-start-2")
                 (sort (copy-list entries) #'string<)))
      ;; The sibling finished first and the waiting body finished last.
      (is (equal '("q-end-2" "p-end-1-alone")
                 (remove-if-not (lambda (entry) (search "-end-" entry)) entries))))
    ;; Yet the results are still written in model order, and the first call's own
    ;; result is the one it produced rather than the sibling's.
    (is (equal '("c1" "c2") (event-call-ids session :tool/call)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/result)))
    (is (equal "p-1" (result-text session "c1")))
    (is (equal "q-2" (result-text session "c2")))
    (is (null (result-error-p session "c1")))
    (is (null (result-error-p session "c2")))))

(test a-cap-of-one-never-starts-a-second-body
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-serial"))
         (meeting (make-meeting 2 :timeout 0.05)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t
                                      :meeting meeting))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2")))
                   :cap 1)
    ;; Each body waited at the rendezvous and gave up alone, so the second body's
    ;; start follows the first body's end: a cap of one leaves no room to overlap.
    (is (equal '("p-start-1" "p-end-1-alone" "p-start-2" "p-end-2-alone")
               (journal-entries journal)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/call)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/result)))
    (is (equal "p-1" (result-text session "c1")))
    (is (equal "p-2" (result-text session "c2")))))

(test a-worker-reads-the-initiator-binding-the-caller-captured
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-carrier"))
         (registry (context-get ctx +agents-service-name+)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t
                                      :observe (lambda ()
                                                 (let ((initiator
                                                        (agent-registry-current-initiator
                                                         registry)))
                                                   (format nil "~a"
                                                           (and initiator
                                                                (agent-id initiator)))))))
    ;; A cap of two leaves room to overlap, so the body runs on a worker.  What it
    ;; reads there is the initiator boundary the calling thread captured for it, not
    ;; the process-global value a new thread would otherwise start from.
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1")))
                   :cap 2)
    (is (equal '("p-start-1" "p-saw-1-scheduler" "p-end-1")
               (journal-entries journal)))))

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
    (eikonal.harness.util.timeout:abort-signal-abort signal "user cancel")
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
                    :code eikonal.harness.native.tools:+tool-aborted-before-dispatch+)
              (result-error session "c1")))
    (is (result-error-p session "c2"))
    (is (contains "aborted before dispatch" (result-text session "c2")))))

(test a-cancel-raised-while-preparing-the-first-call-dispatches-nothing
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-pre-abort"))
         (signal (make-abort-signal)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (when (equal (execution-call-id exec) "c1")
                    (abort-signal-abort signal "user cancel"))
                  (funcall next)))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2")))
                   :signal signal)
    ;; The cancellation overtook the first call's own ordered pre-execute, so the
    ;; registry answers that call before dispatch: no body ran, and the sibling was
    ;; never started at all.
    (is (null (journal-entries journal)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/call)))
    (is (equal '("c1" "c2") (event-call-ids session :tool/result)))
    (is (same (list :name "AbortError"
                    :code eikonal.harness.native.tools:+tool-aborted-before-dispatch+)
              (result-error session "c1")))
    (is (same (list :name "AbortError"
                    :code eikonal.harness.native.tools:+tool-aborted-before-dispatch+)
              (result-error session "c2")))))

(test commits-the-started-call-and-parks-its-context-when-post-execute-aborts
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-mid-abort"))
         (signal (make-abort-signal)))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  ;; The first call's own result stage raises the cancellation, which
                  ;; is a moment the body has already run and its result is already
                  ;; settled; everything the group never started is what is skipped.
                  (when (equal (execution-call-id exec) "c1")
                    (abort-signal-abort signal "user cancel"))
                  (append (funcall next)
                          (list :additional-contexts
                                (vector (encode-message
                                         (create-user-message
                                          (vector (list :type :text
                                                        :text (format nil "ctx-~a"
                                                                      (execution-call-id exec))))
                                          (list :kind :plugin :plugin "p"))))))))
    (multiple-value-bind (result contexts)
        (run-scheduled ctx session
                       (vector (call-block "c1" "p" (list :id "1"))
                               (call-block "c2" "p" (list :id "2")))
                       :signal signal)
      (declare (ignore result))
      ;; The first call's body ran to completion and its result was committed, as
      ;; the canonical cancellation outcome for a call whose body HAD started —
      ;; `ABORTED', not `ABORTED_BEFORE_DISPATCH'.  The second never started and
      ;; got the before-dispatch pair, which is what keeps the replay valid.
      (is (equal '("p-start-1" "p-end-1") (journal-entries journal)))
      (is (equal '("c1" "c2") (event-call-ids session :tool/call)))
      (is (equal '("c1" "c2") (event-call-ids session :tool/result)))
      (is (equal "Error: tool call aborted" (result-text session "c1")))
      (is (same (list :name "AbortError"
                      :code eikonal.harness.native.tools:+tool-aborted+)
                (result-error session "c1")))
      (is (same (list :name "AbortError"
                      :code eikonal.harness.native.tools:+tool-aborted-before-dispatch+)
                (result-error session "c2")))
      ;; The committed call's accepted context rode out with it and is parked for the
      ;; next step rather than dropped with the group.
      (is (equal '("ctx-c1")
                 (mapcar (lambda (message)
                           (content-block-text (aref (message-content message) 0)))
                         (funcall contexts)))))))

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
                                (vector (encode-message
                                         (create-user-message
                                          (vector (list :type :text
                                                        :text (format nil "ctx-~a"
                                                                      (execution-call-id exec))))
                                          (list :kind :plugin :plugin "p"))))))))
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
                  (let ((call-id (execution-call-id exec)))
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
                  (push (execution-call-id exec) post)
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

;;; ---------------------------------------------------------------------------
;;; A body that never settles
;;; ---------------------------------------------------------------------------

(defun hanging-tool (name sleep-seconds)
  "A parallel-safe tool whose body sleeps SLEEP-SECONDS before answering.

Stands in for a tool body that never returns in production: the scheduler must
stop waiting for it rather than block the turn forever."
  (define-content-tool-fixture
    (list :name name
          :description (format nil "hangs for ~a s" sleep-seconds)
          :parameters (list "id" (list "type" "string" "required" t))
          :execute (lambda (args exec)
                     (declare (ignore args exec))
                     (sleep sleep-seconds)
                     (vector (list :type :text :text "late")))
          :is-concurrency-safe (lambda (args) (declare (ignore args)) t))))

(test a-stalled-parallel-body-fails-the-group-instead-of-blocking-the-turn
  "A parallel body that outlasts the dispatch bound fails the group with a
structured error, so the turn ends rather than waiting forever.  The started call
keeps its `tool/call' row and no result is fabricated — the same shape every other
failure leaves — so the session stays replayable."
  (let* ((ctx (loop-ctx))
         (session (create-session ctx "scheduler-timeout")))
    (tool-runtime-register (tools-of ctx) ctx (hanging-tool "h" 1))
    (let ((condition
            (let ((*dispatch-timeout-seconds* 0.2)
                  (*dump-thread-backtraces-on-timeout* nil))
              (signalled-condition
               (lambda ()
                 (run-scheduled ctx session
                                (vector (call-block "c1" "h" (list :id "1")))
                                :cap 2))))))
      (is (typep condition 'dispatch-timeout-error))
      (is (contains "timed out" (princ-to-string condition))))
    ;; The started call keeps its `tool/call' row; no result is invented for it.
    (is (equal '("c1") (event-call-ids session :tool/call)))
    (is (null (event-call-ids session :tool/result)))))

(test a-large-parallel-group-keeps-model-order-without-leaving-workers
  ;; A real stress case for the supported concurrency path: one parallel group
  ;; larger than the cap must recycle pool workers, keep every call/result in
  ;; model order, and return after every body has settled.  It does not claim
  ;; concurrent session/registry writes, which the concurrency contract leaves
  ;; to the single writer.
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-stress"))
         (count 32)
         (ids (loop for index from 0 below count
                    collect (format nil "c~d" index))))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (run-scheduled ctx session
                   (coerce (loop for index from 0 below count
                                 collect (call-block (format nil "c~d" index) "p"
                                                     (list :id (format nil "~d" index))))
                           'vector)
                   :cap 8)
    (is (equal ids (event-call-ids session :tool/call)))
    (is (equal ids (event-call-ids session :tool/result)))
    (is (= (* 2 count) (length (journal-entries journal))))
    (loop for index from 0 below count
          for id = (format nil "c~d" index)
          do (is (equal (format nil "p-~d" index) (result-text session id)))
             (is (null (result-error-p session id))))))

(test logs-the-measured-tool-body-duration
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-timing")))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "r" :journal journal))
    (run-scheduled ctx session
                   (vector (call-block "c1" "r" (list :id "A1"))))
    (let ((timing (find :tool/timing
                        (session-events session 0 nil :decode nil)
                        :key #'event-type)))
      (is (not (null timing)))
      (let ((data (event-data timing)))
        (is (equal "c1" (getf data :call-id)))
        (is (equal "r" (getf data :name)))
        (is (integerp (getf data :duration-ms)))
        (is (>= (getf data :duration-ms) 0))))))

(test logs-measured-tool-body-durations-from-pool-workers
  (let* ((ctx (loop-ctx))
         (journal (make-journal))
         (session (create-session ctx "scheduler-timing-pool")))
    (tool-runtime-register (tools-of ctx) ctx
                           (note-tool "p" :journal journal :parallel t))
    (run-scheduled ctx session
                   (vector (call-block "c1" "p" (list :id "1"))
                           (call-block "c2" "p" (list :id "2")))
                   :cap 2)
    (let ((timings (loop for event across (session-events session 0 nil :decode nil)
                         when (eq (event-type event) :tool/timing)
                           collect (event-data event))))
      (is (= 2 (length timings)))
      (is (equal '("c1" "c2")
                 (mapcar (lambda (data) (getf data :call-id)) timings)))
      (is (every (lambda (data)
                   (and (integerp (getf data :duration-ms))
                        (>= (getf data :duration-ms) 0)))
                 timings)))))
