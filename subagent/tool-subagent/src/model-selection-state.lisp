;;;; model-selection-state.lisp --- durable per-session state for the opt-in
;;;;
;;;; Port of `tool-subagent/src/model-selection-state.ts'.
;;;;
;;;; One projection unit carries the exact routes a Session's delegation
;;;; definition may select explicitly.  The policy is written once, before the
;;;; definition can reach a model request, and read back by the same fold, so a
;;;; resumed Session keeps the authority its first request was made under.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The event type is a keyword, and the port already knows it
;;;;     `session.append('subagent/model-selection-policy', …)' is
;;;;     SESSION-APPEND with `:SUBAGENT/MODEL-SELECTION-POLICY'; the type is in
;;;;     the port's known-event vocabulary, which is the hand-written stand-in for
;;;;     upstream's generated persistence catalog.
;;;;
;;;;   The payload member is this port's spelling
;;;;     `{allowedModels}' is `(:ALLOWED-MODELS …)', which the log writer spells
;;;;     `allowed-models'.  The port reads only logs it wrote (see
;;;;     eikonal.harness.session.session-persistence-jsonl/format.lisp).
;;;;
;;;;   State is the route array itself, or the NULL sentinel
;;;;     `stateOf(session, key)' answers `AllowedModelRoute[] | null'; this port
;;;;     spells JSON null as the symbol CL:NULL, so an unset policy is that
;;;;     sentinel and a live one is the vector of routes.

(in-package #:eikonal.harness.subagent.tool-subagent)

(alexandria:define-constant +model-selection-policy-key+ "subagentModelSelectionPolicy"
  :test #'equalp
  :documentation "The projection key this unit registers and answers under.

It stays the original's string: the key is the object key a wire snapshot and a
durable checkpoint row carry.")

(alexandria:define-constant +model-selection-policy-state-version+ 1
  :test #'equalp
  :documentation "The policy fold's persisted-cache invalidation version.")

(defparameter +model-selection-policy-state-schema+
  (schemastery:schema-union
   (list (schemastery:schema-const 'cl:null)
         (schemastery:schema-min (schemastery:schema-array +allowed-model-route-schema+) 1)))
  "The policy fold's state: an exact-route array of at least one route, or NULL.

A stated empty array is refused rather than read as `no policy': the fold that
wrote it meant to authorize something, and a runtime that read it as the
fixed-route definition would silently drop the authority it was given.")

(defun %model-selection-policy-apply (policy event)
  "The policy fold's transition for one committed EVENT, first write wins.

A Session's authority is established once, before its definition can reach a
model request; a later event cannot widen or replace it, so every event after the
first answer the state unchanged."
  (if (or (not (eq policy 'cl:null))
          (not (eq (event-type event) :subagent/model-selection-policy)))
      policy
      (let ((allowed (model-selection-policy-event-allowed-models event)))
        (assert-allowed-model-routes allowed)
        (when (zerop (length allowed))
          (error "subagent/model-selection-policy requires at least one route"))
        allowed)))

(defparameter subagent-model-selection-projection-definition
  (make-projection-definition
   :key +model-selection-policy-key+
   :state-schema +model-selection-policy-state-schema+
   :init (lambda (header inherited-event-count)
           (declare (ignore header inherited-event-count))
           'cl:null)
   :apply #'%model-selection-policy-apply
   :state-version +model-selection-policy-state-version+)
  "The durable model-selection policy projection unit.

Host-only: upstream states no `wireView', so the captured authority never reaches a
client snapshot, while the fold is still checkpointed for the next runtime.")

(defvar *model-selection-handle* nil
  "The retained reader for the model-selection policy unit.

The unit is registered once per composition, but the policy is read from request
paths that do not carry the registering fiber.  The pair is (REGISTRY . HANDLE);
a read whose registry is that same instance uses the handle, and every other read
falls back to the registry, which keeps an unregistered unit loud.")

(defun subagent-model-selection-policy (projections session)
  "Read the exact route list captured for a model-selectable definition.

PROJECTIONS is the registry that owns the policy projection and SESSION the
Session whose durable decision is read.  Answers a detached route vector, or NIL
for the fixed-route definition — which is also what an unregistered key answers,
because the two are the same refusal to the caller."
  (multiple-value-bind (state registered)
      ;; A composition that mounts no registry cannot have recorded a policy, so
      ;; the fixed route is the honest answer rather than a type error.
      (cond
        ((and *model-selection-handle*
              (eq (car *model-selection-handle*) projections))
         (values (projection-handle-state-of (cdr *model-selection-handle*) session) t))
        ((null projections) (values nil nil))
        (t (session-projection-registry-state-of projections session
                                                 +model-selection-policy-key+)))
    (when (and registered state (not (eq state 'cl:null)))
      (map 'vector #'copy-list state))))

(defun record-subagent-model-selection (projections session allowed-models)
  "Append the route policy once, before its definition can reach a model request.

A Session that already carries a policy keeps it: the first write is the authority
its definition was built under, and a later settings change must not widen it."
  (unless (subagent-model-selection-policy projections session)
    (session-append session :subagent/model-selection-policy
                    (list :allowed-models (map 'vector #'copy-list allowed-models)))))
