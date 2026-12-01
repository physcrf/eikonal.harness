;;;; index.lisp --- the file-backed credentials provider
;;;;
;;;; Port of `packages/credentials/credentials-local/src/index.ts`, the half that
;;;; needs the host and the filesystem, now mounted as a native service.
;;;;
;;;; One document under the user's harness home is the provider-managed writable
;;;; source, layered against the launching environment by how much each layer is
;;;; trusted:
;;;;
;;;;   inherited process environment      (read-only, wins)
;;;;   > <harness home>/.credentials.json (provider-managed, writable)
;;;;   > <invocation cwd>/.env            (read-only fallback)
;;;;   > <harness home>/.env              (read-only fallback)
;;;;
;;;; The inherited environment wins because `DEEPSEEK_API_KEY=… dsh', a CI
;;;; secret, or a container `-e' is this run's explicit intent; it cannot be
;;;; edited from inside, so it must be visibly read-only rather than silently
;;;; shadow writes.  Everything below it loses to the managed store, so a key a
;;;; configuration surface writes takes effect immediately even when an older key
;;;; sits in the user's `.env'.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice credentials-local-provider (credentials)' becomes
;;;;     CREDENTIALS-LOCAL-SERVICE, a plain EIKONAL.HARNESS.NATIVE.SERVICE service.
;;;;     The registration context, the launch environment, and the row's
;;;;     configuration are constructor arguments, so no body resolves a service
;;;;     through `cordis:context-get'; ACTIVATE resolves the configuration and
;;;;     reads the document, and DEACTIVATE marks the provider closed in place of
;;;;     the constructor's teardown effect.  The class does not inherit the seam's
;;;;     `credentials' class, so the protocol methods below specialize the seam's
;;;;     generic functions on it directly; the seam's own notification functions
;;;;     reach the registration context through the SERVICE-CTX specialization at
;;;;     the end of this file, which is the one bridge the seam still needs.
;;;;
;;;;   There is no watcher
;;;;     The original watches the document with `chokidar' and hot-publishes an
;;;;     external edit through the seam, with a write-settle window and a
;;;;     `ready'-time reconcile closing the gap between its own load and the
;;;;     watcher becoming active.  This port has no file watcher anywhere — the
;;;;     same boundary EIKONAL.HARNESS.UTIL.HOME-PATHS records — so `watch' and `debounceMs'
;;;;     are not configuration keys here and an external edit is folded in when
;;;;     the next write reconciles from disk.  The reconcile itself is kept,
;;;;     because it is also what keeps a write from resurrecting a document it
;;;;     has not read.
;;;;
;;;;   There is no YAML
;;;;     The original reads and writes YAML with `yaml''s comment-preserving
;;;;     Document; this port has no YAML library, so the document is JSON and the
;;;;     default name is `.credentials.json'.  One check is added that the
;;;;     original had no need of: a path whose extension is not `.json' is
;;;;     refused, because the path a user carries over from upstream ends in
;;;;     `.yaml' and reading it as JSON would report a parse failure naming a
;;;;     character, when the truth is that this port reads a different format.
;;;;     See DOCUMENT.LISP for what a patch preserves and what it cannot.
;;;;
;;;;   There is no operation chain
;;;;     The original queues every write and watcher reload on one exclusive
;;;;     chain so a render cannot see text a concurrent reload is replacing, and
;;;;     drains that chain on teardown so a queued write fails rather than
;;;;     landing after disposal.  A synchronous write has already finished before
;;;;     the next call begins, the writer lock still excludes other processes, and
;;;;     nothing can be in flight while disposal runs, so there is nothing left
;;;;     for the chain to order.  Disposal still closes the provider — a write
;;;;     through a captured handle fails — but it cannot fail a queued operation
;;;;     that does not exist.  What the chain also bought the original is that a
;;;;     listener's own write landed behind the operation announcing it.  Here
;;;;     every announcement is fanned out only after the writer lock is released,
;;;;     so a listener may write without trying to re-enter a lock its notifier
;;;;     still holds — which would otherwise wait out the 30 second lock bound and
;;;;     then have its refusal contained, silently losing the listener's write.
;;;;
;;;;   A missing file is decided by the filesystem, not by an errno
;;;;     The original tests `error.code === 'ENOENT''.  Here the read is retried
;;;;     as absent only when the file is not there, so a permission refusal or a
;;;;     directory in the document's place still surfaces as the failure it is.
;;;;     The permission check itself reads `sb-posix''s own errno, so a parent
;;;;     component that is a file reports ENOTDIR rather than concluding "no
;;;;     credentials yet".

(in-package #:eikonal.harness.native.credentials-local)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :path (schemastery:schema-string)
         :dsh-home (schemastery:schema-string)))
  "The plugin's configuration shape.

`:WATCH' and `:DEBOUNCE-MS' are absent on purpose: this port has no file watcher,
so a key that only configured one would be a key nothing reads.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for the service's CONFIGURATION slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-spec (config)
  "Resolve the document path from row CONFIG and return it as an absolute string.

An explicit `:path' wins; otherwise the document lives at
`<harness home>/.credentials.json', the home coming from `:dsh-home' or from
`$DSH_HOME' and `~/.dsh' in turn.  The original's ResolvedSpec also carries the
watcher's switch and settle window; this port has no watcher, so the spec is the
filename and the extension is only judged."
  (let* ((path (or (getf config :path)
                   (join-path (resolve-dsh-home (getf config :dsh-home))
                              +credentials-document-name+)))
         (filename (normalize-path path))
         (extension (pathname-type filename)))
    (unless (and extension (string-equal extension "json"))
      (error 'extension-unsupported-error
             :extension (if extension (format nil ".~a" extension) "")))
    filename))

;;; ---------------------------------------------------------------------------
;;; Reading and writing the file
;;; ---------------------------------------------------------------------------

(defun %path-exists-p (path)
  "Whether PATH names anything at all, a directory included.

UIOP's FILE-EXISTS-P deliberately answers NIL for a directory, and a directory
where the document should be is exactly the failure this probe has to tell apart
from absence."
  (not (null (uiop:probe-file* path))))

(defun %read-document-text (filename)
  "Return (VALUES TEXT PRESENT-P) for FILENAME.

An absent file is not a failure: PRESENT-P is NIL and TEXT is NIL.  Anything else
the filesystem reports — a directory where the document should be, a permission
refusal — is re-signalled, because a caller's policy for absence and its policy
for failure are different ones."
  (handler-case
      (values (uiop:read-file-string filename :external-format :utf-8) t)
    (error (condition)
      (if (%path-exists-p filename)
          (error condition)
          (values nil nil)))))

(defun %document-mode (filename)
  "Return (VALUES MODE PRESENT-P) for FILENAME's permission bits.

Only ENOENT answers PRESENT-P NIL.  A path whose existing parent component is a
file reports ENOTDIR, which the kernel raises before any \"does it exist\" answer
could be given, so a misconfigured path surfaces rather than reading as an empty
store."
  (handler-case
      (values (sb-posix:stat-mode (sb-posix:stat filename)) t)
    (sb-posix:syscall-error (condition)
      (if (= (sb-posix:syscall-errno condition) sb-posix:enoent)
          (values nil nil)
          (error condition)))))

(defun %assert-owner-only (filename)
  "Reject FILENAME when OS users other than its owner can read it.

The provider creates and replaces the document at 0600, but a hand-written or
externally generated one carries whatever umask produced it, and silently serving
secrets out of a world-readable file would make the mode the provider promises
meaningless.  Absence is not a refusal.  POSIX only: Windows has no mode to
inspect, and this port does not target Windows."
  (multiple-value-bind (mode present) (%document-mode filename)
    (when present
      (let ((offending (logand mode #o077)))
        (unless (zerop offending)
          (error 'document-mode-error :file filename :mode (logand mode #o777))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +credentials-service-name+
    'eikonal.harness.credentials.credentials:credentials
  :test #'eq
  :documentation "The key a consumer resolves the credentials seam by.

The adapter's `:provide' alist maps this service's keyword name onto this symbol;
the seam package exports it, so a consumer keeps importing the symbol it always
imported.  The constant names the one symbol both sides must share.")

(defun %resolve-configuration (configuration)
  "Validate CONFIGURATION and answer the resolved plist ACTIVATE installs.

The legacy plugin's `:config' validator ran before construction; here the schema
runs at activation, before a document path is resolved, so a row outside the
shape is refused rather than given a document path the caller never named."
  (multiple-value-bind (resolved issues) (validate-config configuration)
    (when issues
      (error 'cordis:validation-error :issues issues))
    resolved))

(define-service credentials-local-service
    (:documentation
     "File-backed credentials provider, provided to the surrounding tree as
`credentials`.

CONTEXT is the registration context the seam's committed-change notification
fans out through; ENVIRONMENT is the launch environment the reference half layers
against, defaulting to the context's snapshot when NIL; CONFIGURATION is the row's
own configuration plist.  All three are constructor arguments, so no body resolves
a service through `cordis:context-get'.

The document is JSON at FILENAME, defaulting to `.credentials.json' under the
harness home.  ACTIVATE validates CONFIGURATION, resolves FILENAME, and reads the
document; DEACTIVATE marks the provider closed, when every write through a
captured handle starts failing.  TEXT caches the raw text of the last successfully
parsed or persisted document and is NIL while the file is absent; REFS and RECORDS
are the parsed snapshots, replaced wholesale on every reload so a deleted entry
never lingers in memory.")
  ((context :initarg :context :reader credentials-local-service-context)
   (environment :initarg :environment :initform nil
                :accessor credentials-local-service-environment)
   (configuration :initarg :configuration :initform nil
                  :reader credentials-local-service-configuration)
   (filename :initform nil :accessor credentials-local-filename)
   (text :initform nil :accessor credentials-local-text)
   (refs :initform nil :accessor credentials-local-refs)
   (records :initform nil :accessor credentials-local-records)
   (closed :initform nil :accessor credentials-local-closed)
   (disposers :initform '() :accessor credentials-local-service-disposers)))

;;; ---------------------------------------------------------------------------
;;; Boot
;;; ---------------------------------------------------------------------------

(defun %migrate-flat-document (provider)
  "One-shot upgrade of the recognized pre-release flat layout.

The rewrite runs under the document's writer lock and re-reads first — a
concurrent boot may have migrated already — and whatever the re-read finds that
is not the flat layout is returned untouched for the ordinary parse.  Answers the
document text this boot should parse."
  (let ((filename (credentials-local-filename provider)))
    (with-file-lock (filename :wait-seconds *document-lock-wait-seconds*)
      (multiple-value-bind (current present) (%read-document-text filename)
        (unless present
          ;; The document vanished between the recognizer's read and this one.  The
          ;; original's locked re-read rethrows the ENOENT and fails the boot, so
          ;; an empty store would serve a file that is not there.
          (error 'document-shape-error
                 :file filename
                 :detail (format nil "~a disappeared while its flat layout was being migrated"
                                 filename)))
        (let* ((migrated (render-flat-layout-migration current)))
          (if (null migrated)
              current
              (progn
                (write-file-atomic filename migrated :mode #o600 :dir-mode #o700)
                (let ((logger (cordis:context-logger
                               (credentials-local-service-context provider))))
                  (cordis:logger-info
                   logger
                   "credentials-local: migrated ~a to the version ~d layout; values are unchanged"
                   filename
                   +document-version+))
                migrated)))))))

(defun %load-initial (provider)
  "Read the document, upgrading the recognized flat layout first.

An absent file is an empty store; an invalid one fails activation, because a
credentials document that exists but cannot be trusted must never be treated as
\"no credentials stored\"."
  (let ((filename (credentials-local-filename provider)))
    (%assert-owner-only filename)
    (multiple-value-bind (text present) (%read-document-text filename)
      (unless present
        (return-from %load-initial nil))
      (when (render-flat-layout-migration text)
        (setf text (%migrate-flat-document provider)))
      (multiple-value-bind (refs records) (parse-credentials-document text filename)
        (setf (credentials-local-text provider) text
              (credentials-local-refs provider) refs
              (credentials-local-records provider) records))))
  (values))

(defmethod activate ((provider credentials-local-service))
  "Validate the configuration, resolve the document, and read it.

The configuration is validated before a document path is resolved, so an
unusable extension or field fails the mount rather than leaving a provider that
would answer from a document the caller never named.  The launch environment is
not resolved here: the reference half reads the injected snapshot, or the
registration context's snapshot, at each resolution, so a composition that
refreshes the context's environment is observed the way the source provider
observed it.  A document that exists but cannot be parsed fails activation here
rather than serving an empty store."
  (setf (credentials-local-closed provider) nil)
  (setf (credentials-local-service-disposers provider) '())
  (let ((configuration (%resolve-configuration
                        (credentials-local-service-configuration provider))))
    (setf (credentials-local-filename provider) (resolve-spec configuration))
    (%load-initial provider))
  provider)

(defmethod deactivate ((provider credentials-local-service))
  "Mark the provider closed and withdraw everything ACTIVATE started.

The legacy plugin installed a teardown effect that set the same flag; a native
service has no effect stack, so the flag is set here.  Running the disposer list
in reverse is still the native lifetime's contract, and it keeps a future
registration honest; the list is normally empty because the adapter owns the
service's provide and the seam owns the listeners a consumer registers."
  (dolist (dispose (reverse (credentials-local-service-disposers provider)))
    (funcall dispose))
  (setf (credentials-local-service-disposers provider) '())
  (setf (credentials-local-closed provider) t)
  (values))

;;; ---------------------------------------------------------------------------
;;; Layering the launching environment
;;; ---------------------------------------------------------------------------

(defun %environment (provider)
  "The launch environment the reference half resolves against.

An injected snapshot wins; otherwise the registration context's snapshot is
read at each resolution, and LAUNCH-ENVIRONMENT-OF falls back to the inherited
process environment exactly as the source provider did.  Resolving per call,
rather than caching in ACTIVATE, keeps a composition that refreshes the context's
environment observable at the next operation."
  (or (credentials-local-service-environment provider)
      (launch-environment-of (credentials-local-service-context provider))))

(defun %inherited (provider ref)
  "The inherited-environment value for REF, or NIL when empty or unset.

An empty environment value is absent, so a shell that exported an empty variable
does not shadow the store."
  (let ((entry (launch-environment-get-from
                (%environment provider) ref '(:process))))
    (when (and entry (plusp (length (launch-environment-entry-value entry))))
      (launch-environment-entry-value entry))))

(defun %dotenv-fallback (provider ref)
  "The `.env' entry for REF — below the managed store, never above it.

The invoking project ranks over the user's home file, matching the environment
layering: the more specific location wins.  Only the entry is answered, because
the source layer is part of what a describe reports."
  (let ((entry (launch-environment-get-from
                (%environment provider)
                ref '(:project-env :user-env))))
    (when (and entry (plusp (length (launch-environment-entry-value entry))))
      entry)))

(defun %entry-source-name (entry)
  "The source layer ENTRY came from, spelled the way the seam documents it.

A launch-environment layer is a keyword here and a string upstream; the seam's
`source' member is provider-defined, and the four names it documents are
`env', `file', `project-env', and `user-env'."
  (string-downcase (symbol-name (launch-environment-entry-source entry))))

(defun %stored-value (provider ref)
  "The document's value for REF, or NIL while it holds none."
  (cdr (assoc ref (credentials-local-refs provider) :test #'equal)))

(defun %stored-record (provider key)
  "The document's record for KEY, or NIL while it holds none."
  (cdr (assoc key (credentials-local-records provider) :test #'equal)))

;;; ---------------------------------------------------------------------------
;;; The reference half
;;; ---------------------------------------------------------------------------

(defmethod credential-resolve ((provider credentials-local-service) ref)
  "Resolve REF against the environment, the document, then the `.env' fallbacks."
  (let ((inherited (%inherited provider ref)))
    (cond
      (inherited (list :value inherited :source "env"))
      ((%stored-value provider ref)
       (list :value (%stored-value provider ref) :source "file"))
      (t (let ((fallback (%dotenv-fallback provider ref)))
           (when fallback
             (list :value (launch-environment-entry-value fallback)
                   :source (%entry-source-name fallback))))))))

(defmethod credential-describe ((provider credentials-local-service) ref)
  "Describe REF without exposing its value.

Only the inherited environment is unwritable: it is the one layer this process
cannot edit.  A user `.env' value is writable in the sense that matters —
storing a key replaces it as the effective one."
  (cond
    ((%inherited provider ref)
     (list :configured t :source "env" :writable nil))
    ((%stored-value provider ref)
     (list :configured t :source "file" :writable t))
    (t (let ((fallback (%dotenv-fallback provider ref)))
         (if fallback
             (list :configured t :source (%entry-source-name fallback) :writable t)
             (list :configured nil :writable t))))))

(defun %assert-unshadowed (provider ref verb)
  "Reject a write the inherited environment would shadow into apparent no-effect."
  (when (%inherited provider ref)
    (error 'shadowed-write-error :ref ref :verb verb)))

(defun %alist-set (key value alist)
  "ALIST with KEY bound to VALUE, an existing entry keeping its position."
  (if (assoc key alist :test #'equal)
      (mapcar (lambda (entry)
                (if (equal (car entry) key) (cons key value) entry))
              alist)
      (append alist (list (cons key value)))))

(defun %alist-remove (key alist)
  "ALIST without its KEY entry, if it had one."
  (remove key alist :key #'car :test #'equal))

(defun %write (provider ref value)
  "Store or remove REF at VALUE, NIL meaning remove.

The exclusive create of the writer lock needs the parent to exist, and the harness
home holds user-private documents, so the tree is created 0700.  The write
re-reads the document under that lock before patching only its own entry, so an
external edit this process has not observed is folded in rather than resurrected
over."
  (let ((filename (credentials-local-filename provider))
        (verb (if value "set" "unset"))
        (folded-refs '())
        (folded-records '())
        (wrote nil))
    (when (credentials-local-closed provider)
      (error 'disposed-error :subject ref :verb verb))
    (%assert-unshadowed provider ref verb)
    (ensure-directories (uiop:pathname-directory-pathname filename) #o700)
    (with-file-lock (filename :wait-seconds *document-lock-wait-seconds*)
      ;; Re-judged under the lock: the environment may have changed while this
      ;; caller waited for it.
      (%assert-unshadowed provider ref verb)
      ;; Read-modify-write: fold in any on-disk state this process has not
      ;; observed yet, so the edit below can never resurrect a stale document.
      (multiple-value-setq (folded-refs folded-records) (%reconcile-from-disk provider))
      (let ((existing (%stored-value provider ref)))
        (unless (and (null value) (null existing))
          (let ((next (render-ref (credentials-local-text provider) ref value filename)))
            (write-file-atomic filename next :mode #o600 :dir-mode #o700)
            (setf (credentials-local-text provider) next)
            (setf (credentials-local-refs provider)
                  (if value
                      (%alist-set ref value (credentials-local-refs provider))
                      (%alist-remove ref (credentials-local-refs provider))))
            (setf wrote t)))))
    ;; Outside the lock, in the original's order: what the fold published, then
    ;; this operation's own commit.  A broken observer still cannot make the
    ;; durable write look failed — the seam's fan-out contains it.
    (%announce-folded provider folded-refs folded-records)
    (when wrote
      (credential-notify-updated provider ref)))
  (values))

(defmethod credential-set ((provider credentials-local-service) ref value)
  "Store VALUE for REF, refusing the empty value the seam reads as absent."
  (when (zerop (length value))
    (error 'empty-value-error :ref ref))
  (%write provider ref value))

(defmethod credential-unset ((provider credentials-local-service) ref)
  "Remove REF from the document; removing an absent reference is a no-op."
  (%write provider ref nil))

;;; ---------------------------------------------------------------------------
;;; The record half
;;; ---------------------------------------------------------------------------

(defmethod credential-read-record ((provider credentials-local-service) key)
  "Read the record stored for KEY, exactly as its owner wrote it."
  (%stored-record provider key))

(defmethod credential-describe-record ((provider credentials-local-service) key)
  "Describe the record stored for KEY without exposing its value.

Presence is the whole fact: no layer ranks above this document for a record, and
an api-key record carrying neither a key nor environment values is a deliberate
statement rather than a blank."
  (let ((stored (%stored-record provider key)))
    (if stored
        (list :configured t :kind (credential-record-kind stored) :writable t)
        (list :configured nil :writable t))))

(defmethod credential-list-records ((provider credentials-local-service))
  "Enumerate stored records by address and tag, never by value."
  (coerce (loop for (key . record) in (credentials-local-records provider)
                collect (list :key key :kind (credential-record-kind record)))
          'vector))

(defmethod credential-modify-record ((provider credentials-local-service) key mutate)
  "Serialized read-modify-write over one record, the only write path.

MUTATE is called with the record as it stands at the moment the write is
exclusive; NIL leaves the entry untouched.  The document is re-read under the
writer lock first, so the decision is made against what is on disk now rather
than against what this process last saw — another process may have rotated the
credential since."
  (when (credentials-local-closed provider)
    (error 'disposed-error :subject key :verb "modify"))
  (let ((filename (credentials-local-filename provider))
        (folded-refs '())
        (folded-records '())
        (result nil)
        (committed nil))
    (ensure-directories (uiop:pathname-directory-pathname filename) #o700)
    (with-file-lock (filename :wait-seconds *document-lock-wait-seconds*)
      (multiple-value-setq (folded-refs folded-records) (%reconcile-from-disk provider))
      (let* ((current (%stored-record provider key))
             (candidate (funcall mutate current)))
        (if (null candidate)
            (setf result current)
            ;; Admitted before it is rendered: what the read path would refuse is
            ;; refused here first, so a caller can never persist a document the
            ;; next boot rejects.
            (let ((next (assert-storable-record key candidate)))
              (let ((text (render-record (credentials-local-text provider) key next filename)))
                (write-file-atomic filename text :mode #o600 :dir-mode #o700)
                (setf (credentials-local-text provider) text)
                (setf (credentials-local-records provider)
                      (%alist-set key next (credentials-local-records provider)))
                (setf result next
                      committed t))))))
    (%announce-folded provider folded-refs folded-records)
    (when committed
      (credential-notify-record-updated provider key))
    result))

(defmethod credential-delete-record ((provider credentials-local-service) key)
  "Remove the record stored for KEY; removing an absent record is a no-op."
  (when (credentials-local-closed provider)
    (error 'disposed-error :subject key :verb "delete"))
  (let ((filename (credentials-local-filename provider))
        (folded-refs '())
        (folded-records '())
        (deleted nil))
    (ensure-directories (uiop:pathname-directory-pathname filename) #o700)
    (with-file-lock (filename :wait-seconds *document-lock-wait-seconds*)
      (multiple-value-setq (folded-refs folded-records) (%reconcile-from-disk provider))
      (when (%stored-record provider key)
        (let ((text (render-record (credentials-local-text provider) key nil filename)))
          (write-file-atomic filename text :mode #o600 :dir-mode #o700)
          (setf (credentials-local-text provider) text)
          (setf (credentials-local-records provider)
                (%alist-remove key (credentials-local-records provider)))
          (setf deleted t))))
    (%announce-folded provider folded-refs folded-records)
    (when deleted
      (credential-notify-record-updated provider key))))

;;; ---------------------------------------------------------------------------
;;; Reconciling from disk
;;; ---------------------------------------------------------------------------

(defun %changed-keys (previous next same-value-p)
  "The keys whose value differs between the two alists, in the seam's order.

PREVIOUS entries whose value changed come first, in their own order, then keys
NEXT added — which is the order the original's set union produced."
  (let ((changed '()))
    (dolist (entry previous)
      (let ((other (assoc (car entry) next :test #'equal)))
        (unless (funcall same-value-p (cdr entry) (and other (cdr other)))
          (push (car entry) changed))))
    (dolist (entry next)
      (unless (assoc (car entry) previous :test #'equal)
        (push (car entry) changed)))
    (nreverse changed)))

(defun %reconcile-from-disk (provider)
  "Fold any on-disk difference into the cache and answer what changed.

Answers `(values CHANGED-REFS CHANGED-RECORDS)': the subjects whose stored value
differs from the cache, absent when nothing does.  The subjects are ANSWERED rather
than announced, because every caller runs this under the writer lock and the
announcement has to happen after the lock is released — a listener may itself
write, and a write must not re-enter a lock its notifier still holds.

Unchanged content — including this provider's own last write — is a no-op.
Absence publishes the empty store; an unreadable or invalid document signals, so
each caller picks its policy: a write fails loud rather than silently overwriting
a document it cannot understand."
  (let ((filename (credentials-local-filename provider)))
    ;; Re-checked on every reload and before every write: an external editor or a
    ;; restored backup can loosen the mode after boot.
    (%assert-owner-only filename)
    (multiple-value-bind (text present) (%read-document-text filename)
      (let ((text (and present text)))
        (when (or (equal text (credentials-local-text provider))
                  (credentials-local-closed provider))
          (return-from %reconcile-from-disk (values nil nil)))
        (multiple-value-bind (refs records)
            (if (null text)
                (values nil nil)
                (parse-credentials-document text filename))
          (let ((changed-refs (%changed-keys (credentials-local-refs provider) refs #'equal))
                (changed-records (%changed-keys (credentials-local-records provider) records
                                                #'deep-equal-json)))
            (setf (credentials-local-text provider) text
                  (credentials-local-refs provider) refs
                  (credentials-local-records provider) records)
            (values changed-refs changed-records)))))))

(defun %announce-folded (provider folded-refs folded-records)
  "Announce the subjects a reconcile folded in, oldest list first.

A contained listener failure must not make the durable write look failed, which
the seam's own fan-out already guarantees; what this function adds is only that it
runs with no writer lock held."
  (dolist (ref folded-refs)
    (credential-notify-updated provider ref))
  (dolist (key folded-records)
    (credential-notify-record-updated provider key))
  (values))

;;; ---------------------------------------------------------------------------
;;; The registration-context bridge
;;; ---------------------------------------------------------------------------
;;; CREDENTIAL-NOTIFY-UPDATED and CREDENTIAL-NOTIFY-RECORD-UPDATED are plain
;;; functions of the seam, not generic functions: they read the provider's
;;; registration context through CORDIS:SERVICE-CTX to reach the host's event bus.
;;; This class is not a framework service, so the accessor answers the constructor
;;; argument instead of a framework slot.  Every other seam operation is a generic
;;; function and dispatches to the methods above, so this is the only adaptation a
;;; legacy caller needs — and it disappears with the seam package.

(defmethod cordis:service-ctx ((provider credentials-local-service))
  "The registration context the seam's notification fan-out dispatches through."
  (credentials-local-service-context provider))
