;;;; generation.lisp --- durable whole-generation publication for JSONL artifacts
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/generation.ts.
;;;;
;;;; Format packages transform parsed JSON values; this module owns the physical
;;;; encoding, exact source identity, immutable generation files, and exclusive
;;;; current-generation publication.  One historical generation is read once,
;;;; decoded through the catalog's migration chain, staged as a synced temporary
;;;; file, verified, and published beside its source with a hard link that cannot
;;;; clobber a competitor.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Both physical encodings are ported
;;;;     `decodeStreamingMigration', `decodeCurrentGeneration', and
;;;;     `encodeMigrationRows' carry their `:zstd' branch: a Zstandard generation
;;;;     is a header frame followed by frame batches, decoded through
;;;;     `zstd.lisp' and re-encoded with one frame per segment.  `worker.ts' is
;;;;     still not ported — verification runs in the calling thread, as
;;;;     `migration-verifier.lisp' records.
;;;;   There is no asynchrony
;;;;     Every operation that answered a promise answers its value.  The
;;;;     streaming row encoder, the write-chunk coalescer, and the decode yield
;;;;     checkpoints existed to bound memory and share the event loop; with whole
;;;;     synchronous reads there is nothing to yield between, so a generation is
;;;;     encoded and written in one pass.  `scheduler.yield()' calls are gone.
;;;;   `signal' is carried, not read
;;;;     The seam carries a backend's cancellation option without reading it, and
;;;;     this port has no `AbortSignal'; every operation accepts the option for
;;;;     parity and ignores it.  There is consequently no `AbortError' handling.
;;;;   A physical identity is a plist of seconds-resolution stat fields
;;;;     `JsonlPhysicalIdentity' is `{dev, ino, size, mtimeNs, ctimeNs}' of
;;;;     bigints.  `SB-POSIX:STAT' carries seconds, not nanoseconds, and this port
;;;;     holds a plain `(:dev N :ino N :size N :mtime N :ctime N)' plist, the same
;;;;     second-resolution token EIKONAL.HARNESS.FS.FS-LOCAL records.  It is an in-process
;;;;     change token compared only against identities from this build.
;;;;   The digests are MD5
;;;;     Upstream hashes with SHA-256; both digests here are in-process integrity
;;;;     tokens compared only against this build's own values — a staged file's
;;;;     bytes against a competing target's — so 128 bits is enough, the same
;;;;     substitution EIKONAL.HARNESS.SESSION.SESSION-FORMAT-V2-TO-V3 and EIKONAL.HARNESS.SPILL.SPILL-LOCAL
;;;;     already make for their internal digests.
;;;;   A parsed row is interned into this port's keyword vocabulary
;;;;     `JSON.parse' answers string keys; `PARSE-ROW-JSON' interns them the way
;;;;     phase A's log scanner does, so the codecs read `getf' keyword keys.
;;;;   Filesystem errnos are conditions
;;;;     `isErrnoException' is `JSONL-FILESYSTEM-ERROR-P', and the low-level
;;;;     reader/writer/stat helpers wrap every `SB-POSIX:SYSCALL-ERROR' so the
;;;;     errno name a caller matches on survives.
;;;;   The publication collapse is a slot, not a closure
;;;;     `PreparedJsonlMigration.publish()' shares one promise; here
;;;;     `JSONL-MIGRATION-PUBLISH' caches its answer or its failure in the
;;;;     prepared value's `PUBLICATION' slot, so a second call answers the same
;;;;     identity or re-signals the same condition.

(in-package #:eikonal.harness.native.session-persistence-jsonl)

;;; ---------------------------------------------------------------------------
;;; Filesystem errnos
;;; ---------------------------------------------------------------------------

(defun %filesystem-condition (condition path)
  "Signal CONDITION, an `SB-POSIX:SYSCALL-ERROR', as this port's errno condition."
  (error 'jsonl-filesystem-error
         :errno (sb-posix:syscall-errno condition)
         :path path
         :message (%errno-name (sb-posix:syscall-errno condition))))

(defun jsonl-filesystem-error-p (condition)
  "Whether CONDITION is a filesystem errno this port reports."
  (typep condition 'jsonl-filesystem-error))

(defun %enoent-p (condition)
  "Whether CONDITION is the errno a filesystem absence reports."
  (and (typep condition 'jsonl-filesystem-error)
       (= (jsonl-filesystem-error-errno condition) sb-posix:enoent)))

(defmacro %with-filesystem-errors ((path) &body body)
  "Run BODY, reporting any `SB-POSIX' failure as conditions naming PATH."
  `(handler-case (progn ,@body)
     (sb-posix:syscall-error (condition) (%filesystem-condition condition ,path))))

;;; ---------------------------------------------------------------------------
;;; Paths, stat identity, and bytes
;;; ---------------------------------------------------------------------------

(defun %basename (path)
  "PATH's final component."
  (or (file-namestring path) path))

(defun %dirname (path)
  "PATH's directory, or `.` when it has none."
  (let ((directory (directory-namestring path)))
    (if (string= directory "") "." (%strip-trailing-slashes directory))))

(defun %stat-identity (path)
  "The stat identity of PATH, or a filesystem condition."
  (%with-filesystem-errors (path)
    (let ((stat (sb-posix:stat path)))
      (list :dev (sb-posix:stat-dev stat)
            :ino (sb-posix:stat-ino stat)
            :size (sb-posix:stat-size stat)
            :mtime (sb-posix:stat-mtime stat)
            :ctime (sb-posix:stat-ctime stat)))))

(defun %identity-text (identity)
  "The change token IDENTITY spells."
  (format nil "~d:~d:~d:~d:~d"
          (getf identity :dev) (getf identity :ino) (getf identity :size)
          (getf identity :mtime) (getf identity :ctime)))

(defun %lstat-type (path)
  "One of `:file', `:directory', `:symlink', `:other' for PATH."
  (%with-filesystem-errors (path)
    (let ((mode (sb-posix:stat-mode (sb-posix:lstat path))))
      (cond ((sb-posix:s-islnk mode) :symlink)
            ((sb-posix:s-isdir mode) :directory)
            ((sb-posix:s-isreg mode) :file)
            (t :other)))))

(defun %read-octets (path)
  "The whole bytes of PATH, or a filesystem condition."
  (unless (probe-file path)
    (error 'jsonl-filesystem-error :errno sb-posix:enoent :path path :message "ENOENT"))
  (handler-case
      (with-open-file (stream path :direction :input :element-type '(unsigned-byte 8))
        (let* ((size (file-length stream))
               (buffer (make-array size :element-type '(unsigned-byte 8))))
          (read-sequence buffer stream)
          buffer))
    (sb-posix:syscall-error (condition) (%filesystem-condition condition path))))

(defun %write-octets-exclusive (path octets)
  "Create PATH exclusively at #o600 with OCTETS, answering T, or NIL on EEXIST."
  (handler-case
      (let ((descriptor (sb-posix:open path
                                       (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl)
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
            (handler-case (progn (sb-posix:unlink path)) (error (condition) (declare (ignore condition)) nil))
            (error condition)))
        t)
    (sb-posix:syscall-error (condition)
      (if (= (sb-posix:syscall-errno condition) sb-posix:eexist)
          nil
          (%filesystem-condition condition path)))))

(defun %sync-file (path)
  "Fsync PATH's own bytes."
  (let ((descriptor (sb-posix:open path sb-posix:o-rdonly)))
    (unwind-protect (%with-filesystem-errors (path) (sb-posix:fsync descriptor))
      (handler-case (progn (sb-posix:close descriptor)) (error (condition) (declare (ignore condition)) nil)))))

(defun %sync-directory (path)
  "Fsync PATH's directory entry, so a new name in it is crash-durable."
  (%with-filesystem-errors (path)
    (let ((descriptor (sb-posix:open path sb-posix:o-rdonly)))
      (unwind-protect (sb-posix:fsync descriptor)
        (handler-case (progn (sb-posix:close descriptor)) (error (condition) (declare (ignore condition)) nil))))))

(defun %link (existing new)
  "Hard-link EXISTING to NEW, signalling a filesystem condition on failure."
  (%with-filesystem-errors (new) (sb-posix:link existing new)))

(defun %unlink-careless (path)
  "Remove PATH, ignoring absence and failure."
  (handler-case (progn (sb-posix:unlink path)) (error (condition) (declare (ignore condition)) nil))
  (values))

(defun %random-hex (byte-count)
  "BYTE-COUNT bytes from the kernel, rendered as lower-case hex."
  (with-open-file (stream "/dev/urandom" :element-type '(unsigned-byte 8))
    (let ((buffer (make-array byte-count :element-type '(unsigned-byte 8))))
      (read-sequence buffer stream)
      (format nil "~(~{~2,'0x~}~)" (coerce buffer 'list)))))

(defun %digest-hex (octets)
  "The MD5 digest of OCTETS, lower-case hex."
  (format nil "~(~{~2,'0x~}~)" (coerce (sb-md5:md5sum-sequence octets) 'list)))

(defun %octets (text)
  "TEXT's UTF-8 bytes."
  (sb-ext:string-to-octets text :external-format :utf-8))

;;; ---------------------------------------------------------------------------
;;; Pathname listing
;;; ---------------------------------------------------------------------------

(defun %entry-name (pathname)
  "PATHNAME's final component, for a file or a directory.

`FILE-NAMESTRING' answers the empty string for a directory pathname, so the last
directory component is read then."
  (let ((name (file-namestring pathname)))
    (if (and name (plusp (length name)))
        name
        (let ((directory (pathname-directory pathname)))
          (if (and directory (stringp (car (last directory))))
              (car (last directory))
              name)))))

(defun %list-directory (path)
  "Return two values: PATH's entry names and whether PATH is a directory.

A missing path answers no names and NIL; a path that exists but is not a
directory is the `ENOTDIR' the original's `readdir' reports, and any other
filesystem failure is re-signalled with its errno.  Entry names are read with
`UIOP''s directory listing, which sees every artifact this backend writes — each
generation filename carries a type."
  (handler-case
      (if (probe-file path)
          (progn
            (unless (sb-posix:s-isdir (sb-posix:stat-mode (sb-posix:stat path)))
              (error 'jsonl-filesystem-error :errno sb-posix:enotdir :path path :message "ENOTDIR"))
            (let ((directory (uiop:ensure-directory-pathname path))
                  (names '()))
              (dolist (file (uiop:directory-files directory))
                (push (%entry-name file) names))
              (dolist (sub (uiop:subdirectories directory))
                (push (%entry-name sub) names))
              (values (remove-duplicates (nreverse names) :test #'string=) t)))
          (values '() nil))
    (sb-posix:syscall-error (condition) (%filesystem-condition condition path))))

;;; ---------------------------------------------------------------------------
;;; The format adapter and the prepared value
;;; ---------------------------------------------------------------------------
;;; These definitions come first because the decoder below reads the adapter's
;;; slots; a structure's accessors are inlined only once its definition is seen.

(defstruct (jsonl-generation-format (:constructor %make-jsonl-generation-format))
  "The pure adapter between this backend's framing and the format catalog."
  (current-version 0 :read-only t)
  (create-restore nil :read-only t)
  (encode-header nil :read-only t)
  (encode-event nil :read-only t)
  (unsupported-migration-error-p nil :read-only t))

(defun make-jsonl-generation-format (&key current-version create-restore encode-header
                                          encode-event unsupported-migration-error-p)
  "Build one format adapter over the catalog."
  (%make-jsonl-generation-format :current-version current-version
                                 :create-restore create-restore
                                 :encode-header encode-header
                                 :encode-event encode-event
                                 :unsupported-migration-error-p unsupported-migration-error-p))

(defstruct (jsonl-prepared-migration (:constructor %make-jsonl-prepared-migration))
  "One current logical state prepared independently from durable publication."
  (options nil :read-only t)
  (suffix nil :read-only t)
  (artifact nil :read-only t)
  (source-identity nil :read-only t)
  ;; The shared publication answer: `NIL' until published, then `(:OK I)' or
  ;; `(:FAILED C)' so a later call answers the identity or re-signals.
  (publication nil))

;;; ---------------------------------------------------------------------------
;;; JSON helpers
;;; ---------------------------------------------------------------------------

(defun %parse-json (text subject)
  "TEXT parsed as lossless JSON with this port's keyword member names."
  (handler-case (%intern-json (json-parse text))
    (error (condition)
      (error 'jsonl-generation-error
             :message (format nil "corrupt session log: ~a is not valid JSON" subject)
             :cause condition))))

(defun %stringify-json (value subject)
  "VALUE written as lossless JSON, refusing a value with no spelling."
  (handler-case (json-stringify value)
    (error (condition)
      (error 'jsonl-generation-error
             :message (format nil "~a is not lossless JSON" subject)
             :cause condition))))

(defun %stored-version (header)
  "The version discriminator HEADER carries, without validating any field."
  (unless (consp header)
    (error 'jsonl-generation-error
           :message "corrupt session log: first line is not a JSON object"))
  (let ((version (getf header :version)))
    (unless (%safe-non-negative-integer-p version)
      (error 'jsonl-generation-error
             :message "corrupt session log: header version is not a non-negative safe integer"))
    version))

;;; ---------------------------------------------------------------------------
;;; Reading one stable revision
;;; ---------------------------------------------------------------------------

(defun read-stable-jsonl-file (path &optional signal)
  "Read one stable revision of a JSONL file, with a single retry.

If an append overlaps both reads, answer the second read's committed pre-read
prefix instead of starving behind a continuous writer.  Answers a plist
`(:bytes OCTETS :identity I)'."
  (declare (ignore signal))
  (let ((before (%stat-identity path)))
    (loop for attempt from 0
          do (let ((bytes (%read-octets path))
                   (after (%stat-identity path)))
               (cond
                 ((string= (%identity-text before) (%identity-text after))
                  (return (list :bytes bytes :identity after)))
                 ((= attempt 1)
                  (let ((size (getf before :size)))
                    (return (list :bytes (if (< size (length bytes)) (subseq bytes 0 size) bytes)
                                  :identity before))))
                 (t (setf before after)))))))

;;; ---------------------------------------------------------------------------
;;; Decoding a historical source through the migration chain
;;; ---------------------------------------------------------------------------

(defclass migrating-jsonl-rows ()
  ((restore :initarg :restore :reader %rows-restore)
   (fragments :initform '() :accessor %rows-fragments)
   (row-index :initform 0 :accessor %rows-row-index)
   (issue :initform nil :accessor %rows-issue))
  (:documentation
   "An incremental JSONL reader for migration that retains one cross-chunk fragment.

It parses each complete row into this port's keyword vocabulary, keeps the first
parse failure, and forwards every later row to the restore until a committed
`turn/end' makes the retained failure loud."))

(defun %rows-consume (rows line)
  "Parse one row and settle what it stands for."
  (let ((index (%rows-row-index rows)))
    (incf (%rows-row-index rows))
    (let ((row :failed))
      (handler-case
          (setf row (%parse-json (%utf8 line) (format nil "row ~d" (1+ index))))
        (error (condition)
          (unless (%rows-issue rows) (setf (%rows-issue rows) condition))
          (return-from %rows-consume nil)))
      (when (%rows-issue rows)
        (when (and (consp row) (eq (getf row :type) :turn/end))
          (error (%rows-issue rows)))
        (return-from %rows-consume nil))
      (session-format-restore-decode-row (%rows-restore rows) row))))

(defun migrating-jsonl-rows-write (rows chunk)
  "Consume plaintext octets following the independently decoded header."
  (let ((length (length chunk))
        (line-start 0))
    (loop for newline = (position +newline-byte+ chunk :start line-start)
          while newline
          do (let ((fragment (subseq chunk line-start newline)))
               (let ((line fragment))
                 (when (%rows-fragments rows)
                   (when (plusp (length fragment))
                     (push fragment (%rows-fragments rows)))
                   (setf line (%concat-octets (reverse (%rows-fragments rows)))
                         (%rows-fragments rows) '()))
                 (%rows-consume rows line)))
             (setf line-start (1+ newline)))
    (when (< line-start length)
      (push (subseq chunk line-start length) (%rows-fragments rows))))
  (values))

(defun migrating-jsonl-rows-finish (rows)
  "Finish the restore and answer the current artifact."
  (session-format-restore-finish (%rows-restore rows)))

(defun %rows-assert-complete-frames-end-on-record (rows)
  "Refuse a record fragment left by structurally complete Zstandard frames.

Every frame boundary is an append boundary, so a complete frame's plaintext must
end on a JSONL record boundary; a retained fragment is refused with
ZSTD-TORN-RECORD-ERROR.  Called only for the complete frames, before a torn final
frame's recoverable records are fed in."
  (when (%rows-fragments rows)
    (error 'zstd-torn-record-error))
  (values))

(defun %start-migration-stream (header-record source-version format validate-historical-header)
  "Validate the header record and build the row reader over it."
  (let* ((value (%parse-json (%utf8 (subseq header-record 0 (1- (length header-record))))
                             "header line"))
         (version (%stored-version value)))
    (unless (eql version source-version)
      (error 'jsonl-generation-error
             :message (format nil "resolved JSONL source filename identifies v~d, but its header identifies v~d"
                              source-version version)))
    (when validate-historical-header
      (funcall validate-historical-header value))
    (make-instance 'migrating-jsonl-rows
                   :restore (funcall (jsonl-generation-format-create-restore format) value))))

(defun %decode-zstd-migration (bytes source-version format validate-historical-header)
  "Decode one whole historical Zstandard generation into the current artifact.

The container is a header frame followed by one frame per migration batch; every
complete frame must end on a JSONL record boundary, and a torn final frame is
recovered through its flushed prefix, keeping whatever complete records it held."
  (let* ((scan (scan-zstd-frames bytes))
         (frames (zstd-frame-scan-frames scan))
         (torn-start (zstd-frame-scan-torn-start scan)))
    (when (zerop (length frames))
      (error 'zstd-empty-log-error))
    (let ((decoder (make-zstd-frame-decoder)))
      (unwind-protect
           (let ((plaintexts (zstd-frame-decoder-decode decoder bytes frames)))
             (%assert-zstd-header-frame (aref plaintexts 0))
             (let ((rows (%start-migration-stream (aref plaintexts 0)
                                                  source-version format validate-historical-header)))
               (loop for index from 1 below (length plaintexts)
                     do (migrating-jsonl-rows-write rows (aref plaintexts index)))
               (%rows-assert-complete-frames-end-on-record rows)
               (let ((torn-recovery nil))
                 (when torn-start
                   ;; A torn final frame's append never resolved, but records it
                   ;; already flushed are real emitted events: recover them up to
                   ;; the last complete line and let the write path repair the tail.
                   ;; A frame whose own header was cut recovers nothing; the typed
                   ;; degradation is recorded on the artifact instead of being a
                   ;; silent empty prefix.
                   (multiple-value-bind (recovered failure)
                       (recover-torn-zstd-prefix bytes torn-start)
                     (setf torn-recovery failure)
                     (when (plusp (length recovered))
                       (let ((newline (position +newline-byte+ recovered :from-end t)))
                         (when newline
                           (migrating-jsonl-rows-write rows (subseq recovered 0 (1+ newline))))))))
                 (let ((artifact (migrating-jsonl-rows-finish rows)))
                   (if torn-recovery
                       (append artifact (list :torn-recovery torn-recovery))
                       artifact)))))
        (zstd-frame-decoder-close decoder)))))

(defun %decode-streaming-migration (bytes compression source-version format validate-historical-header)
  "Decode one whole historical generation's bytes into the current artifact."
  (if (eq compression :zstd)
      (%decode-zstd-migration bytes source-version format validate-historical-header)
      (let ((header-end (position +newline-byte+ bytes)))
        (when (null header-end)
          (error 'header-less-log-error))
        (let ((rows (%start-migration-stream (subseq bytes 0 (1+ header-end))
                                             source-version format validate-historical-header)))
          (let ((body-end (position +newline-byte+ bytes :from-end t)))
            (when (and body-end (> body-end header-end))
              (migrating-jsonl-rows-write rows (subseq bytes (1+ header-end) (1+ body-end)))))
          (migrating-jsonl-rows-finish rows)))))

;;; ---------------------------------------------------------------------------
;;; Verifying a current generation
;;; ---------------------------------------------------------------------------

(defun %assert-current-assistant-streams (events)
  "Replay embedded Assistant streams exactly, as isolated verification does."
  (loop for index from 0 below (length events)
        for event = (aref events index)
        for type = (getf event :type)
        do (when (member type '(:assistant/message :assistant/attempt) :test #'eq)
             (let ((data (getf event :data))
                   (assembler (make-block-assembler))
                   (timed nil))
               (handler-case
                   (progn
                     (setf timed (expand-assistant-stream (getf data :stream)))
                     (loop for member across timed
                           do (assembler-push assembler (getf member :chunk))))
                 (error (condition)
                   (error 'jsonl-generation-error
                          :message (format nil "seed ~(~a~) at index ~d has an invalid embedded stream" type index)
                          :cause condition)))
               ;; The original CONTINUES here: an attempt seed or an empty stream
               ;; skips this event, and every later assistant/message is still
               ;; replayed against its own embedded stream.
               (unless (or (eq type :assistant/attempt) (zerop (length timed)))
                 (let ((message (getf data :message)))
                   (let ((content (if (eq (getf data :interrupted) t)
                                      (assembler-interrupted-blocks assembler)
                                      (assembler-blocks assembler))))
                     (unless (deep-equal-json (getf message :content) content)
                       (error 'jsonl-generation-error
                              :message (format nil "seed assistant/message at index ~d content disagrees with its embedded stream"
                                               index))))
                   (unless (deep-equal-json (getf data :usage) (assembler-usage assembler))
                     (error 'jsonl-generation-error
                            :message (format nil "seed assistant/message at index ~d usage disagrees with its embedded stream"
                                             index)))
                   (unless (deep-equal-json (getf (getf message :source) :replay-state)
                                            (assembler-replay-state assembler))
                     (error 'jsonl-generation-error
                            :message (format nil "seed assistant/message at index ~d replay state disagrees with its embedded stream"
                                             index))))))))
  (values))

(defun %finish-current-generation-scan (scanner)
  "Finish SCANNER, refusing a tail that fell short of the bytes it consumed."
  (let* ((input-bytes (getf (session-log-scanner-checkpoint scanner) :input-bytes))
         (decoded (session-log-scanner-finish scanner)))
    (unless (eql (session-log-scan-committed-bytes decoded) input-bytes)
      (error 'jsonl-generation-error
             :message "current session generation has a torn physical tail"))
    decoded))

(defun %decode-zstd-current-generation (bytes)
  "Decode one complete current Zstandard generation, refusing a torn tail.

Unlike the recoverable read path, a torn final frame is refused outright here: an
isolated verifier validates a committed generation, and a crash tail means the
artifact was not committed whole."
  (let* ((scan (scan-zstd-frames bytes))
         (frames (zstd-frame-scan-frames scan)))
    (when (zerop (length frames))
      (error 'zstd-empty-log-error))
    (when (zstd-frame-scan-torn-start scan)
      (error 'jsonl-generation-error
             :message "current session generation has a torn physical tail"))
    (let ((decoder (make-zstd-frame-decoder)))
      (unwind-protect
           (let ((plaintexts (zstd-frame-decoder-decode decoder bytes frames)))
             (%assert-zstd-header-frame (aref plaintexts 0))
             (let ((scanner (make-session-log-scanner (aref plaintexts 0) :strict)))
               (loop for index from 1 below (length plaintexts)
                     do (session-log-scanner-write scanner (aref plaintexts index)))
               (%finish-current-generation-scan scanner)))
        (zstd-frame-decoder-close decoder)))))

(defun %decode-current-generation (bytes compression)
  "Decode one complete current generation's bytes, refusing a torn tail."
  (if (eq compression :zstd)
      (%decode-zstd-current-generation bytes)
      (let ((header-end (position +newline-byte+ bytes)))
        (when (null header-end)
          (error 'header-less-log-error))
        (let ((scanner (make-session-log-scanner (subseq bytes 0 (1+ header-end)) :strict)))
          (session-log-scanner-write scanner (subseq bytes (1+ header-end)))
          (%finish-current-generation-scan scanner)))))

(defun verify-jsonl-current-generation (path compression expected-id expected-event-count
                                        &optional expected-prefix)
  "Verify one staged or competing current generation.

With EXPECTED-PREFIX, check only that the target begins with the migrated bytes.
Otherwise decode and validate the whole generation, its identity, its event
count, and its embedded Assistant streams.  Answers
`(:identity I :bytes N :digest D)'."
  (let* ((before (%stat-identity path))
         (bytes (%read-octets path))
         (after (%stat-identity path)))
    (if expected-prefix
        (let ((prefix-bytes (getf expected-prefix :bytes)))
          (when (< (length bytes) prefix-bytes)
            (error 'jsonl-generation-error
                   :message "target bytes are shorter than the migrated generation"))
          (let ((digest (%digest-hex (subseq bytes 0 prefix-bytes))))
            (unless (string= digest (getf expected-prefix :digest))
              (error 'jsonl-generation-error
                     :message "target bytes do not begin with the migrated generation"))
            (list :identity after :bytes prefix-bytes :digest digest)))
        (progn
          (unless (string= (%identity-text before) (%identity-text after))
            (error 'jsonl-generation-error
                   :message "current session generation changed during verification"))
          (let ((generation (%decode-current-generation bytes compression)))
            (validate-stored-events (session-log-scan-meta generation)
                                    (session-log-scan-events generation)
                                    (list :kind "jsonl" :path path))
            (let ((meta (session-log-scan-meta generation))
                  (events (session-log-scan-events generation)))
              (unless (equal (getf meta :id) expected-id)
                (error 'jsonl-generation-error
                       :message (format nil "current session generation contains id ~s, expected ~s"
                                        (getf meta :id) expected-id)))
              (unless (= (length events) expected-event-count)
                (error 'jsonl-generation-error
                       :message (format nil "current session generation contains ~d events, expected ~d"
                                        (length events) expected-event-count)))
              (session-from-restore (getf meta :id) events meta
                                    (session-log-offset (session-log-scan-inherited-event-count generation))
                                    :detached
                                    :projections
                                    (make-projection-list
                                     (coerce +current-session-message-projections+ 'list)))
              (%assert-current-assistant-streams events)
              (list :identity after
                    :bytes (length bytes)
                    :digest (%digest-hex bytes))))))))

;;; ---------------------------------------------------------------------------
;;; Preparing one migration
;;; ---------------------------------------------------------------------------

(defun %assert-generation-paths (source-path source-version current-path current-version compression)
  "Refuse source and target paths that are not one Session directory's generations."
  (let ((expected-source (generation-log-filename source-version compression))
        (expected-current (generation-log-filename current-version compression)))
    (unless (string= (%basename source-path) expected-source)
      (error 'jsonl-generation-error
             :message (format nil "resolved JSONL source path must end with \"~a\": ~a"
                              expected-source source-path)))
    (unless (string= (%basename current-path) expected-current)
      (error 'jsonl-generation-error
             :message (format nil "current JSONL generation path must end with \"~a\": ~a"
                              expected-current current-path)))
    (unless (string= (%dirname source-path) (%dirname current-path))
      (error 'jsonl-generation-error
             :message "source and current JSONL generations must share one Session directory"))
    (log-suffix compression)))

(defun prepare-jsonl-migration (options)
  "Decode and migrate one historical generation without writing its successor.

OPTIONS is a plist: `:source-path', `:source-version', `:current-path',
`:compression', `:format', `:validate-historical-header' (a function or NIL),
and `:verify-current-file' (called at publication).  Answers a
JSONL-PREPARED-MIGRATION whose JSONL-MIGRATION-PUBLISH writes the successor."
  (let* ((source-path (getf options :source-path))
         (source-version (getf options :source-version))
         (current-path (getf options :current-path))
         (compression (getf options :compression))
         (format (getf options :format))
         (current-version (jsonl-generation-format-current-version format))
         (suffix (%assert-generation-paths source-path source-version current-path
                                           current-version compression)))
    (when (>= source-version current-version)
      (error 'jsonl-generation-error
             :message (format nil "migration preparation requires a historical source, got v~d"
                              source-version)))
    (let* ((source (read-stable-jsonl-file source-path))
           (artifact (handler-case
                         (%decode-streaming-migration (getf source :bytes) compression source-version
                                                      format (getf options :validate-historical-header))
                       (error (condition)
                         (if (and (jsonl-generation-format-unsupported-migration-error-p format)
                                  (funcall (jsonl-generation-format-unsupported-migration-error-p format)
                                           condition))
                             (error 'jsonl-generation-unsupported-migration-error
                                    :from-version source-version
                                    :reason condition)
                             (error condition))))))
      (unless (eql (getf (getf artifact :header) :version) current-version)
        (error 'jsonl-generation-error
               :message (format nil "format migration returned v~a, expected v~d"
                                (getf (getf artifact :header) :version) current-version)))
      (%make-jsonl-prepared-migration :options options
                                      :suffix suffix
                                      :artifact artifact
                                      :source-identity (getf source :identity)))))

;;; ---------------------------------------------------------------------------
;;; Publication
;;; ---------------------------------------------------------------------------

(defun %encode-migration (artifact format compression)
  "ARTIFACT's header record and event rows, encoded as one octet vector.

Under `:zstd' the header and the body are separate frames — the header frame so a
header-only reader costs one frame, a body frame only when there are events — which
is the container the read path expects."
  (let* ((header (funcall (jsonl-generation-format-encode-header format)
                          (getf artifact :header) (getf artifact :inherited-event-count)))
         (header-text (concatenate 'string
                                   (%stringify-json header "migrated session header")
                                   (string #\Newline)))
         (body-text (with-output-to-string (out)
                      (loop for event across (getf artifact :events)
                            do (write-string
                                (%stringify-json
                                 (funcall (jsonl-generation-format-encode-event format) event)
                                 (format nil "migrated Session event ~a" (getf event :seq)))
                                out)
                               (write-char #\Newline out)))))
    (if (eq compression :zstd)
        (let ((header-frame (compress-zstd-frame header-text)))
          (if (zerop (length (getf artifact :events)))
              header-frame
              (%concat-octets (list header-frame (compress-zstd-frame body-text)))))
        (%concat-octets (list (%octets header-text) (%octets body-text))))))

(defun %write-synced-temp (current-path suffix artifact format compression)
  "Write one synced stage in CURRENT-PATH's directory.

Answers `(:path P :bytes N :digest D)' or a condition; a failure removes the
stage so a retry starts clean."
  (let ((content (%encode-migration artifact format compression))
        (path (concatenate 'string
                           (%join-path (%dirname current-path)
                                       (format nil "session.migration.~a~a.tmp"
                                               (%random-hex 8) suffix)))))
    (unless (%write-octets-exclusive path content)
      (error 'jsonl-generation-error
             :message (format nil "cannot exclusively create migration stage \"~a\"" path)))
    (handler-case
        (progn
          (%sync-file path)
          (list :path path :bytes (length content) :digest (%digest-hex content)))
      (error (condition)
        (%unlink-careless path)
        (error condition)))))

(defun %remove-temporary (path primary-failure)
  "Remove PATH, joining a cleanup failure with PRIMARY-FAILURE."
  (let ((cleanup-failure
          (handler-case (progn (sb-posix:unlink path) nil)
            (sb-posix:syscall-error (cleanup)
              (unless (= (sb-posix:syscall-errno cleanup) sb-posix:enoent)
                cleanup)))))
    (when cleanup-failure
      (error 'jsonl-aggregate-error
             :message (format nil "failed to clean migration temporary \"~a\" after an earlier failure" path)
             :errors (list primary-failure
                           (make-condition 'jsonl-filesystem-error
                                           :errno (sb-posix:syscall-errno cleanup-failure)
                                           :path path
                                           :message (%errno-name (sb-posix:syscall-errno cleanup-failure)))))))
  (values))

(defun %publish-current-exclusive (staged current-path)
  "Hard-link STAGED to CURRENT-PATH, answering T, or NIL when it already exists."
  (handler-case
      (progn
        (%link staged current-path)
        (%sync-directory (%dirname current-path))
        t)
    (jsonl-filesystem-error (condition)
      (if (= (jsonl-filesystem-error-errno condition) sb-posix:eexist)
          nil
          (error condition)))))

(defun %inspect-expected-current (current-path inspect)
  "Check CURRENT-PATH is a canonical regular file, then call INSPECT.

A noncanonical directory entry, a symbolic link, or a non-regular file is a
target conflict; a filesystem errno passes through."
  (handler-case
      (let* ((directory (%dirname current-path))
             (expected (%basename current-path))
             (names (%list-directory directory)))
        (unless (member expected names :test #'string=)
          (let ((noncanonical (find expected names :test #'string-equal)))
            (when noncanonical
              (error 'jsonl-generation-error
                     :message (format nil "target resolves to noncanonical directory entry \"~a\""
                                      noncanonical)))))
        (let ((type (%lstat-type current-path)))
          (unless (eq type :file)
            (error 'jsonl-generation-error
                   :message (format nil "target is a ~a"
                                    (if (eq type :symlink) "symbolic link" "non-regular file")))))
        (funcall inspect))
    (jsonl-filesystem-error (condition) (error condition))
    (error (condition)
      (error 'jsonl-generation-target-conflict-error
             :path current-path
             :reason condition))))

(defun %publish-prepared-migration (options suffix artifact source-identity)
  "Encode, verify, and exclusively publish one prepared generation."
  (let* ((source-path (getf options :source-path))
         (current-path (getf options :current-path))
         (compression (getf options :compression))
         (format (getf options :format))
         (verify-current-file (getf options :verify-current-file))
         (event-count (length (getf artifact :events)))
         (id (getf (getf artifact :header) :id))
         (staged (%write-synced-temp current-path suffix artifact format compression))
         (stage-path (getf staged :path))
         (cleared nil))
    (flet ((discard ()
             (when (and stage-path (not cleared))
               (setf cleared t)
               (%unlink-careless stage-path))))
      (handler-case
          (let ((verified (funcall verify-current-file stage-path compression id event-count)))
            (unless (and (= (getf verified :bytes) (getf staged :bytes))
                         (string= (getf verified :digest) (getf staged :digest)))
              (error 'jsonl-generation-error
                     :message "staged session generation changed during verification"))
            (let ((before (%stat-identity source-path)))
              (unless (string= (%identity-text before) (%identity-text source-identity))
                (error 'jsonl-generation-source-changed-error :path source-path)))
            (if (%publish-current-exclusive stage-path current-path)
                (progn
                  (discard)
                  (%stat-identity current-path))
                (let ((winner (%inspect-expected-current
                               current-path
                               (lambda ()
                                 (let ((candidate (funcall verify-current-file
                                                           current-path compression id event-count
                                                           staged)))
                                   (unless (and (= (getf candidate :bytes) (getf staged :bytes))
                                                (string= (getf candidate :digest) (getf staged :digest)))
                                     (error 'jsonl-generation-error
                                            :message "target bytes differ from the migrated generation"))
                                   candidate)))))
                  (discard)
                  (getf winner :identity))))
        (error (condition)
          (when (and stage-path (not cleared))
            (%remove-temporary stage-path condition)
            (setf cleared t))
          (error condition))))))

(defun jsonl-migration-publish (prepared)
  "Publish PREPARED once, sharing its success or failure with later callers."
  (let ((publication (jsonl-prepared-migration-publication prepared)))
    (cond
      ((null publication)
       (handler-case
           (setf publication
                 (list :ok (%publish-prepared-migration (jsonl-prepared-migration-options prepared)
                                                        (jsonl-prepared-migration-suffix prepared)
                                                        (jsonl-prepared-migration-artifact prepared)
                                                        (jsonl-prepared-migration-source-identity prepared))))
         (error (condition)
           (setf publication (list :failed condition))))
       (setf (jsonl-prepared-migration-publication prepared) publication)
       (if (eq (first publication) :failed)
           (error (second publication))
           (second publication)))
      ((eq (first publication) :ok) (second publication))
      (t (error (second publication))))))

;;; ---------------------------------------------------------------------------
;;; Directory-entry classification the backend reads
;;; ---------------------------------------------------------------------------

(defun jsonl-directory-entry-type (path)
  "One of `:file', `:directory', `:symlink', `:other', or NIL when PATH is absent."
  (if (probe-file path)
      (%lstat-type path)
      nil))
