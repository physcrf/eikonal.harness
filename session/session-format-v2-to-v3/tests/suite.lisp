;;;; suite.lisp --- the suite, its shared helpers, and its entry point
;;;;
;;;; Port of the eight released v2-to-v3 spec files to FiveAM, together with the
;;;; harness the original builds from `createSessionFormatCatalog'.  Each case
;;;; builds physical rows or logical artifacts as plists — the same shape the
;;;; released JSON decoder hands the codec — and checks either the decoded or
;;;; migrated artifact or the error a codec, validator, or migration reports.
;;;;
;;;; One harness substitution.  The original's specs restore through a compiled
;;;; catalog over the v0, v1, v2, and v3 codecs and the three adjacent
;;;; migrations, but the sibling v0-to-v1 migration is not ported in this repo,
;;;; and a chain demands every adjacent edge, so no catalog reaching v3 can be
;;;; built.  A v2 source only ever needs the v2->v3 edge, so the harnesses below
;;;; drive that stage directly: RESTORE-V2-PHYSICAL decodes released-v2 physical
;;;; rows with the released-v2 codec and feeds them to the v2->v3 stage, then
;;;; validates the target with RESTORE-RELEASED-V3-ARTIFACT, which is exactly
;;;; what the catalog did as `restoreCurrent'.  Cases that drive the v0 or v1
;;;; codecs — the historical-generation routes in `content-admission.spec',
;;;; `migration.spec', and `combined-migration.spec' — are not expressible and
;;;; are stated in the file headers.
;;;;
;;;; A second substitution.  `emitEvent'/'emitRun' are generic functions of the
;;;; seam, so the one-link context a decoder emits into is a structure here
;;;; rather than a compiled chain link.

(in-package #:dsh.session.session-format-v2-to-v3/tests)

(def-suite v2-to-v3-suite
  :description "Released v2-to-v3 physical codec, logical validator, and migration.")

(in-suite v2-to-v3-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, object entry order disregarded."
  (deep-equal-json a b))

(defun raised-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun raised-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun event-types (artifact)
  "The event types of ARTIFACT, as a vector."
  (map 'vector (lambda (event) (getf event :type)) (getf artifact :events)))

(defun systems (artifact)
  "The `system/message' events of ARTIFACT, as a vector."
  (remove-if-not (lambda (event) (eq (getf event :type) :system/message))
                 (getf artifact :events)))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun event (type seq time data &rest extra)
  "One logical event carrying EXTRA members as a plist."
  (append (list :type type :seq seq :time time :data data) extra))

(defun dense (events)
  "EVENTS with each event's sequence number replaced by its position."
  (coerce (loop for event in events
                for seq from 0
                collect (let ((copy (copy-list event)))
                          (setf (getf copy :seq) seq)
                          copy))
          'vector))

(defun artifact (header inherited-count events)
  "One detached artifact."
  (list :header header
        :inherited-event-count inherited-count
        :events (coerce events 'vector)))

(defun v2-header (&key (id "session") (created-at 1) (seeded nil) (parent nil) (agent-preset nil))
  "One released-v2 logical header."
  (append (list :version 2 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)
          (when agent-preset (list :agent-preset agent-preset))))

(defun v3-header (&key (id "session") (created-at 1) (seeded nil) (parent nil) (agent-preset nil))
  "One released-v3 logical header."
  (append (list :version 3 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)
          (when agent-preset (list :agent-preset agent-preset))))

(defun physical-v2-header (&key (id "session") (created-at 1) (seeded nil) (parent nil))
  "One released-v2 physical header."
  (append (list :type :session :version 2 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)))

(defun physical-v3-header (&key (id "session") (created-at 1) (seeded nil) (parent nil))
  "One released-v3 physical header."
  (append (list :type :session :version 3 :id id :created-at created-at)
          (when parent (list :parent-session parent))
          (list :is-seeded seeded :delegation-depth 0)))

(defun dropped (thunk)
  "Call THUNK and answer the error message it signalled, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

;;; ---------------------------------------------------------------------------
;;; Driving the v2-to-v3 stage
;;; ---------------------------------------------------------------------------

(defun start-stage (source-header inherited-count &key (source-kind :decoded))
  "One compiled v2-to-v3 stage and the target header it accounts for."
  (let* ((target (funcall (session-format-migration-migrate-header session-format-v2-to-v3)
                          source-header))
         (stage (funcall (session-format-migration-create-stage session-format-v2-to-v3)
                         (list :source-header source-header
                               :target-header target
                               :source-inherited-event-count inherited-count
                               :source-kind source-kind))))
    (list :header target :stage stage)))

(defun run-stage (source-header inherited-count events &key (source-kind :decoded))
  "Feed EVENTS through the v2-to-v3 stage and answer the raw target artifact."
  (let* ((started (start-stage source-header inherited-count :source-kind source-kind))
         (collector (make-session-format-event-collector))
         (stage (getf started :stage)))
    (loop for event across (coerce events 'vector)
          do (funcall (session-format-migration-stage-transform-event stage) event collector))
    (list :header (getf started :header)
          :inherited-event-count (funcall (session-format-migration-stage-finish stage) collector)
          :events (session-format-event-collector-values collector))))

(defun known-of (types)
  "A vocabulary predicate admitting TYPES."
  (lambda (type) (and (member type types :test #'eq) t)))

(defun restore (value &optional known)
  "Validate VALUE as a detached v3 artifact."
  (restore-released-v3-artifact value known))

(defun migrate (events source-header inherited-count &key known (source-kind :decoded))
  "Run the v2-to-v3 stage over EVENTS and validate the target artifact."
  (let ((target (run-stage source-header inherited-count events :source-kind source-kind)))
    (restore-released-v3-artifact target known)
    target))

;;; ---------------------------------------------------------------------------
;;; One compiled link, so a released-v2 decoder can emit into the stage
;;; ---------------------------------------------------------------------------

(defstruct (stage-link (:constructor make-stage-link (stage output)))
  "One migration link: a stage and the context it emits into."
  stage output)

(defmethod emit-event ((link stage-link) event)
  "Transform one source event through LINK's stage."
  (funcall (session-format-migration-stage-transform-event (stage-link-stage link))
           event (stage-link-output link)))

(defmethod emit-run ((link stage-link) run)
  "Transform one compact source run through LINK's stage."
  (funcall (session-format-migration-stage-transform-run (stage-link-stage link))
           run (stage-link-output link)))

(defun restore-v2-physical (physical-header rows &key (source-kind :decoded) known (recovery :strict))
  "Decode released-v2 physical ROWS and migrate them to a validated v3 artifact."
  (let* ((decoder (funcall (session-format-codec-create-decoder released-v2-session-format-codec)
                           physical-header recovery))
         (started (start-stage (session-format-artifact-decoder-header decoder)
                               (session-format-artifact-decoder-header-inherited-event-count decoder)
                               :source-kind source-kind))
         (stage (getf started :stage))
         (collector (make-session-format-event-collector))
         (link (make-stage-link stage collector)))
    (loop for row across (coerce rows 'vector)
          do (funcall (session-format-artifact-decoder-decode-row decoder) row link))
    (let ((value (list :header (getf started :header)
                       :inherited-event-count
                       (funcall (session-format-migration-stage-finish stage) collector)
                       :events (session-format-event-collector-values collector))))
      (restore-released-v3-artifact value known)
      value)))

;;; ---------------------------------------------------------------------------
;;; Driving the v3 codec directly
;;; ---------------------------------------------------------------------------

(defun encode-v3 (event)
  "One logical v3 event as its physical row."
  (funcall (session-format-current-encoder-encode-event released-v3-session-format-encoder)
           event))

(defun encode-v3-header (header inherited-count)
  "One logical v3 header as its physical record."
  (funcall (session-format-current-encoder-encode-header released-v3-session-format-encoder)
           header inherited-count))

(defun v3-decoder (physical-header recovery)
  "One released-v3 row decoder, exposed so a case can interleave rows and throws."
  (funcall (session-format-codec-create-decoder released-v3-session-format-codec)
           physical-header recovery))

(defun decoder-row (decoder row collector)
  "Feed one row to DECODER."
  (funcall (session-format-artifact-decoder-decode-row decoder) row collector))

(defun decoder-finish (decoder collector)
  "Finish DECODER and answer its inherited cut."
  (funcall (session-format-artifact-decoder-finish decoder) collector))

(defun decode-v3 (physical-header rows &key (recovery :strict) known (restore-p nil))
  "Decode released-v3 physical ROWS into a detached artifact."
  (let* ((decoder (funcall (session-format-codec-create-decoder released-v3-session-format-codec)
                           physical-header recovery))
         (collector (make-session-format-event-collector)))
    (loop for row across (coerce rows 'vector)
          do (funcall (session-format-artifact-decoder-decode-row decoder) row collector))
    (let ((value (list :header (session-format-artifact-decoder-header decoder)
                       :inherited-event-count
                       (funcall (session-format-artifact-decoder-finish decoder) collector)
                       :events (session-format-event-collector-values collector))))
      (when restore-p (restore-released-v3-artifact value known))
      value)))

(defun reopen (value &optional known)
  "Encode VALUE through the v3 encoder and decode it back through the v3 codec."
  (decode-v3 (encode-v3-header (getf value :header) (getf value :inherited-event-count))
             (map 'vector #'encode-v3 (getf value :events))
             :known known :restore-p t))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'v2-to-v3-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: released v2-to-v3 Session format port~%" passed)
    (unless passed
      (error "The released v2-to-v3 Session format test suite failed."))
    passed))