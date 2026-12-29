;;;; v5-migration.lisp --- the native v4-to-v5 edge
;;;;
;;;; Upstream dsh stops at v4; v5 is the first native generation.  The edge is
;;;; deliberately tiny: the header version moves, every event row passes through
;;;; unchanged, and the inherited cut keeps its source position.  What the edge
;;;; must still enforce is the one thing a passthrough could silently forget:
;;;; a delivery-accepted marker written for the target generation would become
;;;; inert in v5, so a v4 source carrying one is refused here, while the active
;;;; v4 markers are validated and their foreign-Session ownership is checked.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Not a port
;;;;     There is no upstream v4-to-v5 package.  This file follows the shape of
;;;;     the v3-to-v4 edge so the catalog chain treats it identically, but the
;;;;     semantics are native.  The v3-to-v4 system hosts it because the catalog
;;;;     value lives in the same system and would otherwise need a new layer.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defun migrate-v4-header (header)
  "Bump one validated released-v4 header to v5."
  (assert-released-v4-header header)
  (let ((copy (copy-list header)))
    (setf (getf copy :version) 5)
    copy))

;;; ---------------------------------------------------------------------------
;;; The stage state
;;; ---------------------------------------------------------------------------

(defstruct (v4-to-v5-state (:constructor %make-v4-to-v5-state (input)))
  "The mutable state one v4-to-v5 stage carries."
  input
  cut
  source-cut
  (next-seq 0)
  (time 0)
  (foreign-delivery-seq nil))

(defun %v4-to-v5-source-header (state)
  (%field (v4-to-v5-state-input state) :source-header))

(defun %v4-to-v5-observe-inherited-marker (state event target-seq)
  "Record an inherited marker's target cut, refusing it on an unseeded source."
  (when (and (eq (%field event :type) :session/end-seed)
             (let ((data (%field event :data)))
               (and (is-session-format-json-object data)
                    (eq (%field data :inherited) t))))
    (unless (eq (%field (%v4-to-v5-source-header state) :is-seeded) t)
      (error 'session-format-error
             :message "unseeded format v4 Session contains an inherited end-seed marker"))
    (setf (v4-to-v5-state-source-cut state) (%field event :seq)
          (v4-to-v5-state-cut state) target-seq)))

(defun %v4-to-v5-observe-delivery (state event)
  "Validate a v4 delivery marker and refuse one that claims the target format."
  (when (eq (%field event :type) :session-log-deepseek/delivery-accepted)
    (let ((data (%field event :data)))
      (when (and (is-session-format-json-object data)
                 (eql (%field data :session-format-version) 5))
        (error 'session-format-unsupported-migration-error
               :message "format v4 delivery marker claims target format v5")))
    (let ((delivery (validate-delivery-accepted event 4)))
      (when (and delivery
                 (not (equal delivery (%field (%v4-to-v5-source-header state) :id))))
        (setf (v4-to-v5-state-foreign-delivery-seq state) (%field event :seq))))))

(defun transform-v4-event (state event context)
  "Pass one released V4 EVENT through unchanged, tracking its inherited cut."
  (unless (eql (%field event :seq) (v4-to-v5-state-next-seq state))
    (error 'session-format-error :message "V4 source events must be dense"))
  (let ((target-seq (v4-to-v5-state-next-seq state)))
    (incf (v4-to-v5-state-next-seq state))
    (setf (v4-to-v5-state-time state) (%field event :time))
    (%v4-to-v5-observe-inherited-marker state event target-seq)
    (%v4-to-v5-observe-delivery state event)
    (emit-event context
                (if (eql (%field event :seq) target-seq)
                    event
                    (%with-field event :seq target-seq)))))

(defun transform-v4-run (state run context)
  "Expand RUN and pass each event through the stage in order."
  (map nil (lambda (event) (transform-v4-event state event context))
       (funcall (session-format-event-run-expand run))))

(defun finish-v4-migration (state context)
  "Settle the source cut and answer the exact target inherited cut."
  (declare (ignore context))
  (let* ((input (v4-to-v5-state-input state))
         (cut (session-format-count (v4-to-v5-state-cut state)
                                    "V4 inherited event count"))
         (source-cut (session-format-count (v4-to-v5-state-source-cut state)
                                           "V4 source inherited event count"))
         (declared (%field input :source-inherited-event-count)))
    (when (and declared (not (eql source-cut declared)))
      (error 'session-format-error
             :message "format v4 inherited cut disagrees with its source marker"))
    (let ((foreign (v4-to-v5-state-foreign-delivery-seq state))
          (parent (%member-present-p (%field input :source-header) :parent-session)))
      (when (and foreign (or (not parent) (>= foreign source-cut)))
        (error 'session-format-error
               :message "current-generation delivery marker names the wrong Session")))
    cut))

;;; ---------------------------------------------------------------------------
;;; Building the stage
;;; ---------------------------------------------------------------------------

(defun make-v4-to-v5-stage (input)
  "Build the stage for one v4 source artifact."
  (assert-released-v4-header (getf input :source-header))
  (let* ((seeded (eq (%field (getf input :source-header) :is-seeded) t))
         (state (%make-v4-to-v5-state input))
         (stage (make-session-format-migration-stage
                 :header-inherited-event-count (if seeded nil 0)
                 :transform-event (lambda (event context)
                                    (transform-v4-event state event context))
                 :transform-run (lambda (run context)
                                  (transform-v4-run state run context))
                 :finish (lambda (context) (finish-v4-migration state context)))))
    (unless seeded
      (setf (v4-to-v5-state-cut state) 0
            (v4-to-v5-state-source-cut state) 0))
    (setf (v4-to-v5-state-time state) (%field (getf input :source-header) :created-at))
    stage))

;;; ---------------------------------------------------------------------------
;;; The public declaration
;;; ---------------------------------------------------------------------------

(defparameter session-format-v4-to-v5
  (define-session-format-migration
   (make-session-format-migration
    :name "@eikonal/session-format-v4-to-v5"
    :from-version 4
    :to-version 5
    :migrate-header #'migrate-v4-header
    :create-stage #'make-v4-to-v5-stage
    :validate-target-header #'assert-released-v5-header))
  "The native adjacent migration from the last dsh format to the first native one.")
