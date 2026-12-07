;;;; agent-loop-testkit.lisp --- the four cases of the upstream spec
;;;;
;;;; One case per upstream `it' in `agent-loop-testkit.spec.ts'.  What the module
;;;; owes its callers: a fail-fast Inbox that refuses every mutation, a mountable
;;;; prerequisite spine with a configurable prompt and tool registry, a mutable
;;;; in-memory Inbox stub, and a production loop driver whose Agent records real
;;;; durable inbox events and whose claim admits pending input.

(in-package #:eikonal.harness.test-support.agent-loop-testkit/tests)

(in-suite agent-loop-testkit-suite)

;;; ---------------------------------------------------------------------------
;;; The fail-fast Inbox
;;; ---------------------------------------------------------------------------

(test rejects-mutations-through-an-unsupported-stub-inbox
  (let ((inbox (unsupported-inbox)))
    (is (same (vector) (inbox-next-turn inbox)))
    (is (same (vector) (inbox-next-step inbox)))
    (is (signalled-with "this test Agent does not support Inbox mutations"
                        (lambda () (inbox-clear inbox))))))

;;; ---------------------------------------------------------------------------
;;; The prerequisite spine and the production loop
;;; ---------------------------------------------------------------------------

(test mounts-a-configurable-prerequisite-spine-and-the-production-agent-loop
  (let ((ctx (make-context)))
    (mount-agent-loop-test-dependencies
     ctx (list :system-prompt (list :persona-prefix "Test persona.")))
    (is (contains "Test persona."
                  (render-prompt
                   (system-prompt-assemble
                    (context-get ctx +system-prompt-service-name+) ctx))))
    (is (typep (mount-agent-loop-test-harness ctx) 'agent-loop-test-harness))
    (fiber-dispose (context-fiber ctx))))

;;; ---------------------------------------------------------------------------
;;; The mutable in-memory stub
;;; ---------------------------------------------------------------------------

(test provides-a-mutable-in-memory-inbox-stub-for-structural-agent-tests
  (let* ((inbox (create-inbox-stub))
         (first-turn (message "first turn"))
         (second-turn (message "second turn"))
         (first-step (message "first step"))
         (edited-turn (message "edited turn"))
         (edited-step (message "edited step")))
    (inbox-append inbox :next-turn first-turn)
    (inbox-prepend inbox :next-turn second-turn)
    (inbox-append inbox :next-step first-step)
    (is (same (vector second-turn first-turn) (inbox-next-turn inbox)))
    (is (same (vector first-step) (inbox-next-step inbox)))

    (is (eq t (inbox-replace inbox (message-id first-turn) edited-turn)))
    (is (eq t (inbox-replace inbox (message-id first-step) edited-step)))
    (is (null (inbox-replace inbox (message-id first-turn)
                             (message "missing replacement"))))
    (is (null (inbox-remove inbox (message-id first-turn))))
    (is (same (vector edited-turn) (inbox-splice inbox :next-turn -1 1 (vector))))
    (is (eq t (inbox-remove inbox (message-id edited-step))))

    (inbox-clear inbox)
    (is (same (vector) (inbox-next-turn inbox)))
    (is (same (vector) (inbox-next-step inbox)))))

;;; ---------------------------------------------------------------------------
;;; Durable behavior through a production Agent
;;; ---------------------------------------------------------------------------

(test drives-durable-inbox-behavior-through-a-production-agent
  (let ((ctx (make-context)))
    (mount-agent-loop-test-dependencies ctx)
    (let* ((harness (mount-agent-loop-test-harness ctx))
           (agent (harness.create harness "agent-loop-testkit-inbox"))
           (turn (message "turn"))
           (step (message "step"))
           (inserted '())
           (claimed '()))
      (context-on ctx 'agent/inbox/inserted
                  (lambda (payload)
                    (when (eq (getf payload :agent) agent)
                      (push (message-id (getf payload :message)) inserted))))
      (context-on ctx 'agent/inbox/claimed
                  (lambda (payload)
                    (when (eq (getf payload :agent) agent)
                      (push (list (message-id (getf payload :message))
                                  (getf payload :turn))
                            claimed))))

      (inbox-append (agent-inbox agent) :next-turn turn)
      (inbox-append (agent-inbox agent) :next-step step)

      (is (same (list (message-id turn) (message-id step)) (reverse inserted)))
      (is (signalled-with (format nil "message ~s is already pending"
                                  (message-id turn))
                          (lambda ()
                            (inbox-append (agent-inbox agent) :next-step turn))))

      ;; A persisted splice the fold cannot reach is refused when the projection
      ;; is read, whatever appended it.
      (let ((invalid
              (session-create
               "invalid-persisted-inbox"
               :seed (vector (list :type :agent/inbox/spliced
                                   :seq 0
                                   :time 1
                                   :data (list :target :next-turn
                                               :start 99
                                               :inserted (vector)))))))
        (is (signalled-with
             "invalid persisted inbox splice"
             (lambda ()
               (session-projection-registry-state-of
                (context-get ctx +session-projections-service-name+)
                invalid "inbox")))))

      ;; A durable inbox answers the wire-shaped messages its projection
      ;; stored, so identity is the message id rather than the typed object
      ;; handed to INBOX-APPEND.
      (is (same (vector (message-id step) (message-id turn))
                (map 'vector #'message-id
                     (harness.claim harness agent :next-turn 3))))
      (is (same (list (list (message-id step) 3) (list (message-id turn) 3))
                (reverse claimed)))
      (is (same (list :agent/inbox/spliced :agent/inbox/spliced
                      :agent/inbox/spliced :agent/inbox/spliced)
                (map 'list #'event-type (session-events (agent-session agent) 0 nil :decode nil))))

      (fiber-dispose (context-fiber ctx)))))
