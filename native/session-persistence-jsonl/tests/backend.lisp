;;;; backend.lisp --- the ported backend blocks of jsonl.spec.ts
;;;;
;;;; Phase A ported the `format helpers' and `scanLog unit' blocks.  This file
;;;; ports the blocks it deferred and listed in `tests/format.lisp': the
;;;; `stored-format refusals', `immutable format generations', `durability and
;;;; crash semantics', and `edge cases' describes, plus the two
;;;; `nested v3 Assistant streams' backend cases, driving the plugin
;;;; `jsonl-session-persistence' over a scratch root.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Synchronous, plaintext fixtures, no signals
;;;;     Every case that awaits a promise calls it directly; every case here
;;;;     builds its fixture in the uncompressed container (the `:zstd' container
;;;;     is exercised in full by `tests/zstd.lisp'), and every `AbortSignal' case
;;;;     is dropped with the option this port carries but never reads.
;;;;   Fixture logs are built from the simple turn events
;;;;     The original uses `oneTurnLog()' from the shared contract suite (whose
;;;;     assistant message carries an llm stream).  This file's `backend-log'
;;;;     uses a turn start/end pair, which the v3 decoder and the v3 relationship
;;;;     walk both accept; the cases that need the assistant stream vocabulary
;;;;     are deferred, listed at the bottom.
;;;;
;;;; Not ported from these blocks, with the reason:
;;;;   - `an unchanged cold log parses once across an observe-then-resume handoff',
;;;;     `a foreign write misses the memo through the revision guard', and
;;;;     `the cold-log memo keeps only the handoff window ...' count physical
;;;;     reads through a `readFile' module mock; the memo behavior is unchanged
;;;;     but not observable without that instrumentation.
;;;;   - `a handle read retries once when the file revision changes during the
;;;;     read' and `a continuously churning revision yields the committed
;;;;     prefix ...' inject stat churn through a module mock.
;;;;   - `a failed appendLines truncates partial bytes ...' and `reports both the
;;;;     append failure and a failed rollback' force an fsync failure through a
;;;;     `FileHandle.prototype.sync' mock; there is no seam here to fail one
;;;;     fsync, and the rollback path is exercised only by a real I/O fault.
;;;;   - `serves a read open through the full log read when the header-only read
;;;;     races a writer' mocks `stat'; `service flush skips a write claim whose
;;;;     handle is still opening' and `close drains a routed event that arrives
;;;;     while it waits for an in-flight append' gate an in-flight await, which a
;;;;     synchronous call cannot overlap.
;;;;   - `rejects pre-aborted operations with the exact cancellation reason' needs
;;;;     an `AbortSignal'.
;;;;   - `accepts well-formed JSON values (null, booleans, nested arrays/objects)'
;;;;     and the two `nested v3 Assistant streams' cases need the llm message
;;;;     vocabulary the ported fixtures do not carry; the `eventLines' decode half
;;;;     named in `tests/format.lisp' is the same gap.
;;;;   - the remaining `immutable format generations' cases build released v0/v1
;;;;     fixtures (`releasedV1OneTurnLog', the frozen pre-step V0 fixture) whose
;;;;     `seedLength'/'request/header' shapes the ported turn fixtures do not
;;;;     reproduce; the generation layer's own migration coverage lives in
;;;;     `tests/generation.lisp'.

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; Backend fixtures
;;; ---------------------------------------------------------------------------

(defstruct backend-fixture root ctx fiber backend)

(define-hosted-service jsonl-session-persistence (host config)
  :context host
  :configuration (make-jsonl-session-persistence-config config))

(defun mount-jsonl (&key (compression :none) root)
  "Mount the native backend over a fresh (or given) scratch root and resolve the seam.

The row's native shape is the fixture: the compatibility adapter constructs the
hosted service from `:CONFIG', provides the instance under
+SESSION-PERSISTENCE-SERVICE-NAME+ — the key a consumer resolves — and HOST-SERVICE
reads it back the way the tree's consumers do.  Answers the fixture whose BACKEND
is the resolved seam object."
  (let* ((root (or root (make-scratch-dir)))
         (ctx (host:make-context))
         (config (list :root root :compression compression))
         (fiber (host:context-mount-bundle ctx (list :jsonl-session-persistence) :provide (list (cons :jsonl-session-persistence
                                            +session-persistence-service-name+)) :config config)))
    (when (eq :failed (host:fiber-state fiber))
      (host:fiber-await fiber))
    (make-backend-fixture :root root :ctx ctx :fiber fiber
                          :backend (host-service ctx +session-persistence-service-name+))))

(defun fixture-dispose (fixture)
  "Dispose the fixture's fiber, running its effects (open-handle teardown)."
  (host:fiber-dispose (backend-fixture-fiber fixture)))

(defun backend-log ()
  "A minimal accepted log: one completed turn."
  (vector (turn-start 0) (turn-end 1)))

(defun backend-second-turn (&optional (start 2))
  "A contiguous batch continuing `BACKEND-LOG'."
  (vector (turn-start start) (turn-end (1+ start))))

(defun raw-path (root cwd id)
  "The current-generation artifact path for ID."
  (log-path root cwd id :none))

(defun write-log (backend header events)
  "Create, append, and close one whole log."
  (let ((handle (session-persistence-create backend header)))
    (session-handle-append handle events)
    (session-handle-close handle)))

(defun read-events-of (backend id)
  "Open ID read, read the whole log, and close."
  (let ((handle (session-persistence-open backend id :read)))
    (unwind-protect
         (session-handle-read-result-events (session-handle-read handle))
      (session-handle-close handle))))

(defun file-octets (path)
  "PATH's whole bytes."
  (with-open-file (stream path :direction :input :element-type '(unsigned-byte 8))
    (let ((buffer (make-array (file-length stream) :element-type '(unsigned-byte 8))))
      (read-sequence buffer stream)
      buffer)))

(defun file-text (path)
  "PATH's whole text."
  (sb-ext:octets-to-string (file-octets path) :external-format :utf-8))

(defun write-text (path text &key append)
  "Write TEXT — a string or an octet vector — to PATH, replacing or appending."
  (ensure-dir-tree (directory-namestring path) #o700)
  (if (stringp text)
      (with-open-file (stream path :direction :output
                                   :if-exists (if append :append :supersede)
                                   :if-does-not-exist :create
                                   :element-type 'character
                                   :external-format :utf-8)
        (write-string text stream))
      (with-open-file (stream path :direction :output
                                   :if-exists (if append :append :supersede)
                                   :if-does-not-exist :create
                                   :element-type '(unsigned-byte 8))
        (write-sequence text stream)))
  (values))

(defun write-octets (path octets &key append)
  "Write OCTETS to PATH, replacing or appending."
  (write-text path octets :append append))

(defun rewrite-header (path change)
  "Rewrite PATH's header line, applying CHANGE to its interned plist."
  (let* ((lines (uiop:split-string (file-text path) :separator '(#\Newline)))
         (header (eikonal.harness.native.session-persistence-jsonl::%intern-json
                  (json-parse (first lines)))))
    (funcall change header)
    (let ((rest (rest lines)))
      (with-open-file (stream path :direction :output :if-exists :supersede
                                   :if-does-not-exist :create
                                   :element-type 'character :external-format :utf-8)
        (write-string (json-stringify header) stream)
        (write-char #\Newline stream)
        (dolist (line rest)
          (when (plusp (length line))
            (write-string line stream)
            (write-char #\Newline stream))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; stored-format refusals
;;; ---------------------------------------------------------------------------

(test propagates-a-non-format-header-failure-from-stat-and-list
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    ;; Only foreign-version refusals are enriched or skipped; a retired policy
    ;; field stays fail-loud on both paths.
    (write-text (raw-path root "/work" "retired-policy-header")
                (concatenate 'string
                             (json-stringify (list :type :session :version +session-format-version+
                                                   :id "retired-policy-header" :created-at 1
                                                   :delegation-depth 0 :sandbox-mode "strict"))
                             (string #\Newline)))
    (is (signalled-with "retired policy baseline fields"
                        (lambda () (session-persistence-stat backend "retired-policy-header"))))
    (is (signalled-with "retired policy baseline fields"
                        (lambda () (session-persistence-list backend))))
    (fixture-dispose f)))

(test refuses-a-structurally-foreign-future-header-as-unsupported
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (path (generation-log-path root "/work" "future-shape" 42 :none)))
    (write-text path (concatenate 'string
                                  (json-stringify (list :type :session :version 42 :id "future-shape"
                                                        :future-only t))
                                  (string #\Newline) "{\"future\":\"row\"}" (string #\Newline)))
    (dolist (access '(:read :write))
      (let ((failure (signalled-condition (lambda () (session-persistence-open backend "future-shape" access)))))
        (is (typep failure 'session-format-unsupported-error))
        (is (search "written by a newer harness" (princ-to-string failure)))
        (is (search "upgrade the harness" (princ-to-string failure)))
        (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure)))))
    ;; Listing skips the unreadable header rather than failing the whole root.
    (is (same #() (session-persistence-list backend)))
    (fixture-dispose f)))

(test classifies-an-unparsable-future-generation-header-as-corruption
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (write-text (generation-log-path root "/work" "future-malformed" 42 :none)
                (concatenate 'string "{not-json}" (string #\Newline)))
    (is (typep (signalled-condition (lambda () (session-persistence-open backend "future-malformed" :read)))
               'session-persistence-corruption-error))
    (fixture-dispose f)))

(test refuses-a-well-shaped-newer-version-header-at-read-open
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (path (generation-log-path root "/work" "future-version" 42 :none)))
    (write-text path (concatenate 'string
                                  (json-stringify (list :type :session :version 42 :id "future-version"
                                                        :created-at 1 :cwd "/work" :delegation-depth 0))
                                  (string #\Newline)))
    (let ((failure (signalled-condition (lambda () (session-persistence-open backend "future-version" :read)))))
      (is (typep failure 'session-format-unsupported-error))
      (is (search "upgrade the harness" (princ-to-string failure)))
      (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure))))
    (fixture-dispose f)))

(test keeps-a-non-object-header-line-a-corruption
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (path (raw-path root "/work" "scalar-header")))
    (write-text path (concatenate 'string "42" (string #\Newline)))
    (let ((failure (signalled-condition (lambda () (session-persistence-open backend "scalar-header" :read)))))
      (is (typep failure 'session-persistence-corruption-error))
      (is (search "first line is not a JSON object" (princ-to-string failure)))
      (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure))))
    (fixture-dispose f)))

(test classifies-invalid-json-and-missing-newline-current-logs-as-corruption
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (dolist (case (list (list "invalid-json" (concatenate 'string "not json" (string #\Newline)) "not valid JSON")
                        (list "missing-header-newline" "{\"type\":\"session\"}" "header-less session log")))
      (destructuring-bind (id content reason) case
        (let ((path (raw-path root "/work" id)))
          (write-text path content)
          (let ((failure (signalled-condition (lambda () (session-persistence-open backend id :read)))))
            (is (typep failure 'session-persistence-corruption-error))
            (is (search reason (princ-to-string failure)))
            (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure)))))))
    (fixture-dispose f)))

(test names-a-foreign-version-header-by-its-stringified-non-string-id
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (write-text (generation-log-path root "/work" "numeric-id" 42 :none)
                (concatenate 'string (json-stringify (list :type :session :version 42 :id 123))
                             (string #\Newline)))
    (let ((failure (signalled-condition (lambda () (session-persistence-open backend "numeric-id" :read)))))
      (is (typep failure 'session-format-unsupported-error))
      (is (search "session \"123\" uses log format v42" (princ-to-string failure))))
    (fixture-dispose f)))

(test points-a-future-generation-refusal-at-the-selected-raw-log-path
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "newer-format" "/work"))
         (path (generation-log-path root "/work" "newer-format" 7 :none)))
    (write-text path (concatenate 'string
                                  (json-stringify (put-key (to-header-line m) :version 7))
                                  (string #\Newline)))
    (let ((failure (signalled-condition (lambda () (session-persistence-open backend "newer-format" :read)))))
      (is (typep failure 'session-format-unsupported-error))
      (is (search (format nil "(raw log: ~a)" path) (princ-to-string failure))))
    (fixture-dispose f)))

(test rejects-a-stored-log-containing-an-unknown-event-type
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "legacy-header-delta" "/legacy")))
    (write-text (raw-path root "/legacy" "legacy-header-delta")
                (json-seq (list (to-header-line m)
                                (turn-start 0)
                                (list :type :request/header-delta :seq 1 :time 2
                                      :data (list :config (list :model "legacy")))
                                (turn-end 2))))
    (is (signalled-with "contains event type \"request/header-delta\" (seq 1) unknown to this harness"
                        (lambda () (read-events-of backend "legacy-header-delta"))))
    (fixture-dispose f)))

(test accepts-a-stored-log-containing-a-recovery-decision-event
  ;; HN1.6: a recovery decision is a known first-party event, so a persisted
  ;; session that recorded one must still read back.
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "recovery-decision" "/legacy")))
    (write-text (raw-path root "/legacy" "recovery-decision")
                (json-seq (list (to-header-line m)
                                (turn-start 0)
                                (list :type :turn/recovery :seq 1 :time 2
                                      :data (list :kind "model-request"
                                                  :decision "RETRY-MODEL-REQUEST"))
                                (turn-end 2))))
    (let ((events (read-events-of backend "recovery-decision")))
      (is (= 3 (length events)))
      (is (eq :turn/recovery (getf (aref events 1) :type))))
    (fixture-dispose f)))

(test rejects-a-stored-request-header-with-the-legacy-fallback-reason
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "legacy-header-fallback" "/legacy")))
    (write-text (raw-path root "/legacy" "legacy-header-fallback")
                (json-seq (list (to-header-line m)
                                (list :type :request/header :seq 0 :time 1
                                      :data (list :header (list :config (list :provider "mock"
                                                                              :model "legacy"))
                                                  :reason "fallback")))))
    (is (signalled-with "unsupported legacy reason \"fallback\""
                        (lambda () (read-events-of backend "legacy-header-fallback"))))
    (fixture-dispose f)))

;;; ---------------------------------------------------------------------------
;;; immutable format generations
;;; ---------------------------------------------------------------------------

(defun historical-v2-bytes (id)
  "One v2 artifact's bytes: a header line and a turn start/end pair."
  (json-seq (list (list :type :session :version 2 :id id :created-at 1000
                        :cwd "/work" :is-seeded nil :delegation-depth 0)
                  (turn-start 0)
                  (turn-end 1))))

(defun historical-v4-bytes (id)
  "One v4 artifact's bytes: a header line and a turn start/end pair."
  (json-seq (list (list :type :session :version 4 :id id :created-at 1000
                        :cwd "/work" :is-seeded nil :delegation-depth 0)
                  (turn-start 0)
                  (turn-end 1))))

(test does-not-publish-a-historical-generation-through-a-read-open
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root "/work" "hist-read" 2 :none))
         (current (raw-path root "/work" "hist-read")))
    (write-octets source (historical-v2-bytes "hist-read"))
    (let ((events (read-events-of backend "hist-read")))
      (is (plusp (length events))))
    ;; A read never publishes the successor.
    (is (not (exists-p current)))
    (fixture-dispose f)))

(test opens-the-migrated-successor-for-append-while-retaining-the-historical-source
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root "/work" "hist-write" 2 :none))
         (current (raw-path root "/work" "hist-write"))
         (bytes (historical-v2-bytes "hist-write")))
    (write-octets source bytes)
    (let ((handle (session-persistence-open backend "hist-write" :write)))
      (is (plusp (length (session-handle-read-result-events (session-handle-read handle)))))
      (session-handle-close handle))
    ;; The V2 source is retained byte-for-byte and a current-version successor is published.
    (is (equalp bytes (file-octets source)))
    (is (exists-p current))
    (fixture-dispose f)))

(test reads-a-v4-generation-through-the-native-v5-edge
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root "/work" "v4-read" 4 :none))
         (current (raw-path root "/work" "v4-read")))
    (write-octets source (historical-v4-bytes "v4-read"))
    (let ((events (read-events-of backend "v4-read")))
      (is (= 2 (length events))))
    ;; A read never publishes the successor.
    (is (not (exists-p current)))
    (fixture-dispose f)))

(test writes-a-v5-successor-for-a-v4-generation
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root "/work" "v4-write" 4 :none))
         (current (raw-path root "/work" "v4-write"))
         (bytes (historical-v4-bytes "v4-write")))
    (write-octets source bytes)
    (let ((handle (session-persistence-open backend "v4-write" :write)))
      (is (plusp (length (session-handle-read-result-events (session-handle-read handle)))))
      (session-handle-close handle))
    ;; The v4 source is retained byte-for-byte and the successor is written as v5.
    (is (equalp bytes (file-octets source)))
    (is (exists-p current))
     (let* ((text (file-text current))
           (end (position #\Newline text))
           (header (json-parse (subseq text 0 end))))
      (is (eql 5 (nth-value 0 (json-object-field header "version")))))
    (fixture-dispose f)))

(test treats-a-historical-generation-as-an-existing-id-at-create
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (write-octets (generation-log-path root "/work" "hist-dup" 2 :none)
                  (historical-v2-bytes "hist-dup"))
    (is (typep (signalled-condition (lambda () (session-persistence-create backend (meta-header "hist-dup" "/work"))))
               'session-already-exists-error))
    (fixture-dispose f)))

(test materializes-a-seeded-current-header-at-its-exact-inherited-cut
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (parent (meta-header "seed-parent" "/work")) (prefix (vector (feedback 0) (feedback 1)))
         (child (put-key (put-key (meta-header "seed-child" "/work") :is-seeded t)
                         :parent-session "seed-parent")))
    (write-log backend parent (backend-log))
    (let ((handle (session-persistence-create backend child :inherited-event-count 2)))
      (session-handle-append handle (concatenate 'vector prefix (vector (end-seed 2))))
      (is (eql 2 (session-handle-inherited-event-count handle)))
      (session-handle-close handle))
    (is (exists-p (raw-path root "/work" "seed-child")))
    (fixture-dispose f)))

(test refuses-a-selected-generation-whose-filename-and-header-versions-disagree
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    ;; A v2 filename whose header claims v1.
    (write-text (generation-log-path root "/work" "version-skew" 2 :none)
                (json-seq (list (list :type :session :version 1 :id "version-skew" :created-at 1000
                                      :cwd "/work" :is-seeded nil :delegation-depth 0))))
    (is (signalled-with "identifies v2, but its header identifies v1"
                        (lambda () (session-persistence-open backend "version-skew" :read))))
    (fixture-dispose f)))

(test selects-the-highest-opposite-encoding-generation-for-its-refusal
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (path (generation-log-path root "/work" "opposite" 3 :zstd)))
    (write-text path (concatenate 'string "legacy" (string #\Newline)))
    (is (signalled-with "configured for compression"
                        (lambda () (session-persistence-open backend "opposite" :read))))
    (fixture-dispose f)))

(test leaves-the-historical-source-unchanged-when-migration-policy-refuses-an-unknown-event
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root "/work" "hist-refuse" 2 :none))
         (bytes (json-seq (list (list :type :session :version 2 :id "hist-refuse" :created-at 1000
                                 :cwd "/work" :is-seeded nil :delegation-depth 0)
                           (turn-start 0)
                           (list :type :mystery/event :seq 1 :time 2 :data (list :x 1))
                           (turn-end 2)))))
    (write-octets source bytes)
    (is (signals-p (lambda () (session-persistence-open backend "hist-refuse" :write))))
    (is (equalp bytes (file-octets source)))
    (is (not (exists-p (raw-path root "/work" "hist-refuse"))))
    (fixture-dispose f)))

;;; ---------------------------------------------------------------------------
;;; durability and crash semantics
;;; ---------------------------------------------------------------------------

(test lazy-materialization-writes-no-file-until-the-first-append
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "lazy" "/work"))
         (handle (session-persistence-create backend m)))
    (is (eq :detached (session-handle-read-result-event-state (session-handle-read handle))))
    (is (not (exists-p (raw-path root "/work" "lazy"))))
    ;; The created session is already visible to this process.
    (is (find "lazy" (session-persistence-list backend)
              :key (lambda (s) (getf (getf s :header) :id)) :test #'equal))
    (is (null (getf (session-persistence-stat backend "lazy") :size-bytes)))
    (session-handle-append handle (backend-log))
    (is (eq :directory (jsonl-directory-entry-type (session-dir root "/work" "lazy"))))
    (is (exists-p (raw-path root "/work" "lazy")))
    (session-handle-close handle)
    (fixture-dispose f)))

(test flush-materializes-an-explicitly-durable-empty-session
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "durable-empty" "/work"))
         (handle (session-persistence-create backend m)))
    (session-handle-flush handle)
    (session-handle-close handle)
    (is (string= (concatenate 'string (json-stringify (to-header-line m)) (string #\Newline))
                 (file-text (raw-path root "/work" "durable-empty"))))
    (let ((reader (session-persistence-open backend "durable-empty" :read)))
      (let ((result (session-handle-read reader)))
        (is (eq :shared-frozen (session-handle-read-result-event-state result)))
        (is (same #() (session-handle-read-result-events result))))
      (session-handle-close reader))
    (fixture-dispose f)))

(test stat-and-list-carry-the-physical-artifact-size-once-materialized
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "sized" "/work")))
    (write-log backend m (backend-log))
    (let* ((path (raw-path root "/work" "sized"))
           (size (getf (file-identity path) :size))
           (listed (find "sized" (session-persistence-list backend)
                         :key (lambda (s) (getf (getf s :header) :id)) :test #'equal)))
      (is (eql size (getf (session-persistence-stat backend "sized") :size-bytes)))
      (is (eql size (getf listed :size-bytes))))
    (fixture-dispose f)))

(test binds-revisions-to-the-physical-artifact-identity
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "revision-source")))
    (write-log backend m (backend-log))
    (let ((revision (getf (session-persistence-stat backend "revision-source") :revision)))
      ;; A fresh backend over the SAME root reports the same revision.
      (let ((again (mount-jsonl :root root)))
        (is (equal revision (getf (session-persistence-stat (backend-fixture-backend again)
                                                            "revision-source") :revision)))
        (fixture-dispose again))
      ;; An identical log in a DIFFERENT root is a different source.
      (let ((other (mount-jsonl)))
        (write-log (backend-fixture-backend other) m (backend-log))
        (is (not (equal revision (getf (session-persistence-stat (backend-fixture-backend other)
                                                                 "revision-source") :revision))))
        (fixture-dispose other)))
    (fixture-dispose f)))

(test appends-on-reopen-extend-the-same-artifact-and-a-fork-materializes-its-own
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (parent (meta-header "location-parent" "/work")))
    (write-log backend parent (backend-log))
    (let* ((parent-path (raw-path root "/work" "location-parent"))
           (before (getf (file-identity parent-path) :size))
           (loaded (read-events-of backend "location-parent")))
      (let ((writer (session-persistence-open backend "location-parent" :write)))
        (session-handle-append writer (backend-second-turn 2))
        (session-handle-close writer))
      (is (> (getf (file-identity parent-path) :size) before))
      ;; A fork materializes its own artifact.
      (let ((child (put-key (put-key (meta-header "location-child" "/work")
                                     :parent-session "location-parent")
                            :is-seeded t)))
        (let ((handle (session-persistence-create backend child
                                                  :inherited-event-count (length loaded))))
          (session-handle-append handle
                                 (concatenate 'vector loaded (vector (end-seed (length loaded)))))
          (session-handle-close handle))
        (is (exists-p (raw-path root "/work" "location-child")))
        (is (not (string= parent-path (raw-path root "/work" "location-child"))))))
    (fixture-dispose f)))

(test a-torn-crash-tail-is-served-as-the-committed-prefix-and-repaired-by-the-write-path
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "crash" "/proj")))
    (write-log backend m (backend-log))
    (let ((path (raw-path root "/proj" "crash")))
      ;; A crash mid-second-turn: two complete uncommitted lines plus a torn fragment.
      (write-octets path (json-seq (list (turn-start 2) (turn-end 3))) :append t)
      (write-text path "{\"type\":\"assistant/chunk\",\"seq\":8,\"ti" :append t)
      (is (same #(0 1 2 3)
                (map 'vector (lambda (event) (getf event :seq)) (read-events-of backend "crash"))))
      ;; The write path truncates the torn fragment before its first append.
      (let ((writer (session-persistence-open backend "crash" :write)))
        (session-handle-append writer (backend-second-turn 4))
        (session-handle-close writer))
      (is (not (search "assistant/chunk" (file-text path))))
      (is (same #(0 1 2 3 4 5)
                (map 'vector (lambda (event) (getf event :seq)) (read-events-of backend "crash")))))
    (fixture-dispose f)))

(test a-corrupt-committed-row-is-reported-as-corruption-not-a-torn-tail
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "corrupt-mid" "/proj")))
    (write-log backend m (backend-log))
    (let ((path (raw-path root "/proj" "corrupt-mid")))
      ;; A complete, unparsable row after the committed prefix: the scan stops
      ;; there, but the reason is corruption rather than a crash tail.
      (write-text path (format nil "{not json~%") :append t)
      ;; Later bytes may still be complete events from an append that resumed
      ;; after the bad row; they must survive in the preserved copy even though
      ;; the live file is truncated to the trusted prefix.
      (write-text path (json-seq (list (list :type :turn/start :seq 2 :time 3
                                     :data (list :turn 7))))
                  :append t)
      (let ((writer (session-persistence-open backend "corrupt-mid" :write)))
        (let ((reason (eikonal.harness.native.session-persistence-jsonl::%handle-truncate-reason
                       writer)))
          (is (not (null reason)))
          (is (search "unparsable committed event" (princ-to-string reason))))
        (session-handle-append writer (backend-second-turn 2))
        (session-handle-close writer))
      (is (not (search "{not json" (file-text path))))
      (is (same #(0 1 2 3)
                (map 'vector (lambda (event) (getf event :seq))
                     (read-events-of backend "corrupt-mid"))))
      ;; The repair preserved the whole pre-repair file under a sibling name.
      (let ((backups (directory (format nil "~a.corrupt-*" path))))
        (is (= 1 (length backups)))
        (let ((preserved (file-text (first backups))))
          (is (search "{not json" preserved))
          (is (search "turn/start" preserved))
          ;; The later open-turn row (turn 2) is in the copy, not the live file.
          (is (search "\"turn\":7" preserved)))))
    (fixture-dispose f)))

(test a-stored-open-turn-is-served-as-stored
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f))
         (m (meta-header "open-turn" "/h")))
    (write-log backend m (vector (turn-start 0)))
    (let ((events (read-events-of backend "open-turn")))
      (is (same #(:turn/start) (map 'vector (lambda (event) (getf event :type)) events))))
    (fixture-dispose f)))

(test rejects-a-mismatched-header-id
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (a (meta-header "identity-a" "/same")) (b (meta-header "identity-b" "/same")))
    (write-log backend a (vector (turn-start 0)))
    (write-log backend b (backend-log))
    (let ((a-path (raw-path root "/same" "identity-a"))
          (b-path (raw-path root "/same" "identity-b")))
      (let ((before-a (file-octets a-path)) (before-b (file-octets b-path)))
        (rewrite-header a-path (lambda (header) (setf (getf header :id) "identity-b")))
        (is (signalled-with "requested id \"identity-a\" does not match header id \"identity-b\""
                            (lambda () (read-events-of backend "identity-a"))))
        (is (equalp before-b (file-octets b-path)))
        (is (not (equalp before-a (file-octets a-path))))))
    (fixture-dispose f)))

(test path-traversal-session-ids-are-neutralized
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "../../etc/pwn")))
    (write-log backend m (backend-log))
    (let ((found (list (session-dir root nil "../../etc/pwn"))))
      (is (search (strip-slashes root) (first found)))
      (is (exists-p (raw-path root nil "../../etc/pwn"))))
    (fixture-dispose f)))

(test an-empty-append-batch-is-a-no-op-that-does-not-materialize
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (handle (session-persistence-create backend (meta-header "empty-batch" "/work"))))
    (session-handle-append handle #())
    (is (not (exists-p (raw-path root "/work" "empty-batch"))))
    (session-handle-close handle)
    (fixture-dispose f)))

(test a-read-handle-over-an-erased-pending-session-fails-loudly
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f))
         (handle (session-persistence-create backend (meta-header "erased" "/work"))))
    (session-handle-close handle)
    (is (typep (signalled-condition (lambda () (session-persistence-open backend "erased" :read)))
               'session-persistence-not-found-error))
    (fixture-dispose f)))

(test a-read-handle-rejects-a-stored-log-that-shrank
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "shrank" "/work")))
    (write-log backend m (backend-log))
    (let ((reader (session-persistence-open backend "shrank" :read)))
      (is (same #(0 1) (map 'vector (lambda (event) (getf event :seq))
                            (session-handle-read-result-events (session-handle-read reader)))))
      ;; Rewrite the artifact with a shorter valid log.
      (write-text (raw-path root "/work" "shrank")
                  (json-seq (list (to-header-line m) (turn-start 0))))
      (is (typep (signalled-condition (lambda () (session-handle-read reader)))
                 'session-log-shrunk-error))
      (session-handle-close reader))
    (fixture-dispose f)))

(test backend-teardown-closes-handles-left-open
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f))
         (handle (session-persistence-create backend (meta-header "teardown" "/work"))))
    (session-handle-append handle (backend-log))
    (fixture-dispose f)
    (is (signalled-with "on a closed handle"
                        (lambda () (session-handle-append handle (backend-second-turn 2)))))))

;;; ---------------------------------------------------------------------------
;;; edge cases
;;; ---------------------------------------------------------------------------

(test create-snapshots-its-meta
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "create-snap" "/orig")))
    (let ((handle (session-persistence-create backend m)))
      ;; Mutating the caller's header after create is ignored: the stored log
      ;; materializes under the ORIGINAL cwd.
      (setf (getf m :cwd) "/mutated")
      (session-handle-append handle (backend-log))
      (session-handle-close handle))
    (is (exists-p (raw-path root "/orig" "create-snap")))
    (is (not (exists-p (raw-path root "/mutated" "create-snap"))))
    (fixture-dispose f)))

(test create-rejects-non-json-metadata-and-a-fractional-timestamp-without-reserving
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f)))
    (is (signalled-with "losslessly JSON-serializable"
                        (lambda () (session-persistence-create
                                    backend (put-key (meta-header "bad-meta") :extra 1/2)))))
    (is (signalled-with "createdAt must be a non-negative safe integer"
                        (lambda () (session-persistence-create
                                    backend (put-key (meta-header "fractional-created-at") :created-at 1.5d0)))))
    ;; The rejected create reserved nothing: the id is free.
    (let ((handle (session-persistence-create backend (meta-header "fractional-created-at"))))
      (session-handle-close handle))
    (fixture-dispose f)))

(test list-discovers-sessions-across-multiple-project-directories
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f)))
    (write-log backend (meta-header "p1" "/projA") (backend-log))
    (write-log backend (meta-header "p2" "/projB") (backend-log))
    (write-log backend (meta-header "p3") (backend-log))
    (is (same #("p1" "p2" "p3")
              (sort (map 'vector (lambda (s) (getf (getf s :header) :id))
                         (session-persistence-list backend))
                    #'string<)))
    (fixture-dispose f)))

(test groups-sessions-whose-cwd-paths-normalize-to-the-same-project-directory
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (first (meta-header "normalized-first" "/a/b-c"))
         (second (meta-header "normalized-second" "/a-b/c")))
    (write-log backend first (backend-log))
    (write-log backend second (backend-log))
    (is (string= (project-dir root "/a/b-c") (project-dir root "/a-b/c")))
    (let ((names (entry-names (project-dir root "/a/b-c"))))
      (is (find (encode-segment "normalized-first") names :test #'string=))
      (is (find (encode-segment "normalized-second") names :test #'string=)))
    (is (same #("normalized-first" "normalized-second")
              (sort (map 'vector (lambda (s) (getf (getf s :header) :id))
                         (session-persistence-list backend))
                    #'string<)))
    (fixture-dispose f)))

(test list-on-an-empty-root-returns-nothing
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f)))
    (is (same #() (session-persistence-list backend)))
    (fixture-dispose f)))

(test keeps-the-transcript-in-an-extensible-session-owned-directory
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "owned-directory" "/project")))
    (write-log backend m (backend-log))
    (let ((dir (session-dir root "/project" "owned-directory")))
      (write-text (make-path dir "metadata.json") (concatenate 'string "{}" (string #\Newline)))
      (is (find "metadata.json" (entry-names dir) :test #'string=))
      (is (find (generation-log-filename +session-format-version+ :none) (entry-names dir)
                :test #'string=))
      (is (find "owned-directory" (session-persistence-list backend)
                :key (lambda (s) (getf (getf s :header) :id)) :test #'equal)))
    (fixture-dispose f)))

(test rejects-the-obsolete-flat-file-layout
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "legacy-flat" "/legacy"))
         (project (project-dir root "/legacy"))
         (path (make-path project (concatenate 'string (encode-segment "legacy-flat") ".jsonl"))))
    (write-text path (json-seq (list (to-header-line m) (turn-start 0))))
    (is (signalled-with "unsupported flat-file layout"
                        (lambda () (session-persistence-open backend "legacy-flat" :read))))
    (is (signalled-with "unsupported flat-file layout"
                        (lambda () (session-persistence-list backend))))
    (fixture-dispose f)))

(test list-skips-empty-and-non-header-session-logs
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (write-log backend (meta-header "real" "/p") (backend-log))
    (dolist (case (list (list "empty" "") (list "notheader" (json-stringify (list :type :turn/start)))
                        (list "badjson" "not json at all")))
      (destructuring-bind (id content) case
        (write-text (raw-path root nil id) (concatenate 'string content (string #\Newline)))))
    (is (same #("real") (map 'vector (lambda (s) (getf (getf s :header) :id))
                             (session-persistence-list backend))))
    (fixture-dispose f)))

(test list-reads-a-header-line-longer-than-8kb
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (write-text (raw-path root nil "big")
                (concatenate 'string
                             (json-stringify (list :type :session :version +session-format-version+
                                                   :id "big" :created-at 1 :is-seeded nil
                                                   :delegation-depth 0
                                                   :agent-preset (make-string 9000 :initial-element #\x)))
                             (string #\Newline)))
    (is (find "big" (session-persistence-list backend)
              :key (lambda (s) (getf (getf s :header) :id)) :test #'equal))
    (fixture-dispose f)))

(test list-rejects-a-header-whose-cwd-does-not-identify-its-physical-log
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "misplaced" "/stored")))
    (write-log backend m (backend-log))
    (rewrite-header (raw-path root "/stored" "misplaced")
                    (lambda (header) (setf (getf header :cwd) "/elsewhere")))
    (is (signalled-with "and cwd identify" (lambda () (session-persistence-list backend))))
    (fixture-dispose f)))

(test open-and-list-reject-one-id-materialized-in-multiple-project-directories
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (dolist (cwd '("/a" "/b"))
      (write-text (raw-path root cwd "duplicate")
                  (json-seq (list (to-header-line (meta-header "duplicate" cwd)) (turn-start 0) (turn-end 1)))))
    (is (signalled-with "appears in multiple project directories"
                        (lambda () (session-persistence-open backend "duplicate" :read))))
    (is (signalled-with "appears in multiple project directories"
                        (lambda () (session-persistence-list backend))))
    (fixture-dispose f)))

(test create-rejects-an-id-already-on-disk-under-a-different-project-directory
  (let* ((f (mount-jsonl)) (backend (backend-fixture-backend f)))
    (write-log backend (meta-header "dup-id" "/projA") (backend-log))
    ;; A fresh backend creating the SAME id under cwd B must still refuse:
    ;; create scans every project, not just the header's cwd.
    (let ((other (mount-jsonl :root (backend-fixture-root f))))
      (is (signalled-with "already exists"
                          (lambda () (session-persistence-create (backend-fixture-backend other)
                                                                 (meta-header "dup-id" "/projB")))))
      (fixture-dispose other))
    (fixture-dispose f)))

(test list-returns-nothing-when-the-root-directory-does-not-exist
  (let* ((f (mount-jsonl :root (make-path (make-scratch-dir) "does-not-exist-yet")))
         (backend (backend-fixture-backend f)))
    (is (same #() (session-persistence-list backend)))
    (fixture-dispose f)))

(defun mount-failure-condition (config)
  "Mount the native backend through the adapter with CONFIG, answer the failure.

The source's plugin recorded a refused load on its fiber; a native service is
constructed by its composition, so the same refusal surfaces from the mount
itself.  NIL means the mount succeeded."
  (let ((ctx (host:make-context)))
    (handler-case
        (let ((fiber
                (host:context-mount-bundle ctx (list :jsonl-session-persistence) :provide nil :config config)))
          (when (eq :failed (host:fiber-state fiber))
            (host:fiber-await fiber))
          nil)
      (error (condition) condition))))

(test mount-rejects-an-existing-root-that-is-not-a-directory
  (let* ((dir (make-scratch-dir))
         (file (make-path dir "not-a-dir")))
    (write-text file "x")
    (let ((failure (mount-failure-condition (list :root file :compression :none))))
      (is (typep failure 'jsonl-filesystem-error))
      (is (search "ENOTDIR" (princ-to-string failure))))))

(test mount-accepts-each-ported-encoding
  ;; Both physical encodings the port carries mount; the plaintext fixture the
  ;; rest of this file uses is this suite's own choice, not the backend's.
  (dolist (compression (list :zstd :none))
    (let* ((root (make-scratch-dir))
           (f (mount-jsonl :root root :compression compression)))
      (is (eq compression (jsonl-session-persistence-compression
                           (backend-fixture-backend f))))
      (is (eq compression
              (jsonl-session-persistence-config-compression
               (make-jsonl-session-persistence-config
                (list :root root :compression compression)))))
      (fixture-dispose f)))
  ;; A config that states no compression resolves upstream's `:zstd' default.
  (is (eq :zstd
          (jsonl-session-persistence-config-compression
           (make-jsonl-session-persistence-config
            (list :root (make-scratch-dir)))))))

(test list-surfaces-a-root-that-becomes-unusable
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    ;; Replace the root directory with a file, so listing fails ENOTDIR.
    (let ((moved (make-path (make-scratch-dir) "moved")))
      (sb-posix:rename root moved)
      (write-text root "not a directory")
      (is (signals-p (lambda () (session-persistence-list backend)))))
    (fixture-dispose f)))

(test an-append-failure-offers-retry-and-abort
  ;; recovery-policies.md's retry-append / abort-append rows lost their test when
  ;; the fault-injection suite was deleted.  Force a real append failure by
  ;; making the committed artifact read-only after its first materialization:
  ;; the retry restart lands once the permission is restored, and the abort
  ;; restart re-signals a typed jsonl-append-aborted-error.
  (let* ((f (mount-jsonl))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f)))
    (unwind-protect
         (flet ((path-of (id) (raw-path root "/work" id)))
           ;; -- retry-append: restore the permission from the handler, retry --
           (let* ((header (meta-header "append-retry" "/work"))
                  (handle (session-persistence-create backend header))
                  (path (path-of "append-retry")))
             (unwind-protect
                  (progn
                    (session-handle-append handle (backend-log))
                    (sb-posix:chmod path #o444)
                    (handler-bind
                        ((jsonl-append-failed-error
                           (lambda (condition)
                             (declare (ignore condition))
                             (sb-posix:chmod path #o644)
                             (invoke-restart 'retry-append))))
                      (session-handle-append handle (backend-second-turn 2)))
                    (is (probe-file path)))
               (ignore-errors (sb-posix:chmod path #o644))
               (session-handle-close handle)))
           ;; -- abort-append: the restart re-signals a typed abort --
           (let* ((header (meta-header "append-abort" "/work"))
                  (handle (session-persistence-create backend header))
                  (path (path-of "append-abort")))
             (unwind-protect
                  (progn
                    (session-handle-append handle (backend-log))
                    (sb-posix:chmod path #o444)
                    (let ((condition
                            (signalled-condition
                             (lambda ()
                               (handler-bind
                                   ((jsonl-append-failed-error
                                      (lambda (signalled)
                                        (declare (ignore signalled))
                                        (invoke-restart 'abort-append))))
                                 (session-handle-append handle (backend-second-turn 2)))))))
                      (is (typep condition 'jsonl-append-aborted-error))))
               (ignore-errors (sb-posix:chmod path #o644))
               (session-handle-close handle))))
      (fixture-dispose f))))
