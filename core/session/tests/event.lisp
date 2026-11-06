;;;; event.lisp --- the typed event envelope and its wire codec

(in-package #:eikonal.harness.core.session/tests)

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
    (is (equal b (aref (session-events typed) 0)))))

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
    (is (equalp (vector a b c) (session-events session)))))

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
