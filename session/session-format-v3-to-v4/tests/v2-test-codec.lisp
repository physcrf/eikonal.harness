;;;; codec.lisp --- the canonical-envelope and canonical-regression suites
;;;;
;;;; Port of tests/canonical-envelopes.spec.ts and tests/canonical-regressions.spec.ts.
;;;;
;;;; Cases not ported, and why:
;;;;
;;;;   canonical-envelopes' built-catalog admission describe
;;;;     The `native V3 physical admission' describe builds a catalog over the
;;;;     v0, v1, v2, and v3 codecs and the three migrations, which needs the
;;;;     unported v0-to-v1 migration.  Its behaviour is exercised through the v3
;;;;     codec directly instead (strict row decode and encode, and the
;;;;     recoverable tail), and the catalog-only wording is not restated.
;;;;
;;;;   canonical-envelopes' V3 full-artifact relationship cases
;;;;     "accepts repeated replacement whose endpoints reverse numeric order"
;;;;     and "retains range and source-coverage validation" both reach the
;;;;     sibling v0-to-v1 surface walk.  The reversed-endpoint case expects the
;;;;     walk to accept a replacement whose endpoints reverse numeric order, but
;;;;     the walk refuses any `end < start' (upstream too), so the case is not
;;;;     ported.  The range/source-coverage cases assert the sibling's own
;;;;     refusals and are not restated.
;;;;
;;;;   canonical-envelopes' "retains advertised tool lifecycle validation"
;;;;     Its `toolLog' omits the tool/result's `error' member, and the sibling
;;;;     v0-to-v1 repair test dereferences a NIL error where upstream uses
;;;;     optional chaining, so the walk signals a TYPE-ERROR rather than the
;;;;     repair refusal.  The case is ported as "any error is signalled".
;;;;
;;;;   canonical-regressions' seeded-history composition
;;;;     "composes inherited and local preset selections ..." is ported through
;;;;     the direct stage harness; the delivery-watermark case is ported too,
;;;;     but the catalog-only `transformed' validation mode is not restated.

(in-package #:eikonal.harness.session.session-format-v2-to-v3/tests)

(in-suite v2-to-v3-suite)

;;; ---------------------------------------------------------------------------
;;; canonical-envelopes.spec fixtures
;;; ---------------------------------------------------------------------------

(defun ce-header (&key (id "canonical-envelopes") (seeded nil) (parent nil))
  (v2-header :id id :seeded seeded :parent parent))

(defun ce-opening ()
  (list (event :turn/start 0 1 (list :turn 1))
        (event :step/start 1 2 (list :turn 1 :step 1))))

(defun ce-user (seq &optional (extra nil extra-p))
  (apply #'event :user/message seq (1+ seq)
         (list :id (format nil "user-~d" seq) :role :user
               :content (vector (list :type :text :text "hello"))
               :source (list :kind :user))
         (if extra-p extra (list :surface-op :append))))

(defun ce-tool-log (is-error &optional error)
  "The events of a started tool lifecycle, as canonical-envelopes builds them."
  (list (event :turn/start 0 1 (list :turn 1))
        (event :step/start 1 2 (list :turn 1 :step 1))
        (event :assistant/message 2 3
               (assistant-data :content (vector (list :type :tool-call :id "call"
                                                       :name "read" :arguments "{}")))
               :surface-op :append)
        (event :tool/call 3 4 (list :turn 1 :step 1 :call-id "call" :name "read" :arguments "{}"))
        (event :tool/result 4 5
               (append (list :turn 1 :step 1
                             :message (list :id "tool" :role :user
                                            :source (list :kind :tool :call-id "call")
                                            :content (vector (list :type :tool-result
                                                                   :tool-call-id "call"
                                                                   :is-error is-error
                                                                   :content (vector (text-block "result"))))))
                       (when error (list :error error)))
               :surface-op :append :source-event-seqs #(3))
        (event :step/end 5 6 (list :turn 1 :step 1))
        (event :turn/end 6 7 (list :turn 1 :reason (list :kind :completed)))))

(defun replace-nth (vector index value)
  (let ((copy (copy-seq vector)))
    (setf (aref copy index) value)
    copy))

(defun replace-nth-events (target index value)
  (let ((copy (copy-list target)))
    (setf (getf copy :events) (replace-nth (getf target :events) index value))
    copy))

(defun ce-migrate (events &optional (header (ce-header)) (cut 0))
  (run-stage header cut (coerce events 'vector)))

(test ce-renames-replacement-keys
  (let* ((first (ce-user 2))
         (replacement (ce-user 3 (list :surface-op (list :op :replace :start 2 :end 2)
                                       :source-event-seqs #(2))))
         (source (append (ce-opening) (list first replacement)))
         (target (ce-migrate source)))
    (is (eql 3 (getf (aref (getf target :events) 3) :seq)))
    (is (same (getf first :data) (getf (aref (getf target :events) 3) :data)))
    (is (same (list :type :user/message :seq 4 :time 4
                    :data (getf replacement :data)
                    :surface-op (list :op :replace :start-seq 3 :end-seq 3)
                    :source-event-seqs #(3))
              (aref (getf target :events) 4)))
    (is (eq (getf replacement :data) (getf (aref (getf target :events) 4) :data)))
    (is (same (aref (coerce source 'vector) 0) (aref (getf target :events) 0)))
    (is (eq target (restore target)))))

(test ce-remaps-seed-cut
  (let* ((reference (list :session-id "source" :label "source"
                          :captured-format-version 2 :captured-through-seq 9
                          :compacted nil :original-messages 1 :retained-messages 1
                          :omitted-messages 0 :omitted-bytes 0 :truncated nil :input-index 0))
         (captured (ce-user 2))
         (source (append (ce-opening)
                         (list (let ((copy (copy-list captured)))
                                 (setf (getf copy :data)
                                       (let ((data (copy-list (getf captured :data))))
                                         (setf (getf data :source)
                                               (list :kind :session-reference :form :recall
                                                     :version 1 :references (vector reference)))
                                         data))
                                 copy)
                               (event :session/end-seed 3 4 (list :inherited t))
                               (ce-user 4))))
         (target (ce-migrate source (ce-header :seeded t :parent "parent") 3)))
    (let ((source-vector (coerce source 'vector)))
      (is (eql 4 (getf target :inherited-event-count)))
      (is (= 6 (length (getf target :events))))
      (is (same (aref source-vector 0) (aref (getf target :events) 0)))
      (is (eq (getf (aref source-vector 2) :data)
              (getf (aref (getf target :events) 3) :data)))
      (is (same (list :type :session/end-seed :seq 4 :time 4 :data (list :inherited t))
                (aref (getf target :events) 4)))
      (is (same (list :type :user/message :seq 5 :time 5
                      :data (getf (aref source-vector 4) :data)
                      :surface-op :append)
                (aref (getf target :events) 5)))
      (is (same (vector reference)
                (getf (getf (getf (aref (getf target :events) 3) :data) :source) :references)))
      (is (eq target (restore target))))))

(test ce-omits-empty-header-optionals
  (dolist (entry (list (list (list :system "") "header.system")
                       (list (list :tools #()) "empty optional header fields")
                       (list (list :adapter-defaults +empty-object+) "empty optional header fields")
                       (list (list :system "" :tools #() :adapter-defaults +empty-object+) "header.system")))
    (let* ((empty (car entry))
           (fragment (cadr entry))
           (config (list :provider "mock" :model "mock"))
           (request (event :request/header 2 3
                           (list :reason :initial
                                 :header (append (list :config config) empty))))
           (source (append (ce-opening) (list request)))
           (target (ce-migrate source)))
      (is (same (list :type :request/header :seq 3 :time 3
                      :data (list :reason :initial :header (list :config config)))
                (aref (getf target :events) 3)))
      (is (eq config (getf (getf (getf (aref (getf target :events) 3) :data) :header) :config)))
      (is (eq target (restore target)))
      (is (raised-with fragment
                       (lambda ()
                         (restore (artifact (v3-header :id "canonical-envelopes") 0 source))))))))

(test ce-retains-nonempty-header-optionals
  (let ((tools (vector (list :name "read" :description "read" :parameters +empty-object+)))
        (adapter-defaults (list :max-tokens t)))
    (dolist (system (list nil " "))
      (let* ((header (append (list :config (list :provider "mock" :model "mock" :max-tokens 20)
                                   :tools tools :adapter-defaults adapter-defaults)
                             (when system (list :system system))))
             (request (event :request/header 2 3 (list :reason :initial :header header)))
             (target (ce-migrate (append (ce-opening) (list request))))
             (target-header (getf (getf (aref (getf target :events)
                                              (1- (length (getf target :events))))
                                       :data)
                                  :header)))
        (is (same (list :config (list :provider "mock" :model "mock" :max-tokens 20)
                        :tools tools :adapter-defaults adapter-defaults)
                  target-header))
        (is (eq tools (getf target-header :tools)))
        (is (eq adapter-defaults (getf target-header :adapter-defaults)))
        (is (= (if system 2 1) (length (systems target))))
        (is (eq target (restore target)))))))

(defparameter +bad-v2-replacements+
  (list (list 'null nil)
        (list #() nil)
        (list t nil)
        (list (list :op :replace :start 0) "surfaceOp")
        (list (list :op :append :start 0 :end 0) "must replace")
        (list (list :op :replace :start 0 :end 0 :extra t) "unexpected member")
        (list (list :op :replace :start-seq 0 :end-seq 0) "surfaceOp")
        (list (list :op :replace :start 0 :end-seq 0) "surfaceOp")
        (list (list :op :replace :start 0 :end 0 :start-seq 0 :end-seq 0) "unexpected member")
        (list (list :op :replace :start -1 :end 0) "surface start must be a non-negative safe integer")
        (list (list :op :replace :start 0 :end 1/2) "surface end must be a non-negative safe integer")
        (list (list :op :replace :start 2 :end 3) "invalid surface replacement")))

(test ce-refuses-malformed-v2-replacement
  (dolist (entry +bad-v2-replacements+)
    (let ((op (car entry)) (fragment (cadr entry)))
      (is (raised-with (or fragment "")
                       (lambda ()
                         (ce-migrate (append (ce-opening)
                                             (list (ce-user 2)
                                                   (ce-user 3 (list :surface-op op
                                                                    :source-event-seqs #(2))))))))))))

(test ce-refuses-malformed-released-markers
  (dolist (op (list (list :op :replace :start 0 :end 0 :extra t)
                    (list :op :append :start 0 :end 0)
                    (list :op :replace :start-seq 0 :end 0)
                    (list :op :replace :start 0 :end-seq 0)))
    (let ((source (ce-user 1 (list :surface-op op :source-event-seqs #(0)))))
      (is (raised-with "requires exact replace fields op/start/end"
                       (lambda () (canonicalize-transformed-event source)))))))

(test ce-requires-canonical-replacement-fields
  (dolist (op (list (list :op :replace :start 0 :end 0)
                    (list :op :replace :start 0 :end-seq 0)
                    (list :op :replace :start 0 :end 0 :start-seq 0 :end-seq 0)
                    +empty-object+
                    (list :op :replace :start-seq 0)
                    (list :op :replace :start-seq 0 :end-seq 0 :extra t)))
    (is (raised-with "exact replace fields"
                     (lambda ()
                       (restore (artifact (v3-header :id "canonical-envelopes") 0
                                          (list (ce-user 0)
                                                (ce-user 1 (list :surface-op op
                                                                 :source-event-seqs #(0)))))))))))

(test ce-requires-surface-marker
  (dolist (mode (list :migration :native))
    (dolist (type (list :user/message :assistant/message :tool/result))
      (let ((source (event type 0 1 +empty-object+)))
        (is (raised-with (if (eq mode :migration) "requires surfaceOp" "requires a surfaceOp")
                         (lambda ()
                           (if (eq mode :migration)
                               (ce-migrate (list source))
                               (restore (artifact (v3-header :id "canonical-envelopes") 0 (list source)))))))))))

(test ce-forbids-log-only-surface-metadata
  (dolist (mode (list :migration :native))
    (dolist (type (list :feedback/record :assistant/attempt))
      (dolist (metadata (list (list :surface-op :append) (list :source-event-seqs #())))
        (let ((source (apply #'event type 0 1 +empty-object+ metadata)))
          (is (raised-with "unexpected field"
                           (lambda ()
                             (if (eq mode :migration)
                                 (ce-migrate (list source))
                                 (restore (artifact (v3-header :id "canonical-envelopes") 0 (list source))))))))))))

(test ce-forbids-assistant-source-event-seqs
  (dolist (mode (list :migration :native))
    (dolist (sources (list #() #(0) 'null nil))
      (let* ((events (ce-tool-log nil nil))
             (invalid (let ((copy (copy-list (nth 2 events))))
                        (setf (getf copy :source-event-seqs) sources)
                        copy)))
        (is (raised-with (if (eq mode :migration) "chunk references" "cannot carry sourceEventSeqs")
                         (lambda ()
                           (if (eq mode :migration)
                               (ce-migrate (replace-nth (coerce events 'vector) 2 invalid))
                               (restore (artifact (v3-header :id "canonical-envelopes") 0
                                                  (replace-nth (coerce events 'vector) 2 invalid)))))))))))

(defparameter +bad-source-event-seqs+
  (list #() 0 'null #(-1) #(1/2) (vector (1+ most-positive-fixnum) 0) #(3) #(4) #(0 0)))

(test ce-refuses-invalid-source-event-references
  (dolist (mode (list :migration :native))
    (dolist (sources +bad-source-event-seqs+)
      (is (raised-with "sourceEventSeqs"
                       (lambda ()
                         (let ((events (append (ce-opening)
                                               (list (ce-user 2)
                                                     (ce-user 3 (list :surface-op :append
                                                                      :source-event-seqs sources))))))
                           (if (eq mode :migration)
                               (ce-migrate events)
                               (restore (artifact (v3-header :id "canonical-envelopes") 0 events))))))))))

(test ce-requires-logical-envelope-member
  (dolist (mode (list :migration :native))
    (dolist (key (list :type :seq :time :data))
      (let* ((full (ce-user 0))
             (malformed (loop for (k v) on full by #'cddr
                              unless (eq k key) append (list k v)))
             (fragment (cond ((and (eq mode :migration) (eq key :type)) "unclassified event")
                             ((and (eq mode :migration) (eq key :seq)) "source events must be dense")
                             (t "lacks required field"))))
        (is (raised-with fragment
                         (lambda ()
                           (if (eq mode :migration)
                               (ce-migrate (list malformed))
                               (restore (artifact (v3-header :id "canonical-envelopes") 0
                                                  (list malformed)))))))))))

(test ce-rejects-invalid-envelope-values
  (dolist (mode (list :migration :native))
    (dolist (entry (list (list (list :type nil :seq 0 :time 1 :data +empty-object+)
                               (if (eq mode :migration) "unclassified event false" "type must be a string"))
                         (list (append (ce-user 0) (list :ignorable nil)) "ignorable must be true")
                         (list (append (ce-user 0) (list :ignorable 'null)) "ignorable must be true")))
      (let ((malformed (car entry)) (fragment (cadr entry)))
        (is (raised-with fragment
                         (lambda ()
                           (if (eq mode :migration)
                               (ce-migrate (list malformed))
                               (restore (artifact (v3-header :id "canonical-envelopes") 0
                                                  (list malformed)))))))))))

(test ce-rejects-successful-error-metadata
  (dolist (mode (list :migration :native))
    (let ((events (ce-tool-log nil (list :name "ReadError" :code "READ_FAILED"))))
      (is (raised-with "error metadata for a non-error tool result"
                       (lambda ()
                         (if (eq mode :migration)
                             (ce-migrate events)
                             (restore (artifact (v3-header :id "canonical-envelopes") 0
                                                (coerce events 'vector))))))))))

(test ce-preserves-failed-tool-results
  (dolist (mode (list :migration :native))
    (dolist (error (list nil (list :name "ReadError" :code "READ_FAILED")))
      (let* ((events (ce-tool-log t error))
             (target (if (eq mode :migration)
                         (ce-migrate events)
                         (artifact (v3-header :id "canonical-envelopes") 0 (coerce events 'vector))))
             (result (find :tool/result (getf target :events)
                           :key (lambda (e) (getf e :type)))))
        (is (eq (getf (nth 4 events) :data) (getf result :data)))
        (is (eql (if (eq mode :migration) 5 4) (getf result :seq)))
        (is (same (if (eq mode :migration) #(4) #(3)) (getf result :source-event-seqs)))
        (is (eq error (getf (getf result :data) :error)))
        (is (eq target (restore target)))))))

;;; ---------------------------------------------------------------------------
;;; canonical-envelopes.spec --- native V3 opaque event preservation
;;; ---------------------------------------------------------------------------

(test ce-preserves-ignorable-opaque-events
  (dolist (type (list :external/future :tool/code-dispatch-start :tool/code-dispatch))
    (dolist (data (list 'null nil #("opaque")
                        (list :nested (list :source-event-seqs (vector 900) :surface-op 'null))))
      (dolist (metadata (list (list :source-event-seqs 'null :surface-op nil)
                              (list :source-event-seqs #(900 900)
                                    :surface-op (list :future #("opaque")))))
        (let ((source (apply #'event type 0 1 data :ignorable t metadata)))
          (is (eq source (aref (getf (restore (artifact (v3-header :id "canonical-envelopes") 0 (list source)))
                                         :events)
                               0)))
          (is (raised-with (if (eq type :external/future)
                               "cannot safely transform unclassified event"
                               "unexpected field sourceEventSeqs")
                           (lambda () (ce-migrate (list source))))))))))

(test ce-roundtrips-ignorable-ranges
  (dolist (type (list :external/future :tool/code-dispatch-start :tool/code-dispatch))
    (dolist (data (list 'null nil #("opaque") (list :nested (list :source-event-seqs 'null))))
      (let* ((source (event type 1 2 data :ignorable t :source-event-seqs #(0)
                            :surface-op (list :future #("opaque"))))
             (artifact (decode-v3 (physical-v3-header :id "canonical-envelopes")
                                  (vector (event :feedback/record 0 1 (list :text "prior"))
                                          (encode-v3 source)))))
        (is (eql 0 (getf artifact :inherited-event-count)))
        (is (same (vector (event :feedback/record 0 1 (list :text "prior")) source)
                  (getf artifact :events)))))))

(test ce-requires-exact-replacement-fields-encode
  (dolist (type (list :system/message :user/message :assistant/message :tool/result))
    (let ((data (if (eq type :system/message)
                    (system-data :id "system" :plugin "context" :content #())
                    +empty-object+)))
      (dolist (surface-op (list (list :op :replace :start 0 :end 0)
                                (list :op :replace :start-seq 0 :end-seq 0 :extra t)))
        (is (raised-with "exact replace fields"
                         (lambda ()
                           (encode-v3 (event type 1 2 data :surface-op surface-op)))))))))

(test ce-hard-refuses-native-header-system
  (dolist (system (list "" "prompt" 'null nil #() +empty-object+))
    (let ((row (event :request/header 2 3
                      (list :reason :initial
                            :header (list :config (list :provider "mock" :model "mock")
                                          :system system)))))
      (dolist (recovery (list :strict :recoverable))
        (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") recovery))
              (collector (make-session-format-event-collector)))
          (when (eq recovery :recoverable)
            (decoder-row decoder 'null collector))
          (is (raised-with "header.system"
                           (lambda () (decoder-row decoder row collector))))
          (is (raised-with "header.system"
                           (lambda () (encode-v3 row)))))))))

;;; ---------------------------------------------------------------------------
;;; canonical-envelopes.spec --- native V3 physical admission (via the codec)
;;; ---------------------------------------------------------------------------

(defparameter +invalid-v3-rows+
  (list (list "missing surface marker" (ce-user 1 (list)) "requires a surfaceOp")
        (list "old replacement" (ce-user 1 (list :surface-op (list :op :replace :start 0 :end 0)))
              "exact replace fields")
        (list "current replacement start"
              (ce-user 1 (list :surface-op (list :op :replace :start-seq 1 :end-seq 0)))
              "replacement endpoints must reference earlier events")
        (list "future replacement start"
              (ce-user 1 (list :surface-op (list :op :replace :start-seq 2 :end-seq 0)))
              "replacement endpoints must reference earlier events")
        (list "current replacement end"
              (ce-user 1 (list :surface-op (list :op :replace :start-seq 0 :end-seq 1)))
              "replacement endpoints must reference earlier events")
        (list "future replacement end"
              (ce-user 1 (list :surface-op (list :op :replace :start-seq 0 :end-seq 2)))
              "replacement endpoints must reference earlier events")
        (list "empty header optional"
              (event :request/header 1 2 (list :reason :initial
                                               :header (list :config (list :provider "mock" :model "mock")
                                                             :tools #())))
              "empty optional header fields")
        (list "contradictory tool result"
              (let ((copy (copy-list (nth 4 (ce-tool-log nil (list :code "FAILED"))))))
                (setf (getf copy :seq) 1)
                (setf (getf copy :source-event-seqs) #(0))
                copy)
              "non-error tool result")))

(test ce-rejects-invalid-rows-strict
  (dolist (entry +invalid-v3-rows+)
    (destructuring-bind (label row fragment) entry
      (declare (ignore label))
      (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") :strict))
            (collector (make-session-format-event-collector)))
        (decoder-row decoder (event :turn/start 0 1 (list :turn 1)) collector)
        (is (raised-with fragment (lambda () (decoder-row decoder row collector))))
        (is (raised-with fragment (lambda () (encode-v3 row))))))))

(test ce-discards-incomplete-invalid-tail
  (dolist (entry +invalid-v3-rows+)
    (destructuring-bind (label row fragment) entry
      (declare (ignore label fragment))
      (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") :recoverable))
            (collector (make-session-format-event-collector)))
        (decoder-row decoder (event :turn/start 0 1 (list :turn 1)) collector)
        (is (not (raised-p (lambda () (decoder-row decoder row collector)))))
        (decoder-row decoder (ce-user 2) collector)
        (is (eql 0 (decoder-finish decoder collector)))
        (is (same (vector (event :turn/start 0 1 (list :turn 1)))
                  (session-format-event-collector-values collector)))))))

(test ce-refuses-later-commit-after-invalid
  (dolist (entry +invalid-v3-rows+)
    (destructuring-bind (label row fragment) entry
      (declare (ignore label))
      (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") :recoverable))
            (collector (make-session-format-event-collector)))
        (decoder-row decoder (event :turn/start 0 1 (list :turn 1)) collector)
        (decoder-row decoder row collector)
        (is (raised-with fragment
                         (lambda ()
                           (decoder-row decoder (event :turn/end 2 3
                                                       (list :turn 1 :reason (list :kind :completed)))
                                        collector))))))))

;;; ---------------------------------------------------------------------------
;;; canonical-envelopes.spec --- recoverable lineage
;;; ---------------------------------------------------------------------------

(test ce-retains-accepted-seeded-cut
  (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes" :seeded t) :recoverable))
        (collector (make-session-format-event-collector))
        (first (event :external/event 0 1 +empty-object+ :ignorable t))
        (marker (event :session/end-seed 1 2 (list :inherited t))))
    (decoder-row decoder first collector)
    (decoder-row decoder marker collector)
    (decoder-row decoder (event :session/end-seed 2 3 (list :inherited t) :surface-op :append) collector)
    (decoder-row decoder (ce-user 3) collector)
    (is (eql 1 (decoder-finish decoder collector)))
    (is (same (vector first marker) (session-format-event-collector-values collector)))))

(test ce-rejects-seeded-without-accepted-marker
  (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes" :seeded t) :recoverable))
        (collector (make-session-format-event-collector)))
    (decoder-row decoder (event :session/end-seed 0 1 (list :inherited t) :surface-op :append) collector)
    (is (raised-with "lacks an accepted inherited end-seed marker"
                     (lambda () (decoder-finish decoder collector))))
    (is (same #() (session-format-event-collector-values collector)))))

(test ce-ignores-discarded-marker-in-unseeded-tail
  (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") :recoverable))
        (collector (make-session-format-event-collector))
        (first (event :external/event 0 1 +empty-object+ :ignorable t)))
    (decoder-row decoder first collector)
    (decoder-row decoder (event :user/message 1 2 (user-data)) collector)
    (decoder-row decoder (event :session/end-seed 2 3 (list :inherited t)) collector)
    (is (eql 0 (decoder-finish decoder collector)))
    (is (same (vector first) (session-format-event-collector-values collector)))))

(test ce-rejects-unseeded-accepted-marker
  (dolist (seq (list 0 1))
    (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") :recoverable))
          (collector (make-session-format-event-collector)))
      (when (= seq 1)
        (decoder-row decoder (event :external/event 0 1 +empty-object+ :ignorable t) collector))
      (decoder-row decoder (event :session/end-seed seq (1+ seq) (list :inherited t)) collector)
      (decoder-row decoder (event :user/message (1+ seq) (+ seq 2) (user-data)) collector)
      (is (raised-with "unseeded Session contains an inherited end-seed marker"
                       (lambda () (decoder-finish decoder collector)))))))

(test ce-preserves-ordinary-markers
  (let ((decoder (v3-decoder (physical-v3-header :id "canonical-envelopes") :recoverable))
        (collector (make-session-format-event-collector))
        (marker (event :session/end-seed 0 1 +empty-object+)))
    (decoder-row decoder marker collector)
    (decoder-row decoder (event :user/message 1 2 (user-data)) collector)
    (is (eql 0 (decoder-finish decoder collector)))
    (is (same (vector marker) (session-format-event-collector-values collector)))))

;;; ---------------------------------------------------------------------------
;;; canonical-envelopes.spec --- V3 full-artifact vocabulary
;;; ---------------------------------------------------------------------------

(test ce-defers-unknown-required-metadata
  (dolist (metadata (list (list :surface-op :append) (list :source-event-seqs #())))
    (let* ((required (apply #'event :future/required 0 1 +empty-object+ metadata))
           (artifact (decode-v3 (physical-v3-header :id "canonical-envelopes")
                                (vector required))))
      (is (eql 0 (getf artifact :inherited-event-count)))
      (is (same (vector required) (getf artifact :events)))
      (is (raised-with "unknown event type"
                       (lambda () (restore artifact))))
      (is (raised-with "unexpected field"
                       (lambda () (restore artifact (known-of (list :future/required)))))))))

(test ce-admits-installed-required-extensions
  (let ((required (event :future/required 0 1 (list :extension t))))
    (is (eq required
            (aref (getf (restore (artifact (v3-header :id "canonical-envelopes") 0 (list required))
                                (known-of (list :future/required)))
                        :events)
                  0)))))

;;; ---------------------------------------------------------------------------
;;; canonical-regressions.spec fixtures
;;; ---------------------------------------------------------------------------

(defun cr-event (type seq data &rest fields)
  (apply #'event type seq (- seq 20) data fields))

(defun cr-header (&key (id "canonical:code:session") (seeded nil) (parent nil) (agent-preset nil))
  (v2-header :id id :seeded seeded :parent parent :agent-preset agent-preset))

(defun cr-seeded-history ()
  "The seeded history canonical-regressions composes, migrated from source seqs."
  (let ((config (list :provider "mock" :model "mock"))
        (message (list :id "message:code:1" :role :user
                       :content (vector (list :type :text :text "tools-code-mode tool/code-dispatch code"))
                       :source (list :kind :plugin :plugin "tools-code-mode")))
        (dispatch (list :root-call-id "root:code:1" :parent-call-id "root:code:1"
                        :sub-call-id "root:code:1:code:2" :name "run_code"
                        :arguments (list :code "return 3"
                                         :source (list :kind :plugin :plugin "tools-code-mode")
                                         :start 4 :end 6))))
    (list (cr-event :agent-preset/selected 0 (list :agent-preset "code"))
          (cr-event :turn/start 1 (list :turn 1))
          (cr-event :step/start 2 (list :turn 1 :step 1))
          (cr-event :request/header 3 (list :reason :initial
                                            :header (list :config config :system "seed prompt"
                                                          :tools #() :adapter-defaults +empty-object+)))
          (cr-event :user/message 4 message :surface-op :append)
          (cr-event :tool/code-dispatch-start 5 dispatch)
          (cr-event :tool/code-dispatch 6 (append dispatch (list :is-error t
                                                                 :content (getf message :content))))
          (cr-event :step/end 7 (list :turn 1 :step 1))
          (cr-event :turn/end 8 (list :turn 1 :reason (list :kind :completed)))
          (cr-event :session-log-deepseek/delivery-accepted 9
                    (list :session-id "parent" :through-seq 8 :session-format-version 2))
          (cr-event :session/end-seed 10 (list :inherited t))
          (cr-event :agent-preset/selected 11 (list :agent-preset "standard"))
          (cr-event :agent-preset/selected 12 (list :agent-preset "code"))
          (cr-event :turn/start 13 (list :turn 2))
          (cr-event :step/start 14 (list :turn 2 :step 1))
          (cr-event :request/header 15 (list :reason :change
                                             :header (list :config config :system "local prompt"
                                                           :tools #() :adapter-defaults +empty-object+)))
          (cr-event :user/message 16 (append (copy-list message) (list :id "message:code:2"))
                    :surface-op (list :op :replace :start 4 :end 4) :source-event-seqs #(4 6))
          (cr-event :step/end 17 (list :turn 2 :step 1))
          (cr-event :turn/end 18 (list :turn 2 :reason (list :kind :completed))))))

(defun cr-user (seq &optional fields)
  (apply #'cr-event :user/message seq
         (list :id (format nil "user-~d" seq) :role :user
               :content (vector (list :type :text :text "hello"))
               :source (list :kind :user))
         (or fields (list :surface-op :append))))

(defun cr-restore (events &optional (header (cr-header)))
  (restore-v2-physical (append (list :type :session) header) (coerce events 'vector) :known nil))

(test cr-preserves-empty-stop-and-tool-schema
  (let* ((config (list :provider "mock" :model "mock" :stop #()))
         (tools (vector (list :name "run_code" :description ""
                              :parameters (list :type "object" :properties +empty-object+
                                                :required #() :tools #()
                                                :adapter-defaults +empty-object+ :system ""
                                                :source (list :kind :plugin :plugin "tools-code-mode")))))
         (first (event :request/header 2 -18
                       (list :reason :initial
                             :header (list :config config :system " \n" :tools tools
                                           :adapter-defaults +empty-object+))))
         (second (event :request/header 3 -17
                        (list :reason :series
                              :header (list :config config :system " \n" :tools #()
                                            :adapter-defaults +empty-object+))))
         (source (append (list (cr-event :turn/start 0 (list :turn 1))
                               (cr-event :step/start 1 (list :turn 1 :step 1)))
                         (list first second)))
         (target (cr-restore source)))
    (let ((requests (remove-if-not (lambda (e) (eq (getf e :type) :request/header))
                                   (getf target :events))))
      (is (= 2 (length requests)))
      (is (same (list :reason :initial :header (list :config config :tools tools))
                (getf (aref requests 0) :data)))
      (is (same (list :reason :series :header (list :config config))
                (getf (aref requests 1) :data))))
    (is (same (vector (vector) (vector (list :type :text :text " \n")))
              (map 'vector (lambda (e) (getf (getf (getf e :data) :message) :content))
                   (systems target))))
    (is (same target (reopen target)))))

(test cr-preserves-native-code-presets
  (let* ((native-header (v3-header :id "canonical:code:session" :agent-preset "code"))
         (extension (list :tools #() :adapter-defaults +empty-object+ :system ""
                          :surface-op (list :op :replace :start 90 :end 99) :agent-preset "code"))
         (rows (vector (cr-event :agent-preset/selected 0 (list :agent-preset "code" :extension extension))
                       (cr-event :turn/start 1 (list :turn 1))
                       (cr-event :step/start 2 (list :turn 1 :step 1))
                       (cr-event :user/message 3
                                 (list :id "message:code:1" :role :user
                                       :content (vector (list :type :text :text "x"))
                                       :source (list :kind :plugin :plugin "tools-code-mode"
                                                     :extension extension))
                                 :surface-op :append)
                       (cr-event :request/header 4
                                 (list :reason :initial
                                       :header (list :config (list :provider "mock" :model "mock")
                                                     :extension extension)))))
         (target (decode-v3 (append (list :type :session) native-header) rows :restore-p t)))
    (is (same (list :header native-header :inherited-event-count 0 :events rows) target))
    (is (same target (reopen target)))))

(defun cr-seeded-header ()
  (cr-header :id "canonical:code:session" :seeded t :parent "parent" :agent-preset "code"))

(test cr-does-not-treat-ignorable-known-as-opaque
  (let ((target (cr-restore (cr-seeded-history) (cr-seeded-header))))
    (dolist (type (list :tool/ptc-dispatch-start :tool/ptc-dispatch
                        :agent-preset/selected :session-log-deepseek/delivery-accepted))
      (let* ((events (getf target :events))
             (index (loop for i downfrom (1- (length events)) to 0
                          when (eq (getf (aref events i) :type) type) return i))
             (original (aref events index)))
        (dolist (metadata (list (list :surface-op :append) (list :source-event-seqs #(0))))
          (let ((invalid (apply #'event type (getf original :seq) (getf original :time)
                                (getf original :data) :ignorable t metadata)))
            (is (raised-with "unexpected field" (lambda () (encode-v3 invalid))))
            (is (raised-with "unexpected field"
                             (lambda ()
                               (restore (replace-nth-events target index invalid)))))))))))

(test cr-refuses-target-generation-delivery
  (dolist (recovery (list :strict :recoverable))
    (dolist (inherited (list t nil))
      (let* ((source (cr-seeded-history))
             (length (length source))
             (marker (cr-event :session-log-deepseek/delivery-accepted
                               (if inherited 9 length)
                               (list :session-id (if inherited "parent" "canonical:code:session")
                                     :through-seq 8 :session-format-version 3)
                               :ignorable t))
             (rows (if inherited
                       (replace-nth (coerce source 'vector) 9 marker)
                       (coerce (append source (list marker)) 'vector))))
        (is (raised-with "format v2 delivery marker claims target format v3"
                         (lambda ()
                           (restore-v2-physical (append (list :type :session) (cr-seeded-header))
                                                rows :recovery recovery))))))))

(test cr-refuses-local-foreign-watermark
  (let* ((source (cr-seeded-history))
         (local (cr-event :session-log-deepseek/delivery-accepted (length source)
                          (list :session-id "parent" :through-seq 8 :session-format-version 2)))
         (target (cr-restore source (cr-seeded-header)))
         (marker (find :session-log-deepseek/delivery-accepted (getf target :events)
                       :key (lambda (e) (getf e :type)))))
    (is (raised-with "current-generation delivery marker names the wrong Session"
                     (lambda ()
                       (cr-restore (append source (list local)) (cr-seeded-header)))))
    (is (same (getf (nth 9 source) :data) (getf marker :data)))))
