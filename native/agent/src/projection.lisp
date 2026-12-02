;;;; projection.lisp --- the host fold of agent turn and step boundaries
;;;;
;;;; Port of `packages/core/agent/src/projection.ts'.  The unit lived in
;;;; `core/agent-loop' until the rc.3 pass: an AgentRegistry now owns the turn
;;;; and step state it hands out, so the fold belongs to the registry that reads
;;;; it rather than to the driver that writes the events.
;;;;
;;;; Differences from the original: none in the fold.  The definition is a
;;;; parameter here where upstream exports a constant; both are handed to
;;;; SESSION-PROJECTIONS-REGISTRY-REGISTER, and the constant's name is the one
;;;; the tests already import.

(in-package #:eikonal.harness.native.agent)

(defun %nullable-natural-schema ()
  "Schema accepting a non-negative integer or NIL.

The original states `.nullable()' on the two sequence-number fields; schemastery
has no nullable builder, so the union spells the same two members.  This matters:
an unopened boundary holds NIL, and a schema that refused it would reject the
projection's own initial state on the first snapshot."
  (schemastery:schema-union
   (list (schemastery:schema-natural)
         (schemastery:schema-const nil))))

(defparameter +turn-boundary-state-schema+
  (schemastery:schema-object
   (list :open-turn-start-seq (%nullable-natural-schema)
         :last-step-start-seq (%nullable-natural-schema)
         :last-step-boundary (schemastery:schema-any)
         :last-turn (schemastery:schema-natural)))
  "The host projection's state: the open turn, the last step, and the last turn.

An unopened boundary is NIL, which the two nullable fields admit; a negative or
fractional sequence number is refused.")

(defun %turn-boundary-apply (state event)
  "The host fold: the open turn and the last step boundary STATE has reached."
  (let ((seq (event-seq event)))
    (case (event-type event)
      (:turn/start
       (list :open-turn-start-seq seq
             :last-step-start-seq (getf state :last-step-start-seq)
             :last-step-boundary (getf state :last-step-boundary)
             :last-turn (turn-start-event-turn event)))
      (:turn/end
       (list :open-turn-start-seq nil
             :last-step-start-seq (getf state :last-step-start-seq)
             :last-step-boundary (getf state :last-step-boundary)
             :last-turn (getf state :last-turn)))
      (:step/start
       (list :open-turn-start-seq (getf state :open-turn-start-seq)
             :last-step-start-seq seq
             :last-step-boundary (list :kind :start :seq seq)
             :last-turn (getf state :last-turn)))
      (:step/end
       (list :open-turn-start-seq (getf state :open-turn-start-seq)
             :last-step-start-seq (getf state :last-step-start-seq)
             :last-step-boundary (list :kind :end :seq seq)
             :last-turn (getf state :last-turn)))
      (otherwise state))))

(defparameter +turn-boundary-projection-definition+
  (make-projection-definition
   :key "turnBoundary"
   :state-schema +turn-boundary-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :open-turn-start-seq nil
                 :last-step-start-seq nil
                 :last-step-boundary nil
                 :last-turn 0))
   :apply #'%turn-boundary-apply
   ;; The wire value is the fold state itself, as the inbox projection's is:
   ;; every field is a sequence number, a keyword-tagged boundary, or NIL.
   :wire-view-schema +turn-boundary-state-schema+
   :wire-view #'identity
   :state-version 2)
  "The host projection of agent turn and step boundaries.

A resumed session reads its last turn from here, so the state version is what
tells a stored log whether its boundary was folded the same way.")
