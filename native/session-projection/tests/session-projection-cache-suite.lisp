;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The durable medium is the `session_projcache` storage domain in per-record
;;;; layout, so a fixture mounts the native storage hub, the json backend at a
;;;; scratch root, the domain form, the session store, the projection registry, and
;;;; the cache.  Records are seeded and read as files, which is what makes the
;;;; listing and cold-read ladders observable across a "restart": a second context
;;;; opens the same root and reads what the first one wrote.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The cache is mounted as a native service
;;;;     The original loads the Cordis plugin `session-projection-cache'.  Here
;;;;     MOUNT-CACHE constructs SESSION-PROJECTION-CACHE-SERVICE from the three
;;;;     service instances HOST-SERVICE resolves and the listener and warning
;;;;     capabilities LISTENER-CAPABILITY and WARN-CAPABILITY hand it, then mounts
;;;;     it through the native host with `:provide nil': the cache registers its
;;;;     listeners into the context and publishes no service back to the tree, so
;;;;     a fixture keeps the instance in its own table instead of reading it from
;;;;     a context key.
;;;;
;;;;   Disposal is the mounted fiber's
;;;;     The original disposes the plugin fiber to prove the listeners die with
;;;;     it.  The native service is stopped by the adapter's own fiber disposal,
;;;;     whose DEACTIVATE withdraws the same three listeners, so the case drives
;;;;     exactly the lifecycle a deployment does.
;;;;
;;;; Everything else — the mandatory and throttled write points, the listing read,
;;;; the predecessor hint, the cold-read shortcut, and the fail-soft paths — is
;;;; unchanged from the ported suite.

(in-package #:eikonal.harness.native.session-projection-cache/tests)

(def-suite session-projection-cache-suite
  :description "The persisted projection cache: mandatory and throttled writes, the listing read, and the cold-read shortcut.")

(in-suite session-projection-cache-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it answered instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signals-p (thunk)
  "Whether THUNK signalled an error at all."
  (and (signalled-condition thunk) t))

(defun signalled-with (fragment thunk)
  "Whether THUNK signalled an error whose text holds FRAGMENT."
  (let ((condition (signalled-condition thunk)))
    (and condition (search fragment (princ-to-string condition)) t)))

(defun json= (a b)
  "Whether A and B hold the same JSON data."
  (deep-equal-json a b))

;;; ---------------------------------------------------------------------------
;;; Scratch roots
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '())
(defvar *counter* 0)

(defun strip-slashes (path)
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %suffix ()
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-projcache-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

;;; ---------------------------------------------------------------------------
;;; The stored document
;;; ---------------------------------------------------------------------------

(defun record-path (root id)
  "The per-record document path of ID under ROOT."
  (format nil "~a/~a/sessions/~a.json"
          (strip-slashes root) +projection-cache-domain-name+ id))

(defun stored-document (root id)
  "The parsed stored document for ID, or NIL when absent or unreadable."
  (let ((path (record-path root id)))
    (when (probe-file path)
      (handler-case (json-parse (uiop:read-file-string path))
        (error () nil)))))

(defun stored-record (root id)
  "The stored record object for ID, or NIL."
  (let ((document (stored-document root id)))
    (and document (json-object-field document "record"))))

(defun stored-row (root id key)
  "The stored row for projection KEY, or NIL."
  (let ((record (stored-record root id)))
    (and record
         (let ((rows (json-object-field record "rows")))
           (and rows (not (eq rows +empty-object+))
                (json-object-field rows key))))))

(defun row-field (row name)
  "NAME's value in the string-keyed stored ROW."
  (json-object-field row name))

(defun seed-record (root id rows &optional identity)
  "Write one stored checkpoint record document before a context opens ROOT."
  (let ((identity (or identity
                      (list :format-version +session-format-version+
                            :created-at 0
                            :is-seeded nil
                            :inherited-event-count 0)))
        (path (record-path root id)))
    (ensure-directories-exist path)
    (with-open-file (out path :direction :output :if-exists :supersede
                              :if-does-not-exist :create)
      (write-string (eikonal.harness.util.json:json-stringify
                     (list :version +projection-cache-domain-version+
                           :record (list :identity identity :rows rows)))
                    out))))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '())

(defun %message-text (message)
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into *WARNINGS*.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Projection units
;;; ---------------------------------------------------------------------------

(defun marks-unit (&optional (state-version 1))
  "The fixture unit: a mark event replaces its marks state."
  (let ((marks-schema (schema-object
                       (list :marks (schema-array
                                     (schema-string))))))
    (make-projection-definition
     :key "cache-test/marks"
     :state-schema (schema-union
                    (list marks-schema (schema-const 'null)))
     :init (lambda (header inherited)
             (declare (ignore header inherited))
             'null)
     :apply (lambda (state event)
              (if (eq (event-type event) :cache-test/mark)
                  (event-data event)
                  state))
     :wire-view-schema marks-schema
     :wire-view (lambda (state) (if (or (null state) (eq state 'null)) (list :marks #()) state))
     :state-version state-version)))

(defun count-unit (&optional (state-version 1))
  "The fixture unit that counts every event it folds."
  (let ((count-schema (schema-object
                       (list :count (schema-natural)))))
    (make-projection-definition
     :key "cache-test/count"
     :state-schema count-schema
     :init (lambda (header inherited)
             (declare (ignore header inherited))
             (list :count 0))
     :apply (lambda (state event)
              (declare (ignore event))
              (list :count (1+ (getf state :count))))
     :wire-view-schema count-schema
     :wire-view #'identity
     :state-version state-version)))

(defun title-unit ()
  "The fixture `title' unit, the only projection the predecessor hint exposes."
  (let ((schema (schema-union
                 (list (schema-string)
                       (schema-const 'null)))))
    (make-projection-definition
     :key "title"
     :state-schema schema
     :init (lambda (header inherited)
             (declare (ignore header inherited))
             'null)
     :apply (lambda (state event) (declare (ignore event)) state)
     :wire-view-schema schema
     :wire-view #'identity
     :state-version 1)))

(defun secret-unit ()
  "The host-only fixture unit: state with no client view."
  (make-projection-definition
   :key "cache-test/secret"
   :state-schema (schema-string)
   :init (lambda (header inherited) (declare (ignore header inherited)) "")
   :apply (lambda (state event) (declare (ignore event)) state)
   :state-version 1))

(defun non-json-unit ()
  "The fixture unit whose state violates the plain-JSON contract."
  (make-projection-definition
   :key "cache-test/non-json"
   :state-schema (schema-any)
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (make-hash-table :test #'equal))
   :apply (lambda (state event) (declare (ignore event)) state)
   :state-version 1))

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun store-of (ctx) (context-get ctx +sessions-service-name+))
(defun registry-of (ctx) (context-get ctx +session-projections-service-name+))

;;; The native cache publishes no service back to the tree (`:provide nil`), so
;;; the fixture that mounts it remembers the instance and the fiber that owns its
;;; lifecycle.  Both tables are keyed by the context, which is what a deployment
;;; root would be.
(defvar *caches* (make-hash-table :test #'eq))
(defvar *cache-fibers* (make-hash-table :test #'eq))

(defun cache-of (ctx) (gethash ctx *caches*))

(defun cache-fiber (ctx)
  "The fiber the native cache is mounted on, which owns its disposers."
  (gethash ctx *cache-fibers*))

(defun warn-capability (ctx)
  "A function (CONTROL &REST ARGS) logging at WARN through CTX's logger.

The service names no cordis symbol: this is the host's warning sink, exactly as
LISTENER-CAPABILITY is the host's listener sink."
  (let ((logger (context-logger ctx)))
    (lambda (control &rest arguments)
      (apply #'logger-warn logger control arguments))))

(defun mount-cache (ctx config)
  "Mount the native cache over CTX's store, registry, and domain facility.

The three service instances arrive through HOST-SERVICE, which asks CTX and then
its root, so the same helper covers a deployment mount and a preset's scope.  The
bridge mounts the constructed instance with `:provide nil` and answers its fiber,
whose disposal runs the service's DEACTIVATE."
  (let ((cache (make-session-projection-cache-service
                :store (host-service ctx +sessions-service-name+)
                :projections (host-service ctx +session-projections-service-name+)
                :facility (host-service ctx +storage-domain-service-name+)
                :on (listener-capability ctx)
                :warn (warn-capability ctx)
                :configuration
                (eikonal.harness.native.session-projection-cache:make-session-projection-cache-config
                 config))))
    (setf (gethash ctx *caches*) cache)
    (let ((fiber (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list cache) :provide nil))))
      (setf (gethash ctx *cache-fibers*) fiber)
      (when (eq :failed (fiber-state fiber))
        (fiber-await fiber))
      fiber)))

(defun mount-native-hub (ctx)
  "Mount the native storage hub under the consumer-visible `storage' symbol."
  (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list (eikonal.harness.native.storage:make-storage-hub))
         :provide (list (cons :storage-hub
                              +storage-service-name+)))))

(defun mount-native-storage-json (ctx root)
  "Mount the native JSON backend over CTX's native storage hub."
  (host:context-mount-bundle ctx (list (eikonal.harness.native.storage-json:make-storage-json-service
                :hub (host:host-service
                      ctx +storage-service-name+)
                :configuration
                (eikonal.harness.native.storage-json:make-storage-json-config
                 (list :root root))
                :provide (lambda (key value) (host:context-provide ctx key value)))) :provide nil))

(defun mount-native-storage-domain (ctx)
  "Mount the native storage-domain service over CTX's native hub and JSON backend."
  (host:context-mount-bundle ctx (list (eikonal.harness.native.storage-domain:make-storage-domain-service
                :hub (host:host-service
                      ctx +storage-service-name+)
                :configuration
                (eikonal.harness.native.storage-domain:make-storage-domain-config
                 (list :backend "json"))
                :provide (lambda (key value) (host:context-provide ctx key value))
                :emit (host:emitter-capability ctx)
                :warn (let ((logger (host:context-logger ctx)))
                        (lambda (control &rest arguments)
                          (apply #'host:logger-warn logger control arguments)))
                :log-error (let ((logger (host:context-logger ctx)))
                             (lambda (control &rest arguments)
                               (apply #'host:logger-error logger control arguments))))) :provide nil))

(defun harness (&key root (config (list :write-every-events 100
                                        :write-interval-ms 60000))
                       (state-version 1) (units t) (with-cache t))
  "Mount the storage stack and the cache; answer (VALUES CTX ROOT)."
  (let* ((root (or root (make-scratch-dir)))
         (ctx (make-context)))
    (mount-native-hub ctx)
    (mount-native-storage-json ctx root)
    (mount-native-storage-domain ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (when units
      (session-projection-registry-register (registry-of ctx) ctx
                                            (marks-unit state-version)))
    (when with-cache
      (mount-cache ctx config))
    (values ctx root)))

(defun header-of (id &key (created-at 0) cwd (is-seeded nil))
  "A Session header plist for a listing read."
  (append (list :version +session-format-version+
                :id id
                :created-at created-at
                :is-seeded is-seeded)
          (when cwd (list :cwd cwd))))

(defun mark (session text)
  (session-append session :cache-test/mark (list :marks (vector text))))

(defun end-turn (session)
  (session-append session :turn/end (list :turn 1 :reason (list :kind :completed))))

(defun test-event (seq)
  (list :type :cache-test/mark :seq seq :time 100
        :data (list :marks (vector (format nil "e~d" seq)))))

;;; ---------------------------------------------------------------------------
;;; Write policy
;;; ---------------------------------------------------------------------------

(test writes-a-durable-checkpoint-at-turn-end
  "The mandatory turn/end write captures the fold, not the throttled tail."
  (multiple-value-bind (ctx root) (harness)
    (let ((session (session-store-create (store-of ctx) ctx "turn-end")))
      (mark session "a")
      ;; The creation cut is what landed; the mark is still throttled.
      (is (eql -1 (row-field (stored-row root "turn-end" "cache-test/marks") "seq")))
      (is (json= 'null (row-field (stored-row root "turn-end" "cache-test/marks") "val")))
      (let ((end (end-turn session)))
        (let ((row (stored-row root "turn-end" "cache-test/marks")))
          (is (eql 1 (row-field row "ver")))
          (is (= (event-seq end) (row-field row "seq")))
          (is (json= (list "marks" #("a")) (row-field row "val"))))))))

(test writes-a-checkpoint-at-session-creation
  "Creation is the first mandatory point: the seed-derived cut lands unwritten-by-throttle."
  (multiple-value-bind (ctx root) (harness)
    (let* ((session (session-store-create (store-of ctx) ctx "created-cut")))
      (declare (ignore session))
      (let ((row (stored-row root "created-cut" "cache-test/marks")))
        (is (eql -1 (row-field row "seq")))
        (is (json= 'null (row-field row "val")))))))

(test writes-at-session-disposal
  "Detach, the live-to-cold moment, is the final mandatory point."
  (multiple-value-bind (ctx root) (harness)
    (let ((session nil))
      (let ((fiber (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner config)
                      (declare (ignore config))
                      (setf session (session-store-create (store-of ctx) inner "detach"))))))
        (is (not (null session)))
        (mark session "live")
        ;; No turn/end yet, so only the creation cut is stored.
        (is (json= 'null (row-field (stored-row root "detach" "cache-test/marks") "val")))
        (fiber-dispose fiber)
        (is (json= (list "marks" #("live"))
                   (row-field (stored-row root "detach" "cache-test/marks") "val")))))))

(test flushes-when-the-event-count-reaches-the-threshold
  "The count trigger fires between mandatory points."
  (multiple-value-bind (ctx root) (harness :config (list :write-every-events 3
                                                         :write-interval-ms 60000))
    (let ((session (session-store-create (store-of ctx) ctx "count")))
      (mark session "1")
      (mark session "2")
      (is (json= 'null (row-field (stored-row root "count" "cache-test/marks") "val")))
      (mark session "3")
      (is (json= (list "marks" #("3"))
                 (row-field (stored-row root "count" "cache-test/marks") "val"))))))

(test flushes-on-the-interval-at-the-next-event
  "The interval trigger is evaluated when the next event arrives, not by a timer."
  (multiple-value-bind (ctx root) (harness :config (list :write-every-events 100
                                                         :write-interval-ms 20))
    (let ((session (session-store-create (store-of ctx) ctx "interval")))
      (mark session "slow")
      (is (json= 'null (row-field (stored-row root "interval" "cache-test/marks") "val")))
      (sleep 0.03)
      (mark session "after-interval")
      (is (json= (list "marks" #("after-interval"))
                 (row-field (stored-row root "interval" "cache-test/marks") "val"))))))

(test write-on-a-never-dirty-session-and-a-non-json-state
  "An explicit write lands the init-derived cut and refuses a non-JSON unit state."
  (multiple-value-bind (ctx root) (harness)
    (let ((session (session-store-create (store-of ctx) ctx "clean-write")))
      (session-projection-cache-write (cache-of ctx) session)
      (is (eql -1 (row-field (stored-row root "clean-write" "cache-test/marks") "seq")))
      (session-projection-registry-register (registry-of ctx) ctx (non-json-unit))
      (is (signals-p (lambda () (session-projection-cache-write (cache-of ctx) session)))))))

(test contains-a-durable-write-failure-and-self-heals
  "A failed write warns, leaves no partial row, and the next mandatory point heals."
  (multiple-value-bind (ctx root) (harness)
    (capture-logger-warnings ctx)
    ;; A directory at the document path makes the atomic write fail.
    (ensure-directories-exist (record-path root "fail-soft"))
    (sb-posix:mkdir (record-path root "fail-soft") #o700)
    (let ((session (session-store-create (store-of ctx) ctx "fail-soft")))
      (mark session "x")
      (end-turn session)
      (is (warned-about-p "turn/end write for \"fail-soft\" failed"))
      (is (null (stored-document root "fail-soft")))
      ;; Self-heal: once the blocker clears, the next mandatory point writes.
      (remove-tree (record-path root "fail-soft"))
      (mark session "y")
      (end-turn session)
      (is (json= (list "marks" #("y"))
                 (row-field (stored-row root "fail-soft" "cache-test/marks") "val"))))))

(test service-disposal-stops-further-writes
  "The cache's listeners die with its mounted fiber; nothing lands after disposal."
  (multiple-value-bind (ctx root) (harness :config (list :write-every-events 100
                                                         :write-interval-ms 5000))
    (let ((session (session-store-create (store-of ctx) ctx "armed")))
      (mark session "pending")
      (fiber-dispose (cache-fiber ctx))
      (end-turn session)
      (is (eql -1 (row-field (stored-row root "armed" "cache-test/marks") "seq"))))))

;;; ---------------------------------------------------------------------------
;;; The listing read
;;; ---------------------------------------------------------------------------

(test refuses-a-nonzero-inherited-cut-for-an-unseeded-header
  (multiple-value-bind (ctx root) (harness)
    (declare (ignore root))
    (is (signalled-with "unseeded projection-cache identity inherited event count must be 0"
                        (lambda ()
                          (session-projection-cache-cached-snapshot
                           (cache-of ctx) (header-of "invalid-unseeded-cut") 1))))))

(test uses-the-lowest-watermark-across-served-rows
  (let* ((root (make-scratch-dir))
         (secondary (make-projection-definition
                     :key "cache-test/secondary"
                     :state-schema (schema-union
                                    (list (schema-object
                                           (list :marks (schema-array
                                                         (schema-string))))
                                          (schema-const 'null)))
                     :init (lambda (h i) (declare (ignore h i)) 'null)
                     :apply (lambda (state event) (declare (ignore event)) state)
                     :wire-view-schema (schema-object
                                        (list :marks (schema-array
                                                      (schema-string))))
                     :wire-view (lambda (state) (if (or (null state) (eq state 'null)) (list :marks #()) state))
                     :state-version 1)))
    ;; Seed both rows, then register the second unit so both are served.
    (seed-record root "watermark" (list "cache-test/marks" (list :ver 1 :seq 4 :val (list :marks #("a")))
                                        "cache-test/secondary" (list :ver 1 :seq 2 :val (list :marks #("b")))))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx secondary)
      (let ((block (session-projection-cache-cached-snapshot
                    (cache-of ctx) (header-of "watermark") 0)))
        (is (= 2 (getf block :as-of-seq)))
        (let ((values (getf block :values)))
          (is (json= (list :marks #("a")) (json-object-field values "cache-test/marks")))
          (is (json= (list :marks #("b")) (json-object-field values "cache-test/secondary"))))))))

(test a-row-without-a-watermark-serves-no-cache-row
  ;; The original's row schema requires `seq', and its invalid-record policy serves
  ;; the session as if no cache row existed.  A stored row that lost its watermark
  ;; (an externally edited cache document) must therefore answer NIL instead of
  ;; comparing against it and throwing a bare TYPE-ERROR out of the listing read.
  (let* ((root (make-scratch-dir))
         (secondary (make-projection-definition
                     :key "cache-test/secondary"
                     :state-schema (schema-union
                                    (list (schema-object
                                           (list :marks (schema-array
                                                         (schema-string))))
                                          (schema-const 'null)))
                     :init (lambda (h i) (declare (ignore h i)) 'null)
                     :apply (lambda (state event) (declare (ignore event)) state)
                     :wire-view-schema (schema-object
                                        (list :marks (schema-array
                                                      (schema-string))))
                     :wire-view (lambda (state) (if (or (null state) (eq state 'null)) (list :marks #()) state))
                     :state-version 1)))
    ;; The second row is stored without the watermark the schema does not require.
    (seed-record root "no-watermark"
                 (list "cache-test/marks" (list :ver 1 :seq 4 :val (list :marks #("a"))))
                 (list "cache-test/secondary" (list :ver 1 :val (list :marks #("b")))))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx secondary)
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "no-watermark") 0))))))

(test refuses-a-checkpoint-created-for-a-different-inherited-cut
  (let ((root (make-scratch-dir)))
    (seed-record root "cut-identity"
                 (list "cache-test/marks" (list :ver 1 :seq 1 :val (list :marks #("seed"))))
                 (list :format-version +session-format-version+
                       :created-at 0 :is-seeded t :inherited-event-count 2))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (let ((header (header-of "cut-identity" :is-seeded t)))
        (let ((block (session-projection-cache-cached-snapshot (cache-of ctx) header 2)))
          (is (json= (list :as-of-seq 1 :values (list "cache-test/marks" (list :marks #("seed"))))
                     block)))
        (is (null (session-projection-cache-cached-snapshot (cache-of ctx) header 1)))))))

(test serves-a-creation-time-checkpoint-at-the-before-first-event-cursor
  (let ((root (make-scratch-dir)))
    (seed-record root "before-first-event"
                 (list "cache-test/marks" (list :ver 1 :seq -1 :val 'null)))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (let ((block (session-projection-cache-cached-snapshot
                    (cache-of ctx) (header-of "before-first-event") 0)))
        (is (= -1 (getf block :as-of-seq)))
        (is (json= (list :marks #()) (json-object-field (getf block :values) "cache-test/marks")))))))

(test refuses-a-checkpoint-folded-from-another-format-generation
  (let ((root (make-scratch-dir)))
    (seed-record root "format-identity"
                 (list "cache-test/marks" (list :ver 1 :seq 0 :val (list :marks #("stale"))))
                 (list :format-version (1+ +session-format-version+)
                       :created-at 0 :is-seeded nil :inherited-event-count 0))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "format-identity") 0))))))

(test keeps-host-only-checkpoint-state-out-of-snapshots
  (let ((root (make-scratch-dir)))
    (seed-record root "host-state"
                 (list "cache-test/marks" (list :ver 1 :seq 4 :val (list :marks #("wire")))
                       "cache-test/secret" (list :ver 1 :seq 4 :val "private prompt text")))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx (secret-unit))
      (let* ((block (session-projection-cache-cached-snapshot
                     (cache-of ctx) (header-of "host-state") 0))
             (values (getf block :values)))
        (is (= 4 (getf block :as-of-seq)))
        (is (json= (list :marks #("wire")) (json-object-field values "cache-test/marks")))
        (is (null (nth-value 0 (json-object-field values "cache-test/secret"))))))))

(test identity-matching-serves-and-unrelated-refuses
  (let ((root (make-scratch-dir)))
    (seed-record root "listed"
                 (list "cache-test/marks" (list :ver 1 :seq 4 :val (list :marks #("t")))))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (is (json= (list :as-of-seq 4 :values (list "cache-test/marks" (list :marks #("t"))))
                 (session-projection-cache-cached-snapshot (cache-of ctx) (header-of "listed") 0)))
      ;; A recreated id is a different lifecycle.
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "listed" :created-at 777) 0)))
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "never-cached") 0))))))

(test binds-identity-on-cwd-too
  (let ((root (make-scratch-dir)))
    (seed-record root "moved"
                 (list "cache-test/marks" (list :ver 1 :seq 4 :val (list :marks #("t"))))
                 (list :format-version +session-format-version+
                       :created-at 0 :cwd "/work" :is-seeded nil :inherited-event-count 0))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (is (not (null (session-projection-cache-cached-snapshot
                      (cache-of ctx) (header-of "moved" :cwd "/work") 0))))
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "moved" :cwd "/elsewhere") 0))))))

(test a-record-version-outside-the-accepted-set-reads-as-absent
  (let* ((root (make-scratch-dir))
         (path (record-path root "all-stale")))
    (ensure-directories-exist path)
    (with-open-file (out path :direction :output :if-exists :supersede
                              :if-does-not-exist :create)
      (write-string (eikonal.harness.util.json:json-stringify
                     (list :version 2
                           :record (list :identity (list :format-version +session-format-version+
                                                         :created-at 0 :is-seeded nil
                                                         :inherited-event-count 0)
                                         :rows (list "cache-test/marks"
                                                     (list :ver 1 :seq 4 :val (list :marks #("old")))))))
                    out))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "all-stale") 0))))))

(test a-malformed-record-reads-as-absent
  (let ((root (make-scratch-dir)))
    ;; The stored identity carries no format generation, so no current Session
    ;; log can prove the record's fold semantics and both reads refuse it.
    (seed-record root "malformed" "not-an-object"
                 (list :created-at 0 :is-seeded nil :inherited-event-count 0))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "malformed") 0)))
      (session-projection-registry-register (registry-of ctx) ctx (title-unit))
      (is (null (session-projection-cache-cached-predecessor-title
                 (cache-of ctx) (header-of "malformed") 0))))))

(test the-predecessor-hint-exposes-only-an-older-title
  "A lifecycle-matching predecessor serves its title; the strict paths still refuse."
  (let ((root (make-scratch-dir)))
    (seed-record root "predecessor"
                 (list "title" (list :ver 1 :seq 4 :val "Old title"))
                 (list :format-version 1 :created-at 0 :is-seeded nil :inherited-event-count 0))
    (multiple-value-bind (ctx root2) (harness :root root)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx (title-unit))
      (let ((hint (session-projection-cache-cached-predecessor-title
                   (cache-of ctx) (header-of "predecessor") 0)))
        (is (= -1 (getf hint :as-of-seq)))
        (is (string= "Old title" (json-object-field (getf hint :values) "title"))))
      ;; The strict listing and hydration paths refuse the same predecessor.
      (is (null (session-projection-cache-cached-snapshot
                 (cache-of ctx) (header-of "predecessor") 0))))))

;;; ---------------------------------------------------------------------------
;;; The cold-read shortcut
;;; ---------------------------------------------------------------------------

(test hydrate-seeds-from-a-matching-row-and-skips-the-covered-prefix
  (let* ((root (make-scratch-dir))
         (events (vector (test-event 0) (test-event 1) (test-event 2))))
    ;; The row claims two events already folded; the tail is event 2 only.
    (seed-record root "hydrated"
                 (list "cache-test/count" (list :ver 1 :seq 1 :val (list :count 5))))
    (multiple-value-bind (ctx root2) (harness :root root :units nil)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx (count-unit))
      (let* ((session (session-create "hydrated" :seed events
                                                 :header (header-of "hydrated")
                                                 :inherited-event-count 0))
             (snapshot (session-projection-cache-hydrate-prepared
                        (cache-of ctx) session events)))
        ;; Seeded at 5, one tail event folded: 6, not the 8 a full fold would give.
        (is (= 6 (getf (json-object-field (getf snapshot :values) "cache-test/count")
                       :count)))))))

(test hydrate-retries-from-the-exact-log-on-a-malformed-row
  (let* ((root (make-scratch-dir))
         (events (vector (test-event 0) (test-event 1))))
    (seed-record root "hydrated-bad"
                 (list "cache-test/count" (list :ver 99 :seq 1 :val (list :count 999))))
    (multiple-value-bind (ctx root2) (harness :root root :units nil)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx (count-unit))
      (let* ((session (session-create "hydrated-bad" :seed events
                                                     :header (header-of "hydrated-bad")
                                                     :inherited-event-count 0))
             (snapshot (session-projection-cache-hydrate-prepared
                        (cache-of ctx) session events)))
        ;; The mismatched row is discarded; the full log folds to 2.
        (is (= 2 (getf (json-object-field (getf snapshot :values) "cache-test/count")
                       :count)))))))

(test cold-snapshot-seeds-from-the-row-and-refreshes-it
  "The cold read folds the tail, serves the cut, and writes back the refreshed row."
  (let ((root (make-scratch-dir)))
    (seed-record root "cold"
                 (list "cache-test/count" (list :ver 1 :seq 0 :val (list :count 5))))
    (multiple-value-bind (ctx root2) (harness :root root :units nil)
      (declare (ignore root2))
      (session-projection-registry-register (registry-of ctx) ctx (count-unit))
      (let* ((events (vector (test-event 0) (test-event 1) (test-event 2)))
             (snapshot (session-projection-cache-cold-snapshot
                        (cache-of ctx) (header-of "cold") 0 events)))
        (is (= 7 (getf (json-object-field (getf snapshot :values) "cache-test/count")
                       :count)))
        (is (= 2 (getf snapshot :as-of-seq)))
        ;; The write-back refreshed the row at the log end.
        (let ((row (stored-row root "cold" "cache-test/count")))
          (is (= 2 (row-field row "seq")))
          (is (= 7 (json-object-field (row-field row "val") "count"))))))))

(test cold-snapshot-write-back-is-fail-soft
  "A failed write-back logs and never changes the snapshot the caller asked for."
  (multiple-value-bind (ctx root) (harness :units nil)
    (capture-logger-warnings ctx)
    (session-projection-registry-register (registry-of ctx) ctx (count-unit))
    ;; A directory at the document path makes the write-back fail.
    (ensure-directories-exist (record-path root "cold-fail"))
    (sb-posix:mkdir (record-path root "cold-fail") #o700)
    (let* ((events (vector (test-event 0) (test-event 1)))
           (snapshot (session-projection-cache-cold-snapshot
                      (cache-of ctx) (header-of "cold-fail") 0 events)))
      (is (= 2 (getf (json-object-field (getf snapshot :values) "cache-test/count")
                     :count)))
      (is (warned-about-p "cold-read write-back for \"cold-fail\" failed")))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status; every scratch root this
suite created is removed either way."
  (unwind-protect
       (let* ((results (run 'session-projection-cache-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Harness native session-projection-cache Common Lisp port~%"
                 passed)
         (unless passed
           (error "The harness session-projection-cache test suite failed."))
         passed)
    (dolist (root *scratch-dirs*)
      (unless (remove-scratch root)
        (format *error-output* "~&scratch cleanup left ~a~%" root)))
    (setf *scratch-dirs* '())))
