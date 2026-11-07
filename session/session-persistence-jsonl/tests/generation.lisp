;;;; generation.lisp --- the ported generation.spec.ts cases
;;;;
;;;; The whole-generation publication layer: decoding one historical artifact
;;;; through the catalog's migration chain, staging a synced successor, verifying
;;;; it, and publishing it beside its source with a no-clobber hard link.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Synchronous, both containers, no signals, no test seams
;;;;     Every case awaits its call directly; the compressed container is exercised
;;;;     here by 'handles-empty-incomplete-and-torn-zstandard-migration-sources'
;;;;     and case by case in `tests/zstd.lisp'; and the
;;;;     `createJsonlGenerationTestRuntime' overrides (failing fsyncs, a mocked
;;;;     `performance.now', a barrier hook, a mocked platform, a mocked link) have
;;;;     no counterpart, so a case that needs one is not ported.
;;;;
;;;; Not ported, with the reason:
;;;;   - 'refuses V2 messages without surface markers ...', 'refuses
;;;;     contradictory V2 tool error metadata ...', 'publishes canonical V3
;;;;     replacements and headers ...', 'returns migrated events while publication
;;;;     is still waiting for verification', the Windows no-overwrite case,
;;;;     the `streamed compressor/encoder failure' cases, and the `checks migration
;;;;     and verification identities exactly' case need either the llm
;;;;     assistant-message fixture, the streaming encoder, or a dependency seam
;;;;     this port does not carry.  The upstream case that pins the complete
;;;;     Assistant stream walk, 'keeps complete Assistant stream checks in
;;;;     current-generation verification', is replaced by
;;;;     `a-non-assistant-seed-does-not-stop-later-stream-checks', which drives
;;;;     `%ASSERT-CURRENT-ASSISTANT-STREAMS' directly and so needs no fixture.
;;;;   - 'handles header-only and torn-tail historical Zstandard generations',
;;;;     'rejects header-less raw and Zstandard sources and a non-independent
;;;;     Zstandard header frame', and 'rejects a complete Zstandard frame whose
;;;;     final JSONL record is torn' drive `ensureJsonlGenerationCurrent', a
;;;;     standalone generation walk this port has no entry point for; their
;;;;     subjects — an empty container, a header frame that is not exactly one
;;;;     line, a complete frame holding a torn record, and a torn tail — are
;;;;     covered here through `PREPARE-JSONL-MIGRATION' and in `tests/zstd.lisp'
;;;;     through the backend read path.
;;;;   - 'batches exact-threshold encoded rows ...', 'propagates a streamed
;;;;     compressor write failure ...', 'propagates a streamed encoder failure
;;;;     ...' exercise the removed streaming write path.
;;;;   - 'surfaces stage cleanup failure when a changed source discards an
;;;;     attempt', 'never overwrites a colliding exclusive stage name', the three
;;;;     `removes an exclusively created stage ...' cases, and the two
;;;;     `normalizes a non-Error stage failure' cases inject a filesystem or
;;;;     encode failure through the test runtime.
;;;;   - 'retains a POSIX publication after the directory sync fails' and 'retains
;;;;     a committed generation when its post-publication stat fails' inject an
;;;;     fsync/stat failure.
;;;;   - 'bounds a bracketed physical read and does not rerun migration after a
;;;;     publication race', 'accepts an identical regular hardlink target',
;;;;     'rejects a noncanonical case-insensitive collision ...', 'preserves
;;;;     ENOENT when an exclusive-publication winner disappears', 'does not
;;;;     reopen a target after exclusive publication', and 'leaves a crash-style
;;;;     staging file inert' drive filesystem races and stat-count assertions the
;;;;     port has no seam for; the winner path they share is covered below by
;;;;     'accepts-an-identical-publication-winner' and
;;;;     'rejects-different-target-bytes'.
;;;;   - 'awaits asynchronous historical-header validation before migration' and
;;;;     'publishes v3 beside an immutable suffixless v0 source' need an async
;;;;     validator and the released v0 fixture.

(in-package #:eikonal.harness.session.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun generation-format ()
  "The catalog's adapter, built exactly as the plugin builds it."
  (make-jsonl-generation-format
   :current-version (eikonal.harness.session.session-format:session-format-catalog-current-version
                     +session-format-catalog+)
   :create-restore (lambda (header)
                     (eikonal.harness.session.session-format:session-format-catalog-create-restore
                      +session-format-catalog+ header
                      (list :recovery :recoverable :validation :transformed)))
   :encode-header (lambda (header inherited-event-count)
                    (eikonal.harness.session.session-format:session-format-catalog-encode-current-header
                     +session-format-catalog+ header inherited-event-count))
   :encode-event (lambda (event)
                   (eikonal.harness.session.session-format:session-format-catalog-encode-current-event
                    +session-format-catalog+ event))
   :unsupported-migration-error-p
   (lambda (condition) (typep condition 'eikonal.harness.session.session-format:session-format-unsupported-migration-error))))

(defun v2-header (id)
  "One historical v2 header, the one V2-BYTES writes."
  (list :type :session :version 2 :id id :created-at 1000
        :cwd "/work" :is-seeded nil :delegation-depth 0))

(defun v2-bytes (id)
  "One historical v2 artifact's bytes."
  (json-seq (list (v2-header id) (turn-start 0) (turn-end 1))))

(defun v2-zstd-bytes (id body)
  "A compressed historical v2 artifact: HEADER's own frame, then BODY's bytes.

BODY is written verbatim after the header frame, so a caller can pass a complete
frame, a truncated one, or a frame whose payload stops short of a record boundary."
  (concatenate '(vector (unsigned-byte 8))
               (compress-zstd-frame (json-line (v2-header id)))
               body))

(defun migration-options (root id &key (source-version 2) (compression :none))
  "Prepare-options for ID's historical source under ROOT."
  (let ((dir (make-path root (encode-segment id))))
    (list :source-path (make-path dir (generation-log-filename source-version compression))
          :source-version source-version
          :current-path (make-path dir (generation-log-filename +session-format-version+
                                                               compression))
          :compression compression
          :format (generation-format)
          :verify-current-file #'verify-current-generation-in-worker)))

(defun prepare-source (root id &key (source-version 2))
  "Write ID's v2 source under ROOT and prepare it."
  (let ((options (migration-options root id :source-version source-version)))
    (write-octets (getf options :source-path) (v2-bytes id))
    (prepare-jsonl-migration options)))

;;; ---------------------------------------------------------------------------
;;; Publication
;;; ---------------------------------------------------------------------------

(test prepares-a-historical-generation-without-writing-its-successor
  (let* ((root (make-scratch-dir))
         (id "gen-prepare")
         (options (migration-options root id))
         (source-bytes (v2-bytes id)))
    (write-octets (getf options :source-path) source-bytes)
    (let ((prepared (prepare-jsonl-migration options)))
      (is (plusp (length (getf (jsonl-prepared-migration-artifact prepared) :events))))
      ;; The successor is not written until an explicit publish.
      (is (not (exists-p (getf options :current-path))))
      (jsonl-migration-publish prepared))
    (is (exists-p (getf options :current-path)))
    ;; The historical source is retained byte-for-byte.
    (is (equalp source-bytes (file-octets (getf options :source-path))))))

(test shares-one-publication-answer-across-calls
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-share")))
    (write-octets (getf options :source-path) (v2-bytes "gen-share"))
    (let ((prepared (prepare-jsonl-migration options)))
      (let ((first (jsonl-migration-publish prepared)))
        (is (equal (identity-text first) (identity-text (jsonl-migration-publish prepared))))))))

(test accepts-an-identical-publication-winner
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-winner")))
    (write-octets (getf options :source-path) (v2-bytes "gen-winner"))
    (let ((first (prepare-jsonl-migration options)))
      (jsonl-migration-publish first)
      ;; A second preparation publishes against the identical existing target,
      ;; which the exclusive link refuses and the verification then accepts.
      (let ((second (prepare-jsonl-migration options)))
        (is (null (signalled-condition (lambda () (jsonl-migration-publish second)))))))))

(test rejects-different-target-bytes
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-conflict")))
    (write-octets (getf options :source-path) (v2-bytes "gen-conflict"))
    (let ((first (prepare-jsonl-migration options)))
      (jsonl-migration-publish first)
      ;; Overwrite the published target with a valid generation of the same id
      ;; and event count but different bytes.
      (write-octets (getf options :current-path)
                    (json-seq (list (to-header-line (meta-header "gen-conflict" "/work"))
                                    (put-key (turn-start 0) :time 99)
                                    (turn-end 1))))
      (let ((second (prepare-jsonl-migration options)))
        (is (typep (signalled-condition (lambda () (jsonl-migration-publish second)))
                   'jsonl-generation-target-conflict-error))))))

(test fails-publication-without-rerunning-migration-when-the-source-changes
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-source-changed"))
         (source (getf options :source-path)))
    (write-octets source (v2-bytes "gen-source-changed"))
    (let ((prepared (prepare-jsonl-migration options)))
      ;; The source changes after its single decode pass, before publication.
      (write-octets source
                    (json-seq (list (list :type :session :version 2 :id "gen-source-changed"
                                          :created-at 1000 :cwd "/work" :is-seeded nil
                                          :delegation-depth 0)
                                     (turn-start 0)
                                     (turn-end 1)
                                     (turn-start 2)
                                     (turn-end 3))))
      (is (typep (signalled-condition (lambda () (jsonl-migration-publish prepared)))
                 'jsonl-generation-source-changed-error))
      ;; Publication did not run, so no successor was written.
      (is (not (exists-p (getf options :current-path)))))))

(test refuses-a-header-less-source-before-publication
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-header-less")))
    (write-text (getf options :source-path) "{\"type\":\"session\",\"version\":2}")
    (is (typep (signalled-condition (lambda () (prepare-jsonl-migration options)))
               'header-less-log-error))))

(test handles-empty-incomplete-and-torn-zstandard-migration-sources
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-zstd-empty" :compression :zstd)))
    ;; The artifact is present but holds no frame at all.
    (write-octets (getf options :source-path) (octets ""))
    (is (signalled-with "empty or header-less Zstandard session log"
                        (lambda () (prepare-jsonl-migration options)))))
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-zstd-incomplete" :compression :zstd)))
    ;; A complete frame whose payload stops short of a record boundary is a
    ;; corruption, where a frame cut off by EOF is a recoverable torn tail.
    (write-octets (getf options :source-path)
                  (v2-zstd-bytes "gen-zstd-incomplete"
                                 (compress-zstd-frame (json-stringify (turn-start 0)))))
    (is (signalled-with "complete frame contains a torn JSONL record"
                        (lambda () (prepare-jsonl-migration options)))))
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-zstd-torn" :compression :zstd))
         (body (compress-zstd-frame (concatenate '(vector (unsigned-byte 8))
                                                 (json-line (turn-start 0))
                                                 (json-line (turn-end 1))))))
    ;; The body frame loses its trailing checksum bytes, so the whole payload is
    ;; still decodable and both complete records migrate.
    (write-octets (getf options :source-path)
                  (v2-zstd-bytes "gen-zstd-torn" (subseq body 0 (- (length body) 3))))
    (let ((prepared (prepare-jsonl-migration options)))
      (is (same #(0 1)
                (map 'vector (lambda (event) (getf event :seq))
                     (getf (jsonl-prepared-migration-artifact prepared) :events))))
      (jsonl-migration-publish prepared)
      (is (exists-p (getf options :current-path)))))
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-zstd-empty-tail" :compression :zstd))
         (body (compress-zstd-frame (concatenate '(vector (unsigned-byte 8))
                                                 (json-line (turn-start 0))
                                                 (json-line (turn-end 1))))))
    ;; A tail cut inside the frame header recovers no plaintext at all, so the
    ;; header-only source migrates as an empty event list.
    (write-octets (getf options :source-path)
                  (v2-zstd-bytes "gen-zstd-empty-tail" (subseq body 0 8)))
    (let ((prepared (prepare-jsonl-migration options)))
      (is (zerop (length (getf (jsonl-prepared-migration-artifact prepared) :events))))
      (jsonl-migration-publish prepared)
      (is (exists-p (getf options :current-path))))))

(test rejects-a-resolver-header-version-disagreement
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-skew")))
    ;; A v2 filename whose header claims v1.
    (write-octets (getf options :source-path)
                  (json-seq (list (list :type :session :version 1 :id "gen-skew" :created-at 1000
                                        :cwd "/work" :is-seeded nil :delegation-depth 0))))
    (is (signalled-with "resolved JSONL source filename identifies v2, but its header identifies v1"
                        (lambda () (prepare-jsonl-migration options))))))

(test rejects-a-malformed-version-discriminator
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-bad-version")))
    (dolist (value (list nil "2" 1.5d0))
      (write-octets (getf options :source-path)
                    (json-seq (list (append (list :type :session :id "gen-bad-version" :created-at 1)
                                            (when value (list :version value))))))
      (is (signalled-with "header version is not a non-negative safe integer"
                          (lambda () (prepare-jsonl-migration options)))))))

(test validates-canonical-generation-filenames-and-one-shared-directory
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-paths"))
         (dir (path-dirname (getf options :source-path))))
    ;; A noncanonical source name is refused before anything is read.
    (let ((bad (put-key options :source-path (make-path dir "session.jsonl"))))
      (write-octets (getf bad :source-path) (v2-bytes "gen-paths"))
      (is (signalled-with "resolved JSONL source path must end with"
                          (lambda () (prepare-jsonl-migration bad)))))
    ;; Source and target must share one directory.
    (let ((bad (put-key options :current-path
                        (make-path (make-path root "elsewhere")
                                   (generation-log-filename +session-format-version+ :none)))))
      (write-octets (getf options :source-path) (v2-bytes "gen-paths"))
      (is (signalled-with "must share one Session directory"
                          (lambda () (prepare-jsonl-migration bad)))))))

(test drops-a-byte-torn-raw-suffix-without-altering-the-source
  (let* ((root (make-scratch-dir))
         (options (migration-options root "gen-torn"))
         (source (getf options :source-path))
         (bytes (v2-bytes "gen-torn")))
    (write-octets source bytes)
    ;; A torn fragment with no trailing newline is dropped, not decoded.
    (write-text source "{\"type\":\"turn/start\",\"seq\":2,\"ti" :append t)
    (let ((torn (file-octets source)))
      (let ((prepared (prepare-jsonl-migration options)))
        (is (= 2 (length (getf (jsonl-prepared-migration-artifact prepared) :events))))
        (jsonl-migration-publish prepared))
      ;; The historical source, including its torn suffix, is untouched.
      (is (equalp torn (file-octets source))))))

(test verifies-exact-current-identity-completeness-and-event-count
  (let* ((root (make-scratch-dir))
         (path (make-path root "session.v3.jsonl")))
    (write-octets path (json-seq (list (to-header-line (meta-header "gen-verify" "/work"))
                                       (turn-start 0) (turn-end 1))))
    (is (not (signals-p (lambda () (verify-jsonl-current-generation path :none "gen-verify" 2)))))
    (is (signalled-with "contains id" (lambda () (verify-jsonl-current-generation path :none "other" 2))))
    (is (signalled-with "contains 2 events, expected 5"
                        (lambda () (verify-jsonl-current-generation path :none "gen-verify" 5))))
    ;; A torn tail is refused by the completeness check.
    (write-text path "{\"type\":\"turn/start\",\"seq\":2,\"ti" :append t)
    (is (signalled-with "torn physical tail"
                        (lambda () (verify-jsonl-current-generation path :none "gen-verify" 2))))))

;;; ---------------------------------------------------------------------------
;;; The embedded-stream walk
;;; ---------------------------------------------------------------------------

(test a-non-assistant-seed-does-not-stop-later-stream-checks
  ;; The original CONTINUES past an `assistant/attempt' seed or an empty stream.
  ;; A LOOP RETURN here left the whole walk instead, so every later
  ;; `assistant/message' went unchecked against its own embedded stream.
  (let ((events (vector (list :type :assistant/attempt
                              :data (list :stream #()))
                        (list :type :assistant/message
                              :data (list :stream "bogus"
                                          :message (list :content #()))))))
    (is (signalled-with "has an invalid embedded stream"
                        (lambda ()
                          (eikonal.harness.session.session-persistence-jsonl::%assert-current-assistant-streams
                           events))))))
