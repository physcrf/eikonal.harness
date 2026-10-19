;;;; list-children.lisp --- durable child and descendant enumeration
;;;;
;;;; Port of `packages/subagent/subagent/tests/list-children.spec.ts'.
;;;; The parent-owned discovery catalog: one live-preferred corpus, each child's
;;;; identity served down the registry/durable-cache/observation ladder, and the
;;;; complete subtree walk.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The two peer services are stubs, not mounted packages
;;;;     `dsh-session-query' and `dsh-session-projection-cache' are not part of
;;;;     this port.  STUB-SESSION-QUERY implements the two generics
;;;;     LIST-CHILDREN.LISP declares over the persistence backend, and
;;;;     STUB-PROJECTION-CACHE implements the one generic the ladder reads; both
;;;;     are the shapes the original's `TestSessionQuery' engine and its storage
;;;;     cache fill.
;;;;   `vi.spyOn' scripts are stub hooks
;;;;     A Common Lisp collaborator cannot be spied on in place, so each scripted
;;;;     failure is a hook on the stub that stands in for the spied service:
;;;;     SCRIPT-QUERY-LIST-FAILURE / SCRIPT-QUERY-OBSERVE-FAILURE for a backend
;;;;     rejection, SCRIPT-QUERY-OBSERVE-HEADER for the re-published-lifecycle
;;;;     shape, and QUERY-OBSERVE-COUNT / QUERY-LIST-COUNT for the inspection
;;;;     cost assertions.  A hook that runs before the read (SCRIPT-QUERY-*-BEFORE)
;;;;     is how a case aborts from inside the operation a synchronous port cannot
;;;;     interleave with.
;;;;   A cold fold failure is a corrupt query error
;;;;     The original's query engine wraps a projection-fold failure as a
;;;;     corrupt-session error.  The stub reproduces that wrap: a foreign unit's
;;;;     throwing view becomes STUB-QUERY-CORRUPT-ERROR, whose
;;;;     SESSION-QUERY-ERROR-CODE is the corruption code the ladder maps to
;;;;     `:corrupt'.
;;;;   `hostileProjectionDefinition' is MAKE-PROJECTION-DEFINITION
;;;;     See REGISTER-HOSTILE-PROJECTION.
;;;;   A compiled-away foreign view is not evaluated
;;;;     The port's live rung reads only the requested keys
;;;;     (`session-projection-registry-snapshot … '("subagent")'), which is the
;;;;     property the original asserts by never touching the foreign view.
;;;;   A deep chain costs store insertions, not recursion
;;;;     `walks a deeply nested ordinary-session chain' builds 10,000 live
;;;;     sessions; both implementations walk iteratively, so the case keeps the
;;;;     same depth and records that what it costs here is the insertions.
;;;;   The live projection-failure case is recorded, not asserted
;;;;     `contains a live child projection failure as one corrupt diagnostic'
;;;;     replaces `ctx.sessionProjections.snapshot' with a throwing spy.  The port
;;;;     reaches the registry through a function and serves only the requested
;;;;     `subagent' key for a live child, so no unit's view can be made to fail
;;;;     there — the property the sibling case asserts on purpose.  The cold half
;;;;     of the same rule (a throwing fold becomes one corrupt child) is asserted.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun start-child (ctx parent label)
  "Start one continuable child through the real service path and answer its id."
  (getf (start-continuable ctx parent
                           :label label
                           :prompt (format nil "task: ~a" label))
        :child-id))

(defun author-child-here (ctx id parent-id &key label (origin :subagent) created-at
                                                (version +subagent-descriptor-version+)
                                                descriptor)
  "Author one persisted child under PARENT-ID, answering ID.

An absent ORIGIN is omitted rather than stated as NIL: the durable header's
`origin' member admits only `:subagent' when it is present at all."
  (author-child ctx id
                (append (when parent-id (list :parent-session parent-id))
                        (when origin (list :origin origin))
                        (when created-at (list :created-at created-at)))
                (child-rows (or descriptor
                                (descriptor-payload (or label "child") version)))))

(defun expected-child (id label &key (mode :continuable) (activity :inactive)
                                          (has-children nil))
  "One expected child row."
  (append (list :kind :child :id id :mode mode)
          (when label (list :label label))
          (list :activity activity :has-children has-children)))

(defun expected-diagnostic (id reason &key parent-id depth)
  "One expected diagnostic row."
  (append (list :kind :diagnostic :id id :reason reason)
          (when parent-id (list :parent-id parent-id))
          (when depth (list :depth depth))))

(defun rows-match-p (rows expectations)
  "Whether ROWS match EXPECTATIONS, a list of expected rows in order."
  (and (= (length rows) (length expectations))
       (loop for row in rows
             for expected in expectations
             always (child-row-matches-p row expected))))

(defun refusal-code-of (thunk)
  "The SUBAGENT-ERROR code THUNK signals, or NIL when it answers."
  (handler-case (progn (funcall thunk) nil)
    (subagent-error (condition) (subagent-error-code condition))
    (error () :not-a-subagent-error)))

;;; ---------------------------------------------------------------------------
;;; The listing
;;; ---------------------------------------------------------------------------

(test lists-live-children-without-persistence-or-the-continuation-runtime
  "A store and a registry are enough; nothing else is mounted."
  (let* ((ctx (listing-stack))
         (parent-id "live-only-parent")
         (child-id "live-only-child"))
    (is (null (context-get ctx 'jobs :strict nil)))
    (is (null (context-get ctx +agents-service-name+ :strict nil)))
    (is (null (context-get ctx +session-persistence-service-name+ :strict nil)))
    (session-store-create (context-get ctx +sessions-service-name+) ctx parent-id)
    (make-live-child ctx parent-id child-id :label "live-only child")
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child child-id "live-only child"
                                                  :activity :running)))))))

(test fails-loud-when-the-projection-registry-is-not-mounted-even-with-no-children
  "A missing fold capability is a deterministic configuration error."
  (let ((ctx (without-projections-stack)))
    (is (eq :subagent-control-projections-unavailable
            (refusal-code-of (lambda () (list-children-of ctx "no-projections-parent")))))
    (is (eq t (typep (handler-case (progn (list-children-of ctx "no-projections-parent") nil)
                       (subagent-error (condition) condition))
                     'projections-unavailable-error)))))

(test fails-loud-when-the-session-store-is-not-mounted
  (let ((ctx (listing-stack :store nil :session-query nil)))
    (is (eq :subagent-control-session-store-unavailable
            (refusal-code-of (lambda () (list-children-of ctx "no-store-parent")))))))

(test fails-loud-when-the-session-query-service-is-not-mounted
  (let ((ctx (listing-stack :session-query nil)))
    (is (eq :subagent-control-query-unavailable
            (refusal-code-of (lambda () (list-children-of ctx "no-query-parent")))))))

(test lists-a-persisted-continuable-child-as-inactive-with-its-durable-label
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (child-id (start-child ctx parent "summarize the doc")))
    (is (eq t (rows-match-p (list-children-of ctx (agent-id parent))
                            (list (expected-child child-id "summarize the doc")))))))

(test accepts-a-persisted-non-live-parent-target-after-restart
  "A parent that exists only in persistence still enumerates its children."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (cold-parent "00000000-0000-4000-8000-00000000cccc")
         (child-id "00000000-0000-4000-8000-00000000cdcd"))
    (author-child-here ctx child-id cold-parent :label "persisted parent case")
    (is (eq t (rows-match-p (list-children-of ctx cold-parent)
                            (list (expected-child child-id "persisted parent case")))))))

(test orders-children-by-created-at-then-id-without-listing-ordinary-forks
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent)))
    (flet ((live-child (id created-at label)
             (make-live-child ctx parent-id id :label label :created-at created-at)
             id))
      (live-child "00000000-0000-4000-8000-000000000009" 9 "late child")
      (live-child "00000000-0000-4000-8000-000000000002" 5 "tie b")
      (live-child "00000000-0000-4000-8000-000000000001" 5 "tie a"))
    ;; An ordinary session fork shares the parent but has no subagent origin.
    (session-store-fork (context-get ctx +sessions-service-name+) ctx
                        (agent-session parent) nil "plain-fork")
    (let ((rows (list-children-of ctx parent-id)))
      (is (equal '("00000000-0000-4000-8000-000000000001"
                   "00000000-0000-4000-8000-000000000002"
                   "00000000-0000-4000-8000-000000000009")
                 (mapcar #'row-id rows)))
      (is (eq t (every #'child-row-p rows))))))

(test omits-a-live-child-that-has-not-appended-its-descriptor-yet
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent)))
    (make-live-child ctx parent-id "creation-window-child" :no-descriptor t)
    (is (null (list-children-of ctx parent-id)))))

(test maps-a-non-error-cold-observation-failure-to-unavailable
  "A retryable backend failure degrades one child; the listing still succeeds."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000aa01"))
    (author-child-here ctx child-id parent-id :label "unreadable child")
    (script-query-observe-failure ctx child-id (make-condition 'simple-error
                                                              :format-control "backend unavailable"))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-diagnostic child-id :unavailable)))))))

(test releases-a-cold-observation-when-cancellation-lands-after-its-read
  "The post-observation checkpoint must not report a successful listing."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000aa02")
         (signal (make-abort-signal)))
    (author-child-here ctx child-id parent-id :label "cancelled child")
    (script-query-observe-before ctx (lambda () (abort-signal-abort signal)))
    (is (eq :cancelled (refusal-code-of (lambda () (list-children-of ctx parent-id signal)))))))

(test lists-a-one-shot-child-with-its-durable-creation-label
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000ab02"))
    (author-child-here ctx child-id parent-id
                       :descriptor (list :version +subagent-descriptor-version+
                                         :mode :one-shot :provider "spawn"
                                         :label "labeled one-shot"))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child child-id "labeled one-shot"
                                                  :mode :one-shot)))))))

(test reports-a-live-child-as-running-while-keeping-settled-siblings-complete
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (settled (start-child ctx parent "settled child"))
         (live-id "live-child"))
    (make-live-child ctx parent-id live-id :label "live child")
    (let ((rows (list-children-of ctx parent-id)))
      (is (eq t (child-row-matches-p (row-of rows settled)
                                     (expected-child settled "settled child"))))
      (is (eq t (child-row-matches-p (row-of rows live-id)
                                     (expected-child live-id "live child"
                                                     :activity :running)))))))

(test lists-one-shot-and-continuable-children-under-the-same-parent
  "Both modes coexist; the service path supplies the continuable one."
  (let* ((stack (continuable-stack :script (list (text-response "again"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (one-shot-id "00000000-0000-4000-8000-00000000abcd")
         (continuable-id (start-child ctx parent "continuable child")))
    ;; The one-shot child is authored where the original runs a real one-shot
    ;; provider; the port's fixture providers serve no one-shot run.
    (author-child-here ctx one-shot-id parent-id
                       :descriptor (list :version +subagent-descriptor-version+
                                         :mode :one-shot :provider "spawn")
                       :created-at 1)
    (let ((rows (list-children-of ctx parent-id)))
      (is (= 2 (length rows)))
      (is (eq t (child-row-matches-p (row-of rows one-shot-id)
                                     (expected-child one-shot-id nil :mode :one-shot))))
      (is (eq t (child-row-matches-p (row-of rows continuable-id)
                                     (expected-child continuable-id "continuable child")))))))

(test lists-the-last-descriptor-when-a-log-carries-more-than-one
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (healthy (start-child ctx parent "healthy sibling"))
         (doubled "00000000-0000-4000-8000-00000000d00d")
         (rows (child-rows (descriptor-payload "twice"))))
    ;; A repeated descriptor is not a per-child corruption: the fold is last-wins.
    (author-child ctx doubled
                  (list :parent-session parent-id :origin :subagent)
                  (append (subseq rows 0 3)
                          (list (list :type :subagent/descriptor
                                      :data (descriptor-payload "twice again")))
                          (subseq rows 3)))
    (let ((listing (list-children-of ctx parent-id)))
      (is (eq t (child-row-matches-p (row-of listing doubled)
                                     (expected-child doubled "twice again"))))
      (is (eq t (child-row-matches-p (row-of listing healthy)
                                     (expected-child healthy "healthy sibling")))))))

(test serves-the-serializable-null-sentinel-when-a-later-descriptor-invalidates-the-identity
  "A malformed follow-up resets a live child's identity to the sentinel, then omits it."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (live-id "invalidated-live-child")
         (live (make-live-child ctx parent-id live-id :label "was valid")))
    (let ((snapshot (session-projection-registry-snapshot
                     (context-get ctx +session-projections-service-name+) live
                     '("subagent"))))
      (is (eq t (plist-matches-p
                 (json-object-field (getf snapshot :values) "subagent")
                 (list :mode :continuable :label "was valid" :seq 1)))))
    (session-append live :subagent/descriptor
                    (list :version +subagent-descriptor-version+
                          :mode :continuable :provider 7))
    (let* ((snapshot (session-projection-registry-snapshot
                      (context-get ctx +session-projections-service-name+) live
                      '("subagent")))
           (values (getf snapshot :values)))
      (is (multiple-value-bind (value present)
              (json-object-field values "subagent")
            (declare (ignore value))
            present))
      (is (eq 'cl:null (json-object-field values "subagent"))))
    ;; The listing reads the same null as no value: running, so omitted.
    (is (null (list-children-of ctx parent-id)))))

(test diagnoses-a-settled-child-whose-later-descriptor-invalidated-the-identity-as-corrupt
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (invalidated "00000000-0000-4000-8000-00000000ad01")
         (rows (child-rows (descriptor-payload "was valid"))))
    (author-child ctx invalidated
                  (list :parent-session parent-id :origin :subagent)
                  (append (subseq rows 0 3)
                          (list (list :type :subagent/descriptor
                                      :data (list :version +subagent-descriptor-version+
                                                  :mode :continuable :provider 7)))
                          (subseq rows 3)))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-diagnostic invalidated :corrupt)))))))

(test serves-a-cached-own-suffix-identity-directly-without-inspection
  (let* ((stack (continuable-stack :script nil :projection-cache t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000ae01"))
    (author-child-here ctx child-id parent-id :label "disk label")
    (setf (stub-cache-answer (context-get ctx +session-projection-cache-service-name+))
          (list :as-of-seq 2
                :values (list "subagent" (list :mode :continuable
                                               :label "cached own" :seq 2))))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child child-id "cached own")))))
    (is (= 0 (query-observe-count ctx child-id)))))

(test refuses-a-cached-ancestor-identity-from-the-fork-seed-and-lets-preparation-rule
  (let* ((stack (continuable-stack :script nil :projection-cache t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (fork-child "00000000-0000-4000-8000-00000000ae02")
         (seed (child-rows (descriptor-payload "ancestor label")))
         (own (list (list :type :turn/start :data (list :turn 2))
                    (list :type :subagent/descriptor :data (descriptor-payload "own label"))
                    (list :type :turn/end :data (list :turn 2
                                                      :reason (list :kind :completed))))))
    (author-child ctx fork-child
                  (list :parent-session parent-id :origin :subagent)
                  (append seed own)
                  (length seed))
    ;; A creation-window checkpoint carried the ANCESTOR identity: its seq fails
    ;; the own-suffix gate, so preparation rules.
    (setf (stub-cache-answer (context-get ctx +session-projection-cache-service-name+))
          (list :as-of-seq 2
                :values (list "subagent" (list :mode :continuable
                                               :label "ancestor label" :seq 2))))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child fork-child "own label")))))
    (is (= 1 (query-observe-count ctx fork-child)))))

(test diagnoses-an-inspection-returning-another-lifecycle-as-corrupt
  "Six header members each witness a different lifecycle."
  (dolist (case (list (cons "id" (lambda (header) (list* :id "another-lifecycle"
                                                          (remove-from-plist header :id))))
                      (cons "createdAt" (lambda (header) (list* :created-at
                                                                (1+ (session-header-created-at header))
                                                                (remove-from-plist header :created-at))))
                      (cons "cwd" (lambda (header) (append (remove-from-plist header :cwd)
                                                           (list :cwd "/elsewhere"))))
                      (cons "parentSession" (lambda (header) (append (remove-from-plist header :parent-session)
                                                                     (list :parent-session "another-parent"))))
                      (cons "isSeeded" (lambda (header) (append (remove-from-plist header :is-seeded)
                                                                (list :is-seeded (not (session-header-is-seeded-p header))))))
                      (cons "delegationDepth" (lambda (header) (append (remove-from-plist header :delegation-depth)
                                                                       (list :delegation-depth
                                                                             (1+ (or (session-header-delegation-depth header) 0))))))))
    (destructuring-bind (field . mutator) case
      (declare (ignore field))
      (let* ((stack (continuable-stack :script (list (text-response "done"))))
             (ctx (stack-ctx stack))
             (parent (stack-parent stack))
             (parent-id (agent-id parent))
             (healthy (start-child ctx parent "healthy sibling"))
             (reborn "00000000-0000-4000-8000-00000000ae03"))
        (author-child-here ctx reborn parent-id :label "reborn child")
        (script-query-observe-header ctx reborn mutator)
        (let ((listing (list-children-of ctx parent-id)))
          (is (eq t (diagnostic-row-p (row-of listing reborn))))
          (is (equal :corrupt (getf (row-of listing reborn) :reason)))
          (is (eq t (child-row-matches-p (row-of listing healthy)
                                         (expected-child healthy "healthy sibling")))))))))

(test lets-preparation-rule-when-the-cache-serves-the-null-sentinel
  (let* ((stack (continuable-stack :script nil :projection-cache t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (healthy "00000000-0000-4000-8000-00000000ad02"))
    (author-child-here ctx healthy parent-id :label "actually valid")
    (setf (stub-cache-answer (context-get ctx +session-projection-cache-service-name+))
          (list :as-of-seq 0 :values (list "subagent" 'cl:null)))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child healthy "actually valid")))))
    (is (= 1 (query-observe-count ctx healthy)))))

(test maps-a-child-rejected-by-persistence-validation-to-corrupt
  "A message without an id is refused before any projection fold can run."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (invalid "00000000-0000-4000-8000-0000000000ee"))
    (author-child ctx invalid
                  (list :parent-session parent-id :origin :subagent)
                  (list (list :type :turn/start :data (list :turn 1))
                        (list :type :user/message
                              :data (list :role :user :content (vector (list :type :text
                                                                              :text "work"))
                                          :source (list :kind :user))
                              :surface-op :append)
                        (list :type :subagent/descriptor
                              :data (descriptor-payload "broken message"))))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-diagnostic invalid :corrupt)))))))

(test diagnoses-a-malformed-descriptor-payload-as-corrupt
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (malformed "00000000-0000-4000-8000-0000000000ff"))
    (author-child-here ctx malformed parent-id
                       :descriptor (list :version +subagent-descriptor-version+
                                         :mode :continuable :provider 7))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-diagnostic malformed :corrupt)))))))

(test diagnoses-an-unknown-descriptor-version-as-corrupt
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (future "00000000-0000-4000-8000-0000000000aa"))
    (author-child-here ctx future parent-id
                       :label "from the future"
                       :version (1+ +subagent-descriptor-version+))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-diagnostic future :corrupt)))))))

(test rejects-a-fork-whose-only-descriptor-belongs-to-its-inherited-seed
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (fork-child "00000000-0000-4000-8000-0000000000f0")
         (seed (child-rows (descriptor-payload "ancestor label"))))
    (author-child ctx fork-child
                  (list :parent-session parent-id :origin :subagent)
                  seed (length seed))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-diagnostic fork-child :corrupt)))))))

(test does-not-filter-by-provider-availability
  "A child whose provider is not mounted still lists."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (foreign "00000000-0000-4000-8000-0000000000bb"))
    (author-child-here ctx foreign parent-id
                       :descriptor (list :version +subagent-descriptor-version+
                                         :mode :continuable :provider "not-mounted"
                                         :label "orphan provider"))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child foreign "orphan provider")))))))

(test contains-a-foreign-unit-failure-during-a-cold-fold-to-that-child-as-corrupt
  "The subagent unit folds this child cleanly; the foreign view's damage is contained."
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (healthy (start-child ctx parent "healthy sibling"))
         (poisoned "00000000-0000-4000-8000-00000000d00e"))
    (register-hostile-projection ctx)
    (script-query-snapshot-keys ctx '("subagent" "subagentListHostileProbe"))
    (author-child-here ctx poisoned parent-id :label "poison me")
    (let ((listing (list-children-of ctx parent-id)))
      (is (eq t (diagnostic-row-p (row-of listing poisoned))))
      (is (equal :corrupt (getf (row-of listing poisoned) :reason)))
      (is (eq t (child-row-matches-p (row-of listing healthy)
                                     (expected-child healthy "healthy sibling")))))))

(test does-not-evaluate-an-unrelated-wire-view-when-exposing-a-live-child-identity
  "Only the requested keys' views are produced for a live child."
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent)))
    (register-hostile-projection ctx)
    (make-live-child ctx parent-id "live-poisoned-child" :label "poison me")
    (make-live-child ctx parent-id "live-healthy-child" :label "live healthy")
    (let ((listing (list-children-of ctx parent-id)))
      (is (eq t (child-row-matches-p (row-of listing "live-poisoned-child")
                                     (expected-child "live-poisoned-child" "poison me"
                                                     :activity :running))))
      (is (eq t (child-row-matches-p (row-of listing "live-healthy-child")
                                     (expected-child "live-healthy-child" "live healthy"
                                                     :activity :running)))))))

(test fails-the-whole-enumeration-when-the-persisted-listing-itself-fails
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (start-child ctx parent "never listed")
    (script-query-list-failure ctx (make-condition 'simple-error
                                                   :format-control "backend listing failed"))
    (is (not (null (search "backend listing failed"
                           (princ-to-string
                            (handler-case (progn (list-children-of ctx (agent-id parent)) nil)
                              (error (condition) condition)))))))))

(test maps-a-failed-cold-inspection-to-one-unavailable-diagnostic-and-retries-it-next-listing
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (healthy (start-child ctx parent "healthy sibling"))
         (flaky "00000000-0000-4000-8000-00000000f1a7"))
    (author-child-here ctx flaky parent-id :label "flaky storage")
    (script-query-observe-failure ctx flaky (make-condition 'simple-error
                                                            :format-control "backend read failed"))
    (let ((degraded (list-children-of ctx parent-id)))
      (is (eq t (diagnostic-row-p (row-of degraded flaky))))
      (is (equal :unavailable (getf (row-of degraded flaky) :reason)))
      (is (eq t (child-row-matches-p (row-of degraded healthy)
                                     (expected-child healthy "healthy sibling")))))
    ;; Nothing is memoized: with the backend healthy again the child folds.
    (unscript-query-observe-failure ctx flaky)
    (is (eq t (child-row-matches-p (row-of (list-children-of ctx parent-id) flaky)
                                   (expected-child flaky "flaky storage"))))))

(test lists-compacted-and-uncompacted-children-identically
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (plain "00000000-0000-4000-8000-00000000c0de")
         (compacted "00000000-0000-4000-8000-00000000c1de"))
    (author-child-here ctx plain parent-id :label "twin child" :created-at 1)
    ;; The compacted twin: a checkpoint replaces the surface while the append-only
    ;; log keeps the model-hidden descriptor event.
    (author-child ctx compacted
                  (list :parent-session parent-id :origin :subagent :created-at 2)
                  (append (child-rows (descriptor-payload "twin child"))
                          (list (list :type :user/message
                                      :data (create-user-message
                                             (vector (list :type :text
                                                           :text "summary of everything"))
                                             (list :kind :compact-checkpoint))
                                      :surface-op :append))))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child plain "twin child")
                                  (expected-child compacted "twin child")))))))

(test reports-an-origin-classified-grandchild-without-inspecting-it
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id (start-child ctx parent "direct child"))
         (grandchild "00000000-0000-4000-8000-0000000000cc"))
    (author-child-here ctx grandchild child-id :label "grandchild")
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child child-id "direct child"
                                                  :has-children t)))))
    ;; The grandchild contributes only its header to the hasChildren hint.
    (is (zerop (query-observe-count ctx grandchild)))))

(test inspects-each-cold-child-exactly-once-and-a-live-child-never
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (cold-started (start-child ctx parent "cold started child"))
         (cold-authored "00000000-0000-4000-8000-00000000ab01")
         (live-id "live-mixed-child"))
    (author-child-here ctx cold-authored parent-id :label "cold authored child")
    (make-live-child ctx parent-id live-id :label "live mixed child")
    (let ((rows (list-children-of ctx parent-id)))
      (is (= 3 (length rows)))
      (is (= 1 (query-observe-count ctx cold-started)))
      (is (= 1 (query-observe-count ctx cold-authored)))
      (is (= 0 (query-observe-count ctx live-id))))))

(test falls-back-to-inspection-when-the-cache-serves-no-identity-for-the-child
  (let* ((stack (continuable-stack :script nil :projection-cache t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (foreign "00000000-0000-4000-8000-00000000ac01"))
    (author-child-here ctx foreign parent-id :label "uncached child")
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child foreign "uncached child")))))
    (is (= 1 (query-observe-count ctx foreign)))
    ;; A stored row whose cut predates the descriptor still lets preparation rule.
    (setf (stub-cache-answer (context-get ctx +session-projection-cache-service-name+))
          (list :as-of-seq 0 :values +empty-object+))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child foreign "uncached child")))))
    (is (= 2 (query-observe-count ctx foreign)))))

(test takes-the-preparation-rung-directly-when-no-projection-cache-is-mounted
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (foreign "00000000-0000-4000-8000-00000000ac02"))
    (is (null (context-get ctx +session-projection-cache-service-name+ :strict nil)))
    (author-child-here ctx foreign parent-id :label "uncacheable child")
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child foreign "uncacheable child")))))
    (is (= 1 (query-observe-count ctx foreign)))))

(test silently-falls-through-to-preparation-when-the-cache-read-throws
  (let* ((stack (continuable-stack :script nil :projection-cache t))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (recovered "00000000-0000-4000-8000-00000000ac03"))
    (author-child-here ctx recovered parent-id :label "recovered child")
    (setf (stub-cache-answer (context-get ctx +session-projection-cache-service-name+))
          (lambda (header offset keys)
            (declare (ignore header offset keys))
            (error "poisoned cache row")))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child recovered "recovered child")))))
    (is (= 1 (query-observe-count ctx recovered)))))

(test does-not-count-an-ordinary-grandchild-without-subagent-origin
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id (start-child ctx parent "direct child")))
    (author-child ctx "00000000-0000-4000-8000-0000000000f1"
                  (list :parent-session child-id)
                  (list (list :type :turn/start :data (list :turn 1))
                        (list :type :turn/end :data (list :turn 1
                                                          :reason (list :kind :completed)))))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child child-id "direct child")))))))

(test counts-an-origin-classified-diagnostic-grandchild
  (let* ((stack (continuable-stack :script (list (text-response "done"))))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id (start-child ctx parent "direct child"))
         (diagnostic-id "00000000-0000-4000-8000-0000000000f2"))
    (author-child-here ctx diagnostic-id child-id
                       :descriptor (list :version +subagent-descriptor-version+
                                         :mode :continuable :provider 7))
    (is (eq t (rows-match-p (list-children-of ctx child-id)
                            (list (expected-diagnostic diagnostic-id :corrupt)))))
    (is (eq t (rows-match-p (list-children-of ctx parent-id)
                            (list (expected-child child-id "direct child"
                                                  :has-children t)))))))

(test a-pre-aborted-signal-stops-before-any-persistence-read
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (signal (make-abort-signal)))
    (abort-signal-abort signal)
    (script-query-list-failure ctx (make-condition 'simple-error
                                                   :format-control "must not be called"))
    (is (eq :cancelled (refusal-code-of
                        (lambda () (list-children-of ctx (agent-id parent) signal)))))
    (is (= 0 (query-list-count ctx)))))

(test forwards-cancellation-to-the-persisted-listing-and-reports-the-stable-subagent-error
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (signal (make-abort-signal)))
    (script-query-list-before ctx (lambda () (abort-signal-abort signal)))
    (script-query-list-failure ctx (make-condition 'simple-error
                                                   :format-control "backend listing aborted"))
    (is (eq :cancelled (refusal-code-of
                        (lambda () (list-children-of ctx (agent-id parent) signal)))))))

(test forwards-cancellation-to-a-cold-inspection-and-reports-the-stable-subagent-error
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000ce11")
         (signal (make-abort-signal)))
    (author-child-here ctx child-id parent-id :label "cancelled cold read")
    (script-query-observe-before ctx (lambda () (abort-signal-abort signal)))
    (script-query-observe-failure ctx child-id (make-condition 'simple-error
                                                               :format-control "backend read aborted"))
    (is (eq :cancelled (refusal-code-of (lambda () (list-children-of ctx parent-id signal)))))))

(test a-cold-inspection-failure-during-an-abort-cannot-become-an-unavailable-diagnostic
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000ce13")
         (signal (make-abort-signal)))
    (author-child-here ctx child-id parent-id :label "aborted behind a failure")
    (script-query-observe-before ctx (lambda () (abort-signal-abort signal)))
    (script-query-observe-failure ctx child-id (make-condition 'simple-error
                                                               :format-control "backend read failed"))
    (is (eq :cancelled (refusal-code-of (lambda () (list-children-of ctx parent-id signal)))))))

(test returns-an-empty-listing-for-a-parent-with-no-children
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (session-store-flush (context-get ctx +sessions-service-name+) (agent-session parent))
    (is (null (list-children-of ctx (agent-id parent))))))

(test the-listing-refusal-is-typed-with-its-stable-code
  (let* ((ctx (without-projections-stack))
         (condition (handler-case (progn (list-children-of ctx "typed-no-projections-parent") nil)
                      (error (caught) caught))))
    (is (typep condition 'subagent-error))
    (is (eq :subagent-control-projections-unavailable
            (subagent-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The complete tree
;;; ---------------------------------------------------------------------------

(test flattens-the-complete-tree-in-stable-pre-order-with-verified-parent-and-depth
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-a "00000000-0000-4000-8000-00000000aaa1")
         (grandchild "00000000-0000-4000-8000-00000000aaa2")
         (child-b "00000000-0000-4000-8000-00000000aaa3"))
    (author-child-here ctx child-a parent-id :label "branch a" :created-at 1)
    (author-child-here ctx grandchild child-a :label "under a" :created-at 2)
    (author-child-here ctx child-b parent-id :label "branch b" :created-at 3)
    (is (eq t (rows-match-p
               (list-descendants-of ctx parent-id)
               (list (append (expected-child child-a "branch a" :has-children t)
                             (list :parent-id parent-id :depth 1))
                     (append (expected-child grandchild "under a")
                             (list :parent-id child-a :depth 2))
                     (append (expected-child child-b "branch b")
                             (list :parent-id parent-id :depth 1))))))))

(test returns-an-empty-result-when-the-root-has-no-descendants
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack)))
    (session-store-flush (context-get ctx +sessions-service-name+) (agent-session parent))
    (is (null (list-descendants-of ctx (agent-id parent))))))

(test omits-a-live-creation-window-candidate-while-continuing-through-its-subtree
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (bare-id "live-creation-window")
         (below "00000000-0000-4000-8000-00000000aaaf"))
    (make-live-child ctx parent-id bare-id :created-at 1 :no-descriptor t)
    (author-child-here ctx below bare-id :label "below the creation window" :created-at 2)
    (is (eq t (rows-match-p
               (list-descendants-of ctx parent-id)
               (list (append (expected-child below "below the creation window")
                             (list :parent-id bare-id :depth 2))))))))

(test contains-a-corrupt-parent-cycle-without-revisiting-the-requested-root
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (root-id "cycle-root")
         (node-id "cycle-node"))
    (author-child-here ctx root-id node-id :label "ordinary cycle root"
                       :origin nil :created-at 2)
    (author-child-here ctx node-id root-id :label "cycle child" :created-at 1)
    (is (eq t (rows-match-p
               (list-descendants-of ctx root-id)
               (list (append (expected-child node-id "cycle child")
                             (list :parent-id root-id :depth 1))))))))

(test walks-a-deeply-nested-ordinary-session-chain-without-consuming-the-call-stack
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (depth 10000)
         (parent-id (agent-id parent)))
    (loop for level from 1 below depth
          do (setf parent-id
                   (session-id (make-live-session
                                ctx (format nil "deep-ordinary-~d" level)
                                (list :created-at level :parent-session parent-id)))))
    (let ((leaf-id "deep-subagent-leaf"))
      (make-live-child ctx parent-id leaf-id :label "deep leaf"
                                            :created-at depth)
      (is (eq t (rows-match-p
                 (list-descendants-of ctx (agent-id parent))
                 (list (append (expected-child leaf-id "deep leaf" :activity :running)
                               (list :parent-id parent-id :depth depth)))))))))

(test discovers-continuable-descendants-below-ordinary-and-one-shot-intermediates
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (fork-id "plain-fork")
         (under-fork "00000000-0000-4000-8000-00000000bbb1")
         (under-ordinary "00000000-0000-4000-8000-00000000bbb2"))
    ;; An ordinary fork has no descriptor: omitted itself, subtree still walked.
    (session-store-fork (context-get ctx +sessions-service-name+) ctx
                        (agent-session parent) nil fork-id)
    (author-child-here ctx under-fork fork-id :label "under the fork" :created-at 2)
    ;; A one-shot intermediate: its own origin is subagent, so it is listed.
    (let ((one-shot-id "00000000-0000-4000-8000-00000000bbb0"))
      (author-child-here ctx one-shot-id parent-id
                         :descriptor (list :version +subagent-descriptor-version+
                                           :mode :one-shot :provider "spawn"
                                           :label "one-shot intermediate")
                         :created-at 3)
      (author-child-here ctx under-ordinary one-shot-id
                         :label "under the one-shot" :created-at 4)
      (let* ((entries (list-descendants-of ctx parent-id))
             (ids (mapcar #'row-id entries)))
        (is (not (member fork-id ids :test #'equal)))
        (is (eq t (child-row-matches-p
                   (row-of entries under-fork)
                   (append (expected-child under-fork "under the fork")
                           (list :parent-id fork-id :depth 2)))))
        (is (eq t (plist-matches-p
                   (row-of entries one-shot-id)
                   (list :kind :child :id one-shot-id :mode :one-shot
                         :parent-id parent-id :depth 1))))
        (is (eq t (child-row-matches-p
                   (row-of entries under-ordinary)
                   (append (expected-child under-ordinary "under the one-shot")
                           (list :parent-id one-shot-id :depth 2)))))
        ;; Pre-order: every child appears after its own parent entry.
        (is (< (position one-shot-id ids :test #'equal)
               (position under-ordinary ids :test #'equal)))))))

(test diagnoses-a-settled-descriptor-less-node-while-walking-its-subtree
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (bare "00000000-0000-4000-8000-00000000eee1")
         (below "00000000-0000-4000-8000-00000000eee2"))
    (author-child ctx bare
                  (list :parent-session parent-id :origin :subagent :created-at 1)
                  (list (list :type :turn/start :data (list :turn 1))
                        (list :type :turn/end :data (list :turn 1
                                                          :reason (list :kind :completed)))))
    (author-child-here ctx below bare :label "below the bare node" :created-at 2)
    (is (eq t (rows-match-p
               (list-descendants-of ctx parent-id)
               (list (append (expected-diagnostic bare :corrupt)
                             (list :parent-id parent-id :depth 1))
                     (append (expected-child below "below the bare node")
                             (list :parent-id bare :depth 2))))))))

(test keeps-traversing-below-a-corrupt-intermediate-and-positions-its-diagnostic
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (corrupt "00000000-0000-4000-8000-00000000ccc1")
         (below "00000000-0000-4000-8000-00000000ccc2"))
    (author-child-here ctx corrupt parent-id :label "unsupported descriptor"
                       :version 999 :created-at 1)
    (author-child-here ctx below corrupt :label "below the corrupt node" :created-at 2)
    (is (eq t (rows-match-p
               (list-descendants-of ctx parent-id)
               (list (append (expected-diagnostic corrupt :corrupt)
                             (list :parent-id parent-id :depth 1))
                     (append (expected-child below "below the corrupt node")
                             (list :parent-id corrupt :depth 2))))))))

(test verifies-a-cold-candidate-still-belongs-to-its-enumerated-lifecycle
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (parent-id (agent-id parent))
         (child-id "00000000-0000-4000-8000-00000000ddd1"))
    (author-child-here ctx child-id parent-id :label "lineage checked" :created-at 1)
    (script-query-observe-header
     ctx child-id
     (lambda (header)
       (append (remove-from-plist header :parent-session)
               (list :parent-session "someone-else"))))
    (is (eq t (rows-match-p
               (list-descendants-of ctx parent-id)
               (list (append (expected-diagnostic child-id :corrupt)
                             (list :parent-id parent-id :depth 1))))))))

(test a-pre-aborted-signal-stops-the-descendant-scan-before-persistence-reads
  (let* ((stack (continuable-stack :script nil))
         (ctx (stack-ctx stack))
         (parent (stack-parent stack))
         (signal (make-abort-signal)))
    (abort-signal-abort signal)
    (is (eq :cancelled (refusal-code-of
                        (lambda () (list-descendants-of ctx (agent-id parent) signal)))))
    (is (= 0 (query-list-count ctx)))))

(test the-descendant-listing-fails-loud-when-the-projection-registry-is-not-mounted
  (let ((ctx (without-projections-stack)))
    (is (eq :subagent-control-projections-unavailable
            (refusal-code-of (lambda () (list-descendants-of ctx "no-projections-root")))))))

(test the-cache-seam-reads-the-ported-service-under-its-own-name
  ;; The durable projection cache IS carried, so a locally spelled service name
  ;; made the optional lookup answer NIL forever: every cold candidate paid for an
  ;; authoritative Session observation instead of the cached row.
  (is (eq eikonal.harness.subagent.subagent:+session-projection-cache-service-name+
          eikonal.harness.session.session-projection-cache:+session-projection-cache-service-name+))
  (is (not (null (find-method #'eikonal.harness.subagent.subagent::session-projection-cache-cached-snapshot
                              nil
                              (list (find-class 'eikonal.harness.session.session-projection-cache:session-projection-cache)
                                    (find-class 't) (find-class 't) (find-class 't)))))))
