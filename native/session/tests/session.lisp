;;;; session.lisp --- appending, deriving, and the boundaries of one session

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(test exposes-one-stable-surface-view
  (let* ((session (session-create "surface-view"))
         (surface (session-surface session)))
    (is (eq surface (session-surface session)))
    (is (eql 0 (surface-manager-replace-generation surface)))
    (is (eql 0 (surface-manager-content-generation surface)))))

(test derives-message-history-from-the-event-log
  (let ((session (session-create "s1")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "hello")
    ;; A raw attempt carries a stream but no message, so it must not appear.
    (session-append session :assistant/attempt
                    (list :turn 1 :step 1
                          :stream (vector (list :type :text-chunks :time0 1 :index 0
                                                :dt (vector) :texts (vector "hi")))))
    (session-append session :assistant/message
                    (list :turn 1 :step 1 :stream (vector)
                          :message (encode-message
                                    (create-assistant-message
                                     (vector (text-block "let me check")
                                             (list :type :tool-call :id "c1" :name "echo"
                                                   :arguments "{}"))
                                     "mock" "mock")))
                    :surface-op :append)
    (session-append session :tool/result
                    (list :turn 1 :step 1 :message (encode-message (tool-text "c1" "ok")))
                    :surface-op :append)
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let ((messages (session-derive-messages session)))
      ;; A native-v4 tool answer is its own :TOOL message.
      (is (equal '(:user :assistant :tool) (map 'list #'message-role messages)))
      (is (eql 2 (length (message-content (aref messages 1)))))
      (is (eq :text (getf (aref (message-content (aref messages 2)) 0) :type)))
      (is (equal "c1" (getf (aref messages 2) :tool-call-id)))
      (is (equal "c1" (message-source-call-id (message-source (aref messages 2))))))))

(test round-trips-a-max-tokens-turn-end-reason
  (let ((session (session-create "max-tokens")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :turn/end (list :turn 1 :reason (list :kind :max-tokens)))
    (let ((turn-end (find :turn/end (session-events session 0 nil :decode nil) :key #'event-type)))
      (is (equal (list :kind :max-tokens) (getf (event-data turn-end) :reason))))))

(test round-trips-an-aborted-turn-with-its-cause
  (let ((session (session-create "aborted")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :turn/end (list :turn 1
                                            :reason (list :kind :aborted
                                                          :reason (list :kind :user))))
    (multiple-value-bind (clone present) (snapshot-json-value (session-events session 0 nil :decode nil))
      (is (not (null present)))
      (let* ((replayed (session-create "aborted-replay" :seed clone))
             (turn-end (find :turn/end (session-events replayed 0 nil :decode nil) :key #'event-type)))
        (is (equal (list :kind :aborted :reason (list :kind :user))
                   (getf (event-data turn-end) :reason)))))))

(test renders-injected-context-and-user-messages-as-plain-user-content
  (let ((session (session-create "s2")))
    (append-user session "file changed: a.ts" :plugin "watcher")
    (append-user session "focus on tests")
    (let ((messages (session-derive-messages session)))
      (is (eq :user (message-role (aref messages 0))))
      (is (equalp (vector (text-block "file changed: a.ts")) (message-content (aref messages 0))))
      (is (eq :user (message-role (aref messages 1))))
      (is (equalp (vector (text-block "focus on tests")) (message-content (aref messages 1)))))))

(test keeps-the-exact-identified-context-message
  (let* ((session (session-create "s2-raw"))
         (message (user-text "<system-reminder>Additional instructions</system-reminder>"
                             :plugin "agent-instructions")))
    (session-append session :user/message message :surface-op :append)
    (is (equalp (vector message) (session-derive-messages session)))
    (is (equal (list :kind :plugin :plugin "agent-instructions")
               (getf (event-data (session-at session 0 :decode nil)) :source)))))

(test replays-identically-from-a-seeded-log
  (let ((original (session-create "s3")))
    (session-append original :turn/start (list :turn 1))
    (append-user original "q")
    (append-assistant original "a")
    (session-append original :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let ((replayed (session-create "s3-replay" :seed (session-events original 0 nil :decode nil))))
      (is (equalp (session-derive-messages original) (session-derive-messages replayed)))
      (is (equalp (session-events original 0 nil :decode nil)
                  (subseq (session-events replayed 0 nil :decode nil) 0 (session-next-seq original))))
      (is (eql (1+ (session-next-seq original)) (session-next-seq replayed)))
      (is (eql (session-next-seq original) (session-first-live-seq replayed))))))

;;; ---------------------------------------------------------------------------
;;; The seed boundary
;;; ---------------------------------------------------------------------------

(test rejects-pre-provider-request-headers-on-seed
  (is (signalled-with "lacks provider/model"
                      (lambda () (session-create
                                  "old-header"
                                  :seed (vector (list :type :request/header :seq 0 :time 1
                                                      :data (list :header (list :config (list :model "old-model"))
                                                                  :reason :initial)))))))
  (is (signalled-with "header must be an object"
                      (lambda () (session-create
                                  "malformed-header"
                                  :seed (vector (list :type :request/header :seq 0 :time 1
                                                      :data (list :header "old-header"))))))))

(test accepts-an-unrelated-primitive-payload
  ;; A plugin event whose payload the core knows nothing about is stored as it
  ;; arrives; only the envelope and the event-local rules are checked.
  (let* ((event (list :type :plugin/event :seq 0 :time 1 :data nil))
         (session (session-create "primitive-plugin-data" :seed (vector event))))
    (is (equal event (session-at session 0 :decode nil)))))

(test validates-assistant-settlement-fields-without-replaying-streams
  (let ((header (header-for "invalid-restored-assistant-stream")))
    (dolist (data (list nil
                        (list :turn "1" :step 1 :stream (vector))
                        (list :turn -1 :step 1 :stream (vector))
                        (list :turn 1.5 :step 1 :stream (vector))
                        (list :turn 1 :step "1" :stream (vector))
                        (list :turn 1 :step -1 :stream (vector))
                        (list :turn 1 :step 1 :stream nil)))
      (is (signalled-with "invalid settlement fields"
                          (lambda () (session-from-restore
                                      "invalid-restored-assistant-stream"
                                      (vector (list :type :assistant/attempt :seq 0 :time 1
                                                    :data data))
                                      header 0 :detached))))))
  ;; A restored assistant message is adopted, not copied: the stream is left
  ;; opaque even when it disagrees with the message beside it.
  (let* ((event (list :type :assistant/message :seq 0 :time 1 :surface-op :append
                      :data (list :turn 1 :step 1
                                  :message (assistant-text "different")
                                  :stream (vector (list :type :text-chunks :time0 1
                                                        :index 0 :dt (vector)
                                                        :texts (vector "streamed"))))))
         (restored (session-from-restore "invalid-restored-assistant-stream"
                                         (vector event)
                                         (header-for "invalid-restored-assistant-stream")
                                         0 :detached)))
    (is (eq event (session-at restored 0 :decode nil)))))

(test rejects-historical-request-header-lifecycle-markers
  (dolist (reason (list :fallback :unknown nil))
    (is (signalled-with "has an invalid reason"
                        (lambda () (session-create
                                    "invalid-header-reason"
                                    :seed (vector (list :type :request/header :seq 0 :time 1
                                                        :data (list :header (list :config (list :provider "mock"
                                                                                                :model "model"))
                                                                    :reason reason))))))))
  (dolist (marker (list 1 "true"))
    (is (signalled-with "invalid startsSeries marker"
                        (lambda () (session-create
                                    "invalid-series-marker"
                                    :seed (vector (list :type :request/header :seq 0 :time 1
                                                        :data (list :header (list :config (list :provider "mock"
                                                                                                :model "model"))
                                                                    :reason :initial
                                                                    :starts-series marker)))))))))

(test rejects-a-reasoning-effort-that-is-not-a-nonempty-string
  (is (signalled-with "invalid reasoningEffort"
                      (lambda () (session-create
                                  "invalid-reasoning-effort"
                                  :seed (vector (list :type :request/header :seq 0 :time 1
                                                      :data (list :header (list :config (list :provider "mock"
                                                                                              :model "model"
                                                                                              :reasoning-effort ""))
                                                                  :reason :initial)))))))
  (is (not (null (session-create
                  "reasoning-effort"
                  :seed (vector (list :type :request/header :seq 0 :time 1
                                      :data (list :header (list :config (list :provider "mock"
                                                                              :model "model"
                                                                              :reasoning-effort "adapter-owned"))
                                                  :reason :initial))))))))

(test rejects-invalid-durable-adapter-defaults
  (dolist (defaults (list (vector)
                          (list :unknown t)
                          (list :max-tokens nil)
                          (list :reasoning-effort t)))
    (is (signalled-with "invalid adapterDefaults"
                        (lambda () (session-create
                                    "invalid-adapter-defaults"
                                    :seed (vector (list :type :request/header :seq 0 :time 1
                                                        :data (list :header
                                                                    (list :config (list :provider "mock"
                                                                                        :model "model"
                                                                                        :max-tokens 256000)
                                                                          :adapter-defaults defaults)
                                                                  :reason :initial))))))))
  (is (not (null (session-create
                  "adapter-defaults"
                  :seed (vector (list :type :request/header :seq 0 :time 1
                                      :data (list :header
                                                  (list :config (list :provider "mock" :model "model"
                                                                      :max-tokens 256000)
                                                        :adapter-defaults (list :max-tokens t))
                                                  :reason :initial))))))))

(test rejects-event-specific-malformed-message-shapes
  (let* ((user (user-text "content"))
         (tool (encode-message (tool-text "call" "result"))))
    (dolist (case (list (list "lacks an identified message"
                              (list :type :user/message :seq 0 :time 1 :surface-op :append
                                    :data nil))
                        (list "must have role \"user\""
                              (list :type :user/message :seq 0 :time 1 :surface-op :append
                                    :data (let ((copy (copy-list user)))
                                            (setf (getf copy :role) :assistant) copy)))
                        (list "has invalid source"
                              (list :type :user/message :seq 0 :time 1 :surface-op :append
                                    :data (let ((copy (copy-list user)))
                                            (setf (getf copy :source) nil) copy)))
                        (list "has invalid content"
                              (list :type :user/message :seq 0 :time 1 :surface-op :append
                                    :data (let ((copy (copy-list user)))
                                            (setf (getf copy :content) "not-an-array") copy)))
                        (list "must have model source"
                              (list :type :assistant/message :seq 0 :time 1 :surface-op :append
                                    :data (list :turn 1 :step 1
                                                :message (let ((copy (copy-list (assistant-text "c"))))
                                                           (setf (getf copy :source) (list :kind :user))
                                                           copy))))
                        (list "must have tool source"
                              (list :type :tool/result :seq 0 :time 1 :surface-op :append
                                    :data (list :turn 1 :step 1
                                                :message (let ((copy (copy-list tool)))
                                                           (setf (getf copy :source) (list :kind :user))
                                                           copy))))
                        (list "must have plugin source"
                              (list :type :system/message :seq 0 :time 1 :surface-op :append
                                    :data (list :turn 1 :step 1
                                                :message (create-message
                                                          :system (vector (text-block "p"))
                                                          (list :kind :plugin :plugin "")))))
                        ;; A released-v3 wrapper is no longer admitted: the
                        ;; native role is the only shape at this boundary.
                        (list "must have role \"tool\""
                              (list :type :tool/result :seq 0 :time 1 :surface-op :append
                                    :data (list :turn 1 :step 1
                                                :message
                                                (list :id "m1" :role :user
                                                      :content (vector (text-block "not a result"))
                                                      :source (list :kind :tool :call-id "call")))))
                        (list "has mismatched tool call ids"
                              (list :type :tool/result :seq 0 :time 1 :surface-op :append
                                    :data (list :turn 1 :step 1
                                                :message (let ((copy (copy-list tool)))
                                                           (setf (getf copy :source)
                                                                 (list :kind :tool :call-id "other"))
                                                           copy))))))
      (destructuring-bind (fragment event) case
        (is (signalled-with fragment
                            (lambda () (session-create "invalid-shape" :seed (vector event)))))))))

;;; ---------------------------------------------------------------------------
;;; Appending
;;; ---------------------------------------------------------------------------

(test rejects-non-json-serializable-event-data
  (let ((session (session-create "s5"))
        (data (list :content (vector (text-block "x")) :source (list :kind :user))))
    ;; A keyword IS JSON here (it spells its own name), so the refused symbol is
    ;; one that is not a keyword.
    (dolist (extra (list (lambda () 0) (intern "SYMBOL") 1/2))
      (is (signalled-with "non-JSON-serializable data"
                          (lambda () (session-append session :user/message
                                                     (append data (list :extra extra))
                                                     :surface-op :append)))))
    ;; A nested value and a cycle are refused too, and neither append entered
    ;; the log.
    (is (signalled-with "non-JSON-serializable data"
                        (lambda () (session-append session :user/message
                                                   (append data (list :extra (list :deep (lambda () 0))))
                                                   :surface-op :append))))
    ;; A container that holds itself.  A plist cannot hold itself without a
    ;; circular spine, which no JSON reader could walk either.
    (let ((cyclic (make-array 1)))
      (setf (aref cyclic 0) cyclic)
      (is (signalled-with "non-JSON-serializable data"
                          (lambda () (session-append session :user/message
                                                     (append data (list :extra cyclic))
                                                     :surface-op :append)))))
    (is (equalp (vector) (session-events session 0 nil :decode nil)))))

(test rejects-a-surface-eligible-append-without-a-marker
  (let ((session (session-create "s5b")))
    (session-append session :turn/start (list :turn 1))
    (is (signalled-with "requires a surfaceOp marker"
                        (lambda () (session-append session :user/message (user-text "hi")))))
    (is (eql 1 (session-next-seq session)))))

(test rejects-invalid-plain-surface-metadata-shapes
  (let ((session (session-create "append-invalid-surface-shape"))
        (data (user-text "hello")))
    (is (signalled-with "invalid surfaceOp"
                        (lambda () (session-append session :user/message data
                                                   :surface-op :invalid))))
    (is (signalled-with "invalid replace surfaceOp"
                        (lambda () (session-append session :user/message data
                                                   :surface-op (make-replace-surface-op -1 0)))))
    (is (signalled-with "non-negative safe integers"
                        (lambda () (session-append session :user/message data
                                                   :surface-op :append
                                                   :source-event-seqs (vector 0 -1)))))
    (is (equalp (vector) (session-events session 0 nil :decode nil)))))

(test rejects-surface-metadata-on-a-non-surface-append
  (let ((session (session-create "non-surface-metadata")))
    (is (signalled-with "not surface-eligible and cannot carry surfaceOp"
                        (lambda () (session-append session :turn/start (list :turn 1)
                                                   :surface-op :append))))
    (is (signalled-with "non-JSON-serializable surface metadata"
                        (lambda () (session-append session :user/message (user-text "hi")
                                                   :surface-op :append
                                                   :source-event-seqs (list (lambda () 0))))))
    (is (equalp (vector) (session-events session 0 nil :decode nil)))))

(test snapshots-the-data-a-caller-passes-to-append
  (let* ((session (session-create "append-snapshot"))
         (data (user-text "original"))
         (event (session-append session :user/message data :surface-op :append)))
    ;; Mutate the caller's object after the append: a shared reference would make
    ;; the log diverge from the value that passed validation.
    (setf (getf (aref (getf data :content) 0) :text) "HACKED")
    (setf (getf data :injected) 1)
    (let ((logged (event-data (session-at session 0 :decode nil))))
      (is (equal "original" (getf (aref (getf logged :content) 0) :text)))
      (is (not (member :injected (plist-keys-of logged)))))
    (is (equal "original" (getf (aref (getf (event-data event) :content) 0) :text)))))

;;; ---------------------------------------------------------------------------
;;; Reading the log
;;; ---------------------------------------------------------------------------

(test caches-the-full-event-snapshot-until-the-next-append
  (let ((session (session-create "events-snapshot")))
    (session-append session :turn/start (list :turn 1))
    (let ((before (session-events session 0 nil :decode nil)))
      (is (eq before (session-events session 0 nil :decode nil)))
      (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
      (let ((after (session-events session 0 nil :decode nil)))
        (is (eql 1 (length before)))
        (is (eql 2 (length after)))
        (is (not (eq after before)))
        (is (eq after (session-events session 0 nil :decode nil)))))))

(test reads-one-event-and-half-open-ranges
  (let ((session (session-create "event-reads")))
    (let ((start (session-append session :turn/start (list :turn 1)))
          (end (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))))
      (is (eq start (session-at session 0 :decode nil)))
      (is (eq end (session-at session 1 :decode nil)))
      (is (null (session-at session 2 :decode nil)))
      (let ((range (session-events session 1 2 :decode nil)))
        (is (equalp (vector end) range))
        (session-append session :turn/start (list :turn 2))
        (is (equalp (vector end) range))))))

;;; ---------------------------------------------------------------------------
;;; The derived-message cache
;;; ---------------------------------------------------------------------------

(defun scratch-derivation (session)
  "A from-scratch replay of SESSION's log, derived independently."
  (session-derive-messages
   (session-create "scratch" :seed (session-events session 0 nil :decode nil))))

(test stays-value-equal-to-a-from-scratch-replay
  (let ((session (session-create "cache-grow")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "one")
    (is (equalp (session-derive-messages session) (scratch-derivation session)))
    (append-user session "two")
    (append-assistant session "reply")
    (is (equalp (session-derive-messages session) (scratch-derivation session)))
    ;; An empty-content assistant message is on the surface but derives nothing.
    (session-append session :assistant/message
                    (list :turn 1 :step 2 :stream (vector) :message (empty-assistant)
                          :usage (list :input-tokens 1 :output-tokens 0))
                    :surface-op :append)
    (is (equalp (session-derive-messages session) (scratch-derivation session)))))

(test rebuilds-on-a-surface-replacement
  (let ((session (session-create "cache-replace")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "one")
    (append-user session "two")
    (let ((before (session-derive-messages session)))
      (is (eql 2 (length before)))
      (session-append session :user/message (user-text "summary" :plugin "compact")
                      :surface-op (make-replace-surface-op 1 2)
                      :source-event-seqs (vector 1 2))
      (is (eql 1 (length (session-derive-messages session))))
      (is (equalp (session-derive-messages session) (scratch-derivation session)))
      (is (eql 2 (length before))))))

(test answers-a-fresh-array-per-call
  (let ((session (session-create "cache-snapshot")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "one")
    (let* ((first-answer (session-derive-messages session))
           (held (aref first-answer 0)))
      (append-user session "two")
      (let ((second-answer (session-derive-messages session)))
        (is (eql 1 (length first-answer)))
        (is (eql 2 (length second-answer)))
        ;; The array is the caller's own; the messages in it are the shared,
        ;; frozen ones the log already holds.
        (is (eq held (aref second-answer 0)))
        (setf (aref first-answer 0) nil)
        (is (equalp (session-derive-messages session) (scratch-derivation session)))))))

(test projects-one-event-exactly-as-the-full-derivation-does
  (let ((session (session-create "per-event")))
    (session-append session :turn/start (list :turn 1))
    (let ((event (append-user session "hi")))
      (is (eq (session-derive-event-message session event)
              (car (last (coerce (session-derive-messages session) 'list)))))
      ;; The logged event's own content is what the projection answers, so the
      ;; durable message identity survives.
      (is (eq (getf (event-data event) :content)
              (message-content (session-derive-event-message session event)))))))

(test projects-nothing-for-events-that-produce-no-message
  (let ((session (session-create "per-event-null")))
    (session-append session :turn/start (list :turn 1))
    (let ((boundary (session-append session :step/start (list :turn 1 :step 1))))
      (is (null (session-derive-event-message session boundary))))
    (let ((empty (session-append session :assistant/message
                                 (list :turn 1 :step 1 :stream (vector)
                                       :message (empty-assistant))
                                 :surface-op :append)))
      (is (null (session-derive-event-message session empty))))))

(test caches-the-request-header-fold
  (let ((session (session-create "header-fold")))
    (session-append session :request/header
                    (list :header (list :config +config+
                                        :tools (vector (tool-schema "tool")))
                          :reason :initial))
    (let ((first-answer (session-request-header session)))
      (is (equalp (list :config +config+ :tools (vector (tool-schema "tool"))) first-answer))
      (is (eq first-answer (session-request-header session)))
      ;; A rejected append leaves the fold alone.
      (is (signalled-with
           "must omit header.system"
           (lambda () (session-append session :request/header
                                      (list :header (list :config +config+ :system "")
                                            :reason :change)))))
      (is (eq first-answer (session-request-header session)))
      (session-append session :request/header
                      (list :header (list :config +config+) :reason :change))
      (is (equal (list :config +config+) (session-request-header session)))
      (is (equalp (list :config +config+ :tools (vector (tool-schema "tool")))
                  first-answer)))))

(test rejects-empty-request-header-optionals
  (let ((session (session-create "empty-optionals")))
    (is (signalled-with "must omit empty tools"
                        (lambda () (session-append session :request/header
                                                   (list :header (list :config +config+
                                                                       :tools (vector))
                                                         :reason :initial)))))
    ;; An empty object is +EMPTY-OBJECT+ here; an absent record is NIL and is
    ;; what an omitted adapter-defaults reads as.
    (is (signalled-with "must omit empty adapterDefaults"
                        (lambda () (session-append session :request/header
                                                   (list :header (list :config +config+
                                                                       :adapter-defaults
                                                                       +empty-object+)
                                                         :reason :initial)))))
    (is (equalp (vector) (session-events session 0 nil :decode nil)))))

(test clamps-a-half-open-range-to-the-log-bounds
  ;; A reader asking for a window it has not measured is the ordinary case, and
  ;; the original's `slice' answers the events that exist — empty, when none do.
  ;; An unclamped `subseq' signalled on the same call.
  (let ((session (session-create "clamped-range")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let* ((all (session-events session 0 nil :decode nil))
           (first-event (aref all 0)))
      (is (eql 2 (length all)))
      (is (equalp (vector) (session-events session 5 nil :decode nil)))
      (is (equalp (vector) (session-events session 5 9 :decode nil)))
      (is (equalp (vector) (session-events session 1 0 :decode nil)))
      (is (equalp all (session-events session 0 99 :decode nil)))
      (is (equalp (vector first-event) (session-events session 0 1 :decode nil)))
      ;; A read that asked for more than exists did not disturb the cached
      ;; full-log snapshot.
      (is (eq all (session-events session 0 nil :decode nil))))))

(test rejects-tool-failure-metadata-that-contradicts-its-message
  (let ((session (session-create "tool-error")))
    (is (signalled-with
         "error requires message content[0] with :is-error t"
         (lambda () (session-append session :tool/result
                                    (list :turn 1 :step 1
                                          :message (encode-message (tool-text "c1" "ok"))
                                          :error (list :name "ToolError" :code "FAILED"))
                                    :surface-op :append))))
    (is (not (null (session-append session :tool/result
                                   (list :turn 1 :step 1
                                         :message (encode-message (tool-text "c1" "bad" t))
                                         :error (list :name "ToolError" :code "FAILED"))
                                   :surface-op :append))))))

;;; ---------------------------------------------------------------------------
;;; The object-first default
;;; ---------------------------------------------------------------------------

(test the-session-readers-default-to-typed-events
  "Both readers answer an object unless the caller states `:decode nil'."
  (let ((session (session-create "default-typed")))
    (session-append session :turn/start (list :turn 1))
    (let ((events (session-events session)))
      (is (plusp (length events)))
      (is (every #'session-event-p events)))
    (let ((one (session-at session 0)))
      (is (session-event-p one))
      (is (eq :turn/start (event-type one))))
    ;; The wire view is one keyword away, which is what codecs and folds ask for.
    (is (listp (aref (session-events session 0 nil :decode nil) 0)))
    (is (listp (session-at session 0 :decode nil)))))

(test inspects-a-session-and-its-most-recent-turn
  (let ((session (session-create "repl-inspect")))
    (session-append session :turn/start (list :turn 1))
    (append-user session "hello")
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let ((session-text (with-output-to-string (out)
                          (inspect-session session out 4)))
          (turn-text (with-output-to-string (out)
                       (inspect-turn session out))))
      (is (search "Session" session-text))
      (is (search "turn/start" session-text))
      (is (search "turn 1" turn-text))
      (is (search "turn/end" turn-text)))))
