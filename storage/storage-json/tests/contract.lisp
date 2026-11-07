;;;; contract.lisp --- the shared KV backend conformance harness
;;;;
;;;; Port of `packages/storage/storage/tests/contract.ts', the suite every KV
;;;; backend runs so both implementations are held to identical semantics — which
;;;; the hub deliberately left unported until its first consumer appeared.
;;;;
;;;; Differences from the original:
;;;;
;;;;   It is a function called from a test, not a suite of `it' cases
;;;;     `runKvBackendContract's `describe' registers five independent `it' cases
;;;;     at call time.  FiveAM registers tests statically, so this is a function
;;;;     that runs the five clauses with `is' from inside the backend's own test;
;;;;     every clause still runs and its assertions are recorded against that
;;;;     test.  Under a passing run the difference is invisible, and a bug still
;;;;     fails the run.
;;;;   The harness is a struct with a backend and a reopen thunk
;;;;     `KvBackendContractHarness' becomes `CONTRACT-HARNESS': BACKEND is a fresh
;;;;     backend over an empty medium, REOPEN answers a NEW backend over the same
;;;;     medium, which is the crash simulation.
;;;;   Comparisons ignore object key order
;;;;     `toEqual' ignores an object's key order; a plist here does not, and the
;;;;     per-record layout reads its tree in `readdir' order, so `WIRE-EQUAL' is
;;;;     what makes the clauses assert what `toEqual' asserted.
;;;;   Version and closed refusals are caught by code
;;;;     The original matches `{code: 'version-mismatch'}' and `{code: 'closed'}';
;;;;     `SIGNALLED-WITH-CODE' is the port's equivalent.

(in-package #:eikonal.harness.storage.storage-json/tests)

(in-suite json-storage-suite)

(defstruct (contract-harness (:constructor make-contract-harness (backend reopen)))
  (backend nil)
  (reopen nil))

(defparameter +contract-descriptor+
  (list :name "contract_unit" :version 3 :tables #("alpha" "beta") :has-global t)
  "The unit every conformance clause opens.

Two tables and a global slot, so the whole-unit shape, the per-record layout, and
the global singleton are all exercised.")

(defun run-kv-backend-contract (label create)
  "Run the shared KV backend conformance suite against LABEL's backend.

CREATE is a thunk answering a fresh CONTRACT-HARNESS per clause: a backend over an
empty medium plus a thunk that opens a NEW backend over the SAME medium, as after
a process restart.  Called from within a test, so the clauses' assertions are
recorded against it."
  (declare (ignorable label))
  (flet ((open-contract-unit (backend)
           (kv-open-unit (backend-kv backend) +contract-descriptor+)))

    ;; Opens a missing unit as empty and serves loadAll immediately.
    (let* ((harness (funcall create))
           (backend (contract-harness-backend harness))
           (snapshot (unit-load-all (open-contract-unit backend))))
      (is (wire-equal (snapshot-table snapshot "alpha") '()))
      (is (wire-equal (snapshot-table snapshot "beta") '()))
      (is (eq (snapshot-global snapshot) 'null))
      (backend-close backend))

    ;; Round-trips records and global durably across reopen.
    (let* ((harness (funcall create))
           (backend (contract-harness-backend harness))
           (unit (open-contract-unit backend)))
      (unit-put-record unit "alpha" "k1" '("n" 1))
      (unit-put-record unit "alpha" "k2" '("n" 2))
      (unit-put-record unit "beta" "weird key / with:stuff" '("ok" t))
      (unit-set-global unit '("counter" 7))
      (backend-close backend)
      (let* ((reopened (funcall (contract-harness-reopen harness)))
             (snapshot (unit-load-all (open-contract-unit reopened))))
        (is (wire-equal (snapshot-table snapshot "alpha")
                        '("k1" ("n" 1) "k2" ("n" 2))))
        (is (wire-equal (snapshot-table snapshot "beta")
                        '("weird key / with:stuff" ("ok" t))))
        (is (wire-equal (snapshot-global snapshot) '("counter" 7)))
        (backend-close reopened)))

    ;; putRecord overwrites and deleteRecord is idempotent.
    (let* ((harness (funcall create))
           (backend (contract-harness-backend harness))
           (unit (open-contract-unit backend)))
      (unit-put-record unit "alpha" "k" '("v" "old"))
      (unit-put-record unit "alpha" "k" '("v" "new"))
      (unit-delete-record unit "alpha" "k")
      (unit-delete-record unit "alpha" "k")
      (unit-delete-record unit "alpha" "never-existed")
      (is (wire-equal (snapshot-table (unit-load-all unit) "alpha") '()))
      (backend-close backend))

    ;; Rejects a version mismatch on reopen without touching the data.
    (let* ((harness (funcall create))
           (backend (contract-harness-backend harness))
           (unit (open-contract-unit backend)))
      (unit-put-record unit "alpha" "k" '("v" 1))
      (backend-close backend)
      (let* ((reopened (funcall (contract-harness-reopen harness)))
             (mismatch (list :name "contract_unit" :version 4
                             :tables #("alpha" "beta") :has-global t)))
        (is (signalled-with-code
             :version-mismatch
             (lambda () (kv-open-unit (backend-kv reopened) mismatch))))
        (let ((snapshot (unit-load-all (open-contract-unit reopened))))
          (is (wire-equal (snapshot-table snapshot "alpha") '("k" ("v" 1)))))
        (backend-close reopened)))

    ;; Rejects operations after unit close, and close is idempotent.
    (let* ((harness (funcall create))
           (backend (contract-harness-backend harness))
           (unit (open-contract-unit backend)))
      (unit-close unit)
      (unit-close unit)
      (is (signalled-with-code
           :closed
           (lambda () (unit-put-record unit "alpha" "k" +empty-object+))))
      (is (signalled-with-code :closed (lambda () (unit-load-all unit))))
      (backend-close backend)
      (backend-close backend))))
