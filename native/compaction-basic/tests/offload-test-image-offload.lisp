;;;; image-offload.lisp --- selecting and recording the oldest retained images
;;;;
;;;; Port of the pure-function behaviour exercised by tests/image-offload.spec.ts.
;;;;
;;;; The original spec is two `describe' blocks — `summary image offload' and
;;;; `compaction-image-offload' — and every case in both drives the Cordis plugin
;;;; through a `Context', an `AgentLoop', a scripted `LlmAdapter', the
;;;; compaction-basic engine, the token meter, and the deepseek protocol
;;;; serializer.  That whole seam — @deepseek-ai/dsh-compaction, dsh-agent-loop,
;;;; dsh-token-meter, dsh-compaction-basic, dsh-llm-deepseek — is not ported, so
;;;; those cases have no counterpart here; the `.asd' long-description records
;;;; the same omission for the plugin itself.  What can be ported is the pure
;;;; behaviour OFFLOAD-OLDEST-IMAGES contributes to them, called directly on a
;;;; session: the exact selection it logs, its request order, its skip of assistant
;;;; nodes, its advance across successive failures, its confinement to a selected
;;;; span, and its refusal to log anything once nothing remains.  Those are the
;;;; tests below, named for the original cases they carry.

(in-package #:eikonal.harness.native.compaction-image-offload/tests)

(in-suite image-offload-suite)

;;; ---------------------------------------------------------------------------
;;; One exact selection
;;; ---------------------------------------------------------------------------

(test logs-one-exact-image-selection-and-leaves-the-message-unchanged
  (let* ((session (offload-session "offload-required"))
         (source (append-input
                  session
                  (vector (image-block "a")
                          (tool-result-block "shot" (vector (image-block "b")))
                          (image-block "c")))))
    (is (eq t (offload-oldest-images session (surface-nodes session) 2)))
    (is (equal '("a" "b") (offloaded-image-names session)))
    (is (eql 1 (length (decisions session))))
    (is (deep-equal-json
         (vector (make-image-offload-target (event-seq source) (vector 0 1)))
         (getf (first (decisions session)) :targets)))
    ;; The source message is durable and unchanged: only its projection moved.
    (is (null (search "offloaded" (json-stringify source))))))

;;; ---------------------------------------------------------------------------
;;; Request order across a surface replacement
;;; ---------------------------------------------------------------------------

(test counts-the-adapter-prefix-in-request-order-after-a-surface-replacement
  (let ((session (offload-session "offload-reordered")))
    ;; An empty-content assistant node derives no message and carries no image.
    (session-append session :assistant/message
                    (list :turn 0 :step 0 :stream (vector)
                          :message (create-assistant-message (vector) "mock" "mock"))
                    :surface-op :append)
    (let ((first (append-input session (vector (image-block "first")))))
      (append-input session (vector (image-block "second")))
      ;; The replacement shadows the first node, so it takes its surface place.
      (session-append session :user/message
                      (create-user-message (vector (image-block "replacement"))
                                           (list :kind :user))
                      :surface-op (make-replace-surface-op (event-seq first) (event-seq first))
                      :source-event-seqs (vector (event-seq first)))
      (is (eq t (offload-oldest-images session (surface-nodes session) 2)))
      (is (equal '("replacement" "second") (offloaded-image-names session)))
      (is (deep-equal-json
           (vector (make-image-offload-target 3 (vector 0))
                   (make-image-offload-target 2 (vector 0)))
           (getf (first (decisions session)) :targets))))))

;;; ---------------------------------------------------------------------------
;;; A nested tool-result occurrence
;;; ---------------------------------------------------------------------------

(test offloads-a-nested-tool-result-occurrence-and-leaves-later-images-untouched
  (let* ((session (offload-session "offload-tool-result"))
         (source (session-append
                  session :tool/result
                  (list :turn 0 :step 1
                        :message (create-tool-result-message
                                  "shot"
                                  (vector (tool-result-block
                                           "empty" (vector (text-block "no image")))
                                          (image-block "first")
                                          (tool-result-block
                                           "inner" (vector (image-block "second"))))
                                  nil))
                  :surface-op :append)))
    (is (eq t (offload-oldest-images session (surface-nodes session) 1)))
    (is (equal '("first") (offloaded-image-names session)))
    (is (deep-equal-json
         (vector (make-image-offload-target (event-seq source) (vector 0)))
         (getf (first (decisions session)) :targets)))
    (is (equal (message-source (session-derive-event-message session source))
               (message-source (getf (event-data source) :message))))))

;;; ---------------------------------------------------------------------------
;;; Advancing across consecutive failures
;;; ---------------------------------------------------------------------------

(test advances-across-consecutive-failures-and-preserves-the-first-request-snapshot
  (let* ((session (offload-session "offload-repeat"))
         (source (append-input session (vector (image-block "first")
                                               (image-block "second")
                                               (image-block "third")))))
    (declare (ignore source))
    (is (eq t (offload-oldest-images session (surface-nodes session) 1)))
    (is (equal '("first") (offloaded-image-names session)))
    (is (eq t (offload-oldest-images session (surface-nodes session) 1)))
    (is (equal '("first" "second") (offloaded-image-names session)))
    (is (eq t (offload-oldest-images session (surface-nodes session) 1)))
    (is (equal '("first" "second" "third") (offloaded-image-names session)))
    (is (null (offload-oldest-images session (surface-nodes session) 1)))
    (is (equal '((0) (1) (2))
               (mapcar (lambda (decision)
                         (coerce (image-offload-target-image-indexes
                                  (aref (getf decision :targets) 0))
                                 'list))
                       (decisions session))))
    ;; A decision is not a positional replacement.
    (is (eql 0 (surface-manager-replace-generation (session-surface session))))
    (is (eql 3 (surface-manager-content-generation (session-surface session))))))

;;; ---------------------------------------------------------------------------
;;; A selected span only
;;; ---------------------------------------------------------------------------

(test offloads-only-the-selected-span-and-stops-after-exhausting-its-images
  (let ((session (offload-session "summary-span")))
    (append-input session (vector (image-block "outside-before")))
    (let ((selected (append-input session (vector (image-block "first")
                                                  (image-block "second")))))
      (append-input session (vector (image-block "outside-after")))
      (is (eq t (offload-oldest-images session (vector (event-seq selected)) 1)))
      (is (equal '("first") (offloaded-image-names session)))
      (is (eq t (offload-oldest-images session (vector (event-seq selected)) 1)))
      (is (equal '("first" "second") (offloaded-image-names session)))
      (is (null (offload-oldest-images session (vector (event-seq selected)) 1))))))

;;; ---------------------------------------------------------------------------
;;; Nothing left to offload
;;; ---------------------------------------------------------------------------

(test delegates-once-nothing-remains-to-offload
  (let ((session (offload-session "offload-exhausted")))
    (append-input session (vector (text-block "no images")))
    (is (null (offload-oldest-images session (surface-nodes session) 1)))
    (is (null (decisions session)))))


(defun eikonal.harness.native.compaction-basic/tests::run-tests ()
  "Run basic-compaction, pruner and image-offload suites."
  (let ((basic (run 'eikonal.harness.native.compaction-basic/tests::basic-compaction-suite))
        (pruner (run 'eikonal.harness.native.compaction-tool-result-pruner/tests::pruner-suite))
        (offload (run 'eikonal.harness.native.compaction-image-offload/tests::image-offload-suite)))
    (explain! basic)
    (explain! pruner)
    (explain! offload)
    (unless (and (results-status basic) (results-status pruner) (results-status offload))
      (error "compaction tests failed."))))
