;;;; vocabulary.lisp --- the shapes crossing the compaction seam
;;;;
;;;; Port of `compaction/src/types.ts'.  The original is a module of types: the
;;;; `compaction/*' session events (a declaration merge), the trigger union, the
;;;; manual-failure union, and the `CompactionResult' interface.  Almost none of
;;;; that is a thing with behavior, so the shapes are recorded on the readers
;;;; below and in this header, and only the two closed unions get predicates.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   one agent context           (:session SESSION
;;;;                                 :options (:provider TEXT :model TEXT))
;;;;   one manual agent context    the same, plus :run-maintenance FN
;;;;   one trigger                 one of :pressure :context-overflow
;;;;   one compaction result       (:compaction-id TEXT [:source-command-id TEXT]
;;;;                                 :start-seq N :summary-seq N :end-seq N
;;;;                                 :summary BLOCKS
;;;;                                 :shadowed-range (:start N :end N)
;;;;                                 :shadowed-seqs SEQS
;;;;                                 :shadowed-token-count N)
;;;;   one `compaction/start'      (:compaction-id TEXT [:source-command-id TEXT]
;;;;                                 :turn N|NULL)
;;;;   one `compaction/summary'    (:compaction-id TEXT [:source-command-id TEXT]
;;;;                                 :summary BLOCKS
;;;;                                 :shadowed-range (:start N :end N)
;;;;                                 :shadowed-seqs SEQS :shadowed-token-count N
;;;;                                 :provider TEXT :model TEXT
;;;;                                 [:max-tokens N] [:usage USAGE]
;;;;                                 [:raw-output BLOCKS] [:llm-stream-call T])
;;;;   one `compaction/end'        (:compaction-id TEXT [:source-command-id TEXT]
;;;;                                 :turn N|NULL [:error TEXT])
;;;;   one `compaction/prune'      (:shadowed-range (:start N :end N)
;;;;                                 :shadowed-seqs SEQS :shadowed-token-count N)
;;;;
;;;; The four `compaction/*' events are log-only: unlike a surface event they
;;;; enter no ordered surface, and the surface replacement of a summarizing
;;;; compaction is the immediately following `user/message' whose source is a
;;;; checkpoint (see CHECKPOINT.LISP).  `compaction/summary' and
;;;; `compaction/prune' state the shadow price of the replacement that follows
;;;; them, which is the shared shadow-price protocol.  The event names themselves
;;;; are registered in EIKONAL.HARNESS.CORE.SESSION's `+KNOWN-SESSION-EVENT-TYPES+', which is
;;;; where a declaration merge lands in this port.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The closed unions are keyword lists with predicates
;;;;     `CompactionTrigger' and `ManualCompactionErrorCode' are string unions
;;;;     upstream, so `member' can validate by EQL here — the reading
;;;;     EIKONAL.HARNESS.JOBS.JOBS's vocabulary takes for its own unions.
;;;;   The result shape is a plist with named readers
;;;;     `CompactionResult' is a shape of plain data.  A plist carries the same
;;;;     shape, so each member has a reader here in place of the original's
;;;;     property read; keyword keys rather than the wire's camelCase strings,
;;;;     because nothing serializes a result as JSON.
;;;;   The context interfaces stay structural
;;;;     `CompactionAgentContext' and `ManualCompactAgentContext' name the
;;;;     minimum the seam needs from an agent — a session and routing options —
;;;;     so a backend depends on no agent package.  They are plists a caller
;;;;     builds, documented above rather than spelled as classes.

(in-package #:eikonal.harness.compaction.compaction)

;;; ---------------------------------------------------------------------------
;;; Closed vocabularies
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +compaction-triggers+ '(:pressure :context-overflow)
  :test #'equalp
  :documentation "Every reason automatic policy asks a backend to consider compaction.

`:pressure' is the normal threshold and `:context-overflow' a provider-confirmed
overflow, which may force a useful balanced reduction even below the threshold.
A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.HARNESS.JOBS.JOBS's vocabularies
are.")

(alexandria:define-constant +manual-compaction-error-codes+ '(:busy :cancelled :changed :summary :commit :persistence)
  :test #'equalp
  :documentation "Every expected failure class of an explicit idle-session compaction.

`:busy' may originate from any compaction entry path, because the shared durable
lock assertions throw it from automatic compaction too; the rest are specific to
a manual request — agent cancellation, a changed span, summarization or shrink,
the commit stage, and persistence.")

(defun compaction-trigger-p (trigger)
  "Whether TRIGGER is one of +COMPACTION-TRIGGERS+."
  (and (member trigger +compaction-triggers+) t))

(defun manual-compaction-error-code-p (code)
  "Whether CODE is one of +MANUAL-COMPACTION-ERROR-CODES+."
  (and (member code +manual-compaction-error-codes+) t))

;;; ---------------------------------------------------------------------------
;;; One compaction result
;;; ---------------------------------------------------------------------------
;;; The seqs and the shadowed range are surface positions, not a numeric
;;; interval: after a prior replacement lands a fresh high-seq node at an older
;;; range's position, `start-seq' can be greater than `end-seq'.
;;; SHADOWED-SEQS is the authoritative set of shadowed nodes, in surface order.

(defun compaction-result-compaction-id (result)
  "The identity shared by RESULT's complete durable lifecycle."
  (getf result :compaction-id))

(defun compaction-result-source-command-id (result)
  "The human command that initiated RESULT, or NIL when it was automatic."
  (getf result :source-command-id))

(defun compaction-result-start-seq (result)
  "The seq of the `compaction/start' RESULT appended."
  (getf result :start-seq))

(defun compaction-result-summary-seq (result)
  "The seq of the `compaction/summary' RESULT appended."
  (getf result :summary-seq))

(defun compaction-result-end-seq (result)
  "The seq of the `compaction/end' RESULT appended."
  (getf result :end-seq))

(defun compaction-result-summary (result)
  "The summary content blocks RESULT's backend produced."
  (getf result :summary))

(defun compaction-result-shadowed-range (result)
  "RESULT's shadowed surface-boundary pair, `(:START N :END N)'."
  (getf result :shadowed-range))

(defun compaction-result-shadowed-seqs (result)
  "The seqs of every shadowed surface node RESULT replaced, in surface order."
  (getf result :shadowed-seqs))

(defun compaction-result-shadowed-token-count (result)
  "The estimated token count of RESULT's shadowed content."
  (getf result :shadowed-token-count))
