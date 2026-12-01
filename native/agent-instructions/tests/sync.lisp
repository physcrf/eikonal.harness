;;;; sync.lisp --- inbox synchronization and the plugin's export shape
;;;;
;;;; Port of the `workspace context inbox synchronization' and `workspace context
;;;; plugin export shape' describe blocks of agent-instructions.spec.ts.

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

(test keeps-one-reusable-desired-context-when-recovery-contains-an-exact-duplicate
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "duplicate baseline")
    (sync-agent-instructions ctx agent)
    (let* ((desired (first (pending-instructions agent)))
           (duplicate (create-user-message (message-content desired)
                                           (message-source desired))))
      (inbox-append (agent-inbox agent) :next-step duplicate)
      (sync-agent-instructions ctx agent)
      (is (= 1 (length (pending-instructions agent))))
      (is (equal (message-id desired)
                 (message-id (first (pending-instructions agent))))))))

(test holds-back-a-dynamic-change-a-one-byte-positive-budget-cannot-represent
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 1))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/pkg/AGENTS.md" :file :content "tiny-budget rule")
    (let ((agent (stub-agent "/virtual-repo")))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "pkg/file.txt") :agent agent)
                         +accepted-result+)
      (sync-agent-instructions ctx agent)
      (is (zerop (length (inbox-next-step (agent-inbox agent))))))))

(test settles-same-scope-replacement-and-deletion-against-files
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "pending version one")
    (write-file (concatenate 'string root "/pkg/file.txt") "file")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (sync-agent-instructions ctx agent)
    (let ((first (first (pending-instructions agent))))
      (is (search "pending version one" (text-of first)))
      (let ((duplicate (create-user-message (message-content first) (message-source first))))
        (inbox-append (agent-inbox agent) :next-step duplicate)
        (write-file (concatenate 'string root "/pkg/AGENTS.md")
                    "pending version two with more detail")
        (tool-call ctx agent (join-path "pkg" "file.txt"))
        (sync-agent-instructions ctx agent)
        (let ((current (first (pending-instructions agent))))
          (is (= 1 (length (pending-instructions agent))))
          (is (not (equal (message-id duplicate) (message-id current))))
          (is (search "pending version two with more detail" (text-of current)))
          (is (not (search "pending version one" (text-of current))))
          (sb-posix:unlink (concatenate 'string root "/pkg/AGENTS.md"))
          (tool-call ctx agent (join-path "pkg" "file.txt"))
          (sync-agent-instructions ctx agent)
          (is (null (pending-instructions agent))))))))

(test keeps-a-completed-tool-projection-when-a-later-pre-step-aborts
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/a/AGENTS.md" :file :content "restored A")
    (recording-put fs "/virtual-repo/b/AGENTS.md" :file :content "restored B")
    (let ((agent (stub-agent "/virtual-repo")))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "a/file.txt") :agent agent)
                         +accepted-result+)
      (let ((controller (eikonal.harness.util.timeout:make-abort-signal)))
        (eikonal.harness.util.timeout:abort-signal-abort controller "abort pre-step reconciliation")
        (agent-dispatch-waterfall (agent-events ctx agent) 'agent/pre-step
                                  (list :messages (vector) :turn 1 :step 1 :signal controller)
                                  (lambda () (list :kind :enter :messages (vector)))))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "b/file.txt") :agent agent)
                         +accepted-result+)
      (sync-agent-instructions ctx agent)
      (let ((text (text-of (first (pending-instructions agent)))))
        (is (search "restored A" text))
        (is (search "restored B" text))))))

(test serializes-concurrent-final-results-and-merges-both-touched-scopes
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/a/AGENTS.md" :file :content "scope A")
    (recording-put fs "/virtual-repo/b/AGENTS.md" :file :content "scope B")
    (let ((agent (stub-agent "/virtual-repo")))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "a/file.txt") :agent agent)
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "b/file.txt") :agent agent)
                         +accepted-result+)
      (sync-agent-instructions ctx agent)
      (let ((text (text-of (first (pending-instructions agent)))))
        (is (search "scope A" text))
        (is (search "scope B" text))))))

(test enters-an-offline-correction-immediately-after-its-claimed-stale-context
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent (join-path root "pkg"))))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "old claimed rule")
    (synced ctx agent)
    (let ((claimed (harness.claim *harness* agent :next-step 1)))
      (write-file (concatenate 'string root "/pkg/AGENTS.md")
                  "new claimed rule with more detail")
      (let ((decision (agent-dispatch-waterfall
                       (agent-events ctx agent) 'agent/pre-step
                       (list :messages claimed :turn 1 :step 1 :signal +test-signal+)
                       (lambda () (list :kind :enter :messages claimed)))))
        (is (eq :enter (getf decision :kind)))
        (let ((messages (coerce (getf decision :messages) 'list)))
          (is (= 2 (length messages)))
          (is (eq (aref claimed 0) (first messages)))
          (is (search "old claimed rule" (text-of (first messages))))
          (is (search "new claimed rule with more detail" (text-of (second messages)))))
        (is (null (pending-instructions agent)))))))

(test mounts-as-a-native-service-without-publishing-a-tree-service
  ;; The original's export-shape case inspected the plugin class and its schema;
  ;; the native service is checked behaviorally instead: activation resolves the
  ;; row's configuration and marks the instance active, and `:provide nil' means
  ;; the surrounding tree gets no service key to resolve.
  (let* ((ctx (make-context))
         (home (scratch-dir)))
    (plug ctx 'local-file-system (list :cwd "/"))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    (multiple-value-bind (fiber service)
        (mount-agent-instructions ctx (list :max-bytes 65536 :dsh-home home))
      (unwind-protect
           (progn
             (is (and (typep service 'agent-instructions-service)
                      (service-active-p service)
                      (eql 65536 (getf (agent-instructions-service-resolved service)
                                       :max-bytes))))
             (is (null (context-get ctx :agent-instructions-service :strict nil))))
        (fiber-dispose fiber)))))
