;;;; index.lisp --- the sandbox-enforcing filesystem backend
;;;;
;;;; Port of `packages/fs/fs-sandbox/src/index.ts'.  SANDBOXED-FILE-SYSTEM
;;;; extends the local backend so every text-storage mechanic — resolve, stat,
;;;; read, list, the atomic write, and the read-match-write edit critical section
;;;; — stays the local implementation's, verbatim; this module adds only the
;;;; per-call POLICY fence on the three mutations.  Reads pass through untouched:
;;;; every mode permits reading.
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
;;;;   The service is a DEFSERVICE subclassing the local backend
;;;;     `class SandboxedFileSystem extends LocalFileSystem' with
;;;;     `static inject = ['sandboxPolicy']' is a CORDIS:DEFSERVICE whose superclass
;;;;     is the ported LOCAL-FILE-SYSTEM and whose `:inject' names the policy
;;;;     service.  It registers under the base class's `fs' name, because
;;;;     FILE-SYSTEM's own name pinning is a :BEFORE method on the base class and
;;;;     therefore applies to every subclass — which is what lets this backend be
;;;;     swapped in for the local one without touching any consumer.
;;;;
;;;;   The configuration validator is re-declared
;;;;     The original's `static Config' is inherited by a subclass, so
;;;;     `SandboxedFileSystem.Config' IS `LocalFileSystem.Config' and the subclass
;;;;     is constructed against the same defaults.  A DEFSERVICE's `:config' is
;;;;     keyed by class name and is NOT inherited here, so the subclass must name
;;;;     the base validator itself.  Without this, SERVICE-CONFIG is the raw row
;;;;     config with no schema default filled in, so the inherited write reads
;;;;     `:diff-basis-max-bytes' as NIL and an overwrite of an existing file dies
;;;;     in `(< byte-length nil)' (\"The value NIL is not of type REAL\") before
;;;;     anything is staged.  A create is spared only because the `and'
;;;;     short-circuits on the absent prior file.
;;;;
;;;;   The default mode is captured at construction
;;;;     `ctx.sandboxPolicy.defaultMode' is read from the injected policy service
;;;;     in an INITIALIZE-INSTANCE :AFTER, exactly as the original's constructor
;;;;     stores it, and FILE-SYSTEM-SANDBOX-MODE answers it — the capability fact
;;;;     the tool layer reads to advertise escalation.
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

(in-package #:eikonal.harness.fs.fs-sandbox)

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice sandboxed-file-system (local-file-system)
    ((default-mode :initform nil :accessor sandboxed-file-system-default-mode))
  :config #'eikonal.harness.fs.fs-local:validate-config
  :inject (list +sandbox-policy-service-name+)
  :documentation
  "Sandbox-enforcing filesystem backend, registered as the `fs' service.

Loading it INSTEAD OF the local backend, together with a sandbox policy, is the
whole swap — the model-facing tools are untouched.  `read-only' denies every
mutation, `workspace-write' allows a mutation only when the target canonicalizes
under a writable root, and `danger-full-access' delegates unfenced; a denial is
the structured FS_SANDBOX_DENIED.  The configured default mode is the capability
fact FILE-SYSTEM-SANDBOX-MODE exposes, while an approved escalation may stamp a
strictly wider per-call mode.")

(defmethod initialize-instance :after ((filesystem sandboxed-file-system)
                                       &key &allow-other-keys)
  "Capture the deployment default mode from the injected policy service.

Read once, at construction, as the original's constructor does: the mode a tool
layer advertises against is the deployment's fact, not a per-session one."
  (setf (sandboxed-file-system-default-mode filesystem)
        (sandbox-policy-default-mode
         (cordis:context-get (cordis:service-ctx filesystem)
                             +sandbox-policy-service-name+)))
  nil)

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
  (sandbox-policy-resolve
   (cordis:context-get (cordis:service-ctx filesystem)
                       +sandbox-policy-service-name+)))

(defun checked-target (filesystem target sandbox-policy)
  "Enforce the per-call policy against TARGET and answer the EXACT target to mutate.

The answer is what keeps the checked identity the mutated one — there is no
check-here-write-there window.  `danger-full-access' answers TARGET unfenced;
`read-only' denies; `workspace-write' re-canonicalizes now (RESOLVE realpaths the
deepest existing ancestor, so a concurrently swapped ancestor symlink is
reflected), requires containment under a writable root, and answers THAT fresh
target rather than the stale one."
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
;;; Mutation
;;; ---------------------------------------------------------------------------

(defmethod file-system-write-text ((filesystem sandboxed-file-system) target content
                                   &optional expected signal sandbox-policy)
  "Fence the write by the per-call policy, then delegate to the inherited write."
  (call-next-method filesystem (checked-target filesystem target sandbox-policy)
                    content expected signal sandbox-policy))

(defmethod file-system-edit-text ((filesystem sandboxed-file-system) target edit
                                  &optional expected signal sandbox-policy)
  "Fence the edit by the per-call policy, then delegate to the inherited edit."
  (call-next-method filesystem (checked-target filesystem target sandbox-policy)
                    edit expected signal sandbox-policy))

(defmethod file-system-delete ((filesystem sandboxed-file-system) target
                               &optional expected signal sandbox-policy)
  "Fence the delete by the per-call policy, then delegate to the inherited delete.

Deletion is a mutation like the write and the edit: `read-only' refuses it, and
`workspace-write' allows it only under a writable root.  `APPLY-PATCH' removes
the file it replaces through this method, so a patch is fenced by the same mode
its writes are."
  (call-next-method filesystem (checked-target filesystem target sandbox-policy)
                    expected signal sandbox-policy))
