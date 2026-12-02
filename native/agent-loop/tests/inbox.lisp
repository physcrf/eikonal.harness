;;;; inbox.lisp --- the durable pending-work projection and its facade
;;;;
;;;; One test per upstream `it' in `inbox.spec.ts'.  What the inbox owes its
;;;; caller: two readers of one shared projection, a mutation history that is the
;;;; only account of cancelled input, splice arithmetic that clamps whatever it is
;;;; given, and a refusal of any splice that would leave one identity pending
;;;; twice or move a coordinate the log cannot have held.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun message-with-content (message text)
  "MESSAGE's identity carrying TEXT's single text block.

The original's `freezeMessage({ ...message, content })': one message re-spelled
without disturbing the identity a pending list is keyed by."
  (let ((copy (copy-list message)))
    (setf (getf copy :content) (vector (list :type :text :text text)))
    copy))

(defun splice-data (event)
  "The four named members one `agent/inbox/spliced' event carries, plus its outcome."
  (let ((data (event-data event)))
    (list :target (getf data :target)
          :start (getf data :start)
          :removed-count (getf data :removed-count)
          :inserted (getf data :inserted)
          :outcome (getf data :outcome))))

;;; ---------------------------------------------------------------------------
;;; Reading the projection
;;; ---------------------------------------------------------------------------

(test reads-the-shared-projection-without-owning-its-registration
  (let* ((ctx (full-ctx))
         (unregister (register-inbox ctx))
         (session (create-session ctx "inbox-projection"))
         (pending (user-text "pending")))
    (session-append session :agent/inbox/spliced
                    (list :target :next-turn :start 0 :inserted (vector pending)))
    (let* ((agent (stub-agent "inbox-projection" session))
           (dispatch (agent-events ctx agent))
           (first (make-react-loop-inbox (projections-of ctx) session dispatch))
           (second (make-react-loop-inbox (projections-of ctx) session dispatch)))
      (is (same (vector pending) (inbox-next-turn first)))
      (is (same (vector pending) (inbox-next-turn second)))
      (is (same (list :next-turn (vector pending) :next-step (vector))
                (field (getf (session-projection-registry-snapshot
                              (projections-of ctx) session)
                             :values)
                       "inbox")))
      (projection-handle-dispose unregister)
      (multiple-value-bind (state present)
          (session-projection-registry-state-of (projections-of ctx) session "inbox")
        (is (null present))
        (is (null state)))
      (is (signalled-with "its projection registration is not active"
                          (lambda () (inbox-next-turn first)))))))

(test rejects-invalid-durable-coordinates-and-duplicate-identities-during-reconstruction
  (let ((out-of-range
          (reconstruct-persisted-inbox
           "invalid-inbox-range"
           (lambda (session)
             (session-append session :agent/inbox/spliced
                             (list :target :next-turn :start 0 :removed-count 1
                                   :inserted (vector)))))))
    (is (contains "invalid persisted inbox splice at session seq 0"
                  (princ-to-string out-of-range)))
    (is (contains "invalid inbox splice" (princ-to-string out-of-range))))
  (let* ((pending (user-text "duplicate"))
         (duplicate
           (reconstruct-persisted-inbox
            "invalid-inbox-duplicate"
            (lambda (session)
              (session-append session :agent/inbox/spliced
                              (list :target :next-turn :start 0 :inserted (vector pending)))
              (session-append session :agent/inbox/spliced
                              (list :target :next-step :start 0 :inserted (vector pending)))))))
    (is (contains "invalid persisted inbox splice at session seq 1"
                  (princ-to-string duplicate)))
    (is (contains (format nil "message ~s is already pending" (message-id pending))
                  (princ-to-string duplicate)))))

(test projects-inherited-inbox-events-in-a-forked-session
  (let* ((ctx (full-ctx))
         (parent (create-session ctx "inbox-fork-parent")))
    (register-inbox ctx)
    (let* ((parent-agent (stub-agent "inbox-fork-parent" parent))
           (parent-inbox (make-react-loop-inbox (projections-of ctx) parent
                                                (agent-events ctx parent-agent)))
           (inherited (user-text "parent pending")))
      (inbox-append parent-inbox :next-turn inherited)
      (let* ((child (session-store-fork (store-of ctx) ctx parent nil "inbox-fork-child"))
             (child-agent (stub-agent "inbox-fork-child" child))
             (child-inbox (make-react-loop-inbox (projections-of ctx) child
                                                 (agent-events ctx child-agent))))
        (is (= (session-inherited-event-count child) (length (session-events parent 0 nil :decode nil))))
        (is (same (vector inherited) (inbox-next-turn child-inbox)))
        (let ((own (user-text "child pending")))
          (inbox-append child-inbox :next-turn own)
          (is (same (vector inherited own) (inbox-next-turn child-inbox))))))))

(test updates-the-projection-cell-before-session-observers-run
  (let* ((bench (inbox-agent "inbox-live-projection"))
         (ctx (getf bench :ctx))
         (session (getf bench :session))
         (inbox (getf bench :inbox))
         (pending (user-text "direct"))
         (observed nil))
    (context-on ctx 'session/event
                (lambda (subject event)
                  (declare (ignore event))
                  (when (eq subject session)
                    (multiple-value-bind (state present)
                        (session-projection-registry-state-of
                         (projections-of ctx) session "inbox")
                      (when present (setf observed (getf state :next-turn)))))))
    (inbox-append inbox :next-turn pending)
    ;; The observer saw the mutation's result, not the state before it.
    (is (same (vector pending) observed))
    (is (same (list :next-turn (vector pending) :next-step (vector))
              (field (getf (session-projection-registry-snapshot
                            (projections-of ctx) session)
                           :values)
                     "inbox")))))

;;; ---------------------------------------------------------------------------
;;; Mutating
;;; ---------------------------------------------------------------------------

(test replaces-a-pending-message-by-identity-across-both-lists
  (let* ((bench (inbox-agent "replace-inbox"))
         (ctx (getf bench :ctx))
         (inbox (getf bench :inbox))
         (inserted (watch ctx 'agent/inbox/inserted :message))
         (discarded (watch ctx 'agent/inbox/discarded :message)))
    (let* ((original (user-text "original"))
           (next-step (user-text "step"))
           (replacement (user-text "replacement"))
           (edited (message-with-content next-step "edited step")))
      (inbox-append inbox :next-turn original)
      (inbox-append inbox :next-step next-step)
      (is (null (inbox-replace inbox (message-id (user-text "missing")) replacement)))
      (is (eq t (inbox-replace inbox (message-id original) replacement)))
      (is (eq t (inbox-replace inbox (message-id next-step) edited)))
      (is (same (vector replacement) (inbox-next-turn inbox)))
      (is (same (vector edited) (inbox-next-step inbox)))
      (is (same (list original next-step) (funcall discarded)))
      (is (same (list original next-step replacement edited) (funcall inserted)))
      (is (signalled-with "is already pending"
                          (lambda () (inbox-replace inbox (message-id edited) replacement)))))))

(test normalizes-splice-coordinates-rejects-duplicate-identities-and-reports-missing-removals
  (let* ((bench (inbox-agent "splice-inbox"))
         (inbox (getf bench :inbox))
         (first (user-text "first"))
         (second (user-text "second"))
         (prefixed (user-text "prefixed")))
    ;; A start past the end clamps to the end, which is a plain append.
    (inbox-splice inbox :next-turn 5 0 (vector first second))
    (is (same (vector first second) (inbox-next-turn inbox)))
    ;; A negative start counts back from the end.
    (is (same (vector second) (inbox-splice inbox :next-turn -1 1 (vector))))
    (inbox-prepend inbox :next-turn prefixed)
    (is (same (vector prefixed first) (inbox-next-turn inbox)))
    ;; `second' was removed by the splice above, so it is no longer pending.
    (is (null (inbox-remove inbox (message-id second))))
    ;; One identity may be pending in one list only.
    (is (signalled-with "is already pending"
                        (lambda () (inbox-append inbox :next-step first))))))

(test clears-both-pending-lists-as-durable-cancellations
  (let* ((bench (inbox-agent "clear-inbox"))
         (ctx (getf bench :ctx))
         (session (getf bench :session))
         (inbox (getf bench :inbox))
         (discarded (watch ctx 'agent/inbox/discarded :message))
         (next-turn (user-text "turn"))
         (next-step (user-text "step")))
    (inbox-append inbox :next-turn next-turn)
    (inbox-append inbox :next-step next-step)
    (let ((before-clear (length (session-events session 0 nil :decode nil))))
      (inbox-clear inbox)
      (is (same (vector) (inbox-next-turn inbox)))
      (is (same (vector) (inbox-next-step inbox)))
      ;; Next-step is cancelled before next-turn.
      (is (same (list next-step next-turn) (funcall discarded)))
      (let ((after (subseq (session-events session 0 nil :decode nil) before-clear)))
        (is (= 2 (length after)))
        (is (same (list :target :next-step :start 0 :removed-count 1
                        :inserted (vector) :outcome :canceled)
                  (splice-data (aref after 0))))
        (is (same (list :target :next-turn :start 0 :removed-count 1
                        :inserted (vector) :outcome :canceled)
                  (splice-data (aref after 1)))))
      ;; Clearing an empty inbox records nothing.
      (inbox-clear inbox)
      (is (= (+ before-clear 2) (length (session-events session 0 nil :decode nil)))))))
