;;;; catalog.lisp --- the parent-owned direct-child catalog fold
;;;;
;;;; Port of `packages/subagent/subagent/tests/catalog.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A fact is a keyword-keyed payload and a row is a keyword-keyed plist
;;;;     `fact(…).data' is `(:version 0 :child-id … :child-created-at … :mode …)'
;;;;     and a served row is `(:id … :created-at … :mode … [:label …])', which is
;;;;     what the port's wire view builds.
;;;;   The clock is not read
;;;;     A synthetic event carries its own SEQUENCE NUMBER and TIME, so a case
;;;;     builds one directly rather than creating a session to append through;
;;;;     only the cases that need the drive mount a store.
;;;;   The state's boundary crossing is the port's own lossless copy
;;;;     `JSON.parse(JSON.stringify(state))' goes through camelCase wire keys, a
;;;;     spelling this port's JSON boundary does not promise: a plist read with GETF
;;;;     is keyword-keyed, and the reader interns keys as strings.  The same
;;;;     property — the state survives detachment and the declared schema accepts
;;;;     the detached value — is asserted with SNAPSHOT-JSON-VALUE.
;;;;   The wire-view schema is permissive
;;;;     The original validates the served rows with a discriminated union and a
;;;;     case shows a malformed row being refused.  The port states SCHEMA-ANY for
;;;;     the served rows (see projection.lisp), so that case has nothing to assert
;;;;     and is recorded here instead.
;;;;   A refused restore signals DESCRIPTOR-ERROR-free
;;;;     The catalog's own payload schema refuses an invalid fact, so the case
;;;;     asserts that a restore signals rather than naming the JS error class.

(in-package #:eikonal.harness.native.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Synthetic facts
;;; ---------------------------------------------------------------------------

(defun catalog-event (seq child-id child-created-at mode &optional label)
  "One synthetic `subagent/catalog' event, as a parent's log would carry it."
  (decode-event
   (list :type :subagent/catalog
         :seq seq
         :time 0
         :data (append (list :version +subagent-catalog-version+
                             :child-id child-id
                             :child-created-at child-created-at
                             :mode mode)
                       (when label (list :label label))))))

(defun catalog-init (&optional (inherited-event-count 0))
  "The catalog unit's initial state with an inherited prefix of INHERITED-EVENT-COUNT."
  (funcall (projection-definition-init subagent-catalog-projection-definition)
           (session-header (session-create "catalog-parent"))
           inherited-event-count))

(defun catalog-apply (state event)
  "Replay EVENT onto STATE through the catalog unit's transition."
  (funcall (projection-definition-apply subagent-catalog-projection-definition)
           state event))

(defun catalog-rows (state)
  "STATE's served rows."
  (funcall (projection-definition-wire-view subagent-catalog-projection-definition)
           state))

(defun catalog-fold (events)
  "Fold EVENTS from the unit's initial state and answer the served rows."
  (let ((state (catalog-init)))
    (dolist (event events)
      (setf state (catalog-apply state event)))
    (catalog-rows state)))

(defun catalog-ids (rows)
  "The `:ID' of every ROW, in order."
  (map 'list (lambda (row) (getf row :id)) rows))

;;; ---------------------------------------------------------------------------
;;; The mounted registry
;;; ---------------------------------------------------------------------------

(test publishes-detached-catalog-views-and-changes-only-for-new-own-facts
  (let* ((ctx (make-context))
         (store-plugin (eikonal.harness.test-support.session-testkit:mount-native-session ctx))
         (registry-plugin (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx))
         (registry (context-get ctx +session-projections-service-name+))
         (changes 0))
    (declare (ignore store-plugin registry-plugin))
    (session-projection-registry-register registry ctx
                                          subagent-catalog-projection-definition)
    (let ((parent (session-store-create (context-get ctx +sessions-service-name+)
                                        ctx "catalog-parent")))
      (session-projection-registry-on-changed
       registry ctx
       (lambda (session key value seq)
         (declare (ignore session key value seq))
         (incf changes)))
      (is (zerop (length (json-object-field
                          (getf (session-projection-registry-snapshot registry parent)
                                :values)
                          "subagentCatalog"))))
      (session-append parent :subagent/catalog
                      (list :version +subagent-catalog-version+
                            :child-id "first" :child-created-at 1 :mode :one-shot))
      (let* ((first (session-projection-registry-snapshot registry parent))
             (rows (json-object-field (getf first :values) "subagentCatalog")))
        (is (equalp (vector (list :id "first" :created-at 1 :mode :one-shot)) rows))
        (setf changes 0)
        (session-append parent :session/title
                        (list :title "Parent" :message-seqs (vector)
                              :source (list :kind :user)))
        (is (= 0 changes))
        (session-append parent :subagent/catalog
                        (list :version +subagent-catalog-version+
                              :child-id "second" :child-created-at 2 :mode :continuable
                              :label "Next"))
        (is (= 1 changes))
        ;; The earlier snapshot served a detached value.
        (is (= 1 (length (json-object-field (getf first :values) "subagentCatalog"))))
        (let* ((second (session-projection-registry-snapshot registry parent))
               (rows (json-object-field (getf second :values) "subagentCatalog")))
          (is (= 2 (length rows)))
          ;; Mutating a served view cannot reach the next one.
          (vector-pop rows)
          (is (= 2 (length (json-object-field
                            (getf (session-projection-registry-snapshot registry parent)
                                  :values)
                            "subagentCatalog")))))))))

;;; ---------------------------------------------------------------------------
;;; The pure fold
;;; ---------------------------------------------------------------------------

(test preserves-event-order-across-chunk-rollover-and-checkpoint-restoration
  (let ((first (make-array 0 :adjustable t :fill-pointer 0)))
    (dotimes (index +chunk-capacity+)
      (vector-push-extend (catalog-event index (format nil "child-~d" index)
                                         (- 130 index) :one-shot)
                          first))
    (let ((state (catalog-init)))
      (loop for event across first
            do (setf state (catalog-apply state event)))
      (let ((checkpoint (snapshot-json-value (catalog-rows state))))
        (loop for index from +chunk-capacity+ below 130
              do (setf state (catalog-apply
                              state
                              (catalog-event index (format nil "child-~d" index)
                                             (- 130 index) :one-shot))))
        ;; The first checkpoint is stable across a later rollover.
        (is (equalp checkpoint
                    (snapshot-json-value
                     (catalog-rows
                      (let ((prior (catalog-init)))
                        (loop for event across first
                              do (setf prior (catalog-apply prior event)))
                        prior)))))
        (is (= +chunk-capacity+ (length checkpoint)))
        ;; A detached copy of the rolled-over state replays to every fact.
        (multiple-value-bind (detached lossless) (snapshot-json-value state)
          (is (eq t lossless))
          (let ((restored (funcall (projection-definition-state-schema
                                    subagent-catalog-projection-definition)
                                   detached)))
            (is (equal (loop for index from 0 below 130
                             collect (format nil "child-~d" index))
                       (catalog-ids (catalog-rows restored))))))))))

(test validates-recursive-chunk-state-and-materializes-every-label-variant
  (let* ((events (list (catalog-event 0 "child-b" 1 :one-shot)
                       (catalog-event 1 "child-a" 1 :one-shot "once")
                       (catalog-event 2 "child-d" 3 :continuable "later")))
         (state (catalog-init)))
    (dolist (event events)
      (setf state (catalog-apply state event)))
    ;; The declared state schema accepts the detached state, which is what makes
    ;; a checkpoint row restorable.
    (multiple-value-bind (detached lossless) (snapshot-json-value state)
      (is (eq t lossless))
      (is (equalp detached
                  (funcall (projection-definition-state-schema
                            subagent-catalog-projection-definition)
                           detached))))
    (is (equalp (vector (list :id "child-b" :created-at 1 :mode :one-shot)
                        (list :id "child-a" :created-at 1 :mode :one-shot :label "once")
                        (list :id "child-d" :created-at 3 :mode :continuable :label "later"))
                (catalog-rows state)))))

(test ignores-unrelated-and-inherited-events-without-changing-state
  (let* ((initial (catalog-init 2))
         (unrelated (catalog-apply
                     initial
                     (decode-event
                      (list :type :turn/start :seq 2 :time 0
                            :data (list :turn 1)))))
         (inherited (catalog-apply unrelated (catalog-event 1 "inherited" 1 :one-shot))))
    (is (eq initial unrelated))
    (is (eq initial inherited))))

(test refuses-to-restore-a-catalog-containing-an-invalid-fact
  (dolist (data (list (list :version 9 :child-id "child" :child-created-at 0
                            :mode :one-shot)
                      (list :version +subagent-catalog-version+ :child-id "child"
                            :child-created-at 0 :mode :continuable)
                      (list :version +subagent-catalog-version+ :child-id "child"
                            :child-created-at -1 :mode :one-shot)))
    (let ((ctx (make-context)))
      (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
      (let ((registry (context-get ctx +session-projections-service-name+)))
        (session-projection-registry-register registry ctx
                                              subagent-catalog-projection-definition)
        (let ((events (vector (catalog-event 0 "valid-child" 0 :one-shot)
                              (list :type :subagent/catalog :seq 1 :time 0 :data data))))
          (is (eq t (signals-p
                     (lambda ()
                       (session-projection-registry-restore
                        registry +empty-object+ events 0
                        (session-header (session-create "catalog-parent")) 0))))))))))
