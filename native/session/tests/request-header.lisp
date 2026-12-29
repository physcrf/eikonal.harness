;;;; request-header.lisp --- canonicalization, equality, and the two folds

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defparameter +config+ '(:provider "mock" :model "m"))

(defun tool-schema (name &optional (description "d"))
  "One tool schema named NAME, assembled the way a request assembles them."
  (list :name name :description description :parameters (list :type :object)))

(test canonical-header-normalizes-empty-optionals
  (is (equal (list :config +config+)
             (canonical-header (list :config +config+
                                     :adapter-defaults '()
                                     :tools (vector)))))
  (let ((full (canonical-header
               (list :config (list :provider "mock" :model "m" :max-tokens 256000)
                     :adapter-defaults (list :max-tokens t)
                     :tools (vector (tool-schema "a"))))))
    (is (equalp (list :config (list :provider "mock" :model "m" :max-tokens 256000)
                      :adapter-defaults (list :max-tokens t)
                      :tools (vector (tool-schema "a")))
                full))))

(test header-equals-compares-every-canonical-field
  (let ((base (canonical-header (list :config +config+ :tools (vector (tool-schema "a"))))))
    (multiple-value-bind (clone present) (eikonal.harness.util.values:snapshot-json-value base)
      (is (not (null present)))
      (is (header-equals base clone)))
    (is (not (header-equals base (list :config (list :provider "mock" :model "other")
                                       :tools (vector (tool-schema "a"))))))
    (is (not (header-equals base (list :config (list :provider "mock" :model "m"
                                                     :reasoning-effort "high")
                                       :tools (vector (tool-schema "a"))))))
    ;; The adapter-default marker is part of the header: the same config with a
    ;; materialized field marked is a different request.
    (is (not (header-equals (list :config (list :provider "mock" :model "m" :max-tokens 256000))
                            (list :config (list :provider "mock" :model "m" :max-tokens 256000)
                                  :adapter-defaults (list :max-tokens t)))))
    (is (not (header-equals base (list :config +config+ :tools (vector)))))
    (is (not (header-equals base (list :config +config+
                                       :tools (vector (tool-schema "a" "changed"))))))
    ;; Tool order is part of the request.
    (is (not (header-equals (list :config +config+
                                  :tools (vector (tool-schema "a") (tool-schema "b")))
                            (list :config +config+
                                  :tools (vector (tool-schema "b") (tool-schema "a"))))))))

(test header-equals-treats-absent-and-empty-tools-alike
  (is (header-equals (list :config +config+) (list :config +config+ :tools (vector))))
  (is (header-equals (list :config +config+ :tools (vector)) (list :config +config+)))
  (is (header-equals (list :config +config+) (list :config +config+))))

(test fold-request-header-answers-the-baseline-without-a-snapshot
  (let ((from (list :config +config+ :tools (vector (tool-schema "baseline"))))
        (unrelated (vector (decode-event
                            (list :type :turn/start :seq 0 :time 1
                                  :data (list :turn 1))))))
    (is (null (fold-request-header unrelated)))
    (is (eq from (fold-request-header unrelated from)))))

(test fold-request-header-takes-the-latest-snapshot
  (let ((session (session-create "fold")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :request/header
                    (list :header (list :config +config+ :tools (vector (tool-schema "first")))
                          :reason :initial))
    (append-user session "hi")
    (session-append session :request/header
                    (list :header (list :config (list :provider "mock" :model "other"))
                          :reason :change))
    (is (equal (list :config (list :provider "mock" :model "other"))
               (fold-request-header (session-events session 0 nil :decode t))))))

;;; ---------------------------------------------------------------------------
;;; Session.requestContext
;;; ---------------------------------------------------------------------------

(defparameter +capacity+ '(:provider "mock" :model "m" :context-window 128000))

(defun seeded-capacity-session (id &rest records)
  "A session whose seed is a turn holding RECORDS as request-context events."
  (let ((events (list (list :type :turn/start :seq 0 :time 1 :data (list :turn 1)))))
    (loop for record in records
          for index from 1
          do (setf events (append events
                                  (list (list :type :request/context
                                              :seq index :time 1 :data record)))))
    (session-create id :seed (coerce events 'vector))))

(test request-context-is-absent-before-any-record
  (is (null (session-request-context (session-create "no-capacity")))))

(test request-context-folds-a-seeded-log-on-first-read
  ;; The fold watermark starts at 0 with the seed already in the log, so the
  ;; first read must consume the whole seed rather than skip it.
  (let ((session (seeded-capacity-session
                  "seeded-capacity"
                  +capacity+
                  (list :provider "mock" :model "later" :context-window 256000))))
    (is (equal (list :provider "mock" :model "later" :context-window 256000)
               (session-request-context session)))))

(test request-context-advances-incrementally
  (let ((session (seeded-capacity-session "incremental-capacity" +capacity+)))
    (is (equal +capacity+ (session-request-context session)))
    (append-user session "unrelated")
    (is (equal +capacity+ (session-request-context session)))
    (session-append session :request/context
                    (list :provider "mock" :model "next" :context-window 64000))
    (is (equal (list :provider "mock" :model "next" :context-window 64000)
               (session-request-context session)))
    ;; A record that states no capacity is a complete replacement, not a merge.
    (session-append session :request/context (list :provider "mock" :model "unknown"))
    (is (equal (list :provider "mock" :model "unknown")
               (session-request-context session)))))

(test request-context-folds-a-batch-appended-between-two-reads
  (let ((session (seeded-capacity-session "batched-capacity" +capacity+)))
    (is (equal +capacity+ (session-request-context session)))
    (session-append session :request/context
                    (list :provider "mock" :model "m" :context-window 200000))
    (append-user session "unrelated")
    (session-append session :request/context
                    (list :provider "mock" :model "m" :context-window 300000))
    (is (eql 300000 (getf (session-request-context session) :context-window)))))

(test request-context-answers-a-detached-record
  ;; The original freezes the folded record so a reader cannot desync a later
  ;; comparison.  A Common Lisp value cannot be frozen — see EIKONAL.HARNESS.UTIL.VALUES — so
  ;; what this pins is the half the port does keep: the fold is a copy of the
  ;; event's payload, detached from the log.
  (let* ((session (seeded-capacity-session "detached-capacity" +capacity+))
         (held (session-request-context session)))
    (is (not (eq held (event-data (session-at session 1 :decode nil)))))
    (setf (getf held :context-window) 1)
    (is (eql 128000 (getf (event-data (session-at session 1 :decode nil)) :context-window)))))

;;; ---------------------------------------------------------------------------
;;; An empty object where a record is optional
;;; ---------------------------------------------------------------------------

(test treats-an-empty-object-as-no-record
  ;; `{}` is what a request builder assembles when it materialized nothing and
  ;; assembled nothing, and this port spells it `+EMPTY-OBJECT+` — an empty plist
  ;; is NIL, which is null.  Dropping it is what this function is for, so a
  ;; `getf' straight into it was reading a keyword as a property list.
  (is (equal (list :config +config+)
             (canonical-header (list :config +config+
                                     :adapter-defaults +empty-object+
                                     :tools +empty-object+))))
  (is (header-equals (list :config +config+ :adapter-defaults +empty-object+)
                     (list :config +config+)))
  ;; An empty record marks nothing, so it is not the same as a marked one.
  (is (not (header-equals (list :config +config+
                                :adapter-defaults (list :max-tokens t))
                          (list :config +config+ :adapter-defaults +empty-object+))))
  (is (equal (list :config +config+)
             (fold-request-header
              (vector (decode-event
                       (list :type :request/header :seq 0 :time 1
                             :data (list :header (list :config +config+
                                                       :adapter-defaults +empty-object+)
                                         :reason :initial))))))))
