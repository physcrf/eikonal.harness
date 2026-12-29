;;;; durable-retention.lisp --- a failed setup keeps its durable history

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(defun mount-native-jsonl-persistence (ctx root)
  "Mount the native JSONL persistence backend under the seam key."
  (host:context-mount-bundle
   ctx
   (list (eikonal.harness.native.session-persistence-jsonl:make-jsonl-session-persistence
          :context ctx
          :configuration
          (eikonal.harness.native.session-persistence-jsonl:make-jsonl-session-persistence-config
           (list :root root))))
   :provide (list (cons :jsonl-session-persistence
                        eikonal.harness.native.session-persistence:+session-persistence-service-name+))))

(defvar *retention-counter* 0
  "Makes every scratch root this run mints distinct.")

(defun retention-root ()
  "Create a private scratch directory for one durable-history case."
  (let ((path (format nil "~a/dsh-agent-loop-retention-~d-~6,'0x"
                      (string-right-trim "/" (namestring (uiop:temporary-directory)))
                      (incf *retention-counter*) (random #x1000000))))
    (ensure-directories-exist (concatenate 'string path "/"))
    path))

(defun remove-retention-root (path)
  "Remove PATH and everything below it, ignoring failures."
  (ignore-errors (uiop:delete-directory-tree (pathname path) :validate t :if-does-not-exist :ignore)))

(test a-failed-setup-retains-its-durable-history-and-resume-recovers-it
  ;; 0.2.1-rc.3: setup runs after the session is published, so the events it
  ;; writes are already durable when it throws.  The failed identity cannot be
  ;; created again, and the history is reachable through resume.
  (let* ((root (retention-root))
         (ctx (make-context))
         (id "setup-failure-durable")
         (persistence nil))
    (unwind-protect
         (progn
           ;; PERSISTENCE is a constructor argument of the native loop, so the
           ;; backend is mounted before the loop and handed to it below.
           (mount-deployments ctx)
           (mount-native-jsonl-persistence ctx root)
           (mount-native-agent-loop ctx :configuration (list :agents #()))
           (setf persistence (context-get ctx +session-persistence-service-name+))
           (is (not (null persistence)))
           (llm-register-adapter ctx (list "mock") (make-instance 'mock-adapter))
           (multiple-value-bind (value condition)
               (caught
                (lambda ()
                  (agent-loop-create
                   (loop-service ctx) id +mock-route+ nil
                   ;; AGENT-LOOP-CREATE's setup takes the agent itself; the factory
                   ;; path passes the agent context as well.
                   :setup (lambda (agent)
                            (session-append (agent-session agent)
                                            :user/message
                                            (create-user-message
                                             (vector (list :type :text :text "setup wrote"))
                                             (list :kind :user))
                                            :surface-op :append)
                            (error "boom")))))
             (declare (ignore value))
             (is (search "boom" (princ-to-string condition))))
           ;; The durable log still holds what setup wrote before it threw.
           (let* ((handle (session-persistence-open persistence id :read))
                  (events (getf (session-handle-read handle) :events)))
             (is (not (null (find :user/message events :key #'event-type))))
             (session-handle-close handle))
           ;; The same identity cannot be created again: its stored session exists,
           ;; so the caller must resume it.
           (multiple-value-bind (value condition)
               (caught (lambda ()
                         (agent-loop-create (loop-service ctx) id +mock-route+)))
             (declare (ignore value))
             (is (not (null condition))))
           ;; Resume recovers the durable marker and publishes the agent.
           (let* ((resumed (agent-factory-resume
                            (loop-service ctx) ctx
                            (list :resume-session-id id :agent-options +mock-route+)))
                  (agent (getf resumed :agent)))
             (is (not (null agent)))
             (is (not (null (find :user/message (session-events (agent-session agent) 0 nil :decode nil)
                                  :key #'event-type))))
             (dispose-handle resumed)))
      (ignore-errors (host:fiber-dispose (host:context-fiber ctx)))
      (remove-retention-root root))))

(test a-resume-with-an-open-turn-closes-it-through-the-append-seam
  ;; The crash tail has an open step; resume synthesizes step/end + turn/end.
  ;; INTERRUPTED-TURN-CLOSERS answers a list, while an append batch is one JSON
  ;; array; handing that list straight to SESSION-HANDLE-APPEND made the JSON
  ;; snapshot read the batch as a malformed plist and every resume fail with
  ;; "not losslessly JSON-serializable".  This case pins the boundary.
  (let* ((root (retention-root))
         (ctx (make-context))
         (id "resume-open-turn")
         (persistence nil))
    (unwind-protect
         (progn
           (mount-deployments ctx)
           (mount-native-jsonl-persistence ctx root)
           (mount-native-agent-loop ctx :configuration (list :agents #()))
           (setf persistence (context-get ctx +session-persistence-service-name+))
           (llm-register-adapter ctx (list "mock") (make-instance 'mock-adapter))
           ;; Create a durable session, then release it so it can be reopened
           ;; exactly as a crashed process would leave it.
           (let* ((created (agent-factory-create-agent
                            (loop-service ctx) ctx
                            (list :session-id id :agent-options +mock-route+)))
                  (agent (getf created :agent)))
             ;; Materialize the log before releasing it, the way a turn that
             ;; ended in a crash would have.
             (session-append (agent-session agent)
                             :user/message
                             (create-user-message
                              (vector (list :type :text :text "before the crash"))
                              (list :kind :user))
                             :surface-op :append)
             (dispose-handle created))
           (let ((handle (session-persistence-open persistence id :write)))
             (unwind-protect
                  (let* ((events (getf (session-handle-read handle) :events))
                         (seq (length events)))
                    (session-handle-append
                     handle
                     (vector (list :type :turn/start :seq seq :time seq
                                   :data (list :turn 1))
                             (list :type :step/start :seq (1+ seq) :time (1+ seq)
                                   :data (list :turn 1 :step 1)))))
               (session-handle-close handle)))
           (let* ((resumed (agent-factory-resume
                            (loop-service ctx) ctx
                            (list :resume-session-id id
                                  :agent-options +mock-route+)))
                  (agent (getf resumed :agent)))
             (is (not (null agent)))
             (let ((types (event-types (agent-session agent))))
               (is (member :step/end types))
               (is (member :turn/end types)))
             (dispose-handle resumed)))
      (ignore-errors (host:fiber-dispose (host:context-fiber ctx)))
      (remove-retention-root root))))
