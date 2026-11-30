;;;; format.lisp --- the ported format-helper and scanLog cases of jsonl.spec.ts
;;;;
;;;; Ported from `tests/jsonl.spec.ts': the `format helpers' describe block, the
;;;; `scanLog unit' block, the two `nested v3 Assistant streams' cases whose
;;;; subject is `scanLog', and `eventLines keeps one event per line'.  Every case
;;;; that goes through the backend (`JsonlSessionPersistence') is deferred to
;;;; phase B; see this file's `Deferred' note below.
;;;;
;;;; Deferred to phase B (subject: `index.ts', the plugin, or `generation.ts'),
;;;; with the original's line numbers:
;;;;   - 'resolves a relative custom root before storing a session' (496)
;;;;   - the `stored-format refusals' block (510..688)
;;;;   - the `immutable format generations' block (689..1280)
;;;;   - the `durability and crash semantics' block (1281..1986)
;;;;   - the `edge cases' block (2389..2665), except its retired-policy-header
;;;;     case (2529), whose subject is `scanLog' + `assertNoRetiredHeaderFields'
;;;;     and is ported below
;;;;   - 'writes one row per event with compact stream records nested in the
;;;;     message', 'reads v%s rows and appends a v3 turn ...' (2275..2331)
;;;;   - the decode half of 'eventLines keeps one event per line' (2385): it
;;;;     round-trips a full assistant stream through a validated decode, which
;;;;     needs the llm message vocabulary; the encoding half is ported below.
;;;;
;;;; Two cases cannot be expressed in Common Lisp and are stated here rather than
;;;; ported:
;;;;   - generationLogFilename(-0, 'none') is expected to refuse negative zero.
;;;;     A Common Lisp reader has no `-0' integer literal, so the value cannot be
;;;;     constructed; the same reason EIKONAL.HARNESS.SESSION.SESSION-FORMAT's own `json.lisp'
;;;;     records for its version of this check.
;;;;   - 'incrementally scans records split across reusable decoder chunks' relies
;;;;     on Node reusing a `Buffer' the scanner had to copy; the CL case splits at
;;;;     a multi-byte character's first byte and mutates the first chunk instead,
;;;;     which pins the same copy-the-fragment behavior.

(in-package #:eikonal.harness.session.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; Event fixtures (the subset the phase-A cases need)
;;; ---------------------------------------------------------------------------

(defun remove-key (plist key)
  "PLIST without KEY, on a copy."
  (loop for (candidate value) on plist by #'cddr
        unless (eq candidate key)
          append (list candidate value)))

(defun put-key (plist key value)
  "PLIST with KEY set to VALUE, replacing any existing entry, on a copy."
  (append (remove-key plist key) (list key value)))

(defun turn-start (seq)
  "One `turn/start' event."
  (list :type :turn/start :seq seq :time (1+ seq) :data (list :turn 1)))

(defun turn-end (seq)
  "One `turn/end' event."
  (list :type :turn/end :seq seq :time (1+ seq)
        :data (list :turn 1 :reason (list :kind :completed))))

(defun feedback (seq)
  "One `feedback/record' event."
  (list :type :feedback/record :seq seq :time (1+ seq)
        :data (list :text (format nil "feedback-~d" seq))))

(defun end-seed (seq)
  "One inherited `session/end-seed' event."
  (list :type :session/end-seed :seq seq :time (1+ seq)
        :data (list :inherited t)))

(defun user-message (seq &key (text "hi") source-event-seqs)
  "One surface `user/message' event."
  (let ((event (list :type :user/message :seq seq :time (1+ seq)
                     :surface-op :append
                     :data (list :id (format nil "user-~d" seq)
                                 :role :user
                                 :content (vector (list :type :text :text text))
                                 :source (list :kind :user)))))
    (when source-event-seqs
      (setf (getf event :source-event-seqs) source-event-seqs))
    event))

(defun one-turn-head ()
  "The first two recorded events of a one-turn log, as a list."
  (list (turn-start 0) (user-message 1)))

(defun meta-header (id &optional (cwd nil))
  "One minimal logical header, cwd present only when stated."
  (append (list :version +session-format-version+ :id id :created-at 1000)
          (when cwd (list :cwd cwd))
          (list :is-seeded nil :delegation-depth 0)))

;;; ---------------------------------------------------------------------------
;;; format helpers
;;; ---------------------------------------------------------------------------

(test names-and-parses-only-canonical-immutable-generations
  (is (string= "session.jsonl" (generation-log-filename 0 :none)))
  (is (string= "session.v1.jsonl" (generation-log-filename 1 :none)))
  (is (string= "session.v27.jsonl.zstd" (generation-log-filename 27 :zstd)))
  (is (string= ".jsonl" (log-suffix :none)))
  (is (string= ".jsonl.zstd" (log-suffix :zstd)))
  (is (eql 1 (parse-generation-log-filename "session.v1.jsonl.zstd" :zstd)))
  (is (null (parse-generation-log-filename "session.v1.jsonl.zstd" :none)))
  (is (null (parse-generation-log-filename "session.v1.jsonl" :zstd)))
  ;; The original also states `-0', which a Common Lisp reader cannot construct.
  (dolist (invalid (list -1 3/2 (1+ +max-safe-integer+)))
    (is (signalled-with "non-negative safe integer"
                        (lambda () (generation-log-filename invalid :none)))))
  (is (eql 0 (parse-generation-log-filename "session.jsonl" :none)))
  (is (eql 1 (parse-generation-log-filename "session.v1.jsonl" :none)))
  (is (null (parse-generation-log-filename "session.v9007199254740992.jsonl" :none)))
  (dolist (name '("session.v0.jsonl" "session.v01.jsonl" "session.V1.jsonl"
                  "session.v1.backup.jsonl" "session.migration.deadbeef.tmp.jsonl"
                  "session.v1.jsonl.zstd"))
    (is (null (parse-generation-log-filename name :none)))))

(test ignores-retired-header-checks-for-non-object-values
  (is (not (signals-p (lambda () (assert-no-retired-header-fields nil)))))
  (is (not (signals-p (lambda () (assert-no-retired-header-fields "header")))))
  (is (signalled-with "first line is not a JSON object" (lambda () (scan-log (octets "42" (string #\Newline))))))
  (is (signalled-with "first line is not a JSON object" (lambda () (scan-log (octets "null" (string #\Newline))))))
  (is (signalled-with "first line is not a session header"
                      (lambda () (scan-log (json-line (list :type :session :version +session-format-version+ :id 123))))))
  (is (signalled-with (format nil "session \"123\" uses log format v~d" (1+ +session-format-version+))
                      (lambda () (scan-log (json-line (list :type :session :version (1+ +session-format-version+) :id 123)))))))

(test encode-segment-neutralizes-traversal-separators-and-absolute-paths
  (is (string= "~002E~002E" (encode-segment "..")))
  (is (string= "~002E" (encode-segment ".")))
  (is (string= "a~002Fb" (encode-segment "a/b")))
  (is (string= "~002Fetc~002Fpasswd" (encode-segment "/etc/passwd")))
  (is (string= "a~0000b" (encode-segment (concatenate 'string "a" (string (code-char 0)) "b"))))
  (is (string= "plain-ID_1.2" (encode-segment "plain-ID_1.2")))
  (is (string= "a~007Eb" (encode-segment (concatenate 'string "a" (string #\~) "b")))))

(test encode-segment-is-injective-including-lone-surrogates
  (let ((hi (encode-segment (string (code-char #xD800))))
        (lo (encode-segment (string (code-char #xDC00)))))
    (is (string= "~D800" hi))
    (is (string= "~DC00" lo))
    (is (not (string= hi lo))))
  (is (not (string= (encode-segment "~002F") (encode-segment "/")))))

(test encode-segment-rejects-an-empty-id
  (is (signalled-with "empty" (lambda () (encode-segment "")))))

(test round-trips-every-optional-header-field-through-the-header-line
  (let* ((full (list :version +session-format-version+ :id "full-header" :created-at 5
                     :cwd "/w" :parent-session "parent" :is-seeded t :origin :subagent
                     :delegation-depth 2 :agent-preset "minimal"))
         (events (list (feedback 0) (feedback 1) (feedback 2) (end-seed 3)))
         (buffer (json-seq (cons (to-header-line full 3) events)))
         (scan (scan-log buffer)))
    (is (same full (session-log-scan-meta scan)))
    (is (eql 3 (session-log-scan-inherited-event-count scan)))))

(test round-trips-v3-lineage-markers
  (dolist (case '((nil 0) (t 0) (t 3)))
    (destructuring-bind (is-seeded cut) case
      (let* ((events (if is-seeded
                         (append (loop for seq from 0 below cut collect (feedback seq))
                                 (list (end-seed cut)))
                         '()))
             (line (list :type :session :version +session-format-version+
                         :id (format nil "physical-seed-~d-~:[no~;yes~]" cut is-seeded)
                         :created-at 1000 :is-seeded is-seeded :delegation-depth 0))
             (scanned (scan-log (json-seq (cons line events)))))
        (is (eq is-seeded (getf (session-log-scan-meta scanned) :is-seeded)))
        (is (eql cut (session-log-scan-inherited-event-count scanned)))
        (is (same line (to-header-line (session-log-scan-meta scanned)
                                       (session-log-scan-inherited-event-count scanned))))))))

(test rejects-a-v3-physical-header-without-explicit-is-seeded
  (let ((line (remove-key (to-header-line (meta-header "missing-is-seeded")) :is-seeded)))
    (is (signalled-with "session header" (lambda () (scan-log (json-line line)))))))

(test requires-logical-lineage-and-the-physical-inherited-cut-to-agree
  (let ((unseeded (meta-header "lineage-cut")))
    (is (signalled-with "seeded session header requires an inherited event count"
                        (lambda () (to-header-line (put-key unseeded :is-seeded t)))))
    (is (signalled-with "unseeded session header inherited event count must be 0"
                        (lambda () (to-header-line unseeded (session-log-offset 1)))))))

(test assert-supported-jsonl-compression-accepts-the-ported-encodings
  (is (eq :none (assert-supported-jsonl-compression :none)))
  ;; `:zstd' runs over the in-process libzstd binding; only a host where that
  ;; shared library could not be loaded refuses it.
  (if (zstd-available-p)
      (is (eq :zstd (assert-supported-jsonl-compression :zstd)))
      (is (typep (signalled-condition (lambda () (assert-supported-jsonl-compression :zstd)))
                 'zstd-unsupported-error)))
  ;; A token that names no physical encoding at all is refused without a reason.
  (let ((condition (signalled-condition (lambda () (assert-supported-jsonl-compression :gzip)))))
    (is (typep condition 'zstd-unsupported-error))
    (is (eq :gzip (zstd-unsupported-error-value condition)))
    (is (null (zstd-unsupported-error-reason condition)))
    (is (eq :zstd-unsupported (jsonl-error-code condition)))
    (is (search "state compression :zstd or :none" (princ-to-string condition)) t)))

(test scan-log-rejects-the-retired-policy-header-fields
  (dolist (key (list :sandbox-mode :approval-policy))
    (is (signalled-with
         "retired policy baseline fields"
         (lambda () (scan-log (json-line (put-key (to-header-line (meta-header "retired-policy-header"))
                                                  key "read-only"))))))))

(test project-key-normalizes-project-paths-into-bounded-readable-names
  (is (string= "--Users-qyj-work-deepseek-harness--" (project-key "/Users/qyj/work/deepseek-harness")))
  (is (string= (project-key "/a/b-c") (project-key "/a-b/c")))
  (is (string= "--C-work-agent--" (project-key "C:\\work\\agent")))
  (is (string= "--~5F00~53D1-~007Eagent--"
               (project-key (concatenate 'string "/" (string (code-char #x5F00)) (string (code-char #x53D1)) "/" (string #\~) "agent"))))
  (is (string= "--root--" (project-key "/")))
  (is (= 255 (length (project-key (concatenate 'string "/" (make-string 1000 :initial-element #\x))))))
  (is (signalled-with "empty project path" (lambda () (project-key "")))))

;;; ---------------------------------------------------------------------------
;;; scanLog unit
;;; ---------------------------------------------------------------------------

(test scanner-requires-exactly-one-newline-terminated-header-record
  (is (signalled-with "header-less" (lambda () (make-session-log-scanner (octets)))))
  (let ((header (json-stringify (to-header-line (meta-header "scanner-header")))))
    (is (signalled-with "header-less" (lambda () (make-session-log-scanner (octets header)))))
    (is (signalled-with "header-less"
                        (lambda () (make-session-log-scanner (octets header (string #\Newline) header (string #\Newline))))))))

(test scanner-fails-immediately-on-an-invalid-row-in-strict-mode
  (let ((header (json-line (to-header-line (meta-header "scanner-strict")))))
    (let ((scanner (make-session-log-scanner header :strict)))
      (is (signalled-with "invalid committed event"
                          (lambda () (session-log-scanner-write scanner (octets "null" (string #\Newline)))))))))

(test scanner-expands-valid-stored-source-event-ranges
  (let* ((rows (list (turn-start 0)
                     (user-message 1)
                     ;; A physical row carrying a range pair, which the decoder
                     ;; flattens to the exact sequence numbers.
                     (append (remove-key (user-message 2) :source-event-seqs)
                             (list :source-event-seqs (vector (vector 0 1))))))
         (restored (aref (session-log-scan-events
                          (scan-log (json-seq (cons (to-header-line (meta-header "scanner-source-ranges")) rows))))
                         2)))
    (is (eq :user/message (getf restored :type)))
    (is (eq :append (getf restored :surface-op)))
    (is (same #(0 1) (getf restored :source-event-seqs)))))

(test scanner-requires-the-tagged-inherited-cut-to-agree-with-the-header-lineage
  (let* ((seeded (put-key (meta-header "scanner-seeded-cut") :is-seeded t))
         (seeded-header (json-line (to-header-line seeded (session-log-offset 0)))))
    (is (signalled-with "seeded Session lacks an inherited end-seed marker"
                        (lambda () (scan-log seeded-header)))))
  (is (signalled-with
       "unseeded Session contains an inherited end-seed marker"
       (lambda () (scan-log (json-seq (list (to-header-line (meta-header "scanner-unseeded-cut"))
                                            (end-seed 0))))))))

(test scanner-handles-empty-writes-boundary-newlines-torn-fragments-and-completion
  (let* ((header (json-line (to-header-line (meta-header "scanner-lifecycle"))))
         (event (json-stringify (turn-start 0)))
         (scanner (make-session-log-scanner header)))
    (session-log-scanner-write scanner (octets))
    (session-log-scanner-write scanner (octets event))
    (session-log-scanner-write scanner (octets (string #\Newline) "ignored torn tail"))
    (let ((result (session-log-scanner-finish scanner)))
      (is (same (vector (turn-start 0)) (session-log-scan-events result)))
      (is (eql (+ (length header) (length (octets event)) 1)
               (session-log-scan-committed-bytes result)))
      ;; A final record without its newline is torn, not corrupt.
      (is (null (session-log-scan-issue result))))
    (is (signalled-with "finished"
                        (lambda ()
                          (session-log-scanner-write
                           scanner (octets (string #\Newline))))))))

(test scanner-keeps-scanning-after-a-tolerable-corrupt-suffix-until-a-committed-turn-end
  (let* ((header (json-line (to-header-line (meta-header "scanner-corrupt-suffix"))))
         (scanner (make-session-log-scanner header)))
    (session-log-scanner-write
     scanner
     (json-seq (list (turn-start 0)
                     "{not json"
                     (list :type :step/start :seq 1 :time 2 :data (list :turn 1 :step 1)))))
    (let ((result (session-log-scanner-finish scanner)))
      (is (same (vector (turn-start 0)) (session-log-scan-events result)))
      ;; A complete bad row is corruption, not a crash tail: the repair report
      ;; must be able to say which one stopped the prefix.
      (is (typep (session-log-scan-issue result)
                 'eikonal.harness.session.session-persistence-jsonl::committed-event-error)))
    (let ((committed (make-session-log-scanner header)))
      (is (signalled-with
           "seq gap"
           (lambda () (session-log-scanner-write committed (json-seq (list (turn-end 1))))))))))

(test scanner-incrementally-scans-records-split-across-chunks
  (let* ((header (json-line (to-header-line (meta-header "incremental"))))
         (body (json-seq (list (turn-start 0) (user-message 1 :text (string (code-char #x4F60))))))
         (split (1+ (search (octets (string (code-char #x4F60))) body)))
         (first-chunk (subseq body 0 split))
         (scanner (make-session-log-scanner header)))
    (session-log-scanner-write scanner first-chunk)
    (let ((checkpoint (session-log-scanner-checkpoint scanner)))
      (fill first-chunk 0)
      (session-log-scanner-write scanner (subseq body split))
      (is (eql (+ (length header) split) (getf checkpoint :input-bytes)))
      (is (eql 1 (getf checkpoint :event-count)))
      (is (same (session-log-scan-events (scan-log (octets (sb-ext:octets-to-string header :external-format :utf-8)
                                                          (sb-ext:octets-to-string body :external-format :utf-8))))
                (session-log-scan-events (session-log-scanner-finish scanner)))))))

(test scan-log-rejects-a-header-less-empty-log
  (is (signals-p (lambda () (scan-log (octets))))))

(test scan-log-rejects-a-corrupt-header-line
  (is (signalled-with "header" (lambda () (scan-log (octets "not json" (string #\Newline)))))))

(test scan-log-rejects-a-non-session-first-line
  (is (signalled-with "session header" (lambda () (scan-log (octets "{\"type\":\"event\"}" (string #\Newline)))))))

(test scan-log-rejects-a-session-header-with-an-invalid-created-at
  (dolist (created-at (list 1.5d0 -1 (1+ +max-safe-integer+)))
    (is (signalled-with "session header"
                        (lambda () (scan-log (json-line (list :type :session :version +session-format-version+
                                                              :id "invalid-created-at" :created-at created-at
                                                              :delegation-depth 0))))))))

(test scan-log-rejects-a-session-header-with-an-invalid-delegation-depth
  (dolist (depth (list nil "1" 1.5d0 -1))
    (let ((line (append (list :type :session :version +session-format-version+
                              :id "invalid-depth" :created-at 1 :is-seeded nil)
                        (when depth (list :delegation-depth depth)))))
      (is (signalled-with "session header" (lambda () (scan-log (json-line line))))))))

(test scan-log-round-trips-the-agent-preset
  (let* ((line (to-header-line (append (meta-header "composed") (list :agent-preset "minimal"))))
         (scan (scan-log (json-line line))))
    (is (string= "minimal" (getf (session-log-scan-meta scan) :agent-preset)))))

(test scan-log-rejects-a-session-header-whose-agent-preset-is-not-a-string
  (is (signalled-with "session header"
                      (lambda () (scan-log (json-line (append (list :type :session :version +session-format-version+
                                                                    :id "bad-preset" :created-at 1 :is-seeded nil
                                                                    :delegation-depth 0)
                                                              (list :agent-preset 7))))))))

(test scan-log-a-seq-gap-after-the-last-turn-end-bounds-the-preserved-tail
  (let* ((header (list :type :session :version +session-format-version+
                       :id "g" :created-at 1 :is-seeded nil :delegation-depth 0))
         (scanned (scan-log (json-seq (list header
                                            (turn-start 0)
                                            (list :type :step/start :seq 2 :time 2
                                                  :data (list :turn 1 :step 1)))))))
    (is (same #(0) (map 'vector (lambda (event) (getf event :seq))
                        (session-log-scan-events scanned))))))

(test scan-log-rejects-a-seq-gap-before-a-later-committed-turn-end
  (is (signalled-with "seq gap"
                      (lambda () (scan-log (json-seq (list (list :type :session :version +session-format-version+
                                                                 :id "g2" :created-at 1 :is-seeded nil :delegation-depth 0)
                                                           (turn-start 0)
                                                           (list :type :step/start :seq 2 :time 2 :data (list :turn 1 :step 1))
                                                           (turn-end 3))))))))

(test scan-log-rejects-malformed-records-before-a-later-committed-turn-end
  (dolist (record (list "{not json"
                        "null"
                        (json-stringify (list :type :assistant/message :source-event-seqs (vector 0) :data +empty-object+))))
    (is (signalled-with "invalid committed event"
                        (lambda () (scan-log (json-seq (list (list :type :session :version +session-format-version+
                                                                   :id "c" :created-at 1 :is-seeded nil :delegation-depth 0)
                                                             record
                                                             (turn-end 1)))))))))

(test scan-log-a-header-only-log-preserves-nothing
  (let* ((text (json-stringify (list :type :session :version +session-format-version+
                                     :id "h0" :created-at 1 :is-seeded nil :delegation-depth 0)))
         (scanned (scan-log (octets text (string #\Newline)))))
    (is (same #() (session-log-scan-events scanned)))
    (is (eql (length (octets text (string #\Newline))) (session-log-scan-committed-bytes scanned)))))

(test scan-log-a-corrupt-line-after-the-last-turn-end-bounds-the-preserved-tail
  (let ((scanned (scan-log (json-seq (list (list :type :session :version +session-format-version+
                                                 :id "c2" :created-at 1 :is-seeded nil :delegation-depth 0)
                                           (turn-start 0)
                                           "{not json")))))
    (is (same #(0) (map 'vector (lambda (event) (getf event :seq)) (session-log-scan-events scanned))))))

(test scan-log-tolerates-a-seq-gap-after-a-turn-end
  (let ((scanned (scan-log (json-seq (list (list :type :session :version +session-format-version+
                                                 :id "t" :created-at 1 :is-seeded nil :delegation-depth 0)
                                           (turn-start 0)
                                           (turn-end 1)
                                           (list :type :step/start :seq 9 :time 3 :data (list :turn 2 :step 1)))))))
    (is (same #(0 1) (map 'vector (lambda (event) (getf event :seq)) (session-log-scan-events scanned))))))

;;; ---------------------------------------------------------------------------
;;; nested packed rows
;;; ---------------------------------------------------------------------------

(test scan-log-rejects-a-removed-top-level-packed-row-before-a-committed-boundary
  (is (signalled-with "lacks required field seq"
                      (lambda () (scan-log (json-seq
                                            (list (list :type :session :version +session-format-version+
                                                        :id "rows" :created-at 1 :is-seeded nil :delegation-depth 0)
                                                  (turn-start 0)
                                                  (list :type :text-chunks :seq0 1 :time0 2
                                                        :data (list :turn 1 :step 1 :index 0
                                                                    :dt (vector 1 1) :texts (vector "a" "b" "c")))
                                                  (turn-end 4))))))))

(test scan-log-treats-a-malformed-removed-packed-row-as-a-committed-seq-hole
  (is (signalled-with "lacks required field seq"
                      (lambda () (scan-log (json-seq
                                            (list (list :type :session :version +session-format-version+
                                                        :id "bad-row" :created-at 1 :is-seeded nil :delegation-depth 0)
                                                  (list :type :text-chunks :seq0 0 :time0 1
                                                        :data (list :turn 1 :step 1 :index 0
                                                                    :dt (vector) :texts (vector "a" "b")))
                                                  (turn-end 2))))))))

(test scan-log-a-packed-row-with-a-mid-run-seq-gap-after-the-last-turn-end-drops-the-row
  (let* ((header (json-stringify (list :type :session :version +session-format-version+
                                       :id "row-gap" :created-at 1 :is-seeded nil :delegation-depth 0)))
         (turn (json-stringify (turn-start 0)))
         (row (json-stringify (list :type :text-chunks :seq0 2 :time0 2
                                    :data (list :turn 1 :step 1 :index 0
                                                :dt (vector 1 1) :texts (vector "a" "b" "c")))))
         (text (concatenate 'string header (string #\Newline) turn (string #\Newline) row (string #\Newline)))
         (scanned (scan-log (octets text))))
    (is (same #(0) (map 'vector (lambda (event) (getf event :seq)) (session-log-scan-events scanned))))
    (is (eql (length (octets header (string #\Newline) turn (string #\Newline)))
             (session-log-scan-committed-bytes scanned)))))

(test event-lines-keeps-one-event-per-line-with-nested-compact-stream-records
  (let* ((message (list :id "assistant" :role :assistant
                        :content (vector (list :type :text :text "t0t1"))
                        :source (list :kind :model :provider "mock" :model "mock")))
         (log (vector (turn-start 0)
                      (list :type :step/start :seq 1 :time 2 :data (list :turn 1 :step 1))
                      (list :type :assistant/message :seq 2 :time 8 :surface-op :append
                            :data (list :turn 1 :step 1 :message message
                                        :stream (vector
                                                 (list :type :text-chunks :time0 3 :index 0
                                                       :dt (vector 1) :texts (vector "t0" "t1"))
                                                 (list :type :chunk :time 8
                                                       :chunk (list :type :finish :reason (list :kind :stop))))))
                      (turn-end 3)))
         (text (event-lines log))
         (lines (loop with start = 0
                      for newline = (position #\Newline text :start start)
                      collect (subseq text start newline)
                      while newline
                      do (setf start (1+ newline)))))
    (is (= (length log) (length lines)))
    (dolist (line lines)
      (let ((type (nth-value 0 (json-object-field (json-parse line) "type"))))
        (is (not (search "-chunks" (format nil "~a" type))))))))
