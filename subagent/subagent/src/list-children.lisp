;;;; list-children.lisp --- durable child and descendant enumeration
;;;;
;;;; Port of `packages/subagent/subagent/src/list-children.ts'.  Read-only
;;;; enumeration of durable subagent children and descendant trees.  Candidates
;;;; come from one live-preferred corpus; each child's mode and label is the
;;;; registered `subagent' projection unit's value, resolved down a three-rung
;;;; ladder: the registry's watermark cache for a live child, an unseeded
;;;; durable projection-cache row, and one shared Session observation otherwise.
;;;; The projection fold is the single classification authority — this module
;;;; parses no descriptor itself.
;;;;
;;;; One peer service upstream is not part of this port, so its operations are
;;;; stated here as a generic with a refusal as its default method; the lookup, the
;;;; shapes, and the refusals are below, and a deployment that mounts it
;;;; implements the generic and the rung goes live.  The other peer, the durable
;;;; projection cache, IS carried: its service name and class are imported from
;;;; that package and adapted onto its own generic below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The session-query peer service is an interface, not a class
;;;;     `SessionQueryEngine' lives in a package this port does not carry, so its
;;;;     operations are generics here whose default methods signal
;;;;     UNIMPLEMENTED-OPERATION-ERROR, the idiom
;;;;     EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE and EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS already
;;;;     use.  `SessionProjectionCache' IS carried
;;;;     (EIKONAL.HARNESS.SESSION.SESSION-PROJECTION-CACHE): its name and class are imported
;;;;     and its generic carries a forwarding method, so the rung is live; see the
;;;;     section below for the exact shapes.
;;;;   The corpus is a hash table keyed by equal
;;;;     `Map<SessionId, CorpusRecord>' becomes an EQUAL hash table; the merged
;;;;     records are candidates only after the sort, so iteration order does not
;;;;     reach an answer.
;;;;   Cold candidates are resolved one at a time
;;;;     `COLD_READ_CONCURRENCY' is a ceiling on how many persistence reads may
;;;;     overlap, and one read at a time stays under it.  The port has no event
;;;;     loop to await them on, so the bound is kept as the declared constant
;;;;     and the ladder is walked in order — which also keeps each child's
;;;;     diagnostic attributable to the read that produced it.
;;;;   `localeCompare' is STRING<
;;;;     Sibling ids are compared with STRING<, which orders by code point; the
;;;;     original's comparator is locale-sensitive, and the two agree on the
;;;;     ASCII session ids both spell.
;;;;   `using' is UNWIND-PROTECT
;;;;     An observation's `[Symbol.dispose]' call is the `:CLOSE' member the
;;;;     observation plist carries, run by UNWIND-PROTECT on every path.
;;;;   A row is a plist
;;;;     The row shapes are CONTROL-TYPES.LISP's, and a listing is a list; the
;;;;     original answers an array.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The unported peer services
;;; ---------------------------------------------------------------------------

(defconstant +session-query-service-name+ 'session-query
  "The service name the session query engine registers under.

`dsh-session-query' is not part of this port, so the lookup below answers NIL
until a deployment mounts it, and the listing refuses with
QUERY-UNAVAILABLE-ERROR.")

(defun %peer-unimplemented (object operation)
  "Report that the peer service OBJECT implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(defgeneric session-query-list-sessions (query signal)
  (:documentation
   "The durable session records QUERY can enumerate, as a list of `(:HEADER …)'
plists, each header read with EIKONAL.HARNESS.CORE.SESSION's SESSION-HEADER-* accessors.

SIGNAL is the caller's cancellation, or NIL.  The default method refuses.")
  (:method (query signal)
    (declare (ignore signal))
    (%peer-unimplemented query 'session-query-list-sessions)))

(defgeneric session-query-observe-session (query session-id signal)
  (:documentation
   "One shared observation of SESSION-ID through QUERY, as a plist carrying

  :HEADER                the observed session's header
  :EVENTS                the immutable contiguous events at the cut, in log order
  :PROJECTIONS           a projection snapshot `(:AS-OF-SEQ N :VALUES …)', the
                         shape SESSION-PROJECTION-REGISTRY-SNAPSHOT answers
  :INHERITED-EVENT-COUNT the fork-inherited prefix length of the observed log
  :CLOSE                 a thunk releasing the observation

SIGNAL is the caller's cancellation, or NIL.  The default method refuses.")
  (:method (query session-id signal)
    (declare (ignore session-id signal))
    (%peer-unimplemented query 'session-query-observe-session)))

(defgeneric session-query-error-code (condition)
  (:documentation
   "The stable code a session-query failure carries, or NIL.

`:SESSION-QUERY-CORRUPT-SESSION' and `:SESSION-QUERY-SOURCE-CONFLICT' are the
final ones a listing reports as `:CORRUPT'; every other code is retryable.  The
default method answers NIL, which is what a condition that states no code — and
every non-query failure the ladder can meet — reads as.")
  (:method (condition)
    (declare (ignore condition))
    nil))

(defgeneric session-projection-cache-cached-snapshot (cache header offset keys)
  (:documentation
   "The durable projection-cache row CACHE holds for HEADER, or NIL.

OFFSET is the log offset the row must cover and KEYS the projection keys to serve
— `(\"subagent\")' for this module.  The answer is a snapshot record
`(:AS-OF-SEQ N :VALUES …)', the shape SESSION-PROJECTION-REGISTRY-CACHED-SNAPSHOT
answers.  The default method refuses; an absent cache service is never asked.")
  (:method (cache header offset keys)
    (declare (ignore header offset keys))
    (%peer-unimplemented cache 'session-projection-cache-cached-snapshot)))

(defmethod session-projection-cache-cached-snapshot
    ((cache session-projection-cache-service) header offset keys)
  "Read the ported durable projection cache through its own reader.

The generic is this port's seam so a test can stand in for the cache, and the
service name the lookup uses is imported from that package: a symbol spelled here
would never match the registration, and the lookup would answer NIL forever."
  (eikonal.harness.native.session-projection-cache:session-projection-cache-cached-snapshot
   cache header offset keys))

;;; ---------------------------------------------------------------------------
;;; Reading the listing
;;; ---------------------------------------------------------------------------

(defconstant +cold-read-concurrency+ 4
  "Concurrent cold observations per explicit catalog listing.

Current Session persistence providers are local; a networked provider must
promote this to a validated deployment setting.  See the file header for why the
port walks the ladder one candidate at a time under this ceiling.")

(defun %assert-listing-not-cancelled (signal)
  "Stop a listing at its next cancellation checkpoint."
  (when (and signal (abort-signal-aborted-p signal))
    (error 'subagent-cancelled-error :message "subagent listing was cancelled"))
  (values))

(defun %corpus-record< (a b)
  "Order two corpus records by durable creation time, then id."
  (let* ((header-a (getf a :header))
         (header-b (getf b :header))
         (time-a (session-header-created-at header-a))
         (time-b (session-header-created-at header-b)))
    (if (and (realp time-a) (realp time-b) (/= time-a time-b))
        (< time-a time-b)
        (string< (session-header-id header-a) (session-header-id header-b)))))

(defun %prepare-listing (ctx signal)
  "Resolve the listing services once and build one live-preferred session corpus.

Answers a plist carrying `:PROJECTIONS', `:QUERY', `:CACHE', `:CORPUS' (an EQUAL
hash table of id to `(:HEADER … :LIVE …)' records), and `:SUBAGENT-PARENTS' (the
set of ids that have a subagent child)."
  (let ((projections (cordis:context-get (cordis:context-root ctx)
                                         +session-projections-service-name+
                                         :strict nil)))
    ;; Checked before any read, even with zero candidates: mode and label are the
    ;; row's strong contract, so a missing fold capability is a deterministic
    ;; deployment configuration error, never an empty success.
    (unless projections
      (error 'projections-unavailable-error
             :message
             "listing subagents requires the sessionProjections registry (load @deepseek-ai/dsh-session-projection)"))
    ;; A global read through the root, never a caller-scope proxy: the model-facing
    ;; tool and the API proxy reach this module without a `sessions' injection of
    ;; their own, and a scoped read would refuse rather than answer.
    (let ((sessions (cordis:context-get (cordis:context-root ctx)
                                        +sessions-service-name+ :strict nil)))
      (unless sessions
        (error 'session-store-unavailable-error
               :message
               "listing subagents requires the session store (load @deepseek-ai/dsh-session)"))
      (%assert-listing-not-cancelled signal)
      (let ((query (cordis:context-get (cordis:context-root ctx)
                                       +session-query-service-name+ :strict nil)))
        (unless query
          (error 'query-unavailable-error
                 :message
                 "listing subagents requires the sessionQuery service (load @deepseek-ai/dsh-session-query)"))
        ;; Optional acceleration only: an absent cache service just means every
        ;; cold candidate takes the authoritative preparation rung, so it carries
        ;; no error code and no configuration check.
        (let ((cache (cordis:context-get (cordis:context-root ctx)
                                         +session-projection-cache-service-name+
                                         :strict nil))
              (records (handler-case (session-query-list-sessions query signal)
                         (error (condition)
                           ;; A read refused because the caller cancelled is the
                           ;; caller's own cancellation, not a query failure.
                           (%assert-listing-not-cancelled signal)
                           (error condition)))))
          (%assert-listing-not-cancelled signal)
          ;; Live-preferred merge without header reconciliation: a live record
          ;; wins its id wholesale, exactly as a live-preferred corpus serves it.
          (let ((corpus (make-hash-table :test #'equal))
                (subagent-parents (make-hash-table :test #'equal)))
            (dolist (record records)
              (let* ((header (getf record :header))
                     (id (session-header-id header))
                     (live (session-store-get sessions id)))
                (setf (gethash id corpus)
                      (list :header (if live (session-header live) header)
                            :live live))))
            (maphash (lambda (id record)
                       (declare (ignore id))
                       (let ((header (getf record :header)))
                         (when (and (eq (session-header-origin header) :subagent)
                                    (session-header-parent-session header))
                           (setf (gethash (session-header-parent-session header)
                                          subagent-parents)
                                 t))))
                     corpus)
            (list :projections projections
                  :query query
                  :cache cache
                  :corpus corpus
                  :subagent-parents subagent-parents)))))))

;;; ---------------------------------------------------------------------------
;;; One candidate's identity
;;; ---------------------------------------------------------------------------

(defun %snapshot-identity (snapshot)
  "The `subagent' identity SNAPSHOT serves, or NIL when it serves none.

The registry's values object is keyed by the projection's wire key, and its two
no-value spellings — an absent key and the serializable NULL sentinel — both read
here as NIL."
  (when snapshot
    (json-object-field (getf snapshot :values) "subagent")))

(defun %child-row (id identity activity has-children)
  "Materialize one served IDENTITY as its child row."
  (if (eq (getf identity :mode) :one-shot)
      (append (list :kind :child :id id :mode :one-shot)
              (when (member :label identity) (list :label (getf identity :label)))
              (list :activity activity :has-children has-children))
      (list :kind :child :id id :mode :continuable
            :label (getf identity :label)
            :activity activity
            :has-children has-children)))

(defun %diagnostic-row (id reason)
  "One unserved candidate's diagnostic row."
  (list :kind :diagnostic :id id :reason reason))

(alexandria:define-constant +lifecycle-witness-keys+ '(:version :id :created-at :cwd :parent-session :is-seeded :delegation-depth
    :origin :agent-preset)
  :test #'equalp
  :documentation "Immutable header members that distinguish one session lifecycle from another
under the same id.

The header's other members are mutable while a session runs, so they cannot
witness which log was inspected.")

(defun %witness-value (header key)
  "One lifecycle witness member of HEADER, read by its header keyword."
  (case key
    (:version (session-header-version header))
    (:id (session-header-id header))
    (:created-at (session-header-created-at header))
    (:cwd (session-header-cwd header))
    (:parent-session (session-header-parent-session header))
    (:is-seeded (session-header-is-seeded-p header))
    (:delegation-depth (session-header-delegation-depth header))
    (:origin (session-header-origin header))
    (:agent-preset (session-header-agent-preset header))))

(defun %same-lifecycle (header expected)
  "Whether the inspected HEADER still belongs to the enumerated lifecycle EXPECTED."
  (every (lambda (key) (equal (%witness-value header key)
                              (%witness-value expected key)))
         +lifecycle-witness-keys+))

(defun %resolve-cold-identity (query cache header has-children signal)
  "Resolve one cold candidate down the remaining ladder.

An unseeded durable projection-cache row first, otherwise one shared Session
observation.  An absent or transiently failed observation is one `:UNAVAILABLE'
row retried on the next listing; an observation source naming another lifecycle,
and a settled log the fold cannot identify, are final and report `:CORRUPT'."
  (let ((child-id (session-header-id header)))
    ;; A header deliberately exposes only whether a fork cut exists, not its
    ;; integer.  An unseeded lifecycle has the exact cut 0 and may use the cache;
    ;; a seeded lifecycle must read the body before an identity seq can be
    ;; classified as inherited or owned.
    (when (and cache (not (session-header-is-seeded-p header)))
      (let ((cached (handler-case
                        ;; A throwing cache read renders no verdict: the cache is
                        ;; derived data, so its damage — a poisoned stored row —
                        ;; falls through to the authoritative re-fold.
                        (%snapshot-identity
                         (session-projection-cache-cached-snapshot
                          cache header 0 '("subagent")))
                      (error () nil))))
        ;; An unseeded child's descriptor is owned at every valid seq.
        ;; Everything else falls through to preparation: an absent key and the
        ;; NULL sentinel, whose verdict belongs to the authoritative re-fold.
        (when (and cached (not (eq cached 'cl:null)))
          (return-from %resolve-cold-identity
            (%child-row child-id cached :inactive has-children)))))
    (%assert-listing-not-cancelled signal)
    (let ((observation
            (handler-case (session-query-observe-session query child-id signal)
              (error (condition)
                ;; Per-child isolation: durable corruption is stable; absence and
                ;; backend failures remain retryable.  Either way, the listing
                ;; itself still succeeds.
                (%assert-listing-not-cancelled signal)
                (return-from %resolve-cold-identity
                  (%diagnostic-row
                   child-id
                   (if (member (session-query-error-code condition)
                               '(:session-query-corrupt-session
                                 :session-query-source-conflict))
                       :corrupt
                       :unavailable)))))))
      (unwind-protect
           (progn
             (%assert-listing-not-cancelled signal)
             ;; A session id names a slot, not a lifecycle: a child deleted and
             ;; re-published under another owner between the enumeration and this
             ;; read must not leak into the old parent's listing.
             (unless (%same-lifecycle (getf observation :header) header)
               (return-from %resolve-cold-identity
                 (%diagnostic-row child-id :corrupt)))
             (let ((identity (%snapshot-identity (getf observation :projections))))
               (if (or (null identity)
                       (eq identity 'cl:null)
                       (< (getf identity :seq) (getf observation :inherited-event-count)))
                   (%diagnostic-row child-id :corrupt)
                   (%child-row child-id identity :inactive has-children))))
        (funcall (getf observation :close))))))

;;; ---------------------------------------------------------------------------
;;; Candidate rows
;;; ---------------------------------------------------------------------------

(defun %resolve-candidate-rows (candidates listing signal)
  "Resolve projection-backed rows for aligned CANDIDATES.

Answers a vector aligned with CANDIDATES, whose unserved entries are NIL — the
live path omits a child whose descriptor is not established yet, and the cold
path always answers a row.  CANDIDATES is a list; a live candidate is read from
the registry's own snapshot and a cold one through the ladder."
  (let* ((projections (getf listing :projections))
         (query (getf listing :query))
         (cache (getf listing :cache))
         (subagent-parents (getf listing :subagent-parents))
         (rows (make-array (length candidates) :initial-element nil))
         (cold-reads '()))
    (loop for candidate in candidates
          for index from 0
          do (let* ((header (getf candidate :header))
                    (child-id (session-header-id header))
                    (live (getf candidate :live)))
               (if (or (null live) (null projections))
                   ;; No live session, or no registry to fold it through: the row
                   ;; keeps its header facts and reports no identity, which is the
                   ;; creation-window state as well.
                   (push (cons index header) cold-reads)
                   (multiple-value-bind (snapshot ok-p)
                       (handler-case
                           (values (session-projection-registry-snapshot
                                    projections live '("subagent"))
                                   t)
                         ;; A rejecting identity fold is deterministic data damage
                         ;; in this child; contain it as one diagnostic instead of
                         ;; failing the whole listing.
                         (error () (values nil nil)))
                     (cond
                       ((not ok-p)
                        (setf (aref rows index) (%diagnostic-row child-id :corrupt)))
                       (t
                        ;; Read only the identity unit.  A live child without an
                        ;; identity yet is the creation window before the
                        ;; establishing provider appends its descriptor.
                        (let ((identity (%snapshot-identity snapshot)))
                          (when (and identity
                                     (not (eq identity 'cl:null))
                                     (session-is-own-seq live (getf identity :seq)))
                            (setf (aref rows index)
                                  (%child-row
                                   child-id identity :running
                                   (and (gethash child-id subagent-parents) t)))))))))))
    (dolist (read (nreverse cold-reads))
      (let ((header (cdr read)))
        (setf (aref rows (car read))
              (%resolve-cold-identity query cache header
                                      (and (gethash (session-header-id header)
                                                    subagent-parents)
                                           t)
                                      signal))))
    ;; Cold candidates came from the query corpus and are resolved in the order
    ;; the enumeration produced them; see the file header for the ceiling.
    (%assert-listing-not-cancelled signal)
    rows))

;;; ---------------------------------------------------------------------------
;;; The complete tree
;;; ---------------------------------------------------------------------------

(defun %descendant-candidates (corpus root-session-id)
  "Build origin-classified candidates from the complete tree without recursion.

Answers `(:RECORD … :PARENT-ID … :DEPTH …)' plists in stable pre-order, the
durable direct parent from the enumerated header and the depth counting edges
from the root.  Ordinary sessions and one-shot children remain traversal nodes,
so a continuable child below either is still discovered."
  (let ((children (make-hash-table :test #'equal)))
    (maphash (lambda (id record)
               (declare (ignore id))
               (let ((parent-id (session-header-parent-session (getf record :header))))
                 (when parent-id
                   (push record (gethash parent-id children)))))
             corpus)
    (let ((parents '()))
      (maphash (lambda (parent-id siblings)
                 (declare (ignore siblings))
                 (push parent-id parents))
               children)
      (dolist (parent-id parents)
        (setf (gethash parent-id children)
              (sort (gethash parent-id children) #'%corpus-record<))))
    (let ((positioned '())
          (stack '())
          (visited (make-hash-table :test #'equal)))
      (setf (gethash root-session-id visited) t)
      (dolist (record (reverse (gethash root-session-id children)))
        (push (list :record record :parent-id root-session-id :depth 1) stack))
      (loop while stack
            do (let* ((position (pop stack))
                      (record (getf position :record))
                      (header (getf record :header))
                      (id (session-header-id header)))
                 (unless (gethash id visited)
                   (setf (gethash id visited) t)
                   (when (eq (session-header-origin header) :subagent)
                     (push position positioned))
                   (dolist (child (reverse (gethash id children)))
                     (push (list :record child
                                 :parent-id id
                                 :depth (1+ (getf position :depth)))
                           stack)))))
      (nreverse positioned))))

;;; ---------------------------------------------------------------------------
;;; The public listings
;;; ---------------------------------------------------------------------------

(defun list-children (ctx parent-session-id &optional signal)
  "Enumerate one parent's origin-classified direct children.

Candidates come from the live-preferred merge of the session store and optional
session persistence, each identity served from the `subagent' projection unit:
the registry's snapshot for a live child; for a cold one, a durable
projection-cache read for an unseeded lifecycle, else one shared Session
observation carrying the exact inherited cut.  Answers rows ordered by
`created-at', then id; see SUBAGENT-RUNTIME-LIST-CHILDREN for the cancellation
and failure contract."
  (let* ((listing (%prepare-listing ctx signal))
         (corpus (getf listing :corpus))
         (candidates '()))
    (maphash (lambda (id record)
               (declare (ignore id))
               (let ((header (getf record :header)))
                 (when (and (equal (session-header-parent-session header)
                                   parent-session-id)
                            (eq (session-header-origin header) :subagent))
                   (push record candidates))))
             corpus)
    (let ((rows (%resolve-candidate-rows (sort candidates #'%corpus-record<)
                                         listing signal)))
      (loop for row across rows when row collect row))))

(defun list-descendants (ctx root-session-id &optional signal)
  "Enumerate every session-backed subagent below one root in stable pre-order.

Ordinary sessions and one-shot children remain traversal nodes, so a continuable
child below either is still discovered.  Classification uses the same
projection-backed runtime as LIST-CHILDREN; no Agent is loaded or resumed.
Answers interpreted subagents with their durable direct parent and root-relative
depth."
  (let* ((listing (%prepare-listing ctx signal))
         (positioned (%descendant-candidates (getf listing :corpus) root-session-id))
         (rows (%resolve-candidate-rows
                (mapcar (lambda (position) (getf position :record)) positioned)
                listing signal))
         (entries '()))
    (loop for position in positioned
          for index from 0
          do (let ((row (aref rows index)))
               (when row
                 (push (append row (list :parent-id (getf position :parent-id)
                                         :depth (getf position :depth)))
                       entries))))
    (nreverse entries)))
