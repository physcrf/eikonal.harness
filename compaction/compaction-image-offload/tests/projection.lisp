;;;; projection.lisp --- the image/offload projection cases
;;;;
;;;; Port of tests/projection.spec.ts.  The original is one `describe' of six
;;;; cases (one of them an `it.each' table of seventeen malformed decisions); the
;;;; same cases are the tests below, in the same order.
;;;;
;;;; Two checks of the first case have no counterpart and are not carried:
;;;; `Object.isFrozen(after[0])' and `Object.isFrozen(after[0].content)' assert
;;;; that DEEP-FREEZE actually froze a JavaScript object.  Common Lisp cannot make
;;;; a plist or a vector immutable, so DEEP-FREEZE is the identity here and the
;;;; assertion would always fail; the contract it states survives in the call
;;;; sites, not in a checkable fact.  See EIKONAL.HARNESS.UTIL.VALUES and the port's own
;;;; `project-message.lisp'.

(in-package #:eikonal.harness.compaction.compaction-image-offload/tests)

(in-suite image-offload-suite)

;;; ---------------------------------------------------------------------------
;;; Applying one decision
;;; ---------------------------------------------------------------------------

(test preserves-message-identity-original-data-and-derived-snapshots
  (let* ((session (offload-session "images"))
         (source (append-input
                  session
                  (vector (text-block "before")
                          (image-block)
                          (tool-result-block "nested" (vector (image-block)
                                                              (text-block "after")))
                          (tool-result-block "text" (vector (text-block "unchanged")))
                          (image-block))))
         (before (session-derive-messages session)))
    (session-append session :image/offload
                    (list :targets
                          (vector (make-image-offload-target (event-seq source) (vector 1)))))
    (is (equal '(nil t nil) (marked session)))
    (let ((after (session-derive-messages session)))
      (is (eq (message-id (aref after 0)) (message-id (aref before 0))))
      (is (eq (aref after 0) (session-derive-event-message session source)))
      (is (eq (aref (message-content (aref after 0)) 0)
              (aref (message-content (aref before 0)) 0)))
      (is (eq (aref (message-content (aref after 0)) 3)
              (aref (message-content (aref before 0)) 3)))
      ;; The durable event and the earlier snapshot carry no offloaded marker.
      (is (null (search "offloaded" (json-stringify source))))
      (is (null (search "offloaded" (json-stringify before))))
      (is (equalp (vector (event-seq source)) (surface-nodes session)))
      (is (eql 0 (surface-manager-replace-generation (session-surface session))))
      (is (eql 1 (surface-manager-content-generation (session-surface session))))
      ;; The decision event itself derives no message.
      (is (null (session-derive-event-message
                 session (session-at session (1- (session-next-seq session)) :decode nil))))
      (session-append session :image/offload
                      (list :targets
                            (vector (make-image-offload-target (event-seq source) (vector 0 2)))))
      (is (equal '(t t t) (marked session)))
      (is (eql 2 (surface-manager-content-generation (session-surface session))))
      (is (not (eq (aref after 0) (aref (session-derive-messages session) 0)))))))

;;; ---------------------------------------------------------------------------
;;; Reconstruction through fold, resume, restore, and fork
;;; ---------------------------------------------------------------------------

(test reconstructs-the-same-selections-through-fold-resume-restore-and-fork
  (let* ((session (offload-session "source"))
         (source (append-input session (vector (image-block) (image-block))))
         (before (session-events session 0 nil :decode nil)))
    (session-append session :image/offload
                    (list :targets
                          (vector (make-image-offload-target (event-seq source) (vector 0)))))
    (let* ((events (session-events session 0 nil :decode nil))
           (fold (fold-surface events (list +image-offload-projection+))))
      (is (equalp (aref (session-derive-messages session) 0)
                  (derive-event-message source (surface-fold-projected-messages fold))))
      (is (equal '(nil nil)
                 (marked (session-create "before" :seed before :projections (projections)))))
      (is (equal '(t nil)
                 (marked (session-create "resume" :seed events :projections (projections)))))
      (is (equal '(t nil)
                 (marked (session-from-restore (session-id session) events
                                               (session-header session)
                                               (session-log-offset 0) :shared-frozen
                                               :projections (projections)))))
      (let* ((child-id "child")
             (header (copy-list (session-header session))))
        (setf (getf header :id) child-id
              (getf header :parent-session) (session-id session)
              (getf header :is-seeded) t)
        (let ((child (session-create child-id
                                     :seed events
                                     :header header
                                     :inherited-event-count (length events)
                                     :projections (projections))))
          (is (equal '(t nil) (marked child)))
          (append-input child (vector (image-block)))
          (is (equal '(t nil nil) (marked child))))
        (is (equal '(t nil) (marked session)))))))

;;; ---------------------------------------------------------------------------
;;; A tool result's own identity
;;; ---------------------------------------------------------------------------

(test counts-all-images-in-a-tool-result-without-changing-its-call-identity
  (let* ((session (offload-session "tool"))
         (source (session-append session :tool/result
                                 (list :turn 1 :step 1
                                       :message (create-tool-result-message
                                                 "shot" (vector (image-block) (image-block)) nil))
                                 :surface-op :append)))
    (session-append session :image/offload
                    (list :targets
                          (vector (make-image-offload-target (event-seq source) (vector 1)))))
    (is (equal '(nil t) (marked session)))
    (is (equal (message-source (session-derive-event-message session source))
               (message-source (getf (event-data source) :message))))))

;;; ---------------------------------------------------------------------------
;;; Malformed decisions, at append and at replay
;;; ---------------------------------------------------------------------------

(test rejects-malformed-selections-at-append-and-replay-without-partial-application
  (dolist (entry +malformed-selections+)
    (let* ((session (offload-session "invalid"))
           (source (append-input session (vector (image-block) (image-block))))
           (events (session-events session 0 nil :decode nil))
           (candidate (list :type :image/offload
                            :seq (session-next-seq session)
                            :time 0
                            :data (cdr entry))))
      ;; The append boundary refuses it.
      (is (signalled-with "image/offload"
                          (lambda () (session-append session :image/offload (cdr entry)))))
      ;; A seeded replay and a detached fold refuse it too.
      (is (signalled-with "image/offload"
                          (lambda ()
                            (session-create "seed"
                                            :seed (concatenate 'vector events (vector candidate))
                                            :projections (projections)))))
      (is (signalled-with "image/offload"
                          (lambda ()
                            (fold-surface (concatenate 'vector events (vector candidate))
                                          (list +image-offload-projection+)))))
      ;; Nothing was committed, and a later valid decision still applies.
      (is (equalp events (session-events session 0 nil :decode nil)))
      (is (equal '(nil nil) (marked session)))
      (is (eql 0 (surface-manager-content-generation (session-surface session))))
      (session-append session :image/offload
                      (list :targets
                            (vector (make-image-offload-target (event-seq source) (vector 1)))))
      (is (equal '(nil t) (marked session))))))

;;; ---------------------------------------------------------------------------
;;; Repeated, shadowed, and assistant targets
;;; ---------------------------------------------------------------------------

(test rejects-repeated-offloads-and-shadowed-or-assistant-targets
  (let* ((session (offload-session "invalid-targets"))
         (source (append-input session (vector (image-block) (image-block)))))
    (session-append session :image/offload
                    (list :targets
                          (vector (make-image-offload-target (event-seq source) (vector 0)))))
    (is (signalled-with "already offloaded"
                        (lambda ()
                          (session-append session :image/offload
                                          (list :targets
                                                (vector (make-image-offload-target
                                                         (event-seq source) (vector 0))))))))
    ;; A replacement shadows the source node, so it is no longer current.
    (session-append session :user/message
                    (create-user-message (vector (text-block "summary")) (list :kind :user))
                    :surface-op (make-replace-surface-op (event-seq source) (event-seq source))
                    :source-event-seqs (vector (event-seq source)))
    (is (signalled-with "not a current"
                        (lambda ()
                          (session-append session :image/offload
                                          (list :targets
                                                (vector (make-image-offload-target
                                                         (event-seq source) (vector 1))))))))
    ;; An assistant node produces no input message.
    (let ((assistant (session-append session :assistant/message
                                     (list :turn 1 :step 1 :stream (vector)
                                           :message (create-assistant-message
                                                     (vector (image-block)) "mock" "mock"))
                                     :surface-op :append)))
      (is (signalled-with "must be user/message"
                          (lambda ()
                            (session-append session :image/offload
                                            (list :targets
                                                  (vector (make-image-offload-target
                                                           (event-seq assistant) (vector 0)))))))))))
