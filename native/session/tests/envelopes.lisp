;;;; envelopes.lisp --- the event and header boundary, on every entry path
;;;;
;;;; The same malformed payload must be refused whether it arrives through an
;;;; append, a seed, a restore, or one of the two adoption paths, and each
;;;; refusal must locate the event.  The one difference between the paths is
;;;; ownership: ADOPT takes an exclusively owned event and SNAPSHOT detaches a
;;;; borrowed one first.

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun signalled-located-p (fragment thunk)
  "Whether THUNK signalled an error naming FRAGMENT and locating the event.

The original asserts both: a message that names the rule but not which event
violated it is not a usable refusal."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (let ((message (princ-to-string condition)))
        (and (search fragment message)
             (or (search "seq 0" message) (search "index 0" message))
             t)))))

;;; ---------------------------------------------------------------------------
;;; The payloads every path must refuse
;;; ---------------------------------------------------------------------------

(defparameter +failure+ (list :name "ToolError" :code "FAILED"))

(defun request-event (data)
  (list :type :request/header :seq 0 :time 1 :data data))

(defun tool-event (data)
  (list :type :tool/result :seq 0 :time 1 :data data :surface-op :append))

(defun tool-data (&optional error-p)
  (list :turn 1 :step 1 :message (encode-message (tool-text "tool" "result" error-p))))

(defun invalid-payload-cases ()
  "The malformed payloads every entry path must refuse, with the rule each breaks."
  (let ((cases '())
        (config (list :provider "mock" :model "mock" :max-tokens 1)))
    (dolist (data (list nil (vector) 1 "invalid"))
      (setf cases (append cases
                          (list (list "data must be an object" (request-event data))
                                (list "header must be an object"
                                      (request-event (list :header data :reason :initial)))
                                (list "data must be an object" (tool-event data))))))
    (setf cases (append cases
                        (list (list "header must be an object"
                                    (request-event (list :reason :initial))))))
    (dolist (optional (list (list :tools (vector)) (list :adapter-defaults +empty-object+)))
      (setf cases (append cases
                          (list (list "must omit empty"
                                      (request-event (list :header (list* :config config
                                                                          optional)
                                                           :reason :initial)))))))
    (dolist (system (list "" " " "system" nil (vector) +empty-object+))
      (setf cases (append cases
                          (list (list "must omit header.system"
                                      (request-event (list :header (list :config config
                                                                         :system system)
                                                           :reason :initial)))))))
    (setf cases (append cases
                        (list (list "error requires"
                                    (tool-event (append (tool-data) (list :error +failure+)))))))
    (dolist (message (list nil (vector) +empty-object+
                           (list :content nil)
                           (list :content (vector))
                           (list :content (vector nil))
                           ;; A block that names the canonical field with a value
                           ;; that is not true, and one that uses the spelling this
                           ;; port wrote before the two were reconciled: neither
                           ;; marks the failure, so both are refused.
                           (list :content (vector (list :is-error "true")))
                           (list :content (vector (list :error-p "true")))))
      (setf cases (append cases
                          (list (list "error requires"
                                      (tool-event (list :turn 1 :step 1
                                                        :message message
                                                        :error +failure+)))))))
    cases))

(defparameter +entry-paths+
  (list (cons "append"
              (lambda (event)
                (session-append (session-create "canonical")
                                (event-type event) (event-data event)
                                :surface-op (event-surface-op event)
                                :source-event-seqs (event-source-event-seqs event))))
        (cons "seed" (lambda (event) (session-create "canonical" :seed (vector event))))
        (cons "restore" (lambda (event)
                          (session-from-restore "canonical" (vector event)
                                                (header-for "canonical") 0 :detached)))
        (cons "adopt" (lambda (event) (adopt-session-event event)))
        (cons "snapshot" (lambda (event) (snapshot-session-event event))))
  "The five ways one event enters a session, each taking the whole event.")

(test rejects-noncanonical-payloads-on-every-entry-path
  (dolist (entry +entry-paths+)
    (dolist (case (invalid-payload-cases))
      (destructuring-bind (fragment event) case
        (let ((input (snapshot-json-value event)))
          (is (signalled-located-p fragment (lambda () (funcall (cdr entry) input)))))))))

(test accepts-absent-optionals-and-optional-failure-identity
  (let* ((config (list :provider "mock" :model "mock" :max-tokens 1))
         (events (list (request-event (list :header (list :config config) :reason :initial))
                       (request-event
                        (list :header (list :config config
                                            :extension (list :nested t)
                                            :tools (vector (list :name "tool"
                                                                 :description ""
                                                                 :parameters +empty-object+))
                                            :adapter-defaults (list :max-tokens t))
                              :reason :initial))
                       (tool-event (tool-data))
                       (tool-event (tool-data t))
                       (tool-event (append (tool-data t) (list :error +failure+))))))
    (dolist (entry +entry-paths+)
      (dolist (event events)
        (is (progn (funcall (cdr entry) (snapshot-json-value event)) t))))))

(test preserves-nested-extras-without-normalizing
  (let* ((config (list :provider "mock" :model "mock" :max-tokens 1))
         (request (request-event (list :header (list :config config
                                                     :extra (list :nested (vector t nil)))
                                       :reason :initial
                                       :extra (vector "retained"))))
         (message (encode-message (create-system-message "prompt" "fixture")))
         (system (list :type :system/message :seq 0 :time 1 :surface-op :append
                       :data (list :turn 1 :step 1
                                   :message (let ((copy (copy-list message)))
                                              (setf (getf copy :source)
                                                    (append (getf message :source)
                                                            (list :extra (list :nested t))))
                                              copy)
                                   :extra (vector "retained")))))
    (dolist (event (list request system))
      (dolist (entry +entry-paths+)
        (let ((copy (snapshot-json-value event)))
          (is (progn (funcall (cdr entry) copy) t))
          (is (equalp event copy))))
      (is (equalp event (session-at (session-create "canonical" :seed (vector event)) 0 :decode nil))))))

(test rejects-a-stated-header-system-even-when-it-holds-nil
  (let ((event (request-event (list :header (list :config (list :provider "mock" :model "m")
                                                  :system nil)
                                    :reason :initial))))
    (is (signalled-with "must omit header.system"
                        (lambda () (adopt-session-event event))))))

(test adopts-an-assistant-message-and-answers-it
  (let ((event (list :type :assistant/message :seq 0 :time 1 :surface-op :append
                     :data (list :turn 1 :step 1 :stream (vector)
                                 :message (assistant-text "answer")))))
    (is (eq event (adopt-session-event event)))
    (is (equalp event (snapshot-session-event event)))))

(test adopts-a-native-v4-tool-result-message
  ;; A native-v4 tool answer is its own :TOOL message, not a user message
  ;; wrapping a tool-result block; the released wrapper is migrated, never
  ;; admitted here.
  (let* ((message (list :id "m1" :role :tool :tool-call-id "call-1"
                        :content (vector (list :type :text :text "ok"))
                        :source (list :kind :tool :call-id "call-1")))
         (event (list :type :tool/result :seq 0 :time 1 :surface-op :append
                      :data (list :turn 1 :step 1 :message message))))
    (is (eq event (adopt-session-event event)))
    ;; The message must state the call it answers.
    (let ((bad (copy-tree event)))
      (setf (getf (getf (getf bad :data) :message) :tool-call-id) nil)
      (is (signalled-with "has mismatched tool call ids"
                          (lambda () (adopt-session-event bad)))))
    ;; Its source must name the same call.
    (let ((bad (copy-tree event)))
      (setf (getf (getf (getf (getf bad :data) :message) :source) :call-id) "other")
      (is (signalled-with "has mismatched tool call ids"
                          (lambda () (adopt-session-event bad)))))))

(test rejects-a-non-object-request-config-on-seed-and-restore
  (dolist (config (list nil "invalid"))
    (let ((event (request-event (list :header (list :config config) :reason :initial))))
      (is (signalled-with "lacks provider/model"
                          (lambda () (session-create "canonical" :seed (vector event)))))
      (is (signalled-with "lacks provider/model"
                          (lambda () (session-from-restore "canonical" (vector event)
                                                           (header-for "canonical") 0
                                                           :detached)))))))

(test reports-malformed-restored-envelopes-without-a-type-error
  (dolist (value (list nil 1 "invalid" (vector)))
    (is (signalled-with "invalid event envelope"
                        (lambda () (session-from-restore "canonical" (vector value)
                                                         (header-for "canonical") 0
                                                         :detached))))))

;;; ---------------------------------------------------------------------------
;;; Unknown events and opaque metadata
;;; ---------------------------------------------------------------------------

(test retains-opaque-ignorable-metadata-without-deriving-messages
  (dolist (type (list :extension/event :tool/code-dispatch :tool/code-dispatch-start))
    (let ((event (list :type type :seq 0 :time 1
                       :data (list :nested (list :retained t))
                       :ignorable t
                       :surface-op (list :opaque (vector "not" "placement"))
                       :source-event-seqs (list :opaque (vector nil t)))))
      ;; The append path is excluded because a caller states the placement as a
      ;; separate argument there, and an opaque object is not one.
      (dolist (entry (remove "append" +entry-paths+ :key #'car :test #'equal))
        (is (progn (funcall (cdr entry) (snapshot-json-value event)) t)))
      (let ((session (session-create "canonical" :seed (vector event))))
        (is (equalp event (session-at session 0 :decode nil)))
        (is (equalp (vector) (surface-manager-nodes (session-surface session))))
        (is (equalp (vector) (session-derive-messages session)))))))

(test rejects-known-log-only-metadata-even-when-ignorable
  (dolist (type (list :turn/start :assistant/attempt :request/context
                      :session/title :tool/ptc-dispatch))
    (dolist (metadata (list (list :surface-op :append) (list :source-event-seqs (vector 0))))
      (let ((event (list* :type type :seq 0 :time 1 :ignorable t
                          :data (list :turn 1 :step 1 :stream (vector))
                          metadata)))
        (dolist (entry +entry-paths+)
          (is (signalled-with "not surface-eligible"
                              (lambda () (funcall (cdr entry) event)))))))))

;;; ---------------------------------------------------------------------------
;;; Placement
;;; ---------------------------------------------------------------------------

(test requires-system-placement-and-preserves-system-data
  (let* ((session (session-create "sys-head"))
         (data (list :turn 1 :step 1
                     :message (encode-message (create-system-message "head" "fixture"))
                     :extra (list :nested t)))
         (head (session-append session :system/message data :surface-op :append))
         (next (session-append session :system/message
                               (let ((copy (copy-list data)))
                                 (setf (getf copy :message)
                                       (encode-message (create-system-message "next" "fixture")))
                                 copy)
                               :surface-op (make-replace-surface-op (event-seq head)
                                                                    (event-seq head))
                               :source-event-seqs (vector (event-seq head)))))
    (is (equalp (vector (event-seq next)) (surface-manager-nodes (session-surface session))))
    (is (equalp (vector (getf (event-data next) :message))
                (session-derive-messages session)))
    ;; A system node that states no placement is refused on every path.
    (let ((markerless (list :type :system/message :seq 0 :time 1 :data data)))
      (dolist (entry +entry-paths+)
        (is (signalled-with "requires a surfaceOp marker"
                            (lambda () (funcall (cdr entry) markerless))))))))

(test adoption-refuses-current-or-future-replacement-endpoints
  (dolist (endpoint (list 1 2))
    (let ((event (list :type :user/message :seq 1 :time 1 :data (user-text "a")
                       :surface-op (make-replace-surface-op endpoint 0))))
      (is (signalled-with "must reference earlier events"
                          (lambda () (adopt-session-event event))))
      (is (signalled-with "must reference earlier events"
                          (lambda () (snapshot-session-event event)))))))

(test adoption-validates-only-local-metadata
  ;; A replacement may name a range no surface holds, and endpoints may be
  ;; reversed: whether a log contains that range is a property of a log, and the
  ;; adoption boundary has none.
  (let ((event (list :type :user/message :seq 12 :time 1 :data (user-text "a")
                     :surface-op (make-replace-surface-op 11 4)
                     :source-event-seqs (vector 11 4))))
    (is (eq event (adopt-session-event event)))
    (is (equalp event (snapshot-session-event event)))))

;;; ---------------------------------------------------------------------------
;;; Restored events prepared without publication
;;; ---------------------------------------------------------------------------

(test prepares-owned-restored-events-without-publication
  (dolist (event-state (list :detached :shared-frozen))
    (multiple-value-bind (ctx store) (mount-store)
      (let ((created '())
            (event (request-event (list :header (list :config (list :provider "mock" :model "m"))
                                        :reason :initial))))
        (context-on ctx 'session/created (lambda (session) (push session created)))
        (let ((prepared (session-store-prepare store "canonical"
                                               (list :seed (vector event)
                                                     :meta (header-for "canonical")
                                                     :inherited-event-count 0
                                                     :event-state event-state))))
          ;; The event is adopted, not copied.
          (is (eq event (session-at prepared 0 :decode nil)))
          (is (equal (list :config (list :provider "mock" :model "m"))
                     (session-request-header prepared)))
          (is (null (session-store-get store "canonical")))
          (is (null created)))
        (is (signalled-with
             "must omit empty tools"
             (lambda () (session-store-prepare
                         store "canonical"
                         (list :seed (vector (request-event
                                              (list :header (list :config (list :provider "mock"
                                                                                :model "m")
                                                                  :tools (vector))
                                                    :reason :initial)))
                               :meta (header-for "canonical")
                               :inherited-event-count 0
                               :event-state event-state)))))
        (is (null (session-store-get store "canonical")))
        (is (null created))))))

(test does-not-publish-a-rejected-append-or-seed
  (multiple-value-bind (ctx store) (mount-store)
    (let ((created '())
          (published '()))
      (let* ((session (create-session ctx "canonical"))
             (events (session-events session 0 nil :decode nil))
             (messages (session-derive-messages session)))
        ;; The listeners come after the one legitimate creation, so anything
        ;; they see below is a rejection that leaked.
        (context-on ctx 'session/created (lambda (session) (push session created)))
        (context-on ctx 'session/event
                    (lambda (session event) (declare (ignore session)) (push event published)))
        (dolist (case (invalid-payload-cases))
          (destructuring-bind (fragment event) case
            (declare (ignore fragment))
            (is (signals-p (lambda () (session-append session (event-type event)
                                                       (event-data event)
                                                       :surface-op (event-surface-op event)))))
            (is (signals-p (lambda () (create-session ctx "invalid-seed"
                                                     (list :seed (vector event))))))
            (is (null (session-store-get store "invalid-seed")))
            (is (eql 0 (session-next-seq session)))
            (is (eq events (session-events session 0 nil :decode nil)))
            (is (equalp (vector) (surface-manager-nodes (session-surface session))))
            (is (eql 0 (surface-manager-replace-generation (session-surface session))))
            (is (equalp messages (session-derive-messages session)))
            (is (null (session-request-header session)))))
        (is (null created))
        (is (null published))))))
