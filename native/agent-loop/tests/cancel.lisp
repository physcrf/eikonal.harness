;;;; cancel.lisp --- the queue-aware cancel, its landing windows, and quiescence
;;;;
;;;; Port of `cancel.spec.ts' (upstream 1065 lines, 33 cases plus a five-stage
;;;; `it.each').  The subject is `Agent.cancel()' and the two families it owns: the
;;;; queue semantics (a plain cancel clears queued and steering work, `keepInbox'
;;;; preserves pending input for a later wake) and the landing windows (the ordered
;;;; boundaries a cancellation can arrive at, each of which owes the caller a
;;;; balanced log and a settled turn).
;;;;
;;;; Differences from the original, all of them consequences of one design
;;;; divergence — this port's driver runs to convergence before `followup' answers,
;;;; where the original's yields at its first await:
;;;;
;;;;   The landing window is a callback, not a sleep
;;;;     Upstream hangs the stream (`'hang'`, `{hangAfter: …}') or sleeps 30ms and
;;;;     then cancels from the case body, so the cancellation lands in a window the
;;;;     case chose.  With no ambient event loop there is no such interval, so each
;;;;     cancellation is delivered from inside the machinery the window belongs to:
;;;;     a streamed chunk frame, an ordered waterfall listener, a session-event
;;;;     watcher, a tool body, or the scripted model call itself.  Those are the
;;;;     same points upstream's cancellations reach, and the port throws at the
;;;;     same checks afterwards, so what the log records is the same.
;;;;
;;;;   `whenIdle()' is a predicate, not a promise
;;;;     A case that upstream registers a `whenIdle' waiter in before cancelling
;;;;     and then requires to resolve asks the same question here by reading the
;;;;     predicate after the send answers: the send cannot return before
;;;;     convergence, so `agent-when-idle' true is exactly the promise resolving.
;;;;
;;;;   A stream failure is a terminal chunk, not a throwing generator
;;;;     `retains a partial attempt when stream middleware rejects' has the
;;;;     middleware yield a prefix and then throw.  A materialized stream cannot
;;;;     throw between two chunks, so the middleware answers the terminal error
;;;;     finish the runtime would have normalized the throw into; the driver sees
;;;;     the same failure at the same place.
;;;;
;;;;   Disposal racing a live turn
;;;;     Upstream's `dispose()' awaits the driver's quiescence before it unwinds the
;;;;     scope and closes the session's write path, so a disposal issued from a
;;;;     step boundary still lets that turn close.  This port's disposal is
;;;;     synchronous — there is nothing to await — so it closes the write path
;;;;     inside the boundary that triggered it.  The two cases whose subject IS that
;;;;     teardown therefore pin what the port does, and the log's sixth section
;;;;     records the difference.  See DISPOSAL-RACES-A-LIVE-TURN below.
;;;;
;;;; Not ported, with the reason (the log's sixth section carries them too):
;;;;
;;;;   latches a wake arriving deep into a slow abort convergence
;;;;     `'hang-slow'` exists to widen the abort-to-idle window to 50ms.  This
;;;;     port's convergence has no duration, so the case has no distinguishable
;;;;     subject; the latch rule it probes is `a-keep-inbox-cancel-latches-a-…'.
;;;;
;;;;   does not latch a wake landing after disposal begins
;;;;     The wake upstream lands in the window a disposal opens.  A synchronous
;;;;     disposal closes that window inside the call that began it, so no wake can
;;;;     land in it; the rule it probes is covered by the same latch case.
;;;;
;;;;   idle-listener cancellation settles its waiter without cancelling later work
;;;;   replacement work queued after idle-listener cancellation replays at convergence
;;;;     Both queue replacement work from an idle status listener and then cancel
;;;;     it from the same listener.  Upstream's driver yields between the wake and
;;;;     the cancel, so the cancellation reaches the newly woken turn.  Here the
;;;;     woken turn runs to completion inside the listener's own `followup' call, so
;;;;     the later cancel has nothing live to reach — the port's driver is
;;;;     synchronous by construction, which is the divergence recorded above.
;;;;
;;;;   preserves the first user cancellation when lifecycle teardown races it
;;;;     Pins the turn/end reason after a disposal races a live turn; it is the same
;;;;     teardown difference, recorded with the two cases above.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Scripted streams: the shapes upstream's adapter hangs on
;;; ---------------------------------------------------------------------------
;; Upstream's `'hang'` streams a block-start and ONE delta carrying the whole text,
;; then waits for the abort, and `{hangAfter: chunks}` streams a list and then waits.
;; The wait is what a synchronous port replaces: these fixtures build the chunks
;; that arrive before the wait, and the cancellation is delivered from the frame the
;; last of them publishes (see CANCEL-ON-CHUNK).

(defun hanging-prefix (text)
  "The chunks upstream's `'hang'` delivers before it waits for the abort."
  (vector (list :type :block-start :index 0 :block-type :text)
          (list :type :text-delta :index 0 :text text)))

(defun hanging-after (&rest chunks)
  "The chunks upstream's `{hangAfter: CHUNKS}` delivers before it waits."
  (coerce chunks 'vector))

(defun failed-finish (message code)
  "The terminal chunk a failed call carries, which is what upstream's runtime
normalizes a throwing generator into."
  (list :type :finish
        :reason (list :kind :error :failure (list :message message :code code))))

;;; ---------------------------------------------------------------------------
;;; Delivering a cancellation where the original's window is
;;; ---------------------------------------------------------------------------

(defun on-chunk-frame (ctx agent predicate action)
  "Call ACTION once, when a chunk frame through CTX carries a chunk matching
PREDICATE.  Frames are published after their chunk was pushed, so ACTION runs with
that chunk already in the attempt and the driver's own check still ahead of it —
the instant upstream's abort reaches its waiting stream."
  (let ((done nil))
    (context-on ctx :agent/assistant-stream
                (lambda (payload)
                  (let ((frame (getf payload :frame)))
                    (when (and (not done)
                               (eq agent (getf payload :agent))
                               (eq (getf frame :type) :chunk)
                               (funcall predicate (getf frame :chunk)))
                      (setf done t)
                      (funcall action)))))))

(defun cancel-on-chunk (ctx agent type)
  "Cancel AGENT as the original's case body does, once a chunk of TYPE landed."
  (on-chunk-frame ctx agent
                  (lambda (chunk) (eq (getf chunk :type) type))
                  (lambda () (agent-cancel agent (list :kind :user)))))

(defun cancel-on-text (ctx agent text)
  "Cancel AGENT once the delta carrying TEXT landed."
  (on-chunk-frame ctx agent
                  (lambda (chunk)
                    (and (eq (getf chunk :type) :text-delta)
                         (equal text (getf chunk :text))))
                  (lambda () (agent-cancel agent (list :kind :user)))))

(defun acting-call (thunk)
  "A scripted model call that runs THUNK in flight, then answers a response the
abort — when THUNK set one — prevents from being consumed."
  (lambda (request)
    (declare (ignore request))
    (funcall thunk)
    (text-response "unused")))

(defun observing-call (thunk)
  "A scripted model call that hands THUNK the request it is serving, then answers a
response the abort — when THUNK set one — prevents from being consumed.

The request carries the turn's own signal, which is what an abort observer reads."
  (lambda (request)
    (funcall thunk request)
    (text-response "unused")))

(defun cancel-at-pre-step (ctx agent cause &key options before after)
  "Cancel AGENT once from its own ordered pre-step boundary.

This is where upstream's case body lands when it cancels after the waking send
claimed its message: the claim has happened, the step has not opened, and the
driver's check right after the waterfall is what the abort meets.  BEFORE and AFTER,
when supplied, run at that same boundary on either side of the cancellation — the
two orders upstream's cases distinguish, where a send before the abort is queued and
a send after it is latched.  The cancellation is one-shot, because a latched replay
reaches this boundary again and a second cancellation would drop the replacement it
exists to run."
  (let ((done nil))
    (context-on ctx :agent/pre-step
                (lambda (payload next)
                  (when (and (not done) (eq agent (getf payload :agent)))
                    (setf done t)
                    (when before (funcall before))
                    (agent-cancel agent cause options)
                    (when after (funcall after)))
                  (funcall next)))))

(defun dispatch-stats (ctx)
  "A mutable record of what CTX's chunk frames looked like, as a plist.

`:FRAMES' counts every chunk frame published, which is how a case reads that
nothing streamed."
  (let ((stats (list :frames 0)))
    (context-on ctx :agent/assistant-stream
                (lambda (payload)
                  (when (eq (getf (getf payload :frame) :type) :chunk)
                    (incf (getf stats :frames)))))
    stats))

;;; ---------------------------------------------------------------------------
;;; Reading a log and a request
;;; ---------------------------------------------------------------------------

(defun event-of (session type)
  "The first TYPE event SESSION committed, or NIL."
  (find type (session-events session 0 nil :decode nil) :key #'event-type))

(defun stream-chunks (stream)
  "STREAM expanded into the chunk sequence it delivered, oldest first."
  (map 'list (lambda (member) (getf member :chunk))
       (eikonal.harness.native.llm:expand-assistant-stream stream)))

(defun content-blocks (request)
  "Every content block REQUEST's messages carry, in order."
  (loop for message across (getf request :messages)
        append (loop for block across (getf message :content) collect block)))

(defun assistant-texts (request)
  "The text of every assistant-role text block REQUEST carries, in order."
  (loop for message across (getf request :messages)
        when (eq (getf message :role) :assistant)
          append (loop for block across (getf message :content)
                       when (eq (getf block :type) :text)
                         collect (getf block :text))))

(defun second-request (adapter)
  "The second call ADAPTER served, which is what a replayed request reads."
  (second (reverse (mock-adapter-requests adapter))))

(defun replayable-p (session)
  "Whether SESSION's log restores into a detached session without refusing.

The original's `Session.fromRestore(…)).not.toThrow()': a cancellation that raced
the terminal chunk must still leave a log a fresh instance can fold."
  (not (signals-p (lambda ()
                    (session-from-restore (session-id session)
                                          (session-events session 0 nil :decode nil)
                                          (session-header session)
                                          0 :detached)))))

;;; ---------------------------------------------------------------------------
;;; The queue: what a cancel clears, keeps, and replays
;;; ---------------------------------------------------------------------------

(test an-idle-cancel-with-nothing-queued-is-a-no-op-and-the-next-prompt-runs
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter)))
    ;; The loop is parked at the idle wait with nothing queued.  A cancel here must
    ;; NOT arm a marker — otherwise the next legitimate prompt would be dropped.
    (agent-cancel agent (list :kind :user))
    (agent-followup agent (user-text "real prompt"))
    ;; The prompt ran: its user message is in the log and one turn completed.
    (is (same '("real prompt") (user-message-texts agent)))
    (is (member :turn/end (event-types (agent-session agent))))
    (is (= 1 (length (mock-adapter-requests adapter))))))

(test a-keep-inbox-cancel-does-not-restore-work-already-claimed-by-a-waking-send
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "wake reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "keeps-nothing" adapter)))
    ;; A waking send starts and claims synchronously, so `keepInbox' has no pending
    ;; item to preserve by the time this cancellation runs.
    (cancel-at-pre-step ctx agent (list :kind :user)
                       :options (list :keep-inbox t))
    (agent-followup agent (user-text "preserved"))
    (is (notany (lambda (event)
                  (and (eq (event-type event) :agent/inbox/spliced)
                       (eq (getf (event-data event) :outcome) :canceled)))
                (session-events (agent-session agent) 0 nil :decode nil)))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (null (user-message-texts agent)))
    (is (zerop (length (mock-adapter-requests adapter))))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))
    ;; The same agent then wakes on a fresh prompt and it runs.
    (agent-followup agent (user-text "wake it"))
    (is (same '("wake it") (user-message-texts agent)))
    (is (= 1 (length (mock-adapter-requests adapter))))))

(test a-keep-inbox-cancel-parks-queued-work-after-an-active-turn-aborts
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-followup agent
                                                                (user-text "preserved"))
                                                (agent-cancel agent (list :kind :user)
                                                              (list :keep-inbox t))))
                                 (text-response "preserved reply")
                                 (text-response "wake reply"))))
         (subject (plugin-agent ctx "keep-after-abort" adapter)))
    (setf agent subject)
    ;; The wake sent while the turn was live is NOT latched (its sender was not
    ;; waking an aborted activity), and the keep-inbox cancel leaves it queued for
    ;; a later wake rather than replaying it at convergence.
    (agent-followup agent (user-text "active"))
    (is (same '("active") (user-message-texts agent)))
    (is (= 1 (length (inbox-next-turn (agent-inbox agent)))))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))
    ;; The parked work waits for a wake: 'preserved' then takes its own turn, and
    ;; the wake takes the next one, because a turn claims one queued message.
    (agent-followup agent (user-text "wake it"))
    (is (same '("active" "preserved" "wake it") (user-message-texts agent)))
    (is (= 3 (length (mock-adapter-requests adapter))))))

(test a-keep-inbox-cancel-latches-a-waking-send-landing-in-the-abort-window
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-cancel agent (list :kind :user)
                                                              (list :keep-inbox t))
                                                (agent-followup agent (user-text "B"))))
                                 (text-response "B reply"))))
         (subject (plugin-agent ctx "latch-window" adapter)))
    (setf agent subject)
    ;; The abort signal is set but the driver has not converged: the wake sent here
    ;; must be latched, not parked until another wake.
    (agent-followup agent (user-text "active"))
    (is (same '("active" "B") (user-message-texts agent)))
    (is (= 2 (length (mock-adapter-requests adapter))))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (same '((:kind :aborted :reason (:kind :user)) (:kind :completed))
              (turn-end-reasons (agent-session agent))))))

(test a-cancel-without-keep-inbox-clears-a-latched-wake-alongside-the-inbox
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-cancel agent (list :kind :user)
                                                              (list :keep-inbox t))
                                                (agent-followup agent (user-text "B"))
                                                ;; A plain cancel drops the inbox and
                                                ;; the latch with it.
                                                (agent-cancel agent (list :kind :user))))
                                 (text-response "C reply"))))
         (subject (plugin-agent ctx "latch-cleared" adapter)))
    (setf agent subject)
    (agent-followup agent (user-text "active"))
    (is (same '("active") (user-message-texts agent)))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (agent-followup agent (user-text "C"))
    (is (same '("active" "C") (user-message-texts agent)))
    (is (= 2 (length (mock-adapter-requests adapter))))))

(test removing-the-latched-wake-before-convergence-suppresses-the-replay
  (let* ((ctx (plugin-ctx))
         agent
         (steer (user-text "steer me"))
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-cancel agent (list :kind :user)
                                                              (list :keep-inbox t))
                                                (agent-steer agent steer)
                                                ;; The wake is retracted before
                                                ;; convergence.
                                                (inbox-remove (agent-inbox agent)
                                                              (message-id steer)))))))
         (subject (plugin-agent ctx "removed-latched-wake" adapter)))
    (setf agent subject)
    (agent-followup agent (user-text "active"))
    (is (same '("active") (user-message-texts agent)))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (eq :idle (agent-status agent)))
    ;; No replay with nothing to run: the latched message is gone, so no empty
    ;; follow-up turn is recorded.
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))))

(test a-cancel-mid-step-aborts-the-active-turn-and-drops-every-queued-tail-item
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-followup agent
                                                                (user-text "queued tail"))
                                                (agent-cancel agent (list :kind :user)))))))
         (subject (plugin-agent ctx "a1" adapter)))
    (setf agent subject)
    (agent-followup agent (user-text "go"))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))
    (is (same '("go") (user-message-texts agent)))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (= 1 (length (mock-adapter-requests adapter))))))

(test a-cancel-after-a-waking-send-closes-its-turn-without-opening-a-step
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not run"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter)))
    ;; Both sends land in the window the turn boundary opens, and the cancel drops
    ;; them there: the turn boundary itself is what makes the replay valid.
    (cancel-at-pre-step
     ctx agent (list :kind :user)
     :before (lambda () (agent-followup agent (user-text "drop me second"))))
    (agent-followup agent (user-text "drop me first"))
    (is (null (user-message-texts agent)))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (zerop (count :step/start (event-types (agent-session agent)))))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))
    (is (eq :idle (agent-status agent)))))

(test a-pre-step-cancel-leaves-the-agent-idle-with-no-step-run
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "x"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter)))
    ;; A waiter upstream registers before the cancel cannot rely on a running→idle
    ;; transition, because cancellation drops the turn before it runs; the skip path
    ;; must settle it directly.  Here the send answers only after convergence, so
    ;; the predicate is the same question as that promise.
    (cancel-at-pre-step ctx agent (list :kind :user))
    (agent-followup agent (user-text "q"))
    (is (agent-when-idle agent))
    (is (eq :idle (agent-status agent)))
    (is (zerop (count :step/start (event-types (agent-session agent)))))
    (is (zerop (length (mock-adapter-requests adapter))))))

(test a-running-listener-cancel-drops-the-turn-and-later-prompts-still-run
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not run")
                                               (text-response "later reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (stats (dispatch-stats ctx))
         (dropped nil))
    ;; `agent/status` is synchronous, so cancellation can land before the durable
    ;; turn-start commit and must drop the reserved work.  The cancellation is
    ;; one-shot: the later prompt's own running transition is not a cancellation.
    (context-on ctx :agent/status
                (lambda (payload)
                  (when (and (not dropped)
                             (eq agent (getf payload :agent))
                             (eq :running (getf payload :status)))
                    (setf dropped t)
                    (agent-cancel agent (list :kind :user)))))
    (agent-followup agent (user-text "go"))
    ;; No turn opened, nothing streamed, and the marker was reset: a later prompt
    ;; still runs.
    (is (zerop (getf stats :frames)))
    (is (zerop (count :turn/start (event-types (agent-session agent)))))
    (agent-followup agent (user-text "later"))
    (is (same '("later") (user-message-texts agent)))
    (is (= 1 (length (mock-adapter-requests adapter))))))

(test a-running-listener-cancel-replays-replacement-work-at-convergence
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "A reply")
                                               (text-response "B reply")
                                               (text-response "C reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (replaced nil))
    (context-on ctx :agent/status
                (lambda (payload)
                  (when (and (eq agent (getf payload :agent))
                             (eq :running (getf payload :status))
                             (not replaced))
                    (setf replaced t)
                    (agent-cancel agent (list :kind :user))
                    (agent-followup agent (user-text "B")))))
    (agent-followup agent (user-text "A"))
    ;; B's wake was latched behind the cancelled driver: it runs on its own, with no
    ;; trace of A in the log.
    (is (same '("B") (user-message-texts agent)))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (agent-followup agent (user-text "C"))
    (is (same '("B" "C") (user-message-texts agent)))
    (is (= 2 (length (mock-adapter-requests adapter))))
    (is (= 2 (count :turn/end (event-types (agent-session agent)))))))

(test a-prompt-queued-during-pre-step-cancellation-replays-at-convergence
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "A reply")
                                               (text-response "B reply")
                                               (text-response "C reply"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter)))
    (cancel-at-pre-step ctx agent (list :kind :user)
                        :after (lambda () (agent-followup agent (user-text "B"))))
    (agent-followup agent (user-text "A"))
    (is (same '("B") (user-message-texts agent)))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (= 1 (length (mock-adapter-requests adapter))))
    (agent-followup agent (user-text "C"))
    (is (same '("B" "C") (user-message-texts agent)))
    (is (= 2 (length (mock-adapter-requests adapter))))
    ;; A's turn boundary, B's, and C's: the dropped turn still closes its boundary.
    (is (= 3 (count :turn/end (event-types (agent-session agent)))))))

(test a-replacement-queued-by-an-abort-observer-replays-at-convergence
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (observing-call
                                  (lambda (request)
                                    ;; Upstream listens on the model request's own
                                    ;; signal for the abort and sends from that
                                    ;; listener; the same listener here is armed
                                    ;; from inside the call it belongs to.
                                    (eikonal.harness.util.timeout:abort-signal-listen
                                     (getf request :signal)
                                     (lambda (reason)
                                       (declare (ignore reason))
                                       (agent-followup agent (user-text "replacement"))))
                                    (agent-cancel agent (list :kind :user))))
                                 (text-response "replacement reply")
                                 (text-response "wake reply"))))
         (subject (plugin-agent ctx "abort-observer-replacement" adapter)))
    (setf agent subject)
    (agent-followup agent (user-text "original"))
    ;; The abort-observer wake was latched: the replacement runs at convergence, so
    ;; the original turn is followed by a completed replacement turn.
    (is (= 2 (length (mock-adapter-requests adapter))))
    (is (same '("original" "replacement") (user-message-texts agent)))
    (is (zerop (length (inbox-next-turn (agent-inbox agent)))))
    (is (same '((:kind :aborted :reason (:kind :user)) (:kind :completed))
              (turn-end-reasons (agent-session agent))))
    (agent-followup agent (user-text "wake it"))
    (is (= 3 (length (mock-adapter-requests adapter))))
    (is (same '("original" "replacement" "wake it") (user-message-texts agent)))))

(test a-prompt-after-a-cancelled-turn-settles-runs-normally
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-cancel agent (list :kind :user))))
                                 (text-response "second reply"))))
         (subject (plugin-agent ctx "a1" adapter)))
    (setf agent subject)
    ;; First turn is cancelled mid-step; the marker must be reset after it, so a
    ;; fresh prompt runs to completion instead of being dropped by a stale marker.
    (agent-followup agent (user-text "first"))
    (agent-followup agent (user-text "second"))
    (is (member "second" (user-message-texts agent) :test #'equal))
    (is (= 2 (count :turn/end (event-types (agent-session agent)))))))

(test a-cancel-clears-the-turns-steering
  (let* ((ctx (plugin-ctx))
         agent
         (adapter (make-instance
                   'mock-adapter
                   :script (list (acting-call (lambda ()
                                                (agent-steer agent (user-text "steer text"))
                                                (agent-cancel agent (list :kind :user)))))))
         (subject (plugin-agent ctx "a1" adapter)))
    (setf agent subject)
    ;; Steer joins the running turn's steering FIFO, then the cancel drops it: the
    ;; steering must NOT be re-enqueued as a fresh turn.
    (agent-followup agent (user-text "go"))
    ;; After the cancelled turn settles, the agent is idle with NO follow-up turn
    ;; started from the dropped steering.
    (is (eq :idle (agent-status agent)))
    (is (= 1 (count :turn/start (event-types (agent-session agent)))))
    (is (not (member "steer text" (user-message-texts agent) :test #'equal)))))

;;; ---------------------------------------------------------------------------
;;; The first cause, and the step boundary
;;; ---------------------------------------------------------------------------

(test the-first-typed-cause-wins
  (let* ((ctx (plugin-ctx))
         agent
         (cause (list :kind :parent))
         (seen (list nil))
         (adapter (make-instance
                   'mock-adapter
                   :script (list (observing-call
                                  (lambda (request)
                                    (setf (first seen) (getf request :signal))
                                    ;; The first cancellation typed the turn; the
                                    ;; second must not overwrite it.
                                    (agent-cancel agent cause)
                                    (agent-cancel agent (list :kind :user)))))))
         (subject (plugin-agent ctx "typed-first-wins" adapter)))
    (setf agent subject)
    (agent-followup agent (user-text "go"))
    ;; What the runtime carries is the very object the caller supplied, and the
    ;; durable outcome names the same cause.
    (is (eq cause (eikonal.harness.util.timeout:abort-signal-reason (first seen))))
    (let ((reason (first (turn-end-reasons (agent-session agent)))))
      (is (eq :aborted (getf reason :kind)))
      ;; The durable append detaches its payload, so the turn boundary names the
      ;; same cause by value; the identity claim above is about what the in-flight
      ;; request carried.
      (is (same (list :kind :parent) (getf reason :reason))))))

(test a-cancel-from-a-step-start-watcher-drops-the-step-and-balances-the-log
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not stream"))))
         (ctx (plugin-ctx))
         (agent (plugin-agent ctx "a1" adapter))
         (stats (dispatch-stats ctx)))
    ;; A step/start session-event watcher fires AFTER step/start was appended (and
    ;; after the pre-step extension point), so cancelling there lands in the SECOND
    ;; check — the one that must close the already-open step to balance the log.
    (context-on ctx :session/event
                (lambda (session event)
                  (when (and (eq session (agent-session agent))
                             (eq (event-type event) :step/start))
                    (agent-cancel agent (list :kind :user)))))
    (agent-followup agent (user-text "go"))
    (is (zerop (getf stats :frames)))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))
    (let ((types (event-types (agent-session agent))))
      (is (= (count :step/start types) (count :step/end types))))))

(test a-cancel-from-an-assistant-message-watcher-skips-execution-but-balances-replay
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (tool-call-response "c1" "danger" +empty-object+)
                                               (text-response "recovered after cancellation"))))
         (ctx (plugin-ctx))
         (executions 0)
         (agent nil))
    (tool-runtime-register
     (tools-of ctx) ctx
     (define-content-tool-fixture
      (list :name "danger"
            :description "must not run after cancellation"
            :parameters +empty-object+
            :execute (lambda (args exec)
                       (declare (ignore args exec))
                       (incf executions)
                       (vector (list :type :text :text "ran"))))))
    (setf agent (plugin-agent ctx "cancel-after-assistant-message" adapter))
    (let ((watching t))
      ;; One-shot, as upstream's `dispose()' after the first turn is: the resumed
      ;; turn's own message must not be cancelled by the same watcher.
      (context-on ctx :session/event
                  (lambda (session event)
                    (when (and watching
                               (eq session (agent-session agent))
                               (eq (event-type event) :assistant/message))
                      (setf watching nil)
                      (agent-cancel agent (list :kind :user))))))
    (agent-followup agent (user-text "go"))
    ;; The call the model proposed never ran, but its pair is durable: the
    ;; cancellation overtook dispatch, so the port records the ordered synthetic
    ;; call/result pair the replay needs.
    (is (zerop executions))
    (is (same '((:kind :aborted :reason (:kind :user)))
              (turn-end-reasons (agent-session agent))))
    (let ((session (agent-session agent)))
      (is (same '("c1") (event-call-ids session :tool/call)))
      (is (same '("c1") (event-call-ids session :tool/result)))
      (is (result-error-p session "c1"))
      (is (same (list :name "AbortError"
                      :code eikonal.harness.native.tools:+tool-aborted-before-dispatch+)
                (result-error session "c1"))))
    ;; The next step replays the pair as a failed tool result, so the resumed turn
    ;; is valid and completes.
    (agent-followup agent (user-text "continue safely"))
    (is (same (list :kind :aborted :reason (list :kind :user))
              (first (turn-end-reasons (agent-session agent)))))
    (is (same (list :kind :completed) (second (turn-end-reasons (agent-session agent)))))
    ;; A native-v4 answer is a :TOOL message whose own :IS-ERROR records the
    ;; failure, so the replay carries it on the message rather than on a block.
    (is (some (lambda (message) (and (eq (getf message :role) :tool)
                                     (getf message :is-error)))
              (getf (second-request adapter) :messages)))))

;;; ---------------------------------------------------------------------------
;;; Disposal from a landing boundary
;;; ---------------------------------------------------------------------------
;; Upstream's `dispose()' awaits the driver's quiescence before it unwinds the scope
;; and closes the session's write path.  This port's disposal is synchronous, so the
;; two cases below pin where the port's teardown stops the driver — and the log's
;; sixth section records the ordering difference.

(test a-disposal-from-the-running-notification-drops-queued-work-before-turn-start
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not run"))))
         (ctx (lifecycle-harness adapter))
         (handle (lifecycle-create ctx "dispose-running-session"))
         (agent (agent-of handle)))
    ;; `agent/status' is synchronous, so a disposal there lands before the durable
    ;; turn-start commit and must drop the reserved work.
    (context-on ctx :agent/status
                (lambda (payload)
                  (when (and (eq agent (getf payload :agent))
                             (eq :running (getf payload :status)))
                    (dispose-handle handle))))
    (agent-followup agent (user-text "drop before claim"))
    (is (eq :idle (agent-status agent)))
    (is (zerop (count :turn/start (event-types (agent-session agent)))))
    (is (null (user-message-texts agent)))
    (is (zerop (length (mock-adapter-requests adapter))))))

(test a-disposal-from-a-step-start-watcher-stops-before-adapter-dispatch
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (text-response "should not stream"))))
         (ctx (lifecycle-harness adapter))
         (handle (lifecycle-create ctx "dispose-step-start-session"))
         (agent (agent-of handle))
         (stats (dispatch-stats ctx)))
    ;; Disposal cancels with `{kind: disposed}'; a disposal landing on the step
    ;; boundary must stop before any adapter dispatch.
    (context-on ctx :session/event
                (lambda (session event)
                  (when (and (eq session (agent-session agent))
                             (eq (event-type event) :step/start))
                    (dispose-handle handle))))
    (agent-followup agent (user-text "go"))
    (is (zerop (getf stats :frames)))
    (is (zerop (length (mock-adapter-requests adapter))))
    ;; The interrupted turn is still closed, and closed in balance.  The original
    ;; reads it differently: its harness always owns a durable session write handle,
    ;; so the teardown it runs releases the write path and the closing appends are
    ;; refused.  This port's create path owns a write handle only when a persistence
    ;; backend is configured, which this harness does not mount; the difference is
    ;; recorded in the log's sixth section.
    (let ((types (event-types (agent-session agent))))
      (is (member :turn/end types))
      (is (= (count :step/start types) (count :step/end types))))))

;;; ---------------------------------------------------------------------------
;;; Streams a cancellation settles
;;; ---------------------------------------------------------------------------

(test a-cancel-mid-stream-finalizes-the-streamed-prefix
  (let* ((adapter (make-instance 'mock-adapter
                                 :script (list (hanging-prefix "partial")
                                               (text-response "after"))))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "partial-finalize" adapter))
    (cancel-on-text ctx agent "partial")
    (agent-followup agent (user-text "go"))
    ;; The prefix the user watched stream is committed as the step's message,
    ;; carrying the truncation marker and the exact embedded stream that delivered
    ;; it.
    (let* ((session (agent-session agent))
           (event (event-of session :assistant/message))
           (data (event-data event))
           (types (event-types session)))
      (is (same (vector (list :type :text :text "partial"))
                (message-content (getf data :message))))
      (is (eq t (getf data :interrupted)))
      (is (some (lambda (chunk)
                  (and (eq (getf chunk :type) :text-delta)
                       (equal "partial" (getf chunk :text))))
                (stream-chunks (getf data :stream))))
      (is (null (event-source-event-seqs event)))
      (is (< (position :assistant/message types) (position :step/end types)))
      (is (< (position :step/end types) (position :turn/end types))))
    ;; The next request derives the finalized prefix: the model sees what the user
    ;; saw.
    (agent-followup agent (user-text "continue"))
    (is (member "partial" (assistant-texts (second-request adapter)) :test #'equal))))

(test a-cancel-racing-the-final-chunk-retains-the-terminal-replay-state
  (let* ((replay-state (list :blocks (vector "text-meta")))
         (response (coerce (append (coerce (subseq (text-response "complete") 0 4) 'list)
                                   (list (list :type :finish
                                               :reason (list :kind :stop)
                                               :replay-state replay-state)))
                           'vector))
         (adapter (make-instance 'mock-adapter :script (list response)))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "terminal-cancel-replay" adapter))
    (cancel-on-chunk ctx agent :finish)
    (agent-followup agent (user-text "go"))
    (let* ((session (agent-session agent))
           (event (event-of session :assistant/message))
           (message (getf (event-data event) :message)))
      (is (same replay-state
                (eikonal.harness.native.llm:message-source-replay-state (message-source message))))
      (is (eq t (getf (event-data event) :interrupted)))
      ;; And the log still restores: a cancellation that raced the final chunk left
      ;; a replayable account of what the user saw.
      (is (replayable-p session)))))

(test a-cancel-during-reasoning-only-streaming-finalizes-the-reasoning-prefix
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (hanging-after
                                  (list :type :block-start :index 0 :block-type :reasoning)
                                  (list :type :reasoning-delta :index 0
                                        :text "thinking about it")
                                  (list :type :usage
                                        :usage (list :input-tokens 7 :output-tokens 4))))))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "reasoning-finalize" adapter))
    (cancel-on-chunk ctx agent :usage)
    (agent-followup agent (user-text "go"))
    (let* ((data (event-data (event-of (agent-session agent) :assistant/message))))
      (is (same (vector (list :type :reasoning :text "thinking about it"))
                (message-content (getf data :message))))
      ;; A usage chunk delivered before the cancel travels with the finalized prefix.
      (is (same (list :input-tokens 7 :output-tokens 4) (getf data :usage))))))

(test a-cancel-drops-a-half-streamed-tool-call-and-keeps-the-text-before-it
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (hanging-after
                                  (list :type :block-start :index 0 :block-type :text)
                                  (list :type :text-delta :index 0 :text "reading the file")
                                  (list :type :block-end :index 0
                                        :block (list :type :text :text "reading the file"))
                                  (list :type :block-start :index 1 :block-type :tool-call)
                                  (list :type :tool-call-delta :index 1 :id "c1" :name "read"
                                        :arguments-delta "{\"pa")))))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "tool-call-drop" adapter))
    (cancel-on-chunk ctx agent :tool-call-delta)
    (agent-followup agent (user-text "go"))
    ;; The undispatched call is dropped whole — no dangling tool_use to pair.
    (let ((session (agent-session agent)))
      (is (same (vector (list :type :text :text "reading the file"))
                (message-content (getf (event-data (event-of session :assistant/message))
                                       :message))))
      (is (not (member :tool/call (event-types session)))))))

(test a-cancel-before-any-visible-content-finalizes-nothing
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (hanging-after
                                  (list :type :block-start :index 0 :block-type :tool-call)
                                  (list :type :tool-call-delta :index 0 :id "c1" :name "read"
                                        :arguments-delta "{\"pa")))))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "nothing-to-finalize" adapter))
    (cancel-on-chunk ctx agent :tool-call-delta)
    (agent-followup agent (user-text "go"))
    (is (not (member :assistant/message (event-types (agent-session agent)))))
    ;; What the attempt did account for is still durable, as the bare attempt record.
    (is (member :assistant/attempt (event-types (agent-session agent))))))

(test a-cancel-during-error-recovery-does-not-finalize-the-failed-stream
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (coerce (list (list :type :block-start :index 0
                                                     :block-type :text)
                                               (list :type :text-delta :index 0
                                                     :text "doomed partial")
                                               (failed-finish "boom" "SERVER_ERROR"))
                                         'vector))))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "recovery-cancel" adapter))
    ;; Cancellation lands while `agent/request-error` is in flight — the window
    ;; dsh-llm-retry opens when its backoff waits after appending the retry record.
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore next))
                  (agent-cancel (getf payload :agent) (list :kind :user))
                  nil))
    (agent-followup agent (user-text "go"))
    ;; The failed stream's prefix stays off the surface: clients reset it on retry,
    ;; and provider failures commit nothing.
    (is (not (member :assistant/message (event-types (agent-session agent)))))
    (is (eq :aborted (getf (first (turn-end-reasons (agent-session agent))) :kind)))))

;;; ---------------------------------------------------------------------------
;;; Attempts kept across a failure
;;; ---------------------------------------------------------------------------

(test a-retry-retains-the-failed-attempt-while-the-final-message-embeds-only-its-own-stream
  (let* ((adapter (make-instance
                   'mock-adapter
                   :script (list (coerce (list (list :type :block-start :index 0
                                                     :block-type :text)
                                               (list :type :text-delta :index 0
                                                     :text "doomed partial")
                                               (failed-finish "boom" "SERVER_ERROR"))
                                         'vector)
                                 (text-response "recovered"))))
         (ctx (plugin-ctx))
         (agent nil))
    (setf agent (plugin-agent ctx "retry-discards-content" adapter))
    (context-on ctx :agent/request-error
                (lambda (payload next)
                  (declare (ignore payload next))
                  (list :kind :retry)))
    (agent-followup agent (user-text "go"))
    (let* ((session (agent-session agent))
           (messages (loop for event across (session-events session 0 nil :decode nil)
                           when (eq (event-type event) :assistant/message)
                             collect event))
           (attempt (event-of session :assistant/attempt)))
      ;; One message — the retried one — and it carries only its own stream.
      (is (= 1 (length messages)))
      (is (same (vector (list :type :text :text "recovered"))
                (message-content (getf (event-data (first messages)) :message))))
      (is (null (getf (event-data (first messages)) :interrupted)))
      ;; The failed attempt keeps what it had streamed.
      (is (some (lambda (chunk) (equal "doomed partial" (getf chunk :text)))
                (stream-chunks (getf (event-data attempt) :stream))))
      (is (notany (lambda (chunk) (equal "doomed partial" (getf chunk :text)))
                  (stream-chunks (getf (event-data (first messages)) :stream)))))))

(test a-partial-attempt-is-retained-when-the-stream-fails-without-cancellation
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "unused"))))
         (ctx (plugin-ctx))
         (agent nil))
    ;; The middleware answers the terminal error finish the runtime would have
    ;; normalized a throwing generator into, because a materialized stream cannot
    ;; throw between two chunks.
    (context-on ctx :llm/stream
                (lambda (request next)
                  (declare (ignore request next))
                  (coerce (list (list :type :block-start :index 0 :block-type :text)
                                (list :type :text-delta :index 0
                                      :text "partial before failure")
                                (failed-finish "provider transport failed"
                                               "PROVIDER_ERROR"))
                          'vector)))
    (setf agent (plugin-agent ctx "provider-stream-rejection" adapter))
    (agent-followup agent (user-text "go"))
    (let* ((session (agent-session agent))
           (attempt (event-of session :assistant/attempt))
           (reason (first (turn-end-reasons session))))
      (is (some (lambda (chunk) (equal "partial before failure" (getf chunk :text)))
                (stream-chunks (getf (event-data attempt) :stream))))
      (is (eq :error (getf reason :kind)))
      (is (equal "provider transport failed" (getf (getf reason :error) :message))))))

;;; ---------------------------------------------------------------------------
;;; Cooperative boundaries
;;; ---------------------------------------------------------------------------
;; Upstream blocks each continuation until the turn's own signal aborts, then
;; cancels, for five stages.  A synchronous continuation cannot block, so the
;; listener cancels and lets the driver's own check meet the abort — which is the
;; same instant and the same check.  Each stage still reads the signal its boundary
;; was handed, which is the contract the case is about.

(defun cooperative-stage (stage)
  "Run one upstream `it.each' stage and answer the turn's last end reason."
  (let* ((tool-stage (eq stage :tool))
         (adapter (make-instance 'mock-adapter
                                 :script (list (if tool-stage
                                                   (tool-call-response "blocked-tool"
                                                                       "blocked"
                                                                       +empty-object+)
                                                   (text-response "done")))))
         (ctx (plugin-ctx :config (if tool-stage
                                      ;; A tool body that cancels its own turn must
                                      ;; run on the calling thread, which is the cap
                                      ;; of one: a pool would hand it to a worker.
                                      (list :agents #() :max-parallel-tool-calls 1)
                                      (list :agents #()))))
         (agent nil)
         (cause (list :kind :user)))
    (when tool-stage
      (tool-runtime-register
       (tools-of ctx) ctx
       (define-content-tool-fixture
        (list :name "blocked"
              :description "wait for cancellation"
              :parameters +empty-object+
              :execute (lambda (args exec)
                         (declare (ignore args))
                         ;; The tool execution carries the turn's own signal.
                         (is (not (null (execution-signal exec))))
                         (agent-cancel agent cause)
                         (vector (list :type :text :text "cancelled")))))))
    (setf agent (plugin-agent ctx (format nil "cooperative-~(~a~)" stage) adapter))
    (ecase stage
      (:pre-step
       (cancel-at-pre-step ctx agent cause))
      (:system-prompt
       (context-on ctx :system-prompt/assemble
                   (lambda (assembly context next)
                     (declare (ignore assembly))
                     (when (eq agent (getf context :agent))
                       ;; The turn's assembly states its own signal.
                       (is (not (null (getf context :signal))))
                       (agent-cancel agent cause))
                     (funcall next))))
      (:request
       (context-on ctx :agent/request
                   (lambda (payload next)
                     (when (eq agent (getf payload :agent))
                       (is (not (null (getf payload :signal))))
                       (agent-cancel agent cause))
                     (funcall next))))
      (:stopping
       (context-on ctx :agent/turn-stopping
                   (lambda (payload)
                     (when (eq agent (getf payload :agent))
                       (is (not (null (getf payload :signal))))
                       (agent-cancel agent cause)))))
      (:tool nil))
    (agent-followup agent (user-text "go"))
    (first (last (turn-end-reasons (agent-session agent))))))

(test a-cooperative-pre-step-boundary-settles-from-the-explicit-turn-signal
  (is (same (list :kind :aborted :reason (list :kind :user))
            (cooperative-stage :pre-step))))

(test a-cooperative-system-prompt-boundary-settles-from-the-explicit-turn-signal
  (is (same (list :kind :aborted :reason (list :kind :user))
            (cooperative-stage :system-prompt))))

(test a-cooperative-request-boundary-settles-from-the-explicit-turn-signal
  (is (same (list :kind :aborted :reason (list :kind :user))
            (cooperative-stage :request))))

(test a-cooperative-stopping-boundary-settles-from-the-explicit-turn-signal
  (is (same (list :kind :aborted :reason (list :kind :user))
            (cooperative-stage :stopping))))

(test a-cooperative-tool-boundary-settles-from-the-explicit-turn-signal
  (is (same (list :kind :aborted :reason (list :kind :user))
            (cooperative-stage :tool))))
