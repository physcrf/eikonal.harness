;;;; nested.lisp --- the dynamic nested-context and projection-lifecycle cases
;;;;
;;;; Port of the `dynamic nested workspace context injection' describe block of
;;;; agent-instructions.spec.ts, driven through the production AgentLoop testkit
;;;; (eikonal.harness.test-support.agent-loop-testkit).  A `read' fixture replaces ToolFs's
;;;; own tool — the loader only reads the final result's name and `file_path', so
;;;; a fixture that fails on a missing path reproduces everything the loader sees.
;;;;
;;;; Not ported from the block, with the reason:
;;;;   - `projects a successful file result even when a later sibling aborts the
;;;;     step' scripts a streaming model (`MockAdapter') and drives real turns; the
;;;;     port has no mock streaming adapter for this package.
;;;;   - `warns when an asynchronous file-result projection fails' mocks the
;;;;     production Inbox's `prepend' to throw and spies on `logger.warn'; the
;;;;     port's inbox is a CLOS class, and the projection's failure path is the
;;;;     same `handler-case' the disposal case already covers.
;;;;   - the `tools/post-execute' / nested-dispatch cases (`preserves a downstream
;;;;     canonical value replacement …', `does not attach discovered instructions
;;;;     when a downstream listener blocks the tool call', `does not project a
;;;;     file touch when an outer post-execute listener blocks …', `projects a
;;;;     successful nested file result independently of a blocked composite
;;;;     result', `defers a nested file projection until the enclosing step
;;;;     commits') drive the tool registry's post-execute waterfall and parented
;;;;     sub-dispatch; those are native/tools' own suite's fixtures.
;;;;   - `merges a recovered pending context with a fresh touched scope' and the
;;;;     resumed-prefix cases need a durable inbox projection replayed across two
;;;;     sessions; the tombstone and resume cases here cover the same reconcile
;;;;     contract without the second session.

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

;;; ---------------------------------------------------------------------------
;;; Scaffolding
;;; ---------------------------------------------------------------------------

(defvar *harness* nil
  "The production loop harness the current case's agents are created from.")

(defvar *call-counter* 0)

(defparameter +test-signal+ (eikonal.harness.util.timeout:make-abort-signal)
  "A never-aborted signal the non-abort cases hand to a call.")

(defun fresh-call-id ()
  (format nil "nested-call-~d" (incf *call-counter*)))

(defclass recording-file-system (file-system)
  ((entries :initform (make-hash-table :test 'equal) :accessor recording-entries)
   (throw-on-stat :initform (make-hash-table :test 'equal) :accessor recording-throw-on-stat)
   (throw-on-read :initform (make-hash-table :test 'equal) :accessor recording-throw-on-read)
   (omit-sizes :initform (make-hash-table :test 'equal) :accessor recording-omit-sizes)
   (read-targets :initform '() :accessor recording-read-targets)
   (signals :initform '() :accessor recording-signals))
  (:documentation
   "The spec's RecordingFileSystem: a seeded virtual tree with stubbable failures.

The source mounted this as a Cordis plugin that registered itself under the
seam's pinned \"fs\" name.  It is a native service here: the fixture constructs it
with :NAME and the shared testkit mounts it through the native host, which
maps that name onto +FS-SERVICE-NAME+."))

(defun recording-put (fs path type &key content version)
  "Seed PATH in FS's virtual tree."
  (setf (gethash path (recording-entries fs))
        (list :type type :content content :version version))
  fs)

(defmethod file-system-sandbox-mode ((fs recording-file-system))
  (declare (ignore fs))
  nil)

(defmethod file-system-resolve ((fs recording-file-system) path &key cwd signal)
  (when signal (push signal (recording-signals fs)))
  (let ((absolute (normalize-path (join-path (or cwd "/") path))))
    (list :target-key absolute :display-path absolute)))

(defmethod file-system-stat ((fs recording-file-system) target &optional signal)
  (when signal (push signal (recording-signals fs)))
  (let* ((key (fs-target-target-key target))
         (entry (progn (when (gethash key (recording-throw-on-stat fs))
                         (error "stat failed: ~a" key))
                       (gethash key (recording-entries fs)))))
    (when entry
      (list* :version (or (getf entry :version)
                          (format nil "v:~a:~a:~a" key (getf entry :type)
                                  (or (getf entry :content) "")))
             :type (getf entry :type)
             (when (and (stringp (getf entry :content))
                        (not (gethash key (recording-omit-sizes fs))))
               (list :size (%bytes (getf entry :content))))))))

(defmethod file-system-read-text ((fs recording-file-system) target &optional signal)
  (when signal (push signal (recording-signals fs)))
  (or (getf (gethash (fs-target-target-key target) (recording-entries fs)) :content) ""))

(defmethod file-system-stream-text ((fs recording-file-system) target &optional signal)
  (when signal (push signal (recording-signals fs)))
  (let* ((key (fs-target-target-key target)))
    (push key (recording-read-targets fs))
    (when (gethash key (recording-throw-on-read fs))
      (error "read failed: ~a" key))
    (let ((content (or (getf (gethash key (recording-entries fs)) :content) "")))
      (vector (subseq content 0 (ceiling (length content) 2))
              (subseq content (ceiling (length content) 2))))))

(defmethod file-system-list-dir ((fs recording-file-system) target &optional signal)
  (declare (ignore fs target signal))
  (vector))

(defun read-fixture (ctx)
  "A `read'-named fixture that fails on a missing path, standing in for ToolFs."
  (define-content-tool-fixture
    (list :name "read" :description "test read"
          :parameters (list "file_path" (list "type" "string"))
          :execute (lambda (args exec)
                     (let* ((path (json-object-field args "file_path"))
                            (agent (execution-agent exec))
                            (cwd (and agent (session-header-cwd
                                             (session-header (agent-session agent)))))
                            (fs (host:context-get ctx +fs-service-name+))
                            (target (file-system-resolve fs path :cwd cwd)))
                       (unless (file-system-stat fs target)
                         (error (make-fs-error (format nil "not found: ~a" path)
                                               +fs-not-found-code+)))
                       (vector (list :type :text :text "ok")))))))

(defun boot-base (ctx)
  "Mount dependencies, the turn boundary, the read fixture, and the harness."
  (mount-agent-loop-test-dependencies ctx)
  (session-projection-registry-register
   (host:context-get ctx +session-projections-service-name+) ctx
   +turn-boundary-projection-definition+)
  (let ((harness (mount-agent-loop-test-harness ctx)))
    (tool-runtime-register (host:context-get ctx +tool-runtime-service-name+)
                           ctx (read-fixture ctx))
    harness))

(defun mount-recording-filesystem (ctx)
  "Mount the in-memory recording filesystem over CTX, under the `fs` key."
  (eikonal.harness.test-support.fs-testkit:mount-native-fs
   ctx (make-instance 'recording-file-system :name :recording-file-system)))

(defun boot-recording (config)
  "Mount the recording filesystem, the harness, and the loader.
Answers (VALUES CTX FS)."
  (let ((ctx (make-context)))
    (mount-recording-filesystem ctx)
    (setf *harness* (boot-base ctx))
    (mount-agent-instructions ctx config)
    (values ctx (host:context-get ctx +fs-service-name+))))

(defun boot-local (config)
  "Mount the local filesystem, the harness, and the loader; answers CTX."
  (let ((ctx (make-context)))
    (mount-local-filesystem ctx "/")
    (setf *harness* (boot-base ctx))
    (mount-agent-instructions ctx config)
    ctx))

(defun stub-agent (cwd &key seed)
  "A production Agent over a fresh Session at CWD, optionally reseeded."
  (let ((agent (harness.create *harness* (format nil "agent-instructions-~d"
                                                 (incf *agent-counter*))
                               '() (list :cwd cwd))))
    (dolist (event seed)
      (session-append (agent-session agent) (getf event :type) (getf event :data)
                      :surface-op (getf event :surface-op)
                      :source-event-seqs (getf event :source-event-seqs)))
    agent))

(defun pending-instructions (agent)
  (coerce (remove-if-not (lambda (message)
                           (eq (message-source-kind (message-source message))
                               :agent-instructions))
                         (inbox-next-step (agent-inbox agent)))
          'list))

(defun agent-instructions-of (agent)
  (or (first (pending-instructions agent))
      (error "no agent-instructions message is pending")))

(defun sync-agent-instructions (ctx agent)
  (agent-dispatch-waterfall
   (agent-events ctx agent) 'agent/pre-step
   (list :messages (vector) :turn 1 :step 1 :signal +test-signal+)
   (lambda () (list :kind :enter :messages (vector)))))

(defun synced (ctx agent)
  (sync-agent-instructions ctx agent)
  (agent-instructions-of agent))

(defun append-additional-contexts (ctx agent)
  "Claim the pending context, append it durably, and answer its last sequence."
  (sync-agent-instructions ctx agent)
  (let ((last nil))
    (dolist (message (coerce (harness.claim *harness* agent :next-step 1) 'list))
      (when (eq (message-source-kind (message-source message)) :agent-instructions)
        (let ((event (session-append (agent-session agent) :user/message message
                                     :surface-op :append)))
          (host:context-emit ctx 'session/event (agent-session agent) event)
          (setf last (event-seq event)))))
    last))

(defun compose-baseline-prefix (ctx agent)
  "Queue the baseline, claim it, and enter it through a second pre-step."
  (sync-agent-instructions ctx agent)
  (let* ((claimed (harness.claim *harness* agent :next-step 1))
         (decision (agent-dispatch-waterfall
                    (agent-events ctx agent) 'agent/pre-step
                    (list :messages claimed :turn 1 :step 2 :signal +test-signal+)
                    (lambda () (list :kind :enter :messages claimed)))))
    (dolist (message (coerce (getf decision :messages) 'list))
      (let ((event (session-append (agent-session agent) :user/message message
                                   :surface-op :append)))
        (host:context-emit ctx 'session/event (agent-session agent) event)))))

(defun baseline-events (agent)
  (remove-if-not (lambda (event)
                   (and (eq (event-type event) :user/message)
                        (eq (message-source-kind (getf (event-data event) :source))
                            :agent-instructions)
                        (eq (getf (getf (event-data event) :source) :baseline) t)))
                 (coerce (session-events (agent-session agent) 0 nil :decode nil) 'list)))

(defun tool-call (ctx agent path &key signal)
  (tool-runtime-execute
   (host:context-get ctx +tool-runtime-service-name+)
   (list :call-id (fresh-call-id) :name "read"
         :arguments (list "file_path" path)
         :signal (or signal +test-signal+) :agent agent)))

(defun stub-exec (&key (name "read") arguments agent signal)
  (list :token (gensym "exec") :call-id (fresh-call-id)
        :name name :arguments arguments :agent agent
        :signal (or signal +test-signal+)))

(defparameter +accepted-result+
  (list :is-error nil :content (vector (list :type :text :text "ok")) :value 'null))

(defun emit-tools-result (ctx exec result)
  (host:context-emit ctx 'tools/result exec result))

(defun text-of (message)
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) "")) (message-content message))))

(defun change-of (message)
  "The changes MESSAGE's source carries, as a list."
  (coerce (or (getf (message-source message) :changes) (vector)) 'list))

(defun change-for (message scope)
  (find scope (change-of message) :key (lambda (change) (getf change :scope)) :test #'equal))

;;; ---------------------------------------------------------------------------
;;; Pure and cache state
;;; ---------------------------------------------------------------------------

(test builds-persisted-digest-state-without-inventing-a-provider-version
  (let* ((state (baseline-instruction-state
                 (list (make-loaded-instruction-file
                        :absolute-path "/repo/AGENTS.md"
                        :display-path "AGENTS.md"
                        :content "root rule"))))
         (change (gethash (candidate-scope-key "." "AGENTS.md")
                          (instruction-baseline-state-changes state))))
    (is (eq :set (instruction-change-action change)))
    (is (equal "AGENTS.md" (instruction-change-path change)))
    (is (= 40 (length (instruction-change-digest change))))
    (is (zerop (hash-table-count
                (instruction-baseline-state-versions state))))))

(test creates-and-releases-version-cache-state-only-for-non-empty-updates
  (let* ((ctx (boot-recording (list :max-bytes 65536)))
         (agent (stub-agent "/repo"))
         (cache (instruction-version-cache))
         (change (make-instruction-change
                  :action :set :scope (candidate-scope-key "." "AGENTS.md")
                  :path "AGENTS.md" :digest "digest")))
    (declare (ignore ctx))
    (apply-instruction-version-updates (agent-session agent) '() cache)
    (is (null (gethash (agent-session agent) cache)))
    (apply-instruction-version-updates
     (agent-session agent)
     (list (make-instruction-version-update
            :change change
            :state (make-instruction-version-state
                    :path "AGENTS.md" :version "v1"
                    :digest "digest" :trimmed-digest "trimmed")))
     cache)
    (is (gethash (candidate-scope-key "." "AGENTS.md") (gethash (agent-session agent) cache)))
    (apply-instruction-version-updates
     (agent-session agent)
     (list (make-instruction-version-update
            :change (make-instruction-change
                     :action :remove
                     :scope (candidate-scope-key "." "AGENTS.md")
                     :path "AGENTS.md")))
     cache)
    (is (null (gethash (agent-session agent) cache)))))

;;; ---------------------------------------------------------------------------
;;; The projection lifecycle
;;; ---------------------------------------------------------------------------

(test does-not-refresh-dynamic-instructions-after-the-tool-signal-is-aborted
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/pkg/AGENTS.md" :file :content "nested")
    (let* ((agent (stub-agent "/virtual-repo"))
           (controller (eikonal.harness.util.timeout:make-abort-signal)))
      (eikonal.harness.util.timeout:abort-signal-abort controller "cancel dynamic reconciliation")
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "pkg/file.txt")
                                    :agent agent :signal controller)
                         +accepted-result+)
      (is (null (recording-signals fs)))
      (is (null (pending-instructions agent))))))

(test finishes-a-committed-file-result-projection-after-the-tool-signal-ends
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (declare (ignore fs))
    (recording-put (host:context-get ctx +fs-service-name+) "/virtual-repo/.git" :directory)
    (recording-put (host:context-get ctx +fs-service-name+) "/virtual-repo/pkg/AGENTS.md"
                   :file :content "nested package rule")
    (let* ((agent (stub-agent "/virtual-repo"))
           (controller (eikonal.harness.util.timeout:make-abort-signal)))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "pkg/file.txt")
                                    :agent agent :signal controller)
                         +accepted-result+)
      (eikonal.harness.util.timeout:abort-signal-abort controller "tool execution ended")
      (is (search "nested package rule" (text-of (agent-instructions-of agent)))))))

(test seeds-closed-step-state-from-existing-session-history
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/pkg/AGENTS.md" :file :content "nested package rule")
    (let ((agent (stub-agent "/virtual-repo")))
      (session-append (agent-session agent) :turn/start (list :turn 1))
      (session-append (agent-session agent) :step/start (list :turn 1 :step 1))
      (session-append (agent-session agent) :step/end (list :turn 1 :step 1))
      (session-append (agent-session agent) :turn/end
                      (list :turn 1 :reason (list :kind :completed)))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "pkg/file.txt") :agent agent)
                         +accepted-result+)
      (is (search "nested package rule" (text-of (agent-instructions-of agent)))))))

(test ignores-failed-aborted-agentless-and-non-file-final-results
  (multiple-value-bind (ctx fs)
      (boot-recording (list :max-bytes 65536))
    (let ((agent (stub-agent "/"))
          (aborted (eikonal.harness.util.timeout:make-abort-signal)))
      (eikonal.harness.util.timeout:abort-signal-abort aborted "cancelled")
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "file.txt"))
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "failed/file.txt") :agent agent)
                         (list :is-error t :content (vector)))
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" "aborted/file.txt")
                                    :agent agent :signal aborted)
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :arguments 'null :agent agent)
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :arguments '() :agent agent)
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" 1) :agent agent)
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :arguments (list "file_path" " ") :agent agent)
                         +accepted-result+)
      (emit-tools-result ctx
                         (stub-exec :name "composite" :arguments '() :agent agent)
                         +accepted-result+)
      (is (null (recording-signals fs)))
      (is (null (pending-instructions agent))))))

(test cleans-up-its-tools-result-listener-when-the-plugin-fiber-is-disposed
  (let ((ctx (make-context)))
    (mount-local-filesystem ctx "/")
    (setf *harness* (boot-base ctx))
    (let* ((root (scratch-dir))
           (fiber (mount-agent-instructions
                   ctx (list :dsh-home (scratch-dir) :max-bytes 65536))))
      (mkdirs (concatenate 'string root "/.git"))
      (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
      (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
      (host:fiber-dispose fiber)
      (let ((agent (stub-agent root)))
        (let ((result (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
          (is (null (getf result :is-error)))
          (is (null (getf result :additional-contexts))))
        (is (null (pending-instructions agent)))))))

;;; ---------------------------------------------------------------------------
;;; Attaching, replacing, and removing nested candidates
;;; ---------------------------------------------------------------------------

(test attaches-newly-discovered-nested-instructions-after-a-successful-file-read
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "baseline root rule")
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (let ((result (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
      (is (null (getf result :is-error))))
    (let ((message (synced ctx agent)))
      (is (eq :agent-instructions (message-source-kind (message-source message))))
      (is (eq :instructions (message-source-form (message-source message))))
      (let ((change (change-for message (candidate-scope-key "pkg" "AGENTS.md"))))
        (is (eq :set (getf change :action)))
        (is (equal (join-path "pkg" "AGENTS.md") (getf change :path)))
        (is (= 40 (length (getf change :digest)))))
      (let ((text (text-of message)))
        (is (search (format nil "Additional instructions from: ~a" (join-path "pkg" "AGENTS.md")) text))
        (is (search "nested package rule" text))
        (is (not (search "<agent-instructions" text)))
        (is (search "baseline root rule" text))))))

(test loads-every-configured-instruction-candidate-present-in-a-nested-scope
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536
                                :instruction-file-candidates
                                (vector "CLAUDE.local.md" "AGENTS.md" "CLAUDE.md"))))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "native package rule")
    (write-file (concatenate 'string root "/pkg/CLAUDE.local.md") "local package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
    (let ((text (text-of (synced ctx agent))))
      (is (search (format nil "Additional instructions from: ~a"
                          (join-path "pkg" "CLAUDE.local.md")) text))
      (is (search "local package rule" text))
      (is (search (format nil "Additional instructions from: ~a"
                          (join-path "pkg" "AGENTS.md")) text))
      (is (search "native package rule" text))
      (is (< (search (join-path "pkg" "CLAUDE.local.md") text)
             (search (join-path "pkg" "AGENTS.md") text))))))

(test attaches-a-nested-base-file-and-its-local-overlay-together-by-default
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "baseline root rule")
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested base rule")
    (write-file (concatenate 'string root "/pkg/AGENTS.local.md") "nested local rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
    (let ((message (synced ctx agent)))
      (is (change-for message (candidate-scope-key "pkg" "AGENTS.md")))
      (is (change-for message (candidate-scope-key "pkg" "AGENTS.local.md")))
      (let ((text (text-of message)))
        (is (search "nested base rule" text))
        (is (search "nested local rule" text))))))

(test does-not-attach-a-nested-local-overlay-when-the-overlay-is-disabled
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536
                                :local-instruction-file-candidates (vector))))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested base rule")
    (write-file (concatenate 'string root "/pkg/AGENTS.local.md") "nested local rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
    (let ((text (text-of (synced ctx agent))))
      (is (search "nested base rule" text))
      (is (not (search (join-path "pkg" "AGENTS.local.md") text))))))

(test does-not-attach-nested-instructions-again-once-a-path-has-been-loaded
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (let ((first (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
      (append-additional-contexts ctx agent)
      (let ((second (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
        (is (null (getf first :additional-contexts)))
        (is (null (getf second :additional-contexts)))
        (is (null (pending-instructions agent)))))))

(test replaces-previously-loaded-instructions-when-the-same-file-content-changes
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "old package rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (append-additional-contexts ctx agent)
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "new package rule with more detail")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((message (synced ctx agent)))
      (is (equal (list (list :action :replace :scope (candidate-scope-key "pkg" "AGENTS.md")
                             :path (join-path "pkg" "AGENTS.md")
                             :digest (getf (change-for message
                                                       (candidate-scope-key "pkg" "AGENTS.md"))
                                           :digest)))
                 (change-of message)))
      (is (string= (format nil "~{~a~^~%~}"
                           (list "<system-reminder>"
                                 (format nil "Updated instructions from: ~a"
                                         (join-path "pkg" "AGENTS.md"))
                                 ""
                                 "This file changed after it was loaded. Use the following content instead of the previously loaded instructions from this file."
                                 ""
                                 "new package rule with more detail"
                                 "</system-reminder>"))
                   (text-of message))))))

(test reconciles-distinct-sibling-candidates-as-independent-scopes
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "native package rule")
    (write-file (concatenate 'string root "/pkg/CLAUDE.md") "sibling package rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((text (text-of (synced ctx agent))))
      (is (search "native package rule" text))
      (is (search "sibling package rule" text)))
    (append-additional-contexts ctx agent)
    (sb-posix:unlink (concatenate 'string root "/pkg/AGENTS.md"))
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((message (synced ctx agent)))
      (is (equal (list (list :action :remove :scope (candidate-scope-key "pkg" "AGENTS.md")
                             :path (join-path "pkg" "AGENTS.md")))
                 (change-of message)))
      (is (search (format nil "Instructions removed: ~a" (join-path "pkg" "AGENTS.md"))
                  (text-of message)))
      (is (not (search "sibling package rule" (text-of message)))))))

(test drops-a-newly-discovered-sibling-whose-content-duplicates-an-earlier-candidate
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested rule")
    (write-file (concatenate 'string root "/pkg/CLAUDE.md") "nested rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
    (let ((message (synced ctx agent)))
      (is (equal (list (list :action :set :scope (candidate-scope-key "pkg" "AGENTS.md")
                             :path (join-path "pkg" "AGENTS.md")
                             :digest (getf (change-for message
                                                       (candidate-scope-key "pkg" "AGENTS.md"))
                                           :digest)))
                 (change-of message)))
      (is (= 1 (count-occurrences "nested rule" (text-of message))))
      (is (not (search (join-path "pkg" "CLAUDE.md") (text-of message)))))))

(test removes-a-previously-rendered-sibling-once-its-content-becomes-a-duplicate
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "canonical nested rule")
    (write-file (concatenate 'string root "/pkg/CLAUDE.md") "initial divergent nested rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((first (text-of (synced ctx agent))))
      (is (search "canonical nested rule" first))
      (is (search "initial divergent nested rule" first)))
    (append-additional-contexts ctx agent)
    (write-file (concatenate 'string root "/pkg/CLAUDE.md") "canonical nested rule")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((message (synced ctx agent)))
      (is (equal (list (list :action :remove :scope (candidate-scope-key "pkg" "CLAUDE.md")
                             :path (join-path "pkg" "CLAUDE.md")))
                 (change-of message)))
      (is (search (format nil "Instructions removed: ~a" (join-path "pkg" "CLAUDE.md"))
                  (text-of message))))))

(test removes-an-unchanged-sibling-when-an-earlier-candidate-changes-to-match
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "primary nested rule")
    (write-file (concatenate 'string root "/pkg/CLAUDE.md") "secondary nested rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (append-additional-contexts ctx agent)
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "secondary nested rule")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let* ((message (synced ctx agent))
           (changes (change-of message))
           (replace (find (candidate-scope-key "pkg" "AGENTS.md") changes
                          :key (lambda (change) (getf change :scope)) :test #'equal))
           (remove (find (candidate-scope-key "pkg" "CLAUDE.md") changes
                         :key (lambda (change) (getf change :scope)) :test #'equal)))
      (is (eq :replace (getf replace :action)))
      (is (eq :remove (getf remove :action)))
      (is (search (format nil "Instructions removed: ~a" (join-path "pkg" "CLAUDE.md"))
                  (text-of message)))
      (is (search (format nil "Updated instructions from: ~a" (join-path "pkg" "AGENTS.md"))
                  (text-of message))))))

(test removes-previously-loaded-instructions-when-no-candidate-remains
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "package rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (append-additional-contexts ctx agent)
    (sb-posix:unlink (concatenate 'string root "/pkg/AGENTS.md"))
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((message (synced ctx agent)))
      (is (equal (list (list :action :remove :scope (candidate-scope-key "pkg" "AGENTS.md")
                             :path (join-path "pkg" "AGENTS.md")))
                 (change-of message)))
      (is (string= (format nil "~{~a~^~%~}"
                           (list "<system-reminder>"
                                 (format nil "Instructions removed: ~a" (join-path "pkg" "AGENTS.md"))
                                 ""
                                 "The previously loaded instructions from this file no longer apply."
                                 "</system-reminder>"))
                   (text-of message))))))

(test removes-a-previously-loaded-instruction-file-once-it-resolves-to-a-directory
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "package rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (is (search "package rule" (text-of (synced ctx agent))))
    (append-additional-contexts ctx agent)
    (sb-posix:unlink (concatenate 'string root "/pkg/AGENTS.md"))
    (mkdirs (concatenate 'string root "/pkg/elsewhere"))
    (sb-posix:symlink (concatenate 'string root "/pkg/elsewhere")
                      (concatenate 'string root "/pkg/AGENTS.md"))
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((message (synced ctx agent)))
      (is (equal (list (list :action :remove :scope (candidate-scope-key "pkg" "AGENTS.md")
                             :path (join-path "pkg" "AGENTS.md")))
                 (change-of message)))
      (is (search (format nil "Instructions removed: ~a" (join-path "pkg" "AGENTS.md"))
                  (text-of message))))))

(test loads-a-candidate-again-after-a-logged-removal-tombstone
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "first package rule")
    (write-file (concatenate 'string root "/pkg/file.txt") "hello")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (append-additional-contexts ctx agent)
    (sb-posix:unlink (concatenate 'string root "/pkg/AGENTS.md"))
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (append-additional-contexts ctx agent)
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "restored package rule")
    (tool-call ctx agent (join-path "pkg" "file.txt"))
    (let ((message (synced ctx agent)))
      (is (eq :set (getf (change-for message (candidate-scope-key "pkg" "AGENTS.md")) :action)))
      (is (search (format nil "Additional instructions from: ~a" (join-path "pkg" "AGENTS.md"))
                  (text-of message)))
      (is (search "restored package rule" (text-of message))))))

(test derives-loaded-nested-instructions-from-resumed-session-history
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (let ((first (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
      (append-additional-contexts ctx agent)
      (let ((resumed (stub-agent root :seed (coerce (session-events (agent-session agent) 0 nil :decode nil) 'list))))
        (let ((after-resume (tool-call ctx resumed (join-path "pkg" "deep/file.txt"))))
          (is (null (getf first :additional-contexts)))
          (is (null (getf after-resume :additional-contexts)))
          (is (null (pending-instructions resumed))))))))

(test re-arms-a-nested-instruction-after-compaction-removes-its-context-message
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (let ((first (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
      (declare (ignore first))
      (let ((context-seq (append-additional-contexts ctx agent)))
        (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
        (let ((summary (create-user-message (vector (list :type :text :text "compacted summary"))
                                            (list :kind :plugin :plugin "compact"))))
          (session-append (agent-session agent) :user/message summary
                          :surface-op (make-replace-surface-op context-seq context-seq)
                          :source-event-seqs (vector context-seq)))
        (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
        (is (search "nested package rule" (text-of (synced ctx agent))))))))

(test re-arms-an-unchanged-baseline-after-compaction-removes-it
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "root rule")
    (write-file (concatenate 'string root "/file.txt") "hello")
    (compose-baseline-prefix ctx agent)
    (let ((baseline (first (baseline-events agent))))
      (is (not (null baseline)))
      (tool-call ctx agent "file.txt")
      (let ((summary (create-user-message (vector (list :type :text :text "compacted summary"))
                                          (list :kind :plugin :plugin "compact"))))
        (session-append (agent-session agent) :user/message summary
                        :surface-op (make-replace-surface-op (event-seq baseline) (event-seq baseline))
                        :source-event-seqs (vector (event-seq baseline))))
      (tool-call ctx agent "file.txt")
      (let ((message (synced ctx agent)))
        (is (eq :set (getf (change-for message (candidate-scope-key "." "AGENTS.md")) :action)))
        (is (search "root rule" (text-of message)))))))

(test ignores-prompt-text-spoofs-and-malformed-metadata
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (session-append (agent-session agent) :user/message
                    (create-user-message
                     (vector (list :type :reasoning :text "Additional instructions from: pkg/AGENTS.md")
                             (list :type :text :text "Updated instructions from: pkg/AGENTS.md"))
                     (list :kind :agent-instructions :form :instructions
                           :changes (vector 'null
                                            (list :action "unknown" :scope "pkg"
                                                  :path (join-path "pkg" "AGENTS.md"))
                                            (list :action :set :scope "pkg" :path 42)
                                            (list :action :set :scope "pkg"
                                                  :path (join-path "pkg" "AGENTS.md") :digest 42))))
                    :surface-op :append)
    (session-append (agent-session agent) :user/message
                    (create-user-message (vector (list :type :text :text "stale metadata version"))
                                         (list :kind :agent-instructions :changes "invalid"))
                    :surface-op :append)
    (tool-call ctx agent (join-path "pkg" "deep/file.txt"))
    (is (search "nested package rule" (text-of (synced ctx agent))))))

(test loads-nested-instructions-for-absolute-touched-paths-but-not-root-level-files
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/root.txt") "root file")
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (let ((root-result (tool-call ctx agent "root.txt")))
      (tool-call ctx agent (join-path root "pkg/deep/file.txt"))
      (is (null (getf root-result :additional-contexts)))
      (is (search "nested package rule" (text-of (synced ctx agent)))))))

(test does-not-attach-nested-instructions-when-the-byte-budget-is-disabled
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 0)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (write-file (concatenate 'string root "/pkg/deep/file.txt") "hello")
    (let ((result (tool-call ctx agent (join-path "pkg" "deep/file.txt"))))
      (is (null (getf result :is-error)))
      (is (null (getf result :additional-contexts))))))

(test does-not-attach-nested-instructions-after-a-failed-file-read
  (let* ((root (scratch-dir))
         (ctx (boot-local (list :dsh-home (scratch-dir) :max-bytes 65536)))
         (agent (stub-agent root)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/pkg/AGENTS.md") "nested package rule")
    (let ((result (tool-call ctx agent (join-path "pkg" "missing.txt"))))
      (is (eq t (getf result :is-error)))
      (is (null (getf result :additional-contexts))))))

;;; ---------------------------------------------------------------------------
;;; Recording-filesystem cases
;;; ---------------------------------------------------------------------------

(test skips-instruction-content-reads-while-provider-version-and-state-unchanged
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (let ((instruction-path "/virtual-repo/pkg/AGENTS.md"))
      (recording-put fs "/virtual-repo/.git" :directory)
      (recording-put fs instruction-path :file :content "nested package rule")
      (setf (gethash instruction-path (recording-omit-sizes fs)) t)
      (recording-put fs "/virtual-repo/pkg/file.txt" :file :content "hello")
      (let ((agent (stub-agent "/virtual-repo")))
        (let ((first (tool-call ctx agent "pkg/file.txt")))
          (append-additional-contexts ctx agent)
          (let ((second (tool-call ctx agent "pkg/file.txt")))
            (is (null (getf first :additional-contexts)))
            (is (null (getf second :additional-contexts)))
            (is (= 1 (count instruction-path (recording-read-targets fs)
                            :test #'equal)))))))))

(test re-reads-a-changed-provider-version-then-refreshes-when-sha1-unchanged
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (let ((instruction-path "/virtual-repo/pkg/AGENTS.md"))
      (recording-put fs "/virtual-repo/.git" :directory)
      (recording-put fs instruction-path :file :content "same package rule" :version "revision-1")
      (recording-put fs "/virtual-repo/pkg/file.txt" :file :content "hello")
      (let ((agent (stub-agent "/virtual-repo")))
        (tool-call ctx agent "pkg/file.txt")
        (append-additional-contexts ctx agent)
        (recording-put fs instruction-path :file :content "same package rule" :version "revision-2")
        (let ((after-change (tool-call ctx agent "pkg/file.txt")))
          (sync-agent-instructions ctx agent)
          (let ((after-refresh (tool-call ctx agent "pkg/file.txt")))
            (is (null (getf after-change :additional-contexts)))
            (is (null (getf after-refresh :additional-contexts)))
            (is (= 2 (count instruction-path (recording-read-targets fs) :test #'equal)))))))))

(test isolates-instruction-version-caches-between-sessions
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (let ((instruction-path "/virtual-repo/pkg/AGENTS.md"))
      (recording-put fs "/virtual-repo/.git" :directory)
      (recording-put fs instruction-path :file :content "shared path, separate sessions")
      (recording-put fs "/virtual-repo/pkg/file.txt" :file :content "hello")
      (let ((first-agent (stub-agent "/virtual-repo"))
            (second-agent (stub-agent "/virtual-repo")))
        (let ((first (tool-call ctx first-agent "pkg/file.txt"))
              (second (tool-call ctx second-agent "pkg/file.txt")))
          (is (null (getf first :additional-contexts)))
          (is (null (getf second :additional-contexts)))
          (is (eq :agent-instructions (message-source-kind (message-source (synced ctx first-agent)))))
          (is (eq :agent-instructions (message-source-kind (message-source (synced ctx second-agent)))))
          (is (= 2 (count instruction-path (recording-read-targets fs) :test #'equal))))))))

(test ignores-an-unavailable-scope-whose-visible-state-is-already-removed
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536
                            :instruction-file-candidates (vector "AGENTS.md")
                            :local-instruction-file-candidates (vector)))
    (declare (ignore ctx))
    (recording-put fs "/virtual-repo/.git" :directory)
    (setf (gethash "/virtual-repo/pkg/AGENTS.md" (recording-throw-on-stat fs)) t)
    (let ((agent (stub-agent "/virtual-repo")))
      (session-append (agent-session agent) :user/message
                      (create-user-message
                       (vector (list :type :text :text "removed nested instructions"))
                       (list :kind :agent-instructions :form :instructions
                             :changes (vector (list :action :remove
                                                    :scope (candidate-scope-key "pkg" "AGENTS.md")
                                                    :path (join-path "pkg" "AGENTS.md")))))
                      :surface-op :append)
      (let ((update (reconcile-instruction-context
                     agent
                     (eikonal.harness.native.agent-instructions:resolve-config
                      (list :dsh-home "/virtual-home" :max-bytes 65536
                            :instruction-file-candidates (vector "AGENTS.md")
                            :local-instruction-file-candidates (vector)))
                     (instruction-version-cache) fs
                     (list :authority-messages '() :scope-messages '() :touched-paths '()
                           :include-baseline-scopes nil :signal +test-signal+))))
        (is (null update))))))

(test loads-one-transition-when-user-global-and-project-scopes-resolve-to-the-same-file
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-repo" :max-bytes 65536
                            :instruction-file-candidates (vector "AGENTS.md")
                            :local-instruction-file-candidates (vector)))
    (declare (ignore ctx))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/AGENTS.md" :file :content "shared rule")
    (let* ((agent (stub-agent "/virtual-repo"))
           (update (reconcile-instruction-context
                    agent
                    (eikonal.harness.native.agent-instructions:resolve-config
                     (list :dsh-home "/virtual-repo" :max-bytes 65536
                           :instruction-file-candidates (vector "AGENTS.md")
                           :local-instruction-file-candidates (vector)))
                    (instruction-version-cache) fs
                    (list :authority-messages '() :scope-messages '() :touched-paths '()
                          :include-baseline-scopes t :signal +test-signal+))))
      (is (not (null update)))
      (is (equal (list (list :action :set
                             :scope (candidate-scope-key +user-global-directory+ +user-global-file+)
                             :path (format nil "$DSH_HOME/~a" +user-global-file+)
                             :digest (getf (first (coerce (getf (message-source
                                                                 (getf update :context))
                                                                :changes)
                                                          'list))
                                           :digest)))
                 (coerce (getf (message-source (getf update :context)) :changes) 'list))))))

(test skips-unreadable-nested-instruction-files-without-attaching-empty-context
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (let ((nested "/virtual-repo/pkg/AGENTS.md"))
      (recording-put fs "/virtual-repo/.git" :directory)
      (recording-put fs nested :file :content "nested package rule")
      (recording-put fs "/virtual-repo/pkg/deep/file.txt" :file :content "hello")
      (setf (gethash nested (recording-throw-on-read fs)) t)
      (let ((agent (stub-agent "/virtual-repo")))
        (let ((result (tool-call ctx agent "pkg/deep/file.txt")))
          (sync-agent-instructions ctx agent)
          (is (null (getf result :is-error)))
          (is (null (getf result :additional-contexts)))
          (is (member nested (recording-read-targets fs) :test #'equal)))))))

(test retries-a-nested-instruction-touch-when-only-a-truncated-notice-rendered
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 20))
    (let ((instruction-path "/virtual-repo/pkg/AGENTS.md"))
      (recording-put fs "/virtual-repo/.git" :directory)
      (recording-put fs instruction-path :file :content (repeat "x" 1000))
      (recording-put fs "/virtual-repo/pkg/file.txt" :file :content "hello")
      (let ((agent (stub-agent "/virtual-repo")))
        (let ((first (tool-call ctx agent "pkg/file.txt")))
          (sync-agent-instructions ctx agent)
          (let ((second (tool-call ctx agent "pkg/file.txt")))
            (sync-agent-instructions ctx agent)
            (is (null (getf first :additional-contexts)))
            (is (null (getf second :additional-contexts)))
            (is (zerop (length (inbox-next-step (agent-inbox agent)))))
            (is (= 2 (count instruction-path (recording-read-targets fs) :test #'equal)))))))))

(test does-not-report-removal-when-a-previously-loaded-scope-is-temporarily-unavailable
  (multiple-value-bind (ctx fs)
      (boot-recording (list :dsh-home "/virtual-home" :max-bytes 65536))
    (recording-put fs "/virtual-repo/.git" :directory)
    (recording-put fs "/virtual-repo/pkg/AGENTS.md" :file :content "provider package rule")
    (recording-put fs "/virtual-repo/pkg/file.txt" :file :content "hello")
    (let ((agent (stub-agent "/virtual-repo")))
      (let ((first (tool-call ctx agent "pkg/file.txt")))
        (append-additional-contexts ctx agent)
        (setf (gethash "/virtual-repo/pkg/AGENTS.md" (recording-throw-on-stat fs)) t)
        (let ((during (tool-call ctx agent "pkg/file.txt")))
          (is (null (getf first :additional-contexts)))
          (is (null (getf during :additional-contexts))))))))
