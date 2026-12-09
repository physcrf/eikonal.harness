;;;; index.lisp --- the JSONL durable session-persistence backend as a native service
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/index.ts.
;;;;
;;;; It stores a header and contiguous events in immutable generation files under
;;;; one directory per session and serves the handle-based `SessionPersistence'
;;;; API: CREATE and OPEN return per-session handles, every read validates the
;;;; same fail-closed storage contract, and a historical generation is migrated
;;;; and published beside its source the first time a write open needs it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Both physical encodings are ported
;;;;     `Config.compression' keeps upstream's shape and default, and `:zstd' is
;;;;     runnable through the in-process libzstd binding (`zstd.lisp').  A
;;;;     Zstandard artifact is a header frame followed by one frame per append
;;;;     batch, read back through the reusable multi-frame decoder and repaired
;;;;     past a torn final frame; the only thing refused is a `:zstd' on a host
;;;;     whose libzstd could not load (`ZSTD-UNSUPPORTED-ERROR').  The
;;;;     platform-dispatch and `win32.ts' are not ported.
;;;;   There is no asynchrony
;;;;     Every operation that answered a promise answers its value.  The root
;;;;     encoding check caches its answer instead of an in-flight promise, the
;;;;     shared migration preparation needs no joinable promise or waiter count
;;;;     because a synchronous call cannot interleave, and every
;;;;     `scheduler.yield()' is gone.
;;;;   `signal' is carried, not read
;;;;     The seam carries a backend's cancellation option without reading it;
;;;;     every operation accepts it for parity and ignores it.
;;;;   Frozen sharing is a marker
;;;;     `freezeStoredEvents' uses `Object.freeze'; a plist cannot be frozen, so
;;;;     a stored log carries the `:shared-frozen' event state and the documented
;;;;     contract that a consumer must not write to it.
;;;;   A bare Error is a condition
;;;;     The discovery and header refusals are `JSONL-BACKEND-ERROR' carrying the
;;;;     built sentence, and a filesystem errno is `JSONL-FILESYSTEM-ERROR' with
;;;;     the name a caller matches; `.root' is resolved with `NORMALIZE-PATH'.
;;;;   `sameFile' answers NIL when either path cannot be resolved
;;;;     `realpath' rethrows anything but ENOENT; `truename' reports a bare
;;;;     `FILE-ERROR' without an errno, so an unresolvable pair is reported as
;;;;     not-the-same-file rather than re-signalled.  The only caller compares a
;;;;     stored path against its expected spelling, where the conservative answer
;;;;     is the identity refusal.
;;;;   The cold-log memo is a list keyed beside the table
;;;;     A `Map' keeps insertion order; a hash table does not, so the ids are held
;;;;     in a second list to evict the oldest of the bounded handoff window.
;;;;   The plugin tail is a native service
;;;;     upstream's `defservice' with a `CONFIG' validator becomes
;;;;     JSONL-SESSION-PERSISTENCE, a plain EIKONAL.HARNESS.NATIVE.SERVICE class
;;;;     whose superclass is SERVICE rather than the older framework's service base
;;;;     subclass.  The five seam operations and the JSONL storage primitives are
;;;;     specialized on it directly, so a consumer of
;;;;     EIKONAL.HARNESS.NATIVE.SESSION-PERSISTENCE reaches it through the same
;;;;     generic functions.  CONFIGURATION and CONTEXT are constructor arguments:
;;;;     construction validates the row's configuration once, and ACTIVATE
;;;;     installs the live routing listeners, keeping every disposer for
;;;;     DEACTIVATE.  No body resolves a service or reads a configuration through
;;;;     a context lookup or `service-config'.

(in-package #:eikonal.harness.native.session-persistence-jsonl)

(defconstant +cold-log-memo-max-entries+ 2
  "Internal handoff-reuse policy: the sessions in flight between an observation
and the resume that immediately follows it.")

(defconstant +default-compression+ :zstd
  "Upstream's default physical encoding.

A deployment that cannot run it is refused at load with the value to correct; see
ASSERT-SUPPORTED-JSONL-COMPRESSION.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +jsonl-config-schema+
  (schema-object
   (list :root (schema-required (schema-string))
         :compression
         (schema-default
          (schema-union (list (schema-const :zstd)
                                          (schema-const :none)))
          +default-compression+)))
  "The service's configuration shape: a required `:ROOT' and a physical encoding.

No root default is stated: a `process.cwd()' fallback would scatter session files
as the process's cwd changes, so an omitted root must fail rather than pick one.
The compression default is upstream's `:zstd'; a host whose libzstd could not load
refuses that default at load with the value to correct.")

(defun validate-jsonl-config (config)
  "Validate CONFIG against the service's schema."
  (schema-validate +jsonl-config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service jsonl-session-persistence
    (:mixins disposable-service-mixin
     :documentation
     "The JSONL durable session-persistence backend as a native service.

CONFIGURATION is the row's own configuration plist (`:ROOT' and `:COMPRESSION');
`:CONFIG' is accepted as the same argument, and direct `:ROOT'/`:COMPRESSION'
initargs are the single-row spelling.  INITIALIZE-INSTANCE validates the
configuration once and stores the resolved root and encoding, so an unusable
root fails the composition before the service is mounted.  CONTEXT is the host
context the live session routing and teardown effect file into; it is required
because the source plugin always had one, and it is read only for those
registrations and for diagnostics, never to resolve a service.

ACTIVATE installs the routing listeners and keeps every disposer; DEACTIVATE
withdraws them in reverse.  Sessions materialize lazily: a created session is
visible to this process immediately, reaches disk on its first append or flush,
and never existed if the process crashes before that.")
  ((configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor jsonl-session-persistence-configuration)
   (context :initarg :context :initform nil
            :reader jsonl-session-persistence-context)
   (root :initarg :root :initform nil
         :accessor jsonl-session-persistence-root)
   (compression :initarg :compression :initform nil
                :accessor jsonl-session-persistence-compression)
   (format :initform nil :accessor %backend-format)
   (tracker :initform nil :accessor %backend-tracker)
   (cold-log-memo :initform (make-hash-table :test #'equal) :reader %cold-log-memo)
   (cold-log-order :initform '() :accessor %cold-log-order)
   (root-encoding-state :initform nil :accessor %root-encoding-state)))

(defun jsonl-session-persistence-p (value)
  "Whether VALUE is the native JSONL session-persistence backend."
  (typep value 'jsonl-session-persistence))

(defun %resolve-configuration (backend)
  "The configuration plist to validate for BACKEND.

A composition states the row as `:CONFIGURATION' (`:CONFIG' is the same
argument).  The direct `:ROOT'/`:COMPRESSION' initargs are the single-row
spelling the source plugin's slots offered; they are folded into that shape so
VALIDATE-JSONL-CONFIG is the only path that ever sees a setting."
  (let ((configuration (jsonl-session-persistence-configuration backend)))
    (if configuration
        configuration
        (let ((root (jsonl-session-persistence-root backend))
              (compression (jsonl-session-persistence-compression backend)))
          (when root
            (list :root root
                  :compression (or compression +default-compression+)))))))

(defmethod initialize-instance :after ((backend jsonl-session-persistence) &key &allow-other-keys)
  "Validate the configuration, build the format adapter, and probe the root."
  (let ((catalog-version (session-format-catalog-current-version +session-format-catalog+)))
    (unless (eql catalog-version +session-format-version+)
      (error 'jsonl-backend-error
             :message (format nil "session-persistence-jsonl: format catalog v~d does not match Session v~d"
                              catalog-version +session-format-version+))))
  (let ((config (validate-jsonl-config (%resolve-configuration backend))))
    (setf (jsonl-session-persistence-configuration backend) config
          (jsonl-session-persistence-compression backend)
          (assert-supported-jsonl-compression
           (or (getf config :compression) +default-compression+)))
    ;; Resolve once so later cwd changes cannot split one backend across roots.
    (setf (jsonl-session-persistence-root backend)
          (normalize-path (getf config :root))))
  (setf (%backend-format backend)
        (make-jsonl-generation-format
         :current-version (session-format-catalog-current-version +session-format-catalog+)
         :create-restore (lambda (header)
                           (session-format-catalog-create-restore
                            +session-format-catalog+ header
                            (list :recovery :recoverable :validation :transformed)))
         :encode-header (lambda (header inherited-event-count)
                          (session-format-catalog-encode-current-header
                           +session-format-catalog+ header inherited-event-count))
         :encode-event (lambda (event)
                         (session-format-catalog-encode-current-event +session-format-catalog+ event))
         :unsupported-migration-error-p
         (lambda (condition) (typep condition 'session-format-unsupported-migration-error))))
  (setf (%backend-tracker backend) (make-jsonl-backend-tracker "session-persistence-jsonl"))
  (%assert-usable-root backend)
  backend)

(defmethod activate ((backend jsonl-session-persistence))
  "Install the live session routing on the injected host context.

The listeners route a published session's events by id and close its handle on
disposal; the context effect is the teardown sweep.  Every disposer is kept so
DEACTIVATE withdraws exactly what ACTIVATE installed, even when a later
registration fails."
  (let ((context (jsonl-session-persistence-context backend)))
    (unless context
      (error "session-persistence-jsonl needs the host :CONTEXT its live routing files into"))
    (service-add-disposers
     backend
     (jsonl-backend-tracker-install (%backend-tracker backend) context)))
  backend)

;;; ---------------------------------------------------------------------------
;;; Small backend helpers
;;; ---------------------------------------------------------------------------

(defun %backend-error (format-control &rest arguments)
  "Signal a backend refusal whose sentence is FORMAT-CONTROL applied to ARGUMENTS."
  (error 'jsonl-backend-error :message (apply #'format nil format-control arguments)))

(defun %is-directory-p (path)
  "Whether PATH names a directory (following a symlink), without signalling."
  (handler-case (sb-posix:s-isdir (sb-posix:stat-mode (sb-posix:stat path)))
    (sb-posix:syscall-error () nil)))

(defun %backend-exists (path)
  "Whether PATH exists, surfacing any non-ENOENT errno, as the original's open does."
  (handler-case (progn (sb-posix:stat path) t)
    (sb-posix:syscall-error (condition)
      (cond ((= (sb-posix:syscall-errno condition) sb-posix:enoent) nil)
            ((= (sb-posix:syscall-errno condition) sb-posix:enotdir)
             (%filesystem-condition condition path))
            (t (%filesystem-condition condition path))))))

(defun %read-first-line (path)
  "PATH's first newline-terminated line, NIL when it has none or is absent.

Upstream reads bounded chunks so a huge log costs only the header read; this
port reads the whole artifact, which is the same answer at the cost of the bytes."
  (handler-case
      (let* ((bytes (%read-octets path))
             (newline (position +newline-byte+ bytes)))
        (when newline
          (%utf8 (subseq bytes 0 newline))))
    (jsonl-filesystem-error (condition)
      (if (%enoent-p condition) nil (error condition)))))

(defun %read-first-zstd-line (path)
  "PATH's header line, from its independently decodable first frame.

Answers NIL when the artifact is absent or carries no structurally complete frame;
a first frame that fails to decode, or does not hold exactly one header line, is
refused.  Only that first frame is decompressed, so a header read costs one frame.
Upstream reads bounded chunks until the first frame is complete; this port reads
the whole artifact, the same answer at the cost of the bytes."
  (handler-case
      (let* ((bytes (%read-octets path))
             (frames (zstd-frame-scan-frames (scan-zstd-frames bytes 1))))
        (when (plusp (length frames))
          (let* ((range (aref frames 0))
                 (plaintext
                   (handler-case
                       (decompress-zstd-frame (subseq bytes (zstd-frame-range-start range)
                                                      (zstd-frame-range-end range)))
                     (error (condition)
                       (error 'jsonl-backend-error
                              :message (format nil "corrupt Zstandard session log: header frame failed validation: ~a"
                                               (%condition-text condition)))))))
            (%assert-zstd-header-frame plaintext)
            (%utf8 (subseq plaintext 0 (1- (length plaintext)))))))
    (jsonl-filesystem-error (condition)
      (if (%enoent-p condition) nil (error condition)))))

(defun %same-file (path expected)
  "Whether two path spellings resolve to the same physical file."
  (handler-case (string= (namestring (truename path)) (namestring (truename expected)))
    (error () nil)))

(defun %file-revision (identity)
  "The stat-derived change token IDENTITY names."
  (session-persistence-revision (%identity-text identity)))

(defun %opposite-compression (backend)
  "The physical encoding this backend is not configured for."
  (if (eq (jsonl-session-persistence-compression backend) :zstd) :none :zstd))

(defun %encoding-mismatch (backend path)
  "The refusal for an artifact encoded with the other configured suffix."
  (%backend-error
   "session artifact ~s uses ~a, but this backend is configured for compression ~s; use a separate root or select the matching compression mode"
   path (log-suffix (%opposite-compression backend))
   (jsonl-session-persistence-compression backend)))

(defun %assert-usable-root (backend)
  "Require an existing configured root to be a readable directory."
  (let ((root (jsonl-session-persistence-root backend)))
    (cond ((not (%backend-exists root)) nil)
          ((not (%is-directory-p root))
           (error 'jsonl-filesystem-error
                  :errno sb-posix:enotdir :path root :message "ENOTDIR"))
          (t (values)))))

;;; ---------------------------------------------------------------------------
;;; The service API
;;; ---------------------------------------------------------------------------

(defmethod session-persistence-create ((backend jsonl-session-persistence) header
                                       &key inherited-event-count signal)
  (declare (ignore signal))
  (let* ((snapshot (materialize-create-header header))
         (has-cut (not (null inherited-event-count))))
    ;; Fail fast on a seeded/cut mismatch with the exact refusal the header line
    ;; encoder enforces at materialization.
    (if has-cut
        (to-header-line snapshot inherited-event-count)
        (to-header-line snapshot))
    (let ((inherited (session-log-offset (if has-cut inherited-event-count 0))))
      (%ensure-root-encoding backend)
      (when (or (jsonl-backend-tracker-has-pending (%backend-tracker backend) (getf snapshot :id))
                (not (null (%find-log backend (getf snapshot :id)))))
        (error 'session-already-exists-error :session-id (getf snapshot :id)))
      (jsonl-backend-tracker-register-created (%backend-tracker backend) snapshot inherited)
      (jsonl-backend-tracker-adopt
       (%backend-tracker backend)
       (make-jsonl-session-handle backend (getf snapshot :id) snapshot :write
                                  :cursor 0 :materialized nil
                                  :inherited-event-count inherited)))))

(defmethod session-persistence-open ((backend jsonl-session-persistence) id access &key signal)
  (declare (ignore signal))
  (%ensure-root-encoding backend)
  (let ((pending (jsonl-backend-tracker-pending-of (%backend-tracker backend) id)))
    (if (eq access :read)
        (if pending
            (jsonl-backend-tracker-adopt
             (%backend-tracker backend)
             (make-jsonl-session-handle backend id (pending-session-header pending) :read
                                        :cursor 0 :materialized nil
                                        :inherited-event-count
                                        (pending-session-inherited-event-count pending)))
            (let* ((stored (%require-stored-log backend id))
                   (state (list :cursor 0 :materialized t
                                :inherited-event-count (getf stored :inherited-event-count)
                                :primed (if (eq (getf stored :status) :prepared) stored nil))))
              (jsonl-backend-tracker-adopt
               (%backend-tracker backend)
               (make-jsonl-session-handle backend id (getf stored :meta) :read
                                          :cursor (getf state :cursor)
                                          :materialized t
                                          :inherited-event-count (getf state :inherited-event-count)
                                          :primed (getf state :primed)))))
        (progn
          (jsonl-backend-tracker-claim-write (%backend-tracker backend) id)
          (let ((lease nil))
            (handler-case
                (let ((resolved (%find-log backend id)))
                  (unless resolved
                    (error 'session-persistence-not-found-error :session-id id))
                  (setf lease (session-write-lease-acquire (%dirname (getf resolved :current-path)) id))
                  (let ((stored (%require-stored-log backend id)))
                    (when (eq (getf stored :status) :prepared)
                      (setf stored (%publish-stored-migration backend id stored)))
                    (jsonl-backend-tracker-adopt
                     (%backend-tracker backend)
                     (make-jsonl-session-handle backend id (getf stored :meta) :write
                                                :cursor (length (getf stored :events))
                                                :materialized t
                                                :torn-truncate-to (getf stored :torn-truncate-to)
                                                :recovered-tail (getf stored :recovered-tail)
                                                :truncate-reason (getf stored :corruption)
                                                :inherited-event-count (getf stored :inherited-event-count)
                                                :primed stored
                                                :lease lease))))
              (error (condition)
                (let ((release-failure nil))
                  (when lease
                    (handler-case (session-write-lease-release lease)
                      (error (failure) (setf release-failure failure))))
                  (jsonl-backend-tracker-release-claim (%backend-tracker backend) id)
                  (if release-failure
                      (error 'jsonl-aggregate-error
                             :message (format nil "session \"~a\": write open failed and its lock release failed" id)
                             :errors (list condition release-failure))
                      (error condition))))))))))

(defmethod session-persistence-flush ((backend jsonl-session-persistence))
  (jsonl-backend-tracker-flush-all (%backend-tracker backend)))

(defmethod session-persistence-stat ((backend jsonl-session-persistence) id &key signal)
  (declare (ignore signal))
  (%ensure-root-encoding backend)
  (let ((pending (jsonl-backend-tracker-pending-of (%backend-tracker backend) id)))
    (if pending
        (list :header (pending-session-header pending)
              :revision (pending-session-revision pending))
        (let ((selected (%find-log backend id)))
          (when selected
            (let ((header (%read-generation-header backend selected id)))
              (when header
                (handler-case
                    (let ((identity (%stat-identity (getf selected :source-path))))
                      (list :header header
                            :revision (%file-revision identity)
                            :size-bytes (getf identity :size)))
                  (jsonl-filesystem-error (condition)
                    (if (%enoent-p condition) nil (error condition)))))))))))

(defmethod session-persistence-list ((backend jsonl-session-persistence) &key signal)
  (declare (ignore signal))
  (%ensure-root-encoding backend)
  (let ((snapshots '())
        (listed (make-hash-table :test #'equal))
        ;; Snapshot pending entries BEFORE scanning storage, so a session whose
        ;; first append lands mid-scan is still in this snapshot.
        (pending (jsonl-backend-tracker-pending-entries (%backend-tracker backend))))
    (dolist (artifact (%list-artifacts backend))
      (handler-case
          (let ((identity (%stat-identity (getf artifact :path))))
            (setf (gethash (getf (getf artifact :header) :id) listed) t)
            (push (list :header (getf artifact :header)
                        :revision (%file-revision identity)
                        :size-bytes (getf identity :size))
                  snapshots))
        (jsonl-filesystem-error (condition)
          (unless (%enoent-p condition) (error condition)))))
    (dolist (entry pending)
      (unless (gethash (car entry) listed)
        (push (list :header (pending-session-header (cdr entry))
                    :revision (pending-session-revision (cdr entry)))
              snapshots)))
    (coerce (nreverse snapshots) 'vector)))

;;; ---------------------------------------------------------------------------
;;; Resolving and decoding stored logs
;;; ---------------------------------------------------------------------------

(defun %ensure-root-encoding (backend)
  "Check once that the root holds no opposite-encoding artifact."
  (unless (%root-encoding-state backend)
    (setf (%root-encoding-state backend)
          (handler-case (progn (%check-root-encoding backend) :ok)
            (error (condition) condition))))
  (when (typep (%root-encoding-state backend) 'error)
    (error (%root-encoding-state backend)))
  (values))

(defun %check-root-encoding (backend)
  (dolist (project (%list-project-dirs backend))
    (dolist (dir (%list-session-dirs project))
      (let ((incompatible (%find-opposite-generation-in-directory backend dir)))
        (when incompatible
          (error (make-condition 'jsonl-backend-error
                                 :message (%encoding-mismatch-text backend incompatible))))))))

(defun %encoding-mismatch-text (backend path)
  "The message %ENCODING-MISMATCH would signal, so the cached check can hold it."
  (format nil "session artifact ~s uses ~a, but this backend is configured for compression ~s; use a separate root or select the matching compression mode"
          path (log-suffix (%opposite-compression backend))
          (jsonl-session-persistence-compression backend)))

(defun %require-stored-log (backend id)
  "Resolve and read one stored log, refusing loudly when the artifact is absent."
  (let ((selected (%find-log backend id)))
    (unless selected
      (error 'session-persistence-not-found-error :session-id id))
    (cond
      ((< (getf selected :source-version) +session-format-version+)
       (let* ((revision (%file-revision (%stat-identity (getf selected :source-path))))
              (memoized (gethash id (%cold-log-memo backend))))
         (if (and memoized
                  (eq (getf memoized :status) :prepared)
                  (string= (getf memoized :revision) revision))
             (progn (%touch-cold-log backend id memoized) memoized)
             (%prepare-stored-migration backend id selected revision))))
      ((> (getf selected :source-version) +session-format-version+)
       (let ((header (%read-generation-header backend selected id)))
         (unless header
           (error 'session-persistence-corruption-error
                  :message (format nil "session \"~a\": stored log has a malformed header (raw log: ~a)"
                                   id (getf selected :source-path))
                  :cause (make-condition 'jsonl-backend-error
                                         :message "malformed Session header")))
         (error 'session-format-unsupported-error
                :message (format nil "~a (raw log: ~a)"
                                 (session-format-version-refusal id (getf selected :source-version))
                                 (getf selected :source-path))
                :location (list :kind "jsonl" :path (getf selected :source-path)))))
      (t
       (let* ((probe (%file-revision (%stat-identity (getf selected :source-path))))
              (memoized (gethash id (%cold-log-memo backend))))
         (if (and memoized
                  (eq (getf memoized :status) :current)
                  (string= (getf memoized :revision) probe))
             (progn (%touch-cold-log backend id memoized) memoized)
             (let ((current (read-stable-jsonl-file (getf selected :source-path))))
               (%decode-stored-log backend (getf selected :source-path) id
                                   (getf current :bytes)
                                   (%file-revision (getf current :identity))))))))))

(defun %prepare-stored-migration (backend id selected revision)
  "Decode one historical generation without publishing a successor."
  (declare (ignore revision))
  (let ((prepared
          (handler-case
              (prepare-jsonl-migration
               (list :source-path (getf selected :source-path)
                     :source-version (getf selected :source-version)
                     :current-path (getf selected :current-path)
                     :compression (jsonl-session-persistence-compression backend)
                     :format (%backend-format backend)
                     :verify-current-file #'verify-current-generation-in-worker
                     :validate-historical-header
                     (lambda (header-value)
                       (%validate-source-identity backend selected header-value id))))
            (error (condition) (error (%generation-failure backend id selected condition))))))
    (let* ((artifact (jsonl-prepared-migration-artifact prepared))
           (meta (%current-header (getf artifact :header))))
      (assert-stored-id id meta)
      (let ((events (getf artifact :events)))
        (validate-stored-events meta events
                                (list :kind "jsonl" :path (getf selected :source-path)))
        (let ((stored (list :status :prepared
                            :meta meta
                            :event-state :shared-frozen
                            :events events
                            :torn-truncate-to nil
                            :recovered-tail #()
                            :corruption nil
                            :torn-recovery (getf artifact :torn-recovery)
                            :inherited-event-count
                            (session-log-offset (getf artifact :inherited-event-count))
                            :revision (%file-revision (jsonl-prepared-migration-source-identity prepared))
                            :source selected
                            :publication prepared)))
          (%memoize-stored-log backend id stored)
          stored)))))

(defun %publish-stored-migration (backend id stored)
  "Publish a prepared historical log before granting write access."
  (let* ((publication (getf stored :publication))
         (source (getf stored :source))
         (identity
           (handler-case (jsonl-migration-publish publication)
             (error (condition)
               (when (eq (gethash id (%cold-log-memo backend)) stored)
                 (remhash id (%cold-log-memo backend))
                 ;; The order list is dropped with the table entry, as the sibling
                 ;; persist paths do: a ghost id would evict a live log.
                 (setf (%cold-log-order backend)
                       (delete id (%cold-log-order backend) :test #'equal)))
               (error (%generation-failure backend id source condition))))))
    (let ((published (list :status :current
                           :meta (getf stored :meta)
                           :event-state (getf stored :event-state)
                           :events (getf stored :events)
                           :torn-truncate-to (getf stored :torn-truncate-to)
                           :recovered-tail (getf stored :recovered-tail)
                           :torn-recovery (getf stored :torn-recovery)
                           :inherited-event-count (getf stored :inherited-event-count)
                           :revision (%file-revision identity))))
      (%memoize-stored-log backend id published)
      published)))

(defun %generation-failure (backend id selected error)
  "Translate generation-layer failures into the persistence seam's error vocabulary."
  (declare (ignore backend))
  (let ((path (getf selected :source-path)))
    (cond
      ((typep error 'jsonl-generation-unsupported-migration-error)
       (make-condition 'session-format-unsupported-error
                       :message (format nil "~a; source v~d artifact remains unchanged (raw log: ~a)"
                                        (%condition-text error)
                                        (jsonl-generation-unsupported-migration-error-from-version error)
                                        path)
                       :location (list :kind "jsonl" :path path)))
      ((typep error 'jsonl-generation-source-changed-error) error)
      ((or (typep error 'session-format-unsupported-error)
           (typep error 'session-persistence-corruption-error)
           (typep error 'jsonl-filesystem-error)) error)
      (t (make-condition 'session-persistence-corruption-error
                         :message (format nil "session \"~a\": stored log is corrupt: ~a (raw log: ~a)"
                                          id (%condition-text error) path)
                         :cause error)))))

(defun %parse-raw-stored-buffer (buffer)
  "Decode one stable uncompressed snapshot into a parsed plist."
  (let ((scan (scan-log buffer)))
    (list :meta (session-log-scan-meta scan)
          :inherited-event-count (session-log-scan-inherited-event-count scan)
          :events (session-log-scan-events scan)
          :torn-truncate-to (let ((committed (session-log-scan-committed-bytes scan)))
                              (when (< committed (length buffer)) committed))
          ;; A torn raw tail is one incomplete JSONL line; it holds
          ;; no complete record to recover.
          :recovered-tail #()
          ;; Non-NIL means the prefix stopped at a corrupt committed row rather
          ;; than at a torn final byte.  The repair warning says which.
          :corruption (session-log-scan-issue scan)
          :torn-recovery nil)))

(defun %read-zstd-prefix (buffer)
  "Decode complete Zstandard frames, keeping records from a torn final frame.

The header frame is decoded first and must hold exactly one header line; every
remaining complete frame is fed to a scanner and must end on a record boundary.  A
torn final frame's flushed prefix is recovered as far as its last complete record,
and its start byte becomes the truncation point the write path repairs at.
Answers `(:meta :inherited-event-count :events :torn-truncate-to :recovered-tail
:corruption :torn-recovery)'.  TORN-RECOVERY is the typed
ZSTD-TORN-PREFIX-DEGRADED condition when a torn frame's prefix could not be
recovered, so an empty recovered tail says why."
  (let* ((scan (scan-zstd-frames buffer))
         (frames (zstd-frame-scan-frames scan))
         (torn-start (zstd-frame-scan-torn-start scan)))
    (when (zerop (length frames))
      (error 'zstd-empty-log-error))
    (let ((decoder (make-zstd-frame-decoder)))
      (unwind-protect
           (let ((plaintexts (zstd-frame-decoder-decode decoder buffer frames)))
             (%assert-zstd-header-frame (aref plaintexts 0))
             (let ((scanner (make-session-log-scanner (aref plaintexts 0))))
               (loop for index from 1 below (length plaintexts)
                     do (session-log-scanner-write scanner (aref plaintexts index)))
               (let ((complete (session-log-scanner-checkpoint scanner)))
                 (unless (eql (getf complete :committed-bytes) (getf complete :input-bytes))
                   (error 'zstd-torn-record-error))
                 (if (null torn-start)
                     (let ((prefix (session-log-scanner-finish scanner)))
                       (list :meta (session-log-scan-meta prefix)
                             :inherited-event-count (session-log-scan-inherited-event-count prefix)
                             :events (session-log-scan-events prefix)
                             :torn-truncate-to nil
                             :recovered-tail #()
                             :corruption nil
                             :torn-recovery nil))
                     ;; A torn final frame's append never resolved, but complete
                     ;; JSONL records already flushed into it are real emitted
                     ;; events: recover them and let the write path truncate and
                     ;; rewrite the torn bytes durably.
                     (multiple-value-bind (recovered torn-recovery)
                         (recover-torn-zstd-prefix buffer torn-start)
                       (let ((complete-event-count (getf complete :event-count)))
                         (session-log-scanner-write scanner recovered)
                         (let ((prefix (session-log-scanner-finish scanner)))
                           (list :meta (session-log-scan-meta prefix)
                                 :inherited-event-count (session-log-scan-inherited-event-count prefix)
                                 :events (session-log-scan-events prefix)
                                 :torn-truncate-to torn-start
                                 :corruption (session-log-scan-issue prefix)
                                 :torn-recovery torn-recovery
                                 :recovered-tail (subseq (session-log-scan-events prefix)
                                                         complete-event-count)))))))))
        (zstd-frame-decoder-close decoder)))))

(defun %decode-stored-log (backend path expected-id buffer revision)
  "Decode and memoize one already-stable current physical snapshot."
  (let* ((parsed
           (handler-case
               (if (eq (jsonl-session-persistence-compression backend) :zstd)
                   (%read-zstd-prefix buffer)
                   (%parse-raw-stored-buffer buffer))
             (session-format-unsupported-error (condition)
               (error 'session-format-unsupported-error
                      :message (format nil "~a (raw log: ~a)"
                                       (session-format-unsupported-error-message condition) path)
                      :location (list :kind "jsonl" :path path)))
             (error (condition)
               (error 'session-persistence-corruption-error
                      :message (format nil "session \"~a\": stored log is corrupt: ~a (raw log: ~a)"
                                       expected-id (%condition-text condition) path)
                      :cause condition)))))
    (let ((meta (getf parsed :meta)))
      (%assert-stored-identity backend path +session-format-version+ meta expected-id)
      (assert-stored-id expected-id meta)
      (validate-stored-events meta (getf parsed :events) (%locate backend meta))
      (let ((stored (list :status :current
                          :meta meta
                          :event-state :shared-frozen
                          :events (getf parsed :events)
                          :torn-truncate-to (getf parsed :torn-truncate-to)
                          :recovered-tail (getf parsed :recovered-tail)
                          :corruption (getf parsed :corruption)
                          :torn-recovery (getf parsed :torn-recovery)
                          :inherited-event-count (getf parsed :inherited-event-count)
                          :revision revision)))
        (%memoize-stored-log backend expected-id stored)
        stored))))

(defun %memoize-stored-log (backend id stored)
  "Insert one parsed log into the bounded handoff cache."
  (when (gethash id (%cold-log-memo backend))
    (setf (%cold-log-order backend) (delete id (%cold-log-order backend) :test #'equal)))
  (setf (gethash id (%cold-log-memo backend)) stored)
  (setf (%cold-log-order backend) (append (%cold-log-order backend) (list id)))
  (loop while (> (length (%cold-log-order backend)) +cold-log-memo-max-entries+)
        do (let ((oldest (first (%cold-log-order backend))))
             (setf (%cold-log-order backend) (rest (%cold-log-order backend)))
             (remhash oldest (%cold-log-memo backend))))
  stored)

(defun %touch-cold-log (backend id stored)
  "Move ID to the most-recent end of the bounded handoff cache."
  (setf (%cold-log-order backend) (delete id (%cold-log-order backend) :test #'equal))
  (setf (%cold-log-order backend) (append (%cold-log-order backend) (list id)))
  (setf (gethash id (%cold-log-memo backend)) stored)
  stored)

;;; ---------------------------------------------------------------------------
;;; The storage protocol the handle drives
;;; ---------------------------------------------------------------------------

(defmethod jsonl-storage-persist-batch ((backend jsonl-session-persistence) header events
                                        materialized inherited-event-count)
  (let ((id (getf header :id)))
    (remhash id (%cold-log-memo backend))
    (setf (%cold-log-order backend) (delete id (%cold-log-order backend) :test #'equal))
    (%ensure-root-encoding backend)
    (if materialized
        (%append-lines backend header events)
        (progn (%materialize backend header inherited-event-count events)
               (jsonl-backend-tracker-materialized (%backend-tracker backend) id))))
  (values))

(defmethod jsonl-storage-persist-header ((backend jsonl-session-persistence) header inherited-event-count)
  (let ((id (getf header :id)))
    (remhash id (%cold-log-memo backend))
    (setf (%cold-log-order backend) (delete id (%cold-log-order backend) :test #'equal))
    (%ensure-root-encoding backend)
    (%materialize backend header inherited-event-count #())
    (jsonl-backend-tracker-materialized (%backend-tracker backend) id))
  (values))

(defun %preserve-corrupt-log (backend path id)
  "Copy a corrupt committed-row log aside before the live file is repaired.

A corrupt committed row stops the scanner, and the repair truncates at that byte.
The later bytes are not necessarily invalid -- an append that resumed after the
bad row is still in the file -- so they must not be destroyed.  The copy is
best-effort: a filesystem that refuses it leaves the live file untouched until
the truncation below, and the warning says the copy was not made.

Answers the backup path, or NIL when the copy failed."
  (let ((backup (format nil "~a.corrupt-~d" path (get-universal-time))))
    (handler-case
        (progn
          (uiop:copy-file path backup)
          (host:logger-warn
           (host:context-logger (jsonl-session-persistence-context backend))
           "session-persistence-jsonl: preserved a corrupt log before repair: ~a -> ~a"
           id backup)
          backup)
      (error (condition)
        (host:logger-warn
         (host:context-logger (jsonl-session-persistence-context backend))
         "session-persistence-jsonl: could not preserve corrupt log ~a before repair: ~a"
         path condition)
        nil))))

(defmethod jsonl-storage-truncate-torn-tail ((backend jsonl-session-persistence) header truncate-to
                                              &optional reason)
  (let* ((id (getf header :id))
         (path (log-path (jsonl-session-persistence-root backend)
                         (getf header :cwd) id
                         (jsonl-session-persistence-compression backend)))
         (backup (and reason (%preserve-corrupt-log backend path id))))
    (remhash id (%cold-log-memo backend))
    ;; Table and order move together: an order entry without its table entry is a
    ;; ghost that spends the cache's budget and evicts a live log early.
    (setf (%cold-log-order backend) (delete id (%cold-log-order backend) :test #'equal))
    (%repair backend header truncate-to)
    (if reason
        (host:logger-warn
         (host:context-logger (jsonl-session-persistence-context backend))
         (if backup
             "session-persistence-jsonl: session \"~a\" has a corrupt committed event (~a); the full log was preserved at ~a and the live file kept the complete prefix before it"
             "session-persistence-jsonl: session \"~a\" has a corrupt committed event (~a); the complete prefix was kept and later bytes were discarded (the full log could not be preserved)")
         id reason backup)
        (host:logger-warn
         (host:context-logger (jsonl-session-persistence-context backend))
         "session-persistence-jsonl: session \"~a\" recovered from a torn tail; incomplete tail bytes were discarded"
         id)))
  (values))

(defmethod jsonl-storage-resolve-current-log ((backend jsonl-session-persistence) id &key signal)
  (declare (ignore signal))
  (%ensure-root-encoding backend)
  (let ((selected (%find-log backend id)))
    (cond
      ((null selected) nil)
      ((= (getf selected :source-version) +session-format-version+) (getf selected :source-path))
      ((< (getf selected :source-version) +session-format-version+) nil)
      (t (error 'session-format-unsupported-error
                :message (format nil "~a (raw log: ~a)"
                                 (session-format-version-refusal id (getf selected :source-version))
                                 (getf selected :source-path))
                :location (list :kind "jsonl" :path (getf selected :source-path)))))))

(defmethod jsonl-storage-read-stored-log ((backend jsonl-session-persistence) path expected-id &key signal)
  (declare (ignore signal))
  (let* ((probe (%file-revision (%stat-identity path)))
         (memoized (gethash expected-id (%cold-log-memo backend)))
         (stored (if (and memoized
                          (eq (getf memoized :status) :current)
                          (string= (getf memoized :revision) probe))
                     (%touch-cold-log backend expected-id memoized)
                     (let ((current (read-stable-jsonl-file path)))
                       (%decode-stored-log backend path expected-id
                                           (getf current :bytes)
                                           (%file-revision (getf current :identity)))))))
    (list :event-state (getf stored :event-state) :events (getf stored :events))))

(defmethod jsonl-storage-has-pending-session ((backend jsonl-session-persistence) id)
  (jsonl-backend-tracker-has-pending (%backend-tracker backend) id))

(defmethod jsonl-storage-acquire-write-lease ((backend jsonl-session-persistence) header)
  ;; Refuse an opposite-encoding artifact before the lock's mkdir publishes the
  ;; session directory — the last moment the directory can be absent.
  (let ((path (%find-opposite-generation-in-directory
               backend (session-dir (jsonl-session-persistence-root backend)
                                    (getf header :cwd) (getf header :id)))))
    (when path (error (make-condition 'jsonl-backend-error
                                      :message (%encoding-mismatch-text backend path)))))
  (session-write-lease-acquire
   (session-dir (jsonl-session-persistence-root backend) (getf header :cwd) (getf header :id))
   (getf header :id)))

(defmethod jsonl-storage-release-handle ((backend jsonl-session-persistence) handle materialized)
  (jsonl-backend-tracker-release (%backend-tracker backend) handle materialized))

;;; ---------------------------------------------------------------------------
;;; File mechanics
;;; ---------------------------------------------------------------------------

(defun %encode-materialization (backend meta inherited-event-count events)
  "The header line and first batch, encoded as octets without combining frame boundaries.

Under `:zstd' the header and the batch are separate frames — the header frame so a
header-only reader costs one frame, a batch frame only when there are events."
  (let ((header (concatenate 'string
                             (json-stringify
                              (to-header-line meta
                                              (when (eq (getf meta :is-seeded) t) inherited-event-count)))
                             (string #\Newline))))
    (if (eq (jsonl-session-persistence-compression backend) :zstd)
        (let ((header-frame (compress-zstd-frame header)))
          (if (zerop (length events))
              header-frame
              (%concat-octets (list header-frame
                                    (compress-zstd-frame
                                     (concatenate 'string (event-lines events) (string #\Newline)))))))
        (%octets (if (zerop (length events))
                     header
                     (concatenate 'string header (event-lines events) (string #\Newline)))))))

(defun %materialize (backend meta inherited-event-count events)
  "Atomically write the header line and first batch (temp-write, fsync, publish)."
  (let* ((root (jsonl-session-persistence-root backend))
         (final (log-path root (getf meta :cwd) (getf meta :id)
                          (jsonl-session-persistence-compression backend))))
    (let ((path (%find-opposite-generation-in-directory
                 backend (session-dir root (getf meta :cwd) (getf meta :id)))))
      (when path (error (make-condition 'jsonl-backend-error
                                        :message (%encoding-mismatch-text backend path)))))
    (let ((content (%encode-materialization backend meta inherited-event-count events)))
      (ensure-directory-tree root #o700)
      (%sync-directory (%dirname root))
      (ensure-directory-tree (project-dir root (getf meta :cwd)) #o700)
      (%sync-directory root)
      (ensure-directory-tree (session-dir root (getf meta :cwd) (getf meta :id)) #o700)
      (%sync-directory (project-dir root (getf meta :cwd)))
      (%reject-existing-log backend final (getf meta :id))
      (let ((tmp (%write-synced-temp-file final content))
            (linked nil))
        (unwind-protect
             (progn
               (%link tmp final)
               (setf linked t)
               ;; fsync the directory so the new entry survives a power loss.
               (%sync-directory (session-dir root (getf meta :cwd) (getf meta :id))))
          (unless linked (%unlink-careless tmp)))
        ;; The log is published and durable; a failure to remove the redundant
        ;; temp hard link must not reject the append.
        (%unlink-careless tmp))))
  (values))

(defun %write-synced-temp-file (final content)
  "Create one synced same-directory temp file for FINAL at #o600, answering its path."
  (let ((tmp (format nil "~a.~a.tmp" final (%random-hex 6))))
    (unless (%write-octets-exclusive tmp content)
      (%backend-error "refusing to materialize: temp path already exists (~a)" tmp))
    tmp))

(defun %reject-existing-log (backend final id)
  "Never publish over an existing committed log."
  (when (%resolve-generation-in-directory backend (%dirname final))
    (%backend-error "refusing to materialize ~s: a log already exists on disk (open it instead)" id)))

(defun %append-lines (backend meta events)
  "Append and fsync event lines, rolling back partial bytes on failure."
  (let* ((text (concatenate 'string (event-lines events) (string #\Newline)))
         (content (if (eq (jsonl-session-persistence-compression backend) :zstd)
                      (compress-zstd-frame text)
                      (%octets text)))
         (path (log-path (jsonl-session-persistence-root backend)
                         (getf meta :cwd) (getf meta :id)
                         (jsonl-session-persistence-compression backend)))
         (before (getf (%stat-identity path) :size)))
    (handler-case
        (progn (%append-octets path content) (%sync-file path))
      (error (condition)
        (handler-case
            (progn (%truncate-file path before) (%sync-file path))
          (error (rollback)
            (error 'jsonl-aggregate-error
                   :message (format nil "failed to roll back append to \"~a\"" path)
                   :errors (list condition rollback))))
        (error condition))))
  (values))

(defun %append-octets (path octets)
  "Append OCTETS to PATH, creating it at #o600 if absent.

A platform failure is reported as the append boundary's typed condition —
JSONL-APPEND-FAILED-ERROR, or JSONL-DISK-FULL-ERROR when the errno is `ENOSPC' or
`EDQUOT' — so the raw `SB-POSIX:SYSCALL-ERROR' never escapes the file mechanics.
The rollback in %APPEND-LINES and the RETRY-APPEND restart in
%PERSIST-CONTIGUOUS both match that class rather than the wording."
  (handler-case
      (let ((descriptor (sb-posix:open path
                                       (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-append)
                                       #o600)))
        (handler-case
            (let ((stream (sb-sys:make-fd-stream descriptor :output t
                                                            :element-type '(unsigned-byte 8)
                                                            :name path)))
              (unwind-protect
                   (progn (write-sequence octets stream)
                          (force-output stream)
                          (sb-posix:fsync descriptor))
                (close stream)))
          (error (condition)
            (handler-case (progn (sb-posix:close descriptor)) (error (condition) (declare (ignore condition)) nil))
            (error (%append-failure-condition condition :path path)))))
    (sb-posix:syscall-error (condition)
      (error (%append-failure-condition condition :path path)))))

(defun %truncate-file (path size)
  "Truncate PATH to SIZE bytes."
  (let ((descriptor (sb-posix:open path sb-posix:o-wronly)))
    (unwind-protect (%with-filesystem-errors (path) (sb-posix:ftruncate descriptor size))
      (handler-case (progn (sb-posix:close descriptor)) (error (condition) (declare (ignore condition)) nil)))))

(defun %repair (backend meta offset)
  "Truncate the log file to OFFSET bytes and fsync (discard the crash tail)."
  (%truncate-file (log-path (jsonl-session-persistence-root backend)
                            (getf meta :cwd) (getf meta :id)
                            (jsonl-session-persistence-compression backend))
                  offset)
  (%sync-file (log-path (jsonl-session-persistence-root backend)
                        (getf meta :cwd) (getf meta :id)
                        (jsonl-session-persistence-compression backend)))
  (values))

;;; ---------------------------------------------------------------------------
;;; Discovery
;;; ---------------------------------------------------------------------------

(defun %list-project-dirs (backend)
  "The human-readable project directories under the configured root."
  (let ((root (jsonl-session-persistence-root backend)))
    (multiple-value-bind (names present) (%list-directory root)
      (declare (ignore present))
      (loop for name in names
            for path = (%join-path root name)
            when (eq (jsonl-directory-entry-type path) :directory)
              collect path))))

(defun %ends-with-p (string suffix)
  "Whether STRING ends with SUFFIX."
  (and (>= (length string) (length suffix))
       (string= suffix string :start2 (- (length string) (length suffix)))))

(defun %list-session-dirs (project)
  "List session-owned directories and reject the obsolete flat-file layout."
  (multiple-value-bind (names present) (%list-directory project)
    (declare (ignore present))
    (dolist (name names)
      (when (and (eq (jsonl-directory-entry-type (%join-path project name)) :file)
                 (or (%ends-with-p name ".jsonl") (%ends-with-p name ".jsonl.zstd")))
        (error (make-condition 'jsonl-backend-error
                               :message (format nil "session artifact ~s uses the unsupported flat-file layout; use a separate root or move it into a project/session directory before loading"
                                                (%join-path project name))))))
    (loop for name in names
          for path = (%join-path project name)
          when (eq (jsonl-directory-entry-type path) :directory)
            collect path)))

(defun %resolve-generation-in-directory (backend dir)
  "Select the numerically highest canonical generation in one Session directory."
  (multiple-value-bind (names present) (%list-directory dir)
    (declare (ignore present))
    (let ((generations '())
          (opposite nil))
      (dolist (name names)
        (let ((version (parse-generation-log-filename name (jsonl-session-persistence-compression backend))))
          (when version
            (push (cons version name) generations))
          (when (and (null version)
                     (parse-generation-log-filename name (%opposite-compression backend)))
            (unless opposite (setf opposite name)))))
      (when opposite
        (error (make-condition 'jsonl-backend-error
                               :message (%encoding-mismatch-text backend (%join-path dir opposite)))))
      (when generations
        (let* ((latest (first (sort generations #'> :key #'car)))
               (version (car latest)))
          (list :source-path (%join-path dir (cdr latest))
                :source-version version
                :current-path (%join-path dir (generation-log-filename
                                               (session-format-catalog-current-version
                                                +session-format-catalog+)
                                               (jsonl-session-persistence-compression backend)))))))))

(defun %find-log (backend id)
  "Find the unique authoritative generation for ID across project directories."
  (let ((matches '()))
    (dolist (project (%list-project-dirs backend))
      (%reject-legacy-flat-artifact project id)
      (let ((selected (%resolve-generation-in-directory
                       backend (%join-path project (encode-segment id)))))
        (when selected (push selected matches))))
    (when (> (length matches) 1)
      (%backend-error "duplicate JSONL session id ~s appears in multiple project directories" id))
    (first matches)))

(defun %reject-legacy-flat-artifact (project id)
  "Reject the obsolete flat-file artifact for ID under PROJECT."
  (let ((encoded (encode-segment id)))
    (dolist (compression '(:zstd :none))
      (let ((path (%join-path project (concatenate 'string encoded (log-suffix compression)))))
        (when (%backend-exists path)
          (error (make-condition 'jsonl-backend-error
                                 :message (format nil "session artifact ~s uses the unsupported flat-file layout; use a separate root or move it into a project/session directory before loading"
                                                  path))))))))

(defun %find-opposite-generation-in-directory (backend dir)
  "The highest canonical generation encoded with the other configured suffix."
  (multiple-value-bind (names present) (%list-directory dir)
    (declare (ignore present))
    (let ((generations '()))
      (dolist (name names)
        (let ((version (parse-generation-log-filename name (%opposite-compression backend))))
          (when version (push (cons version name) generations))))
      (when generations
        (%join-path dir (cdr (first (sort generations #'> :key #'car))))))))

(defun %list-artifacts (backend)
  "Every materialized session artifact visible under the root."
  (let ((artifacts '())
        (ids (make-hash-table :test #'equal)))
    (dolist (project (%list-project-dirs backend))
      (dolist (dir (%list-session-dirs project))
        (let ((selected (%resolve-generation-in-directory backend dir)))
          (when selected
            (let ((header (handler-case (%read-generation-header backend selected nil)
                            (session-format-unsupported-error () nil))))
              (when header
                (when (gethash (getf header :id) ids)
                  (%backend-error "duplicate JSONL session id ~s appears in multiple project directories"
                                  (getf header :id)))
                (setf (gethash (getf header :id) ids) t)
                (push (list :header header :path (getf selected :source-path)) artifacts)))))))
    (nreverse artifacts)))

(defun %read-generation-header (backend selected &optional expected-id)
  "Read and translate one selected generation header without inspecting its body."
  (let ((first (if (eq (jsonl-session-persistence-compression backend) :zstd)
                   (%read-first-zstd-line (getf selected :source-path))
                   (%read-first-line (getf selected :source-path)))))
    (when first
      (let ((value (handler-case (%intern-json (json-parse first))
                     (error () nil))))
        (when value
          (assert-no-retired-header-fields value)
          (let ((result (session-format-catalog-read-header +session-format-catalog+ value)))
            (when (and (getf result :stored-version)
                       (/= (getf result :stored-version) (getf selected :source-version)))
              (%backend-error "session generation filename identifies v~d, but its header identifies v~d"
                              (getf selected :source-version) (getf result :stored-version)))
            (cond
              ((eq (getf result :status) :unsupported)
               (let ((physical-id (%header-id-text (getf value :id)))
                     (reason (getf result :reason)))
                 (when (> (getf result :stored-version) +session-format-version+)
                   (setf reason (session-format-version-refusal physical-id
                                                               (getf result :stored-version))))
                 (error 'session-format-unsupported-error
                        :message (format nil "~a (raw log: ~a)" reason (getf selected :source-path))
                        :location (list :kind "jsonl" :path (getf selected :source-path)))))
              ((eq (getf result :status) :malformed) nil)
              (t (let ((header (%current-header (getf result :header))))
                   (%assert-stored-identity backend (getf selected :source-path)
                                            (getf selected :source-version) header expected-id)
                   header)))))))))

(defun %current-header (header)
  "Require one format-catalog header to be the current logical version."
  (unless (eql (getf header :version) +session-format-version+)
    (%backend-error "format catalog returned non-current logical header v~a" (getf header :version)))
  header)

(defun %assert-stored-identity (backend path stored-version meta expected-id)
  "Reject metadata that does not identify the selected physical log."
  (when (and expected-id (not (equal (getf meta :id) expected-id)))
    (%backend-error "corrupt session log ~s: requested id ~s does not match header id ~s"
                    path expected-id (getf meta :id)))
  (let ((expected-path
          (handler-case
              (generation-log-path (jsonl-session-persistence-root backend)
                                   (getf meta :cwd) (getf meta :id) stored-version
                                   (jsonl-session-persistence-compression backend))
            (error ()
              (%backend-error "corrupt session log ~s: header id cannot name a storage path" path)))))
    (unless (or (string= path expected-path) (%same-file path expected-path))
      (%backend-error "corrupt session log ~s: header id ~s and cwd identify ~s"
                      path (getf meta :id) expected-path))))

(defun %validate-source-identity (backend selected header-value expected-id)
  "Validate a supported historical header against the selected source path."
  (let ((result (session-format-catalog-read-header +session-format-catalog+ header-value)))
    (when (member (getf result :status) '(:current :migration-required) :test #'eq)
      (%assert-stored-identity backend (getf selected :source-path) (getf selected :source-version)
                               (%current-header (getf result :header)) expected-id))))

(defun %locate (backend meta)
  "The refusal-diagnostics location of META's artifact."
  (list :kind "jsonl"
        :path (log-path (jsonl-session-persistence-root backend)
                        (getf meta :cwd) (getf meta :id)
                        (jsonl-session-persistence-compression backend))))
