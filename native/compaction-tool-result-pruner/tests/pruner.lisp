;;;; pruner.lisp --- the pruner's cases
;;;;
;;;; Port of `compaction-tool-result-pruner/tests/tool-result-pruner.spec.ts'.  The
;;;; configuration cases, the four content transforms, the session transaction, and
;;;; the replay case are ported one for one; the adaptations are stated once here:
;;;;
;;;;   * `runs under real invariants between closed steps but not outside a turn'
;;;;     needs `@deepseek-ai/dsh-invariants', which is recorded as not ported
;;;;     throughout this repository, so it has no counterpart.
;;;;   * the seeded estimates are the injected stub's, not a TokenMeter's, for the
;;;;     same reason — the case still checks that the logged shadow price belongs
;;;;     to the node its event names.
;;;;   * `loader-composition.spec.ts' drives the whole cordis Loader over a written
;;;;     YAML config and an injected module map; that machinery belongs to
;;;;     `cordis-loader', and the same service is what the fixture here builds.
;;;;   * `not.toContain(\'\\uFFFD')' has no counterpart: a Common Lisp string is a
;;;;     sequence of code points, so a surrogate pair — the thing that replacement
;;;;     character comes from — cannot exist in one.
;;;;   * `Object.isFrozen' has no counterpart: the resolved value is a fresh plist
;;;;     of integers, so detachment is observed by mutating the input instead,
;;;;     which is what the original's own case does.
;;;;
;;;; Two native adaptations:
;;;;
;;;;   * the fixture mounts the service through the compat bridge, so ACTIVATE has
;;;;     run before any pass reads the resolved budgets;
;;;;   * one additional case mounts the native object under the consumer's own
;;;;     service symbol and drives the legacy `pruneSession' entry point on it,
;;;;     which is the compatibility contract the row swap depends on
;;;;     (EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC imports that legacy function).

(in-package #:eikonal.harness.native.compaction-tool-result-pruner/tests)

(in-suite pruner-suite)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(test preserves-a-logged-image-offload-when-pruning-the-same-result-later
  (let* ((session (session-create "prune-offloaded" :projections (projection-list)))
         (seq (append-tool-step session 1 "shot"
                                (vector (list :type :text :text (repeat "x" 200))
                                        (list :type :image
                                              :attachment (list :attachment-id
                                                                (concatenate 'string
                                                                             "sha256:"
                                                                             (repeat "a" 64))
                                                                :media-type "image/png"
                                                                :bytes 1 :width 1 :height 1))))))
    (session-append session :image/offload
                    (list :targets (vector (make-image-offload-target seq (vector 0)))))
    (is (= 1 (length (prune-result-pruned
                      (tool-result-pruner-prune-session (pruner) session)))))
    (let* ((events (session-events session 0 nil :decode nil))
           (replacement (aref events (1- (length events)))))
      (is (eq :tool/result (event-type replacement)))
      (is (search "\"offloaded\":true"
                  (json-stringify (session-derive-event-message session replacement))))
      ;; The replacement replays to the same omission, and the shadowed original
      ;; still holds no marker of its own.
      (is (search "\"offloaded\":true"
                  (json-stringify
                   (session-derive-messages
                    (session-create "restored-offloaded" :seed (session-events session 0 nil :decode nil)
                                                          :projections (projection-list))))))
      (is (not (search "offloaded" (json-stringify (session-at session seq :decode nil))))))))

(test resolves-detached-immutable-defaults-and-partial-overrides
  (let* ((raw (list :threshold-chars 100 :head-chars 20 :tail-chars 10))
         (resolved (resolve-config raw)))
    (setf (getf raw :head-chars) 1)
    (is (equal (list :threshold-chars 100 :head-chars 20 :tail-chars 10) resolved))
    (is (equal (list :threshold-chars 8192 :head-chars 4096 :tail-chars 1024) +defaults+))
    (is (equal +defaults+ (resolve-config '())))))

(test rejects-stale-keys-invalid-scalars-and-an-output-budget-above-threshold
  (is (signalled-with "thresholdChars (0) must be a positive integer"
                      (lambda () (resolve-config (list :threshold-chars 0)))))
  (is (signalled-with "headChars (-1) must be a non-negative integer"
                      (lambda () (resolve-config (list :head-chars -1)))))
  (is (signalled-with "tailChars (1.5) must be a non-negative integer"
                      (lambda () (resolve-config (list :tail-chars 1.5)))))
  (is (signalled-with "headChars + marker + tailChars"
                      (lambda () (resolve-config (list :threshold-chars 50
                                                       :head-chars 20
                                                       :tail-chars 20)))))
  (is (signalled-with "unknown key"
                      (lambda () (resolve-config (list :threshold 10))))))

;;; ---------------------------------------------------------------------------
;;; The content transform
;;; ---------------------------------------------------------------------------

(test measures-text-code-points-only-and-skips-content-within-threshold
  (let ((prune (pruner))
        (blocks (vector (list :type :text :text "a😀b")
                        (list :type :reasoning :text "not measured"))))
    (is (= 3 (tool-result-pruner-measure-content prune blocks)))
    (is (null (tool-result-pruner-prune-content prune blocks)))
    (is (= 3 (code-point-length "a😀b")))))

(test keeps-configured-head-and-tail-without-splitting-a-code-point
  (let* ((prune (pruner))
         (result (tool-result-pruner-prune-content
                  prune (vector (list :type :text :text (repeat "😀" 60))))))
    (is (deep-equal-json
         (vector (list :type :text
                       :text (concatenate 'string (repeat "😀" 4) +prune-marker+
                                          (repeat "😀" 3))))
         result))
    (is (<= (tool-result-pruner-measure-content prune result) 50))
    (is (eq :text (getf (aref result 0) :type)))))

(test preserves-non-text-blocks-and-their-relative-ordering-across-removed-text
  (let* ((prune (pruner))
         (reasoning (list :type :reasoning :text "private-rich-block"))
         (call (list :type :tool-call :id "nested" :name "nested" :arguments "{}"))
         (result (tool-result-pruner-prune-content
                  prune (vector (list :type :text :text (repeat "A" 40))
                                reasoning
                                (list :type :text :text (repeat "B" 30))
                                call
                                (list :type :text :text (repeat "C" 30))))))
    (is (deep-equal-json
         (vector (list :type :text :text (concatenate 'string "AAAA" +prune-marker+))
                 reasoning
                 call
                 (list :type :text :text "CCC"))
         result))
    (is (<= (tool-result-pruner-measure-content prune result) 50))))

(test supports-zero-sized-head-and-tail-while-still-shrinking
  (let* ((prune (pruner (list :threshold-chars (code-point-length +prune-marker+)
                              :head-chars 0 :tail-chars 0)))
         (result (tool-result-pruner-prune-content
                  prune (vector (list :type :text :text (repeat "x" 100))))))
    (is (deep-equal-json (vector (list :type :text :text +prune-marker+)) result))
    (is (= (code-point-length +prune-marker+)
           (tool-result-pruner-measure-content prune result)))))

;;; ---------------------------------------------------------------------------
;;; The session transaction
;;; ---------------------------------------------------------------------------

(test prunes-a-stable-snapshot-preserves-all-data-and-cites-the-replaced-result
  (let* ((session (session-create "preserve"))
         (original-seq (append-tool-step
                        session 1 "one"
                        (vector (list :type :text :text (repeat "x" 100)))
                        (list :is-error t
                              :error (list :name "ExitError" :code "EXIT_1")
                              :meta (list :diff (vector "a" "b"))
                              :future-field (list :nested t)))))
    (session-append session :turn/start (list :turn 2))
    (let* ((result (tool-result-pruner-prune-session (pruner) session))
           (entry (aref (prune-result-pruned result) 0)))
      (is (= 1 (length (prune-result-pruned result))))
      (is (plusp (prune-result-chars-removed result)))
      (is (eql original-seq (pruned-entry-original-seq entry)))
      (is (equal "one" (pruned-entry-call-id entry)))
      (is (= 100 (pruned-entry-chars-before entry)))
      (is (<= (pruned-entry-chars-after entry) 50))
      ;; The original stays durable and unshortened.
      (let* ((original (session-at session original-seq :decode nil))
             (message (getf (event-data original) :message))
             (block (aref (getf message :content) 0)))
        (is (eq :tool/result (event-type original)))
        (is (eq :tool (getf message :role)))
        (is (equal "one" (getf message :tool-call-id)))
        (is (eq t (getf message :is-error)))
        (is (eq :text (getf block :type)))
        (is (equal (repeat "x" 100) (getf block :text))))
      (let* ((replacement (session-at session (pruned-entry-replacement-seq entry) :decode nil))
             (data (event-data replacement))
             (message (getf data :message))
             (block (aref (getf message :content) 0)))
        (is (eq :tool/result (event-type replacement)))
        (is (= 1 (getf data :turn)))
        (is (= 1 (getf data :step)))
        (is (eq t (getf data :is-error)))
        (is (equal (list :name "ExitError" :code "EXIT_1") (getf data :error)))
        (is (deep-equal-json (list :diff (vector "a" "b")) (getf data :meta)))
        (is (equal (list :nested t) (getf data :future-field)))
        (is (equal (list :kind :tool :call-id "one") (getf message :source)))
        (is (eq :tool (getf message :role)))
        (is (equal "one" (getf message :tool-call-id)))
        (is (eq t (getf message :is-error)))
        (is (eq :text (getf block :type)))
        (is (= original-seq (surface-op-start-seq (getf replacement :surface-op))))
        (is (= original-seq (surface-op-end-seq (getf replacement :surface-op))))
        (is (equalp (vector original-seq) (getf replacement :source-event-seqs))))
      (is (null (find original-seq (surface-manager-nodes (session-surface session)))))
      ;; Shadow-price protocol: the metering event sits directly before the
      ;; replacement and prices the shadowed node with the injected estimator.
      (let* ((original (session-at session original-seq :decode nil))
             (priced (session-at session (1- (pruned-entry-replacement-seq entry)) :decode nil)))
        (is (eq :compaction/prune (event-type priced)))
        (is (equal (list :start original-seq :end original-seq)
                   (getf (event-data priced) :shadowed-range)))
        (is (equalp (vector original-seq) (getf (event-data priced) :shadowed-seqs)))
        (is (= (stub-estimate (session-derive-event-message session original))
               (getf (event-data priced) :shadowed-token-count)))))))

(test prunes-multiple-results-skips-short-ones-and-converges-in-one-pass
  (let ((session (session-create "multiple")))
    (append-tool-step session 1 "a" (vector (list :type :text :text (repeat "A" 100))))
    (append-tool-step session 2 "b" (vector (list :type :text :text "short")))
    (append-tool-step session 3 "c" (vector (list :type :text :text (repeat "C" 80))))
    (session-append session :turn/start (list :turn 4))
    (let* ((prune (pruner))
           (first (tool-result-pruner-prune-session prune session))
           (second (tool-result-pruner-prune-session prune session)))
      (is (equal '("a" "c")
                 (map 'list #'pruned-entry-call-id (prune-result-pruned first))))
      (is (= (prune-result-chars-removed first)
             (loop for entry across (prune-result-pruned first)
                   sum (- (pruned-entry-chars-before entry)
                          (pruned-entry-chars-after entry)))))
      (is (= 0 (length (prune-result-pruned second))))
      (is (= 0 (prune-result-chars-removed second))))))

(test replays-to-the-identical-pruned-model-messages
  (let ((session (session-create "replay")))
    (append-tool-step session 1 "a" (vector (list :type :text :text (repeat "A" 100))))
    (session-append session :turn/start (list :turn 2))
    (tool-result-pruner-prune-session (pruner) session)
    (let ((replay (session-create (session-id session) :seed (session-events session 0 nil :decode nil))))
      (is (deep-equal-json (session-derive-messages session)
                           (session-derive-messages replay)))
      (is (= (surface-manager-replace-generation (session-surface session))
             (surface-manager-replace-generation (session-surface replay)))))))

;;; ---------------------------------------------------------------------------
;;; The native row's consumer key
;;; ---------------------------------------------------------------------------

(test the-native-object-answers-the-legacy-prune-session-protocol
  "The row provides this object under the consumer's own symbol.

EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC imports the legacy
TOOL-RESULT-PRUNER-PRUNE-SESSION and calls it with whatever the tree provides
under +TOOL-RESULT-PRUNER-SERVICE-NAME+.  The compatibility methods on the two
legacy accessors are what make that call work on the native class: the case
resolves the mounted instance with HOST-SERVICE, then drives the legacy entry
point over a real session."
  (let* ((native (make-tool-result-pruner
                  :configuration +small+
                  :estimate-message #'stub-estimate))
         (session (session-create "legacy-protocol")))
    (append-tool-step session 1 "legacy"
                      (vector (list :type :text :text (repeat "L" 100))))
    (multiple-value-bind (mounted fiber ctx)
        (mount-service native
                       :provide (list (cons :tool-result-pruner
                                            +tool-result-pruner-service-name+)))
      (declare (ignore fiber))
      (is (eq native mounted))
      (is (eq native (host-service ctx +tool-result-pruner-service-name+)))
      (let ((result
              (eikonal.harness.compaction.compaction-tool-result-pruner:tool-result-pruner-prune-session
               (host-service ctx +tool-result-pruner-service-name+)
               session)))
        (is (= 1 (length
                  (eikonal.harness.compaction.compaction-tool-result-pruner:prune-result-pruned
                   result))))
        (is (plusp
             (eikonal.harness.compaction.compaction-tool-result-pruner:prune-result-chars-removed
              result)))))))
