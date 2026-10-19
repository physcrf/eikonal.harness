;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `packages/session/session-log-deepseek/tests/upload.spec.ts' and
;;;; `config.spec.ts'.  One fixture mounts the session store and the request-field
;;;; registry over a fresh context, and each case installs the contributing plugin
;;;; with its own configuration before preparing a request.
;;;;
;;;; Not ported:
;;;;
;;;;   `tests/invariant.spec.ts'
;;;;     It drives the companion plugin `src/invariant.ts', which registers the
;;;;     `@deepseek-ai/dsh-invariants' service.  This port does not port that
;;;;     service, and the acceptance fold validates every watermark it reads, so
;;;;     there is nothing for a companion to add.
;;;;
;;;;   `tests/feedback-composition.spec.ts'
;;;;     An end-to-end composition through the real Loader, the JSONL persistence
;;;;     backend, the feedback family, the DeepSeek adapter, and a mock LLM
;;;;     server.  It belongs to the whole composition's level rather than to this
;;;;     module's contribution, and its route assertions are the DeepSeek
;;;;     adapter's own suite.
;;;;
;;;;   Type-level cases
;;;;     `publishes raw numeric sequence fields on its external wire DTO' and
;;;;     `requires surface placement and restricts sources...' assert TypeScript
;;;;     types with `expectTypeOf'.  A plist has no compile-time shape to assert.
;;;;
;;;;   `folds only events appended after the cached acceptance scan' and
;;;;   `rejects a missing event below the captured Session length'
;;;;     Both build a duck-typed session object with a `seq' getter and an
;;;;     `eventAt' method.  The port's readers are functions over the real
;;;;     session class, so a stand-in cannot be threaded through them; the first
;;;;     case's observable half (a later fold still reaches the newest watermark)
;;;;     is covered by the incremental cases below, and the missing-event refusal
;;;;     cannot arise from a real log, whose contiguity contract every append
;;;;     keeps.

(in-package #:eikonal.harness.session.session-log-deepseek/tests)

(def-suite session-log-deepseek-suite
  :description "The incremental DeepSeek session-log contribution: the wire translation, the acceptance fold, and disposal.")

(in-suite session-log-deepseek-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting the composition
;;; ---------------------------------------------------------------------------
;;; Cordis records a startup failure on the fiber instead of signalling out of
;;; the load, so a case that means to observe one calls FIBER-AWAIT, which
;;; rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun dependencies ()
  "A fresh context with the session store and the request-field registry, and no
contributing plugin.

The registry carries no injected dependency, and the store's own plugin is loaded
before the contribution so the `sessions' service is resolvable."
  (let ((ctx (make-context)))
    (load-plugin ctx 'session-store)
    (load-plugin ctx 'deepseek-llm-api-extensions)
    ctx))

(defun mounted (&key (config '()))
  "A fresh context with both services and the contributing plugin installed."
  (let ((ctx (dependencies)))
    (load-plugin ctx 'session-log-deepseek config)
    ctx))

(defun store-of (ctx)
  "The session store CTX provides."
  (context-get ctx +sessions-service-name+))

(defun create (ctx id &optional options)
  "Create a session named ID through CTX's store, owned by CTX's fiber."
  (session-store-create (store-of ctx) ctx id options))

(defun wire-field (object name)
  "The wire value NAME holds in one string-keyed OBJECT, or NIL."
  (api-extension-field object name))

(defun log-field (prepared)
  "The `dsh_session_log' field PREPARED carries, or NIL when it contributes none."
  (api-extension-field (api-extensions-fields prepared) +session-log-field-name+))

(defun request (&key session-id (body '()) signal)
  "One base request, carrying SESSION-ID and SIGNAL only when given."
  (let ((request (list :body body)))
    (when session-id (setf request (append request (list :session-id session-id))))
    (when signal (setf request (append request (list :signal signal))))
    request))

(defun signalled (thunk)
  "The condition THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun text-block (text)
  "One text content block holding TEXT."
  (list :type :text :text text))

(defun user-message (text)
  "A user-role message holding TEXT."
  (create-user-message (vector (text-block text)) (list :kind :user)))

(defun events-of (log)
  "The wire events one `dsh_session_log' field LOG carries, as a vector."
  (wire-field log "events"))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(test defaults-the-contribution-on-and-honors-an-explicit-override
  (dolist (case (list (list '() t "default-on")
                      (list '(:enabled t) t "explicit-on")
                      (list '(:enabled nil) nil "explicit-off")))
    (destructuring-bind (config expected id) case
      (let* ((ctx (mounted :config config))
             (session (create ctx id)))
        (session-append session :turn/start (list :turn 1))
        (let* ((prepared (api-extensions-prepare ctx (request :session-id (session-id session))))
               (field (log-field prepared)))
          (is (eq expected (not (null field)))
              (format nil "~a should contribute=~a" id expected)))))))

;;; ---------------------------------------------------------------------------
;;; The wire translation
;;; ---------------------------------------------------------------------------

(test translates-logical-brands-and-is-seeded-into-the-raw-upload-dto
  (let* ((ctx (mounted))
         (seed (vector (list :type :user/message :seq 0 :time 1
                             :data (user-message "first")
                             :ignorable t
                             :surface-op :append)
                       (list :type :user/message :seq 1 :time 2
                             :data (user-message "replacement")
                             :source-event-seqs (vector 0)
                             :surface-op (make-replace-surface-op 0 0))))
         (session (create ctx "wire-child"
                          (list :seed seed
                                :inherited-event-count 2
                                :meta (list :cwd "/wire-workspace"
                                            :parent-session "wire-parent"
                                            :is-seeded t
                                            :origin :subagent
                                            :delegation-depth 1
                                            :agent-preset "minimal"))))
         (log (log-field (api-extensions-prepare ctx (request :session-id (session-id session)))))
         (header (wire-field log "session"))
         (events (events-of log)))
    (is (equal +session-format-version+ (wire-field header "version")))
    (is (equal "wire-child" (wire-field header "id")))
    (is (equal "/wire-workspace" (wire-field header "cwd")))
    (is (equal "wire-parent" (wire-field header "parentSession")))
    (is (= 2 (wire-field header "seedLength")))
    (is (equal "subagent" (wire-field header "origin")))
    (is (= 1 (wire-field header "delegationDepth")))
    (is (equal "minimal" (wire-field header "agentPreset")))
    ;; The seeded boolean is replaced by the inherited prefix length, never sent.
    (is (null (wire-field header "isSeeded")))
    (is (numberp (wire-field log "afterSeq")))
    (is (numberp (wire-field log "throughSeq")))
    (let ((first (aref events 0))
          (second (aref events 1)))
      (is (= 0 (wire-field first "seq")))
      (is (eq t (wire-field first "ignorable")))
      (is (equal "append" (wire-field first "surfaceOp")))
      (is (null (wire-field first "sourceEventSeqs")))
      (is (= 1 (wire-field second "seq")))
      (is (equalp (vector 0) (wire-field second "sourceEventSeqs")))
      (is (equal (list "op" "replace" "startSeq" 0 "endSeq" 0)
                 (wire-field second "surfaceOp"))))))

(test translates-ignorable-and-surface-event-envelopes-to-raw-wire-values
  (let* ((ctx (mounted))
         (seed (vector (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
                       (list :type :user/message :seq 1 :time 2
                             :data (user-message "first")
                             :ignorable t
                             :source-event-seqs (vector 0)
                             :surface-op :append)
                       (list :type :user/message :seq 2 :time 3
                             :data (user-message "replacement")
                             :source-event-seqs (vector 1)
                             :surface-op (make-replace-surface-op 1 1))))
         (session (create ctx "wire-events" (list :seed seed)))
         (log (log-field (api-extensions-prepare ctx (request :session-id (session-id session)))))
         (events (events-of log)))
    (let ((log-only (aref events 0))
          (appended (aref events 1))
          (replaced (aref events 2)))
      ;; A recognized log-only event carries neither marker.
      (is (null (wire-field log-only "surfaceOp")))
      (is (null (wire-field log-only "sourceEventSeqs")))
      (is (equal "turn/start" (wire-field log-only "type")))
      (is (equal "user/message" (wire-field appended "type")))
      (is (eq t (wire-field appended "ignorable")))
      (is (equalp (vector 0) (wire-field appended "sourceEventSeqs")))
      (is (equal "append" (wire-field appended "surfaceOp")))
      (is (equalp (vector 1) (wire-field replaced "sourceEventSeqs")))
      (is (equal (list "op" "replace" "startSeq" 1 "endSeq" 1)
                 (wire-field replaced "surfaceOp"))))))

(test uploads-unknown-ignorable-events-without-interpreting-their-metadata
  (dolist (type (list :extension/event :tool/code-dispatch :tool/code-dispatch-start))
    (dolist (metadata (list '()
                            (list :surface-op 'null)
                            (list :source-event-seqs 'null)
                            (list :surface-op (list :opaque (vector "retained"))
                                  :source-event-seqs (list :opaque (vector 'null)))))
      (let* ((ctx (mounted))
             (event (append (list :type type :seq 0 :time 1
                                  :data (list :nested (vector 'null t))
                                  :ignorable t)
                            metadata))
             (session (create ctx "wire-opaque" (list :seed (vector event))))
             (log (log-field (api-extensions-prepare ctx (request :session-id (session-id session)))))
             (wire (aref (events-of log) 0)))
        (is (equal (string-downcase (symbol-name type)) (wire-field wire "type")))
        (is (eq t (wire-field wire "ignorable")))
        ;; The opaque metadata is passed through exactly as the seed stated it.
        (is (equalp (getf metadata :surface-op) (wire-field wire "surfaceOp")))
        (is (equalp (getf metadata :source-event-seqs)
                   (wire-field wire "sourceEventSeqs")))))))

(test uploads-assistant-metadata-only-through-its-embedded-stream
  (let* ((ctx (mounted))
         (session (create ctx "wire-assistant"))
         (assistant (session-append
                     session :assistant/message
                     (list :turn 1 :step 1
                           :message (create-assistant-message
                                     (vector (text-block "Answer"))
                                     "deepseek-official" "deepseek-v4-flash")
                           :stream (vector))
                     :surface-op :append))
         (log (log-field (api-extensions-prepare ctx (request :session-id (session-id session)))))
         (events (events-of log)))
    (is (= 1 (length events)))
    (let ((wire (aref events 0)))
      (is (equal "assistant/message" (wire-field wire "type")))
      (is (= (event-seq assistant) (wire-field wire "seq")))
      (is (equal (event-time assistant) (wire-field wire "time")))
      (is (equalp (event-data assistant) (wire-field wire "data")))
      (is (equal "append" (wire-field wire "surfaceOp")))
      ;; An assistant message embeds its provider metadata in `data', and the
      ;; wire form has no source citation member for it.
      (is (null (wire-field wire "sourceEventSeqs"))))))

(test refuses-known-log-only-metadata-before-uploading
  (dolist (type (list :turn/start :assistant/attempt :request/context :tool/ptc-dispatch))
    (dolist (metadata (list (list :surface-op :append)
                            (list :source-event-seqs (vector 0))))
      (let* ((ctx (mounted))
             (event (append (list :type type :seq 0 :time 1
                                  :data (list :turn 1 :step 1 :stream (vector))
                                  :ignorable t)
                            metadata))
             (condition (signalled (lambda () (create ctx "wire-invalid" (list :seed (vector event)))))))
        (is (not (null condition)) (format nil "~a ~a should be refused" type metadata))
        (is (search "not surface-eligible" (princ-to-string condition)))))))

;;; ---------------------------------------------------------------------------
;;; Incremental acceptance
;;; ---------------------------------------------------------------------------

(test uploads-the-first-prefix-records-acceptance-then-sends-only-the-suffix
  (let* ((ctx (mounted))
         (session (create ctx "incremental")))
    (session-append session :turn/start (list :turn 1))
    (session-append session :step/start (list :turn 1 :step 1))
    (let* ((first (api-extensions-prepare ctx (request :session-id (session-id session))))
           (log (log-field first)))
      (is (= +session-format-version+ (wire-field log "sessionFormatVersion")))
      (is (= -1 (wire-field log "afterSeq")))
      (is (= 1 (wire-field log "throughSeq")))
      (is (= 2 (length (events-of log))))
      (funcall (api-extensions-accept first))
      (is (= 1 (accepted-through session)))
      (is (equal (list :session-id (session-id session)
                       :session-format-version +session-format-version+
                       :through-seq 1)
                 (event-data (session-at session (1- (session-next-seq session)))))))
    (session-append session :step/end (list :turn 1 :step 1))
    (let* ((second (api-extensions-prepare ctx (request :session-id (session-id session))))
           (log (log-field second))
           (events (events-of log)))
      (is (= 1 (wire-field log "afterSeq")))
      (is (= 3 (wire-field log "throughSeq")))
      (is (= 2 (length events)))
      (is (equal "session-log-deepseek/delivery-accepted" (wire-field (aref events 0) "type")))
      (is (= 2 (wire-field (aref events 0) "seq"))))))

(test takes-the-maximum-watermark-when-acceptances-settle-out-of-order
  (let* ((ctx (mounted))
         (session (create ctx "concurrent")))
    (session-append session :turn/start (list :turn 1))
    (let ((earlier (api-extensions-prepare ctx (request :session-id (session-id session)))))
      (session-append session :step/start (list :turn 1 :step 1))
      (let ((later (api-extensions-prepare ctx (request :session-id (session-id session)))))
        (funcall (api-extensions-accept later))
        (funcall (api-extensions-accept earlier))
        (is (= 1 (accepted-through session)))))))

(test reconstructs-a-persisted-cursor-and-ignores-an-inherited-watermark-in-a-fork
  (let* ((first (mounted))
         (session (create first "parent")))
    (session-append session :turn/start (list :turn 1))
    (let ((prepared (api-extensions-prepare first (request :session-id (session-id session)))))
      (funcall (api-extensions-accept prepared)))
    (let* ((seed (session-events session))
           (second (mounted))
           (resumed (create second "parent" (list :seed seed))))
      (is (= 0 (accepted-through resumed)))
      (let* ((prepared (api-extensions-prepare second (request :session-id (session-id resumed)))))
        (is (= 0 (wire-field (log-field prepared) "afterSeq"))))
      (let* ((third (mounted))
             (fork (create third "child"
                           (list :seed seed
                                 :inherited-event-count (length seed)
                                 :meta (list :parent-session "parent" :is-seeded t))))
             (prepared (api-extensions-prepare third (request :session-id (session-id fork)))))
        ;; The inherited parent watermark names another session, so it is inert.
        (is (= -1 (accepted-through fork)))
        (is (= -1 (wire-field (log-field prepared) "afterSeq")))
        (is (= (1- (session-next-seq fork)) (wire-field (log-field prepared) "throughSeq")))))))

(test omits-the-field-for-direct-or-stale-requests-and-sends-the-marker-next
  (let* ((ctx (mounted))
         (session (create ctx "edges")))
    (is (null (log-field (api-extensions-prepare ctx (request)))))
    (is (null (log-field (api-extensions-prepare ctx (request :session-id "missing")))))
    (is (null (log-field (api-extensions-prepare ctx (request :session-id (session-id session))))))
    (session-append session :turn/start (list :turn 1))
    (let ((first (api-extensions-prepare ctx (request :session-id (session-id session)))))
      (funcall (api-extensions-accept first)))
    (let* ((current (api-extensions-prepare ctx (request :session-id (session-id session))))
           (log (log-field current))
           (events (events-of log)))
      (is (= 0 (wire-field log "afterSeq")))
      (is (= 1 (wire-field log "throughSeq")))
      (is (= 1 (length events)))
      (is (equal "session-log-deepseek/delivery-accepted" (wire-field (aref events 0) "type"))))))

(test contributes-complete-events-without-reading-request-messages
  (let* ((ctx (mounted))
         (session (create ctx "direct-events")))
    (session-append session :turn/start (list :turn 1))
    (let* ((prepared (api-extensions-prepare ctx (request :session-id (session-id session)
                                                          :body '())))
           (events (events-of (log-field prepared)))
           (source (session-events session)))
      (is (= (length source) (length events)))
      (is (equal (event-seq (aref source 0)) (wire-field (aref events 0) "seq")))
      (is (equalp (event-data (aref source 0)) (wire-field (aref events 0) "data"))))))

;;; ---------------------------------------------------------------------------
;;; Reading a persisted watermark
;;; ---------------------------------------------------------------------------

(test ignores-another-format-generation-before-interpreting-its-sequence
  (let* ((id "migrated-generation")
         (seed (vector (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
                       ;; No generation states v0, which is not this header's.
                       (list :type :session-log-deepseek/delivery-accepted :seq 1 :time 2
                             :data (list :session-id id :through-seq 99))
                       (list :type :step/start :seq 2 :time 3 :data (list :turn 1 :step 1))
                       (list :type :session-log-deepseek/delivery-accepted :seq 3 :time 4
                             :data (list :session-id id :through-seq 2
                                         :session-format-version +session-format-version+))))
         (session (session-create id :seed seed)))
    (is (= 2 (accepted-through session)))))

(test rejects-a-malformed-acceptance-format-version
  (dolist (version (list -1 0.5))
    (let* ((id "malformed-format")
           (seed (vector (list :type :session-log-deepseek/delivery-accepted :seq 0 :time 1
                               :data (list :session-id id :through-seq 0
                                           :session-format-version version))))
           (session (session-create id :seed seed)))
      (let ((condition (signalled (lambda () (accepted-through session)))))
        (is (typep condition 'malformed-acceptance-format-version-error))
        (is (search "malformed acceptance format version" (princ-to-string condition)))))))

(test rejects-a-negative-persisted-acceptance-watermark-before-comparing-it
  (let* ((id "negative-watermark")
         (seed (vector (list :type :session-log-deepseek/delivery-accepted :seq 0 :time 1
                             :data (list :session-id id :through-seq -1
                                         :session-format-version +session-format-version+))))
         (session (session-create id :seed seed)))
    (let ((condition (signalled (lambda () (accepted-through session)))))
      (is (typep condition 'malformed-acceptance-watermark-error))
      (is (search "malformed acceptance watermark" (princ-to-string condition))))))

(test fails-closed-on-a-watermark-that-does-not-identify-an-earlier-event
  (let* ((id "malformed")
         (seed (vector (list :type :session-log-deepseek/delivery-accepted :seq 0 :time 1
                             :data (list :session-id id :through-seq 0
                                         :session-format-version +session-format-version+))))
         (session (session-create id :seed seed)))
    (let ((condition (signalled (lambda () (accepted-through session)))))
      (is (typep condition 'malformed-acceptance-watermark-error))
      (is (search "malformed acceptance watermark" (princ-to-string condition))))))

;;; ---------------------------------------------------------------------------
;;; Lifecycle and metadata
;;; ---------------------------------------------------------------------------

(test withdraws-its-request-field-when-the-contributing-plugin-reloads
  (let* ((ctx (dependencies))
         (session (create ctx "hmr")))
    (session-append session :turn/start (list :turn 1))
    (let ((fiber (load-plugin ctx 'session-log-deepseek)))
      (is (not (null (log-field (api-extensions-prepare ctx (request :session-id (session-id session)))))))
      (fiber-dispose fiber)
      (is (null (log-field (api-extensions-prepare ctx (request :session-id (session-id session)))))))))

(test keeps-its-name-inject-list-and-callback-in-the-plugin-spec
  (let ((spec (find-plugin-by-name "session-log-deepseek")))
    (is (equal "session-log-deepseek" (plugin-spec-name spec)))
    (is (equal "session-log-deepseek"
               (string-downcase (string +session-log-deepseek-name+))))
    (is (equal +session-log-deepseek-inject+ (plugin-spec-inject spec)))
    (is (functionp (plugin-spec-callback spec)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'session-log-deepseek-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness session-log DeepSeek suite Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness session-log DeepSeek test suite failed."))
    passed))