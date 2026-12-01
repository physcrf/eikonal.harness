;;;; topology.lisp --- the registry events, the directory, and discovery
;;;;
;;;; The adapter fixtures live in SERVICE.LISP, which is loaded first: a test here
;;;; drives the same stub adapter, and only the registry's observable behaviour
;;;; differs.

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

;;; ---------------------------------------------------------------------------
;;; Helpers
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (cordis:message-args message)))

(defun capture-warnings (ctx)
  "Route CTX's WARN-level log messages into *WARNINGS*.

The service reports through its context logger, so the only way to observe what it
says is an exporter whose threshold admits WARN.  The exporter is owned by CTX's
fiber, and a child context shares its logger service, so an exporter added here
also sees what a plugin loaded under CTX logs."
  (cordis:logger-service-add-exporter
   ctx
   (cordis:make-exporter
    :levels (let ((levels (make-hash-table :test 'equal)))
              (setf (gethash :default levels) cordis:+log-warn+)
              levels)
    :export-fn (lambda (message) (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (text) (search needle text)) *warnings*))

(defun provider-ids (ctx)
  "The registered route ids, in declaration order."
  (map 'list (lambda (info) (getf info :id)) (llm-list-providers ctx)))

(defun directory-providers (ctx)
  "The declared directory providers, sorted, so a test can compare a set."
  (sort (map 'list (lambda (entry) (getf entry :provider))
             (llm-list-configurable-providers ctx))
        #'string<))

(defun entry (&key (provider "openai") (display-name "OpenAI")
                   (settings-ns "llm-pi-ai") (settings-path #("providers" "openai")))
  "One configurable-provider entry, the original's `entry()` helper."
  (list :provider provider :display-name display-name
        :settings-ns settings-ns :settings-path settings-path))

;;; ---------------------------------------------------------------------------
;;; The registry notice
;;; ---------------------------------------------------------------------------

(test fires-at-both-adapter-commit-points-with-the-registry-already-readable
  (let* ((ctx (setup))
         (observed '()))
    (cordis:context-on ctx 'llm/adapters-updated
                       (lambda () (push (provider-ids ctx) observed)))
    (multiple-value-bind (dispose replace)
        (llm-register-adapter ctx (list "a" "b") (make-instance 'stub-adapter))
      (declare (ignore replace))
      (is (same (list (list "a" "b")) observed))
      (funcall dispose)
      (is (same (list '() (list "a" "b")) observed)))))

(test contains-a-throwing-listener-without-vetoing-registration-or-starving-later-listeners
  (let* ((ctx (setup))
         (later 0))
    (setf *warnings* '())
    (capture-warnings ctx)
    (cordis:context-on ctx 'llm/adapters-updated (lambda () (error "broken observer")))
    (cordis:context-on ctx 'llm/adapters-updated (lambda () (incf later)))
    (llm-register-adapter ctx (list "a") (make-instance 'stub-adapter))
    (is (same (list "a") (provider-ids ctx)))
    (is (= 1 later))
    (is (warned-about-p "llm: an llm/adapters-updated listener failed"))))

(test replaces-a-route-set-in-one-event-never-publishing-an-empty-registry
  ;; Disposing and re-registering would let an observer see the route disappear
  ;; and come back; the swap is one section with one notice.
  (let* ((ctx (setup))
         (observed '()))
    (multiple-value-bind (dispose replace)
        (llm-register-adapter ctx (list "a") (make-instance 'stub-adapter))
      (declare (ignore dispose))
      (cordis:context-on ctx 'llm/adapters-updated
                         (lambda () (push (provider-ids ctx) observed)))
      (funcall replace (list "a"))
      (is (same (list (list "a")) observed)))))

(test rethrows-the-first-invariant-coded-listener-failure-after-notifying-the-rest
  (let* ((ctx (setup))
         (later 0))
    (cordis:context-on ctx 'llm/adapters-updated
                       (lambda ()
                         (error (make-condition 'harness.error
                                                :message "registry incoherent"
                                                :code "INVARIANT"))))
    (cordis:context-on ctx 'llm/adapters-updated (lambda () (incf later)))
    (is (same "registry incoherent"
              (error-text (lambda () (llm-register-adapter ctx (list "a")
                                                           (make-instance 'stub-adapter))))))
    (is (= 1 later))))

;;; ---------------------------------------------------------------------------
;;; The configurable-provider directory
;;; ---------------------------------------------------------------------------

(test registers-directory-entries-lists-detached-copies-in-order-and-fires-the-event
  (let* ((ctx (setup))
         (events 0))
    (cordis:context-on ctx 'llm/adapters-updated (lambda () (incf events)))
    (llm-register-configurable-providers
     ctx (list (entry :provider "deepseek-official" :display-name "DeepSeek"
                      :settings-ns "llm-deepseek" :settings-path #())
               (entry)))
    (is (= 1 events))
    (let ((listed (llm-list-configurable-providers ctx)))
      (is (same (vector (list :provider "deepseek-official" :display-name "DeepSeek"
                              :settings-ns "llm-deepseek" :settings-path #())
                        (entry))
                listed))
      (setf (getf (aref listed 0) :display-name) "mutated")
      (setf (aref (getf (aref listed 1) :settings-path) 0) "mutated")
      (let ((again (llm-list-configurable-providers ctx)))
        (is (same "DeepSeek" (getf (aref again 0) :display-name)))
        (is (same #("providers" "openai") (getf (aref again 1) :settings-path)))))))

(test detaches-stored-directory-entries-from-caller-owned-objects
  (let* ((ctx (setup))
         (source (entry)))
    (llm-register-configurable-providers ctx (list source))
    (setf (getf source :display-name) "mutated")
    (is (same "OpenAI" (getf (aref (llm-list-configurable-providers ctx) 0) :display-name)))))

(test withdraws-every-directory-entry-when-the-registration-disposes
  (let* ((ctx (setup)))
    (multiple-value-bind (dispose replace)
        (llm-register-configurable-providers ctx (list (entry)))
      (declare (ignore replace))
      (let ((events 0))
        (cordis:context-on ctx 'llm/adapters-updated (lambda () (incf events)))
        (funcall dispose)
        (is (same #() (llm-list-configurable-providers ctx)))
        (is (= 1 events))))))

(test withdraws-directory-entries-when-the-contributing-fiber-disposes
  (let* ((ctx (setup))
         (fiber (cordis:context-inject
                 ctx (list 'llm)
                 (lambda (inner config)
                   (declare (ignore config))
                   (llm-register-configurable-providers inner (list (entry)))))))
    (is (= 1 (length (llm-list-configurable-providers ctx))))
    (cordis:fiber-dispose fiber)
    (is (same #() (llm-list-configurable-providers ctx)))))

(test rejects-an-empty-directory-registration
  (let* ((ctx (setup)))
    (is (same "INVALID_DIRECTORY"
              (signal-code (lambda () (llm-register-configurable-providers ctx '())))))
    (is (search "at least one provider"
                (error-text (lambda () (llm-register-configurable-providers ctx '())))))))

(test rejects-invalid-directory-entries-all-or-nothing
  (dolist (fixture (list (list (entry :provider "") "non-empty provider")
                         (list (entry :display-name "") "non-empty provider")
                         (list (entry :settings-ns "") "non-empty provider")
                         (list (entry :settings-path #("providers" ""))
                               "empty settingsPath segment")))
    (let* ((ctx (setup))
           (invalid (first fixture)))
      (is (search (second fixture)
                  (error-text (lambda () (llm-register-configurable-providers
                                          ctx (list (entry :provider "valid-first") invalid))))))
      (is (same #() (llm-list-configurable-providers ctx))))))

(test replaces-directory-entries-atomically-keeping-the-old-set-on-a-collision
  (let* ((ctx (setup)))
    (multiple-value-bind (dispose replace)
        (llm-register-configurable-providers ctx (list (entry) (entry :provider "second")))
      (llm-register-configurable-providers ctx (list (entry :provider "owned-elsewhere")))
      ;; A candidate another registration already declares refuses the whole swap.
      (is (same "DUPLICATE_DIRECTORY"
                (signal-code (lambda () (funcall replace (list (entry :provider "owned-elsewhere")))))))
      (is (same (list "openai" "owned-elsewhere" "second") (directory-providers ctx)))
      ;; Its own entries are not "already declared" against itself, so a swap that
      ;; keeps one and drops another lands whole.
      (funcall replace (list (entry :display-name "Renamed")))
      (is (same (list "openai" "owned-elsewhere") (directory-providers ctx)))
      (is (same "Renamed"
                (getf (find "openai" (llm-list-configurable-providers ctx)
                            :key (lambda (view) (getf view :provider)) :test #'equal)
                      :display-name)))
      ;; An empty replacement is legal, unlike an empty initial registration.
      (funcall replace '())
      (is (same (list "owned-elsewhere") (directory-providers ctx)))
      (funcall dispose)
      (is (same "REGISTRATION_DISPOSED"
                (signal-code (lambda () (funcall replace (list (entry))))))))))

(test rejects-directory-duplicates-within-and-across-registrations
  (let* ((ctx (setup)))
    (is (same "DUPLICATE_DIRECTORY"
              (signal-code (lambda () (llm-register-configurable-providers ctx (list (entry)
                                                                                     (entry)))))))
    (llm-register-configurable-providers ctx (list (entry)))
    (is (same "DUPLICATE_DIRECTORY"
              (signal-code (lambda () (llm-register-configurable-providers
                                       ctx (list (entry :display-name "Other")
                                                 (entry :provider "unseen")))))))
    (is (= 1 (length (llm-list-configurable-providers ctx))))))

;;; ---------------------------------------------------------------------------
;;; Model discovery
;;; ---------------------------------------------------------------------------

(test offers-one-discovery-per-settings-namespace-and-disposes-with-its-fiber
  (let* ((ctx (setup))
         (calls '())
         (discover (lambda (request &optional signal)
                     (push (list request signal) calls)
                     (vector (list :id "from-endpoint")))))
    (let ((dispose (llm-register-model-discovery ctx "llm-example" discover)))
      (is (same (vector (list :id "from-endpoint"))
                (llm-discover-models ctx "llm-example"
                                     (list :base-url "https://gateway.example/v1"))))
      (is (same (list (list (list :base-url "https://gateway.example/v1") nil)) calls))
      ;; Disposal is observed through the offer itself, the only thing the
      ;; registration ever produced.
      (funcall dispose)
      (is (same "NO_DISCOVERY"
                (signal-code (lambda () (llm-discover-models
                                         ctx "llm-example"
                                         (list :base-url "https://gateway.example/v1")))))))))

(test rejects-an-unnamed-namespace-and-a-second-registration-of-the-same-one
  (let* ((ctx (setup))
         (discover (lambda (request &optional signal)
                     (declare (ignore request signal))
                     #())))
    (is (same "INVALID_DISCOVERY"
              (signal-code (lambda () (llm-register-model-discovery ctx "" discover)))))
    (llm-register-model-discovery ctx "llm-example" discover)
    (is (same "DUPLICATE_DISCOVERY"
              (signal-code (lambda () (llm-register-model-discovery ctx "llm-example" discover)))))
    ;; The refused second registration left the first one serving.
    (is (same #() (llm-discover-models ctx "llm-example"
                                       (list :base-url "https://gateway.example/v1"))))))

(test preserves-discovered-input-types-without-inventing-missing-metadata
  (let* ((ctx (setup)))
    (llm-register-model-discovery
     ctx "llm-example"
     (lambda (request &optional signal)
       (declare (ignore request signal))
       (vector (list :id "keep" :name "Keep" :context-window 1024 :max-tokens 256
                     :input-modalities #("text" "image"))
               (list :id "")
               (list :id "keep")
               (list :id "bare"))))
    (is (same (vector (list :id "keep" :name "Keep" :context-window 1024 :max-tokens 256
                            :input-modalities #("text" "image"))
                      (list :id "bare"))
              (llm-discover-models ctx "llm-example"
                                   (list :base-url "https://gateway.example/v1"))))))

(test carries-cancellation-into-discovery
  (let* ((ctx (setup))
         (seen nil)
         (signal (eikonal.harness.util.timeout:make-abort-signal)))
    (llm-register-model-discovery ctx "llm-example"
                                  (lambda (request signal)
                                    (declare (ignore request))
                                    (setf seen signal)
                                    (vector (list :id "keep"))))
    ;; The two-argument call is what this pins: a discovery that waits on I/O is
    ;; told to settle when the caller cancels.
    (is (same (vector (list :id "keep"))
              (llm-discover-models ctx "llm-example"
                                   (list :base-url "https://gateway.example/v1")
                                   signal)))
    (is (eq signal seen))))

(test refuses-a-namespace-nothing-serves-and-a-draft-with-no-endpoint
  (let* ((ctx (setup)))
    (llm-register-model-discovery ctx "llm-example"
                                  (lambda (request &optional signal)
                                    (declare (ignore request signal))
                                    #()))
    (is (same "NO_DISCOVERY"
              (signal-code (lambda () (llm-discover-models
                                       ctx "llm-absent"
                                       (list :base-url "https://gateway.example/v1"))))))
    (is (same "INVALID_DISCOVERY"
              (signal-code (lambda () (llm-discover-models ctx "llm-example"
                                                           (list :base-url ""))))))
    (is (same "INVALID_DISCOVERY"
              (signal-code (lambda () (llm-discover-models ctx "llm-example"
                                                           (list :provider "" :base-url ""))))))
    (is (same "INVALID_DISCOVERY"
              (signal-code (lambda () (llm-discover-models ctx "llm-example" '())))))
    ;; Naming a route alone is enough: the adapter may know it without an endpoint.
    (is (same #() (llm-discover-models ctx "llm-example" (list :provider "known-route"))))))

(test propagates-a-discovery-failure-unchanged
  ;; The original wraps this in a RemoteError for the typert carrier, which this
  ;; port does not have; the local method lets the failure through.
  (let* ((ctx (setup)))
    (llm-register-model-discovery ctx "llm-example"
                                  (lambda (request &optional signal)
                                    (declare (ignore request signal))
                                    (error "endpoint offline")))
    (is (same "endpoint offline"
              (error-text (lambda () (llm-discover-models
                                      ctx "llm-example"
                                      (list :base-url "https://gateway.example/v1"))))))))

;;; ---------------------------------------------------------------------------
;;; Image pricing
;;; ---------------------------------------------------------------------------

(test resolves-the-owning-adapter-image-pricing-and-degrades-everywhere-else
  (let* ((ctx (setup))
         (pricing (list :price-images (lambda () #()))))
    (multiple-value-bind (dispose replace)
        (llm-register-adapter ctx (list "a")
                              (make-instance 'stub-adapter
                                             :pricing (lambda (provider model)
                                                        (and (equal provider "a")
                                                             (equal model "vision")
                                                             pricing))))
      (declare (ignore replace))
      (llm-register-adapter ctx (list "plain") (make-instance 'stub-adapter))
      (is (eq pricing (llm-image-request-pricing ctx "a" "vision")))
      (is (null (llm-image-request-pricing ctx "a" "other")))
      ;; The base adapter declares none.
      (is (null (llm-image-request-pricing ctx "plain" "vision")))
      ;; An unregistered provider degrades instead of signalling: callers price
      ;; durable history whose route may no longer be mounted.
      (is (null (llm-image-request-pricing ctx "missing" "vision")))
      (funcall dispose)
      (is (null (llm-image-request-pricing ctx "a" "vision"))))))
