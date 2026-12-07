;;;; migration.lisp --- the migration, combined-migration, and PTC suites
;;;;
;;;; Port of tests/migration.spec.ts and tests/combined-migration.spec.ts.
;;;;
;;;; Cases not ported, and why:
;;;;
;;;;   The historical-generation routes
;;;;     "derives the inherited cut after V0/V1 chunks collapse", "restores
;;;;     seeded V0/V1/V2 through physical codecs", "restores log-only failed
;;;;     attempts from V0/V1/V2" and every `catalog' case build a catalog over
;;;;     the v0, v1, v2, and v3 codecs and the three migrations, which needs the
;;;;     unported v0-to-v1 migration.  Their v2 legs are ported through
;;;;     RESTORE-V2-PHYSICAL; the v0 and v1 legs are not expressible.
;;;;
;;;;   "migrates audited agent relay sources and file blocks verbatim"
;;;;     Its relay source is an `agent-message', a kind the sibling v0-to-v1
;;;;     payload validator's default arm refuses because this port's source
;;;;     kinds are keywords and that arm requires a string.  The file-block and
;;;;     failure cases are stated in `payload.lisp'.

(in-package #:eikonal.harness.session.session-format-v2-to-v3/tests)

(in-suite v2-to-v3-suite)

;;; ---------------------------------------------------------------------------
;;; migration.spec fixtures
;;; ---------------------------------------------------------------------------

(defun mi-header (&key (id "identity") (seeded nil) (parent nil))
  (v2-header :id id :seeded seeded :parent parent))

(defun mi-event (type data &optional (surface-op :none surface-op-p))
  (apply #'event type 0 42 data (when surface-op-p (list :surface-op surface-op))))

(defun mi-opening ()
  (list (mi-event :turn/start (list :turn 1))
        (mi-event :step/start (list :turn 1 :step 1))))

(defun mi-request (&optional system)
  (list :reason :initial
        :header (append (list :config (list :provider "mock" :model "mock"))
                        (when system (list :system system)))))

(defun mi-user (&optional (id "user"))
  (list :role :user :id id
        :content (vector (list :type :text :text id))
        :source (list :kind :user)))

(defun mi-migrate (events &optional (header (mi-header)) (cut 0))
  (migrate (dense (coerce events 'list)) header cut
           :known (known-of '(:feedback/message-put :feedback/message-delete))))

(defun raised-any (fragments thunk)
  "Whether THUNK signals an error naming any of FRAGMENTS."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (let ((message (princ-to-string condition)))
        (and (some (lambda (fragment) (search fragment message)) fragments) t)))))

(defun non-systems (artifact)
  (remove-if (lambda (e) (eq (getf e :type) :system/message)) (getf artifact :events)))

(defun %present-p (record key)
  (loop for tail on record by #'cddr thereis (eq (car tail) key)))

(defun last-event (artifact)
  (aref (getf artifact :events) (1- (length (getf artifact :events)))))

(test mi-emits-empty-head-immediately
  (let* ((input (dense (append (mi-opening)
                               (list (mi-event :user/message (mi-user) :append)
                                     (mi-event :request/header (mi-request "first"))
                                     (mi-event :request/header (mi-request "first"))
                                     (mi-event :request/header (mi-request "changed"))
                                     (mi-event :request/header (mi-request))
                                     (mi-event :request/header (mi-request ""))))))
         (output (mi-migrate input)))
    (is (= 4 (length (systems output))))
    (is (same (map 'vector (lambda (e) (list (getf e :type) (getf e :time))) input)
              (map 'vector (lambda (e) (list (getf e :type) (getf e :time))) (non-systems output))))
    (is (every (lambda (e) (not (%present-p (getf (getf e :data) :header) :system)))
               (remove-if-not (lambda (e) (eq (getf e :type) :request/header))
                              (getf output :events))))
    (is (same output (mi-migrate input)))))

(test mi-remaps-local-ranges
  (let* ((source (dense (append (mi-opening)
                                (list (mi-event :user/message (mi-user "a") :append)
                                      (mi-event :request/header (mi-request "sys"))
                                      (mi-event :user/message (mi-user "b") :append)
                                      (mi-event :compaction/prune
                                                (list :shadowed-range (list :start 2 :end 4)
                                                      :shadowed-seqs #(2 4)
                                                      :shadowed-token-count 20))
                                      (append (mi-event :user/message (mi-user "replacement")
                                                (list :op :replace :start 2 :end 4))
                                      (list :source-event-seqs #(2 4)))
                                      (mi-event :command/run (list :command-id "c" :name "x"
                                                                   :source (list :kind :user)))
                                      (mi-event :command/done (list :command-id "c" :kind :success
                                                                    :source-event-seq 6))
                                      (mi-event :session/title (list :title "title"
                                                                     :message-seqs #(2 4)
                                                                     :source (list :kind :fallback)))))))
         (target (mi-migrate source))
         (mapped (non-systems target))
         (prune (getf (aref mapped 5) :data)))
    (is (same #(3 6) (getf prune :shadowed-seqs)))
    (is (same (getf prune :shadowed-seqs) (getf (aref mapped 6) :source-event-seqs)))
    (is (eql (getf (aref mapped 6) :seq) (getf (getf (aref mapped 8) :data) :source-event-seq)))
    (is (same (getf prune :shadowed-seqs) (getf (getf (aref mapped 9) :data) :message-seqs)))))

(test mi-keeps-headerless-steps
  (let ((empty (mi-migrate (list))))
    (is (same #() (getf empty :events)))
    (is (eq :user/message
            (getf (last-event (mi-migrate (append (mi-opening)
                                                  (list (mi-event :user/message (mi-user) :append)))))
                  :type)))
    (is (= 1 (length (getf (mi-migrate (list (mi-event :feedback/record (list :text "metadata"))))
                           :events))))))

(test mi-detects-identity-collisions
  (let* ((input (append (mi-opening)
                        (list (mi-event :user/message (mi-user) :append)
                              (mi-event :request/header (mi-request "system")))))
         (output (mi-migrate input))
         (ids (map 'list (lambda (e) (getf (getf (getf e :data) :message) :id))
                   (systems output))))
    (dolist (id ids)
      (is (raised-p (lambda ()
                      (mi-migrate (append (mi-opening)
                                          (list (mi-event :user/message (mi-user id) :append)
                                                (mi-event :request/header (mi-request "system")))))))))
    (let* ((prior (mi-event :agent/inbox/spliced
                            (list :target :next-turn :start 0
                                  :inserted (vector (mi-user "placeholder")))))
           (shifted (mi-migrate (append (list prior) input)))
           (head (find :system/message (getf shifted :events)
                       :key (lambda (e) (getf e :type))))
           (id (getf (getf (getf head :data) :message) :id)))
      (is (raised-p (lambda ()
                      (mi-migrate (append (list (mi-event :agent/inbox/spliced
                                                          (list :target :next-turn :start 0
                                                                :inserted (vector (mi-user id)))))
                                          input))))))))

(test mi-refuses-pre-step-surfaces
  (is (raised-with "before first step"
                   (lambda ()
                     (mi-migrate (append (list (mi-event :user/message (mi-user) :append))
                                         (mi-opening))))))
  (is (raised-with "outside an open step"
                   (lambda ()
                     (mi-migrate (list (mi-event :turn/start (list :turn 1))
                                       (mi-event :request/header (mi-request "early"))
                                       (mi-event :step/start (list :turn 1 :step 1)))))))
  (is (raised-with "outside an open step"
                   (lambda ()
                     (mi-migrate (append (mi-opening)
                                         (list (mi-event :step/end (list :turn 1 :step 1))
                                               (mi-event :request/header (mi-request "late")))))))))

(test mi-preserves-delivery-coordinates
  (dolist (version (list nil 0 1 2))
    (let* ((marker (mi-event :session-log-deepseek/delivery-accepted
                             (append (list :session-id "identity" :through-seq 1)
                                     (when version (list :session-format-version version)))))
           (target (mi-migrate (append (mi-opening) (list marker)))))
      (is (same (getf marker :data) (getf (last-event target) :data)))))
  (is (raised-with "wrong Session"
                   (lambda ()
                     (mi-migrate (append (mi-opening)
                                         (list (mi-event :session-log-deepseek/delivery-accepted
                                                         (list :session-id "foreign"
                                                               :through-seq 1
                                                               :session-format-version 2)))))))))

(test mi-derives-unknown-seeded-cuts
  (let* ((source (mi-header :id "identity" :seeded t :parent "parent"))
         (events (dense (append (mi-opening)
                                (list (mi-event :request/header (mi-request "seed"))
                                      (mi-event :session-log-deepseek/delivery-accepted
                                                (list :session-id "parent" :through-seq 1
                                                      :session-format-version 2))
                                      (mi-event :session/end-seed (list :inherited t)))))))
    (is (eql 6 (getf (mi-migrate events source nil) :inherited-event-count)))
    (is (raised-with "source cut"
                     (lambda () (mi-migrate events source 3))))
    (is (raised-with "inherited"
                     (lambda () (mi-migrate (list) source nil))))
    (is (raised-with "inherited"
                     (lambda () (mi-migrate (list (mi-event :session/end-seed (list :inherited t)))))))))

(test mi-preserves-tool-not-started-ids
  (let* ((call-id "call-with-dashes")
         (assistant (mi-event :assistant/message
                              (list :turn 1 :step 1 :stream #()
                                    :message (list :id "assistant" :role :assistant
                                                   :content (vector (list :type :tool-call :id call-id
                                                                          :name "test" :arguments "{}"))
                                                   :source (list :kind :model :provider "mock"
                                                                 :model "mock")))
                              :append))
         (repair (mi-event :tool/result
                           (list :turn 1 :step 1
                                 :error (list :name "ToolNotStartedError" :code "TOOL_NOT_STARTED")
                                 :message (list :id (format nil "interrupted-tool-result-~a-4" call-id)
                                                :role :user
                                                :source (list :kind :tool :call-id call-id)
                                                :content (vector (list :type :tool-result
                                                                       :tool-call-id call-id
                                                                       :is-error t
                                                                       :content (vector (list :type :text
                                                                                      :text "The tool call was interrupted before the Harness recorded it as started. Retry it if it is still needed."))))))
                           :append))
         (input (append (mi-opening)
                        (list (mi-event :request/header (mi-request "system"))
                              assistant repair
                              (mi-event :step/end (list :turn 1 :step 1)))))
         (target (mi-migrate input))
         (result (find :tool/result (getf target :events) :key (lambda (e) (getf e :type)))))
    (is (same (getf repair :data) (getf result :data)))
    (is (eql 6 (getf result :seq)))
    (is (raised-with "canonical historical"
                     (lambda ()
                       (mi-migrate (append (mi-opening)
                                           (list (mi-event :request/header (mi-request "system"))
                                                 assistant
                                                 (let ((bad (copy-list repair)))
                                                   (setf (getf bad :data)
                                                         (let ((data (copy-list (getf repair :data))))
                                                           (setf (getf data :message)
                                                                 (let ((message (copy-list (getf data :message))))
                                                                   (setf (getf message :id) "arbitrary-repair-id")
                                                                   message))
                                                           data))
                                                   bad)))))))))

(test mi-expands-compact-input
  (let* ((input (dense (append (mi-opening)
                               (list (mi-event :request/header (mi-request "run"))))))
         (started (start-stage (mi-header) 0))
         (collector (make-session-format-event-collector))
         (run (make-session-format-event-run
               :run-type :test-run :first-seq 0 :event-count 3
               :expand (lambda () input))))
    (funcall (session-format-migration-stage-transform-run (getf started :stage)) run collector)
    (is (eql 0 (funcall (session-format-migration-stage-finish (getf started :stage)) collector)))
    (is (same (getf (mi-migrate input) :events)
              (session-format-event-collector-values collector)))))

(test mi-rejects-unaudited-payloads
  (dolist (bad (list (mi-event :external/opaque (list :seq 1))
                     (apply #'event :external/opaque 0 42 (list) (list :ignorable t))
                     (mi-event :request/header (append (mi-request) (list :future-ref 0)))
                     (mi-event :user/message (let ((user (mi-user)))
                                               (setf (getf user :source) (list :kind :future :seq 0))
                                               user)
                               :append)))
    (is (raised-p (lambda () (mi-migrate (append (mi-opening) (list bad))))))))

(test mi-rejects-invalid-references
  (is (raised-with "earlier"
                   (lambda ()
                     (mi-migrate (append (mi-opening)
                                         (list (let ((u (mi-event :user/message (mi-user) :append)))
                                                 (setf (getf u :source-event-seqs) #(99))
                                                 u)))))))
  (is (raised-with "unclassified"
                   (lambda ()
                     (mi-migrate (append (mi-opening)
                                         (list (mi-event :system/message (list))))))))
  (is (raised-with "format v3"
                   (lambda ()
                     (mi-migrate (append (mi-opening)
                                         (list (mi-event :session-log-deepseek/delivery-accepted
                                                         (list :session-id "identity" :through-seq 1
                                                               :session-format-version 3))))))))
  (is (raised-with "unclassified message content"
                   (lambda ()
                     (mi-migrate (append (mi-opening)
                                         (list (mi-event :user/message
                                                         (let ((user (mi-user)))
                                                           (setf (getf user :content)
                                                                 (vector (list :type :future-block :seq 1)))
                                                           user)
                                                         :append))))))))

(test mi-rejects-malformed-attempts
  (dolist (data (list (list :turn 0 :step 1 :stream #())
                      (list :turn 1 :step 1 :stream 'null)
                      (list :turn 1 :step 1 :stream #() :seq-ref 0)))
    (is (raised-p (lambda ()
                    (mi-migrate (append (mi-opening) (list (mi-event :assistant/attempt data)))))))))

(test mi-restores-log-only-attempts
  (let* ((stream (vector (list :type :finish
                               :reason (list :kind :error
                                             :error (list :name "ProviderError" :message "failed")))))
         (source (dense (append (mi-opening)
                                (list (mi-event :assistant/attempt (list :turn 1 :step 1 :stream stream))))))
         (target (restore-v2-physical (append (list :type :session) (mi-header)) source)))
    (is (eq :assistant/attempt (getf (last-event target) :type)))))

(test mi-preserves-feedback-identities
  (let* ((feedback (mi-event :feedback/message-put
                             (list :session-id "other"
                                   :item (list :message-id "unchanged" :rating :positive
                                               :version "opaque" :created-at 1 :updated-at 2))))
         (target (mi-migrate (append (mi-opening) (list feedback)))))
    (is (same (getf feedback :data) (getf (last-event target) :data)))
    (is (raised-with "unexpected"
                     (lambda ()
                       (mi-migrate (append (mi-opening)
                                           (list (let ((bad (copy-list feedback)))
                                                   (setf (getf bad :data)
                                                         (append (copy-list (getf feedback :data))
                                                                 (list :seq 2)))
                                                   bad)))))))))

;;; ---------------------------------------------------------------------------
;;; migration.spec --- native V3 codec and restorer
;;; ---------------------------------------------------------------------------

(test mi-roundtrips-system-messages
  (let ((target (mi-migrate (append (mi-opening)
                                    (list (mi-event :request/header (mi-request "system")))))))
    (is (same target (reopen target)))
    (is (eq target (restore target)))
    (is (= 0 (length (remove-if-not (lambda (e) (eq (getf e :type) :user/message))
                                    (getf target :events)))))))

(test mi-rejects-retired-header-system
  (let ((bad (mi-event :request/header (mi-request "retired"))))
    (is (raised-with "header.system" (lambda () (encode-v3 bad))))
    (let ((decoder (v3-decoder (physical-v3-header :id "identity") :strict))
          (collector (make-session-format-event-collector)))
      (loop for e across (dense (mi-opening))
            do (decoder-row decoder e collector))
      (is (raised-with "header.system" (lambda () (decoder-row decoder bad collector)))))
    (is (raised-with "header.system"
                     (lambda ()
                       (restore (artifact (v3-header :id "identity") 0
                                          (concatenate 'vector (dense (mi-opening)) (vector bad)))))))))

(test mi-rejects-non-v3-physical-metadata
  (dolist (value (list 'null #() nil (list :version 2)))
    (is (raised-with "format v3 physical"
                     (lambda ()
                       (funcall (session-format-codec-decode-header released-v3-session-format-codec)
                                value))))))

(test mi-retains-equal-generation-ignorable
  (let ((value (artifact (v3-header :id "identity") 0
                         (vector (event :external/event 0 42 'null :ignorable t)))))
    (is (eq value (restore value)))
    (is (raised-with "unknown event"
                     (lambda ()
                       (restore (artifact (v3-header :id "identity") 0
                                          (vector (event :external/event 0 42 'null)))))))))

;;; ---------------------------------------------------------------------------
;;; combined-migration.spec
;;; ---------------------------------------------------------------------------

(defun cm-header (&key (agent-preset nil) (seeded nil) (parent nil))
  (v2-header :id "combined" :agent-preset agent-preset :seeded seeded :parent parent))

(defun cm-event (type seq data &rest fields)
  (apply #'event type seq (1+ seq) data fields))

(defun cm-message (&optional (id "tools-code-mode:message") (plugin "tools-code-mode"))
  (list :id id :role :user
        :source (list :kind :plugin :plugin plugin)
        :content (vector (list :type :text :text "tool/code-dispatch tools-code-mode"))))

(defun cm-outer ()
  (list :root-call-id "tools-code-mode:root" :parent-call-id "tools-code-mode:root"
        :sub-call-id "tools-code-mode:child" :name "run_code" :arguments +empty-object+))

(defun cm-inner ()
  (let ((inner (copy-list (cm-outer))))
    (setf (getf inner :parent-call-id) "tools-code-mode:child")
    (setf (getf inner :sub-call-id) "tools-ptc:child")
    (setf (getf inner :name) "read")
    (setf (getf inner :arguments) (list :path "tools-code-mode"))
    inner))

(defun cm-source ()
  (let ((config (list :provider "mock" :model "mock")))
    (list (cm-event :turn/start 0 (list :turn 1))
          (cm-event :step/start 1 (list :turn 1 :step 1))
          (cm-event :user/message 2 (cm-message) :surface-op :append)
          (cm-event :request/header 3 (list :reason :initial
                                            :header (list :config config :system "prompt"
                                                          :tools #() :adapter-defaults +empty-object+)))
          (cm-event :tool/code-dispatch-start 4 (cm-outer))
          (cm-event :tool/code-dispatch-start 5 (cm-inner))
          (cm-event :tool/code-dispatch 6 (append (cm-inner) (list :is-error nil
                                                                    :content (getf (cm-message) :content))))
          (cm-event :tool/code-dispatch 7 (append (cm-outer) (list :is-error nil
                                                                   :content (getf (cm-message) :content))))
          (cm-event :compaction/prune 8 (list :shadowed-range (list :start 2 :end 2)
                                              :shadowed-seqs #(2) :shadowed-token-count 17))
          (cm-event :user/message 9 (cm-message "tools-ptc:message")
                    :surface-op (list :op :replace :start 2 :end 2) :source-event-seqs #(2))
          (cm-event :request/header 10 (list :reason :change
                                             :header (list :config config :system ""
                                                           :tools #() :adapter-defaults +empty-object+)))
          (cm-event :step/end 11 (list :turn 1 :step 1))
          (cm-event :turn/end 12 (list :turn 1 :reason (list :kind :completed))))))

(defun cm-restore (source &optional (header (cm-header)))
  (restore-v2-physical (append (list :type :session) header) (coerce source 'vector) :known nil))

(defun assert-composite (events)
  (let ((systems (remove-if-not (lambda (e) (eq (getf e :type) :system/message)) events)))
    (is (= 3 (length systems)))
    (is (same (vector :append
                      (list :op :replace :start-seq 2 :end-seq 2)
                      (list :op :replace :start-seq 4 :end-seq 4))
              (map 'vector (lambda (e) (getf e :surface-op)) systems)))
    (is (same (vector #() (vector (list :type :text :text "prompt")) #())
              (map 'vector (lambda (e) (getf (getf (getf e :data) :message) :content)) systems)))))

(defun cm-find (artifact type &key sub-call-id)
  (find-if (lambda (e)
             (and (eq (getf e :type) type)
                  (or (null sub-call-id)
                      (equal (getf (getf e :data) :sub-call-id) sub-call-id))))
           (getf artifact :events)))

(test cm-inserts-and-clears-system-prompts
  (let* ((source (cm-source))
         (target (cm-restore source)))
    (is (eql 3 (getf (getf target :header) :version)))
    (is (= (+ (length source) 3) (length (getf target :events))))
    (assert-composite (getf target :events))
    (is (eq target (restore target)))
    (is (same target (reopen target)))
    (is (same (list :type :tool/ptc-dispatch-start)
              (list :type (getf (cm-find target :tool/ptc-dispatch-start
                                         :sub-call-id "tools-code-mode:child")
                                :type))))
    (is (same (getf (cm-inner) :name)
              (getf (getf (cm-find target :tool/ptc-dispatch-start
                                   :sub-call-id "tools-ptc:child")
                          :data)
                    :name)))
    (is (same (getf (list :root-call-id "tools-code-mode:root" :parent-call-id "tools-code-mode:root"
                          :sub-call-id "tools-code-mode:child" :name "run_code" :arguments +empty-object+)
                    :name)
              (getf (getf (cm-find target :tool/ptc-dispatch-start
                                   :sub-call-id "tools-code-mode:child")
                          :data)
                    :name)))))

(test cm-refuses-required-obsolete
  (dolist (type (list :tool/code-dispatch-start :tool/code-dispatch))
    (let ((decoder (v3-decoder (physical-v3-header :id "combined") :recoverable))
          (collector (make-session-format-event-collector)))
      (decoder-row decoder (cm-event :turn/start 0 (list :turn 1)) collector)
      (is (raised-p (lambda () (decoder-row decoder (cm-event type 1 (cm-outer)) collector))))
      (is (same (vector (cm-event :turn/start 0 (list :turn 1)))
                (session-format-event-collector-values collector))))))

(test cm-preserves-historical-delivery
  (dolist (version (list nil 0 1 2 4))
    (let* ((source (cm-source))
           (length (length source))
           (marker (cm-event :session-log-deepseek/delivery-accepted length
                             (append (list :session-id "parent" :through-seq (1- length))
                                     (when version (list :session-format-version version)))))
           (cut (cm-event :session/end-seed (1+ length) (list :inherited t)))
           (target (cm-restore (append source (list marker cut))
                               (cm-header :seeded t :parent "parent")))
           (events (getf target :events)))
      (is (same (getf marker :data) (getf (aref events (- (length events) 2)) :data)))
      (is (eql (+ length 4) (getf target :inherited-event-count)))
      (is (same target (reopen target))))))

(test cm-refuses-target-delivery
  (is (raised-with "format v2 delivery marker claims target format v3"
                   (lambda ()
                     (cm-restore (append (cm-source)
                                         (list (cm-event :session-log-deepseek/delivery-accepted
                                                         (length (cm-source))
                                                         (list :session-id "combined"
                                                               :through-seq (1- (length (cm-source)))
                                                               :session-format-version 3)))))))))

;;; ---------------------------------------------------------------------------
;;; migration.spec --- v3 PTC event admission and relationships
;;; ---------------------------------------------------------------------------

(defun ptc-dispatch ()
  (list :root-call-id "tools-code-mode:root" :parent-call-id "tools-code-mode:root"
        :sub-call-id "tools-code-mode:child" :name "read"
        :arguments (list :path "tools-code-mode"
                         :nested (vector 1 (list :text "tool/code-dispatch")))))

(defun ptc-artifact (events)
  (artifact (v3-header :id "identity") 0 (coerce events 'vector)))

(defun ptc-start (&optional (seq 1))
  (list :type :tool/ptc-dispatch-start :seq seq :time (1+ seq) :data (ptc-dispatch)))

(defun ptc-settle (&optional (seq 2))
  (list :type :tool/ptc-dispatch :seq seq :time (1+ seq)
        :data (append (ptc-dispatch)
                      (list :is-error nil
                            :content (vector (list :type :text :text "tools-code-mode"))))))

(defparameter +ptc-turn+ '(:type :turn/start :seq 0 :time 1 :data (:turn 1)))
(defparameter +ptc-known+ (known-of '(:tool/ptc-dispatch-start :tool/ptc-dispatch)))

(test ptc-validates-complete-lifecycle
  (let ((source (ptc-artifact (list +ptc-turn+ (ptc-start) (ptc-settle)
                                    '(:type :turn/end :seq 3 :time 4
                                      :data (:turn 1 :reason (:kind :completed)))))))
    (is (eq source (restore source +ptc-known+)))))

(test ptc-accepts-unfinished-start
  (let ((source (ptc-artifact (list +ptc-turn+ (ptc-start)))))
    (is (eq source (restore source +ptc-known+)))))

(test ptc-rejects-orphan-settlement
  (is (raised-with "no unique start"
                   (lambda ()
                     (restore (ptc-artifact (list +ptc-turn+ (ptc-settle 1)))
                              +ptc-known+)))))

(test ptc-rejects-outside-open-turn
  (dolist (event (list (ptc-start 0) (ptc-settle 0)))
    (is (raised-with "outside an open turn"
                     (lambda () (restore (ptc-artifact (list event)) +ptc-known+))))))

(test ptc-rejects-duplicate-starts
  (is (raised-with "repeats subCallId"
                   (lambda ()
                     (restore (ptc-artifact (list +ptc-turn+ (ptc-start 1) (ptc-start 2)))
                              +ptc-known+)))))

(test ptc-rejects-mismatched-settlement
  (dolist (override (list (list :name "other")
                          (list :arguments (list :path "different"))
                          (list :sub-call-id "other-child")
                          (list :parent-call-id "missing-parent")
                          (list :root-call-id "different-root")))
    (let* ((settle (ptc-settle))
           (data (loop for (k v) on (getf settle :data) by #'cddr
                       append (list k (or (getf override k) v))))
           (mismatched (let ((copy (copy-list settle))) (setf (getf copy :data) data) copy)))
      (is (raised-any (list "does not match" "no unique start"
                            "parentCallId" "rootCallId")
                      (lambda ()
                        (restore (ptc-artifact (list +ptc-turn+ (ptc-start) mismatched))
                                 +ptc-known+)))))))

(test ptc-rejects-required-obsolete-even-installed
  (dolist (type (list :tool/code-dispatch-start :tool/code-dispatch))
    (is (raised-with "format v3 contains unknown event type"
                     (lambda ()
                       (restore (ptc-artifact (list (list :type type :seq 0 :time 1 :data 'null)))
                                (known-of (list type))))))))

(test ptc-preserves-ignorable-obsolete
  (dolist (type (list :tool/code-dispatch-start :tool/code-dispatch :external/future))
    (let ((source (ptc-artifact (list (list :type type :seq 0 :time -5 :ignorable t
                                            :data (list :source (list :kind :plugin
                                                                      :plugin "tools-code-mode")
                                                        :invalid-lifecycle t
                                                        :content #("tool/code-dispatch")))))))
      (is (eq source (restore source)))
      (is (eq type (getf (aref (getf source :events) 0) :type))))))

(test ptc-ignorable-obsolete-does-not-satisfy
  (let ((obsolete (let ((copy (copy-list (ptc-start))))
                    (setf (getf copy :type) :tool/code-dispatch-start)
                    (setf (getf copy :ignorable) t)
                    copy)))
    (is (raised-with "no unique start"
                     (lambda ()
                       (restore (ptc-artifact (list +ptc-turn+ obsolete (ptc-settle)))
                                +ptc-known+))))))


(defun eikonal.harness.session.session-format-v3-to-v4/tests::run-tests ()
  "Run V3-to-V4, V2-to-V3 and V1-to-V2 suites."
  (let ((v3 (run 'eikonal.harness.session.session-format-v3-to-v4/tests::session-format-v3-to-v4-suite))
        (v2 (run 'eikonal.harness.session.session-format-v2-to-v3/tests::v2-to-v3-suite))
        (v1 (run 'eikonal.harness.session.session-format-v1-to-v2/tests::v1-to-v2-suite))
        (v0 (run 'eikonal.harness.session.session-format-v0-to-v1/tests::v0-to-v1-suite)))
    (explain! v3)
    (explain! v2)
    (explain! v1)
    (explain! v0)
    (unless (and (results-status v3) (results-status v2) (results-status v1)
                 (results-status v0))
      (error "session format tests failed."))))
