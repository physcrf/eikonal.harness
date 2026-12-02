;;;; surface.lisp --- the ordered projection: fold, manager, and the guards

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

;;; ---------------------------------------------------------------------------
;;; Raw events
;;; ---------------------------------------------------------------------------
;;; Most of these cases are about a log that is wrong in one specific way, so
;;; they build the events by hand rather than through SESSION-APPEND, which
;;; would refuse them first.

(defun user-event (seq text &key (surface-op :append) source-event-seqs plugin)
  "A user/message event at SEQ holding TEXT."
  (let ((event (list :type :user/message :seq seq :time seq
                     :data (user-text text :plugin plugin)
                     :surface-op surface-op)))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) (coerce source-event-seqs 'vector)))
    event))

(defun system-event (seq text &key (surface-op :append) source-event-seqs)
  "A system/message event at SEQ rendering TEXT."
  (let ((event (list :type :system/message :seq seq :time seq
                     :data (list :turn 1 :step 1
                                 :message (encode-message (create-system-message text "test-plugin")))
                     :surface-op surface-op)))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) (coerce source-event-seqs 'vector)))
    event))

(defun result-event (seq call-id text &key (surface-op :append) source-event-seqs)
  "A tool/result event at SEQ holding TEXT for CALL-ID."
  (let ((event (list :type :tool/result :seq seq :time seq
                     :data (list :turn 1 :step 1 :message (encode-message (tool-text call-id text)))
                     :surface-op surface-op)))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) (coerce source-event-seqs 'vector)))
    event))

(defun rewrite-of (event seq text)
  "A tool/result event at SEQ that rewrites EVENT's result content to TEXT.

Everything outside the result block is carried over, which is what the rewrite
rule permits."
  (let* ((data (copy-list (event-data event)))
         (message (copy-list (getf data :message))))
    (if (eq (getf message :role) :tool)
        ;; A native-v4 answer keeps its result blocks directly.
        (setf (getf message :content) (vector (text-block text)))
        (let ((block (copy-list (aref (getf message :content) 0))))
          (setf (getf block :content) (vector (text-block text)))
          (setf (getf message :content) (vector block))))
    (setf (getf data :message) message)
    (list :type :tool/result :seq seq :time seq :data data
          :surface-op (make-replace-surface-op 0 0)
          :source-event-seqs (vector 0))))

(defun fold-nodes (events &optional projections)
  "The surface nodes a complete fold of EVENTS answers."
  (surface-fold-nodes (fold-surface events projections)))

;;; ---------------------------------------------------------------------------
;;; Source-event references
;;; ---------------------------------------------------------------------------

(test accepts-absent-valid-and-complete-source-references
  ;; The replacement shadows both earlier nodes, so the surface is left holding
  ;; only it.
  (is (equalp (vector 2)
              (fold-nodes (vector (user-event 0 "a")
                                  (user-event 1 "b")
                                  (user-event 2 "summary" :plugin "test"
                                              :surface-op (make-replace-surface-op 0 1)
                                              :source-event-seqs '(0 1)))))))

(test rejects-source-references-on-a-non-surface-event
  (is (signalled-with "cannot carry sourceEventSeqs"
                      (lambda () (fold-surface
                                  (vector (list :type :turn/start :seq 0 :time 1
                                                :data (list :turn 1)
                                                :source-event-seqs (vector 0))))))))

(test rejects-obsolete-assistant-chunk-references
  (is (signalled-with "embeds its source stream"
                      (lambda () (fold-surface
                                  (vector (list :type :assistant/message :seq 0 :time 0
                                                :data (list :turn 1 :step 1 :stream (vector)
                                                            :message (empty-assistant))
                                                :surface-op :append
                                                :source-event-seqs (vector))))))))

(test rejects-malformed-source-event-references
  (dolist (case (list (list "must be an array" (vector (user-event 0 "a" :source-event-seqs "invalid")))
                      (list "must not be empty" (vector (user-event 0 "a" :source-event-seqs (vector))))
                      (list "must not contain duplicates"
                            (vector (user-event 0 "a") (user-event 1 "b" :source-event-seqs '(0 0))))
                      (list "densely contain"
                            (vector (user-event 0 "a" :source-event-seqs (list nil))))
                      (list "non-negative safe integers"
                            (vector (user-event 0 "a" :source-event-seqs (list "0"))))
                      (list "non-negative safe integers"
                            (vector (user-event 0 "a" :source-event-seqs (list 1/2))))
                      (list "non-negative safe integers"
                            (vector (user-event 0 "a" :source-event-seqs (list -1))))
                      (list "must reference earlier events"
                            (vector (user-event 0 "a" :source-event-seqs '(0))))
                      (list "seq 2 is not contiguous; expected 1"
                            (vector (user-event 0 "a") (user-event 2 "b" :source-event-seqs '(1))))
                      (list "missing 1"
                            (vector (user-event 0 "a")
                                    (user-event 1 "b")
                                    (user-event 2 "c" :surface-op (make-replace-surface-op 0 1)
                                                :source-event-seqs '(0))))))
    (destructuring-bind (fragment events) case
      (is (signalled-with fragment (lambda () (fold-surface events)))))))

;;; ---------------------------------------------------------------------------
;;; Tool-result rewrites
;;; ---------------------------------------------------------------------------

(test accepts-a-rewrite-that-changes-only-the-result-content
  (let* ((original (result-event 0 "call" "before"))
         (nodes (fold-nodes (vector original (rewrite-of original 1 "after")))))
    (is (equalp (vector 1) nodes))))

(test rejects-a-rewrite-spanning-more-than-one-node
  (is (signalled-with "must rewrite exactly one current node"
                      (lambda () (fold-surface
                                  (vector (user-event 0 "a")
                                          (user-event 1 "b")
                                          (result-event 2 "call" "text"
                                                        :surface-op (make-replace-surface-op 0 1)
                                                        :source-event-seqs '(0 1))))))))

(test rejects-a-rewrite-targeting-a-non-result-node
  (is (signalled-with "must target a current tool/result"
                      (lambda () (fold-surface
                                  (vector (user-event 0 "a")
                                          (result-event 1 "call" "text"
                                                        :surface-op (make-replace-surface-op 0 0)
                                                        :source-event-seqs '(0))))))))

(test rejects-a-rewrite-that-changes-anything-but-content
  ;; A different result for the same call is still a different message: the
  ;; identity, the step, and the failure identity are not the rewrite's to move.
  (is (signalled-with "may change only content"
                      (lambda () (fold-surface
                                  (vector (result-event 0 "call" "before")
                                          (result-event 1 "call" "after"
                                                        :surface-op (make-replace-surface-op 0 0)
                                                        :source-event-seqs '(0))))))))

(test rejects-a-rewrite-that-moves-the-call-identity
  (let* ((original (result-event 0 "call" "before"))
         (replacement (rewrite-of original 1 "after"))
         (message (getf (event-data replacement) :message)))
    (if (eq (getf message :role) :tool)
        (setf (getf message :tool-call-id) "changed")
        (setf (getf (aref (getf message :content) 0) :tool-call-id) "changed"))
    (is (signalled-with "may change only content"
                        (lambda () (fold-surface (vector original replacement)))))))

(test rejects-a-rewrite-that-moves-the-failure-flag
  (let* ((original (result-event 0 "call" "before"))
         (replacement (rewrite-of original 1 "after"))
         (message (getf (event-data replacement) :message)))
    (if (eq (getf message :role) :tool)
        ;; The member is absent, so the flagged message is a new list.
        (let ((data (copy-list (event-data replacement))))
          (setf (getf data :message) (append message (list :is-error t)))
          (setf (getf replacement :data) data))
        (setf (getf (aref (getf message :content) 0) :is-error) t))
    (is (signalled-with "may change only content"
                        (lambda () (fold-surface (vector original replacement)))))))

(test compares-array-valued-rest-fields-structurally
  ;; The metadata a tool attaches is opaque, but a rewrite must not drift it:
  ;; structurally equal values pass and any difference in shape or content fails.
  (let ((tags (lambda () (list :tags (vector "a" (list :n 1))))))
    (labels ((with-meta (event meta)
               ;; The event's own data has to carry the metadata, so the event
               ;; plist is rebuilt around a copy of it.
               (let ((event-copy (copy-list event))
                     (data-copy (copy-list (event-data event))))
                 (setf (getf data-copy :meta) meta)
                 (setf (getf event-copy :data) data-copy)
                 event-copy))
             (meta-result (seq before after)
               (let ((original (with-meta (result-event seq "c-meta" "before") before)))
                 (vector original
                         (with-meta (rewrite-of original (1+ seq) "after") after)))))
      (is (equalp (vector 1) (fold-nodes (meta-result 0 (funcall tags) (funcall tags)))))
      (dolist (pair (list (list (list :tags (vector "a")) (list :tags (vector "b")))
                          (list (list :tags (vector "a")) (list :tags "a"))
                          (list (list :left 1) (list :right 1))
                          (list (list :one 1) (list :one 1 :two 2))))
        (destructuring-bind (before after) pair
          (is (signalled-with "may change only content"
                              (lambda () (fold-surface (meta-result 0 before after))))))))))

;;; ---------------------------------------------------------------------------
;;; The incremental manager
;;; ---------------------------------------------------------------------------

(test folds-a-contiguous-window-with-absolute-sequences
  (let* ((base 400000)
         (events (vector (user-event base "a")
                         (user-event (1+ base) "b")
                         (user-event (+ base 2) "c"
                                     :surface-op (make-replace-surface-op base base)
                                     :source-event-seqs (list base))))
         (surface (make-surface-manager events base)))
    (is (equalp (vector (+ base 2) (1+ base)) (surface-manager-nodes surface)))
    (is (eql 1 (surface-manager-replace-generation surface)))))

(test validates-a-rewrite-against-a-nonzero-window-offset
  (let* ((base 400000)
         (original (result-event base "call" "before"))
         ;; REWRITE-OF names window-relative positions, so the replacement's
         ;; operation and source citation are restated absolutely.
         (replacement (rewrite-of original (1+ base) "after")))
    (setf (getf replacement :surface-op) (make-replace-surface-op base base))
    (setf (getf replacement :source-event-seqs) (vector base))
    (is (equalp (vector (1+ base))
                (surface-manager-nodes (make-surface-manager (vector original replacement)
                                                             base))))))

(test rejects-a-replacement-that-crosses-the-window-head
  (let* ((base 400000)
         (events (vector (user-event base "a")
                         (user-event (1+ base) "b"
                                     :surface-op (make-replace-surface-op (1- base) base)
                                     :source-event-seqs (list (1- base) base)))))
    (is (signalled-with "not found in surface"
                        (lambda () (surface-manager-nodes (make-surface-manager events base)))))))

(test shares-ordered-entries-and-replacement-ranges-with-the-complete-fold
  (let ((session (session-create "shared-fold")))
    (append-user session "a")
    (append-user session "b")
    (session-append session :user/message (user-text "summary" :plugin "test")
                    :surface-op (make-replace-surface-op 0 0)
                    :source-event-seqs (vector 0))
    (session-append session :user/message (user-text "summary 2" :plugin "test")
                    :surface-op (make-replace-surface-op 2 1)
                    :source-event-seqs (vector 2 1))
    (let* ((folded (fold-surface (session-events session 0 nil :decode nil)))
           (nodes (surface-fold-nodes folded))
           (replacements (surface-fold-replacements folded)))
      (is (equalp nodes (surface-manager-nodes (session-surface session))))
      (is (equal (list (list :seq 2 :start 0 :end 0 :shadowed-seqs '(0))
                       (list :seq 3 :start 2 :end 1 :shadowed-seqs '(2 1)))
                 replacements))
      ;; A fold result is detached: mutating it does not reach the session.
      (setf (aref nodes 0) 99)
      (push 99 (getf (first replacements) :shadowed-seqs))
      (is (equalp (vector 3) (surface-manager-nodes (session-surface session))))
      (is (equalp (vector 3) (fold-nodes (session-events session 0 nil :decode nil))))
      (is (equal '(0) (getf (first (surface-fold-replacements
                                    (fold-surface (session-events session 0 nil :decode nil))))
                            :shadowed-seqs))))))

(test keeps-no-replacement-history-in-the-incremental-state
  (let ((session (session-create "incremental-state")))
    (append-user session "a")
    (session-append session :user/message (user-text "b" :plugin "test")
                    :surface-op (make-replace-surface-op 0 0)
                    :source-event-seqs (vector 0))
    (is (equalp (vector 1) (surface-manager-nodes (session-surface session))))
    ;; The manager answers the current nodes and the two generation counters and
    ;; nothing else; the replacement record exists only in a complete fold.
    (is (equal (list (list :seq 1 :start 0 :end 0 :shadowed-seqs '(0)))
               (surface-fold-replacements (fold-surface (session-events session 0 nil :decode nil)))))))

(test reports-the-same-invalid-replacement-as-the-complete-fold
  (let ((events (vector (user-event 0 "a")
                        (list :type :turn/start :seq 1 :time 1 :data (list :turn 1))
                        (user-event 2 "b" :surface-op (make-replace-surface-op 1 0)
                                    :source-event-seqs '(0)))))
    (is (signalled-with "start seq 1 not found" (lambda () (fold-surface events))))
    (is (signalled-with "start seq 1 not found"
                        (lambda () (session-create "shared-fold-invalid" :seed events))))))

(test leaves-incremental-state-unchanged-when-a-candidate-fails
  (let* ((session (session-create "atomic-validation"))
         (surface (session-surface session)))
    (append-user session "a")
    (let ((nodes (surface-manager-nodes surface)))
      (is (equalp (vector 0) nodes))
      (is (eql 0 (surface-manager-replace-generation surface)))
      (is (signalled-with
           "missing 0"
           (lambda () (session-append session :assistant/message
                                      (list :turn 1 :step 1 :stream (vector)
                                            :message (assistant-text "invalid"))
                                      :surface-op (make-replace-surface-op 0 0)))))
      (is (eql 1 (session-next-seq session)))
      (is (eq surface (session-surface session)))
      (is (equalp (vector 0) (surface-manager-nodes surface)))
      (is (eql 0 (surface-manager-replace-generation surface)))
      (append-user session "b")
      (is (equalp (vector 0 1) (surface-manager-nodes surface)))
      (is (eql 0 (surface-manager-replace-generation surface))))))

;;; ---------------------------------------------------------------------------
;;; Event-local guards
;;; ---------------------------------------------------------------------------

(test rejects-a-surface-eligible-event-without-its-marker
  (is (signalled-with "requires a surfaceOp marker"
                      (lambda () (fold-surface
                                  (vector (list :type :user/message :seq 0 :time 1
                                                :data (user-text "hidden"))))))))

(test rejects-surface-metadata-on-a-non-surface-event
  (is (signalled-with "cannot carry surfaceOp"
                      (lambda () (fold-surface
                                  (vector (list :type :turn/start :seq 0 :time 1
                                                :data (list :turn 1)
                                                :surface-op :append)))))))

(test rejects-a-noncanonical-replace-operation
  (dolist (op (list (list :op :replace :start 0 :end 0)
                    (list :op :replace :start 0 :end-seq 0)
                    (list :op :replace :start-seq 0 :end 0)
                    (list :op :replace :start-seq 0 :end-seq 0 :start 0)
                    (list :op :replace :start-seq 0 :end-seq 0 :end 0)
                    (list :op :replace :start-seq 0 :end-seq 0 :extra t)
                    (list :op :replace :start-seq -1 :end-seq 0)))
    (is (signalled-with "invalid replace surfaceOp"
                        (lambda () (fold-surface
                                    (vector (user-event 0 "a" :surface-op op)))))))
  (is (signalled-with "invalid surfaceOp"
                      (lambda () (fold-surface (vector (user-event 0 "a"
                                                                   :surface-op :invalid)))))))

;;; ---------------------------------------------------------------------------
;;; Type guards
;;; ---------------------------------------------------------------------------

(test surface-eligibility-covers-the-four-message-types
  (is (surface-eligible-type-p :user/message))
  (is (surface-eligible-type-p :system/message))
  (is (surface-eligible-type-p :assistant/message))
  (is (surface-eligible-type-p :tool/result))
  (is (not (surface-eligible-type-p :turn/start)))
  (is (not (surface-eligible-type-p :assistant/attempt))))

(test surface-event-guards-split-by-origin
  (let* ((session (session-create "guards"))
         (appended (append-user session "hello")))
    (is (is-surface-event appended))
    (is (is-append-surface-event appended))
    (is (not (is-replacement-surface-event appended)))
    (let ((replacement (session-append session :user/message
                                       (user-text "summary" :plugin "test")
                                       :surface-op (make-replace-surface-op 0 0)
                                       :source-event-seqs (vector 0))))
      (is (is-replacement-surface-event replacement))
      (is (not (is-append-surface-event replacement))))
    ;; A log-only event and a markerless one have no origin at all.
    (let ((boundary (session-append session :turn/start (list :turn 1)))
          (markerless (list :type :user/message :seq 9 :time 0 :data (user-text "hi"))))
      (dolist (event (list boundary markerless))
        (is (not (is-surface-event event)))
        (is (not (is-append-surface-event event)))
        (is (not (is-replacement-surface-event event)))))))

;;; ---------------------------------------------------------------------------
;;; Derivation through the surface
;;; ---------------------------------------------------------------------------

(defun surface-session ()
  "A minimal session with a closed turn and one user and assistant message."
  (let ((session (session-create "ss")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "hello")
    (append-assistant session "hi")
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    session))

(test folds-an-ordered-node-list-from-append-markers
  (let ((session (surface-session)))
    ;; Only the two messages carry a marker; the boundaries do not.
    (is (equalp (vector 1 2) (surface-manager-nodes (session-surface session))))
    (let ((messages (session-derive-messages session)))
      (is (eql 2 (length messages)))
      (is (eq :user (message-role (aref messages 0))))
      (is (equalp (vector (text-block "hello")) (message-content (aref messages 0))))
      (is (eq :assistant (message-role (aref messages 1))))
      (is (equalp (vector (text-block "hi")) (message-content (aref messages 1)))))))

(test an-empty-surface-yields-no-messages
  (let ((session (session-create "empty")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :step/start (list :turn 1 :step 1))
    (session-append session :step/end (list :turn 1 :step 1))
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (is (zerop (length (surface-manager-nodes (session-surface session)))))
    (is (equalp (vector) (session-derive-messages session)))))

(test picks-up-new-events-incrementally
  (let ((session (surface-session)))
    (is (eql 2 (length (surface-manager-nodes (session-surface session)))))
    (session-append session :tool/result
                    (list :turn 1 :step 1 :message (encode-message (tool-text "c1" "ok")))
                    :surface-op :append)
    (is (equalp (vector 1 2 4) (surface-manager-nodes (session-surface session))))))

(test replays-a-seeded-log-identically
  (let* ((original (surface-session)))
    (session-append original :tool/result
                    (list :turn 1 :step 1 :message (encode-message (tool-text "c1" "ok")))
                    :surface-op :append)
    (let ((replayed (session-create "replay" :seed (session-events original 0 nil :decode nil))))
      (is (equalp (vector 1 2 4) (surface-manager-nodes (session-surface replayed))))
      (is (equalp (session-derive-messages original)
                  (session-derive-messages replayed))))))

(test a-replacement-splices-out-the-shadowed-nodes
  (let ((session (surface-session)))
    (session-append session :user/message (user-text "summary" :plugin "compact")
                    :surface-op (make-replace-surface-op 1 2)
                    :source-event-seqs (vector 1 2))
    (is (equalp (vector 4) (surface-manager-nodes (session-surface session))))
    (let ((messages (session-derive-messages session)))
      (is (eql 1 (length messages)))
      (is (equalp (vector (text-block "summary")) (message-content (aref messages 0)))))))

(test a-replacement-keeps-the-surrounding-order
  (let ((session (session-create "mid-replace")))
    (append-user session "a")
    (append-user session "b")
    (append-user session "c")
    (session-append session :user/message (user-text "x" :plugin "test")
                    :surface-op (make-replace-surface-op 1 1)
                    :source-event-seqs (vector 1))
    (is (equalp (vector 0 3 2) (surface-manager-nodes (session-surface session))))))

(test a-range-replacement-keeps-the-nodes-outside-it
  (let ((session (session-create "range")))
    (append-user session "a")
    (append-user session "b")
    (append-user session "c")
    (session-append session :user/message (user-text "summary" :plugin "test")
                    :surface-op (make-replace-surface-op 0 1)
                    :source-event-seqs (vector 0 1))
    (is (equalp (vector 3 2) (surface-manager-nodes (session-surface session))))))

(test rejects-replacements-whose-ends-are-not-on-the-surface
  (let ((session (session-create "bad-replace")))
    (append-user session "a")
    (session-append session :turn/start (list :turn 1))
    (is (signalled-with "start seq 1 not found"
                        (lambda () (session-append session :user/message
                                                   (user-text "y" :plugin "test")
                                                   :surface-op (make-replace-surface-op 1 0)
                                                   :source-event-seqs (vector 0)))))
    (is (signalled-with "end seq 1 not found"
                        (lambda () (session-append session :user/message
                                                   (user-text "y" :plugin "test")
                                                   :surface-op (make-replace-surface-op 0 1)
                                                   :source-event-seqs (vector 0)))))))

(test rejects-a-replacement-whose-start-is-after-its-end
  (let ((session (session-create "reversed")))
    (append-user session "a")
    (append-user session "b")
    (is (signalled-with "is after end seq 0"
                        (lambda () (session-append session :user/message
                                                   (user-text "y" :plugin "test")
                                                   :surface-op (make-replace-surface-op 1 0)
                                                   :source-event-seqs (vector 1 0)))))))

(test snapshots-the-surface-metadata-a-caller-passes
  (let ((session (session-create "immutable-op")))
    (append-user session "a")
    (let ((op (make-replace-surface-op 0 0))
          (sources (vector 0)))
      (session-append session :user/message (user-text "s" :plugin "test")
                      :surface-op op :source-event-seqs sources)
      ;; Mutate the caller's objects after the append.
      (setf (getf op :start-seq) 99)
      (setf (aref sources 0) 99)
      (let ((logged (session-at session 1 :decode nil)))
        (is (equal (make-replace-surface-op 0 0) (event-surface-op logged)))
        (is (equalp (vector 0) (event-source-event-seqs logged)))))))

(test derive-messages-skips-a-node-that-derives-to-nothing
  ;; An empty-content assistant message is surface-eligible — it can host a
  ;; max-tokens step's usage — but produces no wire message.
  (let ((session (session-create "nomessage")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :step/start (list :turn 1 :step 1))
    (session-append session :assistant/message
                    (list :turn 1 :step 1 :stream (vector) :message (empty-assistant))
                    :surface-op :append)
    (is (equalp (vector 2) (surface-manager-nodes (session-surface session))))
    (is (equalp (vector) (session-derive-messages session)))))

(test counts-replacements-in-the-generation-counter
  (let ((session (session-create "gen")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "one")
    (append-user session "two")
    ;; Read the counter FIRST, before the nodes, so the read itself folds.
    (is (eql 0 (surface-manager-replace-generation (session-surface session))))
    (session-append session :user/message (user-text "summary" :plugin "compact")
                    :surface-op (make-replace-surface-op 1 2)
                    :source-event-seqs (vector 1 2))
    (is (eql 1 (surface-manager-replace-generation (session-surface session))))))

;;; ---------------------------------------------------------------------------
;;; The system prompt at node 0
;;; ---------------------------------------------------------------------------

(test protects-the-system-prompt-at-node-zero
  (is (equalp (vector 2 1)
              (fold-nodes (vector (system-event 0 "v1")
                                  (user-event 1 "u1")
                                  (system-event 2 "v2"
                                                :surface-op (make-replace-surface-op 0 0)
                                                :source-event-seqs '(0))))))
  (dolist (event (list (user-event 2 "u2" :surface-op (make-replace-surface-op 0 1)
                                   :source-event-seqs '(0 1))
                       (system-event 2 "v2" :surface-op (make-replace-surface-op 0 1)
                                     :source-event-seqs '(0 1))))
    (is (signalled-with "node 0 holds the system prompt"
                        (lambda () (fold-nodes (vector (system-event 0 "v1")
                                                       (user-event 1 "u1")
                                                       event)))))))

(test leaves-later-system-nodes-and-a-non-system-head-unprotected
  (is (equalp (vector 0 4)
              (fold-nodes (vector (system-event 0 "v1")
                                  (user-event 1 "u1")
                                  (system-event 2 "v2")
                                  (user-event 3 "u3")
                                  (user-event 4 "u4"
                                              :surface-op (make-replace-surface-op 1 3)
                                              :source-event-seqs '(1 2 3))))))
  (is (equalp (vector 2)
              (fold-nodes (vector (user-event 0 "a")
                                  (user-event 1 "b")
                                  (user-event 2 "c"
                                              :surface-op (make-replace-surface-op 0 1)
                                              :source-event-seqs '(0 1)))))))

(test projects-a-system-node-and-an-empty-one-as-no-message
  (let ((session (session-create "sys")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :system/message
                    (list :turn 1 :step 1 :message (encode-message (create-system-message "be brief" "p")))
                    :surface-op :append)
    (append-user session "hi")
    (is (equal '(:system :user) (map 'list #'message-role (session-derive-messages session))))
    (is (equalp (vector (text-block "be brief"))
                (message-content (aref (session-derive-messages session) 0))))
    ;; An empty rendering clears the system node's text without removing its
    ;; surface position.
    (session-append session :system/message
                    (list :turn 1 :step 1 :message (encode-message (create-system-message "" "p")))
                    :surface-op (make-replace-surface-op 1 1)
                    :source-event-seqs (vector 1))
    (is (equal '(:user) (map 'list #'message-role (session-derive-messages session))))
    (is (eql 2 (length (surface-manager-nodes (session-surface session)))))))

(test rejects-a-seeded-system-message-with-the-wrong-role-or-source
  (let ((good (system-event 0 "v1")))
    (let* ((bad (copy-tree good))
           (message (getf (event-data bad) :message)))
      (setf (getf message :role) :user)
      (is (signalled-with "role \"system\""
                          (lambda () (session-create "bad-role" :seed (vector bad))))))
    (let* ((bad (copy-tree good))
           (message (getf (event-data bad) :message)))
      (setf (getf message :source) (list :kind :user))
      (is (signalled-with "plugin source"
                          (lambda () (session-create "bad-source" :seed (vector bad))))))))

;;; ---------------------------------------------------------------------------
;;; A result whose message carries no block
;;; ---------------------------------------------------------------------------

(defun bare-result-event (seq &key (surface-op :append) sources)
  "A tool/result at SEQ whose message carries an EMPTY content vector.

The durable schema permits it: what constrains a `tool/result' payload is the
failure-metadata rule, not a minimum block count, so a live producer can write one
and a replacement of one is a case the rewrite check has to compare."
  (let ((event (list :type :tool/result :seq seq :time seq
                     :data (list :turn 1 :step 1
                                 :message (list :id "bare-result" :role :user
                                                :source (list :kind :tool :call-id "c1")
                                                :content (vector)))
                     :surface-op surface-op)))
    (when sources
      (setf (getf event :source-event-seqs) (coerce sources 'vector)))
    event))

(test compares-a-result-whose-message-carries-no-block
  ;; Reading the first block with an unguarded index signalled a raw array error
  ;; here; the original's `content[0]' answers undefined and the comparison goes
  ;; ahead, so an identical rewrite is ACCEPTED and only a divergent one is
  ;; refused.
  (let ((session (session-create "bare-result")))
    (session-append session :tool/result
                    (list :turn 1 :step 1
                          :message (list :id "bare-result" :role :user
                                         :source (list :kind :tool :call-id "c1")
                                         :content (vector)))
                    :surface-op :append)
    (is (eql 1 (session-next-seq session))))
  (is (equalp (vector 1)
              (fold-nodes (vector (bare-result-event 0)
                                  (bare-result-event 1
                                                     :surface-op (make-replace-surface-op 0 0)
                                                     :sources '(0))))))
  (let* ((changed (bare-result-event 1 :surface-op (make-replace-surface-op 0 0)
                                       :sources '(0)))
         (message (getf (event-data changed) :message)))
    (setf (getf message :id) "another-result")
    (is (signalled-with "may change only content"
                        (lambda () (fold-surface (vector (bare-result-event 0) changed)))))))

;;; ---------------------------------------------------------------------------
;;; A marker stated as null
;;; ---------------------------------------------------------------------------

(test refuses-a-marker-stated-as-null-on-a-log-only-event
  ;; A marker is read by key presence, so stating one as null is carrying
  ;; metadata — not omitting it — and a log-only event may carry none.  Reading
  ;; the value would fold both of these happily.
  (is (signalled-with "not surface-eligible and cannot carry surfaceOp"
                      (lambda () (fold-surface
                                  (vector (list :type :turn/start :seq 0 :time 1
                                                :data (list :turn 1) :surface-op nil))))))
  (is (signalled-with "not surface-eligible and cannot carry sourceEventSeqs"
                      (lambda () (fold-surface
                                  (vector (list :type :turn/start :seq 0 :time 1
                                                :data (list :turn 1)
                                                :source-event-seqs nil)))))))

(test refuses-a-surface-event-that-states-no-usable-marker
  ;; A surface-eligible event that states a null marker has stated one and it is
  ;; not usable, which the original reports as an invalid operation rather than as
  ;; a missing marker.
  (is (signalled-with
       "carries an invalid surfaceOp"
       (lambda () (fold-surface (vector (user-event 0 "a" :surface-op nil)))))))

(test refuses-a-citation-stated-as-null
  (let ((event (user-event 0 "a")))
    (setf (getf event :source-event-seqs) nil)
    (is (signalled-with "must be an array when present"
                        (lambda () (fold-surface (vector event))))))
  (let ((event (list :type :assistant/message :seq 0 :time 0
                     :data (list :turn 1 :step 1 :stream (vector)
                                 :message (empty-assistant))
                     :surface-op :append)))
    (setf (getf event :source-event-seqs) nil)
    (is (signalled-with "embeds its source stream"
                        (lambda () (fold-surface (vector event)))))))
