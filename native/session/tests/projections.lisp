;;;; projections.lisp --- plugin-owned message projections

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun test-projection ()
  "A pure interpreter that rewrites one current message's content.

It reads the history preceding the decision out of the context it is handed,
which is what a plugin owning a real event type does."
  (make-message-projection
   :test/project
   (lambda (event context)
     (let* ((data (event-data event))
            (source (aref (projection-context-events context)
                          (- (getf data :seq) (projection-context-base-seq context))))
            (original (derive-event-message source (projection-context-messages context))))
       (when (equal "reject" (getf data :text))
         (error "rejected decision"))
       (list (cons (event-seq source)
                   (deep-freeze
                    (let ((copy (copy-list original)))
                      (setf (getf copy :content)
                            (vector (text-block (getf data :text))))
                      copy))))))))

(test refuses-a-required-event-when-no-interpreter-is-supplied
  (let ((event (list :type :image/offload :seq 0 :time 0 :data +empty-object+))
        (session (session-create "missing")))
    (is (signalled-with "requires a message projection"
                        (lambda () (session-append session :image/offload +empty-object+))))
    (is (signalled-with "requires a message projection"
                        (lambda () (fold-surface (vector event)))))
    (is (signalled-with "requires a message projection"
                        (lambda () (session-create "missing-seed" :seed (vector event)))))
    ;; Nothing was committed.
    (is (eql 0 (session-next-seq session)))))

(test applies-generic-decisions-atomically
  (let* ((definitions (make-projection-list (list (test-projection))))
         (session (session-create "pure" :projections definitions))
         (source (append-user session "original"))
         (original (session-derive-messages session)))
    (is (signalled-with
         "rejected decision"
         (lambda () (session-append session :test/project
                                    (list :seq (event-seq source) :text "reject")))))
    (is (equalp original (session-derive-messages session)))
    (session-append session :test/project (list :seq (event-seq source) :text "projected"))
    (is (equalp (vector (text-block "projected"))
                (message-content (aref (session-derive-messages session) 0))))
    ;; A message change is not a positional replacement.
    (is (eql 0 (surface-manager-replace-generation (session-surface session))))
    (is (eql 1 (surface-manager-content-generation (session-surface session))))
    ;; The same decision replays through a detached fold.
    (let* ((folded (fold-surface (session-events session 0 nil :decode nil) (list (test-projection))))
           (projected (derive-event-message source (surface-fold-projected-messages folded))))
      (is (equalp (aref (session-derive-messages session) 0) projected)))
    ;; The durable event is untouched.
    (is (equalp (vector (text-block "original")) (getf (event-data source) :content)))))

(test applies-a-supplied-interpreter-to-a-loaded-window
  (let ((session (session-create "window"
                                 :projections (make-projection-list (list (test-projection))))))
    (append-user session "first")
    (let ((source (append-user session "second")))
      (session-append session :test/project (list :seq (event-seq source) :text "window"))
      (let* ((events (session-events session 1 nil :decode nil))
             (surface (make-surface-manager
                       events 1 (make-projection-list (list (test-projection))))))
        (is (equalp (vector (event-seq source)) (surface-manager-nodes surface)))
        (is (equalp (vector (text-block "window"))
                    (message-content (surface-manager-derive-event-message surface source))))))))

(test does-not-retain-an-interpreter-for-a-candidate-that-never-committed
  (let* ((session (session-create "candidate"))
         (source (append-user session "original"))
         (projection (test-projection))
         (definitions (make-projection-list (list projection)))
         (surface (make-surface-manager (session-events session 0 nil :decode nil) 0 definitions)))
    (surface-manager-validate-next surface
                                   (list :type :test/project :seq 1 :time 0
                                         :data (list :seq (event-seq source) :text "unused")))
    ;; The candidate never entered the log, so removing the definition leaves
    ;; nothing that was derived under it.
    (projection-list-remove definitions projection)
    (is (eq (event-data source)
            (surface-manager-derive-event-message surface source)))))

(test registers-a-projection-by-fiber-and-refuses-reads-after-disposal
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((projection (test-projection))
           (fiber (in-plugin
                   ctx
                   (lambda (inner)
                     (session-store-register-message-projection store inner projection)))))
      (is (signalled-with "already registered"
                          (lambda () (session-store-register-message-projection
                                      store ctx projection))))
      (let* ((live (create-session ctx "live"))
             (live-source (append-user live "original"))
             (pending (create-session ctx "pending"))
             (pending-source (append-user pending "original"))
             (children '()))
        (session-append live :test/project (list :seq (event-seq live-source) :text "changed"))
        (session-append pending :test/project (list :seq (event-seq pending-source)
                                                    :text "changed"))
        (let ((before (session-derive-messages live)))
          (push (session-store-fork store ctx live) children)
          (let ((meta (copy-list (session-header live))))
            (setf (getf meta :id) "restore")
            (push (session-store-prepare store "restore"
                                         (list :seed (session-events live 0 nil :decode nil)
                                               :meta meta
                                               :inherited-event-count
                                               (session-inherited-event-count live)
                                               :event-state :shared-frozen))
                  children))
          (dolist (derived children)
            (is (equalp before (session-derive-messages derived))))
          (is (equalp (vector (text-block "changed"))
                      (message-content (aref (session-derive-messages pending) 0))))
          (fiber-dispose fiber)
          (is (zerop (projection-list-length (session-store-message-projections store))))
          (dolist (session (cons live (cons pending children)))
            (is (signalled-with "was removed or replaced"
                                (lambda () (session-derive-messages session))))
            (is (signalled-with "was removed or replaced"
                                (lambda () (session-derive-event-message session live-source))))
            (is (signalled-with "was removed or replaced"
                                (lambda () (surface-manager-replace-generation
                                            (session-surface session)))))
            (is (signalled-with "was removed or replaced"
                                (lambda () (session-append session :turn/start (list :turn 1))))))
          ;; The decision's outcome is still what the caller already derived.
          (is (equalp (vector (text-block "changed"))
                      (message-content (aref before 0)))))))))

(test a-projection-list-outlives-a-removal
  ;; REMOVE rebuilt the items as a simple vector, so the next ADD answered "not an
  ;; array with a fill pointer": unregistering a projection (an HMR reload, say)
  ;; broke the *following* registration rather than only the removed one.
  (let* ((list (make-projection-list))
         (first (list :name "first"))
         (second (list :name "second"))
         (third (list :name "third")))
    (projection-list-add list first)
    (projection-list-add list second)
    (is (projection-list-remove list first))
    (is (eq third (projection-list-add list third)))
    (is (= 2 (projection-list-length list)))))
