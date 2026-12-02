;;;; types.lisp --- log positions, the storage header, and the event envelope

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun plist-keys-of (plist)
  "The keys PLIST states, in order."
  (loop for (key) on plist by #'cddr collect key))

(defun header-for (id &rest overrides)
  "A minimal valid header for ID with OVERRIDES applied.

The seeded flag is a stated JSON boolean, so it is NIL rather than absent — NIL
is JSON false here, and a header that omits the field is one the field's own
validation refuses."
  (let ((header (list :version +session-format-version+ :id id :created-at 1
                      :is-seeded nil)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf header key) value))
    header))

;;; ---------------------------------------------------------------------------
;;; Log positions
;;; ---------------------------------------------------------------------------

(test admits-non-negative-safe-integers-into-two-roles
  (is (eql 3 (session-seq 3)))
  (is (eql 4 (session-log-offset 4)))
  (is (eql 0 (session-seq 0))))

(test rejects-invalid-session-sequence-positions
  (dolist (value (list -1 1.5 (+ +max-safe+ 1)))
    (is (signalled-with "SessionSeq must be a non-negative safe integer"
                        (lambda () (session-seq value))))
    (is (signalled-with "SessionLogOffset must be a non-negative safe integer"
                        (lambda () (session-log-offset value))))))

(test keeps-event-identities-separate-from-log-offsets
  (let* ((session (session-create "typed-positions"))
         (event (session-append session :turn/start (list :turn 1))))
    (is (eql 0 (event-seq event)))
    (is (eql 0 (session-first-live-seq session)))
    (is (eql 1 (session-next-seq session)))))

;;; ---------------------------------------------------------------------------
;;; Fork lineage
;;; ---------------------------------------------------------------------------

(defun seeded-child (id source &key (inherited (session-next-seq source)))
  "A child of SOURCE seeded with its whole log, cut at INHERITED."
  (session-create id
                  :seed (session-events source 0 nil :decode nil)
                  :header (header-for id :is-seeded t)
                  :inherited-event-count inherited))

(test keeps-fork-lineage-outside-the-logical-header-fields
  (let ((source (session-create "source")))
    (append-closed-turn source 1)
    (let ((child (seeded-child "child" source)))
      (is (eq t (session-header-is-seeded-p (session-header child))))
      (is (not (member :seed-length (plist-keys-of (session-header child)))))
      (is (eql 2 (session-inherited-event-count child)))
      (is (equal '(:session/end-seed) (map 'list #'event-type (session-own-events child))))
      (is (null (session-is-own-seq child 1)))
      (is (session-is-own-seq child 2))
      (is (null (session-is-own-seq child 3)))))
  (let ((fresh (session-create "fresh")))
    (is (null (session-header-is-seeded-p (session-header fresh))))
    (is (eql 0 (session-inherited-event-count fresh)))))

(test appends-child-owned-setup-after-the-inherited-marker
  (let* ((parent (session-create "suffix-parent"))
         (child (progn (append-closed-turn parent 1) (seeded-child "suffix-child" parent))))
    (session-append child :request/context (list :provider "provider" :model "model"))
    (is (equal '(:session/end-seed :request/context)
               (map 'list #'event-type (session-own-events child))))
    (is (null (session-is-own-seq child 1)))
    (is (session-is-own-seq child 2))
    (is (session-is-own-seq child 3))))

(test requires-a-separately-supplied-inherited-cut
  (is (signalled-with "seeded session requires an inherited event count"
                      (lambda () (session-create "missing-cut"
                                                 :seed (vector)
                                                 :header (header-for "missing-cut"
                                                                     :is-seeded t))))))

(test requires-an-explicit-constructor-seed-for-seeded-lineage
  (is (signalled-with "seeded session requires an explicit constructor seed"
                      (lambda () (session-create "missing-seed"
                                                 :header (header-for "missing-seed"
                                                                     :is-seeded t)
                                                 :inherited-event-count 0)))))

(test requires-the-exact-cut-to-agree-with-lineage-and-log-length
  (is (signalled-with "unseeded session inherited event count must be 0"
                      (lambda () (session-create "unseeded-nonzero-cut"
                                                 :seed (vector)
                                                 :header (header-for "unseeded-nonzero-cut")
                                                 :inherited-event-count 1))))
  (is (signalled-with "inherited event count exceeds its event log"
                      (lambda () (session-create "seeded-oversized-cut"
                                                 :seed (vector)
                                                 :header (header-for "seeded-oversized-cut"
                                                                     :is-seeded t)
                                                 :inherited-event-count 1))))
  (is (signalled-with "constructor seed must equal its inherited prefix"
                      (lambda () (session-create "seeded-short-cut"
                                                 :seed (vector (list :type :turn/start :seq 0
                                                                     :time 1 :data (list :turn 1))
                                                               (list :type :turn/end :seq 1
                                                                     :time 2
                                                                     :data (list :turn 1
                                                                                 :reason (list :kind :completed))))
                                                 :header (header-for "seeded-short-cut"
                                                                     :is-seeded t)
                                                 :inherited-event-count 1)))))

(test revalidates-a-supplied-inherited-event-count
  (dolist (value (list -1 1.5 (+ +max-safe+ 1)))
    (is (signalled-with "SessionLogOffset must be a non-negative safe integer"
                        (lambda () (session-create "bad-inherited-count"
                                                   :seed (vector)
                                                   :header (header-for "bad-inherited-count"
                                                                       :is-seeded t)
                                                   :inherited-event-count value))))))

;;; ---------------------------------------------------------------------------
;;; The storage header
;;; ---------------------------------------------------------------------------

(test detaches-and-validates-an-explicitly-supplied-header
  (let* ((input (list :version +session-format-version+ :id "header-owned"
                      :created-at 123 :cwd "/accepted" :parent-session "parent"
                      :is-seeded t))
         (session (session-create "header-owned" :seed (vector) :header input
                                  :inherited-event-count 0)))
    (setf (getf input :cwd) "/caller-mutated")
    (is (equal (list :version +session-format-version+ :id "header-owned"
                     :created-at 123 :cwd "/accepted" :parent-session "parent"
                     :is-seeded t)
               (session-header session)))
    (is (not (eq (session-header session) input)))
    (is (equal "header-owned" (session-id session)))
    (is (equal "/accepted" (session-header-cwd (session-header session))))))

(test rejects-an-exotic-or-mismatched-supplied-header
  (is (signalled-with "not losslessly JSON-serializable"
                      (lambda () (session-create "header-invalid"
                                                 :header (list :version 3 :id "header-invalid"
                                                               :created-at 1 :is-seeded nil
                                                               :extension (lambda () 0))))))
  (is (signalled-with "does not match session id"
                      (lambda () (session-create "header-invalid"
                                                 :header (header-for "other"))))))

(test rejects-invalid-scalar-fields-in-a-header
  (is (signalled-with "not a plain JSON record" (lambda () (session-create "h" :header 1))))
  (is (signalled-with "not a plain JSON record" (lambda () (session-create "h" :header (vector)))))
  (is (signalled-with "header version"
                      (lambda () (session-create "h" :header (header-for "h" :version 5)))))
  (is (signalled-with "createdAt must be a non-negative safe integer"
                      (lambda () (session-create "h" :header (header-for "h" :created-at "123")))))
  (is (signalled-with "createdAt must be a non-negative safe integer"
                      (lambda () (session-create "h" :header (header-for "h" :created-at -1)))))
  (is (signalled-with "header cwd must be a string"
                      (lambda () (session-create "h" :header (header-for "h" :cwd 1)))))
  (is (signalled-with "header cwd must be an absolute path"
                      (lambda () (session-create "h" :header (header-for "h" :cwd "relative")))))
  (is (signalled-with "parentSession must be a string"
                      (lambda () (session-create "h" :header (header-for "h" :parent-session 1)))))
  (is (signalled-with "isSeeded must be a boolean"
                      (lambda () (session-create "h" :header (header-for "h" :is-seeded :yes)))))
  (is (signalled-with "invalid field \"seed-length\""
                      (lambda () (session-create "h" :header (header-for "h" :seed-length 1)))))
  (is (signalled-with "origin must be"
                      (lambda () (session-create "h" :header (header-for "h" :origin :fork)))))
  (is (signalled-with "delegationDepth must be a non-negative safe integer"
                      (lambda () (session-create "h" :header (header-for "h"
                                                                         :delegation-depth "1")))))
  (is (signalled-with "agentPreset must be a string"
                      (lambda () (session-create "h" :header (header-for "h" :agent-preset 1))))))

(test retains-opaque-logical-header-metadata
  (let ((session (session-create "header-extension"
                                 :header (header-for "header-extension"
                                                     :extension (list :value "kept")))))
    (is (equal (list :value "kept") (getf (session-header session) :extension)))))

(test restores-without-copying-a-restored-header
  (let ((header (header-for "restored")))
    (is (signalled-with "not a plain JSON record"
                        (lambda () (session-from-restore "restored" (vector) 1 0 :detached))))
    (let ((session (session-from-restore "restored" (vector) header 0 :detached)))
      (is (eq header (session-header session))))))

;;; ---------------------------------------------------------------------------
;;; The fixed envelope
;;; ---------------------------------------------------------------------------

(defparameter +base-envelope+ '(:type :turn/start :seq 0 :time 1 :data (:turn 1)))

(defun seed-with-envelope (plist)
  "Create a session seeded with one event built from PLIST."
  (session-create "bad-envelope" :seed (vector plist)))

(test rejects-seed-records-with-invalid-fixed-envelope-fields
  ;; A stated `ignorable' other than T is refused; `ignorable: false' upstream is
  ;; refused too, and here it is one and the same as an absent marker, because a
  ;; Common Lisp plist cannot tell a stated NIL from a missing key.
  (dolist (event (list (append +base-envelope+ (list :extra t))
                       (list :type 1 :seq 0 :time 1 :data (list :turn 1))
                       (list :type :turn/start :seq "0" :time 1 :data (list :turn 1))
                       (list :type :turn/start :seq 1.5 :time 1 :data (list :turn 1))
                       (list :type :turn/start :seq -1 :time 1 :data (list :turn 1))
                       (list :type :turn/start :seq 0 :time "1" :data (list :turn 1))
                       (list :type :turn/start :seq 0 :time 1.5 :data (list :turn 1))
                       (list :type :turn/start :seq 0 :time 1)
                       (append +base-envelope+ (list :ignorable :yes))))
    (is (signalled-with "invalid event envelope" (lambda () (seed-with-envelope event))))))

(test accepts-the-one-ignorable-marker-value
  (let ((session (seed-with-envelope (append +base-envelope+ (list :ignorable t)))))
    (is (eq t (event-ignorable (session-at session 0 :decode nil))))))

(test accepts-a-null-payload-distinctly-from-a-missing-one
  ;; `data: null' is a valid JSON payload and an absent `data' key is not.
  (let ((session (seed-with-envelope (list :type :turn/start :seq 0 :time 1 :data nil))))
    (is (eql 0 (event-seq (session-at session 0 :decode nil))))))

(test rejects-a-non-contiguous-seed
  (is (signalled-with "contiguous from 0"
                      (lambda () (session-create "seed-gap"
                                                 :seed (vector (list :type :turn/start :seq 0
                                                                     :time 1 :data (list :turn 1))
                                                               (list :type :turn/end :seq 5
                                                                     :time 2
                                                                     :data (list :turn 1
                                                                                 :reason (list :kind :completed)))))))))

(test rejects-a-seed-that-is-not-losslessly-json-serializable
  (is (signalled-with "not losslessly JSON-serializable"
                      (lambda () (session-create "seed-bad"
                                                 :seed (vector (list :type :user/message :seq 0
                                                                     :time 1
                                                                     :data (list :content (vector)
                                                                                 :bad (lambda () 0)))))))))

(test rejects-a-seed-missing-its-mandatory-surface-marker
  ;; A message-producing event with no marker would load and then vanish from
  ;; the derivation, silently losing history on a resume.
  (is (signalled-with "requires a surfaceOp marker"
                      (lambda () (session-create "seed-no-marker"
                                                 :seed (vector (list :type :turn/start :seq 0
                                                                     :time 1 :data (list :turn 1))
                                                               (list :type :user/message :seq 1
                                                                     :time 2 :data (user-text "hi"))
                                                               (list :type :turn/end :seq 2 :time 3
                                                                     :data (list :turn 1
                                                                                 :reason (list :kind :completed)))))))))

(test accepts-a-well-formed-contiguous-seed
  (let* ((seed (vector (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
                       (list :type :user/message :seq 1 :time 2 :data (user-text "hi")
                             :surface-op :append)
                       (list :type :turn/end :seq 2 :time 3
                             :data (list :turn 1 :reason (list :kind :completed)))))
         (session (session-create "seed-ok" :seed seed)))
    (is (equalp seed (subseq (session-events session 0 nil :decode nil) 0 3)))
    (is (eql 3 (session-first-live-seq session)))))

(test snapshots-the-seed-so-a-later-write-cannot-reach-the-log
  (let* ((message (user-text "original"))
         (seed (vector (list :type :user/message :seq 0 :time 1 :data message
                             :surface-op :append)))
         (session (session-create "seed-snapshot" :seed seed)))
    ;; Mutate the caller's objects after construction: a shared reference would
    ;; rewrite the forked log.
    (setf (getf (aref (getf message :content) 0) :text) "HACKED")
    (setf (getf message :injected) 1)
    (let ((logged (event-data (session-at session 0 :decode nil))))
      (is (equal "original" (getf (aref (getf logged :content) 0) :text)))
      (is (not (member :injected (plist-keys-of logged)))))))

(test marks-an-explicitly-empty-seed-without-marking-a-fresh-session
  (is (equalp (vector) (session-events (session-create "fresh-empty") 0 nil :decode nil)))
  (let ((resumed (session-create "resumed-empty" :seed (vector))))
    (is (eql 0 (session-first-live-seq resumed)))
    (is (eql 0 (event-seq (session-at resumed 0 :decode nil))))
    (is (eq :session/end-seed (event-type (session-at resumed 0 :decode nil))))
    (is (eql +empty-object+ (event-data (session-at resumed 0 :decode nil))))
    ;; Reopening a log that already ends in the marker does not re-mark it.
    (let ((reopened (session-create "reopened-empty" :seed (session-events resumed 0 nil :decode nil))))
      (is (eql 1 (session-first-live-seq reopened)))
      (is (equalp (session-events resumed 0 nil :decode nil) (session-events reopened 0 nil :decode nil))))))

;;; ---------------------------------------------------------------------------
;;; The seeded flag is a stated JSON boolean
;;; ---------------------------------------------------------------------------

(test admits-a-stored-false-and-answers-a-lisp-boolean
  ;; A header written by the original holds `"isSeeded": false`, and this port's
  ;; JSON reader spells that NIL — JSON null being the symbol NULL, which the
  ;; field does not admit.  So the value a durable log carries has to load, and
  ;; the `-P' reader has to answer a Lisp boolean for it.
  (let ((unseeded (session-create "js-false" :seed (vector)
                                  :header (header-for "js-false")
                                  :inherited-event-count 0)))
    (is (null (getf (session-header unseeded) :is-seeded)))
    (is (null (session-header-is-seeded-p (session-header unseeded)))))
  (let ((seeded (session-create "js-true" :seed (vector)
                                :header (header-for "js-true" :is-seeded t)
                                :inherited-event-count 0)))
    (is (eq t (session-header-is-seeded-p (session-header seeded))))))

(test refuses-a-seeded-flag-that-is-not-a-stated-boolean
  ;; The three states must not collapse: absence is not false, and null is
  ;; neither.  The original's `typeof record.isSeeded !== "boolean"' refuses both,
  ;; and a header without the field is not a header it accepts.  JSON null is the
  ;; symbol NULL here, because NIL is false and a legal value for the field.
  (is (signalled-with "isSeeded must be a boolean"
                      (lambda () (session-create
                                  "js-null" :seed (vector)
                                  :header (let ((header (header-for "js-null")))
                                            (setf (getf header :is-seeded) 'null)
                                            header)
                                  :inherited-event-count 0))))
  (is (signalled-with "isSeeded must be a boolean"
                      (lambda () (session-create
                                  "js-absent" :seed (vector)
                                  :header (list :version +session-format-version+
                                                :id "js-absent" :created-at 1)
                                  :inherited-event-count 0))))
  (is (signalled-with "isSeeded must be a boolean"
                      (lambda () (session-from-restore
                                  "js-absent-restore" (vector)
                                  (list :version +session-format-version+
                                        :id "js-absent-restore" :created-at 1)
                                  0 :detached)))))

;;; ---------------------------------------------------------------------------
;;; A stated null in an optional header field
;;; ---------------------------------------------------------------------------

(test refuses-a-stated-null-in-an-optional-header-field
  ;; `record.cwd !== undefined' is the original's guard, so a field that is stated
  ;; and holds null is a value the header cannot carry — it is not an absent
  ;; field, and reading these by value would accept all five.
  (dolist (case (list (list :cwd "cwd must be a string")
                      (list :parent-session "parentSession must be a string")
                      (list :origin "origin must be")
                      (list :delegation-depth
                            "delegationDepth must be a non-negative safe integer")
                      (list :agent-preset "agentPreset must be a string")))
    (destructuring-bind (key fragment) case
      (let ((header (header-for "null-optionals")))
        (setf (getf header key) 'null)
        (is (signalled-with fragment
                            (lambda () (session-create "null-optionals" :header header))))))))

(test refuses-a-stated-null-ignorable-marker
  ;; An event states `ignorable' or it does not; a stated null is not a claim a
  ;; reader may skip the event, and the original refuses it.  The seed boundary is
  ;; the only public route for one, because SESSION-APPEND builds the envelope
  ;; itself and never writes the marker.
  (is (signalled-with
       "invalid event envelope"
       (lambda () (session-create "null-ignorable"
                                  :seed (vector (list :type :turn/start :seq 0 :time 1
                                                      :data (list :turn 1)
                                                      :ignorable 'null))))))
  ;; A stated T is still the accepted marker.
  (let ((marked (session-create "true-ignorable"
                                :seed (vector (list :type :turn/start :seq 0 :time 1
                                                    :data (list :turn 1)
                                                    :ignorable t)))))
    (is (eq t (event-ignorable (session-at marked 0 :decode nil))))
    (is (eq :session/end-seed (event-type (session-at marked 1 :decode nil))))))

;;; ---------------------------------------------------------------------------
;;; The action-space selection event
;;; ---------------------------------------------------------------------------

(test declares-the-action-space-selection-event-and-leaves-unknown-types-unknown
  ;; The vocabulary grows by exactly one entry; the refusal of a type this build
  ;; never declared must not widen with it.
  (is (eq t (known-session-event-type-p :action-space/selected)))
  (is (null (known-session-event-type-p :mystery/event))))

(test appends-the-action-space-selection-log-only-and-a-last-wins-reader-sees-the-latest
  (let* ((session (session-create "action-space"))
         (first (session-append session :action-space/selected
                                (list :action-space "editor-act" :source :open)))
         (second (session-append session :action-space/selected
                                 (list :action-space "runtime-read" :source :reopen)))
         (selected (remove-if-not (lambda (event)
                                    (eq :action-space/selected (event-type event)))
                                  (session-events session 0 nil :decode nil))))
    ;; The event is log-only: it enters the log without a surface node and
    ;; without deriving a message, so it cannot disturb what the model sees.
    (is (eq :action-space/selected (event-type first)))
    (is (equal (list :action-space "editor-act" :source :open) (event-data first)))
    (is (equalp (vector) (surface-manager-nodes (session-surface session))))
    (is (equalp (vector) (session-derive-messages session)))
    ;; A reader takes the LAST selection: reopening re-selects, it does not
    ;; accumulate.  Both appends are retained in the log.
    (is (= 2 (length selected)))
    (is (eq second (aref selected 1)))
    (is (equal "runtime-read" (getf (event-data (aref selected 1)) :action-space)))
    (is (eq :reopen (getf (event-data (aref selected 1)) :source)))))
