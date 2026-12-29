;;;; event.lisp --- the typed event envelope and its wire codec

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

;;; ---------------------------------------------------------------------------
;;; Round trips
;;; ---------------------------------------------------------------------------

(defun envelope-plist (type seq time data &rest metadata)
  "One wire event with TYPE, SEQ, TIME, DATA, and optional METADATA."
  (append (list :type type :seq seq :time time :data data) metadata))

(test decodes-and-encodes-the-five-core-event-types-byte-for-byte
  (dolist (plist (list (envelope-plist :turn/start 0 100 (list :turn 1))
                       (envelope-plist :turn/end 1 101
                                       (list :turn 1 :reason (list :kind :completed)))
                       (envelope-plist :step/start 2 102 (list :turn 1 :step 1))
                       (envelope-plist :step/end 3 103 (list :turn 1 :step 1))
                       (envelope-plist :session/end-seed 4 104 (list :inherited t))))
    (let ((event (decode-event plist)))
      (is (session-event-p event))
      (is (equal (getf plist :type) (event-type event)))
      (is (eql (getf plist :seq) (event-seq event)))
      (is (eql (getf plist :time) (event-time event)))
      (is (equal plist (encode-event event))))))

(test every-decoded-event-type-is-in-the-known-vocabulary
  ;; HN1.6: the durable reader refuses an event type outside the known set
  ;; unless it is ignorable.  A first-party type with a decoder must therefore
  ;; always be listed; :turn/recovery was defined without being in the set, so
  ;; a session that recorded a recovery decision could not be restored.
  (let ((missing '()))
    (maphash (lambda (type decoder)
               (declare (ignore decoder))
               (unless (known-session-event-type-p type)
                 (push type missing)))
             eikonal.harness.native.session::*event-decoders*)
    (is (null missing) (format nil "missing from known vocabulary: ~s" missing))))

(test typed-accessors-read-the-data-slots
  (let ((event (decode-event
                (envelope-plist :turn/end 7 200
                                (list :turn 2 :reason (list :kind :completed))))))
    (is (typep event 'turn-end-event))
    (is (eql 2 (turn-end-event-turn event)))
    (is (equal (list :kind :completed) (turn-end-event-reason event)))
    (is (turn-end-event-turn-present-p event))
    (is (turn-end-event-reason-present-p event))))

(test an-optional-slot-records-presence
  (let ((absent (decode-event
                 (envelope-plist :session/end-seed 0 1 +empty-object+)))
        (present (decode-event
                  (envelope-plist :session/end-seed 1 2 (list :inherited nil)))))
    (is (not (session-end-seed-event-inherited-present-p absent)))
    (is (session-end-seed-event-inherited-present-p present))
    (is (null (session-end-seed-event-inherited present)))))

;;; ---------------------------------------------------------------------------
;;; Forward compatibility
;;; ---------------------------------------------------------------------------

(test an-unknown-type-survives-as-a-raw-event
  (let* ((plist (envelope-plist :plugin/custom 9 300
                                (list :payload (list :x 1))
                                :ignorable t))
         (event (decode-event plist)))
    (is (typep event 'raw-session-event))
    (is (eq :plugin/custom (event-type event)))
    (is (equal (list :payload (list :x 1)) (event-data event)))
    (is (equal plist (encode-event event)))))

;;; ---------------------------------------------------------------------------
;;; Handling
;;; ---------------------------------------------------------------------------

(test handle-event-passes-the-typed-event
  (let* ((event (decode-event (envelope-plist :turn/start 0 1 (list :turn 1))))
         (seen nil))
    (handle-event event (lambda (received) (setf seen received)))
    (is (eq event seen))))

(test handle-event-decodes-a-wire-plist-at-the-boundary
  (let* ((plist (envelope-plist :turn/start 0 1 (list :turn 1)))
         (seen nil))
    (handle-event plist (lambda (received) (setf seen received)))
    (is (typep seen 'turn-start-event))
    (is (equal 1 (turn-start-event-turn seen)))))

;;; ---------------------------------------------------------------------------
;;; Appending a typed event
;;; ---------------------------------------------------------------------------

(test appends-a-typed-event-as-the-same-wire-event
  (let* ((legacy (session-create "typed-legacy"))
         (typed (session-create "typed-typed"))
         (a (session-append legacy :turn/start (list :turn 1)))
         (b (session-append typed (make-turn-start-event :turn 1))))
    (is (equal (getf a :type) (getf b :type)))
    (is (equal (getf a :data) (getf b :data)))
    (is (eql 0 (getf b :seq)))
    (is (integerp (getf b :time)))
    (is (equal b (aref (session-events typed 0 nil :decode nil) 0)))))

(test a-typed-end-seed-with-no-optional-member-carries-the-empty-object
  (let* ((session (session-create "typed-seed"))
         (event (session-append session (make-session-end-seed-event))))
    (is (eq +empty-object+ (getf event :data)))
    (is (eql 0 (getf event :seq)))))

(test session-events-can-decode-a-whole-log
  (let* ((session (session-create "replay-objects"))
         (a (session-append session :turn/start (list :turn 1)))
         (b (session-append session :plugin/custom (list :x 1)))
         (c (session-append session :turn/end
                            (list :turn 1 :reason (list :kind :completed))))
         (objects (session-events session 0 nil :decode t)))
    (is (= 3 (length objects)))
    (is (every #'session-event-p objects))
    (is (typep (aref objects 1) 'raw-session-event))
    (is (equalp (vector a b c)
                (map 'vector #'encode-event objects)))
    (is (equalp (vector a b c) (session-events session 0 nil :decode nil)))))

;;; ---------------------------------------------------------------------------
;;; Message-bearing events (P3)
;;; ---------------------------------------------------------------------------

(defun typed-user-message-plist ()
  (list :id "m1" :role :user
        :content (vector (list :type :text :text "hello"))
        :source (list :kind :user)))

(test decodes-a-user-message-event-into-its-typed-message
  (let* ((data (typed-user-message-plist))
         (plist (list :type :user/message :seq 0 :time 1 :data data
                      :surface-op :append))
         (event (decode-event plist)))
    (is (typep event 'user-message-event))
    (is (message-p (user-message-event-message event)))
    (is (equal "m1" (message-id (user-message-event-message event))))
    (is (equalp data (event-data event)))
    (is (equalp plist (encode-event event)))))

(test appends-a-typed-user-message-event
  (let* ((session (session-create "typed-user"))
         (message (typed-user-message-plist))
         (event (session-append
                 session
                 (make-user-message-event message :surface-op :append))))
    (is (eq :user/message (getf event :type)))
    (is (equalp message (getf event :data)))
    (is (eql 0 (getf event :seq)))
    (let ((decoded (aref (session-events session 0 nil :decode t) 0)))
      (is (typep decoded 'user-message-event))
      (is (equal "m1" (message-id (user-message-event-message decoded)))))))

;;; ---------------------------------------------------------------------------
;;; The remaining message-envelope events
;;; ---------------------------------------------------------------------------

(defun typed-assistant-message-plist ()
  (list :id "m2" :role :assistant
        :content (vector (list :type :text :text "answer"))
        :source (list :kind :model :provider "p" :model "m")))

(defun typed-system-message-plist ()
  (list :id "m3" :role :system
        :content (vector (list :type :text :text "prompt"))
        :source (list :kind :system-prompt)))

(defun typed-tool-result-plist ()
  (list :id "m4" :role :tool :tool-call-id "c1"
        :content (vector (list :type :text :text "out"))
        :source (list :kind :tool :call-id "c1")))

(test decodes-the-three-message-envelope-events
  (dolist (case (list (list :system/message (typed-system-message-plist) 'system-message-event)
                      (list :assistant/message (typed-assistant-message-plist)
                            'assistant-message-event)
                      (list :tool/result (typed-tool-result-plist) 'tool-result-event)))
    (destructuring-bind (type message class) case
      (let* ((data (list :turn 1 :step 2 :message message))
             (plist (list :type type :seq 0 :time 1 :data data
                          :surface-op :append))
             (event (decode-event plist)))
        (is (typep event class))
        (is (message-p (message-event-message event)))
        (is (eq (message-role (message-event-message event))
                (getf message :role)))
        (is (equalp data (event-data event)))
        (is (equalp plist (encode-event event)))))))

(test appends-a-typed-assistant-message-event
  (let* ((session (session-create "typed-assistant"))
         (message (typed-assistant-message-plist))
         (data (list :turn 1 :step 1 :message message
                     :stream (vector (list :type :chunk :time 1 :chunk (list :type :finish)))))
         (event (session-append
                 session
                 (make-message-envelope-event 'assistant-message-event
                                              :assistant/message data
                                              :surface-op :append))))
    (is (eq :assistant/message (getf event :type)))
    (is (equalp message (getf (getf event :data) :message)))
    (let ((decoded (aref (session-events session 0 nil :decode t) 0)))
      (is (typep decoded 'assistant-message-event))
      (is (equal "m2" (message-id (message-event-message decoded)))))))

;;; ---------------------------------------------------------------------------
;;; Typed accessors over decoded events
;;; ---------------------------------------------------------------------------

(test typed-accessors-read-decoded-events
  "Typed accessors read the objects DECODE-EVENT answers at the wire boundary."
  (let* ((turn-start (decode-event
                      (envelope-plist :turn/start 0 10 (list :turn 3))))
         (step-start (decode-event
                      (envelope-plist :step/start 1 11
                                      (list :turn 3 :step 2))))
         (turn-end (decode-event
                    (envelope-plist :turn/end 2 12
                                    (list :turn 3
                                          :reason (list :kind :completed)))))
         (tool-call (decode-event
                     (envelope-plist :tool/call 3 13
                                     (list :turn 3 :step 2 :call-id "c1"
                                           :name "read" :arguments "{}"))))
         (assistant (decode-event
                     (envelope-plist :assistant/message 4 14
                                     (list :turn 3 :step 2
                                           :message (typed-assistant-message-plist)
                                           :stream (vector))))))
    (is (equal 3 (turn-start-event-turn turn-start)))
    (is (equal 2 (step-start-event-step step-start)))
    (is (equal 3 (turn-end-event-turn turn-end)))
    (is (equal (list :kind :completed) (turn-end-event-reason turn-end)))
    (is (equal "c1" (tool-call-event-call-id tool-call)))
    (is (equal "read" (tool-call-event-name tool-call)))
    (is (equal "{}" (tool-call-event-arguments tool-call)))
    (is (equal 3 (message-event-turn assistant)))
    (is (equal 2 (message-event-step assistant)))
    (is (equal "m2" (message-id (message-event-message assistant))))
    (is (vectorp (message-event-stream assistant)))))

;;; ---------------------------------------------------------------------------
;;; The secondary payload views
;;; ---------------------------------------------------------------------------

(test decodes-the-secondary-payload-views
  "Every secondary event type decodes to its class and re-encodes byte-for-byte.

The slot is a view of one payload member; ENCODE-EVENT still answers the source
plist, so declaring the member changes no wire byte."
  (let ((cases
          (list (list :agent-preset/selected (list :agent-preset "p") "p"
                      #'agent-preset-selected-event-agent-preset)
                (list :session/title
                      (list :title "t" :message-seqs (vector 1)
                            :source (list :kind :user))
                      "t" #'session-title-event-title)
                (list :working-directory/change (list :cwd "/w") "/w"
                      #'working-directory-change-event-cwd)
                (list :session-log-deepseek/delivery-accepted
                      (list :session-id "s" :session-format-version 4
                            :through-seq 3)
                      4 #'delivery-accepted-event-session-format-version)
                (list :agent/inbox/spliced
                      (list :target :next-step :start 0 :inserted (vector)
                            :outcome :canceled)
                      :canceled #'inbox-spliced-event-outcome)
                (list :request/header (list :header (list :a 1) :reason :series)
                      (list :a 1) #'request-header-event-header)
                (list :approval/policy (list :policy (list :mode :ask))
                      (list :mode :ask) #'approval-policy-event-policy)
                (list :sandbox/mode (list :mode :workspace-write)
                      :workspace-write #'sandbox-mode-event-mode)
                (list :todo/write (list :todos (vector (list :id "1")))
                      (vector (list :id "1")) #'todo-write-event-todos)
                (list :subagent/model-selection-policy
                      (list :allowed-models (vector)) (vector)
                      #'model-selection-policy-event-allowed-models)
                (list :assistant/attempt
                      (list :turn 3 :step 2 :stream (vector)) (vector)
                      #'assistant-attempt-event-stream))))
    (dolist (case cases)
      (destructuring-bind (type data expected reader) case
        (let* ((plist (envelope-plist type 0 1 data))
               (event (decode-event plist)))
          (is (not (typep event 'raw-session-event)))
          (is (equalp expected (funcall reader event)))
          (is (equalp plist (encode-event event))))))))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------

(test prints-an-event-without-its-payload
  "The printer names the type, sequence, and decoded state; the message stays out."
  (let* ((plist (envelope-plist :assistant/message 4 14
                                (list :turn 3 :step 2
                                      :message (typed-assistant-message-plist)
                                      :stream (vector))))
         (event (decode-event plist))
         (printed (princ-to-string event))
         (described (with-output-to-string (stream) (describe event stream))))
    (is (search "ASSISTANT-MESSAGE-EVENT" printed))
    (is (search "seq=4" printed))
    (is (search "decoded" printed))
    (is (not (search "answer" printed)))
    (is (search "message:" described))
    (is (search "step: 2" described))))

(test prints-a-raw-event-as-a-decoded-event-with-its-type
  "An unknown type survives as RAW-SESSION-EVENT and still prints its envelope."
  (let* ((event (decode-event (envelope-plist :unknown/type 7 17 (list :x 1))))
         (printed (princ-to-string event)))
    (is (typep event 'raw-session-event))
    (is (search "RAW-SESSION-EVENT" printed))
    (is (search "seq=7" printed))
    (is (search "decoded" printed))))

;;; ---------------------------------------------------------------------------
;;; The message protocol
;;; ---------------------------------------------------------------------------

(test event-message-answers-the-message-a-typed-event-carries
  "One generic answers both message-bearing event families and NIL for the rest."
  (let* ((user-data (list :id "m1" :role :user
                          :content (vector (list :type :text :text "hi"))
                          :source (list :kind :user)))
         (assistant-data (list :turn 1 :step 1
                               :message (typed-assistant-message-plist)
                               :stream (vector)))
         (user-wire (envelope-plist :user/message 0 10 user-data))
         (assistant-wire (envelope-plist :assistant/message 1 11 assistant-data))
         (turn-wire (envelope-plist :turn/start 2 12 (list :turn 1))))
    (is (equal "m1" (message-id (event-message (decode-event user-wire)))))
    (is (equal "m2" (message-id (event-message (decode-event assistant-wire)))))
    (is (null (event-message (decode-event turn-wire))))))

(test a-malformed-parameter-is-an-expansion-error
  (signals error
    (macroexpand-1 '(eikonal.harness.native.session::define-event bad-event :type :bad-event
                     :parameters ((turn)))))
  (signals error
    (macroexpand-1 '(eikonal.harness.native.session::define-event bad-event :type :bad-event
                     :parameters ((turn integer :bogus 1)))))
  (signals error
    (macroexpand-1 '(eikonal.harness.native.session::define-event bad-event :type "not-a-keyword"
                     :parameters ((turn integer))))))
