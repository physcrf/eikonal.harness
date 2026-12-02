;;;; storage-contract.lisp --- the backend-shared storage validation and the errors
;;;;
;;;; Port of tests/storage-contract.spec.ts, eighteen cases.

(in-package #:eikonal.harness.native.session-persistence/tests)

(in-suite session-persistence-suite)

;;; ---------------------------------------------------------------------------
;;; assert-stored-id
;;; ---------------------------------------------------------------------------

(test assert-stored-id-accepts-a-bound-header-and-names-both-ids-on-a-mismatch
  (let ((m (meta "bound")))
    (is (not (signals-p (lambda () (assert-stored-id (getf m :id) m)))))
    (is (signalled-with "stored session identity mismatch: requested \"requested\", header contains \"bound\""
                        (lambda () (assert-stored-id "requested" m))))))

;;; ---------------------------------------------------------------------------
;;; assert-version
;;; ---------------------------------------------------------------------------

(test assert-version-accepts-the-current-format-version
  (is (not (signals-p (lambda () (assert-version (meta "current")))))))

(test assert-version-refuses-a-newer-version-with-the-upgrade-direction-and-the-artifact-location
  (let* ((newer (meta-with-version "newer" (+ +session-format-version+ 42)))
         (refusal (signalled-condition (lambda () (assert-version newer +location+)))))
    (is (typep refusal 'session-format-unsupported-error))
    (is (search "written by a newer harness — upgrade the harness to open it"
                (princ-to-string refusal)))
    (is (search "(raw log: /store/session.jsonl)" (princ-to-string refusal)))
    (is (eq +location+ (session-format-unsupported-error-location refusal)))))

(test assert-version-refuses-an-older-version-without-a-location-suffix-when-the-backend-has-no-artifact
  (let* ((older (meta-with-version "older" (1- +session-format-version+)))
         (refusal (signalled-condition (lambda () (assert-version older)))))
    (is (typep refusal 'session-format-unsupported-error))
    (is (equal (session-format-version-refusal "older" (1- +session-format-version+))
               (princ-to-string refusal)))
    (is (search "this build ships no upgrade path for it" (princ-to-string refusal)))
    (is (not (search "raw log" (princ-to-string refusal))))
    (is (null (session-format-unsupported-error-location refusal)))))

;;; ---------------------------------------------------------------------------
;;; session-format-version-refusal
;;; ---------------------------------------------------------------------------

(test session-format-version-refusal-states-the-direction-for-newer-and-older-stored-versions
  (is (equal (format nil "session \"s\" uses log format v~d, but this harness reads only v~d: the log was written by a newer harness — upgrade the harness to open it"
                     (1+ +session-format-version+) +session-format-version+)
             (session-format-version-refusal "s" (1+ +session-format-version+))))
  (is (equal (format nil "session \"s\" uses log format v~d, older than the supported v~d, and this build ships no upgrade path for it"
                     (1- +session-format-version+) +session-format-version+)
             (session-format-version-refusal "s" (1- +session-format-version+)))))

;;; ---------------------------------------------------------------------------
;;; validate-stored-events
;;; ---------------------------------------------------------------------------

(test validate-stored-events-adopts-the-events-in-place-and-answers-the-same-vector
  (let* ((m (meta "adopted"))
         (data (list :turn 1))
         (events (vector (turn-event :turn/start 0 data) (user-message 1))))
    (let ((validated (validate-stored-events m events)))
      (is (eq events validated))
      ;; The original's second assertion is that the adopted message is frozen.
      ;; CL cannot make a plist immutable, so what is pinned here is the other
      ;; half of "in place": adoption neither copies nor replaces the event, so
      ;; the payload the caller handed over is the payload the log holds.
      (is (eq data (getf (aref validated 0) :data))))))

(test validate-stored-events-adopts-a-merge-extended-turn-end-reason-outside-the-closed-built-in-set
  (let* ((m (meta "extended-reason"))
         (events (vector (turn-event :turn/start 0)
                         (turn-event :turn/end 1
                                     (list :turn 1
                                           :reason (list :kind :plugin/custom-outcome))))))
    (is (eq events (validate-stored-events m events)))))

(test validate-stored-events-refuses-an-unknown-event-type-before-adopting-anything
  (let* ((m (meta "unknown-type"))
         (events (vector (list :type :mystery/event :seq 0 :time 1 :data +empty-object+))))
    (is (typep (signalled-condition (lambda () (validate-stored-events m events)))
               'session-format-unsupported-error))
    (is (signalled-with "session \"unknown-type\" contains event type \"mystery/event\" (seq 0) unknown to this harness"
                        (lambda () (validate-stored-events m events))))
    ;; With an artifact, the refusal points at the raw log.
    (let ((refusal (signalled-condition (lambda () (validate-stored-events m events +location+)))))
      (is (search "(raw log: /store/session.jsonl)" (princ-to-string refusal)))
      (is (eq +location+ (session-format-unsupported-error-location refusal))))))

(test validate-stored-events-retains-an-unknown-event-type-its-writer-marked-ignorable
  (let* ((m (meta "ignorable-unknown"))
         (events (vector (list :type :foreign/telemetry :seq 0 :time 1
                               :data +empty-object+ :ignorable t))))
    (is (eq events (validate-stored-events m events)))
    (is (eq :foreign/telemetry (getf (aref events 0) :type)))
    (is (eq t (getf (aref events 0) :ignorable)))))

(test validate-stored-events-refuses-the-retired-request-header-fallback-reason-while-accepting-current-headers
  (let* ((m (meta "retired-reason"))
         (retired (vector (list :type :request/header :seq 0 :time 1
                                :data (list :header (list :config (list :provider "mock"
                                                                        :model "legacy"))
                                            :reason :fallback)))))
    (is (typep (signalled-condition (lambda () (validate-stored-events m retired)))
               'session-format-unsupported-error))
    (is (signalled-with "session \"retired-reason\" contains a request/header event (seq 0) with the unsupported legacy reason \"fallback\""
                        (lambda () (validate-stored-events m retired))))

    (let ((current (vector (list :type :request/header :seq 0 :time 1
                                 :data (list :header (list :config (list :provider "mock"
                                                                         :model "current"))
                                             :reason :initial)))))
      (is (eq current (validate-stored-events m current))))))

(test validate-stored-events-wraps-a-record-validation-failure-as-corruption-with-its-cause
  (let* ((m (meta "damaged"))
         ;; No identified message: adoption refuses the record.
         (events (vector (list :type :user/message :seq 0 :time 1
                               :data (list :role :user
                                           :content (vector)
                                           :source (list :kind :user))
                               :surface-op :append)))
         (failure (signalled-condition (lambda () (validate-stored-events m events)))))
    (is (typep failure 'session-persistence-corruption-error))
    (is (search "stored session \"damaged\" failed validation" (princ-to-string failure)))
    (is (search "lacks an identified message" (princ-to-string failure)))
    (is (typep (session-persistence-corruption-error-cause failure) 'error))))

(test validate-stored-events-passes-an-adoption-side-format-refusal-through-unwrapped
  ;; The adoption step may itself refuse a record as unsupported rather than
  ;; damaged; such a refusal must reach the caller as-is, never rebranded as
  ;; corruption.
  ;;
  ;; The original injects a getter on the event whose `data' read throws during
  ;; adoption.  A plist has no accessor that can signal, so the injection happens
  ;; one layer out: the global definition of the adoption step is replaced for the
  ;; duration of the call, which throws at the same point of the same traversal
  ;; and is restored on the way out whatever happens.
  (let* ((m (meta "adoption-refusal"))
         (passthrough (make-condition 'session-format-unsupported-error
                                      :message "refused during adoption"))
         (events (vector (list :type :user/message :seq 0 :time 1
                               :data (list :role :user)))))
    (let ((original (symbol-function 'eikonal.harness.native.session:adopt-session-event)))
      (unwind-protect
           (progn
             (setf (symbol-function 'eikonal.harness.native.session:adopt-session-event)
                   (lambda (event)
                     (declare (ignore event))
                     (error passthrough)))
             (is (eq passthrough
                     (signalled-condition (lambda () (validate-stored-events m events))))))
        (setf (symbol-function 'eikonal.harness.native.session:adopt-session-event) original)))))

;;; ---------------------------------------------------------------------------
;;; materialize-append-batch
;;; ---------------------------------------------------------------------------

(test materialize-append-batch-answers-a-detached-lossless-json-snapshot
  (let* ((original (vector (turn-event :turn/start 0)))
         (batch (materialize-append-batch original)))
    (is (not (eq batch original)))
    (is (same batch original))
    ;; The snapshot is detached: mutating the caller's batch afterwards cannot
    ;; change what a backend persists.
    (setf (getf (getf (aref original 0) :data) :turn) 99)
    (is (eql 1 (getf (getf (aref batch 0) :data) :turn)))))

(test materialize-append-batch-rejects-every-non-json-value
  ;; The original's list is BigInt, undefined, Infinity, a function, a symbol, a
  ;; Map, and a cycle.  Two of those have no counterpart — a big integer is exact
  ;; here and NIL is JSON null — so a ratio stands in for the first and the other
  ;; five map one for one.
  ;;
  ;; The cycle states its `:self' entry up front and then fills it in.  `setf getf'
  ;; on an ABSENT key prepends a new cons holding the old list, so the obvious
  ;; spelling would leave `:self' pointing at a copy of the value rather than at
  ;; the value — a diamond, not a cycle, and one this reader accepts.
  (let ((cyclic (list :type :text :text "x" :self nil)))
    (setf (getf cyclic :self) cyclic)
    (dolist (bad (list 1/2
                       sb-ext:single-float-positive-infinity
                       (lambda () 0)
                       'plain-symbol
                       (make-hash-table)
                       cyclic))
      (let ((events (vector (turn-event :turn/start 0 (list :turn 1 :extra bad)))))
        (is (signalled-with "losslessly JSON-serializable"
                            (lambda () (materialize-append-batch events))))
        (is (signals-p (lambda () (materialize-append-batch events))))))))

;;; ---------------------------------------------------------------------------
;;; assert-contiguous
;;; ---------------------------------------------------------------------------

(test assert-contiguous-accepts-a-batch-continuing-exactly-at-the-cursor
  (let ((events (vector (turn-event :turn/start 6 (list :turn 2))
                        (turn-event :turn/end 7 (list :turn 2
                                                      :reason (list :kind :completed))))))
    (is (not (signals-p (lambda () (assert-contiguous "ok" events 6)))))
    (is (not (signals-p (lambda () (assert-contiguous "ok" (vector) 6)))))))

(test assert-contiguous-names-the-expected-seq-for-a-stale-batch-and-for-a-mid-batch-gap
  (is (signalled-with "append seq mismatch for \"stale\": expected 6 at index 0, got 0"
                      (lambda () (assert-contiguous "stale" (vector (turn-event :turn/start 0)) 6))))
  (is (signalled-with "append seq mismatch for \"gapped\": expected 7 at index 1, got 8"
                      (lambda () (assert-contiguous "gapped"
                                                    (vector (turn-event :turn/start 6 (list :turn 2))
                                                            (turn-event :turn/end 8 (list :turn 2
                                                                                          :reason (list :kind :completed))))
                                                    6)))))

;;; ---------------------------------------------------------------------------
;;; The error vocabulary
;;; ---------------------------------------------------------------------------

(test error-vocabulary-carries-stable-names-messages-and-the-session-id
  ;; The original also checks each condition's `name' string.  A condition's class
  ;; is its name here, so the class is what the case would compare; what is pinned
  ;; below is the part a caller can act on — the message, the field, and the cause.
  (let ((id "errored"))
    (let ((not-found (make-condition 'session-persistence-not-found-error :session-id id)))
      (is (equal "session \"errored\" not found" (princ-to-string not-found)))
      (is (equal id (session-persistence-not-found-error-session-id not-found))))

    (let ((exists (make-condition 'session-already-exists-error :session-id id)))
      (is (equal "session \"errored\" already exists" (princ-to-string exists))))

    (let ((owned (make-condition 'session-already-owned-error :session-id id)))
      (is (equal "session \"errored\" is already owned by an active write handle"
                 (princ-to-string owned))))

    (let ((read-only (make-condition 'session-read-only-error
                                     :session-id id :operation "append")))
      (is (equal "session \"errored\": append is not available on a read handle"
                 (princ-to-string read-only))))

    (let ((lost (make-condition 'session-ownership-lost-error :session-id id)))
      (is (equal "session \"errored\": write ownership was lost; close this handle and reopen"
                 (princ-to-string lost))))

    (let ((closed (make-condition 'session-handle-closed-error
                                  :session-id id :operation "flush")))
      (is (equal "session \"errored\": flush on a closed handle"
                 (princ-to-string closed))))

    (let* ((cause (make-condition 'simple-error :format-control "detail"))
           (corruption (make-condition 'session-persistence-corruption-error
                                       :message "bad log" :cause cause)))
      (is (equal "bad log" (princ-to-string corruption)))
      (is (eq cause (session-persistence-corruption-error-cause corruption))))))

(test session-persistence-revision-keeps-the-backend-token-as-it-is
  ;; The original brands the token so a plain string cannot be used as one; the
  ;; brand is not ported, so what the case can pin is that the value is unchanged.
  (is (equal "rev:1" (session-persistence-revision "rev:1"))))
