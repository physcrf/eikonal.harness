;;;; suite.lisp --- names, modes, and the open sequence

(in-package #:eikonal.harness.storage.storage-sqlite/tests)

(def-suite storage-sqlite-suite :description "The SQLite storage backend's schema rules.")

(in-suite storage-sqlite-suite)

;;; ---------------------------------------------------------------------------
;;; Identifier segments
;;;

(test a-unit-name-is-a-lowercase-identifier
  (is (unit-name-p "kv"))
  (is (unit-name-p "log_2"))
  (is (not (unit-name-p "Kv")))
  (is (not (unit-name-p "2kv")))
  (is (not (unit-name-p "kv-table")))
  (is (not (unit-name-p "")))
  (is (not (unit-name-p "kv; drop table units"))))

(test a-table-name-is-prefixed-after-validation
  (is (equal "u_kv_messages" (record-table-name "kv" "messages")))
  ;; An invalid segment is refused in both positions, and the message names it.
  (is (search "kv unit name 'Bad' violates" (refusal-of (lambda () (record-table-name "Bad" "t")))))
  (is (search "kv table name 't-1' in unit 'kv' violates"
              (refusal-of (lambda () (record-table-name "kv" "t-1"))))))

(test a-descriptor-is-validated-before-any-name-is-built
  (is (equal '("u_kv_a" "u_kv_b") (validate-unit-descriptor "kv" '("a" "b"))))
  (is (search "kv table name" (refusal-of (lambda ()
                                            (validate-unit-descriptor "kv" '("a" "B")))))))

;;; ---------------------------------------------------------------------------
;;; Journal modes
;;;

(test the-journal-mode-set-excludes-non-durable-modes
  (dolist (mode '(:wal :delete :truncate :persist))
    (is (member mode +journal-modes+ :test #'eq)))
  ;; `memory' and `off' are excluded: they would silently drop the durability guarantee.
  (is (not (member :memory +journal-modes+ :test #'eq)))
  (is (not (member :off +journal-modes+ :test #'eq)))
  (is (equal "WAL" (journal-mode-sql :wal)))
  (is (search "is not a supported journal mode" (refusal-of (lambda () (journal-mode-sql :off))))))

;;; ---------------------------------------------------------------------------
;;; The open sequence
;;;

(test a-fresh-database-is-stamped-last
  (let ((statements (opening-pragmas :wal "/tmp/db" 0)))
    ;; Foreign keys, then the journal mode, then the layout, then the stamp.
    (is (search "foreign_keys = ON" (first statements)))
    (is (search "journal_mode = WAL" (second statements)))
    (is (search "CREATE TABLE IF NOT EXISTS units" (third statements)))
    (is (search "user_version = 1" (car (last statements))))))

(test an-existing-database-is-not-stamped-again
  (let ((statements (opening-pragmas :delete "/tmp/db" 1)))
    (is (notany (lambda (statement) (search "user_version = " statement)) statements))
    (is (search "journal_mode = DELETE" (second statements)))))

(test an-incompatible-version-is-refused-with-both-numbers
  (let ((message (refusal-of (lambda () (opening-pragmas :wal "/tmp/db" 2)))))
    (is (search "has schema version 2, incompatible with this build (1)" message))
    (is (search "/tmp/db" message))))

(eikonal.harness.util.test-support:define-test-runner run-tests storage-sqlite-suite "Harness SQLite storage Common Lisp port")
