;;;; fork.lisp --- forking a live session into a seeded child

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun first-user-event (events)
  "The first user/message event in EVENTS."
  (find :user/message events :key #'event-type))

(defun inherited-events (session)
  "A seeded child's fork-inherited prefix."
  (session-events session 0 (session-inherited-event-count session) :decode nil))

(test forks-an-empty-live-session-as-an-empty-child
  (multiple-value-bind (ctx store) (mount-store)
    (let ((source (create-session ctx "empty-parent" (list :meta (list :cwd "/workspace")))))
      (let ((child (session-store-fork store ctx source nil "empty-child")))
        (is (equalp (vector) (inherited-events child)))
        (is (equal "empty-child" (session-header-id (session-header child))))
        (is (equal "/workspace" (session-header-cwd (session-header child))))
        ;; A plain fork is independent: 0.2.1-rc.3 stopped recording the source
        ;; as its parent, so parent-based consumers no longer call it a subagent.
        (is (null (session-header-parent-session (session-header child))))
        (is (eq t (session-header-is-seeded-p (session-header child))))
        (is (eql 0 (session-inherited-event-count child)))))))

(test forks-the-latest-completed-boundary-by-default
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((source (create-session ctx "parent" (list :meta (list :cwd "/workspace")))))
      (append-closed-turn source 1 "hello")
      (let* ((source-events (session-events source 0 nil :decode nil))
             (child (session-store-fork store ctx "parent" nil "child")))
        (is (equalp source-events (inherited-events child)))
        ;; The seed is a detached copy, so neither side can reach the other.
        (is (not (eq source-events (session-events child 0 nil :decode nil))))
        (is (not (eq (aref source-events 1) (aref (session-events child 0 nil :decode nil) 1))))
        (setf (getf (aref (getf (event-data (first-user-event (session-events child 0 nil :decode nil)))
                               :content)
                          0)
                    :text)
              "child mutation")
        (is (equal "hello"
                   (getf (aref (getf (event-data (first-user-event (session-events source 0 nil :decode nil)))
                                     :content)
                               0)
                         :text)))
        (is (equal "child mutation"
                   (getf (aref (getf (event-data (first-user-event (session-events child 0 nil :decode nil)))
                                     :content)
                               0)
                         :text)))
        (is (equal "child" (session-header-id (session-header child))))
        (is (equal "/workspace" (session-header-cwd (session-header child))))
        (is (null (session-header-parent-session (session-header child))))
        (is (eq t (session-header-is-seeded-p (session-header child))))
        (is (eql (session-next-seq source) (session-inherited-event-count child)))))))

(test includes-stable-log-only-events-appended-after-a-closed-turn
  (multiple-value-bind (ctx store) (mount-store)
    (let ((source (create-session ctx "log-only-parent")))
      (append-closed-turn source 1 "hello")
      (session-append source :test/log-only (list :value "after execution"))
      (let* ((child (session-store-fork store ctx source nil "log-only-child"))
             (inherited (inherited-events child))
             (last-inherited (aref inherited (1- (length inherited)))))
        (is (equalp (session-events source 0 nil :decode nil) inherited))
        (is (eq :test/log-only (event-type last-inherited)))
        (is (equal (list :value "after execution") (event-data last-inherited)))))))

(test forks-from-an-earlier-boundary-even-with-an-open-tail
  (multiple-value-bind (ctx store) (mount-store)
    (let ((source (create-session ctx "parent")))
      (append-closed-turn source 1 "first")
      (let ((first-boundary (event-seq (last-event source))))
        (append-closed-turn source 2 "second")
        (append-open-turn source 3)
        (let ((child (session-store-fork store ctx source first-boundary "child-from-first")))
          (is (equalp (session-events source 0 (1+ first-boundary) :decode nil) (inherited-events child)))
          (is (eql (1+ first-boundary) (session-inherited-event-count child)))
          (let ((messages (session-derive-messages child)))
            (is (eql 1 (length messages)))
            (is (equal "first"
                       (getf (aref (message-content (aref messages 0)) 0) :text)))))))))

(test accepts-every-turn-end-reason-as-a-boundary
  (multiple-value-bind (ctx store) (mount-store)
    (let ((reasons (list (list :kind :completed)
                         (list :kind :aborted :reason (list :kind :user))
                         (list :kind :error :error (list :message "model failed" :code "UNKNOWN"))
                         (list :kind :aborted :reason (list :kind :disposed))
                         (list :kind :max-tokens)
                         (list :kind :interrupted))))
      (loop for reason in reasons
            for index from 0
            do (let ((source (create-session ctx (format nil "parent-~d" index))))
                 (session-append source :turn/start (list :turn 1))
                 (append-user source "hello")
                 (session-append source :turn/end (list :turn 1 :reason reason))
                 (let* ((child (session-store-fork store ctx source
                                                   (event-seq (last-event source))
                                                   (format nil "child-~d" index)))
                        (inherited (inherited-events child)))
                   (is (eq :turn/end (event-type (aref inherited (1- (length inherited))))))
                   (is (eql (session-next-seq source)
                            (session-inherited-event-count child)))))))))

(test marks-a-bracket-the-child-inherited-from-a-running-parent
  ;; The constructor placement's central claim: the parent's open bracket is
  ;; after no end-seed event, so its owner treats it as live; the child's copy is
  ;; before its own marker, so it belongs to the seed.
  (multiple-value-bind (ctx store) (mount-store)
    (let ((parent (create-session ctx "bracket-parent" (list :meta (list :cwd "/workspace")))))
      (append-closed-turn parent 1 "work")
      (let* ((open (session-append parent :test/bracket-open (list :id "op-1")))
             (child (session-store-fork store ctx parent nil "bracket-child"))
             (inherited (inherited-events child))
             (boundary (last-event child)))
        (is (eq open (last-event parent)))
        (is (not (some (lambda (event) (eq (event-type event) :session/end-seed))
                       (coerce (session-events parent 0 nil :decode nil) 'list))))
        (is (eq :session/end-seed (event-type boundary)))
        (is (> (event-seq boundary) (event-seq open)))
        (is (eql (1+ (event-seq open)) (session-first-live-seq child)))
        (is (eq :test/bracket-open
                (event-type (aref inherited (1- (length inherited))))))))))

(test rejects-invalid-boundaries-before-creating-a-child
  (multiple-value-bind (ctx store) (mount-store)
    (let ((empty (create-session ctx "empty")))
      (is (equal "INVALID_BOUNDARY"
                 (fork-error-code (lambda () (session-store-fork store ctx empty 0 "empty-child")))))
      (is (null (session-store-get store "empty-child"))))
    (let ((source (create-session ctx "parent")))
      (append-closed-turn source 1)
      (is (signalled-with "non-negative safe integer"
                          (lambda () (session-store-fork store ctx source -1 "negative"))))
      (is (signalled-with "non-negative safe integer"
                          (lambda () (session-store-fork store ctx source 1/2 "fraction"))))
      (is (signalled-with "non-negative safe integer"
                          (lambda () (session-store-fork store ctx source (+ +max-safe+ 1) "unsafe"))))
      (is (equal "INVALID_BOUNDARY"
                 (fork-error-code (lambda () (session-store-fork
                                              store ctx source (session-next-seq source)
                                              "past-end"))))))))

(test rejects-a-corrupted-live-source
  ;; A live log whose array index no longer matches the event's sequence number
  ;; is refused rather than forked into a child that is wrong at every position.
  ;; Reaching into the private log is the only way to build that state, which is
  ;; what the case is about.
  (multiple-value-bind (ctx store) (mount-store)
    (let ((source (create-session ctx "corrupt-parent")))
      (append-closed-turn source 1)
      (let ((log (eikonal.harness.native.session::%session-log source)))
        (setf (aref log 2) (list :type :turn/end :seq 99 :time 2
                                 :data (list :turn 1 :reason (list :kind :completed))))
        (is (equal "INVALID_BOUNDARY"
                   (fork-error-code (lambda () (session-store-fork store ctx source 2
                                                                   "corrupt-child")))))
        (is (null (session-store-get store "corrupt-child")))))))

(test rejects-an-unknown-or-stale-fork-source
  (multiple-value-bind (ctx store) (mount-store)
    (is (equal "SESSION_NOT_FOUND"
               (fork-error-code (lambda () (session-store-fork store ctx "missing")))))
    (is (equal "SESSION_NOT_FOUND"
               (fork-error-code (lambda () (session-store-fork
                                            store ctx (session-create "detached"))))))
    (create-session ctx "same-id")
    (is (equal "SESSION_NOT_LIVE"
               (fork-error-code (lambda () (session-store-fork
                                            store ctx (session-create "same-id"))))))))

(test rejects-a-boundary-inside-an-open-turn
  (multiple-value-bind (ctx store) (mount-store)
    (let ((cases (list (lambda (session)
                         (session-append session :turn/start (list :turn 1))
                         (event-seq (last-event session)))
                       (lambda (session)
                         (session-append session :turn/start (list :turn 1))
                         (session-append session :step/start (list :turn 1 :step 1))
                         (event-seq (last-event session)))
                       (lambda (session)
                         (append-open-turn session 1 "open")
                         (event-seq (last-event session)))
                       (lambda (session)
                         (session-append session :turn/start (list :turn 1))
                         (session-append session :step/start (list :turn 1 :step 1))
                         (append-assistant session "partial")
                         (event-seq (last-event session)))
                       (lambda (session)
                         (session-append session :turn/start (list :turn 1))
                         (session-append session :step/start (list :turn 1 :step 1))
                         (session-append session :assistant/message
                                         (list :turn 1 :step 1 :stream (vector)
                                               :message (encode-message
                                                   (create-assistant-message
                                                    (vector (list :type :tool-call
                                                                  :id "call-open"
                                                                  :name "bash"
                                                                  :arguments "{}"))
                                                    "mock" "mock")))
                                         :surface-op :append)
                         (session-append session :tool/call
                                         (list :turn 1 :step 1 :call-id "call-open"
                                               :name "bash" :arguments "{}"))
                         (event-seq (last-event session))))))
      (loop for build in cases
            for index from 0
            do (let* ((source (create-session ctx (format nil "open-~d" index)))
                      (boundary (funcall build source)))
                 (is (equal "OPEN_TURN"
                            (fork-error-code (lambda () (session-store-fork store ctx source
                                                                            boundary))))))))))

(test rejects-a-child-id-that-is-already-live
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((source (create-session ctx "parent"))
           (_ (progn (append-closed-turn source 1) nil)))
      (declare (ignore _))
      (create-session ctx "child")
      (is (equal "SESSION_ALREADY_EXISTS"
                 (fork-error-code (lambda () (session-store-fork store ctx source nil "child")))))
      ;; The id is checked before the boundary, so an open source still reports
      ;; the taken id rather than the open turn.
      (let ((open-source (create-session ctx "open-parent")))
        (session-append open-source :turn/start (list :turn 1))
        (is (equal "SESSION_ALREADY_EXISTS"
                   (fork-error-code (lambda () (session-store-fork store ctx open-source nil
                                                                   "child")))))))))
