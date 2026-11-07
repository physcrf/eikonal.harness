;;;; migration.lisp --- admission and migration-refusal coverage
;;;;
;;;; Ports the cases of `content-admission.spec.ts', `v3-event-admission.spec.ts',
;;;; and `migration-refusal.spec.ts' that run through this backend, plus the
;;;; current-generation admission the v3 layer owns.  All three upstream files
;;;; drive the plugin or `scanLog'; this file keeps the plugin-level cases and
;;;; the row-admission refusals that phase A's `scanLog unit' block did not
;;;; already cover.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Synchronous, uncompressed, no signals, no mocks
;;;;     Each case awaits its call directly and its source is the uncompressed
;;;;     container; the compressed container's own admission and refusal cases are
;;;;     in `tests/zstd.lisp'.  The upstream files inject `readdir'/`stat'/
;;;;     `readFile' failures and gate in-flight reads through module mocks; none of
;;;;     those seams exist here, so no case that needs one is ported.
;;;;
;;;; The five released-fixture specs — `content-admission', `v2-ptc-migration',
;;;; `v2-system-migration', `multi-edge-publication' and `migration-refusal' —
;;;; are ported in full (the uncompressed arm) in `tests/released-migration.lisp';
;;;; this file keeps the plugin-level admission cases that are not tied to a
;;;; released fixture.
;;;;
;;;; Not ported from `v3-event-admission.spec.ts', with the reason:
;;;;   - 'refuses a complete required %s EOF row' and the `scan, read and write
;;;;     refuse required %s after "<corruption>"' loops are phase A's `scanLog
;;;;     unit' block plus a mocked-inode check; the retained ignorable case is
;;;;     ported below.
;;;;   - the malformed-system-payload cases inject a storage failure through a
;;;;     module mock, which this port has no seam for.

(in-package #:eikonal.harness.session.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

(test refuses-a-native-v3-row-with-a-retired-required-ptc-tag
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f)))
    (write-text (raw-path root nil "ptc")
                (json-seq (list (to-header-line (meta-header "ptc"))
                                (list :type :tool/code-dispatch-start :seq 0 :time 1
                                      :data (list :turn 1)))))
    ;; A retired required tag is refused by the native V4 admission before the
    ;; vocabulary test can call it unknown.
    (is (signalled-with "retired event type" (lambda () (read-events-of backend "ptc"))))
    (fixture-dispose f)))

(test retains-an-ignorable-unknown-event-through-scanning-and-an-append
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (m (meta-header "ignorable")))
    (write-text (raw-path root nil "ignorable")
                (json-seq (list (to-header-line m)
                                (turn-start 0)
                                (list :type :foreign/telemetry :seq 1 :time 2
                                      :ignorable t :data (list :payload t))
                                (turn-end 2))))
    (let ((events (read-events-of backend "ignorable")))
      (is (same #(:turn/start :foreign/telemetry :turn/end)
                (map 'vector (lambda (event) (getf event :type)) events))))
    ;; A provider append continues after the retained ignorable event.
    (let ((writer (session-persistence-open backend "ignorable" :write)))
      (session-handle-append writer (backend-second-turn 3))
      (is (same #(0 1 2 3 4) (map 'vector (lambda (event) (getf event :seq))
                                  (session-handle-read-result-events (session-handle-read writer)))))
      (session-handle-close writer))
    (fixture-dispose f)))

(test refuses-a-v2-source-containing-the-legacy-request-header-delta-event
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root nil "v2-legacy" 2 :none))
         (bytes (json-seq (list (list :type :session :version 2 :id "v2-legacy" :created-at 1000
                                      :is-seeded nil :delegation-depth 0)
                                (turn-start 0)
                                (list :type :request/header-delta :seq 1 :time 2
                                      :data (list :config (list :model "legacy")))
                                (turn-end 2)))))
    (write-octets source bytes)
    (is (signals-p (lambda () (session-persistence-open backend "v2-legacy" :read))))
    ;; A refused migration leaves the source and publishes nothing.
    (is (equalp bytes (file-octets source)))
    (is (not (exists-p (raw-path root nil "v2-legacy"))))
    (fixture-dispose f)))

(test refuses-a-v2-source-whose-committed-body-is-invalid
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root nil "v2-corrupt" 2 :none))
         (bytes (octets (json-stringify (list :type :session :version 2 :id "v2-corrupt" :created-at 1000
                                              :is-seeded nil :delegation-depth 0))
                        (string #\Newline)
                        "{not json" (string #\Newline)
                        (json-stringify (turn-end 1)) (string #\Newline))))
    (write-octets source bytes)
    (is (signals-p (lambda () (session-persistence-open backend "v2-corrupt" :read))))
    (is (equalp bytes (file-octets source)))
    (is (not (exists-p (raw-path root nil "v2-corrupt"))))
    (fixture-dispose f)))

(test serves-a-header-only-empty-v2-source-without-publishing
  (let* ((f (mount-jsonl)) (root (backend-fixture-root f)) (backend (backend-fixture-backend f))
         (source (generation-log-path root nil "v2-empty" 2 :none))
         (bytes (json-seq (list (list :type :session :version 2 :id "v2-empty" :created-at 1000
                                      :is-seeded nil :delegation-depth 0)))))
    (write-octets source bytes)
    ;; A header-only historical generation is a valid empty log: the read is
    ;; served, and a read never publishes the successor.
    (is (same #() (read-events-of backend "v2-empty")))
    (is (equalp bytes (file-octets source)))
    (is (not (exists-p (raw-path root nil "v2-empty"))))
    (fixture-dispose f)))
