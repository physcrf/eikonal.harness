;;;; errors.lisp --- the refusals the JSONL backend authors itself
;;;;
;;;; Port of the bare `throw new Error(...)' sites of `format.ts', `lease.ts',
;;;; and `storage.ts' that are not already seam conditions.  Every one upstream
;;;; is an untagged platform Error, so the only thing a caller can match is the
;;;; wording; the class and its `code' are new information rather than a ported
;;;; shape, following EIKONAL.HARNESS.STORAGE.STORAGE-JSON and
;;;; EIKONAL.HARNESS.SESSION.SESSION-FORMAT-CATALOG.
;;;;
;;;; Where upstream already throws a seam condition the seam's is reused and
;;;; nothing is authored here: `SessionAlreadyOwnedError' for the lease,
;;;; `SessionHandleClosedError' / `SessionReadOnlyError' /
;;;; `SessionPersistenceNotFoundError' for a handle, and
;;;; `SessionFormatUnsupportedError' for a foreign format version.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Each bare Error is a condition class on this module's base
;;;;     A condition is its own class here; the base `JSONL-ERROR' carries the
;;;;     stable `code' slot a bare Error lacks, and each subclass states its own
;;;;     report from its slots so a report cannot disagree with its data.
;;;;   The leaf-message classes keep a `message' slot
;;;;     `format.ts' interpolates the whole sentence at each throw site and the
;;;;     nested cause is not recoverable from a structured slot, so
;;;;     SESSION-LOG-CORRUPTION-ERROR and COMMITTED-EVENT-ERROR carry the built
;;;;     message — the same reading SESSION-PERSISTENCE-CORRUPTION-ERROR takes.
;;;;   A close/flush aggregate is a condition with an `errors' list
;;;;     `AggregateError' is a platform class with an `.errors' array; the port
;;;;     states JSONL-AGGREGATE-ERROR with the same two members.
;;;;   The zstd family is this package's own, except its one availability refusal
;;;;     `zstd.ts' and its two frame decoders throw untagged platform Errors; each
;;;;     becomes a class here, so a caller routes on a class and a `code' rather
;;;;     than on the wording.  The one refusal that is not upstream's is
;;;;     `zstd-unsupported-error': the physical encoding IS ported, so a configured
;;;;     `:zstd' is refused only when the host's libzstd shared library could not
;;;;     be loaded — or the configured token is not a physical encoding at all —
;;;;     and the report names the recorded load failure and `:none' as the value to
;;;;     state instead.
;;;;
;;;; Phase B adds the generation layer's and the backend's refusals.
;;;;
;;;;   The generation layer's three named errors are their own classes
;;;;     `JsonlGenerationSourceChangedError', `JsonlGenerationUnsupportedMigration
;;;;     Error', and `JsonlGenerationTargetConflictError' are classes a caller
;;;;     routes on, and `index.ts' does exactly that, so each is a condition here
;;;;     carrying the same slots and rendering the same sentence.
;;;;   Every other bare Error carries its built sentence
;;;;     `generation.ts' and `index.ts' interpolate a whole sentence at each
;;;;     throw site, so JSONL-GENERATION-ERROR and JSONL-BACKEND-ERROR each carry
;;;;     the message in the base's slot, the reading SESSION-LOG-CORRUPTION-ERROR
;;;;     already takes.
;;;;   A filesystem errno is a condition carrying both spellings
;;;;     A Node `ErrnoException' carries a string `code' (`ENOENT', `ENOTDIR');
;;;;     `SB-POSIX:SYSCALL-ERROR' carries an integer errno and a report that names
;;;;     neither.  JSONL-FILESYSTEM-ERROR carries the integer, its errno keyword,
;;;;     and a message that spells the name in upper case, which is what a caller
;;;;     matching `/ENOTDIR/' needs.

(in-package #:eikonal.harness.native.session-persistence-jsonl)

;;; ---------------------------------------------------------------------------
;;; Filesystem errnos
;;; ---------------------------------------------------------------------------
;;; The table lives here rather than beside the byte helpers because a report
;;; computes it, and a report must not depend on a file that loads later.

(defun %errno-name (errno)
  "ERRNO's symbolic name, upper case, or `ERRNOn' when this table lacks it."
  (cond ((= errno sb-posix:enoent) "ENOENT")
        ((= errno sb-posix:eexist) "EEXIST")
        ((= errno sb-posix:enotdir) "ENOTDIR")
        ((= errno sb-posix:eisdir) "EISDIR")
        ((= errno sb-posix:eacces) "EACCES")
        ((= errno sb-posix:eio) "EIO")
        ((= errno sb-posix:ebusy) "EBUSY")
        ((= errno sb-posix:eloop) "ELOOP")
        ((= errno sb-posix:enospc) "ENOSPC")
        ((= errno sb-posix:edquot) "EDQUOT")
        (t (format nil "ERRNO~d" errno))))

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition jsonl-error (error)
  ((code :initarg :code :reader jsonl-error-code)
   (message :initarg :message :initform nil :reader jsonl-error-message))
  (:documentation
   "Base for every refusal the JSONL backend authors itself.

CODE is the stable discriminant a caller routes on.  MESSAGE is the rendered
sentence for the leaf classes that build one; a subclass with structured slots
states its own report instead.")
  (:report (lambda (condition stream)
             (format stream "~a" (jsonl-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; format.ts
;;; ---------------------------------------------------------------------------

(define-condition retired-header-field-error (jsonl-error)
  ()
  (:default-initargs :code :retired-header-field)
  (:documentation
   "A parsed header carries a retired policy baseline field.
`format.ts' names the two: `sandboxMode' and `approvalPolicy'.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "session header uses retired policy baseline fields"))))

(define-condition header-line-cut-error (jsonl-error)
  ((seeded :initarg :seeded :reader header-line-cut-error-seeded)
   (cut :initarg :cut :initform nil :reader header-line-cut-error-cut))
  (:default-initargs :code :header-line-cut)
  (:documentation
   "The logical lineage and the physical inherited cut disagree at the header line.

A seeded header requires an exact inherited count; an unseeded header requires a
cut of zero.")
  (:report (lambda (condition stream)
             (if (header-line-cut-error-seeded condition)
                 (format stream "seeded session header requires an inherited event count")
                 (format stream "unseeded session header inherited event count must be 0")))))

(define-condition empty-path-error (jsonl-error)
  ((subject :initarg :subject :reader empty-path-error-subject))
  (:default-initargs :code :empty-path)
  (:documentation
   "A path segment or project path handed to the encoder is empty.")
  (:report (lambda (condition stream)
             (format stream "cannot encode an empty ~a" (empty-path-error-subject condition)))))

(define-condition header-less-log-error (jsonl-error)
  ()
  (:default-initargs :code :header-less :message "empty or header-less session log")
  (:documentation
   "A session artifact is missing its one newline-terminated header record."))

(define-condition session-log-corruption-error (jsonl-error)
  ((cause :initarg :cause :initform nil :reader session-log-corruption-error-cause))
  (:default-initargs :code :corrupt-log)
  (:documentation
   "The header record of a session artifact cannot be interpreted.

The built sentence is carried in the base's MESSAGE slot, because the original
interpolates a different one at each throw site.  CAUSE is the parser or restore
condition that produced the sentence, kept typed so a caller can walk to the
real reason instead of matching the rendered text."))

(define-condition scanner-finished-error (jsonl-error)
  ()
  (:default-initargs :code :scanner-finished
                     :message "cannot write to a finished session log scanner")
  (:documentation "A caller wrote to a session log scanner after FINISH."))

(define-condition committed-event-error (jsonl-error)
  ((cause :initarg :cause :initform nil :reader committed-event-error-cause))
  (:default-initargs :code :committed-event)
  (:documentation
   "One committed event row of a session artifact is unparsable or invalid.

The message names the row's line number and, for an invalid row, the decoder's
own detail; it is carried in the base's MESSAGE slot.  CAUSE is the JSON or
restore condition behind that sentence, so the scan's recorded issue stays a
typed object rather than a lossy string."))

;;; ---------------------------------------------------------------------------
;;; storage.ts
;;; ---------------------------------------------------------------------------

(define-condition session-log-shrunk-error (jsonl-error)
  ((session-id :initarg :session-id :reader session-log-shrunk-error-session-id)
   (observed :initarg :observed :reader session-log-shrunk-error-observed)
   (stored :initarg :stored :reader session-log-shrunk-error-stored))
  (:default-initargs :code :log-shrunk)
  (:documentation
   "A stored log shrank below a prefix a handle had already observed.

OBSERVED is that prefix length and STORED the shorter one the artifact now
carries, so the refusal can say which side is behind.")
  (:report (lambda (condition stream)
             (format stream "session \"~a\": stored log shrank below a previously observed prefix (~a < ~a)"
                     (session-log-shrunk-error-session-id condition)
                     (session-log-shrunk-error-stored condition)
                     (session-log-shrunk-error-observed condition)))))

(define-condition jsonl-unimplemented-operation-error (jsonl-error)
  ((object-class :initarg :object-class
                 :reader jsonl-unimplemented-operation-error-object-class)
   (operation :initarg :operation :reader jsonl-unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "A storage protocol generic was called on an object that implements nothing for it.

Phase B's backend states the primitives it implements by overriding them and
inherits this refusal for the rest.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (jsonl-unimplemented-operation-error-object-class condition)
                     (jsonl-unimplemented-operation-error-operation condition)))))

(define-condition jsonl-aggregate-error (jsonl-error)
  ((errors :initarg :errors :reader jsonl-aggregate-error-errors))
  (:default-initargs :code :aggregate)
  (:documentation
   "Several failures happened at one barrier and must all be reported.

ERRORS is the list, in the order they happened.  The original's class name,
`AggregateError', is preserved in this reader's name rather than the class's,
which follows this module's `-error' suffix convention.")
  (:report (lambda (condition stream)
             (format stream "~a" (jsonl-error-message condition)))))

;;; ---------------------------------------------------------------------------
;;; zstd.ts and its frame decoders
;;; ---------------------------------------------------------------------------

(define-condition zstd-unsupported-error (jsonl-error)
  ((value :initarg :value :reader zstd-unsupported-error-value)
   (reason :initarg :reason :initform nil :reader zstd-unsupported-error-reason))
  (:default-initargs :code :zstd-unsupported)
  (:documentation
   "A configured JSONL compression this build cannot run here.

The Zstandard path is ported — `zstd.ts' is implemented over an in-process libzstd
binding — so `:zstd' is refused only when the host's shared library could not be
loaded, or when the configured token is not a physical encoding at all.  REASON is
the recorded load failure when there was one; the report names `:none', which every
build can use.")
  (:report (lambda (condition stream)
             (let ((reason (zstd-unsupported-error-reason condition)))
               (if reason
                   (format stream "session-persistence-jsonl: configured compression ~s is not usable on this host: libzstd could not be loaded (~a); install libzstd or state compression :none"
                           (zstd-unsupported-error-value condition) reason)
                   (format stream "session-persistence-jsonl: configured compression ~s is not a physical encoding this build implements; state compression :zstd or :none"
                           (zstd-unsupported-error-value condition)))))))

(define-condition zstd-frame-scan-error (jsonl-error)
  ((reason :initarg :reason :reader zstd-frame-scan-error-reason)
   (offset :initarg :offset :reader zstd-frame-scan-error-offset))
  (:default-initargs :code :zstd-frame-scan)
  (:documentation
   "The structural scan met an invalid complete Zstandard structure.

REASON is `:magic', `:reserved-header-bit', or `:reserved-block-type' and OFFSET the
byte the original names.  EOF inside the final frame is not this condition — that
answers a scan's TORN-START instead, because an interrupted append is repairable
where a malformed structure is not.")
  (:report (lambda (condition stream)
             (format stream "corrupt Zstandard session log: ~a at byte ~d"
                     (ecase (zstd-frame-scan-error-reason condition)
                       (:magic "invalid frame magic")
                       (:reserved-header-bit "reserved frame-header bit")
                       (:reserved-block-type "reserved block type"))
                     (zstd-frame-scan-error-offset condition)))))

(define-condition zstd-empty-log-error (jsonl-error)
  ()
  (:default-initargs :code :zstd-empty-log
                     :message "empty or header-less Zstandard session log")
  (:documentation
   "A Zstandard session artifact carries no structurally complete frame."))

(define-condition zstd-header-frame-error (jsonl-error)
  ()
  (:default-initargs :code :zstd-header-frame
                     :message "corrupt Zstandard session log: first frame is not exactly one header line")
  (:documentation
   "The first, independently decodable frame does not hold exactly one header line.

The header frame is separate so a header-only reader costs one frame; a container
whose first frame carries anything else cannot be read as a session log."))

(define-condition zstd-torn-record-error (jsonl-error)
  ()
  (:default-initargs :code :zstd-torn-record
                     :message "corrupt Zstandard session log: complete frame contains a torn JSONL record")
  (:documentation
   "A structurally complete frame ends inside a JSONL record.

Every frame boundary is an append boundary here, so a complete frame's plaintext
must end on a record boundary."))

(define-condition zstd-frame-decode-error (jsonl-error)
  ((offset :initarg :offset :reader zstd-frame-decode-error-offset)
   (cause :initarg :cause :initform nil :reader zstd-frame-decode-error-cause))
  (:default-initargs :code :zstd-frame-decode)
  (:documentation
   "One structurally complete frame failed to decode, checksum included.

OFFSET is the frame's start byte in the source and CAUSE the decoder's own reason,
which the original carries as the thrown Error's `cause'.  This build has no cause
chain, so the report appends the reason to the sentence the original builds.")
  (:report (lambda (condition stream)
             (let ((cause (zstd-frame-decode-error-cause condition)))
               (if cause
                   (format stream "frame at byte ~d failed validation: ~a"
                           (zstd-frame-decode-error-offset condition) cause)
                   (format stream "frame at byte ~d failed validation"
                           (zstd-frame-decode-error-offset condition)))))))

(define-condition zstd-decoder-error (jsonl-error)
  ((reason :initarg :reason :reader zstd-decoder-error-reason))
  (:default-initargs :code :zstd-decoder)
  (:documentation
   "A frame decoder was used outside its lifecycle, or its answer would exceed what
this implementation can allocate.

REASON is `:already-started', `:closed', `:trailing-input', or `:output-too-large'.")
  (:report (lambda (condition stream)
             (ecase (zstd-decoder-error-reason condition)
               (:already-started
                (format stream "Zstandard frame decoder was already started"))
               (:closed
                (format stream "cannot start a closed Zstandard frame decoder"))
               (:trailing-input
                (format stream "Zstandard frame decoder left trailing input"))
               (:output-too-large
                (format stream "Zstandard frame output exceeds the largest array this implementation can allocate"))))))

(define-condition zstd-runtime-error (jsonl-error)
  ()
  (:default-initargs :code :zstd-runtime)
  (:documentation
   "libzstd refused an operation, or a frame ended before its own end.

The message is the reason the codec gave — libzstd's own name, or the port's
`incomplete Zstandard frame' — which is the only detail the original's decoder
surfaces before its caller re-wraps the failure."))

(define-condition zstd-torn-prefix-degraded (condition)
  ((code :initform :zstd-torn-prefix :reader zstd-torn-prefix-degraded-code)
   (offset :initarg :offset :reader zstd-torn-prefix-degraded-offset)
   (cause :initarg :cause :initform nil :reader zstd-torn-prefix-degraded-cause))
  (:documentation
   "A torn final Zstandard frame's flushed prefix could not be recovered.

This is a recoverable NOTIFICATION, not an error: a plain CONDITION, signalled
before the read path degrades to an empty recovered tail.  It is deliberately
outside JSONL-ERROR so SIGNALing it cannot be mistaken for a failure.  The
degradation is explicit in two places — a handler-bind sees this condition, and
the returned log/read plist carries it under `:torn-recovery' — so an empty
`:recovered-tail' is never an unexplained empty answer.  OFFSET is the torn
frame's start byte and CAUSE the decoder's own condition.")
  (:report (lambda (condition stream)
             (format stream "torn Zstandard frame at byte ~d could not be recovered; continuing without its flushed prefix~@[: ~a~]"
                     (zstd-torn-prefix-degraded-offset condition)
                     (zstd-torn-prefix-degraded-cause condition)))))

;;; ---------------------------------------------------------------------------
;;; generation.ts
;;; ---------------------------------------------------------------------------

(define-condition jsonl-generation-error (jsonl-error)
  ()
  (:default-initargs :code :generation)
  (:documentation
   "A whole generation could not be read, migrated, written, or published.

The built sentence is carried in the base's MESSAGE slot, because the original
interpolates a different one at each throw site."))

(define-condition jsonl-generation-source-changed-error (jsonl-generation-error)
  ((path :initarg :path :reader jsonl-generation-source-changed-error-path))
  (:default-initargs :code :generation-source-changed)
  (:documentation
   "A historical source changed after its single decode and migration pass.

PATH is the historical generation whose revision changed, so a caller retries
against the new bytes rather than publishing a successor for the old ones.")
  (:report (lambda (condition stream)
             (format stream "historical session generation changed during migration: \"~a\""
                     (jsonl-generation-source-changed-error-path condition)))))

(define-condition jsonl-generation-unsupported-migration-error (jsonl-generation-error)
  ((from-version :initarg :from-version
                 :reader jsonl-generation-unsupported-migration-error-from-version)
   (reason :initarg :reason
           :reader jsonl-generation-unsupported-migration-error-reason))
  (:default-initargs :code :generation-unsupported-migration)
  (:documentation
   "A historical artifact is intact, but the format edge refuses its contents.

FROM-VERSION is the unchanged source generation version and REASON the
format-edge refusal, whose message is this condition's.")
  (:report (lambda (condition stream)
             (format stream "~a"
                     (let ((reason (jsonl-generation-unsupported-migration-error-reason condition)))
                       (handler-case (princ-to-string reason)
                         (error () "unsupported migration")))))))

(define-condition jsonl-generation-target-conflict-error (jsonl-generation-error)
  ((path :initarg :path :reader jsonl-generation-target-conflict-error-path)
   (reason :initarg :reason :reader jsonl-generation-target-conflict-error-reason))
  (:default-initargs :code :generation-target-conflict)
  (:documentation
   "A current-generation filename already names different or invalid bytes.

PATH is the immutable target that prevented exclusive publication and REASON why
the existing target cannot be accepted.")
  (:report (lambda (condition stream)
             (format stream "current session generation already exists at \"~a\": ~a"
                     (jsonl-generation-target-conflict-error-path condition)
                     (let ((reason (jsonl-generation-target-conflict-error-reason condition)))
                       (handler-case (princ-to-string reason)
                         (error () "unacceptable target")))))))

;;; ---------------------------------------------------------------------------
;;; index.ts
;;; ---------------------------------------------------------------------------

(define-condition jsonl-backend-error (jsonl-error)
  ()
  (:default-initargs :code :backend)
  (:documentation
   "A backend-level refusal: a legacy or mixed-encoding root, a duplicate id, or a
header that does not identify the artifact it was read from.

The built sentence is carried in the base's MESSAGE slot."))

;;; ---------------------------------------------------------------------------
;;; The filesystem errno
;;; ---------------------------------------------------------------------------

(define-condition jsonl-filesystem-error (jsonl-error)
  ((errno :initarg :errno :reader jsonl-filesystem-error-errno)
   (path :initarg :path :initform nil :reader jsonl-filesystem-error-path))
  (:default-initargs :code :filesystem)
  (:documentation
   "A filesystem call failed with an errno this port reports by name.

ERRNO is the integer `SB-POSIX:SYSCALL-ERRNO' answered and PATH the artifact the
call named; the base's MESSAGE slot holds the errno's symbolic name in upper
case, which is what a caller matching the original's `code' strings reads.  The
name is rendered at signal time from the table above.")
  (:report (lambda (condition stream)
             (format stream "~a~@[: ~a~]"
                     (jsonl-error-message condition)
                     (jsonl-filesystem-error-path condition)))))

;;; ---------------------------------------------------------------------------
;;; The append boundary (P4)
;;; ---------------------------------------------------------------------------
;;; The durable append path used to pass a raw `SB-POSIX:SYSCALL-ERROR' (or a
;;; storage implementation's own error) straight to the caller: no class, no
;;; code, and no recovery option.  These three classes are the protocol the
;;; handle's append path now speaks; RETRY-APPEND and ABORT-APPEND are the
;;; restarts offered from the same dynamic extent (see STORAGE.LISP).

(define-condition jsonl-append-failed-error (jsonl-error)
  ((operation :initarg :operation :initform "append"
              :reader jsonl-append-failed-error-operation)
   (path :initarg :path :initform nil :reader jsonl-append-failed-error-path)
   (session-id :initarg :session-id :initform nil
               :reader jsonl-append-failed-error-session-id)
   (errno :initarg :errno :initform nil :reader jsonl-append-failed-error-errno)
   (cause :initarg :cause :initform nil :reader jsonl-append-failed-error-cause))
  (:default-initargs :code :append-failed)
  (:documentation
   "One durable append failed before its bytes became part of the log.

OPERATION is `append' or `materialize', PATH the artifact when the failing layer
knew it, SESSION-ID the session being written, ERRNO the `SB-POSIX' errno when the
failure came from the platform, and CAUSE the original condition.  The append
boundary classifies a failure into this class, so a caller never has to match a
provider's or a storage implementation's wording.  RETRY-APPEND and ABORT-APPEND
are offered from inside the same `RESTART-CASE'.")
  (:report (lambda (condition stream)
             (let ((session (jsonl-append-failed-error-session-id condition))
                   (path (jsonl-append-failed-error-path condition))
                   (errno (jsonl-append-failed-error-errno condition))
                   (cause (jsonl-append-failed-error-cause condition)))
               (format stream "~a failed~@[ for session ~s~]~@[ at ~a~]~@[ (~a)~]~@[: ~a~]"
                       (jsonl-append-failed-error-operation condition)
                       session
                       path
                       (and errno (%errno-name errno))
                       cause)))))

(define-condition jsonl-disk-full-error (jsonl-append-failed-error)
  ()
  (:default-initargs :code :disk-full)
  (:documentation
   "A durable append failed because the filesystem has no space left.

The classified subclass of JSONL-APPEND-FAILED-ERROR for `ENOSPC' and `EDQUOT'.
It is separate because the recovery is different: the bytes are intact and the
same batch can succeed once space is reclaimed, which is exactly what
RETRY-APPEND is for.  A caller that only wants to report the failure can handle
the base class instead."))

(define-condition jsonl-append-aborted-error (jsonl-error)
  ((cause :initarg :cause :reader jsonl-append-aborted-error-cause))
  (:default-initargs :code :append-aborted)
  (:documentation
   "A handler invoked ABORT-APPEND and declined to retry the failed append.

Deliberately not a JSONL-APPEND-FAILED-ERROR: the abort is a distinct terminal
outcome, so a handler that matched the failure class cannot accidentally catch
its own abort and re-enter the restart.  CAUSE is the classified append failure
the handler declined to recover from, which is what a diagnostic renders.")
  (:report (lambda (condition stream)
             (format stream "append aborted: ~a"
                     (jsonl-append-aborted-error-cause condition)))))

