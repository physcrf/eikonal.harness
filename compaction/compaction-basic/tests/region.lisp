;;;; region.lisp --- retention selection and the compaction transaction
;;;;
;;;; Port of `describe('compaction region transaction')' and the selection cases
;;;; of `describe('pressure measurement and retention')' of
;;;; `compaction-basic.spec.ts'.  The transaction is driven directly, with the
;;;; substituted stub meter and a stub summarizer hook, which is what the region
;;;; module's own dependencies are.
;;;;
;;;; Not ported, with their reasons:
;;;;
;;;;   * `uses one unified measurement for each pressure-and-retention decision',
;;;;     `meters an unlisted model …', `re-resolves capacity …', `uses the latest
;;;;     logged request envelope …', and `counts the durable routed request
;;;;     envelope …' are `compactIfNeeded' cases and are ported in engine.lisp;
;;;;   * `rejects a meter snapshot that changed before summarization began' spies
;;;;     on the meter's `measure' method; a synchronous port has no spy, so the
;;;;     equivalent is exercised by the stub summarizer that mutates the surface;
;;;;   * `stringifies non-Error failures in the durable end bracket' sets a
;;;;     JavaScript string as the thrown value; the port's failures are
;;;;     conditions, and the non-condition path is covered by %ERROR-TEXT.

(in-package #:eikonal.harness.compaction.compaction-basic/tests)

(in-suite basic-compaction-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defun run-region (session start end &key dependencies (agent (stub-agent session)))
  "Run one automatic (current-turn, whole-surface) region transaction."
  (compact-surface-region (or dependencies (region-dependencies))
                          session start end agent
                          (list :owner :current-turn :stability :whole-surface)))

(defun one-tool-pair ()
  "A session holding one open tool pair: an assistant call and its result."
  (let ((session (session-create "one-tool-pair")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :step/start (list :turn 1 :step 1))
    (append-assistant session (vector (tool-call-block "only" "read")))
    (session-append session :tool/call
                    (list :turn 1 :step 1 :call-id "only" :name "read" :arguments "{}"))
    (append-tool-result session "only" (vector (text-block "result")))
    session))

;;; ---------------------------------------------------------------------------
;;; Selection
;;; ---------------------------------------------------------------------------

(test rejects-a-priced-surface-that-is-not-the-current-positional-surface
  (let* ((session (conversation 2))
         (meter (stub-meter))
         (priced (token-meter-measure meter session)))
    (is (signalled-with
         "token-meter surface does not match the current session surface"
         (lambda ()
           (select-compactable-range
            session
            (make-token-measurement (subseq (token-measurement-nodes priced) 1)
                                    (token-measurement-total-tokens priced))
            1))))))

(test declines-when-rounding-a-cut-would-consume-the-only-tool-pair
  (let* ((session (one-tool-pair))
         (priced (token-meter-measure (stub-meter) session)))
    (is (null (select-compactable-range session priced 1)))))

(test starts-the-range-after-a-system-head
  (let* ((session (conversation 4 nil "SYSTEM HEAD"))
         (nodes (surface-nodes session))
         (head (first nodes))
         (first-user (second nodes)))
    (is (eq :system/message (event-type (session-at session head :decode nil))))
    (let ((range (select-compactable-range session (token-meter-measure (stub-meter) session) 180)))
      (is (eql first-user (getf range :start))))))

(test declines-when-only-the-system-head-precedes-the-retained-tail
  (let* ((session (conversation 1 nil "SYSTEM HEAD"))
         (priced (token-meter-measure (stub-meter) session))
         (nodes (token-measurement-nodes priced)))
    (is (= 3 (length nodes)))
    (is (null (select-compactable-range
               session priced
               (+ (token-measurement-node-tokens (aref nodes 1))
                  (token-measurement-node-tokens (aref nodes 2))))))))

;;; ---------------------------------------------------------------------------
;;; The transaction
;;; ---------------------------------------------------------------------------

(test lands-a-framed-replayable-checkpoint-with-exact-source-seqs-and-token-price
  (let* ((session (conversation 3))
         (before (surface-nodes session))
         (result (run-region session (first before) (fourth before)))
         (summary-event (last-event-of-type session :compaction/summary)))
    (is (deep-equal-json (coerce (subseq before 0 4) 'vector)
                         (compaction-result-shadowed-seqs result)))
    (is (plusp (compaction-result-shadowed-token-count result)))
    (is (deep-equal-json (coerce (subseq before 0 4) 'vector)
                         (getf (event-data summary-event) :shadowed-seqs)))
    (is (= (compaction-result-shadowed-token-count result)
           (getf (event-data summary-event) :shadowed-token-count)))
    (is (equal "summary-provider" (getf (event-data summary-event) :provider)))
    (is (equal "summary-model" (getf (event-data summary-event) :model)))
    (is (= 123 (getf (event-data summary-event) :max-tokens)))
    (is (null (getf (event-data summary-event) :llm-stream-call)))
    (let* ((head (aref (session-derive-messages session) 0))
           (content (message-content head)))
      (is (search +summary-open-tag+ (getf (aref content 0) :text)))
      (is (equal +summary-close-tag+ (getf (aref content (1- (length content))) :text))))
    (let ((replay (session-create "replay" :seed (session-events session 0 nil :decode nil))))
      (is (deep-equal-json (session-derive-messages session)
                           (session-derive-messages replay))))))

(test replays-the-system-head-and-latest-routed-tools
  (let* ((session (conversation 3 nil "CONVERSATION SYSTEM"))
         (tools (vector (list :name "do_thing" :description "d")))
         (captured nil))
    (append-header session)
    (session-append session :request/header
                    (list :header (list :config (list :provider +model+ :model +model+)
                                        :tools tools)
                          :reason :initial))
    (let ((nodes (surface-nodes session))
          (prefix (subseq (session-derive-messages session) 0 3)))
      (run-region session (second nodes) (third nodes)
                  :dependencies (list :meter (stub-meter)
                                      :summarize (lambda (input agent signal)
                                                   (declare (ignore agent signal))
                                                   (setf captured input)
                                                   (list :summary (vector (text-block "small checkpoint"))
                                                         :provider "p" :model "m"))
                                      :recover #'no-recovery))
      (is (deep-equal-json tools (getf captured :tools)))
      (is (deep-equal-json (coerce prefix 'vector) (getf captured :messages))))))

(test surfaces-the-session-rejection-of-a-range-that-covers-the-system-head
  (let* ((session (conversation 3 nil "PROTECTED SYSTEM"))
         (nodes (surface-nodes session)))
    (is (signalled-with "system prompt"
                        (lambda () (run-region session (first nodes) (fourth nodes)))))
    (is (deep-equal-json (coerce nodes 'vector)
                         (surface-manager-nodes (session-surface session))))
    (is (getf (event-data (last-event-of-type session :compaction/end)) :error))))

(test rejects-missing-and-reversed-and-unbalanced-boundaries
  (let* ((plain (conversation 2))
         (nodes (surface-nodes plain)))
    (is (signalled-with "start seq 9001 not found"
                        (lambda () (run-region plain 9001 (second nodes)))))
    (is (signalled-with "end seq 9002 not found"
                        (lambda () (run-region plain (first nodes) 9002))))
    (is (signalled-with "is after end"
                        (lambda () (run-region plain (third nodes) (second nodes))))))
  (let* ((tools (tool-conversation))
         (nodes (surface-nodes tools)))
    (is (signalled-with "not a balanced boundary"
                        (lambda () (run-region tools (third nodes) (fifth nodes)))))
    (is (signalled-with "not a balanced boundary"
                        (lambda () (run-region tools (first nodes) (second nodes)))))))

(test requires-an-open-turn-and-an-idle-compaction-bracket
  (let* ((closed (conversation 1))
         (nodes (surface-nodes closed)))
    (session-append closed :turn/end (list :turn 2 :reason (list :kind :completed)))
    (is (signalled-with "no open turn"
                        (lambda () (run-region closed (first nodes) (second nodes))))))

  (let* ((locked (conversation 1))
         (nodes (surface-nodes locked)))
    (session-append locked :compaction/start (list :compaction-id "locked" :turn 2))
    (let ((condition (signalled-condition
                      (lambda () (run-region locked (first nodes) (second nodes))))))
      (is (typep condition 'eikonal.harness.compaction.compaction:manual-compaction-error))
      (is (search "already in progress" (princ-to-string condition))))))

(test rejects-a-session-with-no-turn-boundary-at-all
  (let* ((session (session-create "turnless"))
         (node (event-seq (append-user session (vector (text-block "orphan"))))))
    (is (signalled-with "no open turn" (lambda () (run-region session node node))))))

(test records-summarizer-failures-without-mutating-the-surface
  (let* ((session (conversation 2))
         (before (surface-nodes session))
         (failure (make-condition 'simple-error :format-control "summary unavailable")))
    (is (signalled-with "summary unavailable"
                        (lambda ()
                          (run-region session (first before) (third before)
                                      :dependencies
                                      (list :meter (stub-meter)
                                            :summarize (lambda (input agent signal)
                                                         (declare (ignore input agent signal))
                                                         (error failure))
                                            :recover #'no-recovery)))))
    (is (deep-equal-json (coerce before 'vector)
                         (surface-manager-nodes (session-surface session))))
    (is (equal "summary unavailable"
               (getf (event-data (last-event-of-type session :compaction/end)) :error)))))

(test tolerates-concurrent-log-only-appends-while-the-selected-surface-is-stable
  (let* ((session (conversation 2))
         (nodes (surface-nodes session))
         (mutated nil))
    (let ((result
            (run-region session (first nodes) (third nodes)
                        :dependencies
                        (list :meter (stub-meter)
                              :summarize (lambda (input agent signal)
                                           (declare (ignore input agent signal))
                                           (unless mutated
                                             (setf mutated t)
                                             (append-header session))
                                           (list :summary (vector (text-block "small checkpoint"))
                                                 :provider "p" :model "m"))
                              :recover #'no-recovery))))
      (is (deep-equal-json (coerce (subseq nodes 0 3) 'vector)
                           (compaction-result-shadowed-seqs result))))
    (is (not (null (last-event-of-type session :compaction/summary))))))

(test rejects-concurrent-surface-appends-before-committing-the-replacement
  (let* ((session (conversation 2))
         (nodes (surface-nodes session))
         (mutated nil))
    (is (signalled-with
         "session surface changed"
         (lambda ()
           (run-region session (first nodes) (third nodes)
                       :dependencies
                       (list :meter (stub-meter)
                             :summarize (lambda (input agent signal)
                                          (declare (ignore input agent signal))
                                          (unless mutated
                                            (setf mutated t)
                                            (append-user session (vector (text-block "concurrent surface mutation"))
                                                         (list :kind :plugin :plugin "test")))
                                          (list :summary (vector (text-block "small checkpoint"))
                                                :provider "p" :model "m"))
                             :recover #'no-recovery)))))
    (is (null (last-event-of-type session :compaction/summary)))))

(test rejects-a-non-shrinking-framed-summary
  (let* ((session (conversation 2))
         (nodes (surface-nodes session)))
    (is (signalled-with
         "summary is not smaller"
         (lambda ()
           (run-region session (first nodes) (third nodes)
                       :dependencies
                       (region-dependencies
                        :summary (coerce (loop for index from 0 below 100
                                               collect (text-block (format nil "verbose ~d" index)))
                                         'vector))))))
    (is (null (last-event-of-type session :compaction/summary)))))

(test compacts-a-model-independent-region-without-a-conversation-model
  (let* ((session (session-create "model-less-region")))
    (session-append session :turn/start (list :turn 1))
    (append-user session (vector (text-block (make-string 500 :initial-element #\h))))
    (session-append session :step/start (list :turn 1 :step 1))
    (append-assistant session (vector (text-block (make-string 500 :initial-element #\a))))
    (session-append session :step/end (list :turn 1 :step 1))
    (let* ((nodes (surface-nodes session))
           (result (run-region session (first nodes) (second nodes)
                               :agent (stub-agent session nil))))
      (is (deep-equal-json (vector (first nodes) (second nodes))
                           (compaction-result-shadowed-seqs result))))))
