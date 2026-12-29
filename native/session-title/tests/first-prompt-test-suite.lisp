;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixtures mount the composition the plugin activates in — the LLM runtime,
;;;; the session store, the projection registry, the agent loop's turn-boundary
;;;; projection, the title service, and this provider — and register one scripted
;;;; adapter, so a title is produced through the same path a deployment uses.

(in-package #:eikonal.harness.native.session-title-first-prompt-llm/tests)

(def-suite session-title-first-prompt-llm-suite
  :description "The first-prompt model provider: its metadata, its selector, and its composition.")

(in-suite session-title-first-prompt-llm-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defclass recording-adapter (llm-adapter)
  ((requests :initform '() :accessor recording-requests)))

(defmethod adapter-resolve-model ((adapter recording-adapter) provider model &optional signal)
  (declare (ignore adapter signal))
  (list :provider provider :id model :name model))

(defmethod adapter-stream ((adapter recording-adapter) options &key on-chunk)
  (push options (recording-requests adapter))
  (vector (list :type :text-delta :index 0 :text "First-message model title")
          (list :type :finish :reason (list :kind :stop))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------


(defun mount-first-prompt (ctx config)
  "Mount the native first-prompt provider over CTX, as the tree's row does."
  (host:context-mount-bundle ctx (list (make-first-prompt-service
                :context ctx
                :configuration (make-first-prompt-config (or config '())))) :provide nil))

(defun plug (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun store-of (ctx)
  (context-get ctx +sessions-service-name+))

(defun registry-of (ctx)
  (context-get ctx +session-projections-service-name+))

(defun titles-of (ctx)
  (context-get ctx +session-title-service-name+))

(defun mount-title (ctx config)
  "Mount the native title service and provide it under the consumer key.

The provider resolves the title service with CORDIS:CONTEXT-GET, so this fixture
must provide it back under +SESSION-TITLE-SERVICE-NAME+; the native title suite can
keep the instance in a table because it never looks it up by key."
  (let ((service (make-session-title-service
                  :context ctx
                  :store (store-of ctx)
                  :projections (registry-of ctx)
                  :on (listener-capability ctx)
                  :on-prepend (lambda (name handler)
                                (context-on ctx name handler :prepend t :global t))
                  :warn (let ((logger (context-logger ctx)))
                          (lambda (control &rest arguments)
                            (apply #'logger-warn logger control arguments)))
                  :configuration (make-session-title-config (or config '())))))
    (host:context-mount-bundle ctx (list service) :provide (list (cons :session-title-service
                                +session-title-service-name+)))))

(defun llm-config ()
  "The required deployment policy this provider is mounted with."
  (list :target-words 5
        :target-cjk-characters 10
        :max-input-bytes 1000
        :max-output-tokens 32
        :timeout-ms 1000
        :provider "title-route"
        :model "title-model"))

(defun title-config ()
  (list :fallback-max-words 5 :fallback-max-bytes 40 :max-title-bytes 80))

(defun harness ()
  "Mount the composition and answer (VALUES CTX ADAPTER SESSION)."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (session-projection-registry-register
     (registry-of ctx) ctx +turn-boundary-projection-definition+)
    (mount-title ctx (title-config))
    (mount-first-prompt ctx (llm-config))
    (let ((adapter (make-instance 'recording-adapter)))
      (llm-register-adapter ctx '("title-route") adapter)
      (values ctx adapter
              (session-store-create (store-of ctx) ctx "first-plugin")))))

(defun append-human (session text)
  (session-append session :user/message
                  (create-user-message (vector (list :type :text :text text))
                                       (list :kind :user))
                  :surface-op :append))

(defun append-route (session)
  (session-append session :request/header
                  (list :header (list :config (list :provider "main" :model "main-model"))
                        :reason :initial)))

(defun drive-main-request (ctx session)
  "Run one marked agent-loop request so the title service drains its work."
  (handler-case
      (llm-stream ctx
                  (mark-agent-loop-request
                   (list :provider "main" :model "main-model"
                         :messages (eikonal.harness.native.session:session-derive-messages session)
                         :session-id (session-id session))))
    (error () nil)))

(defun framed-text (options)
  "The framed user text OPTIONS carried."
  (let* ((content (getf (aref (getf options :messages) 0) :content)))
    (getf (aref content 0) :text)))

;;; ---------------------------------------------------------------------------
;;; The plugin's shape
;;; ---------------------------------------------------------------------------

(test validates-config-and-refuses-a-partial-one
  (is (string= "title-route"
               (first-prompt-config-provider
                (make-first-prompt-config (llm-config)))))
  (is (signals-p (lambda () (make-first-prompt-config (list :target-words 5))))))

;;; ---------------------------------------------------------------------------
;;; The selector
;;; ---------------------------------------------------------------------------

(test selector-proposes-only-the-first-message
  "The provider's whole policy: the first eligible message, and nothing else."
  (let* ((messages (vector (list :seq 1 :text "a")
                           (list :seq 2 :text "b")))
         (selected (session-title-first-prompt-select-messages messages)))
    (is (= 1 (length selected)))
    (is (= 1 (getf (aref selected 0) :seq)))
    (is (string= "a" (getf (aref selected 0) :text)))))

(test selector-refuses-an-empty-request
  "An impossible empty request is refused at the provider's own boundary."
  (let ((condition (signalled-condition
                    (lambda ()
                      (session-title-first-prompt-select-messages (vector))))))
    (is (typep condition 'session-title-llm-error))
    (is (search "requires one human message" (princ-to-string condition)))))

;;; ---------------------------------------------------------------------------
;;; The composition
;;; ---------------------------------------------------------------------------

(test composes-a-provider-that-titles-from-the-first-message
  "Mounting the plugin makes the composed service title the session."
  (multiple-value-bind (ctx adapter session) (harness)
    (session-append session :turn/start (list :turn 1))
    (let ((first (append-human session "first input")))
      (session-append session :step/start (list :turn 1 :step 1))
      (append-route session)
      (drive-main-request ctx session)
      (let* ((snapshot (session-title-get (titles-of ctx) session))
             (source (session-title-snapshot-source snapshot)))
        (is (= 1 (length (recording-requests adapter))))
        (is (string= "First-message model title"
                     (session-title-snapshot-title snapshot)))
        (is (equalp (vector (event-seq first))
                    (session-title-snapshot-message-seqs snapshot)))
        (is (eq :provider (session-title-source-kind source)))
        (is (string= +first-prompt-plugin-name+
                     (session-title-source-provider source)))
        (is (equal (list :provider "title-route" :model "title-model")
                   (session-title-source-model source)))))))

(test explicit-refresh-still-proposes-only-the-first-message
  "A later prompt cannot widen a first-prompt revision, refresh included."
  (multiple-value-bind (ctx adapter session) (harness)
    (session-append session :turn/start (list :turn 1))
    (let ((first (append-human session "first input")))
      (session-append session :step/start (list :turn 1 :step 1))
      (append-route session)
      (drive-main-request ctx session)
      (append-human session "second input must be ignored")
      (session-title-refresh (titles-of ctx) session)
      (is (= 2 (length (recording-requests adapter))))
      (dolist (options (recording-requests adapter))
        (let ((text (framed-text options)))
          (is (search "first input" text))
          (is (not (search "second input must be ignored" text)))))
      (is (equalp (vector (event-seq first))
                  (session-title-snapshot-message-seqs
                   (session-title-get (titles-of ctx) session)))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests session-title-first-prompt-llm-suite "Harness session-title-first-prompt-llm Common Lisp port")
