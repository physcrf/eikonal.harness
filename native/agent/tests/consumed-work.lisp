;;;; consumed-work.lisp --- one agent log's account of the work it consumed
;;;;
;;;; Port of tests/consumed-work.spec.ts, eleven cases.

(in-package #:eikonal.harness.native.agent/tests)

(in-suite agent-suite)

(defun consumed (session)
  "The consumed-work account of SESSION's whole log."
  (fold-consumed-work (session-events session 0 nil :decode t)))

(defun end-turn (work)
  "The turn number of WORK's accounting turn, or NIL when it has none."
  (let ((end (consumed-work-end work)))
    (and end (getf (event-data end) :turn))))

(test reports-nothing-for-a-log-that-consumed-no-work
  (let ((session (session-create "empty")))
    (accept session "queued")
    (let ((work (consumed session)))
      (is (null (consumed-work-end work)))
      (is (not (consumed-work-dropped-unrun work))))))

(test reports-the-latest-turn-that-entered-a-model-step
  (let ((session (session-create "stepped")))
    (stepped-turn session 1 '(:kind :completed))
    (stepped-turn session 2 '(:kind :max-tokens))
    (is (same '(:turn 2 :reason (:kind :max-tokens))
              (event-data (consumed-work-end (consumed session)))))))

(test reports-a-turn-that-claimed-its-input-and-then-failed-before-any-step
  (let ((session (session-create "failed-claim")))
    (stepped-turn session 1 '(:kind :completed))
    ;; The step boundary runs the durability checkpoint and prompt assembly, so a
    ;; turn can take its input and then fail without entering a step.
    (session-append session :turn/start (list :turn 2))
    (claim session)
    (session-append session :turn/end
                    (list :turn 2
                          :reason (list :kind :error
                                        :error (list :message "ENOSPC" :code "UNKNOWN"))))
    (is (eql 2 (end-turn (consumed session))))))

(test reports-a-turn-that-claimed-its-input-and-was-then-stopped-before-any-step
  (let ((session (session-create "stopped-claim")))
    (stepped-turn session 1 '(:kind :completed))
    (session-append session :turn/start (list :turn 2))
    (claim session)
    (session-append session :turn/end
                    (list :turn 2 :reason (list :kind :aborted :reason (list :kind :user))))
    (is (eql 2 (end-turn (consumed session))))))

(test ignores-a-turn-stopped-failed-or-rejected-without-taking-any-input
  (let ((session (session-create "no-claim")))
    (stepped-turn session 1 '(:kind :completed))
    (session-append session :turn/start (list :turn 2))
    (session-append session :turn/end
                    (list :turn 2 :reason (list :kind :aborted :reason (list :kind :parent))))
    (session-append session :turn/start (list :turn 3))
    (session-append session :turn/end
                    (list :turn 3 :reason (list :kind :error
                                                :error (list :message "x" :code "UNKNOWN"))))
    (session-append session :turn/start (list :turn 4))
    (session-append session :turn/end (list :turn 4 :reason (list :kind :blocked)))
    ;; None of these turns describes work: they opened, found nothing of their own,
    ;; and closed.
    (is (eql 1 (end-turn (consumed session))))))

(test reports-a-turn-whose-claimed-input-a-pre-step-rejection-discarded
  (let ((session (session-create "rejected-claim")))
    (stepped-turn session 1 '(:kind :completed))
    (session-append session :turn/start (list :turn 2))
    (claim session)
    (session-append session :turn/end (list :turn 2 :reason (list :kind :blocked)))
    ;; Rejection does not retain the claimed messages, so the `blocked' end is the
    ;; only account of input that will never run.
    (is (eql 2 (end-turn (consumed session))))))

(test ignores-a-claim-its-own-turn-emptied
  (let ((session (session-create "emptied-claim")))
    (stepped-turn session 1 '(:kind :completed))
    (session-append session :turn/start (list :turn 2))
    (claim session)
    (session-append session :turn/end (list :turn 2 :reason (list :kind :completed)))
    ;; An emptied claim ran nothing and dropped nothing: a listener rewrote the
    ;; batch away, which is not this log's account of the work.
    (is (eql 1 (end-turn (consumed session))))))

(test credits-a-claim-with-no-open-turn-to-no-turn-at-all
  (let ((session (session-create "mid-turn-suffix")))
    (stepped-turn session 1 '(:kind :completed))
    ;; An owned suffix can begin inside a turn whose start it does not contain, so
    ;; a claim may appear with no turn to attribute it to.
    (claim session)
    (session-append session :turn/end
                    (list :turn 2 :reason (list :kind :aborted :reason (list :kind :user))))
    (is (eql 1 (end-turn (consumed session))))))

(test reports-work-cancelled-out-of-the-inbox-after-the-last-accounting-turn
  (let ((session (session-create "dropped")))
    (stepped-turn session 1 '(:kind :completed))
    (accept session "never runs")
    (cancel-pending session)
    (let ((work (consumed session)))
      ;; No turn opened over it, so only the cancellation says the work was cut short.
      (is (eql (event-seq (first (turn-ends session)))
               (event-seq (consumed-work-end work))))
      (is (consumed-work-dropped-unrun work)))))

(test keeps-a-replacement-pending-rather-than-counting-it-as-dropped
  (let ((session (session-create "replaced")))
    (stepped-turn session 1 '(:kind :completed))
    (session-append session :agent/inbox/spliced
                    (list :target :next-turn :start 0 :removed-count 1
                          :inserted (vector (message "rewritten")) :outcome :canceled))
    (is (not (consumed-work-dropped-unrun (consumed session))))))

(test lets-a-later-accounting-turn-absorb-an-earlier-drop
  (let ((session (session-create "absorbed")))
    (stepped-turn session 1 '(:kind :completed))
    (cancel-pending session)
    (stepped-turn session 2 '(:kind :completed))
    (let ((work (consumed session)))
      (is (eql (event-seq (car (last (turn-ends session))))
               (event-seq (consumed-work-end work))))
      (is (not (consumed-work-dropped-unrun work))))))
