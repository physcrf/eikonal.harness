;;;; domain.lisp --- the declaration, the facility, the domain, and its writes
;;;;
;;;; Port of `packages/storage/storage-domain/tests/domain.spec.ts'.  Every case
;;;; keeps the original's name and the behavior it pinned; the two places where a
;;;; case could not be written the same way are marked at the case.
;;;;
;;;; `tests/invariant.spec.ts' has no counterpart, with every package's invariant
;;;; companion: see log.md §4.3.

(in-package #:eikonal.harness.storage.storage-domain/tests)

(in-suite storage-domain-suite)

;;; ---------------------------------------------------------------------------
;;; The schemas the suite declares its domains with
;;; ---------------------------------------------------------------------------
;;; schemastery marks nothing required by default where zod marks every field
;;; required, so a field the original declared with `z.string()' is
;;; SCHEMA-REQUIRED here; `z.number().int()' is a number stepping by one.

(defparameter +item-schema+
  (schemastery:schema-object
   (list :label (schemastery:schema-required (schemastery:schema-string))
         :count (schemastery:schema-required
                 (schemastery:schema-step (schemastery:schema-number) 1)))))

(defparameter +settings-schema+
  (schemastery:schema-object
   (list :theme (schemastery:schema-required (schemastery:schema-string)))))

(defparameter +spec+
  (domain-define
   (list :name "demo" :version 1
         :global (list :schema +settings-schema+ :initial (list :theme "plain"))
         :tables (list "items" (make-domain-table +item-schema+)))))

(defparameter +bare-spec+
  (domain-define
   (list :name "bare" :version 1
         :tables (list "rows" (make-domain-table +item-schema+)))))

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defstruct (domain-harness (:constructor make-domain-harness (ctx backend facility changes)))
  (ctx nil)
  (backend nil)
  (facility nil)
  (changes nil))


(defun mount-native-hub (ctx)
  "Mount the native storage hub under the consumer-visible `storage' symbol."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list (eikonal.harness.native.storage:make-storage-hub))
         :provide (list (cons :storage-hub
                              'eikonal.harness.storage.storage:storage)))))

(defun build-harness (&key pool config)
  "Boot a context with the storage hub, one memory backend, and a facility over it.

The facility is mounted, not merely constructed: the original's package invariant
resolved the form through the hub to cross-check every emission, and mounting is
also what a consumer would find."
  (let* ((ctx (cordis:make-context))
         (storage-fiber (mount-native-hub ctx))
         (backend (make-memory-storage-backend (or pool (make-memory-media-pool))))
         (recorder (make-change-recorder)))
    (declare (ignore storage-fiber))
    (backend-registry-register
     (storage-backend-registry (cordis:context-get ctx 'storage)) "memory" backend)
    (let ((facility (make-domain-facility
                     ctx (append config (list :backend "memory" :routes '())))))
      (storage-mount-form (cordis:context-get ctx 'storage) :domain facility)
      (cordis:context-on ctx 'domain/changed (lambda (change) (record-change recorder change)))
      (make-domain-harness ctx backend facility recorder))))

(defun harness.media (harness)
  "The shared media pool HARNESS's backend serves."
  (memory-backend-pool (domain-harness-backend harness)))

(defun demo-records (harness table)
  "TABLE's records on the `demo' medium of HARNESS, as the double stores them."
  (gethash table
           (memory-medium-tables (gethash "demo" (memory-pool-media (harness.media harness))))))

;;; ---------------------------------------------------------------------------
;;; Declaring a domain
;;; ---------------------------------------------------------------------------

(test invalid-names-and-versions-are-refused-loudly
  (is (signalled-domain-code :invalid-name
                             (lambda ()
                               (domain-define (list :name "Bad-Name" :version 1 :tables '())))))
  (is (signalled-domain-code :invalid-version
                             (lambda ()
                               (domain-define (list :name "ok" :version 1.5 :tables '())))))
  (is (signalled-domain-code :invalid-table-name
                             (lambda ()
                               (domain-define (list :name "ok" :version 1
                                                    :tables (list "Bad Table"
                                                                  (make-domain-table
                                                                   +item-schema+))))))))

(test a-global-schema-that-accepts-null-is-refused
  ;; The medium's never-written sentinel is the null symbol, so a global schema
  ;; that accepts it would make a stored null revert to `initial' on reopen.
  (is (signalled-domain-code :nullable-global
                             (lambda ()
                               (domain-define (list :name "ok" :version 1
                                                    :global (list :schema (schemastery:schema-any)
                                                                  :initial nil)
                                                    :tables '()))))))

(test compatible-versions-are-validated-and-projected
  (is (signalled-domain-code :invalid-compatible-versions
                             (lambda ()
                               (domain-define (list :name "ok" :version 2
                                                    :compatible-versions (list 1.5)
                                                    :tables '())))))
  (is (signalled-domain-code :invalid-compatible-versions
                             (lambda ()
                               (domain-define (list :name "ok" :version 2
                                                    :compatible-versions (list 2)
                                                    :tables '())))))
  (is (signalled-domain-code :invalid-compatible-versions
                             (lambda ()
                               (domain-define (list :name "ok" :version 2
                                                    :compatible-versions (list -1)
                                                    :tables '())))))
  (is (equalp #(0 1)
              (getf (domain-descriptor
                     (domain-define (list :name "ok" :version 2
                                          :compatible-versions (list 0 1)
                                          :tables '())))
                    :compatible-versions)))
  ;; An undeclared set is absent from the descriptor.
  (is (not (plist-has-key-p (domain-descriptor +spec+) :compatible-versions))))

(test an-unknown-invalid-records-policy-is-refused
  (is (signalled-domain-code :invalid-invalid-records
                             (lambda ()
                               (domain-define (list :name "ok" :version 1
                                                    :invalid-records "zap"
                                                    :tables '()))))))

(test an-invalid-layout-is-refused-and-a-declared-one-is-projected
  ;; A spec built from configuration can carry any value; the union of layouts is
  ;; a compile-time constraint upstream and has no runtime presence.
  (is (signalled-domain-code :invalid-layout
                             (lambda ()
                               (domain-define (list :name "ok" :version 1
                                                    :layout "every-record"
                                                    :tables '())))))
  (is (eq :per-record
          (getf (domain-descriptor
                 (domain-define (list :name "per" :version 1
                                      :layout :per-record :tables '())))
                :layout)))
  ;; The default (single) layout is absent from the descriptor.
  (is (not (plist-has-key-p (domain-descriptor +spec+) :layout))))

;;; ---------------------------------------------------------------------------
;;; Opening a domain
;;; ---------------------------------------------------------------------------

(test opening-reads-back-stored-records-and-refuses-a-second-open
  (let* ((harness (build-harness))
         (facility (domain-harness-facility harness))
         (domain (domain-facility-open facility +spec+)))
    (kv-table-put (domain-table domain "items") "a" (list :label "first" :count 1))
    (is (signalled-domain-code :already-open
                               (lambda () (domain-facility-open facility +spec+))))
    (is (equal (list :label "first" :count 1)
               (kv-table-get (domain-table domain "items") "a")))))

(test routing-is-per-domain-name-and-an-unregistered-target-fails-loud
  (let ((harness (build-harness :config (list :routes (list "demo" "nonexistent")))))
    (is (signalled-storage-code :backend-not-found
                                (lambda ()
                                  (domain-facility-open (domain-harness-facility harness)
                                                        +spec+)))))
  ;; A healthy facility opens the same spec, so a failed open is not left behind.
  (let ((healthy (build-harness)))
    (is (typep (domain-facility-open (domain-harness-facility healthy) +spec+)
               'domain))))

(test a-backend-without-the-kv-facet-is-refused
  (let* ((harness (build-harness :config (list :backend "nokv")))
         (ctx (domain-harness-ctx harness)))
    (backend-registry-register
     (storage-backend-registry (cordis:context-get ctx 'storage))
     "nokv" (make-instance 'no-facet-backend))
    (is (signalled-domain-code :facet-unsupported
                               (lambda ()
                                 (domain-facility-open (domain-harness-facility harness)
                                                       +spec+))))))

(test an-omitted-route-table-falls-back-to-the-default-backend
  ;; A second, unmounted facility whose config omits `routes' entirely.  Opening
  ;; emits no event, so the mounted facility's listeners never consult it.
  (let* ((harness (build-harness))
         (routeless (make-domain-facility (domain-harness-ctx harness)
                                          (list :backend "memory"))))
    (is (typep (domain-facility-open routeless +bare-spec+) 'domain))))

(test a-table-the-backend-omitted-from-load-all-is-empty
  ;; A sparse backend: `loadAll' omits its declared table keys entirely instead of
  ;; answering them as empty objects.
  (let* ((harness (build-harness :config (list :backend "sparse"))))
    (backend-registry-register
     (storage-backend-registry (cordis:context-get (domain-harness-ctx harness) 'storage))
     "sparse" (make-instance 'sparse-backend))
    (let ((domain (domain-facility-open (domain-harness-facility harness) +bare-spec+)))
      (is (zerop (kv-table-size (domain-table domain "rows")))))))

(test a-stored-record-that-fails-its-schema-is-refused-with-its-location
  (let* ((pool (make-memory-media-pool))
         (harness (build-harness :pool pool))
         (domain (domain-facility-open (domain-harness-facility harness) +spec+)))
    (kv-table-put (domain-table domain "items") "bad" (list :label "x" :count 2))
    (setf (gethash "bad" (demo-records harness "items"))
          (list :label "x" :count "NaN"))
    (let* ((reopened (build-harness :pool pool))
           (condition (signalled-condition
                       (lambda ()
                         (domain-facility-open (domain-harness-facility reopened) +spec+)))))
      (is (typep condition 'domain-invalid-record-error))
      (is (string= "items" (domain-invalid-record-error-table condition)))
      (is (string= "bad" (domain-invalid-record-error-key condition))))))

(test backup-and-skip-still-refuses-when-the-backend-cannot-move-documents
  ;; The memory backend has no backupRecord, so the declared policy cannot apply
  ;; and the open falls back to failing loud.
  (let ((salvage-spec
          (domain-define
           (list :name "salvage" :version 1
                 :invalid-records :backup-and-skip
                 :tables (list "items" (make-domain-table +item-schema+)))))
        (pool (make-memory-media-pool)))
    (let* ((harness (build-harness :pool pool))
           (domain (domain-facility-open (domain-harness-facility harness) salvage-spec)))
      (kv-table-put (domain-table domain "items") "bad" (list :label "x" :count 2)))
    (setf (gethash "bad"
                   (gethash "items"
                            (memory-medium-tables
                             (gethash "salvage" (memory-pool-media pool)))))
          (list :label "x" :count "NaN"))
    (let* ((reopened (build-harness :pool pool))
           (condition (signalled-condition
                       (lambda ()
                         (domain-facility-open (domain-harness-facility reopened)
                                               salvage-spec)))))
      (is (typep condition 'domain-invalid-record-error))
      (is (string= "items" (domain-invalid-record-error-table condition)))
      (is (string= "bad" (domain-invalid-record-error-key condition))))))

(test a-stored-global-that-fails-its-schema-carries-the-global-marker
  (let ((pool (make-memory-media-pool)))
    (setf (gethash "demo" (memory-pool-versions pool)) 1)
    (setf (gethash "demo" (memory-pool-media pool))
          (make-memory-medium :global (list :theme 42)))
    (let* ((harness (build-harness :pool pool))
           (condition (signalled-condition
                       (lambda ()
                         (domain-facility-open (domain-harness-facility harness) +spec+)))))
      (is (typep condition 'domain-invalid-record-error))
      (is (string= "" (domain-invalid-record-error-table condition)))
      (is (string= "" (domain-invalid-record-error-key condition))))))

(test a-backend-version-mismatch-passes-through
  (let ((pool (make-memory-media-pool)))
    (setf (gethash "demo" (memory-pool-versions pool)) 7)
    (let ((harness (build-harness :pool pool)))
      (is (signalled-storage-code :version-mismatch
                                  (lambda ()
                                    (domain-facility-open (domain-harness-facility harness)
                                                          +spec+)))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(test the-plugin-uses-only-the-default-backend-when-routes-are-omitted
  (let* ((ctx (cordis:make-context))
         (storage-fiber (mount-native-hub ctx))
         (backend (make-memory-storage-backend)))
    (declare (ignore storage-fiber))
    (backend-registry-register
     (storage-backend-registry (cordis:context-get ctx 'storage)) "memory" backend)
    (let ((dispose-backend (cordis:context-provide
                            ctx (storage-backend-service-key "memory") backend)))
      (let ((fiber (cordis:context-inject
                    ctx (list 'storage)
                    (lambda (domain-ctx domain-config)
                      (declare (ignore domain-config))
                      (storage-domain-plugin domain-ctx (list :backend "memory"))))))
        (is (typep (cordis:context-get ctx +storage-domain-service-name+)
                   'domain-facility))
        (funcall dispose-backend)
        (is (null (cordis:context-get ctx +storage-domain-service-name+)))
        (cordis:fiber-dispose fiber)))))

(test the-plugin-waits-for-routed-backends-then-mounts-one-form
  (let* ((ctx (cordis:make-context))
         (storage-fiber (mount-native-hub ctx)))
    (declare (ignore storage-fiber))
    (let ((fiber (cordis:context-plugin ctx 'storage-domain-plugin (list :backend "memory"))))
      (is (null (cordis:context-get ctx +storage-domain-service-name+)))
      (is (signalled-storage-code
           :form-not-mounted
           (lambda ()
             (storage-form (cordis:context-get ctx 'storage) :domain))))
      (let ((backend (make-memory-storage-backend)))
        (backend-registry-register
         (storage-backend-registry (cordis:context-get ctx 'storage)) "memory" backend)
        (let ((dispose-backend (cordis:context-provide
                                ctx (storage-backend-service-key "memory") backend)))
          (is (typep (cordis:context-get ctx +storage-domain-service-name+)
                     'domain-facility))
          (is (eq (storage-form (cordis:context-get ctx 'storage) :domain)
                  (cordis:context-get ctx +storage-domain-service-name+)))
          (funcall dispose-backend)
          (is (null (cordis:context-get ctx +storage-domain-service-name+)))
          (is (signalled-storage-code
               :form-not-mounted
               (lambda ()
                 (storage-form (cordis:context-get ctx 'storage) :domain))))))
      (cordis:fiber-dispose fiber))))

;;; ---------------------------------------------------------------------------
;;; Reading a table
;;; ---------------------------------------------------------------------------

(test entries-keys-and-size-are-snapshots-and-an-unknown-table-is-refused
  (let* ((harness (build-harness))
         (domain (domain-facility-open (domain-harness-facility harness) +spec+))
         (table (domain-table domain "items")))
    (kv-table-put table "a" (list :label "x" :count 1))
    (kv-table-put table "b" (list :label "y" :count 2))
    (is (= 2 (kv-table-size table)))
    (is (equal '("a" "b") (sort (kv-table-keys table) #'string<)))
    (is (equal (list :label "x" :count 1)
               (cdr (assoc "a" (kv-table-entries table) :test #'string=))))
    (is (signalled-domain-code :no-table (lambda () (domain-table domain "nope"))))))

;;; ---------------------------------------------------------------------------
;;; Writing a table
;;; ---------------------------------------------------------------------------

(test updates-of-one-key-do-not-lose-increments
  ;; The original ran fifty updates through `Promise.all' to show the write chain
  ;; serialized them.  A write is synchronous here, so the same fifty in a loop
  ;; are already serialized and the assertion is the same one.
  (let* ((harness (build-harness))
         (table (domain-table (domain-facility-open (domain-harness-facility harness)
                                                    +spec+)
                              "items")))
    (kv-table-put table "counter" (list :label "c" :count 0))
    (loop repeat 50
          do (kv-table-update table "counter"
                              (lambda (current)
                                (list :label (getf current :label)
                                      :count (1+ (getf current :count))))))
    (is (equal (list :label "c" :count 50) (kv-table-get table "counter")))))

(test update-refuses-a-missing-key-and-delete-reports-prior-existence
  (let* ((harness (build-harness))
         (table (domain-table (domain-facility-open (domain-harness-facility harness)
                                                    +spec+)
                              "items")))
    (is (signalled-domain-code :missing-key
                               (lambda () (kv-table-update table "ghost" #'identity))))
    (kv-table-put table "a" (list :label "x" :count 1))
    (is (eq t (kv-table-delete table "a")))
    (is (null (kv-table-delete table "a")))))

(test one-change-is-emitted-per-durable-write-in-order
  (let* ((harness (build-harness))
         (domain (domain-facility-open (domain-harness-facility harness) +spec+))
         (table (domain-table domain "items")))
    (kv-table-put table "a" (list :label "x" :count 1))
    (kv-table-update table "a"
                     (lambda (current)
                       (list :label (getf current :label) :count 2)))
    (kv-table-delete table "a")
    (kv-table-delete table "a")            ; no event: already absent
    (domain-global-set (domain-global domain) (list :theme "dark"))
    (is (equal (list (list :domain "demo" :table "items" :key "a"
                           :operation :put :value (list :label "x" :count 1))
                     (list :domain "demo" :table "items" :key "a"
                           :operation :put :value (list :label "x" :count 2))
                     (list :domain "demo" :table "items" :key "a"
                           :operation :deleted)
                     (list :domain "demo" :table "" :key ""
                           :operation :put :value (list :theme "dark")))
               (recorded-changes (domain-harness-changes harness))))))

;;; ---------------------------------------------------------------------------
;;; Durability failure
;;; ---------------------------------------------------------------------------

(test a-rejected-write-leaves-memory-untouched-and-emits-nothing
  (let* ((pool (make-memory-media-pool))
         (harness (build-harness :pool pool))
         (domain (domain-facility-open (domain-harness-facility harness) +spec+))
         (table (domain-table domain "items")))
    (kv-table-put table "a" (list :label "x" :count 1))
    (let ((seen (length (recorded-changes (domain-harness-changes harness)))))
      (setf (memory-pool-fail-next-writes pool) 3)
      (signals injected-write-failure
        (kv-table-put table "a" (list :label "x" :count 99)))
      (signals injected-write-failure
        (kv-table-update table "a"
                         (lambda (current)
                           (list :label (getf current :label)
                                 :count (1+ (getf current :count))))))
      (signals injected-write-failure (kv-table-delete table "a"))
      ;; Reads still serve the pre-failure record; no events leaked.
      (is (equal (list :label "x" :count 1) (kv-table-get table "a")))
      (is (equal (list :label "x" :count 1)
                 (gethash "a" (demo-records harness "items"))))
      (is (= seen (length (recorded-changes (domain-harness-changes harness))))))
    ;; The next write lands cleanly with no residue.
    (kv-table-update table "a"
                     (lambda (current)
                       (list :label (getf current :label) :count (1+ (getf current :count)))))
    (is (equal (list :label "x" :count 2) (kv-table-get table "a")))))

(test initial-is-served-when-the-first-global-set-fails-durability
  (let* ((pool (make-memory-media-pool))
         (harness (build-harness :pool pool))
         (domain (domain-facility-open (domain-harness-facility harness) +spec+)))
    (setf (memory-pool-fail-next-writes pool) 1)
    (signals injected-write-failure
      (domain-global-set (domain-global domain) (list :theme "dark")))
    (is (equal (list :theme "plain") (domain-global-get (domain-global domain))))
    (is (eq 'null (memory-medium-global (gethash "demo" (memory-pool-media pool)))))))

;;; ---------------------------------------------------------------------------
;;; The global singleton
;;; ---------------------------------------------------------------------------

(test the-singleton-serves-initial-without-materializing-then-persists
  (let ((pool (make-memory-media-pool)))
    (let* ((harness (build-harness :pool pool))
           (domain (domain-facility-open (domain-harness-facility harness) +spec+))
           (global (domain-global domain)))
      (is (equal (list :theme "plain") (domain-global-get global)))
      (is (eq 'null (memory-medium-global (gethash "demo" (memory-pool-media pool)))))
      (domain-global-set global (list :theme "dark"))
      (is (equal (list :theme "dark")
                 (memory-medium-global (gethash "demo" (memory-pool-media pool))))))
    (let* ((harness (build-harness :pool pool))
           (domain (domain-facility-open (domain-harness-facility harness) +spec+)))
      (is (equal (list :theme "dark") (domain-global-get (domain-global domain)))))))

(test reading-a-global-no-spec-declared-is-refused
  (let* ((harness (build-harness))
         (domain (domain-facility-open (domain-harness-facility harness) +bare-spec+)))
    (is (signalled-domain-code :no-global (lambda () (domain-global domain))))))

;;; ---------------------------------------------------------------------------
;;; Closing
;;; ---------------------------------------------------------------------------

(test close-releases-the-unit-refuses-further-use-and-frees-the-name
  (let* ((pool (make-memory-media-pool))
         (harness (build-harness :pool pool))
         (facility (domain-harness-facility harness))
         (domain (domain-facility-open facility +spec+))
         (table (domain-table domain "items")))
    ;; The original queued both puts and closed while they were still in flight,
    ;; which is what its drain contract covered.  A write is synchronous here, so
    ;; both are durable before the close and the assertion is the same one.
    (kv-table-put table "a" (list :label "x" :count 1))
    (kv-table-put table "b" (list :label "y" :count 2))
    (domain-close domain)
    (domain-close domain)                  ; idempotent
    (is (equal '("a" "b") (sort (loop for key being the hash-keys of (demo-records harness "items")
                                      collect key)
                                #'string<)))
    (is (signalled-domain-code :closed
                               (lambda () (kv-table-put table "c" (list :label "z" :count 3)))))
    (is (signalled-domain-code :closed (lambda () (kv-table-get table "a"))))
    ;; The name is free again: reopening sees the drained state.
    (let ((reopened (domain-facility-open facility +spec+)))
      (is (equal '("a" "b") (sort (kv-table-keys (domain-table reopened "items")) #'string<))))))

(test unmounting-the-facility-closes-domains-the-consumer-never-closed
  (let* ((ctx (cordis:make-context))
         (storage-fiber (mount-native-hub ctx))
         (backend (make-memory-storage-backend)))
    (declare (ignore storage-fiber))
    (backend-registry-register
     (storage-backend-registry (cordis:context-get ctx 'storage)) "memory" backend)
    (cordis:context-provide ctx (storage-backend-service-key "memory") backend)
    (let* ((fiber (cordis:context-plugin ctx 'storage-domain-plugin (list :backend "memory")))
           (facility (cordis:context-get ctx +storage-domain-service-name+))
           (domain (domain-facility-open facility +bare-spec+))
           (table (domain-table domain "rows")))
      (kv-table-put table "a" (list :label "x" :count 1))
      (cordis:fiber-dispose fiber)
      (is (signalled-domain-code :closed
                                 (lambda () (kv-table-put table "b" (list :label "y" :count 2)))))
      (is (signalled-storage-code
           :form-not-mounted
           (lambda () (storage-form (cordis:context-get ctx 'storage) :domain)))))))

(test a-throwing-change-listener-cannot-reject-a-committed-write
  (let* ((pool (make-memory-media-pool))
         (harness (build-harness :pool pool))
         (ctx (domain-harness-ctx harness))
         (domain (domain-facility-open (domain-harness-facility harness) +spec+))
         (table (domain-table domain "items")))
    ;; Registered after the recorder, so the well-behaved listener has already
    ;; observed the event by the time this one throws.
    (cordis:context-on ctx 'domain/changed
                       (lambda (change)
                         (declare (ignore change))
                         (error 'hostile-observer-error)))
    (kv-table-put table "a" (list :label "x" :count 1))
    ;; The commit survived on both planes and the chain is unpoisoned.
    (is (equal (list :label "x" :count 1) (kv-table-get table "a")))
    (is (equal (list :label "x" :count 1) (gethash "a" (demo-records harness "items"))))
    (is (= 1 (length (recorded-changes (domain-harness-changes harness)))))
    (is (eq t (kv-table-delete table "a")))))
