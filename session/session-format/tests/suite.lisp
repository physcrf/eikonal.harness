;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.session.session-format/tests)

(def-suite session-format-suite
  :description "Adjacent format planning, streaming migration, and physical dispatch.")

(in-suite session-format-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so an event list or an
artifact would never match a literal one; EQUALP would, but it is
case-insensitive on strings, which would let model-facing text of the wrong case
pass.  This compares vectors element-wise and conses pairwise, in order, and
falls back to EQUAL."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The original matches its failures by message, because the ones that are not a
typed error carry no class to match; the same report is what this port can match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none.

The original's `captureError' answers the thrown Error so a case can compare its
identity; a condition is what is caught here, and the identity comparison is the
same."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun condition-of (text)
  "One fresh condition reporting TEXT.

The original's cases throw a new `Error(text)' at each site; this is the same
value, and it has to be held in a variable when the case compares the cause it
arrives in against the one it threw."
  (make-condition 'simple-error :format-control "~a" :format-arguments (list text)))

;;; ---------------------------------------------------------------------------
;;; Headers
;;; ---------------------------------------------------------------------------

(defparameter +old-header+
  '(:version 0 :id "old" :created-at 1 :is-seeded nil :delegation-depth 0)
  "The historical header every catalog case restores from.

Its keys are stated in the original's own order, because a refusal message names
fields and a `snapshot' answer keeps the caller's order.")

(defparameter +current-header+
  '(:version 1 :id "session-1" :created-at 1 :is-seeded nil :delegation-depth 0)
  "The current header the chain cases stream without a migration.")

(defparameter +event+
  '(:type :turn/start :seq 0 :time 2 :data (:turn 1))
  "The one event every case pushes through a restore.

Its type is a keyword, because that is what an event type is in this port; see
EIKONAL.HARNESS.CORE.SESSION's TYPES.LISP.")

(defun with-version (header version)
  "HEADER with its version replaced, as the original's `{...header, version}'."
  (loop for (key value) on header by #'cddr
        append (list key (if (eq key :version) version value))))

(defun with-seeded (header)
  "HEADER with `isSeeded' stated true, as the original's `{...oldHeader, isSeeded: true}'."
  (loop for (key value) on header by #'cddr
        append (list key (if (eq key :is-seeded) t value))))

;;; ---------------------------------------------------------------------------
;;; Declarations the cases build
;;; ---------------------------------------------------------------------------

(defun stage-from-input (input)
  "The identity stage an edge's CREATE-STAGE builds from a stage-input plist.

The original's `identityMigrationStage(sourceInheritedEventCount)': a stage that
forwards what it is handed and answers the cut it was given."
  (identity-migration-stage (getf input :source-inherited-event-count)))

(defun identity-migration-stage (&optional inherited-event-count &rest overrides)
  "A stage that forwards every item and answers INHERITED-EVENT-COUNT, or zero.

A stated NIL is the absent cut — `number | undefined' upstream — so the key is
omitted rather than stated as NIL, which is what the original's spread does.

OVERRIDES are stated ahead of the built-in members, which is how the original's
`{...identityStage(n), finish: …}' spread reads: a later key replaces an earlier
one, and a Common Lisp keyword argument takes its value from the leftmost
occurrence, so the replacement has to come first."
  (apply #'make-session-format-migration-stage
         (append overrides
                 (when inherited-event-count
                   (list :header-inherited-event-count inherited-event-count))
                 (list :transform-event (lambda (event sink) (emit-event sink event))
                       :transform-run (lambda (run sink) (emit-run sink run))
                       :finish (lambda (sink)
                                 (declare (ignore sink))
                                 (or inherited-event-count 0))))))

(defun edge (&key (name "@test/v0-to-v1") (from-version 0) (to-version 1)
                  (migrate-header (lambda (header) (with-version header 1)))
                  (create-stage #'stage-from-input)
                  (validate-target-header (lambda (header)
                                            (declare (ignore header))
                                            nil)))
  "One adjacent v0->v1 declaration, as the original's `edge()'."
  (make-session-format-migration :name name
                                 :from-version from-version
                                 :to-version to-version
                                 :migrate-header migrate-header
                                 :create-stage create-stage
                                 :validate-target-header validate-target-header))

(defun codec (version &optional (inherited-event-count 0))
  "One test codec: it passes a row straight through and declares COUNT as the cut.

The original's `codec()' answers one object that is both the codec and the current
encoder, because a JavaScript object satisfies two interfaces at once; here the
encoder half is CURRENT-ENCODER."
  (make-session-format-codec
   :version version
   :decode-header #'identity
   :create-decoder (lambda (header-value recovery)
                     (declare (ignore recovery))
                     (make-session-format-artifact-decoder
                      :header header-value
                      :header-inherited-event-count inherited-event-count
                      :decode-row (lambda (row sink) (emit-event sink row))
                      :finish (lambda (sink)
                                (declare (ignore sink))
                                inherited-event-count)))))

(defun current-encoder ()
  "The encoder half of the original's `codec()': records pass through unchanged."
  (make-session-format-current-encoder
   :encode-header (lambda (header inherited-event-count)
                    (declare (ignore inherited-event-count))
                    header)
   :encode-event #'identity))

(defun chain (&optional (migration (edge)))
  "One v0->v1 chain over MIGRATION."
  (create-session-format-chain :current-version 1
                               :migrations (list migration)
                               :restore-current-header #'identity))

(defun restore-with-version (artifact version)
  "ARTIFACT with its header stamped VERSION, as the original's spread restorer."
  (list :header (with-version (getf artifact :header) version)
        :inherited-event-count (getf artifact :inherited-event-count)
        :events (getf artifact :events)))

(defun catalog (&optional (migration (edge)) (restore-version 1) (source-codec (codec 0))
                          (current-encoder (current-encoder))
                          (restore-current-header #'identity))
  "One v0->v1 catalog whose restorers stamp RESTORE-VERSION onto the header.

The original's `catalog()', with RESTORE-VERSION standing in for the version its
two restorers rewrite, which is how a case drives the current-version check."
  (create-session-format-catalog
   :current-version 1
   :codecs (list source-codec (codec 1))
   :current-encoder current-encoder
   :migrations (list migration)
   :restore-current (lambda (artifact) (restore-with-version artifact restore-version))
   :restore-transformed-current (lambda (artifact) (restore-with-version artifact restore-version))
   :restore-current-header restore-current-header))

(defun restore (catalog &optional (header +old-header+) (validation :current))
  "One restore of HEADER through CATALOG under VALIDATION."
  (session-format-catalog-create-restore catalog header
                                         (list :recovery :strict :validation validation)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'session-format-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness session format Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness session format test suite failed."))
    passed))
