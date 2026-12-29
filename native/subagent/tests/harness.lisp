;;;; harness.lisp --- the continuable stack fixture
;;;;
;;;; The three continuous-resolution specs (`continuation-inheritance.spec.ts',
;;;; `list-children.spec.ts', and `continuation.spec.ts') all boot a production
;;;; stack — the agent loop as the registered agent factory, the JSONL
;;;; persistence backend, the session store and projection registry, one or more
;;;; subagent providers, and stand-ins for the two peer services this port does
;;;; not carry (`dsh-session-query' and `dsh-session-projection-cache').
;;;;
;;;; Differences from the original:
;;;;
;;;;   The agent factory is the production AgentLoop
;;;;     `mountAgentLoopTestDependencies' plus `mountAgentLoopTestHarness' mount
;;;;     the loop's six dependencies and the loop itself, which registers the
;;;;     factory the continuation manager creates children through — the port's
;;;;     EIKONAL.HARNESS.TEST-SUPPORT.AGENT-LOOP-TESTKIT.
;;;;   The providers are stubs registered under the original names
;;;;     `subagent-spawn-in-process' and `subagent-fork-in-process' are separate
;;;;     ports.  Their whole continuable contribution is `prepareContinuable':
;;;;     spawn answers no seed, fork answers the parent's completed-turn prefix
;;;;     (events up to and including the last `turn/end').  CONTINUABLE-PROVIDER
;;;;     reproduces exactly that contribution on this seam, so the manager, the
;;;;     session it mints, and every policy event are the production ones.
;;;;   The two peer services are stubs
;;;;     STUB-SESSION-QUERY implements the two generics LIST-CHILDREN.LISP
;;;;     declares, reading the persistence backend and the live store the way the
;;;;     original's `TestSessionQuery' engine does.  `dsh-session-projection-cache'
;;;;     is simply not mounted, which is the deployment shape both the original and
;;;;     this port admit (an absent cache only means every cold candidate takes the
;;;;     authoritative preparation rung).
;;;;   A gated model call is a function-valued script entry
;;;;     `GatedAdapter' holds a stream open until a promise the case resolves.
;;;;     There is no event loop here: a scripted entry may be a function of the
;;;;     request, and the synchronous driver calls it from inside the model call —
;;;;     which is the window where the original awaited its gate.  A case that
;;;;     needs a mid-turn observation therefore runs it inside that function.
;;;;   A scratch root is removed by RUN-TESTS
;;;;     The original's `afterEach' removes each temp root.  Every directory this
;;;;     run creates is remembered here and removed by RUN-TESTS, and a leak is
;;;;     reported as a failure, the idiom the sibling persistence suite uses.

(in-package #:eikonal.harness.native.subagent/tests)

(defun mount-native-jsonl-persistence (ctx root)
  "Mount the native JSONL persistence backend under the seam key."
  (host:context-mount-bundle
   ctx
   (list (eikonal.harness.native.session-persistence-jsonl:make-jsonl-session-persistence
          :context ctx
          :configuration
          (eikonal.harness.native.session-persistence-jsonl:make-jsonl-session-persistence-config
           (list :root root))))
   :provide (list (cons :jsonl-session-persistence
                        eikonal.harness.native.session-persistence:+session-persistence-service-name+))))

(defun mount-native-approval (ctx)
  "Mount the native approval service under the consumer key.

The service owns the `approvalState' projection unit and requires the registry
the agent-loop fixture already mounted; its configuration is schemaless, which
the service admits and defaults to `:ASK'."
  (let* ((projections (context-get ctx +session-projections-service-name+))
         (service (make-approval-service
                   :context ctx :projections projections
                   :configuration
                   (eikonal.harness.native.user-approval:make-approval-config
                    nil))))
    (host:context-mount-bundle ctx (list service) :provide (list (cons :approval-service +approval-service-name+)))))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *scratch-counter* 0
  "Makes every scratch name this run mints distinct.")

(defun make-scratch-dir (&optional (prefix "dsh-subagent-"))
  "Create an owner-only scratch directory under the temporary directory.

The name carries the process id, a counter, and a freshly seeded random suffix:
SBCL's default random state is initialized deterministically, so a bare
`(random …)' would hand two consecutive runs the same directory — and the second
run would then meet the first run's stored sessions."
  (let* ((base (string-right-trim "/" (namestring (uiop:temporary-directory))))
         (path (format nil "~a/~a~d-~d-~36r"
                       base prefix (sb-posix:getpid) (incf *scratch-counter*)
                       (random (expt 2 60) (make-random-state t)))))
    (ensure-directories-exist (concatenate 'string path "/"))
    (push path *scratch-dirs*)
    path))

(defun remove-scratch-dirs ()
  "Remove every scratch directory this run created, reporting a leak."
  (let ((failures '()))
    (loop while *scratch-dirs*
          for path = (pop *scratch-dirs*)
          do (handler-case
                 (uiop:delete-directory-tree (uiop:ensure-directory-pathname path)
                                             :validate t :if-does-not-exist :ignore)
               (error (condition) (push (cons path condition) failures))))
    (when failures
      (error "~d scratch dir(s) could not be removed: ~{~a~^; ~}"
             (length failures)
             (mapcar (lambda (pair) (format nil "~a (~a)" (car pair) (cdr pair)))
                     failures)))))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defun text-response (text)
  "One scripted reply streaming TEXT, then finishing on its own."
  (let ((chunks (list (list :type :block-start :index 0 :block-type :text))))
    (loop for character across text
          do (setf chunks (append chunks
                                  (list (list :type :text-delta :index 0
                                              :text (string character))))))
    (coerce (append chunks
                    (list (list :type :block-end :index 0
                                :block (list :type :text :text text))
                          (list :type :usage :usage (list :input-tokens 10
                                                          :output-tokens (length text)))
                          (list :type :finish :reason (list :kind :stop))))
            'vector)))

(defclass scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor scripted-adapter-script)
   (requests :initform '() :accessor scripted-adapter-requests)
   (lock :initform (eikonal.harness.threads:make-mutex
                    :name "subagent test scripted adapter")
         :reader scripted-adapter-lock))
  (:documentation
   "An adapter replaying one written-down script, remembering every call it served.

Each call shifts the next entry, so the nth model call gets the nth reply.  An
entry is a vector of chunks or a function of the request answering one; the
function shape is where a case performs a mid-turn observation, see the file
header.

The mock models accept the reasoning efforts a case may declare, which is what
frees `LLM-PREPARE-CALL' from refusing an explicit effort; no effort is the
default, so a request that declares none is passed through untouched."))

(defmethod adapter-resolve-model ((adapter scripted-adapter) provider model
                                  &optional signal)
  "The base metadata plus the reasoning efforts a declared request may name.

No default effort is offered, so a request that names none is validated without
anything being materialized and its logged configuration stays as the caller
wrote it."
  (declare (ignore signal))
  (append (call-next-method)
          (list :reasoning
                (list :efforts
                      (vector (list :id "low" :name "Low")
                              (list :id "medium" :name "Medium")
                              (list :id "high" :name "High")
                              (list :id "max" :name "Max"))))))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (declare (ignore on-chunk))
  (let ((entry nil))
    (eikonal.harness.threads:with-mutex ((scripted-adapter-lock adapter))
      (push options (scripted-adapter-requests adapter))
      (setf entry (pop (scripted-adapter-script adapter))))
    (unless entry
      (error "scripted adapter: script exhausted"))
    (if (functionp entry) (funcall entry options) entry)))

(defun served-requests (adapter)
  "ADAPTER's served requests, oldest first."
  (eikonal.harness.threads:with-mutex ((scripted-adapter-lock adapter))
    (reverse (scripted-adapter-requests adapter))))

;;; ---------------------------------------------------------------------------
;;; The two peer services
;;; ---------------------------------------------------------------------------

(define-condition stub-query-corrupt-error (error)
  ()
  (:documentation
   "The failure the stub query reports for a read it could not complete.

The original's engine answers a query failure code; this is the corruption one,
which is the only code the listing ladder reads as a final verdict."))

(defmethod session-query-error-code ((condition stub-query-corrupt-error))
  (declare (ignore condition))
  :session-query-corrupt-session)

(defclass stub-session-query ()
  ((ctx :initarg :ctx :reader stub-session-query-ctx)
   (list-before :initform nil :accessor stub-query-list-before)
   (list-failure :initform nil :accessor stub-query-list-failure)
   (list-count :initform 0 :accessor stub-query-list-count)
   (observe-before :initform nil :accessor stub-query-observe-before)
   (observe-failures :initform '() :accessor stub-query-observe-failures)
   (observe-headers :initform '() :accessor stub-query-observe-headers)
   (snapshot-keys :initform '("subagent") :accessor stub-query-snapshot-keys)
   (observe-counts :initform (make-hash-table :test #'equal)
                   :accessor stub-query-observe-counts))
  (:documentation
   "The port's stand-in for `dsh-session-query'.

Implements the two generics LIST-CHILDREN.LISP declares by reading the live
session store and the mounted persistence backend, which is the corpus and point
read the original's `TestSessionQuery' engine serves.  The three hooks reproduce
the original's `vi.spyOn' scripts: a failing enumeration, a per-id point-read
failure, and a point read whose header names another lifecycle."))

(defun stub-query-of (ctx)
  "CTX's session-query stub."
  (context-get ctx +session-query-service-name+))

(defmethod session-query-list-sessions ((query stub-session-query) signal)
  "Every enumerable session record, live entries first."
  (incf (stub-query-list-count query))
  (when (stub-query-list-before query) (funcall (stub-query-list-before query)))
  (when (stub-query-list-failure query)
    (error (stub-query-list-failure query)))
  (let* ((ctx (stub-session-query-ctx query))
         (store (context-get ctx +sessions-service-name+))
         (persistence (context-get ctx +session-persistence-service-name+ :strict nil))
         (seen (make-hash-table :test #'equal))
         (records '()))
    (dolist (session (coerce (session-store-list store) 'list))
      (let ((id (session-id session)))
        (unless (gethash id seen)
          (setf (gethash id seen) t)
          (push (list :header (session-header session)) records))))
    (when persistence
      (loop for snapshot across (session-persistence-list persistence :signal signal)
            for header = (session-persistence-snapshot-header snapshot)
            for id = (session-header-id header)
            unless (gethash id seen)
              do (setf (gethash id seen) t)
                 (push (list :header header) records)))
    (nreverse records)))

(defmethod session-query-observe-session ((query stub-session-query) id signal)
  "One shared point read of ID through the persistence backend."
  (incf (gethash id (stub-query-observe-counts query) 0))
  (when (stub-query-observe-before query) (funcall (stub-query-observe-before query)))
  (let ((failure (cdr (assoc id (stub-query-observe-failures query) :test #'equal))))
    (when failure (error failure)))
  (let* ((ctx (stub-session-query-ctx query))
         (persistence (context-get ctx +session-persistence-service-name+ :strict nil))
         (projections (context-get ctx +session-projections-service-name+))
         (handle nil))
    (handler-case
        (let* ((read (session-handle-read (setf handle
                                                 (session-persistence-open
                                                  persistence id :read
                                                  :signal signal))))
               ;; A list, the shape the port's cold resume reads with NTHCDR.
               (events (coerce (session-handle-read-result-events read) 'list))
               (state (session-handle-read-result-event-state read))
               (stored-header (session-handle-header handle))
               (inherited (session-handle-inherited-event-count handle))
               (mutate (cdr (assoc id (stub-query-observe-headers query) :test #'equal)))
               (header (if mutate (funcall mutate stored-header) stored-header))
               (session (session-from-restore id (coerce events 'vector)
                                              header inherited state)))
          ;; The served keys are the listing's own need; a case that wants a
          ;; foreign unit's view evaluated adds its key through
          ;; SCRIPT-QUERY-SNAPSHOT-KEYS, which is how the hostile-unit cases make
          ;; that view run.
          (list :header header
                :events events
                :inherited-event-count (or inherited 0)
                :projections (session-projection-registry-snapshot
                              projections session
                              (stub-query-snapshot-keys query))
                :close (lambda () (session-handle-close handle))))
      (error ()
        ;; The original's engine reports a read it could not complete as a
        ;; corrupt session, which is the code the ladder reads as final.
        (when handle (session-handle-close handle))
        (error 'stub-query-corrupt-error)))))

(defun script-query-list-before (ctx thunk)
  "Run THUNK at the top of every enumeration CTX's stub serves."
  (setf (stub-query-list-before (stub-query-of ctx)) thunk))

(defun script-query-list-failure (ctx condition)
  "Make CTX's session-query stub fail every enumeration with CONDITION."
  (setf (stub-query-list-failure (stub-query-of ctx)) condition))

(defun script-query-observe-before (ctx thunk)
  "Run THUNK at the top of every point read CTX's stub serves."
  (setf (stub-query-observe-before (stub-query-of ctx)) thunk))

(defun script-query-observe-failure (ctx id condition)
  "Make CTX's session-query stub fail ID's point read with CONDITION."
  (push (cons id condition) (stub-query-observe-failures (stub-query-of ctx))))

(defun unscript-query-observe-failure (ctx id)
  "Remove ID's scripted point-read failure from CTX's stub."
  (setf (stub-query-observe-failures (stub-query-of ctx))
        (remove id (stub-query-observe-failures (stub-query-of ctx))
                :key #'car :test #'equal)))

(defun script-query-snapshot-keys (ctx keys)
  "Make CTX's stub serve KEYS from its point-read projection snapshot."
  (setf (stub-query-snapshot-keys (stub-query-of ctx)) keys))

(defun script-query-observe-header (ctx id mutator)
  "Make CTX's session-query stub answer ID's point read with MUTATOR's header.

MUTATOR is a function of the stored header answering the header to report."
  (push (cons id mutator) (stub-query-observe-headers (stub-query-of ctx))))

(defun query-list-count (ctx)
  "How many enumerations CTX's session-query stub served."
  (stub-query-list-count (stub-query-of ctx)))

(defun query-observe-count (ctx id)
  "How many point reads of ID CTX's session-query stub served."
  (gethash id (stub-query-observe-counts (stub-query-of ctx)) 0))

;;; ---------------------------------------------------------------------------
;;; The projection-cache peer
;;; ---------------------------------------------------------------------------

(defclass stub-projection-cache ()
  ((answer :initarg :answer :accessor stub-cache-answer)
   (calls :initform '() :accessor stub-cache-calls))
  (:documentation
   "The port's stand-in for `dsh-session-projection-cache'.

ANSWER is a snapshot record `(:AS-OF-SEQ N :VALUES …)', NIL, or a function of
`(header offset keys)' answering one; the original's `cachedSnapshot' spy."))

(defmethod session-projection-cache-cached-snapshot
    ((cache stub-projection-cache) header offset keys)
  (push (list header offset keys) (stub-cache-calls cache))
  (let ((answer (stub-cache-answer cache)))
    (if (functionp answer) (funcall answer header offset keys) answer)))

(defun provide-projection-cache (ctx &optional answer)
  "Provide a projection-cache stub on CTX whose read answers ANSWER."
  (let ((cache (make-instance 'stub-projection-cache :answer answer)))
    (context-provide ctx +session-projection-cache-service-name+ cache)
    cache))

;;; ---------------------------------------------------------------------------
;;; Descriptors and live sessions
;;; ---------------------------------------------------------------------------

(defun descriptor-payload (label &optional (version +subagent-descriptor-version+))
  "One `subagent/descriptor' payload naming LABEL."
  (list :version version :mode :continuable :provider "spawn" :label label))

(defun make-live-session (ctx id meta)
  "Create one live store session named ID with META, answering it."
  (session-store-create (context-get ctx +sessions-service-name+) ctx id
                        (list :meta meta)))

(defun make-live-child (ctx parent-session-id id &key (label "live child") created-at
                                                          (origin :subagent) no-descriptor)
  "Publish one live child session with a turn and, unless NO-DESCRIPTOR, a descriptor."
  (let ((session (make-live-session
                  ctx id
                  (append (list :parent-session parent-session-id :origin origin)
                          (when created-at (list :created-at created-at))))))
    (session-append session :turn/start (list :turn 1))
    (unless no-descriptor
      (session-append session :subagent/descriptor (descriptor-payload label)))
    session))

;;; ---------------------------------------------------------------------------
;;; Authoring a stored (cold) session
;;; ---------------------------------------------------------------------------

(defun authoring-events (rows)
  "ROWS materialized as one sequenced, contiguous event vector.

A row is `(:TYPE … :DATA … [:SURFACE-OP …])'; the events are minted through a
detached session, which is what assigns their sequence numbers the way the
persistence contract requires."
  (let ((scratch (session-create "authoring-scratch")))
    (dolist (row rows)
      (if (member :surface-op row)
          (session-append scratch (getf row :type) (getf row :data)
                          :surface-op (getf row :surface-op))
          (session-append scratch (getf row :type) (getf row :data))))
    (session-events scratch 0 nil :decode nil)))

(defun author-child (ctx id header rows &optional inherited-count)
  "Author one persisted child session directly against the backend.

HEADER is a partial SessionHeader plist, ROWS the event rows, and
INHERITED-COUNT, when supplied, the fork cut a `session/end-seed' marker is
inserted at — the original's `seedStoredSession'.  Answers ID."
  (let* ((persistence (context-get ctx +session-persistence-service-name+))
         (seeded (not (null inherited-count)))
         (full-rows (if seeded
                        (append (subseq rows 0 inherited-count)
                                (list (list :type :session/end-seed
                                            :data (list :inherited t)))
                                (subseq rows inherited-count))
                        rows))
         ;; The `:type :session' envelope marker is the encoder's own addition, so
         ;; the logical header this hands the backend must not carry it.
         (stored-header
           (append (list :version +session-format-version+
                         :id id
                         :created-at (or (getf header :created-at) 1)
                         :is-seeded (and seeded t)
                         :delegation-depth 0)
                   (loop for (key value) on header by #'cddr
                         unless (member key '(:created-at)) append (list key value))))
         (handle (session-persistence-create persistence stored-header
                                             :inherited-event-count inherited-count)))
    (session-handle-append handle (authoring-events full-rows))
    (session-handle-flush handle)
    (session-handle-close handle)
    id))

(defun child-rows (descriptor)
  "One complete-turn child log carrying DESCRIPTOR, the original's `childEvents'."
  (list (list :type :turn/start :data (list :turn 1))
        (list :type :user/message
              :data (create-user-message (vector (list :type :text :text "work"))
                                         (list :kind :user))
              :surface-op :append)
        (list :type :subagent/descriptor :data descriptor)
        (list :type :turn/end :data (list :turn 1 :reason (list :kind :completed)))))

;;; ---------------------------------------------------------------------------
;;; The listings
;;; ---------------------------------------------------------------------------

(defun list-children-of (ctx parent-session-id &optional signal)
  "PARENT-SESSION-ID's direct children through the runtime's public face."
  (subagent-runtime-list-children (subagents-of ctx) parent-session-id signal))

(defun list-descendants-of (ctx root-session-id &optional signal)
  "ROOT-SESSION-ID's complete subagent tree through the runtime's public face."
  (subagent-runtime-list-descendants (subagents-of ctx) root-session-id signal))

(defun row-id (row)
  "ROW's child or diagnostic id."
  (getf row :id))

(defun row-of (rows id)
  "The row in ROWS naming ID, or NIL."
  (find id rows :key #'row-id :test #'equal))

(defun child-row-p (row)
  "Whether ROW is a child row."
  (eq :child (getf row :kind)))

(defun diagnostic-row-p (row)
  "Whether ROW is a diagnostic row."
  (eq :diagnostic (getf row :kind)))

(defun child-row-matches-p (row expected)
  "Whether ROW matches the expected child ROW, member by member."
  (and (plist-matches-p row expected)
       (= (length row) (length expected))))

;;; ---------------------------------------------------------------------------
;;; A hostile foreign projection unit
;;; ---------------------------------------------------------------------------

(defun register-hostile-projection (ctx)
  "Register the original's hostile probe unit on CTX's projection registry.

Its fold never throws; its view detonates only for a log labelled `poison me',
which is what proves per-child isolation of a foreign unit's failure."
  (session-projection-registry-register
   (context-get ctx +session-projections-service-name+) ctx
   (make-projection-definition
    :key "subagentListHostileProbe"
    :state-schema (lambda (value) value)
    :init (lambda (header inherited) (declare (ignore header inherited)) '())
    :apply (lambda (state event)
             (if (and (eq :subagent/descriptor (event-type event))
                      (equal "poison me" (getf (event-data event) :label)))
                 (list :poisoned t)
                 state))
    :wire-view-schema (lambda (value) value)
    :wire-view (lambda (state)
                 (when (getf state :poisoned)
                   (error "hostile unit rejects the poisoned log"))
                 'cl:null)
    :state-version 1)))

(defclass stub-permission-presets ()
  ((current :initarg :current :accessor stub-permission-presets-current)
   (calls :initform '() :accessor stub-permission-presets-calls))
  (:documentation
   "A permission-preset roster whose one read a case scripts.

CURRENT is a preset keyword, or a function of the session answering one, which
is the original's `current: (session) => …' spy.  CALLS records the sessions
every read was asked about, newest first, which is what lets a case assert the
parent was read exactly once."))

;; The roster hook is an internal generic CHILD-AGENT.LISP declares for a service
;; this port does not carry, so the method is added to that exact symbol; the
;; tests package's own `permission-presets-current' is a different, unexported
;; symbol and adding a method there would create a second generic nothing calls.
(defmethod eikonal.harness.native.subagent::permission-presets-current
    ((presets stub-permission-presets) session)
  (push session (stub-permission-presets-calls presets))
  (let ((current (stub-permission-presets-current presets)))
    (if (functionp current) (funcall current session) current)))

(defun permission-preset-reads (ctx)
  "The sessions CTX's permission roster was asked about, oldest first."
  (reverse (stub-permission-presets-calls
            (context-get ctx eikonal.harness.native.subagent::+permission-presets-service-name+))))

(defun provide-permission-presets (ctx reading)
  "Provide a permission-preset roster on CTX whose read answers READING.

READING is a preset keyword or a function of the session.  Answers the roster.

The runtime is a native service: it captures its collaborators as constructor
arguments, so a roster installed after the runtime mount would never reach it.
CONTINUABLE-STACK therefore always mounts a roster, and this sets the reading on
that same instance (also clearing the recorded reads) rather than replacing the
service the runtime already holds."
  (let ((roster (context-get ctx eikonal.harness.native.subagent::+permission-presets-service-name+
                             :strict nil)))
    (if roster
        (progn
          (setf (stub-permission-presets-current roster) reading
                (stub-permission-presets-calls roster) '())
          roster)
        (let ((fresh (make-instance 'stub-permission-presets :current reading)))
          (context-provide ctx eikonal.harness.native.subagent::+permission-presets-service-name+
                           fresh)
          fresh))))

;;; ---------------------------------------------------------------------------
;;; Providers
;;; ---------------------------------------------------------------------------

(defun completed-turn-prefix (parent)
  "The balanced completed-turn prefix of PARENT's log, or NIL.

Every event up to and including the last `turn/end', which is what the fork
provider's `prepareContinuable' answers; an empty prefix is answered as NIL so the
child is minted unseeded, exactly as upstream omits an empty seed."
  (let* ((events (session-events (agent-session parent) 0 nil :decode nil))
         (last-end nil))
    (loop for index from 0 below (length events)
          when (eq :turn/end (event-type (aref events index)))
            do (setf last-end index))
    (when last-end
      (subseq events 0 (1+ last-end)))))

(defun seed-contribution (request)
  "The fork provider's creation contribution for REQUEST.

The parent's completed-turn prefix, or nothing when no turn has completed — the
`seed.length > 0 ? { seed } : {}' the original writes."
  (let ((seed (completed-turn-prefix (getf request :parent))))
    (when seed (list :seed seed))))

(defun continuable-provider (name &key prepare-continuable)
  "A provider named NAME whose continuable contribution is PREPARE-CONTINUABLE.

The default reproduces each in-process backend: `spawn' answers no seed, `fork'
answers the parent's completed-turn prefix.  START is inert, because these cases
never take the one-shot path."
  (make-subagent-provider
   :name name
   :capabilities (make-subagent-capabilities :agent-options t :output-schema t
                                             :depth-limit t :tool-filter t
                                             :persona t)
   :inherits-parent-context (equal name "fork")
   :start (lambda (request)
            (declare (ignore request))
            (error "the continuable fixture serves no one-shot run for ~a" name))
   :prepare-continuable
   (or prepare-continuable
       (if (equal name "fork")
           #'seed-contribution
           (lambda (request) (declare (ignore request)) nil)))))

(defun register-continuable-providers (ctx &optional (entries '("spawn" "fork")))
  "Register ENTRIES as continuable providers on CTX's runtime.

An entry is a provider name, or a `(NAME . PREPARE-CONTINUABLE)' pair when the
case needs to script that provider's creation contribution."
  (dolist (entry entries)
    (subagent-runtime-register-provider
     (subagents-of ctx)
     (if (consp entry)
         (continuable-provider (car entry) :prepare-continuable (cdr entry))
         (continuable-provider entry)))))

;;; ---------------------------------------------------------------------------
;;; The stack
;;; ---------------------------------------------------------------------------

(defstruct (continuable-stack (:constructor %make-continuable-stack))
  "One booted continuable composition.

CTX is the mounted context, HARNESS the loop test harness, ROOT the persistence
scratch root or NIL, ADAPTER the scripted model, PARENT the live parent Agent the
harness created, PERSISTENCE the mounted JSONL backend's fiber or NIL, and
RUNTIME the subagent-runtime plugin's fiber, which a case disposes to unload the
continuable manager."
  (ctx nil)
  (harness nil)
  (root nil)
  (adapter nil)
  (parent nil)
  (persistence nil)
  (runtime nil))

(defun listing-stack (&key (store t) (projections t) (session-query t) persistence)
  "Mount exactly the collaborators a listing needs, minus the ones the case omits.

The original's `setup' is the production stack; these two are its
`setupWithoutProjections' and its listing-only shapes, where a missing
collaborator is the condition under test."
  (let ((ctx (make-context)))
    (when store (eikonal.harness.test-support.session-testkit:mount-native-session ctx))
    (when projections (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx))
    (when persistence
      (mount-native-jsonl-persistence ctx (make-scratch-dir)))
    (when session-query
      (context-provide ctx +session-query-service-name+
                       (make-instance 'stub-session-query :ctx ctx)))
    (load-plugin ctx 'subagent-runtime)
    ctx))

(defun without-projections-stack ()
  "A context with only the session store and the subagent runtime mounted.

The original's `setupWithoutProjections': the listing must fail loud for the
missing projection registry rather than answer an empty success."
  (listing-stack :projections nil :session-query nil))

(defun continuable-stack (&key script (persistence t) (session-query t)
                               (max-active-subagents nil) settings
                               sandbox-options approval-p permission-presets
                               projection-cache
                               (providers '("spawn" "fork"))
                               (parent-id "parent"))
  "Boot the continuable stack and answer a CONTINUABLE-STACK.

SCRIPT is the adapter's scripted entries.  PERSISTENCE mounts the JSONL backend
under a scratch root unless NIL.  SESSION-QUERY mounts the peer stub unless NIL.
SETTINGS, when supplied, mounts the in-memory settings provider before the
runtime so its section is installed.  SANDBOX-OPTIONS, when supplied, is the
sandbox-policy plugin's configuration; APPROVAL-P mounts the approval service;
PERMISSION-PRESETS provides a roster whose read answers it (a keyword, or a
function of the session)."
  (let* ((ctx (make-context))
         (root (when persistence (make-scratch-dir)))
         (persistence-fiber (when persistence
                              (mount-native-jsonl-persistence ctx root)))
         (adapter (make-instance 'scripted-adapter :script (copy-list script))))
    (mount-agent-loop-test-dependencies ctx)
    (when settings
      (eikonal.harness.test-support.settings-testkit:mount-native-settings ctx))
    (let ((harness (mount-agent-loop-test-harness ctx)))
      (when session-query
        (context-provide ctx +session-query-service-name+
                         (make-instance 'stub-session-query :ctx ctx)))
      (when sandbox-options
        (eikonal.harness.test-support.sandbox-policy-testkit:mount-native-sandbox-policy
         ctx sandbox-options))
      (when approval-p
        (mount-native-approval ctx))
      ;; Always mounted: the runtime captures the roster it is constructed with,
      ;; so a case that supplies one later (PROVIDE-PERMISSION-PRESETS) must
      ;; find the same instance rather than add a service the runtime never saw.
      (context-provide ctx eikonal.harness.native.subagent::+permission-presets-service-name+
                       (make-instance 'stub-permission-presets
                                      :current permission-presets))
      (when projection-cache
        (provide-projection-cache ctx (if (eq projection-cache t) nil projection-cache)))
      (let ((runtime-fiber
              (load-plugin ctx 'subagent-runtime
                           (when max-active-subagents
                             (list :max-active-subagents max-active-subagents)))))
        (register-continuable-providers ctx providers)
        (llm-register-adapter ctx (list "mock" "spawn" "fork") adapter)
        (%make-continuable-stack
         :ctx ctx :harness harness :root root :adapter adapter
         :persistence persistence-fiber :runtime runtime-fiber
         :parent (harness.create harness parent-id
                                 (list :provider "mock" :model "mock")))))))

(defun stack-ctx (stack) (continuable-stack-ctx stack))
(defun stack-parent (stack) (continuable-stack-parent stack))
(defun stack-adapter (stack) (continuable-stack-adapter stack))
(defun stack-runtime (stack)
  "STACK's subagent-runtime plugin fiber, which unloading disposes."
  (continuable-stack-runtime stack))

(defun adapter-fallback (adapter &rest script)
  "Serve SCRIPT for the calls after ADAPTER's own entropy runs out."
  (eikonal.harness.threads:with-mutex ((scripted-adapter-lock adapter))
    (setf (scripted-adapter-script adapter)
          (append (scripted-adapter-script adapter) (copy-list script))))
  adapter)

;;; ---------------------------------------------------------------------------
;;; Continuable starts and stored sessions
;;; ---------------------------------------------------------------------------

(defun start-spec (parent &key (provider "spawn") (label "child task")
                                (prompt "child task") signal (child-id nil))
  "One continuable start spec, the original's `startSpec'."
  (append (list :provider provider
                :label label
                :request (list :prompt (vector (list :type :text :text prompt))
                               :parent parent)
                :signal (or signal (make-abort-signal)))
          (when child-id (list :child-id child-id))))

(defun start-continuable (ctx parent &rest options)
  "Start one continuable child, answering the manager's `(:CHILD-ID …)' plist."
  (subagent-runtime-start-continuable
   (subagents-of ctx)
   (apply #'start-spec parent options)))

(defun child-agent-of (ctx child-id)
  "The live Agent CTX's registry holds for CHILD-ID, or NIL."
  (agent-registry-get (context-get ctx +agents-service-name+) child-id))

(defun settled-p (ctx child-id)
  "Whether CHILD-ID's Activation is gone and its Agent unpublished."
  (null (child-agent-of ctx child-id)))

(defun load-stored-session (ctx id)
  "Read ID's stored header, inherited cut, and complete log.

Answers `(:META … :INHERITED-EVENT-COUNT … :EVENTS …)', the original's
`loadStoredSession'."
  (let* ((persistence (context-get ctx +session-persistence-service-name+))
         (handle (session-persistence-open persistence id :read)))
    (unwind-protect
         (let ((read (session-handle-read handle)))
           (list :meta (session-handle-header handle)
                 :inherited-event-count (session-handle-inherited-event-count handle)
                 :events (session-handle-read-result-events read)))
      (session-handle-close handle))))

(defun stored-events (ctx id)
  "ID's stored events, oldest first, as a list."
  (coerce (getf (load-stored-session ctx id) :events) 'list))

(defun policy-events (events)
  "The sandbox, approval, and permission events in EVENTS, in order."
  (remove-if-not (lambda (event)
                   (member (event-type event)
                           '(:sandbox/mode :approval/policy :permission/preset)))
                 events))

(defun %plist-tail (plist key)
  "The cons whose car is KEY in PLIST, or NIL.

MEMBER cannot answer this: it searches every element, so a value that happens to
equal a key would be found first.  Stepping by CDDR visits keys only."
  (loop for cell on plist by #'cddr
        when (eq key (car cell)) return cell))

(defun plist-matches-p (actual expected)
  "Whether ACTUAL holds every entry EXPECTED states, recursively.

The original's `toMatchObject': an entry matches when each of its own entries
matches, so an event carrying extra members still matches a partial expectation."
  (cond ((and (vectorp expected) (vectorp actual))
         (and (= (length actual) (length expected))
              (loop for index from 0 below (length expected)
                    always (plist-matches-p (aref actual index)
                                            (aref expected index)))))
        ((and (consp expected) (consp actual))
         (loop for (key value) on expected by #'cddr
               for tail = (%plist-tail actual key)
               always (and tail (plist-matches-p (second tail) value))))
        (t (equalp actual expected))))

(defun events-match-p (events expectations)
  "Whether EVENTS match EXPECTATIONS, a list of `(TYPE DATA)` pairs in order."
  (and (= (length events) (length expectations))
       (loop for event in events
             for (type . data) in expectations
             always (and (eq type (event-type event))
                         (plist-matches-p (event-data event) data)))))

(defun event-of (events type)
  "The first EVENT of TYPE in EVENTS, or NIL."
  (find type events :key #'event-type))

(defun event-data-of (events type)
  "The data of the first EVENT of TYPE in EVENTS, or NIL."
  (let ((event (event-of events type)))
    (and event (event-data event))))

(defun block-texts (content)
  "The text of every text block in the content vector CONTENT."
  (loop for block across content
        when (eq :text (content-block-type block))
          collect (content-block-text block)))

(defun texts-of (events)
  "The text of every caller-authored `user/message' event in EVENTS."
  (loop for event in events
        when (and (eq :user/message (event-type event))
                  (eq :user (getf (message-source (event-data event)) :kind)))
          append (block-texts (message-content (event-data event)))))

(defun has-user-text-p (events text)
  "Whether EVENTS carries a caller-authored user message whose text is TEXT."
  (and (member text (texts-of events) :test #'string=) t))

(defun assistant-texts-of (events)
  "The text of every assistant message in EVENTS."
  (loop for event in events
        when (eq :assistant/message (event-type event))
          append (block-texts (message-content (getf (event-data event) :message)))))

(defun has-assistant-text-p (events text)
  "Whether EVENTS carries an assistant message carrying TEXT."
  (and (member text (assistant-texts-of events) :test #'string=) t))

(defun queue-host-prompt (ctx parent child-id text &key (source (list :kind :user))
                                                          signal)
  "Queue one host-protocol prompt to CHILD-ID, answering its accepted id."
  (queue-host-subagent-prompt (subagents-of ctx) parent child-id
                              (vector (list :type :text :text text))
                              source
                              (or signal (make-abort-signal))))
