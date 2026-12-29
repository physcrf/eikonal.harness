;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixtures mount the composition every case drives — the LLM runtime, the
;;;; session store, the projection registry, the agent loop's turn-boundary
;;;; projection, and the title service — because `session/event' is a store
;;;; publication and automatic work drains at a marked model request, so a
;;;; detached session would never reach either listener.
;;;;
;;;; Where the original awaits a microtask (`await settleTitles()'), this port has
;;;; no event loop: the same end state is reached by the synchronous drain the
;;;; service runs at the model request, which DRIVE-MAIN-REQUEST performs.
;;;;
;;;; The title service is mounted as the tree's row mounts it: the native host's
;;;; NATIVE-CONTEXT-PLUGIN constructs it from the instances HOST-SERVICE resolves
;;;; and provides nothing back (`:provide nil').  The fixture therefore remembers
;;;; the instance it constructed — there is no context key to read it back — and
;;;; hands the constructor the two listener capabilities and the warning sink a
;;;; plugin used to read from its context.

(in-package #:eikonal.harness.native.session-title/tests)

(def-suite session-title-suite
  :description "Session titles: normalization, the durable projections, the fallback, rename, and provider lifecycle.")

(in-suite session-title-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded."
  (deep-equal-json a b))

(defun field (object key)
  "KEY's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object key))

(defun %entry-tail (plist key)
  "The cons whose car is KEY in PLIST, or NIL when PLIST states none."
  (loop for cell on plist by #'cddr
        when (equal key (car cell)) return cell))

(defun matches (actual expected)
  "Whether ACTUAL holds every entry EXPECTED states, recursively."
  (cond ((and (vectorp expected) (vectorp actual))
         (and (= (length actual) (length expected))
              (loop for index from 0 below (length expected)
                    always (matches (aref actual index) (aref expected index)))))
        ((and (consp expected) (consp actual))
         (loop for (key value) on expected by #'cddr
               for tail = (%entry-tail actual key)
               always (and tail (matches (second tail) value))))
        (t (deep-equal-json actual expected))))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into *WARNINGS*.

The host logger service owns one sink and a child context shares it; replacing
the sink also resets the observation, so each test reads only its own lines."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mint (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defvar *title-services* (make-hash-table :test #'eq)
  "The native title service mounted per context.

A `:provide nil' mount publishes nothing to the tree, so the fixture that
constructed the instance is what remembers it; the table is keyed by the context,
which is what a deployment root would be.")

(defun titles-of (ctx)
  "The title service mounted over CTX."
  (gethash ctx *title-services*))

(defun plug (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun store-of (ctx)
  "CTX's session store, read the way a hosted composition reads it."
  (host-service ctx +sessions-service-name+))

(defun registry-of (ctx)
  "CTX's projection registry, read the way a hosted composition reads it."
  (host-service ctx +session-projections-service-name+))

(defun prepend-listener-capability (ctx)
  "A listener capability for the one listener that must run outermost.

The native host's LISTENER-CAPABILITY is the ordinary contract; the title
service takes this second capability for the `llm/stream' drain, which must run
before the adapter and must see every marked request whichever context dispatches
it — the original plugin's `:global t :prepend t'."
  (lambda (name handler)
    (context-on ctx name handler :prepend t :global t)))

(defun warn-capability (ctx)
  "A function (CONTROL &REST ARGS) logging at WARN through CTX's logger.

The service names no cordis logger: this is the host's warning sink, exactly as
LISTENER-CAPABILITY is the host's listener sink."
  (let ((logger (context-logger ctx)))
    (lambda (control &rest arguments)
      (apply #'logger-warn logger control arguments))))

(defun mount-session-title (ctx config)
  "Construct and mount the native title service over CTX's store and registry.

The two service instances arrive through HOST-SERVICE, which asks CTX and then its
root, so the same helper covers a deployment mount and a preset's scope.  The
bridge mounts the constructed instance with `:provide nil' and answers its fiber,
whose disposal runs the service's DEACTIVATE."
  (let ((service (make-session-title-service
                  :context ctx
                  :store (store-of ctx)
                  :projections (registry-of ctx)
                  :on (listener-capability ctx)
                  :on-prepend (prepend-listener-capability ctx)
                  :warn (warn-capability ctx)
                  :configuration (make-session-title-config (or config '())))))
    (setf (gethash ctx *title-services*) service)
    (let ((fiber (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list service) :provide nil))))
      (when (eq :failed (fiber-state fiber))
        (fiber-await fiber))
      fiber)))

(defun default-config ()
  "The one deployment configuration every case uses unless it states its own."
  (list :fallback-max-words 5 :fallback-max-bytes 40 :max-title-bytes 80))

(defun harness (&key config (turn-boundary t) (with-llm t) id)
  "Mount the composition and answer (VALUES CTX SESSION)."
  (let ((ctx (make-context)))
    (when with-llm (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (when turn-boundary
      (session-projection-registry-register
       (registry-of ctx) ctx +turn-boundary-projection-definition+))
    (mount-session-title ctx (or config (default-config)))
    (values ctx (session-store-create (store-of ctx) ctx (or id (mint "title"))))))

;;; ---------------------------------------------------------------------------
;;; Messages, routes, and the drain point
;;; ---------------------------------------------------------------------------

(defun user-message (text)
  "One identified user-sourced message holding TEXT."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :user)))

(defun plugin-message (text)
  "One identified plugin-sourced message holding TEXT."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :plugin :plugin "seed")))

(defun reasoning-message ()
  "One user-sourced message holding only a reasoning block."
  (create-user-message (vector (list :type :reasoning :text "not visible text"))
                       (list :kind :user)))

(defun append-human (session text)
  "Append one surface user message holding TEXT and answer its event."
  (session-append session :user/message (user-message text) :surface-op :append))

(defun append-route (session &key (reason :initial)
                                 (provider "main-route") (model "chat-model"))
  "Append one logged request header for the route the drain will match."
  (session-append session :request/header
                  (list :header (list :config (list :provider provider :model model))
                        :reason reason)))

(defun append-step (session turn step)
  "Append one step start, which opens the boundary automatic work waits for."
  (session-append session :step/start (list :turn turn :step step)))

(defun drive-main-request (ctx session &key (provider "main-route") (model "chat-model"))
  "Run one marked agent-loop request through the LLM stream.

The title drain is a prepended listener, so it runs before the (absent) adapter;
the adapter's own failure is contained here because it is not what the cases test."
  (handler-case
      (llm-stream ctx
                  (mark-agent-loop-request
                   (list :provider provider
                         :model model
                         :messages (session-derive-messages session)
                         :session-id (session-id session))))
    (error () nil)))

(defun title-events (session)
  "SESSION's `session/title' events, in log order."
  (remove-if-not (lambda (event) (eq :session/title (event-type event)))
                 (coerce (session-events session 0 nil :decode nil) 'list)))

(defun title-unit-state (ctx session)
  "The `title' host state the registry holds for SESSION."
  (session-projection-registry-state-of (registry-of ctx) session
                                        +title-projection-key+))

(defun title-input-state (ctx session)
  "The `titleInput' host state the registry holds for SESSION."
  (session-projection-registry-state-of (registry-of ctx) session
                                        +title-input-projection-key+))

(defun client-title (ctx session)
  "The `title' client view in SESSION's snapshot, or NIL."
  (field (getf (session-projection-registry-snapshot (registry-of ctx) session)
               :values)
         "title"))

;;; ---------------------------------------------------------------------------
;;; Normalization
;;; ---------------------------------------------------------------------------

(test normalization-removes-controls-and-applies-caps
  "Terminal controls go, whitespace collapses, and both caps are enforced."
  (is (string= "Hello brave new world"
               (normalize-session-title
                (format nil "~c]0;stolen~c  Hello~c brave~%new world  "
                        (code-char 27) (code-char 7) #\Tab)
                80)))
  (is (string= "one two three" (fallback-session-title "one two three four" 3 80)))
  (is (string= (format nil "~c~c" (code-char #x4f60) (code-char #x597d))
               (fallback-session-title
                (format nil "~c~c~c~c" (code-char #x4f60) (code-char #x597d)
                        (code-char #x4e16) (code-char #x754c))
                5 7)))
  (is (= 4 (length (sb-ext:string-to-octets
                    (fallback-session-title
                     (format nil "~c~c" (code-char #x1f600) (code-char #x1f600))
                     5 5)
                    :external-format :utf-8)))))

(test normalization-refuses-non-positive-and-fractional-limits
  "Both public entry points refuse a limit that is not a positive integer."
  (is (signalled-with "maxBytes must be a positive integer"
                      (lambda () (truncate-title-utf8 "title" 0))))
  (is (signalled-with "maxWords must be a positive integer"
                      (lambda () (fallback-session-title "title" 1.5 10)))))

;;; ---------------------------------------------------------------------------
;;; The fallback and eligibility
;;; ---------------------------------------------------------------------------

(test refresh-materializes-the-fallback-after-the-first-eligible-message
  "The first eligible human message yields the deterministic fallback."
  (multiple-value-bind (ctx session) (harness :turn-boundary nil)
    (session-append session :turn/start (list :turn 1))
    (let ((message (append-human session
                                 (format nil "  Build~%log-backed session titles please  "))))
      (is (null (session-title-get (titles-of ctx) session)))
      (let ((snapshot (session-title-refresh (titles-of ctx) session))
            (event (first (title-events session))))
        (is (same "Build log-backed session titles please"
                  (session-title-snapshot-title snapshot)))
        (is (equalp (vector (event-seq message))
                    (session-title-snapshot-message-seqs snapshot)))
        (is (eq :fallback (session-title-source-kind
                           (session-title-snapshot-source snapshot))))
        (is (eq :session/title (event-type event)))
        (is (= (event-seq event) (session-title-snapshot-event-seq snapshot)))
        (is (= 1 (length (title-events session))))
        (is (string= "Build log-backed session titles please"
                     (title-unit-state ctx session)))
        (is (string= "Build log-backed session titles please"
                     (client-title ctx session)))
        (is (= 1 (length (session-derive-messages session))))))))

(test fallback-comes-from-the-direct-prompt-not-injected-context
  "A plugin-sourced message is ineligible, so the fallback reads the human text."
  (multiple-value-bind (ctx session) (harness)
    (session-append session :user/message (plugin-message "Referenced session snapshot")
                    :surface-op :append)
    (append-human session "Explain this referenced session")
    (is (string= "Explain this referenced session"
                 (session-title-snapshot-title
                  (session-title-refresh (titles-of ctx) session))))))

(test fallback-waits-through-ineligible-messages-then-keeps-the-first
  "Synthetic, non-text, and blank messages neither title nor retitle."
  (multiple-value-bind (ctx session) (harness)
    (session-append session :turn/start (list :turn 1))
    (session-append session :user/message (plugin-message "plugin text") :surface-op :append)
    (session-append session :user/message (reasoning-message) :surface-op :append)
    (session-append session :user/message
                    (user-message (format nil " ~% ~c " #\Tab))
                    :surface-op :append)
    (is (null (session-title-refresh (titles-of ctx) session)))
    (let ((eligible (append-human session "first real prompt")))
      (let ((first (session-title-refresh (titles-of ctx) session)))
        (is (equalp (vector (event-seq eligible))
                    (session-title-snapshot-message-seqs first)))
        (append-human session "later prompt")
        (is (same first (session-title-get (titles-of ctx) session)))
        (is (= 1 (length (title-events session))))))))

(test fold-selects-the-latest-title-event
  "The pure fold reads the last `session/title' event and copies its source."
  (let* ((events (list (list :type :session/title :seq 1 :time 100
                             :data (list :title "Earlier"
                                         :message-seqs (vector 1)
                                         :source (list :kind :fallback)))
                       (list :type :session/title :seq 4 :time 200
                             :data (list :title "Later"
                                         :message-seqs (vector 1 4)
                                         :source (list :kind :provider
                                                       :provider "test-provider"
                                                       :model (list :provider "mock"
                                                                    :model "title-model"))))))
         (snapshot (fold-session-title events)))
    (is (session-title-snapshot-p snapshot))
    (is (string= "Later" (session-title-snapshot-title snapshot)))
    (is (equalp (vector 1 4) (session-title-snapshot-message-seqs snapshot)))
    (is (eq :provider (session-title-source-kind
                       (session-title-snapshot-source snapshot))))
    (is (string= "test-provider" (session-title-source-provider
                                  (session-title-snapshot-source snapshot))))
    (is (same (list :provider "mock" :model "title-model")
              (session-title-source-model (session-title-snapshot-source snapshot))))
    (is (= 4 (session-title-snapshot-event-seq snapshot)))
    (is (= 200 (session-title-snapshot-updated-at snapshot)))))

(test fold-of-an-empty-or-titleless-log-is-nil
  "An empty log and a log without a title both fold to nothing."
  (is (null (fold-session-title '())))
  (multiple-value-bind (ctx session) (harness)
    (declare (ignore ctx))
    (session-append session :turn/start (list :turn 1))
    (is (null (fold-session-title (session-events session 0 nil :decode nil))))))

;;; ---------------------------------------------------------------------------
;;; Projections
;;; ---------------------------------------------------------------------------

(test both-units-register-with-their-stated-versions
  "The client-visible string unit and the host-only aggregate are both served."
  (multiple-value-bind (ctx session) (harness)
    (is (eq 'null (title-unit-state ctx session)))
    (is (same (list :first 'null :count 0 :last-seq 'null)
              (title-input-state ctx session)))
    (session-append session :turn/start (list :turn 1))
    (let ((message (append-human session "Aggregate this message")))
      (let ((state (title-input-state ctx session)))
        (is (equalp (vector (event-seq message)) (vector (getf (getf state :first) :seq))))
        (is (same "Aggregate this message" (getf (getf state :first) :text)))
        (is (= 1 (getf state :count)))
        (is (= (event-seq message) (getf state :last-seq)))))
    (append-human session "And this one")
    (is (= 2 (getf (title-input-state ctx session) :count)))))

(test title-state-schema-refuses-an-unpaired-aggregate
  "The cross-field rule is a schema transform, as zod's `.superRefine' is."
  (is (signals-p (lambda ()
                   (funcall +title-input-state-schema+
                            (list :first 'null :count 1 :last-seq 3)))))
  (is (not (signals-p (lambda ()
                        (funcall +title-input-state-schema+
                                 (list :first 'null :count 0 :last-seq 'null)))))))

(test resolve-config-refuses-each-bad-limit
  "The deployment configuration is validated with the original's own sentences."
  (is (signals-p (lambda () (resolve-session-title-config nil))))
  (is (signalled-with "fallbackMaxWords must be a positive integer"
                      (lambda () (resolve-session-title-config
                                  (list :fallback-max-words 0
                                        :fallback-max-bytes 10
                                        :max-title-bytes 20)))))
  (is (signalled-with "fallbackMaxBytes must not exceed maxTitleBytes"
                      (lambda () (resolve-session-title-config
                                  (list :fallback-max-words 1
                                        :fallback-max-bytes 30
                                        :max-title-bytes 20))))))

(test config-object-requires-the-three-limits
  (let ((config (make-session-title-config (default-config))))
    (is (= 5 (session-title-config-fallback-max-words config)))
    (is (= 40 (session-title-config-fallback-max-bytes config)))
    (is (= 80 (session-title-config-max-title-bytes config))))
  (is (signals-p (lambda ()
                   (make-session-title-config
                    (list :fallback-max-words 5))))))

;;; ---------------------------------------------------------------------------
;;; Rename
;;; ---------------------------------------------------------------------------

(test rename-accepts-normalized-text-and-pins
  "An explicit rename normalizes, records the user source, and stops automation."
  (multiple-value-bind (ctx session) (harness)
    (let* ((service (titles-of ctx))
           (provider (make-session-title-provider
                      :id "pinned"
                      :automatic :all-prompts
                      :generate (lambda (request)
                                  (list :title "Automatic"
                                        :message-seqs
                                        (vector (getf (aref (getf request :messages) 0) :seq)))))))
      (session-title-register service provider)
      (let ((snapshot (session-title-rename
                       service session
                       (format nil "~c[31m  My   own title  " (code-char 27)))))
        (is (string= "My own title" (session-title-snapshot-title snapshot)))
        (is (eq :user (session-title-source-kind
                       (session-title-snapshot-source snapshot))))
        (is (equalp #() (session-title-snapshot-message-seqs snapshot))))
      (session-append session :turn/start (list :turn 1))
      (append-human session "A later prompt")
      (append-step session 1 1)
      (append-route session :reason :change)
      (drive-main-request ctx session)
      (is (string= "My own title" (session-title-snapshot-title
                                   (session-title-get service session))))
      (is (= 1 (length (title-events session))))
      ;; Refresh is the deliberate unpin: the provider runs over the messages.
      (let ((refreshed (session-title-refresh service session)))
        (is (string= "Automatic" (session-title-snapshot-title refreshed)))
        (is (eq :provider (session-title-source-kind
                           (session-title-snapshot-source refreshed))))))))

(test rename-refuses-an-empty-title
  "A title that normalizes to nothing is the one refusal that blames its input."
  (multiple-value-bind (ctx session) (harness)
    (let ((condition (signalled-condition
                      (lambda () (session-title-rename
                                  (titles-of ctx) session
                                  (format nil " ~c " #\Tab))))))
      (is (typep condition 'session-title-invalid-error))
      (is (eq :session-title-invalid (session-title-error-code condition)))
      (is (string= "session title must contain visible characters"
                   (princ-to-string condition))))))

(test rename-refuses-a-session-that-is-not-live
  "The exact live session is required, as the original's store check requires."
  (multiple-value-bind (ctx session) (harness)
    (declare (ignore session))
    (let ((detached (eikonal.harness.native.session:session-create (mint "detached"))))
      (is (signalled-with "is not live in this store"
                          (lambda () (session-title-rename
                                      (titles-of ctx) detached "A title")))))))

;;; ---------------------------------------------------------------------------
;;; Provider registration
;;; ---------------------------------------------------------------------------

(test register-validates-the-provider-and-refuses-a-second
  "The registry accepts exactly one well-formed provider."
  (multiple-value-bind (ctx session) (harness)
    (declare (ignore session))
    (let ((service (titles-of ctx)))
      (is (signalled-with "must be an object"
                          (lambda () (session-title-register service "nope"))))
      (is (signalled-with "automatic mode is invalid"
                          (lambda () (session-title-register
                                      service (list :id "x" :automatic :sometimes
                                                    :generate (lambda (request)
                                                                (declare (ignore request))
                                                                nil))))))
      (is (signalled-with "requires generate()"
                          (lambda () (session-title-register
                                      service (list :id "x" :automatic :first-prompt)))))
      (let ((dispose (session-title-register
                      service (make-session-title-provider
                               :id "winner" :automatic :first-prompt
                               :generate (lambda (request)
                                           (list :title "Winner"
                                                 :message-seqs
                                                 (vector (getf (aref (getf request :messages) 0)
                                                               :seq))))))))
        (is (signalled-with "is already registered"
                            (lambda () (session-title-register
                                        service (make-session-title-provider
                                                 :id "duplicate" :automatic :first-prompt
                                                 :generate (lambda (request)
                                                             (declare (ignore request))
                                                             nil))))))
        (funcall dispose)
        (is (not (signals-p
                  (lambda () (session-title-register
                              service (make-session-title-provider
                                       :id "replacement" :automatic :first-prompt
                                       :generate (lambda (request)
                                                   (declare (ignore request))
                                                   nil)))))))))))

;;; ---------------------------------------------------------------------------
;;; The automatic path
;;; ---------------------------------------------------------------------------

(test first-prompt-provider-runs-once-at-the-routed-request
  "A first-prompt provider titles the session at its marked request and not again."
  (multiple-value-bind (ctx session) (harness)
    (let ((requests '()))
      (session-title-register
       (titles-of ctx)
       (make-session-title-provider
        :id "first-model"
        :automatic :first-prompt
        :generate (lambda (request)
                    (push (list :messages (getf request :messages)
                                :route (session-title-request-route request))
                          requests)
                    (list :title (format nil "~c[31m  A   model-generated title that is too long  "
                                         (code-char 27))
                          :message-seqs (vector (getf (aref (getf request :messages) 0) :seq))
                          :model (list :provider "aux-route" :model "title-model")))))
      (session-append session :turn/start (list :turn 1))
      (let ((first (append-human session "Explain asynchronous title generation")))
        (append-step session 1 1)
        (append-route session)
        (drive-main-request ctx session)
        (let ((snapshot (session-title-get (titles-of ctx) session)))
          (is (= 1 (length requests)))
          (is (equalp (vector (event-seq first))
                      (session-title-snapshot-message-seqs snapshot)))
          (is (same (list :provider "main-route" :model "chat-model")
                    (getf (first requests) :route)))
          (is (eq :provider (session-title-source-kind
                             (session-title-snapshot-source snapshot))))
          (is (string= "first-model" (session-title-source-provider
                                      (session-title-snapshot-source snapshot))))
          (is (same (list :provider "aux-route" :model "title-model")
                    (session-title-source-model
                     (session-title-snapshot-source snapshot)))))
        ;; A later prompt on a first-prompt cadence starts nothing.
        (let ((later (append-human session "A later prompt")))
          (append-step session 1 2)
          (append-route session :reason :change)
          (drive-main-request ctx session)
          (is (= 1 (length requests)))
          ;; Refresh is the deliberate retry and spans every eligible message,
          ;; though a first-prompt selector still proposes only the first.
          (session-title-refresh (titles-of ctx) session)
          (is (= 2 (length requests)))
          (is (= 2 (length (getf (first requests) :messages))))
          (is (equalp (vector (event-seq first))
                      (session-title-snapshot-message-seqs
                       (session-title-get (titles-of ctx) session)))))))))

(test all-prompts-provider-retitles-on-every-later-prompt
  "An all-prompts cadence runs one revision per user message."
  (multiple-value-bind (ctx session) (harness)
    (let ((requests '()))
      (session-title-register
       (titles-of ctx)
       (make-session-title-provider
        :id "all-model"
        :automatic :all-prompts
        :generate (lambda (request)
                    (push (map 'list (lambda (message) (getf message :seq))
                               (getf request :messages))
                          requests)
                    (list :title (format nil "Revision ~d" (length requests))
                          :message-seqs
                          (map 'vector (lambda (message) (getf message :seq))
                               (getf request :messages))))))
      (session-append session :turn/start (list :turn 1))
      (let ((first (append-human session "First prompt")))
        (append-step session 1 1)
        (append-route session)
        (drive-main-request ctx session)
        (is (= 1 (length requests)))
        (let ((second (append-human session "Second prompt")))
          (append-step session 1 2)
          (append-route session :reason :change)
          (drive-main-request ctx session)
          (let ((snapshot (session-title-get (titles-of ctx) session)))
            (is (= 2 (length requests)))
            (is (= 2 (length (first requests))))
            (is (string= "Revision 2" (session-title-snapshot-title snapshot)))
            (is (equalp (vector (event-seq first) (event-seq second))
                        (session-title-snapshot-message-seqs snapshot)))))))))

(test a-first-prompt-request-is-cut-at-its-scheduled-watermark
  "A newer prompt before the route cannot widen the scheduled revision."
  (multiple-value-bind (ctx session) (harness)
    (let ((requests '()))
      (session-title-register
       (titles-of ctx)
       (make-session-title-provider
        :id "watermark-cut"
        :automatic :first-prompt
        :generate (lambda (request)
                    (push (getf request :messages) requests)
                    (list :title "Watermarked title"
                          :message-seqs
                          (map 'vector (lambda (message) (getf message :seq))
                               (getf request :messages))))))
      (session-append session :turn/start (list :turn 1))
      (let ((first (append-human session "First prompt")))
        (append-human session "A newer prompt before the route")
        (append-step session 1 1)
        (append-route session)
        (drive-main-request ctx session)
        (is (= 1 (length requests)))
        (is (= 1 (length (first requests))))
        (is (= (event-seq first) (getf (aref (first requests) 0) :seq)))
        (is (string= "Watermarked title"
                     (session-title-snapshot-title
                      (session-title-get (titles-of ctx) session))))))))

(test a-provider-that-reenters-cannot-commit-a-stale-revision
  "Appending a newer prompt inside `generate' aborts and rejects the stale result."
  (multiple-value-bind (ctx session) (harness)
    (session-title-register
     (titles-of ctx)
     (make-session-title-provider
      :id "reentrant"
      :automatic :all-prompts
      :generate (lambda (request)
                  (append-human (session-title-request-session request)
                                "A newer prompt during generation")
                  (list :title "Stale title"
                        :message-seqs (vector (getf (aref (getf request :messages) 0) :seq))))))
    (session-append session :turn/start (list :turn 1))
    (append-human session "First prompt")
    (append-step session 1 1)
    (append-route session)
    (drive-main-request ctx session)
    (let ((snapshot (session-title-get (titles-of ctx) session)))
      (is (eq :fallback (session-title-source-kind
                         (session-title-snapshot-source snapshot))))
      (is (not (string= "Stale title" (session-title-snapshot-title snapshot)))))))

(test automatic-failures-are-contained-but-refresh-rejects
  "An automatic provider failure warns and keeps the fallback; refresh signals."
  (multiple-value-bind (ctx session) (harness)
    (capture-logger-warnings ctx)
    (session-title-register
     (titles-of ctx)
     (make-session-title-provider
      :id "failing" :automatic :all-prompts
      :generate (lambda (request)
                  (declare (ignore request))
                  (error "title backend failed"))))
    (session-append session :turn/start (list :turn 1))
    (append-human session "Keep a fallback")
    (append-step session 1 1)
    (append-route session)
    (drive-main-request ctx session)
    (is (eq :fallback (session-title-source-kind
                       (session-title-snapshot-source
                        (session-title-get (titles-of ctx) session)))))
    (is (warned-about-p "automatic title generation failed"))
    (is (signalled-with "title backend failed"
                        (lambda () (session-title-refresh (titles-of ctx) session))))))

(test an-unmarked-stream-or-a-missing-boundary-starts-nothing
  "Only a marked loop request past a matching boundary drains automatic work."
  (multiple-value-bind (ctx session) (harness)
    (let ((calls 0))
      (session-title-register
       (titles-of ctx)
       (make-session-title-provider
        :id "request-filter" :automatic :all-prompts
        :generate (lambda (request)
                    (declare (ignore request))
                    (incf calls)
                    (list :title "Unexpected" :message-seqs (vector 0)))))
      (session-append session :turn/start (list :turn 1))
      (append-human session "Wait for a matching request boundary")
      (append-route session)
      ;; No step boundary was opened, so the scheduled revision stays pending.
      (drive-main-request ctx session)
      (is (zerop calls))
      ;; An unmarked stream is ignored even after the boundary opens.
      (append-step session 1 1)
      (handler-case
          (llm-stream ctx (list :provider "main-route" :model "chat-model"
                                :messages '() :session-id (session-id session)))
        (error () nil))
      (is (zerop calls))
      ;; The same request, marked, drains it.
      (drive-main-request ctx session)
      (is (= 1 calls)))))

(test a-provider-cannot-start-without-one-eligible-message
  "Refresh without eligible input answers nothing and appends nothing."
  (multiple-value-bind (ctx session) (harness)
    (session-title-register
     (titles-of ctx)
     (make-session-title-provider
      :id "empty" :automatic :first-prompt
      :generate (lambda (request)
                  (declare (ignore request))
                  (error "must not run"))))
    (session-append session :turn/start (list :turn 1))
    (is (null (session-title-refresh (titles-of ctx) session)))
    (is (zerop (length (title-events session))))))

;;; ---------------------------------------------------------------------------
;;; Fork inheritance and caller cancellation
;;; ---------------------------------------------------------------------------

(test a-fork-inherits-the-title-unchanged
  "Forked seed events carry the title, so the child starts titled."
  (multiple-value-bind (ctx session) (harness)
    (session-append session :turn/start (list :turn 1))
    (append-human session "Inherited title prompt")
    (session-title-refresh (titles-of ctx) session)
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (let ((child (session-store-fork (store-of ctx) ctx session nil (mint "child"))))
      (is (same (session-title-get (titles-of ctx) session)
                (session-title-get (titles-of ctx) child))))))

(test refresh-observes-an-already-aborted-caller-signal
  "A caller cancellation is observed before any work starts."
  (multiple-value-bind (ctx session) (harness)
    (session-append session :turn/start (list :turn 1))
    (append-human session "Cancel this refresh")
    (let ((signal (eikonal.harness.util.timeout:make-abort-signal)))
      (eikonal.harness.util.timeout:abort-signal-abort
       signal (make-condition 'session-title-error :message "caller cancelled"))
      (is (signalled-with "caller cancelled"
                          (lambda () (session-title-refresh
                                      (titles-of ctx) session signal))))
      (is (zerop (length (title-events session)))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests session-title-suite "Harness session-title Common Lisp port")

;;; ---------------------------------------------------------------------------
;;; Unpaired surrogates
;;; ---------------------------------------------------------------------------

(test a-lone-surrogate-is-measured-not-encoded
  ;; SBCL's UTF-8 encoder refuses an unpaired surrogate, and this port's JSON reader
  ;; admits one into a title.  The original measures with `Buffer.byteLength',
  ;; which counts such a character as the three bytes of U+FFFD and never throws; a
  ;; throw here stopped the title cell's watermark for every later event.
  (let ((title (concatenate 'string "a" (string (code-char #xDC00)) "b")))
    (is (stringp (normalize-session-title title 80)))
    (is (stringp (fallback-session-title title 5 80)))))
