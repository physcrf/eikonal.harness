;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `fs-sandbox/tests/fs-sandbox.spec.ts' and
;;;; `fs-sandbox/tests/containment.spec.ts' as one suite.  The fence is exercised
;;;; on a real filesystem: a denied write leaves no file on disk, and the
;;;; containment matrix covers `..` traversal, absolute paths outside, and symlink
;;;; escapes (a symlinked directory inside the workspace pointing out, and a new
;;;; file created under one).
;;;;
;;;; Differences from the original:
;;;;
;;;;   The backend is a native service, mounted through the compat adapter
;;;;     The source fixture mounted `sandboxed-file-system' as a Cordis plugin and
;;;;     read it back with `context-get'.  The native provider is mounted through
;;;;     EIKONAL.HARNESS.TEST-SUPPORT.FS-TESTKIT, whose `:provide' mapping puts the
;;;;     native service's own name onto EIKONAL.HARNESS.NATIVE.FS:+FS-SERVICE-NAME+
;;;;     — the string key every consumer resolves — and the fixture reads it back
;;;;     with NATIVE.COMPAT:HOST-SERVICE, the same route production code takes.
;;;;     The base backend and the policy are injected into the native
;;;;     constructor, so the fixture builds them first: the local backend is a
;;;;     native service mounted in its own context (it is the base's mechanics, not
;;;;     a second `fs' provider in the test tree), while the policy stays in the
;;;;     main context because the sandbox service holds its instance.
;;;;
;;;;   The scratch tree is allocated the way upstream's helper allocates it
;;;;     Both the workspace and its sibling must be OUTSIDE the automatic temp
;;;;     write grants, or a containment denial would be meaningless.  The
;;;;     original's `outsideTempWorkspaceParent' prefers the temporary
;;;;     directory's parent and falls back to the home directory when that parent
;;;;     is the filesystem root or the temp area's own ancestor; this port
;;;;     reproduces that rule, then walks to the next writable candidate when that
;;;;     spelling is read-only (a sandboxed run can mount HOME read-only), and
;;;;     asserts the result is genuinely outside every `workspace-write' root
;;;;     before any case runs (upstream's `assertWorkspaceOutsideTemp').
;;;;
;;;;   `mkdtemp' is a counter-checked SB-POSIX:MKDIR
;;;;     The scratch names carry the pid and a counter, so two runs and two
;;;;     processes never collide.
;;;;
;;;;   A promise is its value, and a rejection is a condition
;;;;     Every `await' is simply the value, and the `rejects.toMatchObject({ code })'
;;;;     assertions are HANDLER-CASE over the signalled FS-ERROR's code.
;;;;
;;;;   The Windows-only case is not ported
;;;;     `uses case-insensitive lexical comparison for Windows-style containment'
;;;;     asks IS-PATH-UNDER for the `caseSensitive = false' reading, which is
;;;;     exercised directly here because this port runs on POSIX, where the
;;;;     default is case-sensitive.

(in-package #:eikonal.harness.native.fs-sandbox/tests)

(def-suite fs-sandbox-suite
  :description "The sandbox-enforcing filesystem backend: the per-call policy fence on write, edit, and delete, reads passing through, and path containment.")

(in-suite fs-sandbox-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------
;;; A case needs real paths outside the automatic temp write grants, unique per
;;; process, and gone afterwards.  Every scratch root is made through
;;; MAKE-SCRATCH-BASE, which remembers it, and RUN-TESTS removes everything
;;; remembered once the run is over.

(defparameter *scratch-counter* 0
  "How many scratch directories this process has made, for unique names.")

(defparameter *probe-counter* 0
  "How many writability probes this process has made, for unique names.")

(defparameter *scratch-roots* '()
  "Every scratch base this process has made and not yet removed.")

(defparameter *mounted-contexts* '()
  "Every helper context this process mounted for a base backend, for teardown.")

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (cond
      ((null mode) nil)
      ((sb-posix:s-isdir mode)
       (dolist (name (directory-entry-names path))
         (remove-tree (join-path path name)))
       (sb-posix:rmdir path))
      (t (sb-posix:unlink path))))
  (values))

(defun join-path (directory name)
  "DIRECTORY and NAME as one path."
  (format nil "~a/~a" (string-right-trim "/" directory) name))

(defun %contains-path-p (root path)
  "Whether ROOT contains PATH, by spelling alone."
  (let ((root (string-right-trim "/" root))
        (path (string-right-trim "/" path)))
    (or (string= root path)
        (let ((prefix (concatenate 'string root "/")))
          (and (> (length path) (length prefix))
               (string= prefix path :end2 (length prefix)))))))

(defun %writable-directory-p (directory)
  "Whether DIRECTORY exists and accepts a new child directory."
  (and directory
       (plusp (length directory))
       (not (string= directory "/"))
       (handler-case
           (let ((probe (format nil "~a/.dsh-fssbx-probe-~d-~d"
                                directory (sb-posix:getpid)
                                (incf *probe-counter*))))
             (sb-posix:mkdir probe #o700)
             (sb-posix:rmdir probe)
             t)
         (sb-posix:syscall-error () nil))))

(defun %outside-writable-roots-p (path)
  "Whether PATH is outside every `workspace-write' root this suite pins."
  (let ((canonical (canonical-path (string-right-trim "/" path))))
    (not (some (lambda (root) (%contains-path-p root canonical))
               (writable-roots (list :mode :workspace-write
                                     :workspace-root "/tmp"))))))

(defun scratch-parent-candidates ()
  "Parents that could host a scratch tree, upstream's preference first.

The first entry is upstream's `outsideTempWorkspaceParent' rule.  The rest are
this port's fallbacks for a run where that spelling is read-only: the system's
own directory, the process working directory, then HOME.  Every entry is checked
for writability and for being outside the temp grants before it is used."
  (let* ((temporary (canonical-path (namestring (uiop:temporary-directory))))
         (system-temporary (canonical-path "/tmp"))
         (parent (string-right-trim
                  "/"
                  (subseq temporary 0
                          (or (position #\/ temporary :from-end t)
                              (length temporary))))))
    (list (if (or (string= temporary system-temporary)
                  (string= parent "/")
                  (string= parent "")
                  (%contains-path-p system-temporary parent))
              (string-right-trim "/" (namestring (user-homedir-pathname)))
              parent)
          (string-right-trim
           "/"
           (namestring
            (or (ignore-errors
                  (asdf:system-source-directory
                   "eikonal.harness.native.fs-sandbox"))
                (uiop:getcwd))))
          (string-right-trim "/" (namestring (uiop:getcwd)))
          (string-right-trim "/" (namestring (user-homedir-pathname))))))

(defun outside-temp-parent ()
  "A writable parent outside the automatic temporary write grants.

The counterpart of upstream's `outsideTempWorkspaceParent', with a fallback for
a read-only HOME or a temp area whose own parent is not writable."
  (or (loop for candidate in (scratch-parent-candidates)
            when (and (%outside-writable-roots-p candidate)
                      (%writable-directory-p candidate))
              return candidate)
      (error "no writable scratch parent outside the workspace-write grants")))

(defun assert-outside-temp (path)
  "Signal unless PATH is outside every `workspace-write' root.

The grant the check uses pins `/tmp' as the workspace root, so the answer is the
temp-area grants alone — the same probe upstream's `assertWorkspaceOutsideTemp'
runs."
  (let ((canonical (canonical-path (string-right-trim "/" path))))
    (loop for root across (writable-roots (list :mode :workspace-write
                                                :workspace-root "/tmp"))
          do (when (%contains-path-p root canonical)
               (error "scratch workspace ~a is inside temporary writable root ~a"
                      path root)))))

(defun make-scratch-base ()
  "A fresh base directory outside the temp grants, with `ws' and `out' beneath it."
  (let* ((parent (outside-temp-parent))
         (base (format nil "~a/.dsh-fssbx-~d-~d" parent (sb-posix:getpid)
                       (incf *scratch-counter*))))
    (sb-posix:mkdir base #o700)
    (push base *scratch-roots*)
    (assert-outside-temp base)
    (sb-posix:mkdir (format nil "~a/ws" base) #o700)
    (sb-posix:mkdir (format nil "~a/out" base) #o700)
    base))

(defun remove-scratch-roots ()
  "Remove every scratch base this process made, reporting any that failed.

Answers how many could not be removed, so RUN-TESTS can fold the count into its
verdict rather than letting a leftover tree pass unnoticed."
  (let ((failures 0))
    (dolist (root (shiftf *scratch-roots* '()))
      (handler-case (remove-tree root)
        (error (condition)
          (incf failures)
          (format t "~&could not remove scratch root ~a: ~a~%" root condition))))
    failures))

(defun remove-mounted-contexts ()
  "Dispose the helper contexts this process mounted for base backends."
  (dolist (ctx (shiftf *mounted-contexts* '()))
    (ignore-errors (fiber-dispose (context-fiber ctx))))
  (values))

(defun remove-test-resources ()
  "The runner's cleanup: remove the scratch trees, then dispose helper contexts.

Answers the number of scratch roots that could not be removed."
  (prog1 (remove-scratch-roots)
    (remove-mounted-contexts)))

;;; ---------------------------------------------------------------------------
;;; Small filesystem helpers
;;; ---------------------------------------------------------------------------

(defun exists-p (path)
  "Whether PATH exists, counted the way an LSTAT counts it."
  (handler-case (progn (sb-posix:lstat path) t)
    (sb-posix:syscall-error () nil)))

(defun read-file (path)
  "PATH's content, decoded as UTF-8."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

(defun write-file (path content)
  "Write CONTENT to PATH as UTF-8, replacing whatever is there."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create :external-format :utf-8)
    (write-string content stream))
  path)

(defun make-symlink (target link)
  "Create LINK pointing at TARGET."
  (sb-posix:symlink target link)
  link)

(defun make-directory (path)
  "Create PATH and every missing parent of it."
  (ensure-directories-exist (uiop:ensure-directory-pathname path))
  path)

(defun signalled (thunk)
  "Call THUNK, answering the condition it signalled, or NIL when it returned."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun fs-code-of (thunk)
  "The FS-ERROR code THUNK signalled, or NIL when it signalled nothing typed."
  (let ((condition (signalled thunk)))
    (and (typep condition 'fs-error)
         (eikonal.harness.native.llm:harness.error.code condition))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------
;;; The native service takes its base backend, its policy, and its configuration
;;; as constructor arguments.  The fixture therefore mounts the two live Cordis
;;; dependencies first and hands them over; only the sandbox itself goes through
;;; the compat adapter, under the consumer-visible `fs' key.

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (if config (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mount-policy (ctx mode workspace)
  "Mount the projection registry and the native policy service, answering the policy.

The registry is mounted first because the policy service registers its mode fold
when the adapter activates it; the policy instance is what the native sandbox
constructor takes."
  (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
  (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
   ctx (list :mode mode :workspace-root workspace))
  (eikonal.harness.native.compat:host-service ctx +sandbox-policy-service-name+))

(defun mount-base (workspace)
  "Mount the native local backend in its own context and answer the instance.

The base is the source sandbox's inherited local implementation, ported to a
native service: it is constructed from the row's configuration (with :NAME, the
way every native provider is) and mounted through the compat adapter, exactly as
the tree's hosted rule constructs it.  It is mechanics rather than the test
tree's `fs' provider: keeping it out of the main context leaves exactly one
provider under +FS-SERVICE-NAME+ — the native sandbox the adapter provides."
  (let ((ctx (make-context)))
    (push ctx *mounted-contexts*)
    (eikonal.harness.test-support.fs-testkit:mount-native-fs
     ctx
     (make-local-file-system
      :name :fs-local-test-base
      :configuration (validate-config (list :cwd workspace))))
    (eikonal.harness.native.compat:host-service ctx +fs-service-name+)))

(defun make-sandbox (base policy workspace)
  "A native sandbox service decorating BASE from POLICY, resolving under WORKSPACE."
  (make-sandboxed-file-system
   :base base
   :policy policy
   :configuration (list :cwd workspace)))

(defun mount-sandbox (ctx base policy workspace)
  "Mount a fresh native sandbox over CTX and answer its compat fiber."
  (nth-value 1
             (eikonal.harness.test-support.fs-testkit:mount-native-fs
              ctx (make-sandbox base policy workspace))))

(defun mounted (mode workspace)
  "A context with the projection registry, the policy service, and this backend.

The policy is mounted before the backend because the native constructor captures
its default mode; the base backend is mounted before both consumers because the
native constructor holds its instance."
  (let* ((ctx (make-context))
         (policy (mount-policy ctx mode workspace))
         (base (mount-base workspace)))
    (mount-sandbox ctx base policy workspace)
    ctx))

(defun fs-of (ctx)
  "The filesystem CTX provides, read by the name every consumer resolves."
  (eikonal.harness.native.compat:host-service ctx +fs-service-name+))

(defun target (fs path)
  "Resolve PATH through the backend and answer its target."
  (file-system-resolve fs path))

(defun write-through (fs path content &optional expected signal policy)
  "Write CONTENT to PATH through FS, with the optional guard, signal, and policy."
  (file-system-write-text fs (target fs path) content expected signal policy))

(defun edit-through (fs path old new &optional replace-all expected signal policy)
  "Edit PATH through FS, replacing OLD with NEW."
  (file-system-edit-text fs (target fs path)
                         (list :old-string old :new-string new
                               :replace-all replace-all)
                         expected signal policy))

(defun delete-through (fs path &optional expected signal policy)
  "Delete PATH through FS, with the optional guard, signal, and policy."
  (file-system-delete fs (target fs path) expected signal policy))

;;; ---------------------------------------------------------------------------
;;; The capability fact
;;; ---------------------------------------------------------------------------

(test reports-the-deployment-default-mode
  "The backend answers the mode a tool layer advertises escalation against."
  (let ((ctx (mounted :workspace-write (make-scratch-base))))
    (is (eq :workspace-write (file-system-sandbox-mode (fs-of ctx))))))

;;; ---------------------------------------------------------------------------
;;; read-only
;;; ---------------------------------------------------------------------------

(test read-only-denies-a-write-leaving-no-file-on-disk
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "denied.txt")))
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda () (write-through fs path "x")))))
    (is (not (exists-p path)))))

(test read-only-denies-an-edit-of-an-existing-file
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "file.txt")))
    (write-file path "original")
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda () (edit-through fs path "original" "changed")))))
    (is (string= "original" (read-file path)))))

(test read-only-denies-a-delete-leaving-the-file
  "Deletion is a mutation: a read-only backend must not remove a file."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "keep.txt")))
    (write-file path "keep")
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda () (delete-through fs path)))))
    (is (string= "keep" (read-file path)))))

(test read-only-allows-reads
  "Every mode permits reading."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "readable.txt")))
    (write-file path "hello")
    (is (string= "hello" (file-system-read-text fs (target fs path))))))

;;; ---------------------------------------------------------------------------
;;; workspace-write containment
;;; ---------------------------------------------------------------------------

(test a-write-under-the-workspace-lands
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path (join-path workspace "nested") "ok.txt")))
    (make-directory (join-path workspace "nested"))
    (let ((outcome (write-through fs path "inside")))
      (is (eq :create (fs-write-outcome-operation outcome)))
      (is (string= "inside" (read-file path))))))

(test an-overwrite-of-an-existing-workspace-file-lands
  "The fenced backend carries the local backend's configuration, so the
overwrite-diff byte limit is the schema default rather than NIL.  A second,
unconditional write over a file the first one created is the case that reads
that limit: it must land and report an update."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "overwritten.txt")))
    (is (eq :create (fs-write-outcome-operation
                     (write-through fs path "first"))))
    (let ((outcome (write-through fs path "second")))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (string= "second" (read-file path))))))

(test a-delete-under-the-workspace-lands
  "A workspace-write backend may remove a file it could have written."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "gone.txt")))
    (write-file path "gone")
    (delete-through fs path)
    (is (not (exists-p path)))))

(test a-write-to-the-platform-temp-area-lands
  "Parity with the bash runner grant: the mode promises the temp area."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (dir (format nil "~a/dsh-fssbx-tmp-~d" (string-right-trim "/" (namestring (uiop:temporary-directory)))
                      (sb-posix:getpid)))
         (path (join-path dir "temp.txt")))
    (sb-posix:mkdir dir #o700)
    (push dir *scratch-roots*)
    (write-through fs path "temp")
    (is (string= "temp" (read-file path)))))

(test an-absolute-path-outside-the-workspace-is-denied
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path outside "escape.txt")))
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda () (write-through fs path "x")))))
    (is (not (exists-p path)))))

(test a-delete-outside-the-workspace-is-denied
  "A file on the other side of the fence must survive a delete attempt."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path outside "survivor.txt")))
    (write-file path "keep")
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda () (delete-through fs path)))))
    (is (string= "keep" (read-file path)))))

(test a-parent-traversal-out-of-the-workspace-is-denied
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "..")))
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda ()
                             (write-through fs (format nil "~a/sibling-escape.txt" path) "x")))))
    (is (not (exists-p (format nil "~a/sibling-escape.txt" path))))))

(test a-symlinked-directory-pointing-out-is-denied
  "A workspace symlink to the outside is canonicalized before containment."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx)))
    (make-symlink outside (join-path workspace "link"))
    (let ((path (join-path (join-path workspace "link") "f.txt")))
      (is (equal +fs-sandbox-denied-code+
                 (fs-code-of (lambda () (write-through fs path "x")))))
      (is (not (exists-p (join-path outside "f.txt")))))))

(test a-new-file-under-a-symlinked-out-directory-is-denied
  "The deepest-ancestor realpath catches a link whose leaf does not exist yet."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx)))
    (make-symlink outside (join-path workspace "link"))
    (let ((path (join-path (join-path (join-path workspace "link") "newdir") "deep.txt")))
      (is (equal +fs-sandbox-denied-code+
                 (fs-code-of (lambda () (write-through fs path "x")))))
      (is (not (exists-p (join-path outside "newdir")))))))

(test an-edit-outside-the-workspace-is-denied-and-the-original-is-untouched
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path outside "file.txt")))
    (write-file path "original")
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda () (edit-through fs path "original" "x")))))
    (is (string= "original" (read-file path)))))

(test an-edit-inside-the-workspace-lands
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "edit.txt")))
    (write-file path "original")
    (let ((outcome (edit-through fs path "original" "changed")))
      (is (string= "changed" (fs-edit-outcome-after outcome)))
      (is (string= "changed" (read-file path))))))

(test mutates-the-freshly-checked-identity-not-a-stale-outside-key
  "A target whose display path is inside but whose key is a stale outside path is
re-resolved, so the byte lands inside and the stale outside path is never written."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx))
         (inside (join-path workspace "landed.txt"))
         (stale (list :display-path inside
                      :target-key (join-path outside "escaped.txt"))))
    (file-system-write-text fs stale "inside")
    (is (string= "inside" (read-file inside)))
    (is (not (exists-p (join-path outside "escaped.txt"))))))

(test the-workspace-root-itself-passes-the-fence
  "The path-equals-root branch: the fence allows the root, and the write then
fails only on file type."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write workspace))
         (fs (fs-of ctx)))
    (is (equal +fs-not-regular-file-code+
               (fs-code-of (lambda () (write-through fs workspace "x")))))))

;;; ---------------------------------------------------------------------------
;;; workspace-write with the filesystem root as the workspace
;;; ---------------------------------------------------------------------------

(test a-filesystem-root-workspace-grants-writes-anywhere
  "A degenerate but valid config: the filesystem root contains the target."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :workspace-write "/"))
         (fs (fs-of ctx))
         (path (join-path base "anywhere.txt")))
    (write-through fs path "anywhere")
    (is (string= "anywhere" (read-file path)))))

;;; ---------------------------------------------------------------------------
;;; danger-full-access
;;; ---------------------------------------------------------------------------

(test danger-full-access-writes-anywhere-unfenced
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :danger-full-access workspace))
         (fs (fs-of ctx))
         (path (join-path outside "free.txt")))
    (write-through fs path "free")
    (is (string= "free" (read-file path)))))

;;; ---------------------------------------------------------------------------
;;; The per-call policy override (escalation)
;;; ---------------------------------------------------------------------------

(test a-workspace-write-stamp-on-a-read-only-default-lands-for-that-call
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (path (join-path workspace "escalated.txt"))
         (policy (list :mode :workspace-write :workspace-root workspace)))
    (write-through fs path "granted" nil nil policy)
    (is (string= "granted" (read-file path)))
    ;; A neighbouring plain call still runs under the read-only default.
    (is (equal +fs-sandbox-denied-code+
               (fs-code-of (lambda ()
                             (write-through fs (join-path workspace "plain.txt") "x")))))))

(test a-danger-full-access-stamp-bypasses-the-fence-for-that-call
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (outside (join-path base "out"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (path (join-path outside "granted-full.txt"))
         (policy (list :mode :danger-full-access :workspace-root workspace)))
    (write-through fs path "full" nil nil policy)
    (is (string= "full" (read-file path)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-as-fs-and-unregisters-cleanly-from-a-child-fiber
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (make-context))
         (policy (mount-policy ctx :workspace-write workspace))
         (backend (mount-base workspace)))
    (let ((fiber (mount-sandbox ctx backend policy workspace)))
      (is (typep (fs-of ctx) 'sandboxed-file-system))
      (fiber-dispose fiber)
      ;; The service is gone once its own fiber unloads: a root-context lookup
      ;; answers NIL for a name whose providing fiber is no longer active.
      (is (null (fs-of ctx)))
      ;; Re-mount below the disposed one to prove no lingering registration.
      (mount-sandbox ctx backend policy workspace)
      (is (typep (fs-of ctx) 'sandboxed-file-system)))))

;;; ---------------------------------------------------------------------------
;;; FsError identity
;;; ---------------------------------------------------------------------------

(test the-denial-is-a-structured-fs-error
  "The denial is distinct from a host permission error: a typed, coded failure."
  (let* ((base (make-scratch-base))
         (workspace (join-path base "ws"))
         (ctx (mounted :read-only workspace))
         (fs (fs-of ctx))
         (condition (signalled
                     (lambda () (write-through fs (join-path workspace "x.txt") "x")))))
    (is (typep condition 'fs-error))
    (is (string= +fs-sandbox-denied-code+
                 (eikonal.harness.native.llm:harness.error.code condition)))))

;;; ---------------------------------------------------------------------------
;;; Containment
;;; ---------------------------------------------------------------------------

(test containment-accepts-equal-paths-descendants-and-a-root-boundary
  (let ((base (string-right-trim "/" (make-scratch-base))))
    (is (is-path-under base base))
    (is (is-path-under (join-path base "child") base))
    (is (is-path-under base "/"))))

(test containment-uses-case-insensitive-lexical-comparison-when-asked
  (let ((base (make-scratch-base)))
    (is (is-path-under (join-path (string-upcase base) "child")
                       (string-downcase base) nil))
    (is (is-path-under (join-path base "case-sensitive-child") base t))))

(test containment-recognizes-an-alias-equivalent-root-by-identity
  "A missing target under a symlinked root is still contained: the deepest existing
ancestor shares the root's device and inode."
  (let* ((base (make-scratch-base))
         (real (join-path base "real"))
         (alias (join-path base "alias")))
    (sb-posix:mkdir real #o700)
    (make-symlink real alias)
    (let* ((canonical-real (sb-unix:unix-realpath real))
           (path (join-path (join-path canonical-real "missing") "file.txt")))
      (is (is-path-under path alias)))))

(test containment-denies-unrelated-and-missing-roots
  (let* ((base (make-scratch-base))
         (allowed (join-path base "allowed"))
         (outside (join-path base "outside")))
    (sb-posix:mkdir allowed #o700)
    (sb-posix:mkdir outside #o700)
    (is (not (is-path-under (join-path outside "file.txt") allowed)))
    (is (not (is-path-under (join-path outside "file.txt")
                            (join-path base "missing-root"))))))

(test containment-treats-a-regular-file-segment-as-missing
  (let* ((base (make-scratch-base))
         (allowed (join-path base "allowed"))
         (blocker (join-path base "blocker")))
    (sb-posix:mkdir allowed #o700)
    (write-file blocker "not a directory")
    (is (not (is-path-under (join-path blocker "child.txt") allowed)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests fs-sandbox-suite "Native sandbox filesystem backend"
  :cleanup #'remove-test-resources)
