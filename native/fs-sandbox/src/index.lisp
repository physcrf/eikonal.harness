;;;; index.lisp --- the sandbox-enforcing filesystem backend as a native service
;;;;
;;;; Port of `packages/fs/fs-sandbox/src/index.ts'.  SANDBOXED-FILE-SYSTEM
;;;; enforces the per-call sandbox policy on the three mutations — write, edit,
;;;; and delete — and leaves every read and metadata query to the base backend
;;;; untouched.  A denial is the structured FS_SANDBOX_DENIED.
;;;;
;;;; The fence is a policy check in trusted code over a model-controlled path, not
;;;; a kernel boundary: the operations are the seam's own, and only the target path
;;;; is untrusted, so canonicalize-then-contain is the complete answer to this
;;;; surface.  Kernel-grade isolation of untrusted CODE stays the shell sandbox's
;;;; job.  The residual TOCTOU — an ancestor symlink swapped between the
;;;; containment re-check and the syscall — is narrowed by re-canonicalizing
;;;; immediately before delegating and is accepted for this threat model.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service is a native DEFINE-SERVICE, and it decorates a base backend
;;;;     `class SandboxedFileSystem extends LocalFileSystem' with
;;;;     `static inject = ['sandboxPolicy']' is a CORDIS:DEFSERVICE whose superclass
;;;;     is the ported LOCAL-FILE-SYSTEM.  A native service composes rather than
;;;;     subclasses, so SANDBOXED-FILE-SYSTEM is a plain
;;;;     EIKONAL.HARNESS.NATIVE.SERVICE service that holds the base filesystem as
;;;;     the BASE constructor argument.  Every local mechanic — resolution, the
;;;;     stat probe, the three read shapes, the listing, the atomic publication,
;;;;     and the read-match-write edit — stays the base backend's, and this class
;;;;     forwards to it.  That is also what keeps the port from owning a second
;;;;     copy of the local implementation while FS-LOCAL is still a Cordis
;;;;     service.
;;;;
;;;;   The dependencies are constructor arguments
;;;;     The original resolves `sandboxPolicy' through `ctx.inject', and its
;;;;     constructor reads `ctx.sandboxPolicy.defaultMode'.  Here BASE, POLICY, and
;;;;     CONFIGURATION are `:initarg's, so no body looks a service up and the class
;;;;     names no `cordis:context-get'.  The composition (a hosted rule, in a
;;;;     driver) supplies the base backend and the policy instance.
;;;;
;;;;   The configuration validator is re-declared
;;;;     The original's `static Config' is inherited by a subclass, so
;;;;     `SandboxedFileSystem.Config' IS `LocalFileSystem.Config' and the subclass
;;;;     is constructed against the same defaults.  A native service class inherits
;;;;     no schema, so INITIALIZE-INSTANCE calls the local backend's
;;;;     VALIDATE-CONFIG directly.  Without that, an overwrite would read
;;;;     `:diff-basis-max-bytes' as NIL and die in `(< byte-length nil)' before
;;;;     anything is staged (the base backend reads that limit from its own
;;;;     configuration).
;;;;
;;;;   The default mode is captured at construction
;;;;     The original's constructor stores `ctx.sandboxPolicy.defaultMode' in an
;;;;     instance slot and FILE-SYSTEM-SANDBOX-MODE answers it — the capability
;;;;     fact the tool layer reads to advertise escalation.  The native
;;;;     constructor does the same from the POLICY constructor argument.
;;;;
;;;;   The base backend is generic, not necessarily local
;;;;     The source subclass inherits the concrete local implementation.  This
;;;;     decorator forwards the provider protocol to whatever backend the
;;;;     composition injects, so a remote or in-memory base backend fences the same
;;;;     way; only the mutation protocol is intercepted.
;;;;
;;;;   There is no asynchrony
;;;;     Every `await' is simply the value: the resolve, the stat walk, and both
;;;;     mutations are synchronous, so CHECKED-TARGET is a plain function and each
;;;;     override a plain method.
;;;;
;;;;   A denial is an FS-ERROR built by MAKE-FS-ERROR
;;;;     `new FsError(message, 'FS_SANDBOX_DENIED')' is MAKE-FS-ERROR with the
;;;;     ported +FS-SANDBOX-DENIED-CODE+, so the tool layer routes on the same
;;;;     typed code and the same message text.

(in-package #:eikonal.harness.native.fs-sandbox)

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service sandboxed-file-system
    (:documentation
     "Sandbox-enforcing filesystem backend as a native service.

BASE is the filesystem whose mechanics this service fences: resolution, metadata,
reads, listings, and the atomic mutations themselves.  POLICY is the sandbox
policy instance the deployment injected; its default mode is the capability fact
FILE-SYSTEM-SANDBOX-MODE exposes, and its per-call resolver is the fallback when a
mutation states no policy of its own.  CONFIGURATION is the row's own
configuration plist, validated with the base backend's schema and used only for
the resolution default (`:cwd'); the base keeps its own configuration.

`read-only' denies every mutation, `workspace-write' allows a mutation only when
the target canonicalizes under a writable root, and `danger-full-access'
delegates unfenced; the target is re-resolved before a `workspace-write' mutation
so the checked identity is the mutated one.  A denial is the structured
FS_SANDBOX_DENIED.  ACTIVATE resets the disposer list and DEACTIVATE runs it in
reverse, which is the native lifetime contract even though this service registers
nothing of its own today.")
  ((base :initarg :base
         :initarg :filesystem
         :reader sandboxed-file-system-base)
   (policy :initarg :policy
           :initarg :sandbox-policy
           :reader sandboxed-file-system-policy)
   (configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor sandboxed-file-system-configuration)
   ;; The configured `:cwd', kept separately because VALIDATE-CONFIG fills a
   ;; process-working-directory default: an omitted configuration must not
   ;; override the base backend's own resolution default.
   (%configuration-cwd :initform nil :accessor %configuration-cwd)
   (default-mode :initform nil
                 :accessor sandboxed-file-system-default-mode)
   (disposers :initform '()
              :accessor sandboxed-file-system-disposers)))

(defun %resolve-configuration (configuration)
  "Validate CONFIGURATION with the base backend's schema, keeping its explicit :CWD.

Answers (VALUES RESOLVED-CONFIGURATION CONFIGURED-CWD).  An omitted
configuration is validated into the backend defaults but contributes no CWD, so
FILE-SYSTEM-RESOLVE falls through to BASE's own default."
  (values (validate-config (or configuration '()))
          (and configuration (getf configuration :cwd))))

(defmethod initialize-instance :after ((filesystem sandboxed-file-system)
                                       &key &allow-other-keys)
  "Validate the configuration and capture the deployment default mode.

Both happen at construction, as the original's constructor and Cordis' config
channel did: a tool layer reads the default mode from a live service, and an
unusable configuration must fail before the object can be mounted."
  (multiple-value-bind (resolved cwd)
      (%resolve-configuration
       (sandboxed-file-system-configuration filesystem))
    (setf (sandboxed-file-system-configuration filesystem) resolved
          (%configuration-cwd filesystem) cwd))
  (let ((policy (sandboxed-file-system-policy filesystem)))
    (unless policy
      (error "sandboxed-file-system requires a :POLICY service instance"))
    (setf (sandboxed-file-system-default-mode filesystem)
          (sandbox-policy-default-mode policy)))
  nil)

(defmethod activate ((filesystem sandboxed-file-system))
  "Start FILESYSTEM and reset the disposer list.

This service registers nothing of its own — the base backend and the policy are
already live when the composition constructs it — so the list starts empty and a
partial ACTIVATE leaves nothing to roll back.  The reset is still the contract:
a reload must not run a previous activation's disposers again."
  (setf (sandboxed-file-system-disposers filesystem) '())
  filesystem)

(defmethod deactivate ((filesystem sandboxed-file-system))
  "Run every disposer FILESYSTEM owns, in reverse registration order."
  (dolist (dispose (reverse (sandboxed-file-system-disposers filesystem)))
    (funcall dispose))
  (setf (sandboxed-file-system-disposers filesystem) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; The capability fact
;;; ---------------------------------------------------------------------------

(defmethod file-system-sandbox-mode ((filesystem sandboxed-file-system))
  "The deployment default mode — the capability fact the tool layer reads."
  (sandboxed-file-system-default-mode filesystem))

;;; ---------------------------------------------------------------------------
;;; The fence
;;; ---------------------------------------------------------------------------

(defun %deny (target mode-name)
  "Signal the structured denial for TARGET under MODE-NAME."
  (error (make-fs-error
          (format nil "cannot write \"~a\": file access denied under ~a mode"
                  (fs-target-display-path target) mode-name)
          +fs-sandbox-denied-code+)))

(defun %default-policy (filesystem)
  "The deployment policy the fence falls back to when no per-call one is given."
  (sandbox-policy-resolve (sandboxed-file-system-policy filesystem)))

(defun checked-target (filesystem target sandbox-policy)
  "Enforce the per-call policy against TARGET and answer the EXACT target to mutate.

The answer is what keeps the checked identity the mutated one — there is no
check-here-write-there window.  `danger-full-access' answers TARGET unfenced;
`read-only' denies; `workspace-write' re-canonicalizes now (the base backend
realpaths the deepest existing ancestor, so a concurrently swapped ancestor
symlink is reflected), requires containment under a writable root, and answers
THAT fresh target rather than the stale one."
  (let* ((policy (or sandbox-policy (%default-policy filesystem)))
         (mode (getf policy :mode)))
    (cond
      ((eq mode :danger-full-access) target)
      ((eq mode :read-only)
       (%deny target "read-only"))
      (t
       (let* ((fresh (file-system-resolve filesystem
                                          (fs-target-display-path target)))
              (key (fs-target-target-key fresh)))
         (unless (some (lambda (root) (is-path-under key root))
                       (writable-roots policy))
           (%deny target "workspace-write"))
         fresh)))))

;;; ---------------------------------------------------------------------------
;;; The provider protocol, forwarded to the base backend
;;; ---------------------------------------------------------------------------
;;; These methods are what makes this object a provider on the native seam.  The
;;; base backend's own protocol methods answer; this service changes no reading
;;; shape, no metadata shape, and no outcome shape.

(defun %base (filesystem)
  "The backend FILESYSTEM decorates."
  (sandboxed-file-system-base filesystem))

(defun %cwd (filesystem cwd)
  "CWD when the caller stated one, else the service's configured resolution base."
  (or cwd (%configuration-cwd filesystem)))

(defmethod file-system-resolve ((filesystem sandboxed-file-system) path
                                &key cwd signal)
  (file-system-resolve (%base filesystem) path
                       :cwd (%cwd filesystem cwd)
                       :signal signal))

(defmethod file-system-process-path ((filesystem sandboxed-file-system) target)
  (file-system-process-path (%base filesystem) target))

(defmethod file-system-process-path-from-host-path
    ((filesystem sandboxed-file-system) host-path)
  (file-system-process-path-from-host-path (%base filesystem) host-path))

(defmethod file-system-file-url ((filesystem sandboxed-file-system) target)
  (file-system-file-url (%base filesystem) target))

(defmethod file-system-contains ((filesystem sandboxed-file-system) parent child)
  (file-system-contains (%base filesystem) parent child))

(defmethod file-system-stat ((filesystem sandboxed-file-system) target
                             &optional signal)
  (file-system-stat (%base filesystem) target signal))

(defmethod file-system-lstat ((filesystem sandboxed-file-system) path
                              &key cwd signal)
  (file-system-lstat (%base filesystem) path
                     :cwd (%cwd filesystem cwd)
                     :signal signal))

(defmethod file-system-read-text ((filesystem sandboxed-file-system) target
                                  &optional signal)
  (file-system-read-text (%base filesystem) target signal))

(defmethod file-system-stream-text ((filesystem sandboxed-file-system) target
                                    &optional signal)
  (file-system-stream-text (%base filesystem) target signal))

(defmethod file-system-read-bytes ((filesystem sandboxed-file-system) target
                                   max-bytes &optional signal)
  (file-system-read-bytes (%base filesystem) target max-bytes signal))

(defmethod file-system-read-byte-range ((filesystem sandboxed-file-system) target
                                        range &optional signal)
  (file-system-read-byte-range (%base filesystem) target range signal))

(defmethod file-system-list-dir ((filesystem sandboxed-file-system) target
                                 &optional signal)
  (file-system-list-dir (%base filesystem) target signal))

;;; ---------------------------------------------------------------------------
;;; Mutation
;;; ---------------------------------------------------------------------------

(defmethod file-system-write-text ((filesystem sandboxed-file-system) target
                                   content &optional expected signal sandbox-policy)
  "Fence the write by the per-call policy, then delegate to the base write."
  (file-system-write-text (%base filesystem)
                          (checked-target filesystem target sandbox-policy)
                          content expected signal sandbox-policy))

(defmethod file-system-edit-text ((filesystem sandboxed-file-system) target edit
                                  &optional expected signal sandbox-policy)
  "Fence the edit by the per-call policy, then delegate to the base edit."
  (file-system-edit-text (%base filesystem)
                         (checked-target filesystem target sandbox-policy)
                         edit expected signal sandbox-policy))

(defmethod file-system-delete ((filesystem sandboxed-file-system) target
                               &optional expected signal sandbox-policy)
  "Fence the delete by the per-call policy, then delegate to the base delete.

Deletion is a mutation like the write and the edit: `read-only' refuses it, and
`workspace-write' allows it only under a writable root.  `APPLY-PATCH' removes
the file it replaces through this method, so a patch is fenced by the same mode
its writes are."
  (file-system-delete (%base filesystem)
                      (checked-target filesystem target sandbox-policy)
                      expected signal sandbox-policy))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native provider -> legacy consumer
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so a legacy consumer (the boot tree's
;;; working-directory plugin, the legacy fs-observation gate) may still call the
;;; legacy generic on an instance the adapter provided under +FS-SERVICE-NAME+.
;;; NATIVE.FS's own bridge specializes those generics on its FILE-SYSTEM
;;; subclasses; this class is a SERVICE (a native service composes, it does not
;;; subclass the seam), so each legacy generic needs its own method here.  The
;;; forwarding is one method per operation, with the same lambda list, so no call
;;; shape moves.  The legacy package stays a dependency for exactly this reason;
;;; the bridge goes away with it.

(defmethod eikonal.harness.fs.fs:file-system-sandbox-mode
    ((filesystem sandboxed-file-system))
  (file-system-sandbox-mode filesystem))

(defmethod eikonal.harness.fs.fs:file-system-resolve
    ((filesystem sandboxed-file-system) path &key cwd signal)
  (file-system-resolve filesystem path :cwd cwd :signal signal))

(defmethod eikonal.harness.fs.fs:file-system-process-path
    ((filesystem sandboxed-file-system) target)
  (file-system-process-path filesystem target))

(defmethod eikonal.harness.fs.fs:file-system-process-path-from-host-path
    ((filesystem sandboxed-file-system) host-path)
  (file-system-process-path-from-host-path filesystem host-path))

(defmethod eikonal.harness.fs.fs:file-system-file-url
    ((filesystem sandboxed-file-system) target)
  (file-system-file-url filesystem target))

(defmethod eikonal.harness.fs.fs:file-system-contains
    ((filesystem sandboxed-file-system) parent child)
  (file-system-contains filesystem parent child))

(defmethod eikonal.harness.fs.fs:file-system-stat
    ((filesystem sandboxed-file-system) target &optional signal)
  (file-system-stat filesystem target signal))

(defmethod eikonal.harness.fs.fs:file-system-lstat
    ((filesystem sandboxed-file-system) path &key cwd signal)
  (file-system-lstat filesystem path :cwd cwd :signal signal))

(defmethod eikonal.harness.fs.fs:file-system-read-text
    ((filesystem sandboxed-file-system) target &optional signal)
  (file-system-read-text filesystem target signal))

(defmethod eikonal.harness.fs.fs:file-system-stream-text
    ((filesystem sandboxed-file-system) target &optional signal)
  (file-system-stream-text filesystem target signal))

(defmethod eikonal.harness.fs.fs:file-system-read-bytes
    ((filesystem sandboxed-file-system) target max-bytes &optional signal)
  (file-system-read-bytes filesystem target max-bytes signal))

(defmethod eikonal.harness.fs.fs:file-system-read-byte-range
    ((filesystem sandboxed-file-system) target range &optional signal)
  (file-system-read-byte-range filesystem target range signal))

(defmethod eikonal.harness.fs.fs:file-system-list-dir
    ((filesystem sandboxed-file-system) target &optional signal)
  (file-system-list-dir filesystem target signal))

(defmethod eikonal.harness.fs.fs:file-system-write-text
    ((filesystem sandboxed-file-system) target content
     &optional expected signal sandbox-policy)
  (file-system-write-text filesystem target content expected signal sandbox-policy))

(defmethod eikonal.harness.fs.fs:file-system-delete
    ((filesystem sandboxed-file-system) target
     &optional expected signal sandbox-policy)
  (file-system-delete filesystem target expected signal sandbox-policy))

(defmethod eikonal.harness.fs.fs:file-system-edit-text
    ((filesystem sandboxed-file-system) target edit
     &optional expected signal sandbox-policy)
  (file-system-edit-text filesystem target edit expected signal sandbox-policy))
