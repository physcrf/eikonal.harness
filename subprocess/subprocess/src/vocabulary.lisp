;;;; vocabulary.lisp --- the shapes crossing the subprocess seam
;;;;
;;;; Port of `packages/subprocess/subprocess/src/types.ts'.  The original is
;;;; types only, and most of what it declares is a shape of a plain object or of
;;;; a Node stream rather than a thing with behavior.  Those members are recorded
;;;; on the readers below and on the generic functions the service's docstrings
;;;; name, and their accessors land with the first consumer that needs one.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   one spawn request
;;;;     (:argv #("bash" "-c" "ls") :cwd "/abs/dir"
;;;;      :stdio (:stdin STDIN-MODE :stdout OUTPUT-MODE :stderr OUTPUT-MODE
;;;;              [:control :pipe])
;;;;      :grace-ms 5000 [:signal ABORT-SIGNAL] [:env ALIST])
;;;;   STDIN-MODE    :ignore | :pipe | (:data "text")
;;;;   OUTPUT-MODE   :pipe | :inherit | (:max-bytes N [:spill (:max-bytes M)])
;;;;   an environment  (("PATH" . "/usr/bin:…") ("DEEPSEEK_API_KEY" . NIL) …)
;;;;   a collected read  (:text "…" :next-offset 42 :lossy NIL
;;;;                      [:spill-path "/tmp/…"])
;;;;   a terminal spawn
;;;;     (:argv #(…) :cwd "/abs/dir" :rows 24 :cols 80 :terminal-type "xterm-256color"
;;;;      [:shell-activity t] :grace-ms 5000 [:env ALIST] [:signal ABORT-SIGNAL])
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The interfaces are plists, and the readers name their members
;;;;     `SubprocessSpawnSpec', `SubprocessStdio', `SubprocessCollect',
;;;;     `SubprocessOutputRead', `SubprocessTerminalSpawnSpec', and the two
;;;;     foreground/activity records are shapes of plain data.  A plist carries
;;;;     the same shape, so each has a reader here in place of the original's
;;;;     property read; a member nothing reads yet has no reader.
;;;;
;;;;   The handles are classes, and their members are generic functions
;;;;     `SubprocessHandle' and `SubprocessTerminalHandle' are interfaces: a
;;;;     provider's own object satisfies one, and Node's `Readable', `Writable',
;;;;     and `Duplex' are the stream types their members hold.  A Common Lisp
;;;;     object that satisfies a shape is an instance of a class, so both are
;;;;     classes here — SUBPROCESS-HANDLE and SUBPROCESS-TERMINAL-HANDLE — whose
;;;;     slots are the readers, and whose members are generic functions whose
;;;;     method on the class refuses.  A provider subclasses them; a consumer
;;;;     reads them by the name they were given.
;;;;
;;;;   Every stream is a Common Lisp stream, and the byte-mode ones are binary
;;;;     `Writable', `Readable', and `Duplex' are a writer, a reader, and a
;;;;     bidirectional stream.  The three slots hold what the spec asked for and
;;;;     NIL otherwise: SUBPROCESS-HANDLE-STDIN is a character stream a caller
;;;;     writes text to, while STDOUT, STDERR, and CONTROL are binary streams
;;;;     whose octets are the caller's to frame.
;;;;
;;;;   A promise is its value, and waiting is a call
;;;;     `done' is a promise of `SubprocessOutcome', `waitForExit' a promise of a
;;;;     boolean, and every terminal member answers a promise.  This port has no
;;;;     promise, so `done' is SUBPROCESS-HANDLE-DONE, which blocks until the
;;;;     process has settled and answers the outcome; `waitForExit' is
;;;;     SUBPROCESS-HANDLE-WAIT-FOR-EXIT, which blocks and answers the boolean.
;;;;     This is the reading EIKONAL.HARNESS.LLM.LLM and
;;;;     EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE settled on for the same type.
;;;;
;;;;   An outcome is a plist and a signal is a keyword
;;;;     `SubprocessOutcome' is `(:exit-code 0 :signal NIL)', where the exit code
;;;;     is NIL when the process died from a signal and the signal is one of
;;;;     +TERMINAL-SIGNALS+ or NIL.  `null' has a spelling here, so the two
;;;;     members keep the distinction the original draws.
;;;;
;;;;   The dispositions are keywords, and `pipe' names both directions
;;;;     `'ignore'' and `'pipe'' are `:IGNORE' and `:PIPE', and `{ data }' is
;;;;     `(:DATA "…")'.  An output mode is `:PIPE', `:INHERIT', or a collect
;;;;     plist — COLLECT-MODE-P tells the two apart, which is how a consumer
;;;;     branches without a type test.
;;;;
;;;;   `AbortSignal' is EIKONAL.HARNESS.UTIL.TIMEOUT's signal, named in docstrings only
;;;;     Nothing here reads a signal; the provider does, and this package does not
;;;;     depend on that one.  See the package header.

(in-package #:eikonal.harness.subprocess.subprocess)

;;; ---------------------------------------------------------------------------
;;; The managed environment namespace
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +dsh-env-prefix+ "DSH_"
  :test #'equalp
  :documentation "Namespace prefix reserved for harness-managed child environment facts.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defun eikonal.harness.environment-name-p (name)
  "Whether NAME is a harness-managed fact in the +DSH-ENV-PREFIX+ namespace.

The comparison ignores case: Windows environment names do, so a parent `dsh_*'
entry would otherwise survive a scrub and read back in the child as `$env:DSH_*'.
A deliberate lowercase `dsh_*' name on POSIX is implausible."
  (and (>= (length name) (length +dsh-env-prefix+))
       (string-equal +dsh-env-prefix+ name
                     :end1 (length +dsh-env-prefix+)
                     :end2 (length +dsh-env-prefix+))))

;;; ---------------------------------------------------------------------------
;;; One fully specified spawn request
;;; ---------------------------------------------------------------------------

(defun spawn-spec-argv (spec)
  "The executable and arguments SPEC carries; `argv[0]' is the program.

A vector of strings.  Nothing here interprets it as a shell command line."
  (getf spec :argv))

(defun spawn-spec-cwd (spec)
  "The working directory SPEC's child runs in."
  (getf spec :cwd))

(defun spawn-spec-stdio (spec)
  "SPEC's per-stream stdio dispositions, all explicit.

This seam applies no defaults, so every disposition is the caller's."
  (getf spec :stdio))

(defun spawn-spec-grace-ms (spec)
  "The positive finite grace period in milliseconds SPEC grants.

It is available to the provider's termination procedure and is used for draining
still-open collected pipes after the process exits, so an inherited descriptor
held by a survivor cannot hold the outcome open indefinitely."
  (getf spec :grace-ms))

(defun spawn-spec-signal (spec)
  "The EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL whose firing starts range termination, or NIL.

The caller owns deadlines and cause classification; this seam only reacts to the
abort."
  (getf spec :signal))

(defun spawn-spec-env (spec)
  "The explicit environment entries SPEC merges onto the provider's scrubbed base.

An alist of (NAME . VALUE) pairs with no namespace validation.  A string value is
a deliberate caller opt-in, so a forwarded credential-shaped entry or a current
`DSH_*' fact survives the scrub.  A NIL value is a tombstone that removes an
ordinary ambient entry from the child."
  (getf spec :env))

;;; ---------------------------------------------------------------------------
;;; The per-stream dispositions
;;; ---------------------------------------------------------------------------

(defun stdio-stdin (stdio)
  "STDIO's stdin disposition: :IGNORE, :PIPE, or (:DATA \"…\").

:IGNORE leaves descriptor 0 on the null device, :PIPE exposes
SUBPROCESS-HANDLE-STDIN for the caller's ongoing protocol writes, and a :DATA
plist writes those bytes and closes — the batch shape."
  (getf stdio :stdin))

(defun stdio-stdout (stdio)
  "STDIO's stdout disposition: :PIPE, :INHERIT, or a collect plist.

:PIPE exposes the raw binary stream for the caller's protocol decoding, :INHERIT
passes the parent's descriptor through so the child's diagnostics land on the
harness's own streams, and a collect plist buffers boundedly with offset-based
reads."
  (getf stdio :stdout))

(defun stdio-stderr (stdio)
  "STDIO's stderr disposition, read the way STDIO-STDOUT reads its twin."
  (getf stdio :stderr))

(defun stdio-control (stdio)
  "STDIO's control disposition: :PIPE, or NIL when none was requested.

A :PIPE requests a separate byte-mode duplex channel; its omission creates none."
  (getf stdio :control))

(defun collect-mode-p (mode)
  "Whether MODE is a collect plist rather than one of the two keywords.

The original tells an output mode's shapes apart by `typeof', a keyword mode being
a string and a collect mode an object.  A keyword is not a cons here and a collect
plist is, so the test is CONSP and a consumer branches on it."
  (consp mode))

(defun collect-max-bytes (mode)
  "MODE's in-memory cap in bytes; overflow keeps the tail."
  (getf mode :max-bytes))

(defun collect-spill-max-bytes (mode)
  "The whole-stream byte cap MODE's spill file allows, or NIL when spilling is off.

A stream larger than this cap discards its now-incomplete spill file.  An absent
spill keeps only the in-memory tail, which is the diagnostic-tail shape — a
language server's stderr."
  (let ((spill (getf mode :spill)))
    (and spill (getf spill :max-bytes))))

;;; ---------------------------------------------------------------------------
;;; A live process
;;; ---------------------------------------------------------------------------

(defclass subprocess-handle ()
  ((stdin :initarg :stdin :initform nil :reader subprocess-handle-stdin)
   (stdout :initarg :stdout :initform nil :reader subprocess-handle-stdout)
   (stderr :initarg :stderr :initform nil :reader subprocess-handle-stderr)
   (control :initarg :control :initform nil :reader subprocess-handle-control)
   (collected :initarg :collected :initform nil
              :reader subprocess-handle-collected))
  (:documentation
   "A live subprocess and its provider-managed process range.

Collected output remains readable after exit; a piped stream belongs to the caller
and is never buffered here.  A provider subclasses this, filling the slots the
spec asked for: STDIN is present exactly when the spec asked for :PIPE, STDOUT and
STDERR exactly when they asked for :PIPE, CONTROL exactly when the spec asked for
one, and COLLECTED holds a reader for each stream that asked for collect mode.

Termination and SUBPROCESS-HANDLE-WAIT-FOR-EXIT observe the same managed range.
Each provider documents the range it can observe and its signalling and
observation limits."))

(defgeneric subprocess-handle-done (handle)
  (:documentation
   "Block until the process HANDLE spawned has settled, and answer its outcome.

The outcome is `(:exit-code N :signal KEYWORD)' as the file header spells it.  The
original's `done' is a promise that rejects for spawn or provider failures; here
the failure is signalled, which is what a caller's handler-case reads."))

(defmethod subprocess-handle-done ((handle subprocess-handle))
  (%unimplemented handle 'done))

(defgeneric subprocess-handle-terminate (handle)
  (:documentation
   "Begin HANDLE's provider-documented termination procedure on its managed range.

Idempotent, a no-op once that range is gone, and also triggered by the spec's
abort signal.  This is the seam's only termination verb.  Synchronous here; the
original answers nothing and the port answers nothing either."))

(defmethod subprocess-handle-terminate ((handle subprocess-handle))
  (%unimplemented handle 'terminate))

(defgeneric subprocess-handle-wait-for-exit (handle &optional signal)
  (:documentation
   "Block until HANDLE's managed range is empty, and answer whether it is.

Not until the spawned command reports its outcome: surviving work stays
observable, so a term-trapping helper that outlives the leader holds this call
open.  Answers T when the range is empty and NIL when SIGNAL aborted first.
SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, or NIL to wait without a bound.

Signals when the provider can no longer observe its managed range."))

(defmethod subprocess-handle-wait-for-exit ((handle subprocess-handle)
                                            &optional signal)
  (declare (ignore signal))
  (%unimplemented handle 'wait-for-exit))

;;; ---------------------------------------------------------------------------
;;; Bounded collection and its offset readers
;;; ---------------------------------------------------------------------------

(defclass subprocess-output-reader ()
  ()
  (:documentation
   "Cursor-free incremental access to one collected output stream.

Offsets are whole-stream byte coordinates owned by the caller, so independent
readers cannot consume one another's output.  Reading from zero after settlement
is the batch result, and the read is then lossy exactly when the in-memory tail
lost its head — the `truncated' fact."))

(defgeneric subprocess-output-reader-read-from (reader from-byte)
  (:documentation
   "Read what READER captured since FROM-BYTE.

FROM-BYTE is a whole-stream offset to resume from — a prior read's :NEXT-OFFSET,
or zero for the first read.  Answers `(:TEXT TEXT :NEXT-OFFSET N :LOSSY BOOLEAN
[:SPILL-PATH PATH])'.

When FROM-BYTE has slid out of the in-memory tail window the read is lossy: it
answers the whole retained tail and the gap is only recoverable from the spill
file.  :SPILL-PATH is present when a spill file was created and remains intact."))

(defmethod subprocess-output-reader-read-from ((reader subprocess-output-reader)
                                              from-byte)
  (declare (ignore from-byte))
  (%unimplemented reader 'read-from))

(defun subprocess-collected-stdout (collected)
  "The reader for stdout, present exactly when stdout asked for collect mode."
  (getf collected :stdout))

(defun subprocess-collected-stderr (collected)
  "The reader for stderr, present exactly when stderr asked for collect mode."
  (getf collected :stderr))

;;; ---------------------------------------------------------------------------
;;; The terminal-process primitive
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +terminal-signals+ '(:sigint :sigterm :sigkill :sigtstp :sighup)
  :test #'equalp
  :documentation "The signals the terminal-process primitive may deliver.

Kept member-identical to the terminal seam's own signal vocabulary without a
cross-seam dependency; change both together.  The original spells them
`'SIGINT'' … `'SIGHUP'' and the port spells them keywords.")

(defun terminal-signal-p (signal)
  "Whether SIGNAL is one of +TERMINAL-SIGNALS+."
  (and (member signal +terminal-signals+) t))

(defun spawn-terminal-spec-argv (spec)
  "The executable and arguments SPEC carries; `argv[0]' is the program."
  (getf spec :argv))

(defun spawn-terminal-spec-cwd (spec)
  "The working directory SPEC's terminal runs in."
  (getf spec :cwd))

(defun spawn-terminal-spec-env (spec)
  "SPEC's explicit environment layered after the provider's ambient scrub.

An alist of (NAME . VALUE) pairs, read the way SPAWN-SPEC-ENV reads one.  The
original types this one as a plain record with no tombstones, so a NIL value is
outside the shape rather than a removal."
  (getf spec :env))

(defun spawn-terminal-spec-rows (spec)
  "SPEC's initial terminal row count."
  (getf spec :rows))

(defun spawn-terminal-spec-cols (spec)
  "SPEC's initial terminal column count."
  (getf spec :cols))

(defun spawn-terminal-spec-terminal-type (spec)
  "The terminal emulation SPEC advertises to its child through TERM."
  (getf spec :terminal-type))

(defun spawn-terminal-spec-shell-activity (spec)
  "Whether SPEC asks for interactive-shell lifecycle observation.

An unsupported launch reports unknown activity rather than refusing."
  (getf spec :shell-activity))

(defun spawn-terminal-spec-grace-ms (spec)
  "The TERM-to-KILL cleanup grace in milliseconds for the whole terminal session."
  (getf spec :grace-ms))

(defun spawn-terminal-spec-signal (spec)
  "The abort signal that cancels terminal allocation, or NIL.

A published handle owns its later lifetime, so the signal is read only while the
terminal is being allocated."
  (getf spec :signal))

(defclass subprocess-terminal-handle ()
  ((pid :initarg :pid :reader subprocess-terminal-pid)
   (output :initarg :output :reader subprocess-terminal-output))
  (:documentation
   "A live terminal process and its owned operating-system session.

Terminal allocation, foreground-group inspection and signalling, and whole-session
quiescence are one primitive, because none of the three can be reconstructed from
ordinary piped stdio without substrate-specific process control.  PID is the
top-level terminal process id and OUTPUT is the binary stream of its UTF-8 output
in delivery order, which ends after queued output when the terminal exits."))

(defgeneric subprocess-terminal-done (handle)
  (:documentation
   "Block until HANDLE's top-level process exits, and answer its outcome.

The outcome is read the way SUBPROCESS-HANDLE-DONE reads one.  The original's
`done' rejects for a terminal startup, provider, or live transport failure; here
that failure is signalled."))

(defmethod subprocess-terminal-done ((handle subprocess-terminal-handle))
  (%unimplemented handle 'done))

(defgeneric subprocess-terminal-write (handle data)
  (:documentation
   "Write DATA to HANDLE's terminal input, with no implicit newline conversion."))

(defmethod subprocess-terminal-write ((handle subprocess-terminal-handle) data)
  (declare (ignore data))
  (%unimplemented handle 'write))

(defgeneric subprocess-terminal-resize (handle cols rows)
  (:documentation
   "Set HANDLE's dimensions to COLS by ROWS and notify its foreground application."))

(defmethod subprocess-terminal-resize ((handle subprocess-terminal-handle)
                                       cols rows)
  (declare (ignore cols rows))
  (%unimplemented handle 'resize))

(defgeneric subprocess-terminal-inspect-foreground (handle)
  (:documentation
   "Inspect HANDLE's current foreground process group.

Answers `(:process-group-id N :input-waiting BOOLEAN)', or NIL when no foreground
group can be resolved.  :INPUT-WAITING says whether the provider can currently
prove that group is waiting on terminal input."))

(defmethod subprocess-terminal-inspect-foreground
    ((handle subprocess-terminal-handle))
  (%unimplemented handle 'inspect-foreground))

(defgeneric subprocess-terminal-inspect-activity (handle)
  (:documentation
   "Observe command activity on HANDLE without interpreting output.

Answers `(:state :IDLE|:BUSY|:UNKNOWN :revision N)'.  :IDLE requires positive
prompt evidence and no observed foreground, background, or stopped jobs, so
silence is never completion.  :REVISION changes with input, shell transitions, and
changed process observations, and is scoped to this handle.  An unsupported shell
and an incomplete observation both report :UNKNOWN."))

(defmethod subprocess-terminal-inspect-activity ((handle subprocess-terminal-handle))
  (%unimplemented handle 'inspect-activity))

(defgeneric subprocess-terminal-signal-foreground (handle signal)
  (:documentation
   "Deliver SIGNAL to HANDLE's current foreground process group.

SIGNAL is a member of +TERMINAL-SIGNALS+.  Answers the exact group id that
received it."))

(defmethod subprocess-terminal-signal-foreground
    ((handle subprocess-terminal-handle) signal)
  (declare (ignore signal))
  (%unimplemented handle 'signal-foreground))

(defgeneric subprocess-terminal-terminate (handle)
  (:documentation
   "Idempotently terminate every member of HANDLE's terminal session that the
provider can still observe, and wait for quiescence.

After this returns, no write, inspection, or signal call remains in flight.
Providers document their substrate-specific observability limits.  The original
answers a promise of nothing; the port answers nothing and has waited by the
time it does."))

(defmethod subprocess-terminal-terminate ((handle subprocess-terminal-handle))
  (%unimplemented handle 'terminate))
