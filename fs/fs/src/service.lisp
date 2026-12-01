;;;; service.lisp --- the abstract filesystem service
;;;;
;;;; Port of @deepseek-ai/dsh-fs (src/index.ts), the half that needs Cordis.
;;;;
;;;; An abstract FILE-SYSTEM provider whose targets preserve identity across
;;;; aliases, whose reads expose regular UTF-8 text or typed errors, whose
;;;; listings are stable and content-free, and whose mutations are atomic.
;;;; Optional guards add stale protection without changing the unguarded
;;;; contract.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The service name is the string "fs"
;;;;     `super(ctx, 'fs')` names the service with a string, and a consumer
;;;;     resolves it by that name.  EIKONAL.HARNESS.LLM.LLM's filesystem seam already reads
;;;;     it as the string "fs" through the reflection store, which matches a name
;;;;     by EQUAL, so registering a symbol here would leave that seam unable to
;;;;     find any provider.  The name is therefore +FS-SERVICE-NAME+.
;;;;
;;;;   There is no asynchrony
;;;;     Every method that answered a promise answers its value, and a chunk
;;;;     stream is a general vector — the shape this port spells a JSON array
;;;;     with.  `resolve` stays an ordinary function rather than a lazily
;;;;     evaluated one; what the original's `Promise` bought is that a remote
;;;;     backend may perform I/O before answering, and a synchronous function
;;;;     leaves that same freedom.
;;;;
;;;;   An options object is keyword arguments
;;;;     `resolve(path, opts)` and `lstat(path, opts, signal)` take an options
;;;;     object upstream, so they take :CWD and :SIGNAL here.  A bare optional
;;;;     positional argument upstream (`stat(target, signal)`) stays positional
;;;;     here, and `readBytes(target, signal, maxBytes)` moves its two required
;;;;     arguments first, because a Common Lisp optional argument cannot precede
;;;;     a required one.
;;;;
;;;;   An overridable method is a generic function
;;;;     `FileSystem` is an abstract class whose methods a backend overrides.
;;;;     Here it is a CLOS class and each overridable method is a generic
;;;;     function whose base method either answers the documented default or
;;;;     signals, so a backend writes a method instead of subclassing the whole
;;;;     class.  The two methods the original implements on the base class —
;;;;     `sandboxMode` and `processPathFromHostPath` — keep their defaults; the
;;;;     rest signal the way SAVE-TEXT does for a spill backend that implements
;;;;     nothing.
;;;;
;;;;   The sandbox policy is a documented plist, not a declared type
;;;;     `SandboxExecutionPolicy` belongs to `@deepseek-ai/dsh-sandbox`, and no
;;;;     backend in this batch confines anything: the original's own local
;;;;     backend accepts the argument and never reads it.  The parameter is
;;;;     therefore accepted and ignored, and its shape is documented on
;;;;     FILE-SYSTEM-WRITE-TEXT so a sandboxing backend lands with one less
;;;;     question to answer.
;;;;
;;;;   The three events are names and documented signatures
;;;;     `fs/write-intent`, `fs/edit-intent`, and `fs/observed` are declared in
;;;;     the original's `Events` interface, which is a type-level declaration with
;;;;     no runtime presence.  The port's event bus keys a listener by the name's
;;;;     printed form and carries no declarations, so the three names and their
;;;;     signatures are recorded here instead.  Nothing in this file dispatches
;;;;     them: the tool layer dispatches the two intents before a mutation and the
;;;;     consumer records observations, exactly as upstream.
;;;;
;;;;   Immutability is not re-implemented
;;;;     `Object.isFrozen` and `deepFreeze` have no counterpart, which
;;;;     EIKONAL.HARNESS.UTIL.VALUES already records for the whole port.

(in-package #:eikonal.harness.fs.fs)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +fs-service-name+ "fs"
  :test #'equalp
  :documentation "The name this service registers under.

A string, not a symbol, because the original's context property is `ctx.fs` and
EIKONAL.HARNESS.LLM.LLM's filesystem seam resolves it as the string \"fs\" through the
reflection store.  A DEFPARAMETER rather than a DEFCONSTANT because the value is
a string; SBCL compares a redefined constant by EQL and two equal strings never
are.")

;;; ---------------------------------------------------------------------------
;;; The events
;;; ---------------------------------------------------------------------------
;;; Recorded as prose rather than declared, because the port's event bus keys a
;;; listener by the name's printed form and carries no declarations.  A listener
;;; in any package reaches these by writing the same name.  The signatures are
;;; the original's `Events` members translated: a waterfall's listener takes the
;;; arguments followed by a continuation, an emit's listener the arguments alone.
;;;
;;;   fs/write-intent  (TARGET ACTOR NEXT)
;;;     Single-slot decision for the next FILE-SYSTEM-WRITE-TEXT.  Calling NEXT
;;;     yields the bare provider's unconditional write; the first listener that
;;;     returns an intent owns the decision rather than composing with peers.
;;;     ACTOR is the opaque tool-execution context the decider keys off, or NIL.
;;;
;;;   fs/edit-intent  (TARGET ACTOR NEXT)
;;;   fs/delete-intent (TARGET ACTOR NEXT)
;;;     Single-slot decision for the next FILE-SYSTEM-EDIT-TEXT, answering a
;;;     version-guard plist (:version V) or NIL.  The first returned guard wins,
;;;     on the same terms as the write intent.
;;;
;;;   fs/observed  (TARGET OBSERVATION ACTOR)
;;;     An authoritative presence or absence, recorded by an emit after it is
;;;     made.  Listeners must be synchronous recorders: a throw fails the tool
;;;     call, and nothing waits for a listener that would answer a promise.  An
;;;     ACTOR of NIL records nothing useful.
;;;
;;; Nothing in this file dispatches them.  The tool layer dispatches the two
;;; intents before a mutation and the consumer records observations, exactly as
;;; upstream.

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice file-system (cordis:service) ()
  :documentation
  "Abstract filesystem provider for one execution world.

Subclass it, implement the primitives, and load the subclass as a plugin.  One
implementation per context: a second load fails, the framework's standard
duplicate-service behavior.

Targets must preserve identity across aliases, reads expose regular UTF-8 text
or typed errors, listings are stable and content-free, and mutations are atomic.
The base class confines nothing: FILE-SYSTEM-SANDBOX-MODE answers NIL, and
FILE-SYSTEM-PROCESS-PATH-FROM-HOST-PATH exposes no host mapping.  A backend that
does either overrides the method.")

(defmethod initialize-instance :before ((filesystem file-system)
                                        &key name &allow-other-keys)
  "Pin the name every backend registers under, whether or not it is FILE-SYSTEM.

The original hardcodes `'fs'` in the base constructor, so a subclass that calls
`super` is registered under it no matter what the subclass is called.  A
DEFSERVICE class would instead register under its own name, which would make
LOCAL-FILE-SYSTEM reachable only as `local-file-system` — and would leave
EIKONAL.HARNESS.LLM.LLM's filesystem seam, which resolves the string \"fs\", unable to find
any provider at all.

The name has to be pinned here rather than in an :AFTER method.  CLOS runs :AFTER
methods least-specific first, so SERVICE's own :AFTER — the one that registers —
runs before any :AFTER written on a subclass, which would be too late.  A :BEFORE
method on the base class runs ahead of every :AFTER, and a slot set there is not
overwritten by the slot's initform later in the same INITIALIZE-INSTANCE.

The caller's NAME is read from the keyword arguments rather than from the slot,
because a :BEFORE method runs before the slot initargs are stored, so the slot is
still unbound there.  An explicit :NAME is left alone."
  (unless name
    (setf (cordis:service-name filesystem) +fs-service-name+)))

(defun %unimplemented (filesystem operation)
  "Report that FILESYSTEM implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of filesystem))
         :operation operation))

;;; ---------------------------------------------------------------------------
;;; Execution-world facts
;;; ---------------------------------------------------------------------------

(defgeneric file-system-sandbox-mode (filesystem)
  (:documentation
   "The sandbox mode FILESYSTEM enforces on mutations by default, or NIL.

NIL means it does not confine at all, which is the capability fact a tool layer
reads to advertise its escalation fields honestly.  The base class and the bare
local backend report NIL; a sandboxing backend answers one of :READ-ONLY,
:WORKSPACE-WRITE, or :DANGER-FULL-ACCESS.  A session override may make the
effective mode narrower or wider, so a strict escalation widening is checked per
call rather than encoded in this default-relative fact.")
  (:method ((filesystem file-system))
    (declare (ignore filesystem))
    nil))

(defgeneric file-system-resolve (filesystem path &key cwd signal)
  (:documentation
   "Resolve PATH into a stable target plist for FILESYSTEM.

A relative PATH resolves against CWD, or against the backend's configured base
when CWD is omitted.  SIGNAL is cancellation for the resolution.  The same file
answers the same :TARGET-KEY however it is spelled, which is what makes aliases
share stale guards.  May perform I/O, since a remote or sandboxed backend may
need a round-trip to map a path to a stable identity.")
  (:method ((filesystem file-system) path &key cwd signal)
    (declare (ignore path cwd signal))
    (%unimplemented filesystem 'resolve)))

(defgeneric file-system-process-path (filesystem target)
  (:documentation
   "The canonical absolute path a subprocess in FILESYSTEM's world can open.

Deliberately separate from the target key: a consumer may pass this value to
another operating-system capability, but must keep treating the key as opaque.")
  (:method ((filesystem file-system) target)
    (declare (ignore target))
    (%unimplemented filesystem 'process-path)))

(defgeneric file-system-process-path-from-host-path (filesystem host-path)
  (:documentation
   "HOST-PATH as FILESYSTEM's execution world spells it, or NIL when it cannot.

The base provider exposes no mapping; a host-backed or explicitly shared backend
overrides this.  NIL means this execution world cannot read that host file.
EIKONAL.HARNESS.LLM.LLM's filesystem seam consumes exactly this operation, which is why the
base method answers NIL rather than signalling.")
  (:method ((filesystem file-system) host-path)
    (declare (ignore filesystem host-path))
    nil))

(defgeneric file-system-file-url (filesystem target)
  (:documentation
   "The canonical `file:` URI for TARGET in FILESYSTEM's execution world.

Backends own URI encoding, because the host platform may differ from the
execution platform.")
  (:method ((filesystem file-system) target)
    (declare (ignore target))
    (%unimplemented filesystem 'file-url)))

(defgeneric file-system-contains (filesystem parent child)
  (:documentation
   "Whether CHILD is PARENT or a descendant of it, without exposing either key.

Both targets must come from FILESYSTEM.")
  (:method ((filesystem file-system) parent child)
    (declare (ignore parent child))
    (%unimplemented filesystem 'contains)))

;;; ---------------------------------------------------------------------------
;;; Metadata
;;; ---------------------------------------------------------------------------

(defgeneric file-system-stat (filesystem target &optional signal)
  (:documentation
   "Metadata about TARGET, or NIL when it does not exist.

Answers metadata only, never content, so a consumer can reject a directory or a
special file before reading and choose between a whole-file and a streamed read
from the size.  SIGNAL is cancellation for the metadata round-trip.")
  (:method ((filesystem file-system) target &optional signal)
    (declare (ignore target signal))
    (%unimplemented filesystem 'stat)))

(defgeneric file-system-lstat (filesystem path &key cwd signal)
  (:documentation
   "Metadata about PATH without following a final symlink, or NIL when absent.

Intentionally path-shaped rather than target-shaped: FILE-SYSTEM-RESOLVE follows
symlinks to produce the stable identity a read or write uses, while this lets a
consumer reject the path itself before that follow happens.  CWD follows
FILE-SYSTEM-RESOLVE's rule for a relative PATH.  SIGNAL is cancellation.")
  (:method ((filesystem file-system) path &key cwd signal)
    (declare (ignore path cwd signal))
    (%unimplemented filesystem 'lstat)))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defgeneric file-system-read-text (filesystem target &optional signal)
  (:documentation
   "The whole regular UTF-8 text file TARGET names, as one decoded string.

SIGNAL is cancellation for the read.  Invalid UTF-8 and a binary sample are
typed failures, not truncated text.")
  (:method ((filesystem file-system) target &optional signal)
    (declare (ignore target signal))
    (%unimplemented filesystem 'read-text)))

(defgeneric file-system-stream-text (filesystem target &optional signal)
  (:documentation
   "The whole regular text file TARGET names, as a vector of decoded chunks.

The same text semantics as FILE-SYSTEM-READ-TEXT, for a caller that would rather
not hold one large string; chunk boundaries carry no meaning.  A backend owns
cross-chunk UTF-8 decoding and binary rejection, so the policy layer never
touches raw bytes.  SIGNAL is cancellation for the stream, including between
chunks.

This port has no laziness, so the chunks are produced eagerly and the whole text
is held while they are; what a caller gets is the chunk vector the original's
`AsyncIterable` would have yielded.")
  (:method ((filesystem file-system) target &optional signal)
    (declare (ignore target signal))
    (%unimplemented filesystem 'stream-text)))

(defgeneric file-system-read-bytes (filesystem target max-bytes &optional signal)
  (:documentation
   "The whole regular file TARGET names as raw octets, at most MAX-BYTES long.

No decoding and no binary rejection.  The bound lives at this seam so a backend
can never buffer an unbounded file: a target known or discovered to exceed
MAX-BYTES fails with FS_TOO_LARGE instead of answering a truncated result.
SIGNAL is cancellation for the read.  The result is a general vector of
(UNSIGNED-BYTE 8), which is this port's spelling of `Uint8Array`.

MAX-BYTES precedes SIGNAL because a Common Lisp optional argument cannot precede
a required one; the original's order is (target, signal, maxBytes).")
  (:method ((filesystem file-system) target max-bytes &optional signal)
    (declare (ignore target max-bytes signal))
    (%unimplemented filesystem 'read-bytes)))

(defgeneric file-system-read-byte-range (filesystem target range &optional signal)
  (:documentation
   "The bytes of TARGET at [OFFSET, OFFSET + LENGTH), as raw octets.

RANGE is a plist with :OFFSET, the 0-based first byte, and :LENGTH, the largest
byte count; both are non-negative integers.  The window is the bound here rather
than the file, so a backend transfers at most LENGTH bytes beyond the prefix it
skips to reach OFFSET and never buffers the whole file.  A window the file ends
inside is shorter, and one at or past the end is empty.  SIGNAL is cancellation.")
  (:method ((filesystem file-system) target range &optional signal)
    (declare (ignore target range signal))
    (%unimplemented filesystem 'read-byte-range)))

(defgeneric file-system-list-dir (filesystem target &optional signal)
  (:documentation
   "One entry per direct child of the directory TARGET names, in stable name order.

Each entry carries a resolved child target and cheap metadata only; file contents
are never read.  SIGNAL is cancellation for the listing.")
  (:method ((filesystem file-system) target &optional signal)
    (declare (ignore target signal))
    (%unimplemented filesystem 'list-dir)))

;;; ---------------------------------------------------------------------------
;;; Mutation
;;; ---------------------------------------------------------------------------

(defgeneric file-system-write-text (filesystem target content
                                    &optional expected signal sandbox-policy)
  (:documentation
   "Atomically create or replace TARGET with the UTF-8 text CONTENT.

EXPECTED is the write intent guarding the write, a plist whose :KIND is
:CREATE-IF-ABSENT or :REPLACE-IF-VERSION; omitting it allows an unconditional
overwrite.  SIGNAL is cancellation, checked before atomic publication takes
effect.  Answers the outcome plist, which carries the version the write produced
and the diff basis.

SANDBOX-POLICY is the per-call mode and workspace root this write runs under, as
the plist (:mode :read-only|:workspace-write|:danger-full-access
:workspace-root ABSOLUTE-PATH :session-id ID?).  A sandboxing backend fences the
write by it and the bare backend ignores it, which is what this base class and
the local backend do; omitting it leaves the backend its own default.  The shape
is documented rather than declared because no backend in this batch confines
anything, and it is the original's `SandboxExecutionPolicy`.")
  (:method ((filesystem file-system) target content
            &optional expected signal sandbox-policy)
    (declare (ignore target content expected signal sandbox-policy))
    (%unimplemented filesystem 'write-text)))

(defgeneric file-system-delete (filesystem target &optional expected signal sandbox-policy)
  (:documentation
   "Remove TARGET, a regular file, answering `(:BEFORE TEXT-OR-NIL)'.

EXPECTED is the version guard the delete intent supplied, as `(:VERSION V)'; when
it is given, a target that moved on reports FS_STALE_VERSION rather than removing
content the caller never saw.  Omitting it removes unconditionally.  A missing
target reports FS_STALE_VERSION and a directory or other non-file reports
FS_NOT_REGULAR_FILE, matching the original's `deleteFile'.  SIGNAL is checked
before removal and SANDBOX-POLICY is the per-call plist FILE-SYSTEM-WRITE-TEXT
documents.

BEFORE is the removed text when a bounded LF-normalized diff basis is available,
so a surface can show what was deleted, and NIL otherwise.")
  (:method ((filesystem file-system) target &optional expected signal sandbox-policy)
    (declare (ignore target expected signal sandbox-policy))
    (%unimplemented filesystem 'delete)))

(defgeneric file-system-edit-text (filesystem target edit
                                   &optional expected signal sandbox-policy)
  (:documentation
   "Atomically edit TARGET's literal text, answering the outcome plist.

EDIT is the request plist (:old-string TEXT :new-string TEXT :replace-all
BOOLEAN).  EXPECTED is a plist carrying the :VERSION guard; when it is given the
guard is checked before matching, so stale content reports FS_STALE_VERSION
rather than a literal-match failure against content the caller never saw.
Omitting it edits the current content with no freshness precondition.  SIGNAL is
cancellation, checked before atomic publication takes effect, and SANDBOX-POLICY
is the same per-call plist FILE-SYSTEM-WRITE-TEXT documents.")
  (:method ((filesystem file-system) target edit
            &optional expected signal sandbox-policy)
    (declare (ignore target edit expected signal sandbox-policy))
    (%unimplemented filesystem 'edit-text)))
