;;;; vocabulary.lisp --- the shapes crossing the bash execution seam
;;;;
;;;; Port of `packages/shell/shell/src/types.ts'.  The original is types only, and
;;;; most of what it declares is a shape of a plain object rather than a thing
;;;; with behavior.  Those members are recorded on the readers below and on the
;;;; generic functions the process class carries.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   one request                (:command "ls" [:workdir "/abs"] [:timeout-ms N]
;;;;                               [:stdout-max-bytes N] [:signal ABORT-SIGNAL]
;;;;                               [:stdin "…"] [:env ALIST] [:dsh-env ALIST]
;;;;                               [:sandbox-policy POLICY])
;;;;   a resolved spec            the request's members with workdir, timeout-ms,
;;;;                              stdout-max-bytes and sandbox-policy required
;;;;   a sandbox fact             (:mode MODE :denied BOOLEAN
;;;;                               [:enforcement :full|:partial] [:runner-failed T])
;;;;   one foreground outcome     (:exit-code N|NIL :signal KEYWORD|NIL :timed-out T
;;;;                               :aborted T :timeout-ms N :stdout COLLECTED
;;;;                               :stderr COLLECTED [:sandbox FACTS])
;;;;   a collected output         (:text "…" :truncated BOOLEAN [:spill-path PATH])
;;;;   one background read        (:delta "…" :lossy BOOLEAN
;;;;                               [:stdout-spill-path PATH] [:stderr-spill-path PATH])
;;;;   a process status           :running | :completed | :killed
;;;;
;;;; Four differences from the original:
;;;;
;;;;   The shapes are plists, and the readers name their members
;;;;     `ShellExecRequest', `ShellExecSpec', `ShellSandboxInfo', `ShellRunResult',
;;;;     `ShellProcessRead', and `CollectedOutput' are shapes of plain data.  A
;;;;     plist carries the same shape, so each has a reader here in place of the
;;;;     original's property read.
;;;;   `ShellProcess' is a class whose behavioral members are generic functions
;;;;     It is an interface: a provider's own object satisfies one.  A Common Lisp
;;;;     object that satisfies a shape is an instance of a class, so it is a class
;;;;     here whose three members are generic functions whose method on the class
;;;;     refuses — the reading SUBPROCESS-HANDLE and TERMINAL-BACKEND-SESSION
;;;;     settled on.  STATUS, EXIT-CODE, SIGNAL, and SANDBOX are data members, so
;;;;     they are accessors rather than generic functions.
;;;;   A promise is its value, and waiting is a call
;;;;     `done' is a promise of nothing.  This port has no promise, so
;;;;     SHELL-PROCESS-DONE blocks until the underlying process settles and answers
;;;;     nothing — the reading SUBPROCESS-HANDLE-DONE settled on.
;;;;   `AbortSignal' is EIKONAL.HARNESS.UTIL.TIMEOUT's signal, named in docstrings only
;;;;     Nothing here reads a signal; a provider does.  See the package header for
;;;;     why the dependency stays off this package.

(in-package #:eikonal.harness.shell.shell)

;;; ---------------------------------------------------------------------------
;;; One caller request, and its resolved spec
;;; ---------------------------------------------------------------------------

(defun shell-exec-request-command (request)
  "The shell source REQUEST asks to run."
  (getf request :command))

(defun shell-exec-request-workdir (request)
  "REQUEST's optional working-directory override, or NIL for the implementation's."
  (getf request :workdir))

(defun shell-exec-request-timeout-ms (request)
  "REQUEST's optional foreground timeout in milliseconds, or NIL."
  (getf request :timeout-ms))

(defun shell-exec-request-stdout-max-bytes (request)
  "REQUEST's optional foreground stdout capture budget in bytes, or NIL."
  (getf request :stdout-max-bytes))

(defun shell-exec-request-signal (request)
  "The EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that kills REQUEST's command, or NIL."
  (getf request :signal))

(defun shell-exec-request-stdin (request)
  "The bytes REQUEST writes to the command's stdin then closes, or NIL for none."
  (getf request :stdin))

(defun shell-exec-request-env (request)
  "REQUEST's ordinary environment entries, an alist, or NIL for none."
  (getf request :env))

(defun shell-exec-request-dsh-env (request)
  "REQUEST's harness-owned `DSH_*' snapshot, an alist, or NIL for none."
  (getf request :dsh-env))

(defun shell-exec-request-sandbox-policy (request)
  "REQUEST's fully resolved per-call sandbox policy, or NIL."
  (getf request :sandbox-policy))

(defun shell-exec-spec-command (spec)
  "The shell source SPEC carries."
  (getf spec :command))

(defun shell-exec-spec-workdir (spec)
  "The resolved working directory SPEC's command runs in."
  (getf spec :workdir))

(defun shell-exec-spec-timeout-ms (spec)
  "The resolved foreground timeout in milliseconds SPEC applies."
  (getf spec :timeout-ms))

(defun shell-exec-spec-stdout-max-bytes (spec)
  "The resolved foreground stdout capture budget in bytes SPEC applies."
  (getf spec :stdout-max-bytes))

(defun shell-exec-spec-signal (spec)
  "The EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that kills SPEC's command, or NIL."
  (getf spec :signal))

(defun shell-exec-spec-stdin (spec)
  "The bytes SPEC writes to the command's stdin then closes, or NIL for none."
  (getf spec :stdin))

(defun shell-exec-spec-env (spec)
  "SPEC's ordinary environment entries, an alist, or NIL for none."
  (getf spec :env))

(defun shell-exec-spec-dsh-env (spec)
  "SPEC's harness-owned `DSH_*' snapshot, an alist, or NIL for none."
  (getf spec :dsh-env))

(defun shell-exec-spec-sandbox-policy (spec)
  "SPEC's resolved sandbox policy, or NIL for an executor that does not confine."
  (getf spec :sandbox-policy))

;;; ---------------------------------------------------------------------------
;;; A captured output stream and a sandbox fact
;;; ---------------------------------------------------------------------------

(defun collected-output-text (output)
  "The retained text of one captured stream."
  (getf output :text))

(defun collected-output-truncated (output)
  "Whether OUTPUT dropped unread bytes."
  (getf output :truncated))

(defun collected-output-spill-path (output)
  "The full-stream spill file OUTPUT points at, present only when one exists."
  (getf output :spill-path))

(defun shell-sandbox-info-mode (info)
  "The sandbox mode INFO's command actually ran under."
  (getf info :mode))

(defun shell-sandbox-info-denied (info)
  "Whether INFO's sandbox denied a file operation."
  (getf info :denied))

(defun shell-sandbox-info-enforcement (info)
  "How completely INFO's runner enforced the requested mode, or NIL."
  (getf info :enforcement))

(defun shell-sandbox-info-runner-failed (info)
  "Whether INFO's sandbox runner failed before the command could run."
  (getf info :runner-failed))

;;; ---------------------------------------------------------------------------
;;; The foreground outcome
;;; ---------------------------------------------------------------------------

(defun shell-run-result-exit-code (result)
  "RESULT's exit code, or NIL when preparation expired or a signal killed it."
  (getf result :exit-code))

(defun shell-run-result-signal (result)
  "RESULT's terminating signal keyword, or NIL."
  (getf result :signal))

(defun shell-run-result-timed-out (result)
  "Whether the executor's own timeout was the first cause to cut RESULT short."
  (getf result :timed-out))

(defun shell-run-result-aborted (result)
  "Whether the caller's cancellation was the first cause to kill RESULT."
  (getf result :aborted))

(defun shell-run-result-timeout-ms (result)
  "The effective timeout RESULT ran under, in milliseconds."
  (getf result :timeout-ms))

(defun shell-run-result-stdout (result)
  "RESULT's captured stdout."
  (getf result :stdout))

(defun shell-run-result-stderr (result)
  "RESULT's captured stderr."
  (getf result :stderr))

(defun shell-run-result-sandbox (result)
  "RESULT's sandbox facts, or NIL for an unsandboxed executor."
  (getf result :sandbox))

;;; ---------------------------------------------------------------------------
;;; A background process
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +shell-process-statuses+ '(:running :completed :killed)
  :test #'equalp
  :documentation "Every lifecycle state a background process passes through.

A parameter rather than a constant because SBCL compares a constant's new value
with the old one by EQL when it reloads a fasl, and a list built by the reader is a
fresh cons each time.")

(defun shell-process-status-p (status)
  "Whether STATUS is one of +SHELL-PROCESS-STATUSES+."
  (and (member status +shell-process-statuses+) t))

(defclass shell-process ()
  ((status :initarg :status :initform :running :accessor shell-process-status)
   (exit-code :initarg :exit-code :initform nil :accessor shell-process-exit-code)
   (signal :initarg :signal :initform nil :accessor shell-process-signal)
   (sandbox :initarg :sandbox :initform nil :accessor shell-process-sandbox))
  (:documentation
   "One live background process and the members a provider owes.

It is the only access path; buffered output remains readable after exit.
Composition teardown kills running processes and awaits SHELL-PROCESS-DONE; an
executor-only reload leaves them running.  A provider subclasses this and
implements the three generic functions below."))

(defgeneric shell-process-done (process)
  (:documentation
   "Block until PROCESS's underlying process settles, and answer nothing.

The original's `done' is a promise of nothing that never rejects; here the
settlement is the act of calling this, and a provider failure is absorbed into the
process's own stamped facts rather than signalled."))

(defmethod shell-process-done ((process shell-process))
  (%unimplemented process 'done))

(defgeneric shell-process-read-output (process)
  (:documentation
   "Consume the output PROCESS has produced since the previous read.

Answers a plist as the file header spells it.  Consecutive reads never re-deliver,
and a read that lost data flags the loss and points at full-stream spill files when
available."))

(defmethod shell-process-read-output ((process shell-process))
  (%unimplemented process 'read-output))

(defgeneric shell-process-kill (process)
  (:documentation
   "Terminate PROCESS's provider-managed range.

Answers T for a range this call newly asked to terminate and NIL when it had
already finished, so the call is idempotent."))

(defmethod shell-process-kill ((process shell-process))
  (%unimplemented process 'kill))

;;; ---------------------------------------------------------------------------
;;; One incremental background read
;;; ---------------------------------------------------------------------------

(defun shell-process-read-delta (read)
  "The output READ consumed since the previous read, stderr in a marked section."
  (getf read :delta))

(defun shell-process-read-lossy (read)
  "Whether truncation dropped unread bytes READ's delta cannot include."
  (getf read :lossy))

(defun shell-process-read-stdout-spill-path (read)
  "READ's full stdout spill file, present only when stdout truncation made one."
  (getf read :stdout-spill-path))

(defun shell-process-read-stderr-spill-path (read)
  "READ's full stderr spill file, present only when stderr truncation made one."
  (getf read :stderr-spill-path))
