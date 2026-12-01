;;;; index.lisp --- the model-free tool-result pruning service
;;;;
;;;; Port of `compaction-tool-result-pruner/src/index.ts'.  One pass over a stable
;;;; current-surface snapshot replaces the over-budget middle of every long
;;;; `tool/result' text with the fixed marker.  Each replacement preserves the
;;;; complete event data except for `content', cites the shadowed node so replay
;;;; can recover the replacement input, and is immediately preceded by a
;;;; `compaction/prune' shadow-price event pricing the shadowed node through the
;;;; injected estimator, so pure consumers can subtract it without per-node state.
;;;;
;;;; Differences from the original, and from the legacy Cordis port:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with a `CONFIG' validator becomes TOOL-RESULT-PRUNER,
;;;;     a plain native service: the pruning budgets and the estimator are
;;;;     constructor arguments, so no body resolves a service through
;;;;     `cordis:context-get'.  ACTIVATE resolves the configuration and keeps
;;;;     every disposer; DEACTIVATE runs them in reverse.  The service registers
;;;;     nothing, so the disposer list is empty today, but the lifetime contract is
;;;;     the same one every native service states.
;;;;   The estimator is an explicit construction argument
;;;;     Upstream injects `tokenMeter' and reads `this.ctx.tokenMeter.estimateMessage'.
;;;;     `@deepseek-ai/dsh-token-meter' is recorded as not ported in the original
;;;;     port's header, so the capability is an argument instead:
;;;;     TOOL-RESULT-PRUNER-ESTIMATE-MESSAGE is a function of one message, and a
;;;;     service built without one refuses at the pricing site with
;;;;     MISSING-ESTIMATOR-ERROR.  This is the reading EIKONAL.HARNESS.LLM.LLM-RETRY
;;;;     takes for the capabilities its own environment supplies.
;;;;   `ctx.tokenMeter' is not resolved
;;;;     The original's class carries `static inject = ['tokenMeter']'.  The
;;;;     constant +TOOL-RESULT-PRUNER-INJECT+ records that original spelling for
;;;;     the row and the hosted rule, which resolve the meter and hand the service
;;;;     the estimator function it needs; the service body itself reads no service.
;;;;   The snapshot is taken once
;;;;     `[...session.surface.nodes]' copies the surface before the pass, because a
;;;;     replacement changes the surface as the pass runs.  A Common Lisp vector is
;;;;     copied the same way, so no replacement is visited twice and the pass
;;;;     converges in one sweep.
;;;;   `session.eventAt(seq)' is SESSION-AT
;;;;     The original's non-null assertion drops a seq the log does not hold;
;;;;     SESSION-AT answers NIL there and the candidate is skipped as the
;;;;     non-result it is (the reading EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD
;;;;     records for the same reader).
;;;;   `{...original, content: …}' is a copied plist
;;;;     A JavaScript spread overwrites a member in place.  A Common Lisp plist
;;;;     cannot repeat a key — `getf' would answer the first — so the copy has its
;;;;     `:content' (or `:message') set, which is the same overwrite.
;;;;   `freezeMessage<T>({...})' is FREEZE-MESSAGE
;;;;     The same detaching constructor, from the llm seam.
;;;;   Arrays are general vectors
;;;;     `pruned' is a vector and `pruneResult' is the plist
;;;;     `(:pruned … :chars-removed …)'; a content block list is walked with
;;;;     `across', and the marker test is `plusp' rather than a length comparison.
;;;;
;;;; The legacy protocol stays callable on this class
;;;;     The legacy package's `pruneSession' path is a plain function over two
;;;;     generic slot accessors, `%config' and
;;;;     TOOL-RESULT-PRUNER-ESTIMATE-MESSAGE.  The compatibility methods at the end
;;;;     specialize those accessors on this class, so a consumer that still imports
;;;;     the legacy function can call it with the object the tree provides under
;;;;     +TOOL-RESULT-PRUNER-SERVICE-NAME+ and see no difference.  Native consumers
;;;;     call the functions defined here instead; both spellings see the same state.

(in-package #:eikonal.harness.native.compaction-tool-result-pruner)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

;; +TOOL-RESULT-PRUNER-SERVICE-NAME+ is imported from the legacy package (see
;; PACKAGE.LISP); this module never spells it itself, because a context resolves a
;; name by identity.

(alexandria:define-constant +tool-result-pruner-inject+
    (list +token-meter-service-name+)
  :test #'equalp
  :documentation "The service the original plugin injected, in its own order.

The native service takes the estimator as a constructor argument, but the
composition still resolves the meter's provider before this row starts: this
constant is the row's `:inject' and hosted-rule spelling.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service tool-result-pruner
    (:documentation
     "Deterministic head/middle/tail pruning for current tool-result surface nodes.

CONFIGURATION is the deployment's pruning budgets, resolved in ACTIVATE.
ESTIMATE-MESSAGE is a function of one message that prices a shadowed node for its
logged shadow-price event — the capability the original's `ctx.tokenMeter'
supplied, taken as an argument here because `@deepseek-ai/dsh-token-meter' is not
ported.  The service registers nothing; ACTIVATE only resolves the budgets, and
DEACTIVATE runs whatever a future registration would have kept.")
  ((configuration :initarg :configuration :initform nil
                  :reader tool-result-pruner-configuration)
   (estimate-message :initarg :estimate-message :initform nil
                     :reader tool-result-pruner-estimate-message)
   (resolved :initform nil :accessor %config)
   (disposers :initform '() :accessor tool-result-pruner-disposers)))

(defmethod activate ((pruner tool-result-pruner))
  "Resolve the pruning budgets before the first pass can run.

The configuration is resolved before anything else, so a malformed budget leaves
the object refusing at the first pass rather than midway through one.  The service
owns no registration today, so the disposer list stays empty; storing it here is
the same contract every native service keeps for the effects it does own."
  (setf (%config pruner)
        (resolve-config (tool-result-pruner-configuration pruner)))
  (setf (tool-result-pruner-disposers pruner) '())
  pruner)

(defmethod deactivate ((pruner tool-result-pruner))
  "Run every stored disposer in reverse.

Safe after a partial ACTIVATE and safe on an object that never registered
anything: an empty list is a no-op."
  (dolist (dispose (reverse (tool-result-pruner-disposers pruner)))
    (funcall dispose))
  (setf (tool-result-pruner-disposers pruner) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; Reading one landed replacement and one pass
;;; ---------------------------------------------------------------------------

(defun pruned-entry-original-seq (entry)
  "The full-fidelity tool-result event ENTRY shadowed."
  (getf entry :original-seq))

(defun pruned-entry-replacement-seq (entry)
  "The newly appended pruned tool-result event ENTRY landed."
  (getf entry :replacement-seq))

(defun pruned-entry-call-id (entry)
  "The tool call ENTRY's original and replacement share."
  (getf entry :call-id))

(defun pruned-entry-chars-before (entry)
  "The original text size in Unicode code points."
  (getf entry :chars-before))

(defun pruned-entry-chars-after (entry)
  "The replacement text size in Unicode code points."
  (getf entry :chars-after))

(defun prune-result-pruned (result)
  "RESULT's replacements, in the snapshotted surface order."
  (getf result :pruned))

(defun prune-result-chars-removed (result)
  "The total Unicode code points RESULT removed across replacements."
  (getf result :chars-removed))

;;; ---------------------------------------------------------------------------
;;; The content transform
;;; ---------------------------------------------------------------------------

(defun tool-result-pruner-measure-content (pruner blocks)
  "Measure BLOCKS in Unicode code points; a non-text block costs zero.

BLOCKS is a content-block vector, PRUNER is unread — upstream the measure is an
instance method for symmetry with the transform."
  (declare (ignore pruner))
  (let ((chars 0))
    (loop for block across blocks
          when (eq (getf block :type) :text)
            do (incf chars (code-point-length (getf block :text))))
    chars))

(defun %with-field (plist key value)
  "PLIST with KEY set to VALUE, as a fresh list.

A JavaScript spread overwrites a member in place; a Common Lisp plist cannot hold
the same key twice, so the copy is rebuilt with the member replaced where it
already was."
  (let ((copy (copy-list plist)))
    (setf (getf copy key) value)
    copy))

(defun tool-result-pruner-prune-content (pruner blocks)
  "Replace an over-budget text middle, retaining rich-block order.

BLOCKS is the content of one `:tool' result message (a block vector).  Answers the
pruned vector, or NIL when the text is already within budget.  Text is sliced by
Unicode code point, so a retained boundary cannot split one; a Common Lisp string
is already a sequence of code points, which is what that costs here.

Signals SPAN-NOT-LOCATED-ERROR when no text block intersected the removed span, and
NOT-SMALLER-ERROR when the replacement is not smaller and within threshold — both
impossible under resolved budgets, and kept as the original's own backstops."
  (let ((total (tool-result-pruner-measure-content pruner blocks)))
    (when (<= total (config-threshold-chars (%config pruner)))
      (return-from tool-result-pruner-prune-content nil))
    (let ((removed-start (config-head-chars (%config pruner)))
          (removed-end (- total (config-tail-chars (%config pruner))))
          (pruned '())
          (consumed 0)
          (marker-inserted nil))
      (loop for block across blocks
            do (if (not (eq (getf block :type) :text))
                   (setf pruned (nconc pruned (list block)))
                   (let* ((points (getf block :text))
                          (points-length (length points))
                          (block-start consumed)
                          (block-end (+ block-start points-length))
                          (head-end (min points-length (max 0 (- removed-start block-start))))
                          (tail-start (min points-length (max 0 (- removed-end block-start))))
                          (intersects (and (< block-start removed-end)
                                           (> block-end removed-start)))
                          (marker (if (and intersects (not marker-inserted))
                                      +prune-marker+
                                      ""))
                          (text (concatenate 'string
                                             (subseq points 0 head-end)
                                             marker
                                             (subseq points tail-start))))
                     (when (plusp (length marker))
                       (setf marker-inserted t))
                     (when (plusp (length text))
                       (setf pruned
                             (nconc pruned (list (%with-field block :text text)))))
                     (setf consumed block-end))))
      (unless marker-inserted
        (error 'span-not-located-error))
      (let ((chars-after (tool-result-pruner-measure-content pruner (coerce pruned 'vector))))
        (when (or (> chars-after (config-threshold-chars (%config pruner)))
                  (>= chars-after total))
          (error 'not-smaller-error)))
      (coerce pruned 'vector))))

;;; ---------------------------------------------------------------------------
;;; The session transaction
;;; ---------------------------------------------------------------------------

(defun %estimate (pruner message)
  "Price MESSAGE with the pruner's estimator, refusing when none was given."
  (let ((estimator (tool-result-pruner-estimate-message pruner)))
    (unless estimator
      (error 'missing-estimator-error))
    (funcall estimator message)))

(defun tool-result-pruner-prune-session (pruner session)
  "Prune every over-budget tool result from one stable current-surface snapshot.

Answers `(:PRUNED entries :CHARS-REMOVED n)', where ENTRIES are in the snapshotted
surface order.  Signals when the session rejects a replacement; replacements
committed earlier in the pass remain durable, which is the original's own
contract."
  (let ((candidates '()))
    (loop for seq across (copy-seq (surface-manager-nodes (session-surface session)))
          do (let ((event (session-at session seq :decode nil)))
               (when (and event (eq (event-type event) :tool/result))
                 (setf candidates (nconc candidates (list (cons seq event)))))))
    (let ((pruned '())
          (chars-removed 0))
      (dolist (candidate candidates)
        (let* ((seq (car candidate))
               (event (cdr candidate))
               ;; A V4 tool result is its own `:tool' message: the result's blocks
               ;; are the message's content, not a `tool-result' wrapper's
               ;; `:content'.  The V3 wrapper never reaches this reader.
               (original (session-derive-event-message session event))
               (content (tool-result-pruner-prune-content
                         pruner (getf original :content))))
          ;; A result within budget contributes nothing and the pass moves on.
          (when content
            (let* ((chars-before (tool-result-pruner-measure-content
                                  pruner (getf original :content)))
                   (chars-after (tool-result-pruner-measure-content pruner content))
                   (message (freeze-message
                             (%with-field original :content content)))
                   (data (event-data event)))
              ;; Shadow-price protocol: the metering event and its replacement are
              ;; appended synchronously adjacent, so a pure consumer subtracts the
              ;; shadowed node's price without retaining per-node state.
              (session-append session :compaction/prune
                              (list :shadowed-range (list :start seq :end seq)
                                    :shadowed-seqs (vector seq)
                                    :shadowed-token-count (%estimate pruner original)))
              (let ((replacement (session-append session :tool/result
                                                 (%with-field data :message message)
                                                 :surface-op (make-replace-surface-op seq seq)
                                                 :source-event-seqs (vector seq))))
                (setf pruned
                      (nconc pruned
                             (list (list :original-seq seq
                                         :replacement-seq (event-seq replacement)
                                         :call-id (getf (getf (getf data :message) :source)
                                                        :call-id)
                                         :chars-before chars-before
                                         :chars-after chars-after))))
                (incf chars-removed (- chars-before chars-after)))))))
      (list :pruned (coerce pruned 'vector) :chars-removed chars-removed))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's `pruneSession' is a plain function over these two
;;; accessors.  Specializing them here makes the legacy operation work on the
;;; object the tree provides under the shared service name, so a consumer that
;;; still imports the legacy function (EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC's
;;; optional pruner seam does) keeps working unchanged while the row is swapped.
;;; Native consumers call the functions above instead; both spellings see the
;;; same state.

(defmethod eikonal.harness.compaction.compaction-tool-result-pruner:tool-result-pruner-estimate-message
    ((pruner tool-result-pruner))
  (tool-result-pruner-estimate-message pruner))

(defmethod eikonal.harness.compaction.compaction-tool-result-pruner::%config
    ((pruner tool-result-pruner))
  (%config pruner))
