;;;; index.lisp --- the persisted projection cache service and its write-behind path
;;;;
;;;; Port of `session-projection-cache/src/index.ts' (with the pure declarations
;;;; of `spec.ts' re-exported).  The cache keeps durable per-session checkpoints of
;;;; every projection unit's state, so a history list, a statistics page, or a
;;;; goal snapshot can read cold values without loading each session log, and a
;;;; cold fold can resume after the checkpointed prefix.  The session log remains
;;;; authoritative: a checkpoint can lag it but never lead it, a version mismatch
;;;; discards a row rather than migrating it, and every background write is
;;;; fail-soft, so a lost write costs a longer tail replay and never a wrong value.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no event loop, so the write chain is synchronous
;;;;     `await this.put(...)' is KV-TABLE-PUT, whose write runs in the calling
;;;;     stack frame; `write' therefore answers after durability, and no promise
;;;;     bookkeeping exists to drain at disposal.
;;;;   The interval throttle is evaluated on the next event, not by a timer
;;;;     `setTimeout(..., writeIntervalMs)' arms a timer at the first dirty event
;;;;     so a checkpoint is written even if the session goes quiet.  This port
;;;;     keeps a per-session first-dirty timestamp and writes on the first event
;;;;     after the interval elapses, because an SBCL timer callback is an interrupt
;;;;     that would land inside an append this service may not reenter.  A session
;;;;     that goes completely quiet after a sub-threshold burst is written at its
;;;;     next mandatory point (turn/end or disposal) instead.
;;;;   Disposal has no timers to clear
;;;;     The original's disposal effect clears armed timers; with no timers the
;;;;     same effect clears the dirty table, which is the whole of "stop accepting
;;;;     new work" here.
;;;;   A stored record is canonicalized before the registry sees it
;;;;     A record read back from the JSON medium has string keys, because a JSON
;;;;     object's keys are strings; this port's projection states and checkpoint
;;;;     rows are keyword-keyed plists.  RECORD-FROM-STORED therefore interns the
;;;;     record's own members to keywords while leaving the checkpoint's
;;;;     projection keys the strings the registry looks them up by, and canonicalizes
;;;;     each row's state the same way.  Without it a restart's record would read
;;;;     as unrelated, and a stale-but-valid value could not seed a fold.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with an `:inject' list becomes
;;;;     SESSION-PROJECTION-CACHE-SERVICE.  The session store, the projection
;;;;     registry, and the storage domain facility are constructor arguments, and
;;;;     the host's listener registration, warning sink, and (through the two
;;;;     disposers below) effect teardown arrive the same way, so no body resolves
;;;;     a service through `cordis:context-get' and this module names no cordis
;;;;     symbol.  ACTIVATE resolves the configuration first, then opens the domain
;;;;     and keeps every listener's disposer; DEACTIVATE runs them in reverse.
;;;;
;;;; The two lifecycle effects the original registered on its fiber are disposers
;;;; here: clearing the dirty table and closing the domain are just the last two
;;;; entries of the same reversed list, which is what the plugin's effects did.

(in-package #:eikonal.harness.native.session-projection-cache)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +session-projection-cache-service-name+
    'session-projection-cache
  :test #'eq
  :documentation "The cordis key the cache is provided under for its consumers.

A symbol, not the native service's keyword: SESSION-QUERY's optional accelerator
looks the cache up through this constant, so the provider and the consumer must
share the exact symbol.  The row maps the native service name to it.")

(alexandria:define-constant +session-projection-cache-inject+
    (list +storage-domain-service-name+
          +session-projections-service-name+
          +sessions-service-name+)
  :test #'equalp
  :documentation "The services the original plugin injected, in its own order.

The native service takes the three instances as constructor arguments; this
constant is the row's `:inject' and hosted-rule spelling.")

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defun %positive-integer-schema ()
  "A required schema accepting integers of one or more."
  (schemastery:schema-required
   (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1)))

(defparameter +config-schema+
  (schemastery:schema-object
   (list :write-every-events (%positive-integer-schema)
         :write-interval-ms (%positive-integer-schema)))
  "The cache's deployment configuration.

Both throttle triggers are required, because a flush cadence has no universally
correct value and the composition states it explicitly; the three mandatory write
points are policy and always fire.  The original spells the fields
`writeEveryEvents' and `writeIntervalMs'.")

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is an integer of one or more, naming it NAME."
  (unless (and (integerp value) (plusp value))
    (error 'session-projection-cache-error
           :message (format nil "session-projection-cache: ~a must be a positive integer" name)))
  value)

(defun resolve-config (config)
  "Validate one deployment CONFIG and answer a detached resolved plist."
  (unless (consp config)
    (error 'session-projection-cache-error
           :message "session-projection-cache: configuration is required"))
  (list :write-every-events
        (%assert-positive-integer "writeEveryEvents" (getf config :write-every-events))
        :write-interval-ms
        (%assert-positive-integer "writeIntervalMs" (getf config :write-interval-ms))))

;;; ---------------------------------------------------------------------------
;;; Reading a stored record
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in OBJECT, keyed by the string NAME or by its keyword.

A record read back from the JSON medium is keyed by strings; a record this process
just wrote is keyed by keywords, because the domain keeps the value it was handed.
NAME is the port's own wire spelling, so this reads both."
  (when (consp object)
    (multiple-value-bind (value present) (json-object-field object name)
      (if present value (getf object (intern (string-upcase name) :keyword))))))

(defun %keywordize (value)
  "VALUE with every object key interned as a keyword, recursively.

The checkpoint's own projection keys are NOT passed through here: they stay the
strings a projection key is, because that is what the registry looks a row up by.
Everything this reaches — a row's own members, a unit's state — is keyed by this
port's own schemas, every one of which declares keywords."
  (cond ((eq value +empty-object+) +empty-object+)
        ((consp value)
         (loop for (key item) on value by #'cddr
               append (list (if (stringp key)
                                (intern (string-upcase key) :keyword)
                                key)
                            (%keywordize item))))
        ((and (vectorp value) (eq (array-element-type value) t))
         (map 'vector #'%keywordize value))
        (t value)))

(defun %identity-from-stored (raw)
  "One stored identity object as the port's keyword-keyed plist."
  (when (and raw (not (eq raw +empty-object+)))
    (list :format-version (%field raw "format-version")
          :created-at (%field raw "created-at")
          :cwd (%field raw "cwd")
          :is-seeded (%field raw "is-seeded")
          :inherited-event-count (%field raw "inherited-event-count"))))

(defun %rows-from-stored (raw)
  "One stored rows object as a keyword-keyed checkpoint, projection keys intact."
  (if (or (null raw) (eq raw +empty-object+))
      +empty-object+
      (loop for (key value) on raw by #'cddr
            append (list (if (stringp key)
                             key
                             (string-downcase (symbol-name key)))
                         (list :ver (%field value "ver")
                               :seq (%field value "seq")
                               :val (%keywordize (%field value "val")))))))

(defun %record-from-stored (raw)
  "One stored record canonicalized for the registry."
  (list :identity (%identity-from-stored (%field raw "identity"))
        :rows (%rows-from-stored (%field raw "rows"))))

;;; ---------------------------------------------------------------------------
;;; Log identity
;;; ---------------------------------------------------------------------------

(defun %identity-of (header inherited-event-count)
  "Project HEADER onto the identity fields a record is bound to."
  (let ((cut (or inherited-event-count 0)))
    (when (and (not (session-header-is-seeded-p header)) (/= cut 0))
      (error 'session-projection-cache-error
             :message "unseeded projection-cache identity inherited event count must be 0"))
    (append (list :format-version (session-header-version header)
                  :created-at (session-header-created-at header))
            (when (session-header-cwd header)
              (list :cwd (session-header-cwd header)))
            (list :is-seeded (session-header-is-seeded-p header)
                  :inherited-event-count cut))))

(defun %lifecycle-identity-matches (stored expected)
  "Whether the format-independent fields name the same Session lifecycle."
  (and (equal (getf stored :created-at) (getf expected :created-at))
       (equal (getf stored :cwd) (getf expected :cwd))
       (eql (and (getf stored :is-seeded) t) (and (getf expected :is-seeded) t))
       (eql (or (getf stored :inherited-event-count) 0)
            (or (getf expected :inherited-event-count) 0))))

(defun %identity-matches (stored expected)
  "Whether a stored record's bound identity names the caller's lifecycle.

An absent format generation cannot prove the fold semantics and never matches."
  (and (equal (getf stored :format-version) (getf expected :format-version))
       (%lifecycle-identity-matches stored expected)))

(defun %predecessor-identity-matches (stored expected)
  "Whether a stored record is a lifecycle-matching predecessor generation."
  (let ((stored-version (getf stored :format-version)))
    (and (or (null stored-version)
             (< stored-version (getf expected :format-version)))
         (%lifecycle-identity-matches stored expected))))

;;; ---------------------------------------------------------------------------
;;; Reading the cache
;;; ---------------------------------------------------------------------------

(defun %record-for (service id expected)
  "The stored record for ID accepted only when its identity matches EXPECTED."
  (let ((raw (kv-table-get (%table service) id)))
    (when raw
      (let ((record (%record-from-stored raw)))
        (when (%identity-matches (getf record :identity) expected)
          record)))))

(defun %view-record (service record &optional keys keys-supplied-p)
  "View selected wire rows and bind them to their lowest served watermark.

KEYS and KEYS-SUPPLIED-P are separate optional parameters so this helper can carry
the caller's own supplied flag through: an omitted KEYS means every client-visible
unit, while a supplied empty list means none."
  (let* ((rows (getf record :rows))
         (values (if keys-supplied-p
                     (session-projection-registry-view-checkpoint
                      (session-projection-cache-service-projections service) rows keys)
                     (session-projection-registry-view-checkpoint
                      (session-projection-cache-service-projections service) rows))))
    (let ((served '()))
      (unless (eq values +empty-object+)
        (loop for (key) on values by #'cddr do (push key served)))
      (when served
        ;; The block carries ONE cut: the lowest served watermark is the seq every
        ;; value is at least current as of.  Under-claiming is safe under
        ;; higher-seq-wins; over-claiming would let a stale value outrank pushes.
        ;; A row whose watermark is not an integer is not a usable row at all — the
        ;; original's row schema requires `seq', and its invalid-record policy
        ;; serves the session as if no cache row existed — so such a listing answers
        ;; NIL and falls through to the authoritative re-fold instead of comparing
        ;; against a missing watermark.
        (let ((as-of nil)
              (usable t))
          (dolist (key served)
            (let ((seq (getf (json-object-field rows key) :seq)))
              (if (integerp seq)
                  (setf as-of (if as-of (min as-of seq) seq))
                  (setf usable nil))))
          (when usable
            (list :as-of-seq as-of :values values)))))))

(defun session-projection-cache-cached-snapshot
    (service meta inherited-event-count &optional (keys nil keys-supplied-p))
  "The zero-I/O listing read: whole values viewed from stored rows.

META is the listed session's header, the identity witness; no log is read.  KEYS,
when supplied, requires the caller's audience keys.  Answers the cut at the lowest
served-row watermark, or NIL when no usable row exists for this lifecycle."
  (let ((record (%record-for service (session-header-id meta)
                             (%identity-of meta inherited-event-count))))
    (when record
      (%view-record service record keys keys-supplied-p))))

(defun session-projection-cache-cached-predecessor-title (service meta inherited-event-count)
  "Read only a predecessor checkpoint's title as a zero-I/O listing hint.

The title is a possibly stale fact from a durable prefix, and the sentinel
`:AS-OF-SEQ -1' says why its numeric cut is not claimed: a cardinality-changing
Session migration can invalidate the predecessor row's sequence.  No other
predecessor projection is exposed."
  (let* ((expected (%identity-of meta inherited-event-count))
         (raw (kv-table-get (%table service) (session-header-id meta)))
         (record (and raw (%record-from-stored raw))))
    (when (and record (%predecessor-identity-matches (getf record :identity) expected))
      (let ((title (%view-record service record (list "title") t)))
        (when title
          (setf (getf title :as-of-seq) -1)
          title)))))

(defun session-projection-cache-hydrate-prepared (service session events)
  "Hydrate projection cells for an already-prepared SESSION without another read.

The cache seeds matching rows and the supplied exact log advances every unit to the
observation cut.  No checkpoint is written, because the observation may contain
recovery events that are not yet durable."
  (let* ((registry (session-projection-cache-service-projections service))
         (record (%record-for service (session-id session)
                              (%identity-of (session-header session)
                                            (session-inherited-event-count session)))))
    (if (null record)
        (session-projection-registry-hydrate registry session +empty-object+ events 0)
        (handler-case
            (session-projection-registry-hydrate registry session
                                                 (getf record :rows) events 0)
          (error ()
            ;; Cached rows are disposable derived data: retry from the exact log,
            ;; so a stale schema cannot make a valid Session unreadable.
            (session-projection-registry-hydrate registry session +empty-object+ events 0))))))

;;; ---------------------------------------------------------------------------
;;; Writing the cache
;;; ---------------------------------------------------------------------------

(defun %put (service id identity rows)
  "Replace ID's stored record with IDENTITY and a detached snapshot of ROWS."
  (multiple-value-bind (detached present) (snapshot-json-value rows)
    (unless present
      (error 'session-projection-cache-error
             :message "projection checkpoint is not losslessly JSON-serializable (a unit state violates the plain-JSON contract)"))
    (kv-table-put (%table service) id (list :identity identity :rows detached))))

(defun session-projection-cache-write (service session)
  "Durably checkpoint one live SESSION now, answering after durability.

The registry cut is snapshotted at this boundary, then the session's record is
replaced on the domain's write chain.  NOT fail-soft: the fail-soft callers contain
the refusal."
  (let* ((rows (session-projection-registry-checkpoint
                (session-projection-cache-service-projections service)
                session))
         (id (session-id session))
         (identity (%identity-of (session-header session)
                                 (session-inherited-event-count session))))
    (%mark-clean service session)
    ;; Durability barrier: the cut was taken above, so flushing after it guarantees
    ;; every event inside the cut is durably logged before the cache row lands — a
    ;; crash can leave the cache behind the log, never ahead of it.
    (when (eq (session-store-get (session-projection-cache-service-store service) id) session)
      (session-store-flush (session-projection-cache-service-store service) session))
    (%put service id identity rows)))

(defun session-projection-cache-cold-snapshot (service meta inherited-event-count events)
  "Cold-read one session's projections from its complete log EVENTS.

Each unit is seeded from the identity-checked cached rows, and the refreshed
checkpoint is written back fail-soft, so the first cold read creates the cache row
and later ones seed from it.  The caller supplies the complete log in seq order;
this service never consults the persistence layer."
  (let* ((registry (session-projection-cache-service-projections service))
         (identity (%identity-of meta inherited-event-count))
         (record (%record-for service (session-header-id meta) identity))
         (restored (session-projection-registry-restore
                    registry
                    (if record (getf record :rows) +empty-object+)
                    events 0 meta inherited-event-count)))
    (handler-case
        (%put service (session-header-id meta) identity (getf restored :checkpoint))
      (error (condition)
        (funcall (session-projection-cache-service-warn service)
                 "session projection cache: cold-read write-back for \"~a\" failed (cache stays stale): ~a"
                 (session-header-id meta)
                 (princ-to-string condition))))
    (getf restored :snapshot)))

;;; ---------------------------------------------------------------------------
;;; The write-behind path
;;; ---------------------------------------------------------------------------

(defun %state-for (service session)
  "SESSION's dirty bookkeeping for SERVICE, created on first touch."
  (or (gethash session (%dirty service))
      (setf (gethash session (%dirty service))
            (list :pending 0 :dirty-since nil))))

(defun %mark-clean (service session)
  "Reset SESSION's dirty bookkeeping, because its checkpoint is being written."
  (let ((state (gethash session (%dirty service))))
    (when state
      (setf (getf state :pending) 0
            (getf state :dirty-since) nil))))

(defun %flush-soft (service session trigger)
  "One fail-soft durable checkpoint, warning and keeping the cache stale on refusal."
  (handler-case
      (session-projection-cache-write service session)
    (error (condition)
      (funcall (session-projection-cache-service-warn service)
               "session projection cache: ~a write for \"~a\" failed (cache stays stale): ~a"
               trigger (session-id session) (princ-to-string condition)))))

(defun %on-session-event (service session event)
  "Count one committed event and write when a throttle trigger has fired.

`turn/end' is a mandatory point; otherwise the count threshold forces a write, and
an already-dirty session whose interval has elapsed is written on this event, which
is the port's substitute for the original's timer."
  (if (eq (event-type event) :turn/end)
      (%flush-soft service session "turn/end")
      (let ((state (%state-for service session))
            (resolved (%resolved service))
            (now (cosmokit:now-milliseconds)))
        (incf (getf state :pending))
        (cond
          ((>= (getf state :pending) (getf resolved :write-every-events))
           (%flush-soft service session "count threshold"))
          (t
           (unless (getf state :dirty-since)
             (setf (getf state :dirty-since) now))
           (when (>= (- now (getf state :dirty-since))
                     (getf resolved :write-interval-ms))
             (%flush-soft service session "interval")))))))

(defun %install-write-path (service)
  "Install the throttled write-behind listeners and answer their disposers.

The listener capability is the whole of this module's host contact: each call
registers one handler and answers the disposer that withdraws it.  A registration
that fails part way rolls its own listeners back, so ACTIVATE can close the domain
without leaving a handler naming a dead cache."
  (let ((on (session-projection-cache-service-on service))
        (disposers '())
        (success nil))
    (flet ((register (name handler)
             (push (funcall on name handler) disposers)))
      (unwind-protect
           (progn
             (register 'session/event
                       (lambda (session event)
                         (%on-session-event service session event)))
             ;; Creation is the FIRST mandatory point: a session that never talks
             ;; would otherwise get its first row only at detach, leaving its
             ;; seed-derived values unreadable on a cold list.
             (register 'session/created
                       (lambda (session) (%flush-soft service session "create")))
             ;; Detach (the live-to-cold moment): the final mandatory point.
             (register 'session/disposed
                       (lambda (session)
                         (%flush-soft service session "detach")
                         (%mark-clean service session)
                         (remhash session (%dirty service))))
             (setf success t)
             (nreverse disposers))
        (unless success
          (dolist (dispose disposers)
            (funcall dispose)))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(define-service session-projection-cache-service
    (:documentation
     "The persisted projection cache: durable per-session projection checkpoints.

STORE is the session store a live session's events are flushed through before a
row lands; PROJECTIONS is the registry a checkpoint is taken from and restored
through; FACILITY is the storage domain facility the `session_projcache' domain is
opened on.  ON is the host's listener capability, WARN the host's warning sink, and
CONFIGURATION the deployment policy, both throttle triggers required.

ACTIVATE resolves the configuration before any side effect, opens the domain, and
keeps every disposer: the three listeners, the dirty-table clear, and the domain
close.  DEACTIVATE runs them in reverse, which is the plugin's two fiber effects
plus its three listeners.")
  ((store :initarg :store :reader session-projection-cache-service-store)
   (projections :initarg :projections
                :reader session-projection-cache-service-projections)
   (facility :initarg :facility :reader session-projection-cache-service-facility)
   (on :initarg :on :reader session-projection-cache-service-on)
   (warn :initarg :warn :reader session-projection-cache-service-warn)
   (configuration :initarg :configuration :initform nil
                  :reader session-projection-cache-service-configuration)
   (resolved :initform nil :accessor %resolved)
   (domain :initform nil :accessor %domain)
   (table :initform nil :accessor %table)
   (dirty :initform nil :accessor %dirty)
   (disposers :initform '() :accessor session-projection-cache-service-disposers)))

(defmethod activate ((service session-projection-cache-service))
  "Resolve the configuration, open the domain, and register the write-behind path.

The configuration is resolved first, so a malformed throttle policy leaves the
domain unopened and every listener unregistered.  The domain-close disposer is
kept from the moment the domain opens, so a registration that fails half way still
closes it through DEACTIVATE."
  (let ((resolved (resolve-config
                   (session-projection-cache-service-configuration service)))
        (facility (session-projection-cache-service-facility service)))
    (setf (%resolved service) resolved)
    (let ((domain (domain-facility-open facility +projection-cache-domain-spec+)))
      (setf (%domain service) domain
            (%table service) (domain-table domain "sessions")
            (%dirty service) (make-hash-table :test #'eq)
            (session-projection-cache-service-disposers service)
            (list (lambda () (domain-close domain))))
      (handler-case
          (progn
            (setf (session-projection-cache-service-disposers service)
                  (nconc (%install-write-path service)
                         ;; Reverse order runs the domain close first, then the
                         ;; dirty clear, then the three listeners — the plugin's
                         ;; fiber effects followed by its listener registrations.
                         (list (lambda () (clrhash (%dirty service)))
                               (lambda () (domain-close domain)))))
            service)
        (error (condition)
          (deactivate service)
          (error condition))))))

(defmethod deactivate ((service session-projection-cache-service))
  "Withdraw the listeners, clear the dirty table, and close the domain.

A failed ACTIVATE calls this too, so every step is safe after a partial start: a
missing domain and an already-closed one are both harmless."
  (dolist (dispose (reverse (session-projection-cache-service-disposers service)))
    (funcall dispose))
  (setf (session-projection-cache-service-disposers service) '()
        (%domain service) nil
        (%table service) nil
        (%dirty service) nil)
  (values))
