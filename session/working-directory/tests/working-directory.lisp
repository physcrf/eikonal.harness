;;;; working-directory.lisp --- the committed value, its recovery, and its context

(in-package #:eikonal.harness.session.working-directory/tests)

(in-suite working-directory-suite)

;;; ---------------------------------------------------------------------------
;;; Committing a change
;;; ---------------------------------------------------------------------------

(test keeps-origin-metadata-and-other-sessions-independent
  "A change logs the new directory, leaves the header alone, and notifies the model."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (sibling (create-agent fixture :cwd root))
           (child (make-dir (join root "child")))
           (service (service-of fixture)))
      (is (equal child (working-directory-service-set service agent "child")))
      (is (equal child (working-directory-service-get service (agent-session agent))))
      (is (equal root (working-directory-service-get service (agent-session sibling))))
      (is (equal root (session-header-cwd (session-header (agent-session agent)))))
      (is (= 1 (length (change-events (agent-session agent)))))
      (let ((messages (claim fixture agent)))
        (is (= 1 (length messages)))
        (is (equal (format nil "The working directory changed from ~a to ~a."
                           (json root) (json child))
                   (message-text (first messages))))))))

(test restores-directory-state-from-the-log
  "A Session seeded with the committed events answers the changed directory."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (child (make-dir (join root "child")))
           (service (service-of fixture)))
      (working-directory-service-set service agent child)
      (let ((restored
              (session-create
               "restored"
               :header (list :version +session-format-version+
                             :id "restored" :created-at 0 :is-seeded nil :cwd root)
               :seed (session-events (agent-session agent) 0 nil :decode nil))))
        (is (equal child (working-directory-service-get service restored)))))))

(test exposes-the-directory-in-wire-observations-without-an-agent
  "The projection serves the effective directory to a cold reader."
  (with-wd-fixture (fixture)
    (let* ((ctx (getf fixture :ctx))
           (root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (child (make-dir (join root "moved")))
           (service (service-of fixture))
           (registry (cordis:context-get ctx +session-projections-service-name+))
           (without-origin (session-create "wire-without-origin")))
      (multiple-value-bind (value present)
          (json-object-field
           (getf (session-projection-registry-snapshot registry without-origin) :values)
           "workingDirectory")
        (is (not (null present)))
        (is (null value)))
      (is (equal root
                 (nth-value 0
                            (json-object-field
                             (getf (session-projection-registry-snapshot registry
                                                                        (agent-session agent))
                                   :values)
                             "workingDirectory"))))
      (working-directory-service-set service agent child)
      (let ((restored
              (session-create
               "wire-restored"
               :header (list :version +session-format-version+
                             :id "wire-restored" :created-at 0 :is-seeded nil :cwd root)
               :seed (session-events (agent-session agent) 0 nil :decode nil))))
        (is (equal child
                   (nth-value 0
                              (json-object-field
                               (getf (session-projection-registry-snapshot registry restored)
                                     :values)
                               "workingDirectory"))))
        (is (equal root (session-header-cwd (session-header restored))))))))

(test serializes-relative-changes-and-recovers-after-a-rejection
  "Each relative path resolves against the directory the previous one committed."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (service (service-of fixture)))
      (make-dir (join root "a/b"))
      (is (equal (join root "a") (working-directory-service-set service agent "a")))
      (is (equal (join root "a/b") (working-directory-service-set service agent "b")))
      (is (signalled-with "directory does not exist"
                          (lambda ()
                            (working-directory-service-set service agent "missing"))))
      (is (equal (join root "a") (working-directory-service-set service agent ".."))))))

;;; ---------------------------------------------------------------------------
;;; Recovery
;;; ---------------------------------------------------------------------------

(test returns-to-the-original-project-when-the-selected-directory-disappears
  "ENSURE recovers to the header's project and injects its own notice."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (child (make-dir (join root "temporary")))
           (service (service-of fixture)))
      (working-directory-service-set service agent child)
      (claim fixture agent)
      (remove-tree child)
      (is (equal root (working-directory-service-ensure service agent)))
      (let ((messages (claim fixture agent)))
        (is (= 1 (length messages)))
        (is (equal (format nil "The working directory ~a is unavailable. The working directory is now ~a."
                           (json child) (json root))
                   (message-text (first messages))))))))

(test reports-a-missing-original-project-and-permits-an-explicit-change
  "When both the selected directory and the origin are gone, only SET recovers."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (origin (make-dir (join root "original")))
           (agent (create-agent fixture :cwd origin))
           (service (service-of fixture)))
      (remove-tree origin)
      (is (signalled-with "directory does not exist"
                          (lambda ()
                            (working-directory-service-ensure service agent))))
      (is (equal root (working-directory-service-set service agent root))))))

;;; ---------------------------------------------------------------------------
;;; Refusals
;;; ---------------------------------------------------------------------------

(test rejects-files-empty-paths-and-cancelled-changes-without-changing-state
  "A refused change logs nothing and moves nothing."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (service (service-of fixture))
           (signal (make-abort-signal)))
      (make-file (join root "file"))
      (is (signalled-with "directory does not exist"
                          (lambda () (working-directory-service-set service agent "file"))))
      (is (signalled-with "cd must not be empty"
                          (lambda () (working-directory-service-set service agent ""))))
      (abort-signal-abort signal "cancelled directory change")
      (is (signalled-with "aborted"
                          (lambda ()
                            (working-directory-service-set service agent root
                                                           :signal signal))))
      (is (equal root (working-directory-service-get service (agent-session agent))))
      (is (null (change-events (agent-session agent)))))))

(test keeps-unchanged-reads-and-changes-free-of-transition-notices
  "Validating the current directory or setting it again injects nothing."
  (with-wd-fixture (fixture)
    (let* ((root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (service (service-of fixture)))
      (is (equal root (working-directory-service-ensure service agent)))
      (is (equal root (working-directory-service-set service agent root)))
      (is (null (claim fixture agent)))
      (is (null (change-events (agent-session agent)))))))

;;; ---------------------------------------------------------------------------
;;; Deployment fallback
;;; ---------------------------------------------------------------------------

(test answers-and-records-the-configured-fallback-for-a-session-without-a-project
  "A Session with no project starts at DEFAULT-DIRECTORY and records it on first use."
  (let ((fallback (make-scratch-dir)))
    (with-wd-fixture (fixture :default-directory fallback)
      (let* ((agent (create-agent fixture))
             (service (service-of fixture)))
        (is (equal fallback
                   (working-directory-service-get service (agent-session agent))))
        (is (equal fallback (working-directory-service-ensure service agent)))
        (is (equal fallback
                   (working-directory-service-get service (agent-session agent))))
        (is (= 1 (length (change-events (agent-session agent)))))))))

(test refuses-a-relative-configured-directory
  "The constructor knob must be absolute."
  (let ((ctx (cordis:make-context))
        (root (make-scratch-dir)))
    (unwind-protect
         (progn
           (mount-agent-loop-test-dependencies ctx)
           (plug ctx 'local-file-system (list :cwd root))
           (is (signalled-with "defaultDirectory must be absolute"
                               (lambda ()
                                 (plug ctx 'working-directory-service
                                       (list :default-directory "relative/path"))))))
      (ignore-errors (cordis:fiber-dispose (cordis:context-fiber ctx))))))

;;; ---------------------------------------------------------------------------
;;; Model context
;;; ---------------------------------------------------------------------------

(test provides-required-context-instead-of-a-system-prompt-directory
  "Assembly validates the directory and names it in the runtime-context snapshot."
  (with-wd-fixture (fixture)
    (let* ((ctx (getf fixture :ctx))
           (root (getf fixture :root))
           (agent (create-agent fixture :cwd root))
           (child (make-dir (join root "child")))
           (service (service-of fixture))
           (prompts (cordis:context-get ctx +system-prompt-service-name+)))
      (working-directory-service-set service agent child)
      (let ((snapshot (render-context-snapshot
                       (system-prompt-assemble prompts ctx (list :agent agent)))))
        (is (search (format nil "Current working directory: ~a." (json child)) snapshot)))
      (remove-tree child)
      (let ((snapshot (render-context-snapshot
                       (system-prompt-assemble prompts ctx (list :agent agent)))))
        (is (search (format nil "Current working directory: ~a." (json root)) snapshot))))))

(test contributes-nothing-without-an-agent
  "An agentless assembly renders no directory context."
  (with-wd-fixture (fixture)
    (let* ((ctx (getf fixture :ctx))
           (prompts (cordis:context-get ctx +system-prompt-service-name+)))
      (is (not (search "Current working directory:"
                       (render-context-snapshot (system-prompt-assemble prompts ctx))))))))
