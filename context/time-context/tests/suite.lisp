;;;; suite.lisp --- timestamps, durations, and one reading

(in-package #:eikonal.harness.context.time-context/tests)

(def-suite time-context-suite :description "The time-context request clock.")

(in-suite time-context-suite)

(test zones-are-utc-or-a-fixed-offset
  (is (equal "UTC" (zone-label (parse-zone nil))))
  (is (equal "UTC" (zone-label (parse-zone "UTC"))))
  (is (equal "UTC" (zone-label (parse-zone "Z"))))
  (is (= 0 (zone-offset-seconds (parse-zone "UTC"))))
  ;; A fixed offset, with or without the colon.
  (is (= (* 8 3600) (zone-offset-seconds (parse-zone "+08:00"))))
  (is (= (* 8 3600) (zone-offset-seconds (parse-zone "+0800"))))
  (is (= (* -5 3600) (zone-offset-seconds (parse-zone "-05:00"))))
  (is (= (- (* -5 3600) (* 30 60)) (zone-offset-seconds (parse-zone "-05:30"))))
  ;; An IANA name is refused, because this port has no IANA database.
  (let ((message (handler-case (progn (parse-zone "Europe/Berlin") "")
                  (error (condition) (princ-to-string condition)))))
    (is (search "IANA zone" message))
    (is (search "fixed offset" message)))
  ;; A malformed offset is refused too.
  (signals error (parse-zone "+8"))
  (signals error (parse-zone "+25:00")))

(test a-timestamp-carries-its-offset-and-zone
  ;; 2024-01-02T03:04:05Z is 1704164645000 ms.
  (is (equal "2024-01-02T03:04:05+00:00[UTC]"
             (format-timestamp 1704164645000 (parse-zone "UTC"))))
  ;; The same instant in +08:00 is eleven o'clock that morning.
  (is (equal "2024-01-02T11:04:05+08:00[+08:00]"
             (format-timestamp 1704164645000 (parse-zone "+08:00"))))
  ;; A negative offset reaches the previous day.
  (is (equal "2024-01-01T22:04:05-05:00[-05:00]"
             (format-timestamp 1704164645000 (parse-zone "-05:00")))))

(test a-duration-is-compact-whole-second-units
  (is (equal "0s" (format-duration 0)))
  (is (equal "0s" (format-duration 999)))
  (is (equal "1s" (format-duration 1000)))
  (is (equal "1m 5s" (format-duration 65000)))
  ;; Zero-valued units are omitted, as the original omits them.
  (is (equal "1h 0s" (format-duration (* 3600 1000))))
  (is (equal "1d 2h 3m 4s" (format-duration (+ (* 86400 1000) (* 7200 1000) (* 180 1000) 4000))))
  ;; A negative elapsed time is floored at zero rather than rendered negative.
  (is (equal "0s" (format-duration -5000))))

(test a-reading-names-the-turn-step-and-the-elapsed-time
  (let ((zone (parse-zone "UTC")))
    (is (equal (format nil "Time sampled while preparing turn 3, step 1: 2024-01-02T03:04:05+00:00[UTC]~%~%Elapsed since the preceding model-visible message: unavailable.")
               (render-time-text 1704164645000 3 1 nil zone)))
    (is (equal (format nil "Time sampled while preparing turn 3, step 2: 2024-01-02T03:04:05+00:00[UTC]~%~%Elapsed since the preceding step context: 1m 5s.")
               (render-time-text 1704164645000 3 2 (- 1704164645000 65000) zone)))
    ;; The browser zone context rides on its own line when the turn has one.
    (let ((text (render-time-text 1704164645000 1 1 nil zone
                                  :browser-text "BROWSER_ZONE: Europe/Berlin")))
      (is (search "BROWSER_ZONE: Europe/Berlin" text)))))

(test the-refresh-interval-of-the-default-config-is-ten-minutes
  (is (= 600000 +default-refresh-interval-ms+))
  (is (= 0 (validate-refresh-interval 0)))
  (is (= 600000 (validate-refresh-interval 600000)))
  (signals error (validate-refresh-interval -1))
  (signals error (validate-refresh-interval 1.5)))

(eikonal.harness.util.test-support:define-test-runner
    run-tests time-context-suite "Harness time-context Common Lisp port")

;;; ---------------------------------------------------------------------------
;;; The projector state and one step's eligibility
;;;

(defun event (type time &optional (source nil))
  (list :type type :time time :data (list :source source)))

(test the-state-records-message-and-injection-times
  (let ((state (make-time-context-state)))
    ;; A plain user message moves only the message time.
    (setf state (apply-time-context state (event :user/message 10 (list :kind "user"))))
    (is (= 10 (time-context-state-last-message-time state)))
    (is (null (time-context-state-last-injection-time state)))
    ;; An injected message also records both injection times.
    (setf state (apply-time-context state (event :user/message 20 (list :kind "time-context"))))
    (is (= 20 (time-context-state-last-injection-time state)))
    (is (= 20 (time-context-state-last-turn-injection-time state)))
    ;; An assistant message and a tool result move the message time.
    (setf state (apply-time-context state (event :assistant/message 30)))
    (is (= 30 (time-context-state-last-message-time state)))
    (setf state (apply-time-context state (event :tool/result 40)))
    (is (= 40 (time-context-state-last-message-time state)))
    ;; A turn boundary clears the turn's injection time but keeps the session's.
    (setf state (apply-time-context state (event :turn/end 50)))
    (is (null (time-context-state-last-turn-injection-time state)))
    (is (= 20 (time-context-state-last-injection-time state)))
    (is (= 40 (time-context-state-last-message-time state)))
    ;; An unrelated event leaves the state alone (the same object).
    (is (eq state (apply-time-context state (event :goal/change 60))))))

(test a-reading-is-eligible-when-the-interval-has-passed
  (let ((state (make-time-context-state :last-injection-time 1000)))
    ;; Too soon: refused.
    (is (null (should-inject-p state 1500 1000)))
    ;; Exactly the interval, or later: eligible.
    (is (should-inject-p state 2000 1000))
    (is (should-inject-p state 3000 1000))
    ;; A zero interval injects at every eligible step.
    (is (should-inject-p state 1001 0))
    ;; Nothing injected yet: eligible.
    (is (should-inject-p (make-time-context-state) 1 1000))
    ;; A clock that jumped backwards is not treated as an interval.
    (is (should-inject-p state 500 1000))))

(test the-first-step-measures-from-the-last-message
  (let ((state (make-time-context-state :last-message-time 100
                                        :last-turn-injection-time 200)))
    (is (= 100 (previous-for-step state 1)))
    (is (= 200 (previous-for-step state 2)))
    (is (null (previous-for-step (make-time-context-state) 1)))))

(test an-injection-is-appended-with-its-source-and-section
  (let* ((decision (list :kind :enter :messages (vector (list :role :user :id "m1"))))
         (next (append-injection decision "Time sampled")))
    (is (eq :enter (getf next :kind)))
    (is (= 2 (length (getf next :messages))))
    (is (equal "m1" (getf (aref (getf next :messages) 0) :id)))
    (let ((message (aref (getf next :messages) 1)))
      (is (eq :user (getf message :role)))
      (is (equal "time-context" (getf (getf message :source) :kind)))
      (is (equal "Time sampled"
                 (getf (aref (getf (getf message :source) :sections) 0) :text)))
      (is (equal "Time sampled" (getf (aref (getf message :content) 0) :text))))))

;;; ---------------------------------------------------------------------------
;;; The projection definition
;;;

(test the-state-round-trips-through-its-persisted-form
  (let* ((state (make-time-context-state :last-message-time 1
                                         :last-injection-time 2
                                         :last-turn-injection-time 3))
         (json (state->json state))
         (back (json->state json)))
    (is (= 1 (time-context-state-last-message-time back)))
    (is (= 2 (time-context-state-last-injection-time back)))
    (is (= 3 (time-context-state-last-turn-injection-time back)))
    ;; A value that is not a JSON object folds to the empty state rather than failing.
    (let ((empty (json->state nil)))
      (is (null (time-context-state-last-injection-time empty))))))

(test the-definition-states-its-key-and-version
  (let ((definition (time-context-projection-definition)))
    (is (equal "timeContext"
               (eikonal.harness.session.session-projection:projection-definition-key definition)))
    (is (= 2 (eikonal.harness.session.session-projection:projection-definition-state-version definition)))
    ;; The init answers the persisted empty shape.
    (let ((initial (funcall (eikonal.harness.session.session-projection:projection-definition-init definition)
                            nil 0)))
      (is (consp initial))
      (is (null (eikonal.harness.util.json:json-object-field initial "last-injection-time"))))))

;;; ---------------------------------------------------------------------------
;;; Installing the plugin
;;;

(test installing-the-plugin-registers-its-projection
  (let ((ctx (cordis:make-context)))
    ;; The registry is the service the plugin consumes; mounting it is what the
    ;; composition does before this plugin loads.
    (cordis:context-plugin ctx 'eikonal.harness.session.session-projection:session-projection-registry)
    (install-time-context ctx (list :time-zone "+02:00"))
    ;; The projection's key is registered, which is what the pre-step listener
    ;; reads.
    (is (not (null (cordis:context-get
                    ctx
                    eikonal.harness.session.session-projection:+session-projections-service-name+))))))

;;; ---------------------------------------------------------------------------
;;; Typed events
;;;

(test the-fold-accepts-a-decoded-event-as-well-as-a-wire-plist
  "The projection used to rebuild a plist because this fold read only wire
plists; reading through the session accessors makes the typed event the input."
  (let* ((wire (list :type :user/message :seq 1 :time 10
                     :data (list :id "m" :role :user
                                 :content (vector (list :type :text :text "hi"))
                                 :source (list :kind "time-context"))))
         (event (eikonal.harness.core.session:decode-event wire))
         (state (apply-time-context (make-time-context-state) event)))
    (is (typep event 'eikonal.harness.core.session:session-event))
    (is (= 10 (time-context-state-last-message-time state)))
    (is (= 10 (time-context-state-last-injection-time state)))
    (is (= 10 (time-context-state-last-turn-injection-time state)))))
