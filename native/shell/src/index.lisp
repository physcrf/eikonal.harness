;;;; index.lisp --- the bash execution capability seam
;;;;
;;;; Port of `packages/shell/shell/src/index.ts', and of the Cordis service shape
;;;; into a native one.
;;;;
;;;; SHELL-EXECUTOR is the seam's one abstract service, provided to the
;;;; surrounding tree under the `shell' key: subclass it, implement the three
;;;; abstract members, and mount the subclass as one native service.  One
;;;; implementation per context is a property of the adapter's `:provide' step,
;;;; which is what makes a second implementation fail on the tree key.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service name is the symbol SHELL, not the string "shell"
;;;;     `super(ctx, 'shell')' names the service with a string and a consumer
;;;;     reads it as the property `ctx.shell'.  This port resolves a service by
;;;;     the name it was registered under and its convention for a camelCase
;;;;     property is a kebab-case symbol, so the name is +SHELL-SERVICE-NAME+.
;;;;     It is imported from the legacy package rather than redefined, so the key
;;;;     the tree maps onto and the key a consumer resolves are one symbol.
;;;;   The abstract members are generic functions
;;;;     `resolve', `run', and `start' are TypeScript `abstract' methods, so a
;;;;     provider that omits one is a build failure; nothing is abstract here, so
;;;;     each is a generic function whose base method refuses through
;;;;     UNIMPLEMENTED-OPERATION-ERROR.
;;;;   The sandbox-mode getter is a generic function
;;;;     `get sandboxMode()' answers `undefined' on the base and is overridden by a
;;;;     sandboxing subclass; SHELL-SANDBOX-MODE is a generic function whose base
;;;;     method answers NIL, which is this port's `undefined'.
;;;;   The `declare module' augmentation is not ported
;;;;     `interface Context { shell: ShellExecutor }' is a compile-time declaration
;;;;     with no runtime counterpart; a consumer resolves the service by
;;;;     +SHELL-SERVICE-NAME+.
;;;;   The class is a plain native service, not a `cordis:service'
;;;;     The tree still provides a legacy provider, so the adapter maps this
;;;;     class onto +SHELL-SERVICE-NAME+; a framework service would be activated a
;;;;     second time by that provide (see docs/migration-playbook.md §2.8).
;;;;     ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse, which
;;;;     is the same contract the sibling native seams keep even when the list is
;;;;     empty.

(in-package #:eikonal.harness.native.shell)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;; +SHELL-SERVICE-NAME+ and +SHELL-SETTINGS-NAMESPACE+ are imported from the
;; legacy package: the row's `:provide' alist maps this service onto the exact
;; symbol a consumer already resolves, and a settings document carried between
;; platforms keeps resolving on both provider families.

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service shell-executor
    (:documentation
     "Abstract bash execution service, provided to the surrounding tree as `shell'.

Subclass it, implement the abstract members, and mount the subclass as one native
service.  One implementation per tree key: the adapter's provide fails on a
duplicate, which is the same one-provider-per-context rule the source got from
Cordis' duplicate-service guard.

A native provider's own service name is what the native context knows it by, so
the adapter's `:provide' entry maps that name onto +SHELL-SERVICE-NAME+; two
native providers may coexist in one native context, and only the tree key is
shared.

DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.  The abstract
seam owns no registration of its own, so the list starts empty; a concrete
provider that registers something pushes each disposer here.

Implementations must honor these semantics:

  - SHELL-RUN refuses only for infrastructure failures.  Nonzero exits, timeout
    kills, and abort kills answer a SHELL-RUN-RESULT.
  - SHELL-START answers after launch preparation; cancellation or setup failure
    refuses before a handle is published.  No timeout applies to background
    processes.  Once published, SHELL-PROCESS-DONE settles at process close and
    never refuses; a subprocess provider failure settles as `killed' with the error
    on stderr.
  - SHELL-PROCESS-READ-OUTPUT is incremental: consecutive reads never repeat
    output.  Lossy reads report truncation and available spill files.
  - A still-running background process is stopped and awaited when its owning
    composition tears down.")
  ((disposers :initform '() :accessor shell-executor-disposers)))

(defmethod activate ((executor shell-executor))
  "Start EXECUTOR and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete provider that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which is
what makes a partial ACTIVATE safe to roll back."
  (setf (shell-executor-disposers executor) '())
  executor)

(defmethod deactivate ((executor shell-executor))
  "Run every disposer EXECUTOR owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete provider's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (shell-executor-disposers executor)))
    (funcall dispose))
  (setf (shell-executor-disposers executor) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; The abstract members
;;; ---------------------------------------------------------------------------

(defgeneric shell-sandbox-mode (executor)
  (:documentation
   "The sandbox mode EXECUTOR applies by default, or NIL when it does not sandbox.

The capability fact a tool layer reads to advertise the mode; an actual execution
carries its own resolved per-call policy.")
  (:method ((executor shell-executor))
    (declare (ignore executor))
    nil))

(defgeneric shell-resolve (executor request)
  (:documentation
   "Apply EXECUTOR's defaults and caps to REQUEST, and answer the resolved spec.

REQUEST is `(:COMMAND … [:WORKDIR …] [:TIMEOUT-MS …] …)' as the file header spells
it; omitted fields get this implementation's defaults and capped fields are
clamped.  The answer is a fully-specified spec to hand to SHELL-RUN or SHELL-START,
never the raw request.")
  (:method ((executor shell-executor) request)
    (declare (ignore request))
    (%unimplemented executor 'resolve)))

(defgeneric shell-run (executor spec)
  (:documentation
   "Run SPEC's preparation and foreground command under its resolved timeout.

SPEC is a resolved spec from SHELL-RESOLVE, never a raw request.  Answers the
outcome; nonzero exits, timeout kills, and abort kills answer a descriptive result
rather than refuse.  Refuses on preparation failure or caller cancellation before
process publication.")
  (:method ((executor shell-executor) spec)
    (declare (ignore spec))
    (%unimplemented executor 'run)))

(defgeneric shell-start (executor spec)
  (:documentation
   "Prepare a background process and publish its live handle.

SPEC is a resolved spec from SHELL-RESOLVE, never a raw request.  Answers the live
process handle after preparation; cancellation or setup failure refuses before a
handle is published.")
  (:method ((executor shell-executor) spec)
    (declare (ignore spec))
    (%unimplemented executor 'start)))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, legacy provider -> native consumer
;;; ---------------------------------------------------------------------------
;;; BASH-LOCAL and BASH-SANDBOX are still legacy systems, and a composition still
;;; provides their instances under +SHELL-SERVICE-NAME+.  A native consumer (the
;;; ported tool layers and the permission presets) calls the generics defined
;;; above on whatever object the tree provides, so each one dispatches a legacy
;;; provider through the legacy generic.  The forwarding is one method per
;;; operation, with the same lambda list, so no call shape moves.
;;;
;;; The process handle is bridged too: a legacy provider's background process is a
;;; legacy SHELL-PROCESS, and the native consumer reads its facts and members
;;; through the native accessors and generics.  The legacy package stays a
;;; dependency for exactly this reason: it owns the provider classes, the process
;;; class, and the operations being forwarded.  The bridge goes away with it.

(defmethod shell-sandbox-mode
    ((executor eikonal.harness.shell.shell:shell-executor))
  (eikonal.harness.shell.shell:shell-sandbox-mode executor))

(defmethod shell-resolve
    ((executor eikonal.harness.shell.shell:shell-executor) request)
  (eikonal.harness.shell.shell:shell-resolve executor request))

(defmethod shell-run
    ((executor eikonal.harness.shell.shell:shell-executor) spec)
  (eikonal.harness.shell.shell:shell-run executor spec))

(defmethod shell-start
    ((executor eikonal.harness.shell.shell:shell-executor) spec)
  (eikonal.harness.shell.shell:shell-start executor spec))

(defmethod shell-process-status
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-status process))

(defmethod shell-process-exit-code
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-exit-code process))

(defmethod shell-process-signal
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-signal process))

(defmethod shell-process-sandbox
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-sandbox process))

(defmethod shell-process-done
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-done process))

(defmethod shell-process-read-output
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-read-output process))

(defmethod shell-process-kill
    ((process eikonal.harness.shell.shell:shell-process))
  (eikonal.harness.shell.shell:shell-process-kill process))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native provider -> legacy consumer
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so a legacy consumer may still call the
;;; legacy generic on a native provider the adapter provided.  Each legacy generic
;;; therefore dispatches a native provider through the native generic above.  The
;;; four process accessors and the three process members are bridged for the same
;;; reason: a native provider's background handle is a native SHELL-PROCESS, and a
;;; legacy consumer reads it the way it read a legacy one.
;;;
;;; Both directions are one file because they are one seam, and both go away with
;;; the legacy package.

(defmethod eikonal.harness.shell.shell:shell-sandbox-mode
    ((executor shell-executor))
  (shell-sandbox-mode executor))

(defmethod eikonal.harness.shell.shell:shell-resolve
    ((executor shell-executor) request)
  (shell-resolve executor request))

(defmethod eikonal.harness.shell.shell:shell-run
    ((executor shell-executor) spec)
  (shell-run executor spec))

(defmethod eikonal.harness.shell.shell:shell-start
    ((executor shell-executor) spec)
  (shell-start executor spec))

(defmethod eikonal.harness.shell.shell:shell-process-status
    ((process shell-process))
  (shell-process-status process))

(defmethod eikonal.harness.shell.shell:shell-process-exit-code
    ((process shell-process))
  (shell-process-exit-code process))

(defmethod eikonal.harness.shell.shell:shell-process-signal
    ((process shell-process))
  (shell-process-signal process))

(defmethod eikonal.harness.shell.shell:shell-process-sandbox
    ((process shell-process))
  (shell-process-sandbox process))

(defmethod eikonal.harness.shell.shell:shell-process-done
    ((process shell-process))
  (shell-process-done process))

(defmethod eikonal.harness.shell.shell:shell-process-read-output
    ((process shell-process))
  (shell-process-read-output process))

(defmethod eikonal.harness.shell.shell:shell-process-kill
    ((process shell-process))
  (shell-process-kill process))
