;;;; registry.lisp --- the drive, the reads, and the checkpoints
;;;;
;;;; Port of tests/registry.spec.ts.  The original is one `describe' block of
;;;; twenty-eight cases; the same cases are one FiveAM suite, in the same order.

(in-package #:eikonal.harness.session.session-projection/tests)

(in-suite session-projection-suite)

;;; ---------------------------------------------------------------------------
;;; Initialization
;;; ---------------------------------------------------------------------------

(test supplies-the-exact-inherited-cut-to-live-restored-and-hydrated-initialization
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (cut-unit))
    (let* ((inherited (vector (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
                              (list :type :turn/end :seq 1 :time 2 :data (closed-turn 1))))
           (session (create-session ctx "projection-cut"
                                    (list :seed inherited
                                          :inherited-event-count 2
                                          :meta (list :is-seeded t)))))
      (is (eql 2 (session-projection-registry-state-of registry session "test/cut")))
      (let ((restored (session-projection-registry-restore
                       registry +empty-object+ inherited 0
                       (session-header session)
                       (session-inherited-event-count session))))
        (is (eql 2 (getf (field (getf restored :checkpoint) "test/cut") :val))))
      (let* ((header (copy-list (session-header session)))
             (prepared (progn (setf (getf header :id) "projection-cut-prepared")
                              (session-create "projection-cut-prepared"
                                              :seed inherited
                                              :header header
                                              :inherited-event-count 2))))
        (is (eql 1 (getf (session-projection-registry-hydrate
                          registry prepared +empty-object+ inherited 0)
                         :as-of-seq)))
        (is (eql 2 (session-projection-registry-state-of registry prepared "test/cut")))))))

;;; ---------------------------------------------------------------------------
;;; The drive
;;; ---------------------------------------------------------------------------

(test drives-a-registered-unit-over-committed-events-and-snapshots-the-current-value
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (mark session "a")
    (mark session "a" "b")
    (let ((snapshot (session-projection-registry-snapshot registry session)))
      (is (same (list :marks (vector "a" "b"))
                (field (getf snapshot :values) "test/marks")))
      (is (eql (1- (session-next-seq session)) (getf snapshot :as-of-seq))))))

(test builds-the-cell-lazily-from-the-full-log-for-a-unit-registered-after-events-flowed
  (multiple-value-bind (ctx registry session) (harness)
    (mark session "pre-registration")
    (session-projection-registry-register registry ctx (marks-unit))
    (is (same (list :marks (vector "pre-registration"))
              (field (getf (session-projection-registry-snapshot registry session) :values)
                     "test/marks")))
    ;; The lazily-built cell then continues on the live drive path.
    (mark session "after")
    (is (same (list :marks (vector "after"))
              (field (getf (session-projection-registry-snapshot registry session) :values)
                     "test/marks")))))

(test serves-init-derived-state-and-as-of-seq-minus-one-for-an-empty-log
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (let ((snapshot (session-projection-registry-snapshot registry session)))
      (is (eql -1 (getf snapshot :as-of-seq)))
      (is (same (list :marks (vector)) (field (getf snapshot :values) "test/marks"))))))

(test notifies-on-changed-with-the-validated-view-and-the-causing-seq-and-skips-same-reference-applies
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (let ((seen '()))
      (session-projection-registry-on-changed
       registry ctx
       (lambda (changed key value seq)
         (push (list key value seq (session-id changed)) seen)))
      (let ((event (mark session "a")))
        ;; A non-matching event makes apply answer the same reference, so there is
        ;; no notification.
        (session-append session :turn/start (list :turn 1))
        (is (same (list (list "test/marks" (list :marks (vector "a")) (event-seq event)
                              (session-id session)))
                  (nreverse seen)))))))

(test does-not-compute-a-view-while-no-change-listener-exists
  (multiple-value-bind (ctx registry session) (harness)
    (multiple-value-bind (view calls) (counting-view)
      (session-projection-registry-register registry ctx (stable-view-unit view))
      (session-append session :turn/start (list :turn 1))
      (session-append session :turn/start (list :turn 2))
      (is (eql 2 (getf (session-projection-registry-state-of
                        registry session "test/stable-view")
                       :revision)))
      (is (eql 0 (car calls))))))

(test publishes-the-first-observed-view-and-suppresses-later-same-reference-views
  (multiple-value-bind (ctx registry session) (harness)
    (multiple-value-bind (view calls) (counting-view)
      (session-projection-registry-register registry ctx (stable-view-unit view))
      (let ((seen '()))
        (session-projection-registry-on-changed
         registry ctx
         (lambda (changed key value seq)
           (declare (ignore changed seq))
           (when (equal key "test/stable-view") (push value seen))))
        (session-append session :turn/start (list :turn 1))
        (session-append session :turn/start (list :turn 2))
        (is (same (list (list :marks (vector))) (nreverse seen)))
        (is (eql 2 (car calls)))
        (mark session "changed")
        (is (same (list (list :marks (vector)) (list :marks (vector "changed")))
                  (nreverse seen)))
        (is (eql 3 (car calls)))))))

(test publishes-the-first-view-after-an-unobserved-state-change
  (multiple-value-bind (ctx registry session) (harness)
    (multiple-value-bind (view calls) (counting-view)
      (session-projection-registry-register registry ctx (stable-view-unit view))
      (let ((first '()))
        (let ((stop (session-projection-registry-on-changed
                     registry ctx
                     (lambda (changed key value seq)
                       (declare (ignore changed seq))
                       (when (equal key "test/stable-view") (push value first))))))
          (session-append session :turn/start (list :turn 1))
          (funcall stop)
          (session-append session :turn/start (list :turn 2))
          (is (eql 1 (car calls)))
          (let ((resumed '()))
            (session-projection-registry-on-changed
             registry ctx
             (lambda (changed key value seq)
               (declare (ignore changed seq))
               (when (equal key "test/stable-view") (push value resumed))))
            (session-append session :turn/start (list :turn 3))
            (is (same (list (list :marks (vector))) (nreverse first)))
            (is (same (list (list :marks (vector))) (nreverse resumed)))
            (is (eql 2 (car calls)))))))))

(test matches-every-four-state-identity-sequence-across-listener-gaps-and-raw-view-identities
  ;; The exhaustive case: every four-event state sequence against every identity
  ;; sequence of raw view references, every baseline, and every pattern of listener
  ;; presence.  It is what pins the two-slot view buffer: the published set must be
  ;; exactly the state changes whose raw view reference moved since the last
  ;; observed one.
  (multiple-value-bind (ctx registry) (mount)
    (let* ((initial-state (list :marks (vector "initial")))
           (state-by-event (make-hash-table :test #'equal))
           (view-by-state (make-hash-table :test #'eq))
           (computed (list '()))
           (checked 0)
           (mismatch-count 0)
           (failures '()))
      (session-projection-registry-register
       registry ctx
       (make-projection-definition
        :key "test/marks"
        :state-schema (marks-state-schema)
        :init (lambda (header inherited)
                (declare (ignore header inherited))
                initial-state)
        :apply (lambda (state event)
                 (if (eq (event-type event) :test/mark)
                     (let ((token (aref (getf (event-data event) :marks) 0)))
                       (multiple-value-bind (next present) (gethash token state-by-event)
                         (if (and token present) next state)))
                     state))
        :wire-view-schema (marks-view-schema)
        :wire-view (lambda (state)
                     (let ((value (gethash state view-by-state)))
                       (unless value (error "test state lacks a raw view"))
                       (setf (car computed) (append (car computed) (list value)))
                       value))
        :state-version 1))
      (dolist (state-sequence +state-sequences+)
        (let* ((state-sequence (coerce state-sequence 'vector))
               (state-count (1+ (reduce #'max state-sequence))))
          (dolist (view-sequence (identity-sequences state-count))
            (let ((view-sequence (coerce view-sequence 'vector)))
              (dolist (baseline-known '(nil t))
                (loop for listener-mask from 0 below 8
                      do (let* ((scenario (format nil "~d" checked))
                                (states (loop for index from 0 below state-count
                                              collect (list :marks
                                                            (vector (format nil "state-~a-~d"
                                                                            scenario index)))))
                                (views (loop for index from 0 below (1+ (reduce #'max view-sequence))
                                             collect (list :marks (vector))))
                                (session (create-session ctx))
                                (notifications (list '()))
                                (stop nil))
                           (incf checked)
                           (loop for index from 0 below state-count
                                 do (setf (gethash (nth index states) view-by-state)
                                          (nth (aref view-sequence index) views)))
                           (loop for index from 0 below (length state-sequence)
                                 do (setf (gethash (format nil "~a:~d" scenario index)
                                                   state-by-event)
                                          (nth (aref state-sequence index) states)))
                           (flet ((set-listening (listening)
                                    (cond
                                      ((and listening (null stop))
                                       (setf stop
                                             (session-projection-registry-on-changed
                                              registry ctx
                                              (lambda (changed key value seq)
                                                (declare (ignore value))
                                                (when (and (eq changed session)
                                                           (equal key "test/marks"))
                                                  (setf (car notifications)
                                                        (append (car notifications)
                                                                (list seq))))))))
                                      ((and (not listening) stop)
                                       (funcall stop)
                                       (setf stop nil)))))
                             (set-listening baseline-known)
                             (mark session (format nil "~a:0" scenario))
                             (setf (car computed) '()
                                   (car notifications) '())
                             (let ((expected-views '())
                                   (expected-notifications '())
                                   (comparable (and baseline-known
                                                    (nth (aref view-sequence
                                                               (aref state-sequence 0))
                                                         views))))
                               (loop for index from 1 below (length state-sequence)
                                     do (let ((listening
                                               (/= 0 (logand listener-mask (ash 1 (1- index))))))
                                          (set-listening listening)
                                          (when (/= (aref state-sequence index)
                                                    (aref state-sequence (1- index)))
                                            (if listening
                                                (let ((current
                                                       (nth (aref view-sequence
                                                                  (aref state-sequence index))
                                                            views)))
                                                  (setf expected-views
                                                        (append expected-views (list current)))
                                                  (when (or (null comparable)
                                                            (not (eq comparable current)))
                                                    (setf expected-notifications
                                                          (append expected-notifications
                                                                  (list index))))
                                                  (setf comparable current))
                                                (setf comparable nil)))
                                          (mark session (format nil "~a:~d" scenario index))))
                               (set-listening nil)
                               (unless (and (same-identities (car computed) expected-views)
                                            (= (length (car notifications))
                                               (length expected-notifications))
                                            (every #'= (car notifications)
                                                   expected-notifications))
                                 (incf mismatch-count)
                                 (let* ((state-name (sequence-name state-sequence "v"))
                                        (recorded (assoc state-name failures
                                                         :test #'string=))
                                        (report
                                         (list :state state-name
                                               :view (sequence-name view-sequence "r")
                                               :baseline (if baseline-known "known" "unknown")
                                               :listeners
                                               (format nil "~{~a~^,~}"
                                                       (loop for bit from 0 below 3
                                                             collect (if (zerop (logand
                                                                                 listener-mask
                                                                                 (ash 1 bit)))
                                                                         "off"
                                                                         "on")))
                                               :expected-view-calls (length expected-views)
                                               :actual-view-calls (length (car computed))
                                               :expected-notifications expected-notifications
                                               :actual-notifications (car notifications))))
                                   (if (and recorded
                                            (not (and baseline-known (= listener-mask 7))))
                                       (setf (cdr recorded) report)
                                       (unless recorded
                                         (push (cons state-name report) failures)))))))
                           (setf (car computed) '()))))))))
      (is (equal (list :checked 960 :mismatch-count 0 :failures '())
                 (list :checked checked
                       :mismatch-count mismatch-count
                       :failures (mapcar #'cdr (nreverse failures))))))))

(test drives-independently-per-session
  (multiple-value-bind (ctx registry session) (harness)
    (let ((other (create-session ctx)))
      (session-projection-registry-register registry ctx (marks-unit))
      (mark session "one")
      (mark other "two")
      (is (same (list :marks (vector "one"))
                (field (getf (session-projection-registry-snapshot registry session) :values)
                       "test/marks")))
      (is (same (list :marks (vector "two"))
                (field (getf (session-projection-registry-snapshot registry other) :values)
                       "test/marks"))))))

(test updates-host-only-units-without-publishing-them-to-wire-listeners
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (let ((changed-keys '()))
      (session-projection-registry-on-changed
       registry ctx
       (lambda (changed key value seq)
         (declare (ignore changed value seq))
         (push key changed-keys)))
      (session-append session :turn/start (list :turn 1))
      (is (null changed-keys))
      (is (eql 1 (session-projection-registry-state-of registry session "test/count")))
      (is (same (list "test/marks" (list :marks (vector)))
                (getf (session-projection-registry-snapshot registry session) :values))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test shares-one-unit-between-registrants-of-the-same-key
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    ;; One definition already serves every session, since the cells are keyed by
    ;; session, while registrants are per-session: an agent preset mounts the same
    ;; tool package once per agent.
    (is (not (signals-p (lambda () (session-projection-registry-register
                                    registry ctx (marks-unit))))))
    (mark session "kept")
    (is (same (list :marks (vector "kept"))
              (field (getf (session-projection-registry-snapshot registry session) :values)
                     "test/marks")))))

(test keeps-the-unit-until-the-last-registrant-releases-it
  (multiple-value-bind (ctx registry session) (harness)
    (let ((first (session-projection-registry-register registry ctx (marks-unit)))
          (second (session-projection-registry-register registry ctx (marks-unit))))
      (mark session "kept")
      (projection-handle-dispose first)
      ;; The regression this counts against: without last-release semantics one
      ;; session ending would strip the projection from every other live session,
      ;; because the first registrant would own the only disposer.
      (is (same (list :marks (vector "kept"))
                (field (getf (session-projection-registry-snapshot registry session) :values)
                       "test/marks")))
      (projection-handle-dispose second)
      (is (eq +empty-object+
              (getf (session-projection-registry-snapshot registry session) :values))))))

(test refuses-to-share-a-key-across-a-state-version-change
  (multiple-value-bind (ctx registry) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    ;; The one incompatibility a runtime comparison can name: the versioned
    ;; contract says the cached state shape differs, so the two cannot share cells.
    ;; Everything else about a definition is functions.
    (is (signalled-with
         "already registered at stateVersion 1; refusing to share it with stateVersion 9"
         (lambda () (session-projection-registry-register
                     registry ctx (marks-unit :state-version 9)))))))

(test rejects-a-non-integer-or-negative-state-version-at-register-time
  (multiple-value-bind (ctx registry) (harness)
    (is (signalled-with "stateVersion"
                        (lambda () (session-projection-registry-register
                                    registry ctx (marks-unit :state-version -1)))))
    (is (signalled-with "stateVersion"
                        (lambda () (session-projection-registry-register
                                    registry ctx (marks-unit :state-version 1.5)))))))

(test handle-dispose-removes-the-key-with-its-cells-and-frees-it-for-re-registration
  (multiple-value-bind (ctx registry session) (harness)
    (let ((handle (session-projection-registry-register registry ctx (marks-unit))))
      (mark session "cached")
      (projection-handle-dispose handle)
      (is (eq +empty-object+
              (getf (session-projection-registry-snapshot registry session) :values)))
      (session-projection-registry-register registry ctx (marks-unit))
      ;; A fresh registration rebuilds from the log rather than from a stale cell.
      (is (same (list :marks (vector "cached"))
                (field (getf (session-projection-registry-snapshot registry session) :values)
                       "test/marks"))))))

(test a-released-handle-keeps-folding-new-events
  (multiple-value-bind (ctx registry session) (harness)
    (let ((handle (session-projection-registry-register registry ctx (marks-unit))))
      (mark session "before")
      (is (same (list :marks (vector "before"))
                (projection-handle-state-of handle session)))
      (projection-handle-dispose handle)
      ;; The unit left the registry, but the handle still names it: a read after
      ;; release folds the events the drive no longer reaches, which is what makes
      ;; the handle a reader rather than a second disposer.
      (is (eq +empty-object+
              (getf (session-projection-registry-snapshot registry session) :values)))
      (mark session "after")
      (is (same (list :marks (vector "after"))
                (projection-handle-state-of handle session))))))

(test releasing-a-handle-twice-is-a-no-op
  (multiple-value-bind (ctx registry session) (harness)
    (let ((handle (session-projection-registry-register registry ctx (marks-unit))))
      (mark session "once")
      (projection-handle-dispose handle)
      (is (projection-handle-released-p handle))
      (is (not (signals-p (lambda () (projection-handle-dispose handle)))))
      (is (same (list :marks (vector "once"))
                (projection-handle-state-of handle session))))))

(test removes-registrations-and-change-listeners-when-their-owning-fiber-unloads
  (multiple-value-bind (ctx registry session) (harness)
    (let ((notifications '()))
      (let ((fiber (in-plugin
                    ctx
                    (lambda (inner)
                      (session-projection-registry-register registry inner (marks-unit))
                      (session-projection-registry-on-changed
                       registry inner
                       (lambda (changed key value seq)
                         (declare (ignore changed value seq))
                         (push key notifications)))))))
        (mark session "live")
        (is (same (list "test/marks") (nreverse notifications)))
        (fiber-dispose fiber)
        (mark session "after-dispose")
        (is (same (list "test/marks") (nreverse notifications)))
        (is (eq +empty-object+
                (getf (session-projection-registry-snapshot registry session) :values)))))))

;;; ---------------------------------------------------------------------------
;;; Snapshots
;;; ---------------------------------------------------------------------------

(test snapshot-serves-client-views-and-excludes-host-only-state
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (mark session "a" "b")
    (let ((values (getf (session-projection-registry-snapshot registry session) :values)))
      (is (same (list :marks (vector "a" "b")) (field values "test/marks")))
      (is (null (nth-value 1 (json-object-field values "test/count"))))
      (is (eql 1 (session-projection-registry-state-of registry session "test/count")))
      (is (null (nth-value 1 (json-object-field values "test/unregistered")))))))

(test a-supplied-key-list-selects-which-client-visible-values-are-served
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (mark session "a")
    (is (same (list :marks (vector "a"))
              (field (getf (session-projection-registry-snapshot
                            registry session (list "test/marks"))
                           :values)
                     "test/marks")))
    ;; An empty list selects nothing, which is the case the supplied flag exists
    ;; for: the original compares against `undefined', not against an empty array.
    (is (eq +empty-object+
            (getf (session-projection-registry-snapshot registry session '()) :values)))
    (is (same (list :marks (vector "a"))
              (field (getf (session-projection-registry-snapshot registry session) :values)
                     "test/marks")))))

;;; ---------------------------------------------------------------------------
;;; Checkpoints
;;; ---------------------------------------------------------------------------

(test checkpoints-every-persisted-unit-with-its-state-version-and-per-cell-watermark
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit :state-version 7))
    (let* ((event (mark session "a"))
           (rows (session-projection-registry-checkpoint registry session)))
      (is (same (list :ver 1 :seq (event-seq event) :val (list :marks (vector "a")))
                (field rows "test/marks")))
      (is (same (list :ver 7 :seq (event-seq event) :val 1) (field rows "test/count")))
      ;; An empty log checkpoints init-derived state at watermark -1.
      (let ((fresh (create-session ctx)))
        (is (same (list :ver 1 :seq -1 :val nil)
                  (field (session-projection-registry-checkpoint registry fresh)
                         "test/marks")))))))

(test checkpoint-states-are-detached-clones
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register registry ctx (marks-unit))
    (mark session "a")
    (let* ((rows (session-projection-registry-checkpoint registry session))
           (row (field rows "test/marks")))
      ;; A hostile, or merely careless, consumer mutates the handed-out state.
      (setf (aref (getf (getf row :val) :marks) 0) "INJECTED")
      ;; The registry's authoritative cell is untouched: a snapshot and a fresh
      ;; checkpoint both still serve the committed value.
      (is (same (list :marks (vector "a"))
                (field (getf (session-projection-registry-snapshot registry session) :values)
                       "test/marks")))
      (is (same (list :marks (vector "a"))
                (getf (field (session-projection-registry-checkpoint registry session)
                             "test/marks")
                      :val))))))

;;; ---------------------------------------------------------------------------
;;; Cold reads
;;; ---------------------------------------------------------------------------

(test restore-floor-anchors-one-below-the-lowest-usable-watermark
  (multiple-value-bind (ctx registry) (mount)
    ;; No unit registered: no read is needed at all.
    (is (null (nth-value 1 (session-projection-registry-restore-floor
                            registry +empty-object+))))
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (is (eql 0 (session-projection-registry-restore-floor registry +empty-object+)))
    ;; The lowest usable watermark is count's 5, so the anchored tail starts AT 5 —
    ;; one below the first needed sequence number 6 — and the read proves 5 exists.
    (is (eql 5 (session-projection-registry-restore-floor
                registry
                (list "test/marks" (list :ver 1 :seq 10 :val (list :marks (vector)))
                      "test/count" (list :ver 1 :seq 5 :val 6)))))
    ;; A version-mismatched row forces that key back to a full refold.
    (is (eql 0 (session-projection-registry-restore-floor
                registry
                (list "test/marks" (list :ver 2 :seq 10 :val (list :marks (vector)))
                      "test/count" (list :ver 1 :seq 5 :val 6)))))
    ;; A fresh row at -1 still needs the whole tail from 0.
    (is (eql 0 (session-projection-registry-restore-floor
                registry
                (list "test/marks" (list :ver 1 :seq -1 :val nil)
                      "test/count" (list :ver 1 :seq -1 :val 0)))))))

(test restore-folds-the-tail-past-each-usable-row-and-refolds-from-init-on-version-mismatch
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (let ((tail (vector (list :type :test/mark :seq 3 :time 3 :data (list :marks (vector "new")))
                        (list :type :turn/end :seq 4 :time 4 :data (closed-turn 1)))))
      ;; The marks row is usable (watermark 2, tail starts at 3) and the count row
      ;; is version-mismatched — but a mismatch with a non-zero base cannot refold
      ;; silently: it signals for a re-read.
      (is (signalled-with
           "re-read from seq 0"
           (lambda ()
             (session-projection-registry-restore
              registry
              (list "test/marks" (list :ver 1 :seq 2 :val (list :marks (vector "old")))
                    "test/count" (list :ver 99 :seq 2 :val 3))
              tail 3 +restore-header+ 0))))
      ;; The full-log re-read at base 0 refolds the mismatched key from init.
      (let* ((full (vector (list :type :turn/start :seq 0 :time 0 :data (list :turn 1))
                           (list :type :test/mark :seq 1 :time 1
                                 :data (list :marks (vector "old")))
                           (list :type :test/mark :seq 2 :time 2
                                 :data (list :marks (vector "old" "2")))
                           (aref tail 0)
                           (aref tail 1)))
             (restored (session-projection-registry-restore
                        registry
                        (list "test/marks" (list :ver 1 :seq 2 :val (list :marks (vector "old" "2")))
                              "test/count" (list :ver 99 :seq 2 :val 3))
                        full 0 +restore-header+ 0))
             (snapshot (getf restored :snapshot)))
        (is (eql 4 (getf snapshot :as-of-seq)))
        (is (same (list :marks (vector "new")) (field (getf snapshot :values) "test/marks")))
        (is (null (nth-value 1 (json-object-field (getf snapshot :values) "test/count"))))
        ;; The refreshed rows sit at the served cut, ready for a durable write-back.
        (is (same (list :ver 1 :seq 4 :val (list :marks (vector "new")))
                  (field (getf restored :checkpoint) "test/marks")))
        (is (same (list :ver 1 :seq 4 :val 5) (field (getf restored :checkpoint) "test/count")))))))

(test restore-over-a-suffix-folds-only-past-each-row-watermark-and-serves-an-exact-empty-tail-cut
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (let ((rows (list "test/marks" (list :ver 1 :seq 4 :val (list :marks (vector "done")))
                      "test/count" (list :ver 1 :seq 2 :val 3)))
          (tail (vector (list :type :turn/start :seq 3 :time 3 :data (list :turn 2))
                        (list :type :turn/end :seq 4 :time 4 :data (closed-turn 2)))))
      (let ((restored (session-projection-registry-restore
                       registry rows tail 3 +restore-header+ 0)))
        (is (eql 4 (getf (getf restored :snapshot) :as-of-seq)))
        ;; marks already covers the tail at watermark 4, so nothing is re-applied.
        (is (same (list :marks (vector "done"))
                  (field (getf (getf restored :snapshot) :values) "test/marks")))
        ;; count folds exactly sequences 3 and 4 on top of its checkpoint, and stays
        ;; host-only.
        (is (same (list :ver 1 :seq 4 :val 5) (field (getf restored :checkpoint) "test/count")))
        (is (null (nth-value 1 (json-object-field (getf (getf restored :snapshot) :values)
                                                  "test/count")))))
      ;; An empty tail over a current checkpoint puts the cut at base minus one.
      (let ((current (session-projection-registry-restore
                      registry
                      (list "test/marks" (list :ver 1 :seq 4 :val (list :marks (vector "done")))
                            "test/count" (list :ver 1 :seq 4 :val 5))
                      (vector) 5 +restore-header+ 0)))
        (is (eql 4 (getf (getf current :snapshot) :as-of-seq)))
        (is (null (nth-value 1 (json-object-field (getf (getf current :snapshot) :values)
                                                  "test/count"))))
        (is (same (list :ver 1 :seq 4 :val 5) (field (getf current :checkpoint) "test/count")))))))

(test view-checkpoint-serves-version-matching-rows-without-any-log-and-skips-mismatched-keys
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (let ((values (session-projection-registry-view-checkpoint
                   registry
                   (list "test/marks" (list :ver 1 :seq 4 :val (list :marks (vector "stored")))
                         "test/count" (list :ver 99 :seq 4 :val 5)))))
      (is (same (list :marks (vector "stored")) (field values "test/marks")))
      (is (null (nth-value 1 (json-object-field values "test/count"))))
      (is (eq +empty-object+
              (session-projection-registry-view-checkpoint registry +empty-object+))))))

(test view-checkpoint-and-restore-exclude-host-only-state-while-retaining-its-checkpoint
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (marks-unit))
    (session-projection-registry-register registry ctx (count-unit))
    (let ((rows (list "test/marks" (list :ver 1 :seq 4 :val (list :marks (vector "stored")))
                      "test/count" (list :ver 1 :seq 4 :val 5))))
      (is (same (list "test/marks" (list :marks (vector "stored")))
                (session-projection-registry-view-checkpoint registry rows)))
      (let ((restored (session-projection-registry-restore
                       registry rows (vector) 5 +restore-header+ 0)))
        (is (same (list "test/marks" (list :marks (vector "stored")))
                  (getf (getf restored :snapshot) :values)))
        (is (same (list :ver 1 :seq 4 :val 5)
                  (field (getf restored :checkpoint) "test/count")))))))

(test rejects-version-matching-rows-whose-state-no-longer-matches-the-registered-schema
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (marks-unit))
    (let ((drifted (list "test/marks"
                         (list :ver 1 :seq 2 :val (list :marks "not-an-array")))))
      (is (eq +empty-object+
              (session-projection-registry-view-checkpoint registry drifted)))
      (is (signals-p (lambda () (session-projection-registry-restore
                                 registry drifted (vector) 3 +restore-header+ 0)))))))

(test restore-rejects-a-row-claiming-events-past-the-supplied-log-end
  (multiple-value-bind (ctx registry) (mount)
    (session-projection-registry-register registry ctx (count-unit))
    (let ((rows (list "test/count" (list :ver 1 :seq 9 :val 10))))
      ;; The anchored floor sits ON the watermark, so the tail read must return at
      ;; least sequence 9 from an intact log.
      (is (eql 9 (session-projection-registry-restore-floor registry rows)))
      ;; An intact log serves the anchor event and the checkpoint stands as-is.
      (let ((anchored (session-projection-registry-restore
                       registry rows
                       (vector (list :type :turn/end :seq 9 :time 9 :data (closed-turn 2)))
                       9 +restore-header+ 0)))
        (is (eq +empty-object+ (getf (getf anchored :snapshot) :values)))
        (is (same (list :ver 1 :seq 9 :val 10) (field (getf anchored :checkpoint) "test/count"))))
      ;; A log crash-repaired down to fewer events returns an empty tail: the row
      ;; overreaches the proven end and a tail read cannot fix this key.
      (is (signalled-with "re-read from seq 0"
                          (lambda () (session-projection-registry-restore
                                      registry rows (vector) 9 +restore-header+ 0))))
      ;; The full re-read discards the overreaching row and refolds from init.
      (let ((restored (session-projection-registry-restore
                       registry rows
                       (vector (list :type :turn/start :seq 0 :time 0 :data (list :turn 1))
                               (list :type :turn/end :seq 1 :time 1 :data (closed-turn 1)))
                       0 +restore-header+ 0)))
        (is (eql 1 (getf (getf restored :snapshot) :as-of-seq)))
        (is (eq +empty-object+ (getf (getf restored :snapshot) :values)))
        (is (same (list :ver 1 :seq 1 :val 2)
                  (field (getf restored :checkpoint) "test/count")))))))

(test fails-loud-when-a-unit-view-violates-its-own-schema
  (multiple-value-bind (ctx registry session) (harness)
    (session-projection-registry-register
     registry ctx
     (make-projection-definition
      :key "test/marks"
      :state-schema (marks-state-schema)
      :init (lambda (header inherited)
              (declare (ignore header inherited))
              nil)
      :apply (lambda (state event)
               (declare (ignore event))
               state)
      :wire-view-schema (marks-view-schema)
      ;; A function is what an accidentally asynchronous view would return here: a
      ;; value of the wrong type, which the boundary parse refuses before it leaves.
      :wire-view (lambda (state)
                   (declare (ignore state))
                   (lambda () nil))
      :state-version 1))
    (is (signals-p (lambda () (session-projection-registry-snapshot registry session))))))
