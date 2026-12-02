;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.native.session-projection/tests)

(def-suite session-projection-suite
  :description "The projection unit table and its drive: eager apply, the two identity gates, snapshots, and checkpoints.")

(in-suite session-projection-suite)

;;; ---------------------------------------------------------------------------
;;; Comparison and failure helpers
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a state or view holding an
array would never match a literal one; EQUALP would, but it is case-insensitive on
strings, which would let a projection key of the wrong case pass.  This compares
vectors element-wise and conses pairwise, in order, and falls back to EQUAL."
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

The original matches its failures by message, because the ones that are not a typed
error carry no class to match; the same report is what this port can match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun field (object key)
  "The value KEY holds in the string-keyed OBJECT, or NIL when it states none."
  (json-object-field object key))

;;; ---------------------------------------------------------------------------
;;; Schemas
;;; ---------------------------------------------------------------------------
;;; The originals build these with zod.  Schemastery is this port's zod, and its
;;; schemas are callable, so `(FUNCALL SCHEMA VALUE)' is the original's
;;; `schema.parse(VALUE)' and signals the same way on a value it refuses.

(defun marks-view-schema ()
  "The client view of a marks projection: an object holding one string array."
  (schemastery:schema-object
   (list :marks (schemastery:schema-array (schemastery:schema-string)))))

(defun marks-state-schema ()
  "The marks projection's state: its view, or null."
  (schemastery:schema-union
   (list (marks-view-schema) (schemastery:schema-const nil))))

(defun stable-view-state-schema ()
  "The stable-view projection's state: a revision and the value it last carried."
  (schemastery:schema-object
   (list :revision (schemastery:schema-natural)
         :value (marks-view-schema))))

;;; ---------------------------------------------------------------------------
;;; Projection units
;;; ---------------------------------------------------------------------------

(defun marks-unit (&key (state-version 1))
  "Whole-value unit: the latest `test/mark' event wins; unrelated events return
the same reference."
  (make-projection-definition
   :key "test/marks"
   :state-schema (marks-state-schema)
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           nil)
   :apply (lambda (state event)
            (if (eq (event-type event) :test/mark) (event-data event) state))
   :wire-view-schema (marks-view-schema)
   :wire-view (lambda (state) (or state (list :marks (vector))))
   :state-version state-version))

(defun count-unit (&key (state-version 1))
  "Host-only counting unit over every event: its state changes on each apply."
  (make-projection-definition
   :key "test/count"
   :state-schema (schemastery:schema-natural)
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           0)
   :apply (lambda (state event)
            (declare (ignore event))
            (1+ state))
   :state-version state-version))

(defun stable-view-unit (view)
  "A client-visible unit whose raw view reference is the caller's to control.

Every event bumps the revision, but the value the view returns is carried over
from the previous state unless a `test/mark' event replaces it, which is what lets
a test drive state changes that a client cannot see."
  (make-projection-definition
   :key "test/stable-view"
   :state-schema (stable-view-state-schema)
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :revision 0 :value (list :marks (vector))))
   :apply (lambda (state event)
            (case (event-type event)
              (:turn/start
               (list :revision (1+ (getf state :revision)) :value (getf state :value)))
              (:test/mark
               (list :revision (1+ (getf state :revision)) :value (event-data event)))
              (t state)))
   :wire-view-schema (marks-view-schema)
   :wire-view view
   :state-version 1))

(defun cut-unit ()
  "Host-only unit whose initial state proves the exact inherited cut."
  (make-projection-definition
   :key "test/cut"
   :state-schema (schemastery:schema-natural)
   :init (lambda (header inherited)
           (declare (ignore header))
           inherited)
   :apply (lambda (state event)
            (declare (ignore event))
            state)
   :state-version 1))

(defun counting-view (&optional (answer (lambda (state) (getf state :value))))
  "Answer (VALUES VIEW CALLS), where VIEW delegates to ANSWER and CALLS is a cell
holding how many times VIEW ran.

The original counts with `vi.fn'; a cons cell is the same observation without a
mocking framework."
  (let ((calls (list 0)))
    (values (lambda (state)
              (incf (car calls))
              (funcall answer state))
            calls)))

;;; ---------------------------------------------------------------------------
;;; Mounting and driving
;;; ---------------------------------------------------------------------------
;;; The native registry is constructed against the surrounding tree, so the
;;; composition states the rule once.  Its only host dependency is the listener
;;; capability: everything else is the caller's per-registration context.

(define-hosted-service session-projection-registry (host config)
  :on (listener-capability host))

(defun registry-of (ctx)
  "The native projection registry, resolved under the OLD consumer-visible key.

The row below provides the native service under
EIKONAL.HARNESS.NATIVE.SESSION-PROJECTION:+SESSION-PROJECTIONS-SERVICE-NAME+, the
symbol every consumer resolves it by; the native class's own keyword is only how
the native context names it."
  (host-service
   ctx
   eikonal.harness.native.session-projection:+session-projections-service-name+))

(defun store-of (ctx)
  "The session store mounted on CTX."
  (host-service ctx +sessions-service-name+))

(defun mount ()
  "Mount a session store and the native projection registry on a fresh context.
Answers (VALUES CTX REGISTRY)."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (context-plugin
     ctx 'native-context-plugin
     (list :services (list :session-projection-registry)
           :provide
           (list (cons :session-projection-registry
                       eikonal.harness.native.session-projection:+session-projections-service-name+))))
    (let ((registry (registry-of ctx)))
      (unless registry (error "the projection registry did not mount"))
      (values ctx registry))))

(defun harness ()
  "Mount both plugins and create a session, as the original's harness does.
Answers (VALUES CTX REGISTRY SESSION)."
  (multiple-value-bind (ctx registry) (mount)
    (values ctx registry (create-session ctx))))

(defun create-session (ctx &optional id options)
  "Create a session through CTX's store, owned by CTX's fiber."
  (session-store-create (store-of ctx) ctx id options))

(defun in-plugin (ctx thunk)
  "Run THUNK inside a plugin under CTX, answering the plugin's fiber.

THUNK receives the plugin's own context, which is what owns the registrations it
makes; disposing the fiber is what the HMR-safety case observes."
  (context-plugin ctx (lambda (inner config)
                        (declare (ignore config))
                        (funcall thunk inner))))

(defun mark (session &rest marks)
  "Append one `test/mark' event to SESSION carrying MARKS."
  (session-append session :test/mark (list :marks (coerce marks 'vector))))

(defparameter +restore-header+
  (list :version +session-format-version+
        :id "projection-restore"
        :created-at 0
        :is-seeded nil)
  "The header a cold restore is given.

Every unit in this suite ignores it, so it exists to state that a restore receives
storage metadata rather than a live session.")

(defun closed-turn (turn)
  "One completed turn's two boundary events, as a seeded log holds them."
  (list :turn turn :reason (list :kind :completed)))

;;; ---------------------------------------------------------------------------
;;; The identity-sequence corpus
;;; ---------------------------------------------------------------------------

(defparameter +state-sequences+
  '((0 0 0 0) (0 0 0 1) (0 0 1 0) (0 0 1 1) (0 0 1 2)
    (0 1 0 0) (0 1 0 1) (0 1 0 2) (0 1 1 0) (0 1 1 1)
    (0 1 1 2) (0 1 2 0) (0 1 2 1) (0 1 2 2) (0 1 2 3))
  "Every four-state sequence the exhaustive identity case drives, as state indices.")

(defun identity-sequences (length)
  "Every identity sequence of LENGTH.

A value is a state index already used by the sequence or the next fresh one, which
is exactly what a chain of view references can look like: a fresh index is a view
this session has not served before, a repeat is one it has."
  (let ((sequences '()))
    (labels ((visit (sequence highest)
               (if (= (length sequence) length)
                   (push (reverse sequence) sequences)
                   (loop for value from 0 to (1+ highest)
                         do (visit (cons value sequence) (max highest value))))))
      (visit '(0) 0))
    (nreverse sequences)))

(defun same-identities (left right)
  "Whether LEFT and RIGHT hold the same references, in order."
  (and (= (length left) (length right))
       (every #'eq left right)))

(defun sequence-name (sequence prefix)
  "SEQUENCE rendered as `v1,v2,…', the original's diagnostic label."
  (format nil "~{~a~^,~}"
          (mapcar (lambda (value) (format nil "~a~d" prefix (1+ value))) sequence)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests session-projection-suite "Harness session projection Common Lisp port")
