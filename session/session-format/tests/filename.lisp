;;;; filename.lisp --- the canonical log basename
;;;;
;;;; Port of tests/filename.spec.ts, two cases.

(in-package #:eikonal.harness.session.session-format/tests)

(in-suite session-format-suite)

(defparameter +safe-integer-bound+ 9007199254740991
  "2^53-1, restated here because one case is about exceeding it.

The module's own copy is not exported, and a test that reached for it would be
testing the constant rather than the boundary.")

(test names-version-zero-without-a-generation-component-and-later-generations-with-vn
  (is (string= "session.jsonl" (session-format-log-filename 0)))
  (is (string= "session.v1.jsonl" (session-format-log-filename 1)))
  (is (string= "session.v27.jsonl" (session-format-log-filename 27)))
  ;; The original's invalid list also holds -0, which is the integer zero here and
  ;; is therefore valid: the sign that JSON.stringify would lose cannot exist in
  ;; Common Lisp, so the case cannot arise rather than being dropped.
  (dolist (invalid (list -1 1.5 (1+ +safe-integer-bound+)))
    (is (signalled-with "non-negative safe integer"
                        (lambda () (session-format-log-filename invalid))))))

(test parses-only-canonical-raw-generation-names
  (is (eql 0 (parse-session-format-log-filename "session.jsonl")))
  (is (eql 1 (parse-session-format-log-filename "session.v1.jsonl")))
  (is (eql 27 (parse-session-format-log-filename "session.v27.jsonl")))
  (is (null (parse-session-format-log-filename "session.v9007199254740992.jsonl")))
  (dolist (name (list "session.v0.jsonl"
                      "session.v01.jsonl"
                      "session.V1.jsonl"
                      "session.v1.backup.jsonl"
                      "session.migration.deadbeef.tmp.jsonl"
                      "session.v1.jsonl.zstd"
                      "session.1.jsonl"))
    (is (null (parse-session-format-log-filename name)))))
