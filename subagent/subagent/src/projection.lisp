;;;; projection.lisp --- subagent identity and active-turn timing folds
;;;;
;;;; Port of `packages/subagent/subagent/src/projection.ts'.
;;;;
;;;; Two pure session projections.  The timing fold turns turn boundaries into
;;;; milliseconds of active work, cut around the child's own durable descriptor;
;;;; the identity fold reads mode and label from that descriptor, last wins.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The state is a plist, and every declared member is always present
;;;;     The original's `TimingState'/'IdentityState' omit `active',
;;;;     `pendingTurnStart', and `identity' when they have no value, which is
;;;;     `undefined'.  A Common Lisp plist has no absent key with a value; this
;;;;     port states every key and spells "no value" with NIL (for the timing
;;;;     fold's own bookkeeping) or with CL:NULL (for the identity value, whose
;;;;     no-value wire form the original deliberately made serializable).  The
;;;;     fold reads both through GETF, and each writer below writes the complete
;;;;     key set so a restored state always matches the declared shape.
;;;;
;;;;   The state schemas are SCHEMASTERY objects
;;;;     The originals were zod objects; the port's state schemas are
;;;;     SCHEMASTERY schemas, called as `(funcall schema value)', as the
;;;;     `agent-loop' inbox projection is.
;;;;
;;;;   The wire views state a permissive schema
;;;;     The original's view schemas are discriminated unions over a `mode'
;;;;     literal, which SCHEMASTERY spells with `SCHEMA-UNION' and `SCHEMA-CONST';
;;;;     the value this fold serves has already survived the fold and the
;;;;     registry's own JSON walk, so the port states SCHEMA-ANY rather than
;;;;     re-spelling a union it cannot express with the same optional-member
;;;;     semantics.
;;;;
;;;;   `descriptorIdentity' still swallows a malformed descriptor
;;;;     The original wraps `foldSubagentDescriptor' in a `try' because a
;;;;     projection fold must never throw; the port keeps the same containment
;;;;     with `handler-case' and folds damage to no value.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; Active-turn timing
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-timing-state-version+ 2
  :test #'equalp
  :documentation "The timing fold's persisted-cache invalidation version.")

(defparameter +subagent-timing-state-schema+
  (schemastery:schema-object
   (list :settled-ms (schemastery:schema-any)
         :active (schemastery:schema-any)
         :pending-turn-start (schemastery:schema-any)
         :descriptor-seen (schemastery:schema-any)))
  "The timing fold state, whose four members are always present.")

(defun make-timing-state (&key (settled-ms 0) active pending-turn-start (descriptor-seen nil))
  "Build one complete timing fold state.

SETTLED-MS is the accumulated post-descriptor milliseconds, ACTIVE the currently
open interval `(:since N :through N)' or NIL, PENDING-TURN-START the latest
pre-descriptor turn start or NIL, and DESCRIPTOR-SEEN whether this logical log
has crossed the child's own descriptor."
  (list :settled-ms settled-ms
        :active active
        :pending-turn-start pending-turn-start
        :descriptor-seen descriptor-seen))

(defun timing-state-settled-ms (state)
  "STATE's accumulated post-descriptor milliseconds."
  (getf state :settled-ms))

(defun timing-state-active (state)
  "STATE's open interval `(:since N :through N)', or NIL when none is open."
  (getf state :active))

(defun timing-state-pending-turn-start (state)
  "STATE's latest pre-descriptor turn start, or NIL."
  (getf state :pending-turn-start))

(defun timing-state-descriptor-seen-p (state)
  "Whether STATE's logical log has crossed the child's own descriptor."
  (getf state :descriptor-seen))

(defun %timing-apply (state event)
  "The timing fold's transition for one committed EVENT.

A fork seed may contain an ancestor descriptor and completed turns, so every
descriptor resets the accumulated state; the final reset is the child's
authoritative timing origin.  An event the fold does not care about answers the
same STATE reference, which is what makes an unchanged reference cheap."
  (let ((type (event-type event))
        (time (event-time event))
        (settled (timing-state-settled-ms state))
        (active (timing-state-active state))
        (pending (timing-state-pending-turn-start state))
        (seen (timing-state-descriptor-seen-p state)))
    (cond
      ((eq type :turn/start)
       (if seen
           (make-timing-state :settled-ms settled
                              :active (list :since time :through time)
                              :pending-turn-start pending
                              :descriptor-seen t)
           (make-timing-state :settled-ms settled
                              :active active
                              :pending-turn-start time
                              :descriptor-seen seen)))
      ((eq type :subagent/descriptor)
       (let ((since (or (getf active :since) pending)))
         (make-timing-state :settled-ms 0
                            :active (when since (list :since since :through time))
                            :pending-turn-start nil
                            :descriptor-seen t)))
      ((eq type :turn/end)
       (cond
         ((not seen)
          (if (null pending) state
              (make-timing-state :settled-ms settled :active active
                                 :pending-turn-start nil :descriptor-seen nil)))
         ((null active) state)
         (t (make-timing-state
             :settled-ms (+ settled (max 0 (- time (getf active :since))))
             :active nil
             :pending-turn-start pending
             :descriptor-seen t))))
      ((null active) state)
      (t (make-timing-state :settled-ms settled
                            :active (list :since (getf active :since) :through time)
                            :pending-turn-start pending
                            :descriptor-seen seen)))))

(defun %timing-view (state)
  "STATE's client value: the accumulated milliseconds, plus the open interval."
  (list* :settled-ms (timing-state-settled-ms state)
         (when (timing-state-active state)
           (list :active (timing-state-active state)))))

(defparameter subagent-timing-projection-definition
  (make-projection-definition
   :key "subagentTiming"
   :state-schema +subagent-timing-state-schema+
   :init (lambda (header inherited-event-count)
           (declare (ignore header inherited-event-count))
           (make-timing-state))
   :apply #'%timing-apply
   :wire-view-schema (schemastery:schema-any)
   :wire-view #'%timing-view
   :state-version +subagent-timing-state-version+)
  "The active-turn timing projection unit.")

;;; ---------------------------------------------------------------------------
;;; Identity
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-identity-state-version+ 2
  :test #'equalp
  :documentation "The identity fold's persisted-cache invalidation version, bumped when the
identity gained its `seq' member: an older checkpoint row would replay into a
value the schema rejects, so it must refold instead.")

(defparameter +subagent-identity-state-schema+
  (schemastery:schema-object (list :identity (schemastery:schema-any)))
  "The identity fold state: one always-present `:identity' member.")

(defun make-identity-state (&key identity)
  "Build one identity fold state holding IDENTITY, or CL:NULL when none is valid."
  (list :identity identity))

(defun identity-state-identity (state)
  "STATE's identity value, or CL:NULL when no valid descriptor established one."
  (getf state :identity))

(defun descriptor-identity (event)
  "Interpret one `subagent/descriptor' EVENT's identity, or NIL when untrusted.

Only a malformed current-version payload throws in descriptor parsing; a
projection fold must never throw, so damage folds to no value."
  (let ((descriptor (handler-case (fold-subagent-descriptor (list event))
                      (error () nil))))
    (when descriptor
      (if (eq (subagent-descriptor-mode descriptor) :one-shot)
          (list* :mode :one-shot
                 :seq (event-seq event)
                 (when (subagent-descriptor-label-p descriptor)
                   (list :label (subagent-descriptor-label descriptor))))
          (list :mode :continuable
                :label (subagent-descriptor-label descriptor)
                :seq (event-seq event))))))

(defun %identity-apply (state event)
  "The identity fold's transition for one committed EVENT, last wins.

A fork seed may replay an ancestor's descriptor, and the child's own descriptor
must override it.  A malformed or unknown-version payload resets to the `null'
sentinel instead of throwing, so a fork of a healthy ancestor never inherits an
identity its own descriptor failed to establish."
  (if (eq (event-type event) :subagent/descriptor)
      (make-identity-state :identity (or (descriptor-identity event) 'cl:null))
      state))

(defun %identity-view (state)
  "STATE's client value: the identity, or the serializable NULL sentinel."
  (or (identity-state-identity state) 'cl:null))

(defparameter subagent-identity-projection-definition
  (make-projection-definition
   :key "subagent"
   :state-schema +subagent-identity-state-schema+
   :init (lambda (header inherited-event-count)
           (declare (ignore header inherited-event-count))
           (make-identity-state :identity 'cl:null))
   :apply #'%identity-apply
   :wire-view-schema (schemastery:schema-any)
   :wire-view #'%identity-view
   :state-version +subagent-identity-state-version+)
  "The descriptor-backed identity projection unit.")
