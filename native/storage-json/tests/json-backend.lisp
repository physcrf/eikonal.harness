;;;; json-backend.lisp --- the JSON backend's own spec
;;;;
;;;; Port of `tests/json-backend.spec.ts' plus the shared contract it calls.
;;;;
;;;; The shared conformance suite runs first, against the JSON backend over a
;;;; scratch directory, so every contract clause actually executes.  Then this
;;;; backend's specifics: the two layouts' medium shape, the rollback discipline,
;;;; the legacy bootstrap, and the native service's registration on the hub.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Promises are synchronous, so the "in flight" cases read differently
;;;;     `close drains in-flight writes and blocks in-flight opens' awaits a write
;;;;     and a close that overlap.  Here a write is complete when the call returns
;;;;     and an open completes before a close can run, so the case asserts the
;;;;     guarantee that survives: a unit obtained before a close refuses its next
;;;;     call with CLOSED-ERROR.
;;;;   Refusals are asserted by code or class, not by message text
;;;;     The original matches `/already open/', `/does not declare table/', and a
;;;;     `{code: ...}' object.  Here the conditions are classes with codes, and
;;;;     `SIGNALLED-WITH-CODE' asserts the code.
;;;;   Non-ENOENT read failures are asserted as a signal, not an errno
;;;;     The original matches `{code: 'EISDIR'}' or `{code: 'ENOTDIR'}'.  A Common
;;;;     Lisp stream error carries no errno, so the case asserts that opening (or
;;;;     the lazy load) signals rather than reading the medium as empty.
;;;;   Fixture documents are built with JSON-STRINGIFY
;;;;     The original writes fixtures with `JSON.stringify', which is compact;
;;;;     EIKONAL.HARNESS.UTIL.JSON's writer is compact too, so the fixtures are the same text.
;;;;   The "in flight" payloads are small, not 4 MiB
;;;;     The original repeats a 4 MiB blob to force a write to overlap a close.
;;;;     With synchronous writes there is nothing to overlap, and EIKONAL.HARNESS.UTIL.JSON's
;;;;     reader carries jzon's default one-mebibyte cap on a single string, so the
;;;;     payload is 64 KiB; the assertion — the record landed on disk whole — is
;;;;     unchanged.
;;;;   The plugin is mounted as a native service
;;;;     The original mounts the Cordis plugin `storage-json' with its config and
;;;;     disposes its fiber.  Here the fixture mounts the native storage hub and
;;;;     constructs STORAGE-JSON-SERVICE from the hub instance, the row's
;;;;     configuration, and the host's provide capability, then mounts it through
;;;;     the compat bridge with `:provide nil' because the service itself owns the
;;;;     lifecycle-only service key.  Disposal is still the mounted fiber's, whose
;;;;     DEACTIVATE withdraws the key, unregisters the backend, and closes it, so
;;;;     the case drives exactly the lifecycle a deployment does.

(in-package #:eikonal.harness.native.storage-json/tests)

(in-suite json-storage-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun json-root ()
  "A fresh scratch root for one backend."
  (make-scratch-dir))

(defun shape-descriptor ()
  "The `single'-layout fixture unit: one table `t' and a global slot."
  (list :name "shape" :version 1 :tables #("t") :has-global t))

(defun rec-descriptor ()
  "The `per-record'-layout fixture unit: one table `t' and a global slot."
  (list :name "recs" :version 2 :layout :per-record :tables #("t") :has-global t))

(defun open-unit-on (backend descriptor)
  "Open DESCRIPTOR's unit on BACKEND."
  (kv-open-unit (backend-kv backend) descriptor))

(defun unit-file (root name)
  "The path of unit NAME's whole-unit document under ROOT."
  (make-path root (concatenate 'string name ".json")))

(defun record-file (key)
  "The path of record KEY's document in the fixture `per-record' unit, relative
to a root that must be prepended by the caller."
  (concatenate 'string "recs/t/" key ".json"))

(defun unit-names (path)
  "PATH's file names, sorted."
  (directory-file-names path))

;;; ---------------------------------------------------------------------------
;;; The shared conformance suite
;;; ---------------------------------------------------------------------------

(test kv-backend-contract-json
  "The shared KV backend conformance suite, run against the json backend."
  (run-kv-backend-contract
   "json"
   (lambda ()
     (let ((root (json-root)))
       (make-contract-harness (make-json-storage-backend root)
                              (lambda () (make-json-storage-backend root)))))))

;;; ---------------------------------------------------------------------------
;;; The `single' layout
;;; ---------------------------------------------------------------------------

(test publishes-a-human-readable-pretty-printed-file
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (shape-descriptor))))
    (unit-put-record unit "t" "k" '("hello" "world"))
    (is (string= (read-text-file (unit-file root "shape"))
                 (format nil "{~%  \"unit\": {~%    \"name\": \"shape\",~%    \"version\": 1~%  },~%  \"global\": null,~%  \"tables\": {~%    \"t\": {~%      \"k\": {~%        \"hello\": \"world\"~%      }~%    }~%  }~%}~%")))
    (backend-close backend)
    root))

(test defers-materialization-until-the-first-write
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (open-unit-on backend (shape-descriptor))
    (is (not (probe-file (unit-file root "shape"))))
    (backend-close backend)
    root))

(test rejects-a-malformed-medium
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file (unit-file root "shape") "not json at all")
    (is (signalled-with-code
         :malformed-medium
         (lambda () (open-unit-on backend (shape-descriptor)))))
    (backend-close backend)
    root))

(test rejects-a-foreign-unit-header
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file
     (unit-file root "shape")
     (json-stringify (list "unit" (list "name" "other" "version" 1)
                           "global" 'null "tables" +empty-object+)))
    (is (signalled-with-code
         :malformed-medium
         (lambda () (open-unit-on backend (shape-descriptor)))))
    (backend-close backend)
    root))

(test rejects-double-open-of-one-unit-as-a-caller-error
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (open-unit-on backend (shape-descriptor))
    (is (signalled-with-code
         :unit-already-open
         (lambda () (open-unit-on backend (shape-descriptor)))))
    (backend-close backend)
    root))

(test rolls-back-memory-when-a-publish-fails
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (shape-descriptor))))
    (unit-put-record unit "t" "k" '("v" "committed"))
    (unit-set-global unit '("g" "committed"))
    (let ((path (unit-file root "shape"))
          (backup (make-path root "shape.committed.json")))
      ;; A directory at the publish target rejects atomic replacement.
      (move-file path backup)
      (make-directory path)
      (is (signals-p (lambda () (unit-put-record unit "t" "k" '("v" "rejected")))))
      (is (signals-p (lambda () (unit-put-record unit "t" "k2" '("v" "also rejected")))))
      (is (signals-p (lambda () (unit-delete-record unit "t" "k"))))
      (is (signals-p (lambda () (unit-set-global unit '("g" "rejected")))))
      (sb-posix:rmdir path)
      (move-file backup path)
      (let ((snapshot (unit-load-all unit)))
        (is (wire-equal (snapshot-table snapshot "t") '("k" ("v" "committed"))))
        (is (wire-equal (snapshot-global snapshot) '("g" "committed"))))
      ;; The next successful publish must not carry rejected writes to disk.
      (unit-put-record unit "t" "k3" '("v" "later"))
      (is (not (search "rejected" (read-text-file path)))))
    (backend-close backend)
    root))

(test rejects-undeclared-table-and-global-access-as-caller-errors
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (list :name "shape" :version 1
                                           :tables #("t") :has-global nil))))
    (is (signalled-with-code
         :undeclared-table
         (lambda () (unit-put-record unit "undeclared" "k" +empty-object+))))
    (is (signalled-with-code
         :undeclared-global-slot
         (lambda () (unit-set-global unit +empty-object+))))
    (backend-close backend)
    root))

(test rejects-invalid-unit-and-table-names
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (is (signalled-with-code
         :malformed-medium
         (lambda () (open-unit-on backend (list :name "Bad-Name" :version 1
                                                :tables #("t") :has-global t)))))
    (is (signalled-with-code
         :malformed-medium
         (lambda () (open-unit-on backend (list :name "shape" :version 1
                                                :tables #("ok" "not ok") :has-global t)))))
    (backend-close backend)
    (is (signalled-with-code
         :closed
         (lambda () (open-unit-on backend (shape-descriptor)))))
    root))

(test opens-a-file-missing-a-declared-table-as-that-table-empty
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file
     (unit-file root "contract_unit")
     (json-stringify (list "unit" (list "name" "contract_unit" "version" 3)
                           "global" 'null
                           "tables" (list "alpha" (list "k" 1)))))
    (let ((snapshot (unit-load-all
                     (open-unit-on backend (list :name "contract_unit" :version 3
                                                 :tables #("alpha" "beta") :has-global t)))))
      (is (wire-equal (snapshot-table snapshot "alpha") '("k" 1)))
      (is (wire-equal (snapshot-table snapshot "beta") '())))
    (backend-close backend)
    root))

(test propagates-non-enoent-read-failures
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    ;; A directory where the unit file should be: the read fails.
    (make-directory (unit-file root "shape"))
    (is (signals-p (lambda () (open-unit-on backend (shape-descriptor)))))
    (backend-close backend)
    root))

(test rejects-malformed-table-shapes-and-foreign-versions-distinctly
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (path (unit-file root "shape")))
    (write-text-file path
                     (json-stringify (list "unit" (list "name" "shape" "version" 1)
                                           "global" 'null
                                           "tables" (list "t" #("not" "an" "object")))))
    (is (signalled-with-code :malformed-medium
                             (lambda () (open-unit-on backend (shape-descriptor)))))

    (write-text-file path
                     (json-stringify (list "unit" (list "name" "shape" "version" 9)
                                           "global" 'null "tables" +empty-object+)))
    (is (signalled-with-code :version-mismatch
                             (lambda () (open-unit-on backend (shape-descriptor)))))

    (write-text-file path
                     (json-stringify (list "unit" (list "name" "shape" "version" 1)
                                           "global" 'null)))
    (is (signalled-with-code :malformed-medium
                             (lambda () (open-unit-on backend (shape-descriptor)))))

    (write-text-file path (json-stringify "just a string"))
    (is (signalled-with-code :malformed-medium
                             (lambda () (open-unit-on backend (shape-descriptor)))))
    (backend-close backend)
    root))

(test close-drains-writes-and-a-unit-opened-before-close-refuses-after
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (shape-descriptor))))
    (unit-put-record unit "t" "big"
                     (list "blob" (make-string (* 64 1024) :initial-element #\x)))
    (unit-close unit)
    (let* ((on-disk (json-parse (read-text-file (unit-file root "shape"))))
           (tables (nth-value 0 (json-object-field on-disk "tables")))
           (records (nth-value 0 (json-object-field tables "t")))
           (big-present (nth-value 1 (json-object-field records "big"))))
      (is-true big-present))

    (let* ((backend2 (make-json-storage-backend root))
           (unit2 (open-unit-on backend2 (shape-descriptor))))
      ;; The open completed before the close; the close closes the live unit, so
      ;; the caller's next call refuses.
      (backend-close backend2)
      (is (signalled-with-code
           :closed
           (lambda () (unit-put-record unit2 "t" "x" +empty-object+)))))
    root))

;;; ---------------------------------------------------------------------------
;;; The `per-record' layout
;;; ---------------------------------------------------------------------------

(test stores-one-version-stamped-document-per-record-and-defers-materialization
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (rec-descriptor))))
    ;; A missing directory is the empty unit; nothing is materialized yet.
    (is (wire-equal (snapshot-table (unit-load-all unit) "t") '()))
    (is (eq (snapshot-global (unit-load-all unit)) 'null))
    (unit-put-record unit "t" "k1" '("v" 1))
    (unit-put-record unit "t" "k2" '("v" 2))
    (unit-set-global unit "G")
    (is (string= (read-text-file (make-path root (record-file "k1")))
                 (format nil "{~%  \"version\": 2,~%  \"record\": {~%    \"v\": 1~%  }~%}~%")))
    (is (equal '("k1.json" "k2.json") (unit-names (make-path root "recs/t"))))
    (is (wire-equal (json-parse (read-text-file (make-path root "recs/global.json")))
                    '("version" 2 "record" "G")))
    (let ((snapshot (unit-load-all unit)))
      (is (wire-equal (snapshot-table snapshot "t") '("k1" ("v" 1) "k2" ("v" 2))))
      (is (wire-equal (snapshot-global snapshot) "G")))
    (backend-close backend)
    root))

(test overwrites-and-deletes-one-document-at-a-time-and-persists-across-reopen
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (rec-descriptor))))
    (unit-put-record unit "t" "k" '("v" 1))
    (unit-put-record unit "t" "k" '("v" 2))
    (unit-delete-record unit "t" "missing")
    (unit-close unit)
    (let ((unit2 (open-unit-on backend (rec-descriptor))))
      (is (wire-equal (snapshot-table (unit-load-all unit2) "t") '("k" ("v" 2))))
      (unit-delete-record unit2 "t" "k")
      (is (wire-equal (snapshot-table (unit-load-all unit2) "t") '())))
    (backend-close backend)
    root))

(test rejects-unsafe-keys-and-undeclared-tables-and-enforces-the-closed-guard
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (rec-descriptor))))
    (is (signalled-with-code :unsafe-record-key
                             (lambda () (unit-put-record unit "t" "a/b" +empty-object+))))
    (is (signalled-with-code :unsafe-record-key
                             (lambda () (unit-delete-record unit "t" ".."))))
    (is (signalled-with-code :undeclared-table
                             (lambda () (unit-put-record unit "bogus" "k" +empty-object+))))
    (unit-close unit)
    (is (signalled-with-code :closed
                             (lambda () (unit-put-record unit "t" "k" +empty-object+))))
    (is (signalled-with-code :closed (lambda () (unit-delete-record unit "t" "k"))))
    (is (signalled-with-code :closed (lambda () (unit-set-global unit "x"))))
    (is (signalled-with-code :closed (lambda () (unit-load-all unit))))
    (backend-close backend)
    root))

(test discards-foreign-documents-on-open
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (rec-descriptor))))
    (unit-put-record unit "t" "good" '("v" 1))
    (unit-close unit)
    (write-text-file (make-path root (record-file "stale"))
                     (json-stringify (list "version" 1 "record" (list "v" 0))))
    (write-text-file (make-path root (record-file "broken")) "{oops")
    (write-text-file (make-path root (record-file "scalar")) (json-stringify 5))
    (write-text-file (make-path root (record-file "unsafe%2Fkey"))
                     (json-stringify (list "version" 2 "record" (list "v" 0))))
    (write-text-file (make-path root "recs/t/not-json.txt") "ignored")
    (write-text-file (make-path root "recs/global.json")
                     (json-stringify (list "version" 1 "record" "old")))
    ;; Stray unit-root entries: an undeclared directory and a non-document file.
    (make-directory (make-path root "recs/stray-dir"))
    (write-text-file (make-path root "recs/stray.txt") "ignored")
    (let ((snapshot (unit-load-all (open-unit-on backend (rec-descriptor)))))
      (is (wire-equal (snapshot-table snapshot "t") '("good" ("v" 1))))
      (is (eq (snapshot-global snapshot) 'null)))
    (backend-close backend)
    root))

(test propagates-non-enoent-read-failures-and-refuses-an-undeclared-global
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    ;; A file where the unit directory should be: the lazy loadAll fails.
    (write-text-file (make-path root "recs") "not a directory")
    (let ((unit (open-unit-on backend (rec-descriptor))))
      (is (signals-p (lambda () (unit-load-all unit))))
      (unit-close unit))
    (let ((unit2 (open-unit-on backend (list :name "plain" :version 1
                                             :layout :per-record :tables #("t")
                                             :has-global nil))))
      (is (signalled-with-code :undeclared-global-slot
                               (lambda () (unit-set-global unit2 "x")))))
    (backend-close backend)
    root))

(test close-is-idempotent-and-an-unreadable-record-reads-as-absent
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (rec-descriptor))))
    (unit-put-record unit "t" "big"
                     (list "blob" (make-string (* 64 1024) :initial-element #\x)))
    (unit-close unit)
    (unit-close unit)
    (let ((on-disk (json-parse (read-text-file (make-path root (record-file "big"))))))
      (is (wire-equal (nth-value 0 (json-object-field on-disk "record"))
                      (list "blob" (make-string (* 64 1024) :initial-element #\x)))))
    (backend-close backend)
    root))

(test reads-an-unreadable-record-document-as-absent
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    ;; A directory where the record document should be: the read fails.
    (make-directory (make-path root "recs"))
    (make-directory (make-path root "recs/t"))
    (make-directory (make-path root "recs/t/locked.json"))
    (let ((snapshot (unit-load-all (open-unit-on backend (rec-descriptor)))))
      (is (wire-equal (snapshot-table snapshot "t") '()))
      (is (eq (snapshot-global snapshot) 'null)))
    (backend-close backend)
    root))

;;; ---------------------------------------------------------------------------
;;; The legacy whole-unit bootstrap
;;; ---------------------------------------------------------------------------

(test bootstraps-an-empty-tree-from-a-legacy-file-and-preserves-it
  (let* ((root (json-root))
         (legacy (json-stringify
                  (list "unit" (list "name" "recs" "version" 2)
                        "global" 'null
                        "tables" (list "t" (list "old1" (list "v" 1)
                                                 "old2" (list "v" 2))
                                       "undeclared" (list "k" (list "v" 0))))))
         (backend (make-json-storage-backend root)))
    (write-text-file (make-path root "recs.json") legacy)
    (let ((unit (open-unit-on backend (rec-descriptor))))
      (is (wire-equal (snapshot-table (unit-load-all unit) "t")
                      '("old1" ("v" 1) "old2" ("v" 2))))
      (is (string= (read-text-file (make-path root "recs.json")) legacy))
      (unit-close unit))
    (let ((unit2 (open-unit-on backend (rec-descriptor))))
      (is (wire-equal (snapshot-table (unit-load-all unit2) "t")
                      '("old1" ("v" 1) "old2" ("v" 2)))))
    (backend-close backend)
    root))

(test bootstraps-from-a-legacy-file-only-when-its-stored-version-is-accepted
  (let* ((legacy (json-stringify
                  (list "unit" (list "name" "recs" "version" 3)
                        "global" 'null
                        "tables" (list "t" (list "old" (list "v" 1))))))
         (root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file (make-path root "recs.json") legacy)
    (let ((unit (open-unit-on backend (rec-descriptor))))
      (is (wire-equal (snapshot-table (unit-load-all unit) "t") '()))
      (is (not (probe-file (make-path root (record-file "old")))))
      (is (string= (read-text-file (make-path root "recs.json")) legacy))
      (unit-close unit))
    (backend-close backend)

    ;; The same file bootstraps once version 3 is declared read-compatible, and
    ;; the migrated documents are stamped with the current version.
    (let* ((root2 (json-root))
           (backend2 (make-json-storage-backend root2))
           (compat (list :name "recs" :version 4 :layout :per-record
                         :tables #("t") :has-global t :compatible-versions #(3))))
      (write-text-file (make-path root2 "recs.json") legacy)
      (let ((unit2 (open-unit-on backend2 compat)))
        (is (wire-equal (snapshot-table (unit-load-all unit2) "t") '("old" ("v" 1))))
        (is (wire-equal (json-parse (read-text-file (make-path root2 (record-file "old"))))
                        '("version" 4 "record" ("v" 1))))
        (unit-close unit2))
      (backend-close backend2))
    root))

(test ignores-the-legacy-file-when-any-new-document-path-exists
  (let* ((root (json-root))
         (legacy (json-stringify
                  (list "unit" (list "name" "recs" "version" 2)
                        "global" 'null
                        "tables" (list "t" (list "old" (list "v" 1))))))
         (backend (make-json-storage-backend root)))
    (write-text-file (make-path root "recs.json") legacy)
    (make-directory (make-path root "recs"))
    (make-directory (make-path root "recs/t"))
    (write-text-file (make-path root (record-file "broken")) "{oops")
    (let ((snapshot (unit-load-all (open-unit-on backend (rec-descriptor)))))
      (is (wire-equal (snapshot-table snapshot "t") '()))
      (is (not (probe-file (make-path root (record-file "old")))))
      (is (string= (read-text-file (make-path root "recs.json")) legacy)))
    (backend-close backend)
    root))

(test leaves-a-foreign-shapeless-or-malformed-legacy-file-alone
  ;; A foreign unit header.
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file (make-path root "recs.json")
                     (json-stringify (list "unit" (list "name" "other" "version" 3)
                                           "tables" +empty-object+)))
    (is (wire-equal (snapshot-table (unit-load-all (open-unit-on backend (rec-descriptor))) "t")
                    '()))
    (is (search "other" (read-text-file (make-path root "recs.json"))))
    (backend-close backend))

  ;; No unit header at all.
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file (make-path root "recs.json")
                     (json-stringify (list "tables" (list "t" (list "k" (list "v" 1))))))
    (is (wire-equal (snapshot-table (unit-load-all (open-unit-on backend (rec-descriptor))) "t")
                    '()))
    (is (search "tables" (read-text-file (make-path root "recs.json"))))
    (backend-close backend))

  ;; A directory where the legacy file should be: the migration read fails.
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (make-directory (make-path root "recs.json"))
    (is (signals-p (lambda () (unit-load-all (open-unit-on backend (rec-descriptor))))))
    (backend-close backend))

  ;; Not JSON at all.
  (let* ((root (json-root))
         (backend (make-json-storage-backend root)))
    (write-text-file (make-path root "recs.json") "not json at all")
    (is (wire-equal (snapshot-table (unit-load-all (open-unit-on backend (rec-descriptor))) "t")
                    '()))
    (is (string= (read-text-file (make-path root "recs.json")) "not json at all"))
    (backend-close backend))

  ;; A current-version stamp but a shapeless tables value.
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (path (make-path root "recs.json")))
    (write-text-file path
                     (json-stringify (list "unit" (list "name" "recs" "version" 2)
                                           "tables" "not an object")))
    (let ((unit (open-unit-on backend (rec-descriptor))))
      (is (wire-equal (snapshot-table (unit-load-all unit) "t") '()))
      (is (search "not an object" (read-text-file path)))
      (unit-close unit))
    (write-text-file path
                     (json-stringify (list "unit" (list "name" "recs" "version" 2)
                                           "tables" 'null)))
    (is (wire-equal (snapshot-table (unit-load-all (open-unit-on backend (rec-descriptor))) "t")
                    '()))
    (backend-close backend)))

;;; ---------------------------------------------------------------------------
;;; Backup
;;; ---------------------------------------------------------------------------

(test backup-record-moves-the-document-aside
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (unit (open-unit-on backend (rec-descriptor))))
    (unit-put-record unit "t" "k" '("v" 1))
    (let ((moved (unit-backup-record unit "t" "k")))
      (is (backup-name-p moved))
      (is (wire-equal (json-parse (read-text-file moved)) '("version" 2 "record" ("v" 1)))))
    (is (not (probe-file (make-path root (record-file "k")))))
    ;; The moved file no longer ends in .json, so it reads as absent...
    (is (wire-equal (snapshot-table (unit-load-all unit) "t") '()))
    ;; ...and the key is free for a fresh write.
    (unit-put-record unit "t" "k" '("v" 2))
    (is (wire-equal (snapshot-table (unit-load-all unit) "t") '("k" ("v" 2))))
    (is (signalled-with-code :unsafe-record-key
                             (lambda () (unit-backup-record unit "t" "a/b"))))
    (unit-close unit)
    (is (signalled-with-code :closed
                             (lambda () (unit-backup-record unit "t" "k"))))
    (backend-close backend)
    root))

(test reads-documents-stamped-with-a-declared-compat-version-and-stamps-writes-current
  (let* ((root (json-root))
         (backend (make-json-storage-backend root))
         (compat (list :name "recs" :version 2 :layout :per-record
                       :tables #("t") :has-global t :compatible-versions #(1))))
    (make-directory (make-path root "recs"))
    (make-directory (make-path root "recs/t"))
    (write-text-file (make-path root (record-file "oldrec"))
                     (json-stringify (list "version" 1 "record" (list "v" "old"))))
    (write-text-file (make-path root (record-file "ancient"))
                     (json-stringify (list "version" 0 "record" (list "v" "no"))))
    (let ((unit (open-unit-on backend compat)))
      ;; Version 1 is declared compat and is served; version 0 is not.
      (is (wire-equal (snapshot-table (unit-load-all unit) "t") '("oldrec" ("v" "old"))))
      (unit-put-record unit "t" "oldrec" '("v" "new"))
      (is (wire-equal (json-parse (read-text-file (make-path root (record-file "oldrec"))))
                      '("version" 2 "record" ("v" "new")))))
    (backend-close backend)
    root))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(defun mount-native-hub (ctx)
  "Mount the native storage hub under the consumer-visible `storage' symbol."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list (eikonal.harness.native.storage:make-storage-hub))
         :provide (list (cons :storage-hub
                              'eikonal.harness.storage.storage:storage)))))

(defun mount-json-service (ctx root)
  "Mount the native JSON backend service over the hub already mounted on CTX.

The service takes the hub instance and the row's configuration as constructor
arguments, and the host's provide capability as a function, so the lifecycle-only
service key is registered on the tree exactly as the plugin registered it.  The
adapter mounts the instance with `:provide nil' because the service owns that key
itself.  Answers (VALUES FIBER SERVICE)."
  (let ((service (make-storage-json-service
                  :hub (cordis:context-get
                        ctx 'eikonal.harness.storage.storage:storage)
                  :configuration (list :root root)
                  :provide (lambda (key value)
                             (cordis:context-provide ctx key value)))))
    (values
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list service) :provide nil))
     service)))

(test registers-on-the-hub-via-the-service-and-closes-on-dispose
  (let* ((ctx (cordis:make-context))
         (root (json-root)))
    (mount-native-hub ctx)
    (multiple-value-bind (fiber service) (mount-json-service ctx root)
      (declare (ignore service))
      (let* ((hub (cordis:context-get ctx 'eikonal.harness.storage.storage:storage))
             (backend (backend-registry-get (storage-backend-registry hub) "json")))
        (is (eq backend (cordis:context-get ctx (storage-backend-service-key "json"))))
        (let ((unit (open-unit-on backend (shape-descriptor))))
          (unit-put-record unit "t" "k" '("v" 1))
          (cordis:fiber-dispose fiber)
          (is (signalled-with-code
               :backend-not-found
               (lambda () (backend-registry-get (storage-backend-registry hub) "json"))))
          (is (null (cordis:context-get ctx (storage-backend-service-key "json"))))
          (is (signalled-with-code
               :closed
               (lambda () (unit-put-record unit "t" "x" +empty-object+)))))))
    root))
