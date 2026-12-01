;;;; index.lisp --- the replay-aware token-meter service
;;;;
;;;; Port of `token-meter/src/index.ts'.  One service-wide estimator with isolated
;;;; per-session replay folds: MEASURE replays a session's durable tail into the
;;;; priced surface and the latest usage anchor, and ESTIMATE-MESSAGE prices one
;;;; message.  The three projection units are registered beside the service so a
;;;; client can read cumulative usage, occupancy, and composition.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service implements the compaction seam's generics
;;;;     Upstream `TokenMeter extends Service' and consumers reach
;;;;     `ctx.tokenMeter'.  This port's `token-meter' service class and its two
;;;;     generics live in EIKONAL.HARNESS.COMPACTION.COMPACTION-BASIC.  The native class is
;;;;     a plain NATIVE.SERVICE:SERVICE that specializes those two generics, so a
;;;;     composition provides the instance under the seam's key through the
;;;;     adapter's `:provide' mapping; it is deliberately not a subclass of the
;;;;     seam's Cordis service class.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with an `:inject' list and a `CONFIG' validator
;;;;     becomes TOKEN-METER-SERVICE.  The registration context, the projection
;;;;     registry, the optional llm runtime, and the configuration are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE validates the configuration before anything is registered, then
;;;;     installs the three units and the catch-up listener, keeping every
;;;;     disposer; DEACTIVATE runs them in reverse.
;;;;   The optional llm runtime is a constructor argument
;;;;     The original read `this.ctx.get(\'llm\')' on every measurement.  This port
;;;;     takes the instance once, as the composition's hosted rule resolves it, so
;;;;     a deployment that mounts no adapter still prices the fixed heuristic.  The
;;;;     seam name stays the tree's injection spelling; only the receiver moves.
;;;;   Per-session state is an EQ weak table, not a WeakMap
;;;;     The same lifetime: a collected session's fold is worth nothing.
;;;;   `structuredClone' plus `deepFreeze' are the measured values themselves
;;;;     The measurement is a plist of numbers, strings, and detached node
;;;;     vectors built for this call; nothing in it aliases live log state, so
;;;;     there is no second copy to take.
;;;;   `await' import of agent-presets has no counterpart here
;;;;     Upstream resolves an optional preset tree through a dynamic import; this
;;;;     port's loader has no package resolver, and the DeepSeek inventory
;;;;     contribution that used it is not ported (see log.md §4.6).

(in-package #:eikonal.harness.native.token-meter)

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +token-meter-runtime-plugin-name+ "token-meter-runtime"
  :test #'equalp
  :documentation "The module's diagnostic name, as the original's plugin name spells it.

Retained for parity with the source system's diagnostics while the row is not yet
swapped; the native service itself is named by DEFINE-SERVICE.")

(defparameter +config-schema+
  (schemastery:schema-object '())
  "The provider accepts no settings; an unknown key is refused by RESOLVE-CONFIG.")

(defun %config-key-text (key)
  "KEY as the text the refusal names."
  (if (symbolp key) (string-downcase (symbol-name key)) (princ-to-string key)))

(defun resolve-config (config)
  "Refuse any stated setting and answer the empty configuration.

Schemastery preserves untrusted loader keys on an empty object schema, so the
refusal is here rather than in the schema, which is the original's split."
  (let ((keys (loop for (key) on (if (listp config) config '()) by #'cddr collect key)))
    (when keys
      (error 'token-meter-error
             :message (format nil "TokenMeterConfig: unknown key \"~a\" (no settings are supported)"
                              (%config-key-text (first keys))))))
  '())

;;; ---------------------------------------------------------------------------
;;; The route a measurement prices
;;; ---------------------------------------------------------------------------

(defun %optional-header-equals (left right)
  "Whether two optional canonical envelopes are the same route."
  (if (or (null left) (null right))
      (eql left right)
      (header-equals left right)))

(defun %usage-tokens (usage)
  "Sum disjoint provider usage buckets without double-counting reasoning output."
  (+ (token-usage-input-tokens usage)
     (or (token-usage-cache-read-tokens usage) 0)
     (or (token-usage-cache-write-tokens usage) 0)
     (token-usage-output-tokens usage)))

;;; ---------------------------------------------------------------------------
;;; Replay state
;;; ---------------------------------------------------------------------------

(defun %state (meter session)
  "SESSION's replay fold for METER, created empty on first touch."
  (or (gethash session (%states meter))
      (setf (gethash session (%states meter))
            (list :consumed 0 :header nil :surface #() :step-start nil :anchor nil))))

(defun %offload-mark (image)
  "IMAGE with its `:offloaded' member set, replacing one that is already there.

The original spreads the object (`{...image, offloaded: true}'), which replaces the
key; appending would leave two `offloaded' pairs and the structural price strips
only the first."
  (let ((marked '())
        (found nil))
    (loop for (key value) on image by #'cddr
          do (if (eq key :offloaded)
                 (progn (setf found t)
                        (push key marked)
                        (push t marked))
                 (progn (push key marked)
                        (push value marked))))
    (unless found
      (push :offloaded marked)
      (push t marked))
    (nreverse marked)))

(defun %apply-image-offload (surface data)
  "SURFACE with the targets DATA names marked offloaded."
  (let ((indexes (make-hash-table :test #'eql)))
    (loop for target across (getf data :targets)
          do (let ((set (make-hash-table :test #'eql)))
               (loop for index across (getf target :image-indexes)
                     do (setf (gethash index set) t))
               (setf (gethash (getf target :seq) indexes) set)))
    (let ((out (make-array (length surface))))
      (loop for position from 0 below (length surface)
            for node = (aref surface position)
            do (let ((set (gethash (meter-surface-node-seq node) indexes)))
                 (setf (aref out position)
                       (if (null set)
                           node
                           (let* ((images (meter-surface-node-images node))
                                  (marked (make-array (length images))))
                             (loop for index from 0 below (length images)
                                   do (setf (aref marked index)
                                            (if (gethash index set)
                                                (%offload-mark (aref images index))
                                                (aref images index))))
                             (make-meter-surface-node
                              :seq (meter-surface-node-seq node)
                              :heuristic-tokens (meter-surface-node-heuristic-tokens node)
                              :image-structural-tokens (meter-surface-node-image-structural-tokens node)
                              :file-structural-tokens (meter-surface-node-file-structural-tokens node)
                              :images marked
                              :files (meter-surface-node-files node)))))))
      out)))

(defun %estimate-provider-assistant (event)
  "Reassemble the provider output from EVENT's exact embedded stream."
  (let ((blocks (assembler-blocks
                 (assemble-assistant-stream (message-event-stream event)))))
    (if (zerop (length blocks))
        0
        (+ (estimate-content blocks) +role-overhead+))))

(defun %fold-event (state event)
  "Fold one durable EVENT into STATE, running every fallible step before mutating.

The surface plan and the step lifecycle checks run first, so a malformed event
stays unread on every retry instead of half-applying.  The original is a private
method (`_foldEvent(state, event)') that touches no instance state, so this port
takes the same two arguments and no meter."
  (let ((next-header (getf state :header))
        (next-step-start (getf state :step-start))
        (next-anchor (getf state :anchor))
        (type (event-type event))
        (data (event-data event)))
    (case type
      (:image/offload
       (setf (getf state :surface) (%apply-image-offload (getf state :surface) data)))
      (:request/header
       (setf next-header (canonical-header (getf data :header))))
      (:step/start
       (let ((start (getf state :step-start)))
         (when start
           (error 'token-meter-error
                  :message (format nil "token meter: step/start at seq ~a arrived before turn ~a/step ~a ended"
                                   (event-seq event) (getf start :turn) (getf start :step))))
         (setf next-step-start (list :turn (getf data :turn) :step (getf data :step)))))
      (:step/end
       (let ((start (getf state :step-start)))
         (when (or (null start)
                   (/= (getf start :turn) (getf data :turn))
                   (/= (getf start :step) (getf data :step)))
           (error 'token-meter-error
                  :message (format nil "token meter: step/end at seq ~a has no matching step/start event"
                                   (event-seq event))))
         (setf next-step-start nil)))
      (otherwise nil))
    (let ((plan (when (is-surface-event event)
                  (plan-surface-tokens (getf state :surface) event))))
      (when (eq type :assistant/message)
        (let ((start (getf state :step-start)))
          (when (or (null start)
                    (/= (getf start :turn) (getf data :turn))
                    (/= (getf start :step) (getf data :step)))
            (error 'token-meter-error
                   :message (format nil "token meter: assistant/message at seq ~a has no matching step/start event"
                                    (event-seq event)))))
        (setf next-anchor
              (if (and (%stated-p data :usage) next-header)
                  ;; A COPY of the event's usage: the original snapshots it with
                  ;; `structuredClone' and freezes it, and a measurement that shared
                  ;; the log's own plist would let a reader rewrite durable state.
                  (list :header next-header
                        :nodes (getf state :surface)
                        :assistant-tokens (%estimate-provider-assistant event)
                        :usage (copy-list (getf data :usage)))
                  (list :header next-header
                        :nodes (getf state :surface)
                        :assistant-tokens (or (getf plan :tokens) 0)
                        :usage nil))))
      (setf (getf state :header) next-header
            (getf state :step-start) next-step-start)
      (when plan
        (setf (getf state :surface) (commit-surface-tokens (getf state :surface) plan)))
      (setf (getf state :anchor) next-anchor)))
  state)

(defun %sync (meter session)
  "Catch SESSION's fold up to the current durable tail and answer the state."
  (let ((state (%state meter session)))
    (loop while (< (getf state :consumed) (session-next-seq session))
          do (let ((event (session-at session (getf state :consumed) :decode t)))
               ;; The original reads `session.eventAt(seq)!': a sequence the tail
               ;; claims but the log does not hold is a gap, and folding NIL as an
               ;; unknown event would advance the cursor past it.
               (unless event
                 (error 'token-meter-error
                        :message (format nil "token meter: the session has no event at seq ~d; the fold cannot advance"
                                         (getf state :consumed))))
               (%fold-event state event)
               (setf (getf state :consumed) (1+ (getf state :consumed)))))
    state))

;;; ---------------------------------------------------------------------------
;;; Measurement
;;; ---------------------------------------------------------------------------

(defun token-meter-runtime-context-pressure (meter session)
  "Read SESSION's latest prompt pressure, projected surface, and route capacity.

Answers the `contextPressure' unit's state plist: `:pressure-tokens' (the newest
provider-reported prompt size), `:projected-tokens' (what the next request would
carry after the surface movement since that sample), and `:context-window' (the
newest capacity for the route).  A member is absent when nothing has stated it yet.

Host consumers read this through the meter, not through the registry: the unit is
this service's registration, so the answer names its owner rather than a key another
plugin may hold."
  (projection-handle-state-of (%pressure-handle meter) session))

(defun token-meter-runtime-measure (meter session &optional request-header)
  "Measure current request pressure and surface through SESSION's durable tail.

REQUEST-HEADER, when stated, replaces the latest logged envelope for pressure and
node pricing; the node set always describes the current session surface.  Provider
usage is reused only when the latest successful call's envelope matches and its
total is no lower than that call's full route-priced anchor; otherwise the
complete envelope and surface are repriced.  Answers the seam's measurement plist."
  (let* ((state (%sync meter session))
         ;; The composition hands the optional runtime to the constructor, as its
         ;; hosted rule resolves it.  The native llm seam accepts the instance
         ;; itself, so pricing never has to re-resolve it from a context.
         (llm (token-meter-service-llm meter))
         (header (if request-header
                     (canonical-header request-header)
                     (getf state :header)))
         (config (getf header :config))
         (pricing (when (and llm config)
                    (llm-image-request-pricing llm (getf config :provider) (getf config :model))))
         (file-text (when llm
                      (lambda (ref) (llm-file-request-text llm ref))))
         (surface (price-surface (getf state :surface) pricing file-text))
         (anchor (getf state :anchor)))
    (multiple-value-bind (baseline delta)
        (cond
          ((and anchor (%optional-header-equals (getf anchor :header) header))
           ;; Matching headers share one route, so the anchored snapshot reprices
           ;; under the same pricing as the current surface.
           (let* ((anchor-surface (+ (getf (price-surface (getf anchor :nodes)
                                                          pricing file-text)
                                           :surface-tokens)
                                     (getf anchor :assistant-tokens)))
                  (estimated (+ (estimate-tools-tokens header) anchor-surface))
                  ;; ... and the measurement another copy, so mutating what was
                  ;; reported cannot move the anchor the next call measures from.
                  (usage (copy-list (getf anchor :usage))))
             (values (if (and usage (>= (%usage-tokens usage) estimated))
                         (list :kind :usage :tokens (%usage-tokens usage) :usage usage)
                         (list :kind :estimated :tokens estimated))
                     (- (getf surface :surface-tokens) anchor-surface))))
          ((and (null header) (zerop (getf surface :surface-tokens)))
           (values (list :kind :none :tokens 0) 0))
          (t
           (values (list :kind :estimated
                         :tokens (+ (estimate-tools-tokens header)
                                    (getf surface :surface-tokens)))
                   0)))
      (append (make-token-measurement (getf surface :nodes)
                                      (max 0 (+ (getf baseline :tokens) delta))
                                      (getf surface :surface-tokens)
                                      baseline
                                      delta)
              (list :log-revision (getf state :consumed))))))

(defun token-meter-runtime-estimate-message (meter message)
  "Heuristically price one model-visible MESSAGE."
  (declare (ignore meter))
  (estimate-message message))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service token-meter-service
    (:documentation
     "The replay-aware token meter, as a native service.

CONTEXT is the registration context that owns the three projection units and the
catch-up listener; REGISTRY is the session-projection registry those units are
registered with; LLM is the optional model runtime whose route image and file
pricing replaces the fixed heuristic; CONFIGURATION is the row's own config.

The three units are where a consumer reads cumulative usage, occupancy, and
composition without re-measuring, and the service specializes the compaction
seam's TOKEN-METER-MEASURE and TOKEN-METER-ESTIMATE-MESSAGE so a composition
that provides it under `token-meter' satisfies compaction's injection.  ACTIVATE
validates the configuration before registering anything and keeps every disposer;
DEACTIVATE withdraws them in reverse.  A released projection handle still folds
the log it names, so a late context-pressure read keeps working.")
  ((context :initarg :context :reader token-meter-service-context)
   (registry :initarg :registry :reader token-meter-service-registry)
   (llm :initarg :llm :initform nil :reader token-meter-service-llm)
   (configuration :initarg :configuration :initform nil
                  :reader token-meter-service-configuration)
   (states :initform (make-hash-table :test #'eq :weakness :key)
           :accessor %states)
   ;; The three units' handles.  Retained rather than discarded so a host reader
   ;; can ask this service instead of the registry: `contextPressure' is state the
   ;; meter owns, and a released handle still folds the log it names.
   (usage-handle :initform nil :accessor %usage-handle)
   (pressure-handle :initform nil :accessor %pressure-handle)
   (breakdown-handle :initform nil :accessor %breakdown-handle)
   (disposers :initform '() :accessor token-meter-service-disposers)))

(defmethod activate ((meter token-meter-service))
  "Validate the configuration, then install the three units and the listener.

The configuration is resolved first, so a deployment that states an unsupported
key registers nothing.  Every registration's disposer is kept as it lands, so a
failure part way through withdraws exactly what this activation installed."
  (handler-case
      (progn
        (resolve-config (token-meter-service-configuration meter))
        (let ((ctx (token-meter-service-context meter))
              (registry (token-meter-service-registry meter)))
          (labels ((keep (dispose)
                     (setf (token-meter-service-disposers meter)
                           (append (token-meter-service-disposers meter) (list dispose)))
                     dispose))
            (let ((handle (session-projection-registry-register
                           registry ctx +token-usage-projection-definition+)))
              (setf (%usage-handle meter) handle)
              (keep (lambda () (projection-handle-dispose handle))))
            (let ((handle (session-projection-registry-register
                           registry ctx +context-pressure-projection-definition+)))
              (setf (%pressure-handle meter) handle)
              (keep (lambda () (projection-handle-dispose handle))))
            (let ((handle (session-projection-registry-register
                           registry ctx +context-breakdown-projection-definition+)))
              (setf (%breakdown-handle meter) handle)
              (keep (lambda () (projection-handle-dispose handle))))
            ;; Readers catch up independently; eager observation bounds ordinary
            ;; read latency without creating state for sessions no consumer has
            ;; read.
            (keep (cordis:context-on ctx 'session/event
                                     (lambda (session event)
                                       (declare (ignore event))
                                       (when (gethash session (%states meter))
                                         (%sync meter session)))))))
        meter)
    (error (condition)
      (deactivate meter)
      (error condition))))

(defmethod deactivate ((meter token-meter-service))
  "Withdraw the listener and release the three projection registrations.

Every disposer is idempotent, so a failed ACTIVATE rolls back safely and a second
DEACTIVATE is a no-op.  The handles stay in their slots: a released handle still
folds the log it names, which is what a late context-pressure read depends on."
  (dolist (dispose (reverse (token-meter-service-disposers meter)))
    (funcall dispose))
  (setf (token-meter-service-disposers meter) '())
  (values))

(defmethod token-meter-measure ((meter token-meter-service) session &optional request-header)
  "The seam's measure: request pressure and surface through the durable tail.

REQUEST-HEADER, when given, is the request envelope to price instead of the latest
logged one, which is what a model switch prices."
  (token-meter-runtime-measure meter session request-header))

(defmethod token-meter-estimate-message ((meter token-meter-service) message)
  "The seam's estimate: the fixed heuristic price of one message."
  (declare (ignore meter))
  (estimate-message message))
