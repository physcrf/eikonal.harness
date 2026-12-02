;;;; fold.lisp --- the projector state and one step's eligibility
;;;;
;;;; Port of the `timeContext' session projection and the decision half of the
;;;; `agent/pre-step' listener in `packages/context/time-context/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   The state is a struct, folded by a function
;;;;     `APPLY-TIME-CONTEXT' is the projector's `apply'; a caller registers it with
;;;;     its session-projection service.
;;;;   The decision is pure
;;;;     `SHOULD-INJECT-P', `PREVIOUS-FOR-STEP', and `APPEND-INJECTION' answer what the
;;;;     listener computes, so a composition only wires the registry and the clock.

(in-package #:eikonal.harness.context.time-context)

(defstruct (time-context-state (:constructor make-time-context-state
                                (&key (last-message-time nil)
                                      (last-injection-time nil)
                                      (last-turn-injection-time nil))))
  "The latest time-context readings a session keeps."
  (last-message-time nil)
  (last-injection-time nil)
  (last-turn-injection-time nil))

(alexandria:define-constant +plugin-name+ "time-context"
  :test #'equalp
  :documentation "The source kind a reading carries.")

(defun %event-source (event)
  "EVENT's declared source, or NIL when its payload states none.

The payload stays a wire plist even on a decoded event, so this one read is the
module's only payload access; EVENT itself is read through CORE.SESSION's
accessors, which answer both a decoded event and a raw wire plist."
  (nth-value 0 (eikonal.harness.util.json:json-object-field
                (eikonal.harness.native.session:event-data event) :source)))

(defun apply-time-context (state event)
  "Fold EVENT into STATE, answering the next state.

A turn boundary clears the turn's injection time; a user message records the
message time, and one this plugin injected also records both injection times; an
assistant message or tool result only moves the message time."
  (let ((type (eikonal.harness.native.session:event-type event))
        (time (eikonal.harness.native.session:event-time event)))
    (cond
      ((member type '(:turn/start :turn/end) :test #'equal)
       (if (null (time-context-state-last-turn-injection-time state))
           state
           (let ((copy (copy-structure state)))
             (setf (time-context-state-last-turn-injection-time copy) nil)
             copy)))
      ((equal type :user/message)
       (let* ((source (%event-source event))
              (injected (and (consp source)
                             (equal (getf source :kind) +plugin-name+)))
              (copy (if (equal (time-context-state-last-message-time state) time)
                        state
                        (let ((copy (copy-structure state)))
                          (setf (time-context-state-last-message-time copy) time)
                          copy))))
         (if (not injected)
             copy
             (let ((copy (copy-structure copy)))
               (setf (time-context-state-last-injection-time copy) time
                     (time-context-state-last-turn-injection-time copy) time)
               copy))))
      ((member type '(:assistant/message :tool/result) :test #'equal)
       (if (equal (time-context-state-last-message-time state) time)
           state
           (let ((copy (copy-structure state)))
             (setf (time-context-state-last-message-time copy) time)
             copy)))
      (t state))))

(defun should-inject-p (state now refresh-interval-ms)
  "Whether one step may append a reading at NOW.

A zero interval injects at every eligible step; otherwise the last injection must
be at least REFRESH-INTERVAL-MS old (and not in the future)."
  (if (and (integerp refresh-interval-ms) (plusp refresh-interval-ms))
      (let ((last (time-context-state-last-injection-time state)))
        (not (and last
                  (>= now last)
                  (< (- now last) refresh-interval-ms))))
      t))

(defun previous-for-step (state step)
  "The sample a reading at STEP measures elapsed time from, or NIL.

The first step measures from the last model-visible message; every later step from
the reading this turn already injected."
  (if (eql step 1)
      (time-context-state-last-message-time state)
      (time-context-state-last-turn-injection-time state)))

(defun append-injection (decision text)
  "DECISION with one time-context user message appended.

The message carries this plugin's source kind and its rendered section, which is
what the projection recognises as an injection."
  (append (list :kind (getf decision :kind)
                :messages
                (coerce (append (coerce (getf decision :messages) 'list)
                                (list (list :role :user
                                            :source (list :kind +plugin-name+
                                                          :form "snapshot"
                                                          :sections (vector (list :name +plugin-name+
                                                                                  :text text)))
                                            :content (vector (list :type :text :text text)))))
                        'vector))
          ;; Every other downstream member is preserved, in its order.
          (loop for (key value) on decision by #'cddr
                unless (member key '(:kind :messages))
                  append (list key value))))

;;; ---------------------------------------------------------------------------
;;; The projection definition
;;; ---------------------------------------------------------------------------

(defun state->json (state)
  "STATE as the plain JSON object the projection cache persists."
  (list "last-message-time" (time-context-state-last-message-time state)
        "last-injection-time" (time-context-state-last-injection-time state)
        "last-turn-injection-time" (time-context-state-last-turn-injection-time state)))

(defun json->state (value)
  "VALUE, a persisted JSON object, as a TIME-CONTEXT-STATE."
  (if (and (consp value) (eikonal.harness.util.json:json-object-p value))
      (make-time-context-state
       :last-message-time (eikonal.harness.util.json:json-object-field value "last-message-time")
       :last-injection-time (eikonal.harness.util.json:json-object-field value "last-injection-time")
       :last-turn-injection-time (eikonal.harness.util.json:json-object-field value "last-turn-injection-time"))
      (make-time-context-state)))

(defun time-context-projection-definition ()
  "The `timeContext' projection definition.

The state schema is absent because the persisted shape is validated by the
conversion itself: a JSON object becomes a state, anything else the empty one."
  (eikonal.harness.native.session-projection:make-projection-definition
   :key "timeContext"
   :state-version 2
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (state->json (make-time-context-state)))
   :apply (lambda (state event)
            ;; The fold reads EVENT through the session accessors, so the
            ;; projection no longer rebuilds a plist for it.
            (state->json (apply-time-context (json->state state) event)))))

;;; ---------------------------------------------------------------------------
;;; The installed plugin
;;; ---------------------------------------------------------------------------

(defun time-context-now-ms ()
  "The current epoch time in milliseconds."
  (* 1000 (get-universal-time))
  )

(defun %now-ms ()
  "The current time as epoch milliseconds, with sub-second precision when available."
  (let ((real (get-internal-real-time))
        (units internal-time-units-per-second))
    ;; INTERNAL-REAL-TIME counts from an arbitrary origin, so it only supplies the
    ;; sub-second part; the epoch base comes from GET-UNIVERSAL-TIME.
    (+ (* 1000 (get-universal-time))
       (floor (* 1000 (mod real units)) units))))

(defun %time-context-decision (handle zone refresh payload next)
  "The pre-step decision one eligible step produces."
  (let* ((agent (getf payload :agent))
         (turn (getf payload :turn))
         (step (getf payload :step))
         (signal (getf payload :signal))
         (decision (funcall next)))
    (if (or (not (eq (getf decision :kind) :enter))
            (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal)))
        decision
        (let* ((session (and agent (eikonal.harness.native.agent:agent-session agent)))
               (state (if session
                          (json->state
                           (eikonal.harness.native.session-projection:projection-handle-state-of
                            handle session))
                          (make-time-context-state)))
               (now (%now-ms)))
          (if (not (should-inject-p state now refresh))
              decision
              (append-injection
               decision
               (render-time-text now turn step
                                 (previous-for-step state step)
                                 zone)))))))

(defun install-time-context (ctx config)
  "Register the time-context projection and pre-step listener on CTX.

CONFIG is `(:time-zone NAME :refresh-interval-ms N)'; an omitted zone is UTC."
  (let ((zone (parse-zone (getf config :time-zone)))
        (refresh (validate-refresh-interval
                  (or (getf config :refresh-interval-ms)
                      +default-refresh-interval-ms+)))
        ;; The constant is a value, not a quoted symbol: the service is registered
        ;; under the string it names.
        (projections (cordis:context-get
                      ctx
                      eikonal.harness.native.session-projection:+session-projections-service-name+)))
    (let ((handle
            (eikonal.harness.native.session-projection:session-projection-registry-register
             projections ctx (time-context-projection-definition))))
      (cordis:context-on
       ctx 'agent/pre-step
       (lambda (payload next)
         (%time-context-decision handle zone refresh payload next))))
    nil))
