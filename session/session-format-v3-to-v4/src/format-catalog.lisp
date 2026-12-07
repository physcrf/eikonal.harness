;;;; catalog.lisp --- physical dispatch and the single-pass restore
;;;;
;;;; Port of packages/session/session-format/src/catalog.ts.
;;;;
;;;; The half a persistence backend holds: one frozen codec per supported
;;;; version, one adjacent migration per version pair, the installed format's
;;;; record encoder, and the caller's own artifact validators.  A header is
;;;; classified without reading a row; a body is restored by pushing each parsed
;;;; physical row through one decoder and one chain of stateful stages, and the
;;;; answer is a current artifact the caller decides whether and how to publish.
;;;;
;;;; Two rules decide most of what follows.  Validation happens once, at FINISH,
;;;; on the whole artifact — never row by row — so a restore that is abandoned
;;;; halfway has validated nothing and published nothing.  And a restorer
;;;; failure is classified by what the restore was told to expect: with
;;;; `:validation :current' the artifact must satisfy the installed format, so a
;;;; failure is the caller's own and is re-signalled; with `:validation
;;;; :transformed' the artifact came out of a migration, so a failure means the
;;;; migration produced something this build will not accept and is reported as
;;;; unsupported, with the original failure in CAUSE.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The two restore classes are one structure
;;;;     `CurrentSessionFormatRestore' and `MigratingSessionFormatRestore' differ
;;;;     in one thing: whether a compiled stream sits between the row decoder and
;;;;     the collector.  Here that is the MIGRATION slot, NIL for the first, and
;;;;     DECODE-ROW hands the decoder the stream when there is one — the
;;;;     original's `this' as a context is exactly the stream, because its
;;;;     `emitEvent' forwards to it unchanged.
;;;;   The options are a plist and a lambda list
;;;;     `{recovery, validation}' is a plist here, and the catalog options are
;;;;     keyword arguments rather than one object a caller spreads into the chain
;;;;     constructor: a Common Lisp caller names what it passes.
;;;;   Nothing is frozen
;;;;     The original freezes its catalog and every descriptor it returns,
;;;;     because a backend hands the same object to several readers.  A structure
;;;;     is this port's own, and DEEP-FREEZE is the identity here; the contract
;;;;     survives as the docstring of what a caller must not write to.
;;;;   A restorer failure is classified without a subtype test
;;;;     The original writes `error instanceof SessionFormatUnsupportedMigration
;;;;     Error' first and the `:current' test second; here the condition is
;;;;     examined with TYPEP in that order inside one handler, so the two clauses
;;;;     cannot depend on how a HANDLER-CASE's clauses are searched.

(in-package #:eikonal.harness.session.session-format)

;;; ---------------------------------------------------------------------------
;;; Construction
;;; ---------------------------------------------------------------------------

(defun create-session-format-catalog (&key current-version migrations restore-current-header
                                           codecs current-encoder restore-current
                                           restore-transformed-current)
  "Compile a build-static physical codec and adjacent migration catalog.

One codec per version from zero to CURRENT-VERSION is required: a gap would be a
version this build cannot read at all, and a codec beyond the current version
would be one it can never reach.  Both are refused here rather than at the first
restore.

RESTORE-CURRENT validates a current artifact and RESTORE-TRANSFORMED-CURRENT one
a migration produced; both are called as (FUNCALL … ARTIFACT) and must answer the
artifact they validated.  See the file header for what a failure of each means."
  (let* ((chain (create-session-format-chain :current-version current-version
                                             :migrations migrations
                                             :restore-current-header restore-current-header))
         (current (session-format-chain-current-version chain))
         (table (make-hash-table :test #'eql)))
    (dolist (codec codecs)
      (let ((version (session-format-version (session-format-codec-version codec)
                                             "Session format codec version")))
        (when (gethash version table)
          (error 'session-format-error
                 :message (format nil "Session format codec v~d is duplicated" version)))
        (setf (gethash version table) (copy-session-format-codec codec))))
    (loop for version from 0 to current
          do (unless (gethash version table)
               (error 'session-format-error
                      :message (format nil "Session format codec v~d is missing" version))))
    (unless (= (hash-table-count table) (1+ current))
      (let ((invalid (loop for version being the hash-keys of table
                           when (> version current) return version)))
        (error 'session-format-error
               :message (format nil "Session format codec v~d is newer than current v~d"
                                invalid current))))
    (%make-session-format-catalog :chain chain
                                  :codecs table
                                  :current-encoder current-encoder
                                  :restore-current restore-current
                                  :restore-transformed-current restore-transformed-current)))

(defun session-format-catalog-current-version (catalog)
  "The version every supported header migrates to, and the only one written."
  (session-format-chain-current-version (session-format-catalog-chain catalog)))

(defun %artifact-codec (catalog stored-version)
  "The codec for STORED-VERSION, or an unsupported refusal.

Every version from zero to the current one has exactly one codec, so the second
refusal is unreachable through this catalog; it is kept because it is the stated
contract, the same way the original keeps its `v8 ignore' branch."
  (let ((current (session-format-catalog-current-version catalog)))
    (when (> stored-version current)
      (error 'session-format-unsupported-migration-error
             :message (format nil "stored Session uses newer format v~d; this build writes v~d"
                              stored-version current)))
    (or (gethash stored-version (session-format-catalog-codecs catalog))
        (error 'session-format-unsupported-migration-error
               :message (format nil "this build has no Session format codec for v~d"
                                stored-version)))))

;;; ---------------------------------------------------------------------------
;;; Header-only classification
;;; ---------------------------------------------------------------------------

(defun %malformed (target-version condition &optional stored-version)
  "One `malformed' classification for CONDITION.

STORED-VERSION is stated only when the header yielded one before it failed: a
header that is not an object at all has no version to report, and a fabricated
zero would name a generation that was never read."
  (deep-freeze
   (append (list :status :malformed)
           (when stored-version (list :stored-version stored-version))
           (list :target-version target-version
                 :reason (%detail condition)))))

(defun %unsupported (stored-version target-version reason)
  "One `unsupported' classification with REASON.

The log is intact and this build simply cannot interpret it, so the reason says
which version was stored and what this build writes instead — never that the
artifact is damaged."
  (deep-freeze
   (list :status :unsupported
         :stored-version stored-version
         :target-version target-version
         :reason reason)))

(defun %classify-stored-header (catalog stored-version header-value)
  "The read result for a header whose stored version was already read.

Every failure below is one of two kinds, and the kind decides the status: a
policy that refuses the artifact is `:unsupported', and anything this build
cannot make sense of is `:malformed'."
  (let* ((current (session-format-catalog-current-version catalog))
         (codec (gethash stored-version (session-format-catalog-codecs catalog))))
    (cond
      ((> stored-version current)
       (%unsupported stored-version current
                     (format nil "stored Session uses newer format v~d; this build writes v~d"
                             stored-version current)))
      ;; Unreachable through this catalog, which requires one codec per version
      ;; up to the current one; kept because it is the stated contract.
      ((null codec)
       (%unsupported stored-version current
                     (format nil "this build has no Session format codec for v~d"
                             stored-version)))
      (t
       (handler-case
           (let* ((decoded (snapshot-session-format-header
                            (funcall (session-format-codec-decode-header codec) header-value)
                            (format nil "format v~d header" stored-version)))
                  (header (session-format-chain-migrate-header
                           (session-format-catalog-chain catalog) decoded)))
             (deep-freeze
              (list :status (if (eql stored-version current) :current :migration-required)
                    :stored-version stored-version
                    :target-version current
                    :header header)))
         (error (condition)
           (if (typep condition 'session-format-unsupported-migration-error)
               (%unsupported stored-version current (session-format-error-message condition))
               (%malformed current condition stored-version))))))))

(defun session-format-catalog-read-header (catalog header-value)
  "Classify and translate one header without reading any event row.

The answer is `:current', `:migration-required', `:unsupported', or `:malformed',
with the stored version, the target version, and either the latest logical header
or the reason it could not be produced.  A migrated header that a policy refuses
is `:unsupported' rather than `:malformed': the log is intact and another build
may read it, and the difference is what a user is told to do about it.

Only the version read is attempted here.  Everything after it is done in
%CLASSIFY-STORED-HEADER, whose own failure classification must not be confused
with a header that never yielded a version at all."
  (let ((current (session-format-catalog-current-version catalog))
        (stored-version nil)
        (failure nil))
    (handler-case (setf stored-version (inspect-session-format-version header-value))
      (error (condition) (setf failure condition)))
    (if failure
        (%malformed current failure)
        (%classify-stored-header catalog stored-version header-value))))

;;; ---------------------------------------------------------------------------
;;; Restores
;;; ---------------------------------------------------------------------------

(defun session-format-catalog-create-restore (catalog header-value options)
  "Create one single-pass physical-row restore into current logical events.

OPTIONS is `(:recovery :strict|:recoverable :validation :transformed|:current)'.
The recovery policy is the codec's, which is the only layer that knows what a
damaged row looks like; the validation policy is this catalog's, and it selects
the artifact validator applied at FINISH.

A source already at the current version gets no migration at all, and its
validation is the codec's alone under `:validation :transformed' — an artifact
this build wrote needs no second opinion about being current."
  (let* ((stored-version (inspect-session-format-version header-value))
         (codec (%artifact-codec catalog stored-version))
         (decoder (funcall (session-format-codec-create-decoder codec)
                           header-value (getf options :recovery)))
         (source-cut (session-format-artifact-decoder-header-inherited-event-count decoder))
         (collector (make-session-format-event-collector))
         (validation (getf options :validation))
         (current (session-format-catalog-current-version catalog))
         (current-validator (if (eq validation :current)
                                (session-format-catalog-restore-current catalog)
                                #'identity)))
    (if (eql stored-version current)
        (%make-session-format-restore
         :header (session-format-artifact-decoder-header decoder)
         :decoder decoder
         :source-inherited-event-count source-cut
         :collector collector
         :migration nil
         :restore-artifact current-validator
         :validation validation
         :source-version stored-version
         :current-version current)
        (let ((migration (session-format-chain-create-stream
                          (session-format-catalog-chain catalog)
                          (session-format-artifact-decoder-header decoder)
                          source-cut
                          collector)))
          (%make-session-format-restore
           :header (session-format-migration-stream-header migration)
           :decoder decoder
           :source-inherited-event-count source-cut
           :collector collector
           :migration migration
           :restore-artifact (if (eq validation :current)
                                 current-validator
                                 (session-format-catalog-restore-transformed-current catalog))
           :validation validation
           :source-version stored-version
           :current-version current)))))

(defun session-format-restore-decode-row (restore row-value)
  "Decode one physical row, in file order, and settle its events synchronously.

ROW-VALUE is one caller-parsed row.  A row may emit several events, one compact
run, or nothing at all, and what it emits reaches the next stage before this
returns — which is what keeps a stage's state bounded."
  (funcall (session-format-artifact-decoder-decode-row (session-format-restore-decoder restore))
           row-value
           (or (session-format-restore-migration restore)
               (session-format-restore-collector restore)))
  nil)

(defun %finish-decoder (decoder sink source-inherited-event-count)
  "Finish DECODER and answer its inherited cut, which must not have moved.

A decoder that stated its cut before the body began has promised a number; a
different answer at EOF would leave a reader with a cut naming the wrong
position in the log it just read."
  (let ((inherited (funcall (session-format-artifact-decoder-finish decoder) sink)))
    (when (and source-inherited-event-count
               (not (eql inherited source-inherited-event-count)))
      (error 'session-format-error
             :message "streaming decoder changed its predeclared inherited cut"))
    inherited))

(defun %restore-current-version (artifact current-version)
  "Require ARTIFACT to be the current version and answer it.

A restorer that answers an older artifact would be published as current and read
as a different format by every later reader, so this is checked even though the
restorer is the caller's own code."
  (let ((version (getf (getf artifact :header) :version)))
    (unless (eql version current-version)
      (error 'session-format-error
             :message (format nil "current Session restorer returned v~a; expected v~d"
                              version current-version)))
    artifact))

(defun %restore-migrated-artifact (restore artifact)
  "Validate a migrated ARTIFACT, classifying a failure the way the restore was told to.

See the file header for the two readings.  An explicit unsupported refusal is
re-signalled as itself, because a restorer that already decided the artifact is
unsupported has said it better than a wrapper could."
  (handler-case
      (funcall (session-format-restore-restore-artifact restore) artifact)
    (error (condition)
      (cond
        ((typep condition 'session-format-unsupported-migration-error) (error condition))
        ((eq (session-format-restore-validation restore) :current) (error condition))
        (t (error 'session-format-unsupported-migration-error
                  :message (format nil "Session migration from v~d to v~d refuses the transformed artifact: ~a"
                                   (session-format-restore-source-version restore)
                                   (session-format-restore-current-version restore)
                                   (%detail condition))
                  :cause condition))))))

(defun session-format-restore-finish (restore)
  "Finish every decoder and migration stage and answer the current artifact.

The answer is a detached `(:header H :inherited-event-count N :events #(…))'
whose events are the collector's retained ones, in source order.  The decoder
finishes first, so its trailing rows settle through the chain before the chain
itself settles; the current-version check then applies to whatever the restorer
answered, not to what was assembled here."
  (let* ((decoder (session-format-restore-decoder restore))
         (collector (session-format-restore-collector restore))
         (migration (session-format-restore-migration restore))
         (current-version (session-format-restore-current-version restore))
         ;; The decoder answers the cut, not the restore's own record of what the
         ;; decoder promised: a format that derives its cut at EOF has no
         ;; predeclared one to answer with, and this is where its answer arrives.
         (inherited (%finish-decoder decoder
                                     (or migration collector)
                                     (session-format-restore-source-inherited-event-count restore))))
    (%restore-current-version
     (if (null migration)
         (funcall (session-format-restore-restore-artifact restore)
                  (list :header (session-format-restore-header restore)
                        :inherited-event-count inherited
                        :events (session-format-event-collector-values collector)))
         (%restore-migrated-artifact
          restore
          (list :header (session-format-restore-header restore)
                :inherited-event-count (session-format-migration-stream-finish migration)
                :events (session-format-event-collector-values collector))))
     current-version)))

;;; ---------------------------------------------------------------------------
;;; Encoding the installed format
;;; ---------------------------------------------------------------------------

(defun session-format-catalog-encode-current-header (catalog header inherited-event-count)
  "Encode one current physical header record.

Both the input and the encoder's answer are checked against the current version:
a caller that hands over a historical header, or a codec that answers one, would
otherwise write a record this build would refuse to read back."
  (let ((current (session-format-catalog-current-version catalog)))
    (unless (eql (inspect-session-format-version header) current)
      (error 'session-format-error
             :message (format nil "encodeCurrent requires Session format v~d" current)))
    (let ((encoded (funcall (session-format-current-encoder-encode-header
                             (session-format-catalog-current-encoder catalog))
                            header inherited-event-count)))
      (unless (eql (inspect-session-format-version encoded) current)
        (error 'session-format-error
               :message "current Session codec returned a non-current header"))
      encoded)))

(defun session-format-catalog-encode-current-event (catalog event)
  "Encode one current logical event as one physical record."
  (funcall (session-format-current-encoder-encode-event
            (session-format-catalog-current-encoder catalog))
           event))
