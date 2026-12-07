;;;; types.lisp --- the filesystem vocabulary and the typed error
;;;;
;;;; Port of @deepseek-ai/dsh-fs (src/types.ts).
;;;;
;;;; The opaque target and version identities, the metadata STAT returns, the
;;;; write-intent and outcome shapes, the literal-edit request and outcome, and
;;;; the typed error taxonomy.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   A plist per interface, with one reader per member
;;;;
;;;;     A TypeScript interface has no runtime presence, so each one is a plist
;;;;     here and the readers below are what a consumer uses in place of the
;;;;     original's property reads.  The shapes are:
;;;;
;;;;       FsTarget         (:target-key KEY :display-path PATH)
;;;;       FsInfo           (:version V :type TYPE :size N?)
;;;;       FsPathInfo       (:version V :type TYPE :size N?)
;;;;       FsDirEntry       (:name NAME :type TYPE :target TARGET :version V? :size N?)
;;;;       FsObservation    (:kind :present :version V) | (:kind :absent)
;;;;       FsWriteIntent    (:kind :create-if-absent) | (:kind :replace-if-version :version V)
;;;;       FsWriteOutcome   (:operation :create|:update :version V :before TEXT? :after TEXT)
;;;;       FsEditRequest    (:old-string TEXT :new-string TEXT :replace-all BOOLEAN)
;;;;       FsEditOutcome    (:version V :before TEXT :after TEXT)
;;;;
;;;;     A member the original marks optional appears only when the backend has a
;;;;     value for it, which is how a stated `size` of zero stays distinct from an
;;;;     absent one; a reader answers NIL for both, so a consumer that must tell
;;;;     them apart asks with MEMBER.  The discriminant keys are the original's
;;;;     own field names: :KIND for the two unions, :TYPE for the three metadata
;;;;     types, :OPERATION for a write outcome.
;;;;
;;;;   The branded ids are dropped
;;;;     `FsTargetKey` and `FsVersion` are branded strings, and the original's own
;;;;     constructors state that "no validation is performed" — the brand exists
;;;;     only to stop a consumer from mistaking one for the other at compile time.
;;;;     Common Lisp has no compile-time nominal type, so a brand would be an
;;;;     IDENTITY call that documents nothing a docstring cannot; the port drops
;;;;     the two constructors and both identities are plain strings.
;;;;
;;;;   The union tags are keywords
;;;;     Every closed union tag in this port is a keyword, so `'present'` is
;;;;     :PRESENT, `'createIfAbsent'` is :CREATE-IF-ABSENT, `'file'` is :FILE,
;;;;     and `'create'` is :CREATE.
;;;;
;;;;   FSERROR is a condition, and its code set is checked
;;;;     `FsError extends HarnessError` becomes a CONDITION extending the harness
;;;;     error base, which already carries :CODE, :CAUSE, and :MESSAGE.  The
;;;;     original's `FsErrorCode` union is a compile-time constraint with no
;;;;     runtime check; here MAKE-FS-ERROR enforces the same closed set, because a
;;;;     code outside it is a programming error a caller would otherwise route on
;;;;     and never match.  The constructor is a function for the reason LLM-ERROR
;;;;     documents: SBCL's MAKE-CONDITION allocates a condition without running
;;;;     INITIALIZE-INSTANCE, so a validating method would never run.

(in-package #:eikonal.harness.native.fs)

;;; ---------------------------------------------------------------------------
;;; A resolved target
;;; ---------------------------------------------------------------------------

(defun fs-target-target-key (target)
  "The opaque key TARGET carries for stale guards and target lookup.

The local backend answers a realpath-like string and a remote backend might
answer a workspace URI or a file id.  A consumer MUST NOT parse it or assume it
is a local absolute path."
  (getf target :target-key))

(defun fs-target-display-path (target)
  "The path TARGET carries for model- and UI-facing output.

May be a local absolute path, a workspace-relative path, or a remote URI,
depending on the backend."
  (getf target :display-path))

;;; ---------------------------------------------------------------------------
;;; Metadata
;;; ---------------------------------------------------------------------------

(defun fs-info-version (info)
  "The opaque freshness token INFO reports right now."
  (getf info :version))

(defun fs-info-type (info)
  "Whether INFO describes a regular file, a directory, or something else.

One of :FILE, :DIRECTORY, or :OTHER, which is what lets a consumer reject a
directory or a special file before reading it."
  (getf info :type))

(defun fs-info-size (info)
  "The byte size INFO reports for a regular file, or NIL when it reports none."
  (getf info :size))

(defun fs-path-info-version (info)
  "The opaque freshness token of the path entry INFO describes."
  (getf info :version))

(defun fs-path-info-type (info)
  "Whether INFO describes a regular file, a directory, a symlink, or something else.

One of :FILE, :DIRECTORY, :SYMLINK, or :OTHER.  Unlike FS-INFO-TYPE this
path-level probe can answer :SYMLINK, which is what lets a consumer with
trust-boundary rules reject a repository-owned link before resolving a target."
  (getf info :type))

(defun fs-path-info-size (info)
  "The byte size of the path entry INFO describes, or NIL when it reports none."
  (getf info :size))

(defun fs-dir-entry-name (entry)
  "The basename of ENTRY inside the directory it was listed from."
  (getf entry :name))

(defun fs-dir-entry-type (entry)
  "Whether ENTRY is a regular file, a directory, or something else."
  (getf entry :type))

(defun fs-dir-entry-target (entry)
  "The resolved child target ENTRY carries for follow-up operations."
  (getf entry :target))

(defun fs-dir-entry-version (entry)
  "The opaque freshness token ENTRY reports, or NIL when it reports none."
  (getf entry :version))

(defun fs-dir-entry-size (entry)
  "The byte size ENTRY reports for a regular file, or NIL when it reports none."
  (getf entry :size))

;;; ---------------------------------------------------------------------------
;;; Observations and intents
;;; ---------------------------------------------------------------------------

(defun fs-observation-kind (observation)
  "Whether OBSERVATION reports the target present or confirmed absent.

One of :PRESENT or :ABSENT.  A present observation carries the version a guarded
replacement uses; an absent one authorizes only a guarded create."
  (getf observation :kind))

(defun fs-observation-version (observation)
  "The version a :PRESENT OBSERVATION carries, or NIL for an absent one."
  (getf observation :version))

(defun fs-write-intent-kind (intent)
  "Which guard INTENT states.

:CREATE-IF-ABSENT rejects an existing target with FS_NOT_OBSERVED;
:REPLACE-IF-VERSION rejects absence or a mismatch with FS_STALE_VERSION.
Omitting the intent from a write means an unconditional create-or-overwrite, not
a third union arm."
  (getf intent :kind))

(defun fs-write-intent-version (intent)
  "The version a :REPLACE-IF-VERSION INTENT guards against, or NIL otherwise."
  (getf intent :version))

(defun fs-write-outcome-operation (outcome)
  "Whether OUTCOME created a new file or replaced an existing one.

One of :CREATE or :UPDATE."
  (getf outcome :operation))

(defun fs-write-outcome-version (outcome)
  "The opaque version OUTCOME reports for the file after the write."
  (getf outcome :version))

(defun fs-write-outcome-before (outcome)
  "The file's content before the write, or NIL when there was no diff basis.

NIL means the file did not exist (a create) or the backend declined a contextual
basis — a binary or non-UTF-8 prior file, or either overwrite side reaching its
exclusive byte limit.  When it is present it is LF-normalized storage text, never
a diff: a consumer computes the result-time contextual diff from BEFORE and
AFTER, and falls back to a whole-file diff when it is NIL."
  (getf outcome :before))

(defun fs-write-outcome-after (outcome)
  "The file's content after the write, LF-normalized to share BEFORE's diff basis."
  (getf outcome :after))

;;; ---------------------------------------------------------------------------
;;; Literal edits
;;; ---------------------------------------------------------------------------

(defun fs-edit-request-old-string (edit)
  "The literal non-empty text EDIT replaces, matched exactly after normalization."
  (getf edit :old-string))

(defun fs-edit-request-new-string (edit)
  "The literal replacement text EDIT carries; an empty string deletes the match."
  (getf edit :new-string))

(defun fs-edit-request-replace-all (edit)
  "Whether EDIT replaces every match instead of requiring exactly one."
  (getf edit :replace-all))

(defun fs-edit-outcome-version (outcome)
  "The opaque version OUTCOME reports for the file after the edit."
  (getf outcome :version))

(defun fs-edit-outcome-before (outcome)
  "The file's content before the edit, LF-normalized storage text rather than a diff."
  (getf outcome :before))

(defun fs-edit-outcome-after (outcome)
  "The file's content after the edit, LF-normalized to share BEFORE's basis."
  (getf outcome :after))

;;; ---------------------------------------------------------------------------
;;; The typed error
;;; ---------------------------------------------------------------------------
;;; FS-ERROR and its thirteen code constants live here, in the package every
;;; backend and consumer imports.  The legacy EIKONAL.HARNESS.FS.FS that used to
;;; own them is gone, so there is one condition class and one spelling of each
;;; code.  The order of +FS-ERROR-CODES+ is TYPES.LISP's original order.

(define-condition fs-error (eikonal.harness.native.llm:harness.error) ()
  (:documentation
   "Typed filesystem failure, carrying a stable machine-routable code.

The code is one of the thirteen this package exports, and it is what a retry,
permission, or UI layer branches on; never parse the message.  The condition
extends HARNESS.ERROR, so HARNESS.ERROR.CODE, HARNESS.ERROR.MESSAGE, and
HARNESS.ERROR.CAUSE read it, and EIKONAL.HARNESS.LLM.LLM:ERROR-CHAIN renders its cause chain.

Build one with MAKE-FS-ERROR, which enforces the closed code set."))

(alexandria:define-constant +fs-not-found-code+ "FS_NOT_FOUND"
  :test #'equalp
  :documentation "The target, or a parent path segment of it, does not exist.")

(alexandria:define-constant +fs-not-directory-code+ "FS_NOT_DIRECTORY"
  :test #'equalp
  :documentation "A listing was requested of a target that is not a directory.")

(alexandria:define-constant +fs-not-text-code+ "FS_NOT_TEXT"
  :test #'equalp
  :documentation "The content is not UTF-8 text: invalid encoding, or a NUL byte in the sample.")

(alexandria:define-constant +fs-not-regular-file-code+ "FS_NOT_REGULAR_FILE"
  :test #'equalp
  :documentation "A file operation was requested of something that is not a regular file.")

(alexandria:define-constant +fs-too-large-code+ "FS_TOO_LARGE"
  :test #'equalp
  :documentation "The content exceeds the byte cap the caller stated.")

(alexandria:define-constant +fs-permission-denied-code+ "FS_PERMISSION_DENIED"
  :test #'equalp
  :documentation "The kernel refused the operation for want of permission.")

(alexandria:define-constant +fs-sandbox-denied-code+ "FS_SANDBOX_DENIED"
  :test #'equalp
  :documentation "A confinement policy refused the operation.

No backend in this batch raises it; a sandboxing backend would, and the code is
part of the shared vocabulary so both raise the same one.")

(alexandria:define-constant +fs-io-error-code+ "FS_IO_ERROR"
  :test #'equalp
  :documentation "The operation failed for a reason outside the codes above.")

(alexandria:define-constant +fs-stale-version-code+ "FS_STALE_VERSION"
  :test #'equalp
  :documentation "The file moved, or vanished, since the version the caller observed.

Also the code a guarded or unconditional edit reports for a missing target, so
an edit built on an old read never reports a literal-match failure against
content the reader never saw.")

(alexandria:define-constant +fs-not-observed-code+ "FS_NOT_OBSERVED"
  :test #'equalp
  :documentation "A guarded create would clobber a file the caller never read.

The observation policy decides this; a bare provider only reaches it through a
:CREATE-IF-ABSENT intent against an existing target.")

(alexandria:define-constant +fs-ambiguous-edit-code+ "FS_AMBIGUOUS_EDIT"
  :test #'equalp
  :documentation "The edit's old text matched more than once without replace-all.")

(alexandria:define-constant +fs-edit-not-found-code+ "FS_EDIT_NOT_FOUND"
  :test #'equalp
  :documentation "The edit's old text is empty or matched nothing.")

(alexandria:define-constant +fs-aborted-code+ "FS_ABORTED"
  :test #'equalp
  :documentation "The caller's cancellation signal was already aborted, or fired mid-operation.")

(defparameter +fs-error-codes+
  (list +fs-not-found-code+ +fs-not-directory-code+ +fs-not-text-code+
        +fs-not-regular-file-code+ +fs-too-large-code+ +fs-permission-denied-code+
        +fs-sandbox-denied-code+ +fs-io-error-code+ +fs-stale-version-code+
        +fs-not-observed-code+ +fs-ambiguous-edit-code+ +fs-edit-not-found-code+
        +fs-aborted-code+)
  "Every code an FS-ERROR may carry, in the order TYPES.LISP lists them.")

(defun make-fs-error (message code &key cause)
  "Build one FS-ERROR from MESSAGE, CODE, and an optional CAUSE.

MESSAGE is a non-empty human-readable summary, CODE one of the thirteen codes
+FS-ERROR-CODES+ holds, and CAUSE the condition or value this one was raised
over.  A malformed argument signals a refusal from the FS-VOCABULARY family rather
than an FS-ERROR, which is what makes it a programming error instead of a failure
a caller might route on; the original enforces the same set at compile time only."
  (unless (and (stringp message) (plusp (length message)))
    (error 'fs-error-message-not-non-empty-string-error))
  (unless (and (stringp code) (member code +fs-error-codes+ :test #'string=))
    (error 'fs-error-code-outside-vocabulary-error
           :count (length +fs-error-codes+)))
  (make-condition 'fs-error :message message :code code :cause cause))

;;; ---------------------------------------------------------------------------
;;; The observation actor seam
;;; ---------------------------------------------------------------------------
;;; The observed-state policy needs one thing from the agent layer: which owner a
;;; tool call acts for.  The narrowing lives in the vocabulary package rather than
;;; in the policy plugin, so a native policy and the ported tool layer can share
;;; one definition while the plugin container is replaced.

(defgeneric fs-observation-owner (actor)
  (:documentation
   "The observed-state owner ACTOR names, or NIL when none can be derived.

The owner is normally the active agent session, held as an opaque identity: the
policy never reads its fields.  The default method reads the port's structural
view of a tool execution, a plist `(:agent (:session OWNER))'; an actor of another
shape is a tool layer that writes a method.")
  (:method ((actor t))
    (declare (ignore actor))
    nil)
  (:method ((actor list))
    (let ((agent (getf actor :agent)))
      (and (consp agent) (getf agent :session)))))
