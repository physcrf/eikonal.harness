;;;; settings.lisp --- registration, resolution, writes, events, and observation

(in-package #:eikonal.harness.native.settings/tests)

(in-suite settings-suite)

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a vector of descriptors or
of secret positions would never match what the service produced.  Strings it
already compares character by character, so only vectors and conses recurse."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun caught (thunk)
  "The condition THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defvar *scope* nil
  "The scope a test consumer registered, so the test can reach it afterwards.")

(defvar *seen* '()
  "Values the current test's consumer observed, newest first.")

;;; ---------------------------------------------------------------------------
;;; Provider metadata
;;; ---------------------------------------------------------------------------

(test a-provider-advertises-no-local-document-unless-it-overrides-it
  "The base class answers NIL for both the path and its preparation."
  (let ((provider (multiple-value-bind (ctx provider fiber) (boot)
                    (declare (ignore ctx fiber))
                    provider)))
    (is (null (settings-provider-document-path provider)))
    (is (null (settings-provider-prepare-document provider)))))

;;; ---------------------------------------------------------------------------
;;; The namespace grammar
;;; ---------------------------------------------------------------------------

(test a-namespace-outside-the-grammar-is-refused-at-the-service
  "An empty name, an upper-case one, a leading digit, an underscore, a dash."
  (dolist (value '("" "UI" "9lives" "a_b" "-lead"))
    (let ((ctx (booted)))
      (is (typep (caught (lambda () (settings-register (cordis:context-get ctx 'settings)
                                                       ctx value +theme-schema+)))
                 'type-error)))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registration-resolves-defaults-then-the-base-then-the-user-layer
  "The user layer wins over the base, and the base over the schema default."
  (let* ((ctx (booted (theme-config (list "ui-theme" (list :theme "light")))))
         (scope (settings-register (cordis:context-get ctx 'settings) ctx "ui-theme"
                                   +theme-schema+ (list :base (list :font-size 16)))))
    (is (same (list :theme "light" :font-size 16) (settings-scope-get scope)))))

(test a-section-with-a-repeated-key-merges-into-one-pair
  ;; A plist section can repeat a key where a JavaScript object cannot, so the
  ;; layering keeps one pair for it rather than building a malformed spine.
  (is (equal '(:a 2)
             (eikonal.harness.native.settings::merge-layers +empty-object+ '(:a 1 :a 2))))
  (is (equal '(:a 3 :b 2)
             (eikonal.harness.native.settings::merge-layers +empty-object+ '(:a 1 :b 2 :a 3))))
  ;; A key the lower layer already carries keeps that layer's position.
  (is (equal '(:a 2 :b 3)
             (eikonal.harness.native.settings::merge-layers '(:a 1 :b 2) '(:b 3 :a 2)))))

(test a-null-layer-replaces-where-an-empty-object-merges
  ;; JSON null is the symbol NULL here and JSON false is NIL: neither is an
  ;; object, so each replaces the layer below wholesale, where an empty object
  ;; merges into it.
  (is (eq 'null (eikonal.harness.native.settings::merge-layers '(:a 1) 'null)))
  (is (null (eikonal.harness.native.settings::merge-layers '(:a 1) nil)))
  (is (equal '(:a 1 :b 2)
             (eikonal.harness.native.settings::merge-layers '(:a 1) (list :b 2))))
  (is (equal '(:a 1)
             (eikonal.harness.native.settings::merge-layers '(:a 1) +empty-object+))))

(test a-write-input-keeps-null-and-false-apart
  ;; A snapshot carries a write input across the JSON boundary: JSON null is the
  ;; symbol NULL and false is NIL, so a patch can tell `{theme: null}` from
  ;; `{theme: false}`.
  (is (same (list :theme 'null :off nil)
            (eikonal.harness.native.settings::snapshot-input
             (list :theme 'null :off nil)
             (lambda (label path)
               (error "unexpected ~a at ~a" label path))))))

(test a-registration-refuses-a-stored-section-its-owner-cannot-serve
  "At cold start there is no last good value, so the registration itself fails."
  (let ((ctx (booted (theme-config (list "ui-theme" (list :font-size 4))))))
    (is (search "unreadable"
                (error-text
                 (lambda ()
                   (settings-register (cordis:context-get ctx 'settings) ctx "ui-theme"
                                      +theme-schema+
                                      (list :validate (lambda (value)
                                                        (when (< (getf value :font-size) 10)
                                                          (error "font size ~a is unreadable"
                                                                 (getf value :font-size))))))))))))

(test a-write-its-owner-could-not-act-on-is-refused-and-keeps-the-last-good-value
  "Both directions of the same contract: a refused write, then a refused reload."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+
                                   (list :validate (lambda (value)
                                                     (when (< (getf value :font-size) 10)
                                                       (error "font size ~a is unreadable"
                                                              (getf value :font-size)))))))
         (before (settings-scope-get scope)))
    (is (search "unreadable" (error-text (lambda () (settings-scope-update scope (list :font-size 4))))))
    (is (same before (settings-scope-get scope)))

    ;; An externally edited document must not strand the owner either.
    (push-external provider (list "ui-theme" (list :font-size 4)))
    (is (same before (settings-scope-get scope)))

    (settings-scope-update scope (list :font-size 18))
    (is (= 18 (getf (settings-scope-get scope) :font-size)))))

(test a-duplicate-namespace-fails-loud
  "The second registrant would silently take the first one's place."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings)))
    (settings-register provider ctx "ui-theme" +theme-schema+)
    (is (search "already registered"
                (error-text (lambda () (settings-register provider ctx "ui-theme"
                                                          +theme-schema+)))))))

(test a-registration-fails-when-the-stored-section-is-invalid-for-the-schema
  "A stored section is judged at the earliest point it can be."
  (let ((ctx (booted (theme-config (list "ui-theme" (list :font-size "big"))))))
    (is (caught (lambda () (settings-register (cordis:context-get ctx 'settings) ctx
                                              "ui-theme" +theme-schema+))))))

(test a-registration-fails-when-the-stored-section-is-not-an-object
  "A namespace holding a scalar is a malformed document, not an empty section."
  (let ((ctx (booted (theme-config (list "ui-theme" "dark")))))
    (is (search "must be an object"
                (error-text (lambda () (settings-register (cordis:context-get ctx 'settings)
                                                          ctx "ui-theme" +theme-schema+)))))))

(test describe-reports-registration-order-schema-value-and-timing
  "One descriptor per namespace, in the order they were registered."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings)))
    (settings-register provider ctx "ui-theme" +theme-schema+)
    (settings-register provider ctx "workspace" +nested-schema+ (list :applies :restart))
    (let ((descriptors (settings-describe provider)))
      (is (= 2 (length descriptors)))
      (is (same (list "ui-theme" :live)
                (list (settings-descriptor-ns (aref descriptors 0))
                      (settings-descriptor-applies (aref descriptors 0)))))
      (is (same (list "workspace" :restart)
                (list (settings-descriptor-ns (aref descriptors 1))
                      (settings-descriptor-applies (aref descriptors 1)))))
      (is (same (list :theme "dark" :font-size 14)
                (settings-descriptor-value (aref descriptors 0))))
      ;; The serialized schema is the uid-and-refs envelope a form rebuilds from.
      (let ((serialized (settings-descriptor-schema (aref descriptors 0))))
        (is (= (getf serialized :uid)
               (car (assoc (getf serialized :uid) (getf serialized :refs)))))))))

(test a-descriptor-states-the-base-and-user-layers-only-when-there-are-some
  "Presence in the plist is how the port says what `undefined` says upstream."
  (let* ((ctx (booted (theme-config (list "ui-theme" (list :theme "light")))))
         (provider (cordis:context-get ctx 'settings)))
    (settings-register provider ctx "ui-theme" +theme-schema+ (list :base (list :font-size 16)))
    (let ((descriptor (aref (settings-describe provider) 0)))
      (is (same (list :font-size 16) (settings-descriptor-base descriptor)))
      (is (same (list :theme "light") (settings-descriptor-user descriptor)))
      ;; A detached copy: mutating it cannot reach the registration.
      (let ((user (settings-descriptor-user descriptor)))
        (setf (getf user :theme) "mutated"))
      (is (same (list :theme "light")
                (settings-descriptor-user (aref (settings-describe provider) 0)))))
    ;; A namespace with neither layer omits both members.
    (let ((other (booted)))
      (settings-register (cordis:context-get other 'settings) other "ui-theme" +theme-schema+)
      (let ((descriptor (aref (settings-describe (cordis:context-get other 'settings)) 0)))
        (is (not (member :base descriptor)))
        (is (not (member :user descriptor)))))))

(test get-answers-nil-for-an-unregistered-namespace
  "Reading a namespace nobody owns is not an error."
  (let ((provider (multiple-value-bind (ctx provider fiber) (boot)
                    (declare (ignore ctx fiber))
                    provider)))
    (is (null (settings-get provider "missing")))))

;;; ---------------------------------------------------------------------------
;;; Writes
;;; ---------------------------------------------------------------------------

(test update-persists-the-merged-section-without-baking-in-the-base
  "Only the user layer is stored, so a base change is still felt afterwards."
  (let* ((ctx (booted (theme-config (list "ui-theme" (list :theme "light")))))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+
                                   (list :base (list :font-size 16)))))
    (settings-scope-update scope (list :theme "dark"))
    (is (same (list (list :theme "dark")) (persisted-sections provider)))
    (is (same (list :theme "dark" :font-size 16) (settings-scope-get scope)))))

(test update-deep-merges-objects-and-replaces-arrays-wholesale
  "A stored array is replaced, and a nested object is merged key by key."
  (let* ((ctx (booted (list :doc (list "workspace"
                                       (list :retry (list :attempts 5 :delay-ms 300)
                                             :tags #("a" "b"))))))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "workspace" +nested-schema+)))
    (settings-scope-update scope (list :retry (list :attempts 7) :tags #("c")))
    (is (same (list (list :retry (list :attempts 7 :delay-ms 300) :tags #("c")))
              (persisted-sections provider)))
    (is (same (list :retry (list :attempts 7 :delay-ms 300) :tags #("c"))
              (settings-scope-get scope)))))

(test update-commits-notifies-observers-and-emits-with-source-update
  "One commit reaches the observer with both values and the listener with all four."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (seen '())
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (record-updates ctx)
    (settings-scope-watch scope (lambda (next prev) (push (list next prev) seen)))
    (settings-scope-update scope (list :theme "light"))
    (is (same (list (list (list :theme "light" :font-size 14)
                          (list :theme "dark" :font-size 14)))
              seen))
    (is (same (list (list :ns "ui-theme"
                          :next (list :theme "light" :font-size 14)
                          :prev (list :theme "dark" :font-size 14)
                          :source :update))
              (recorded-updates)))))

(test an-invalid-patch-is-refused-before-persisting-and-does-not-poison-later-writes
  "A failed write leaves storage and the commit stream untouched."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (record-updates ctx)
    (is (caught (lambda () (settings-scope-update scope (list :font-size "big")))))
    (is (null (persisted-sections provider)))
    (is (null *updates*))
    (is (same (list :theme "dark" :font-size 14) (settings-scope-get scope)))
    (settings-scope-update scope (list :font-size 18))
    (is (= 18 (getf (settings-scope-get scope) :font-size)))))

(test a-non-object-patch-is-refused
  "A vector or a foreign object cannot be a patch."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (is (search "must be a plain object"
                (error-text (lambda () (settings-scope-update scope #(1))))))
    (is (search "replace for \"ui-theme\""
                (error-text (lambda () (settings-scope-replace scope #(1))))))))

(test an-unregistered-namespace-is-refused
  "A write to a namespace nobody owns fails before anything else."
  (let ((provider (multiple-value-bind (ctx provider fiber) (boot)
                    (declare (ignore ctx fiber))
                    provider)))
    (is (search "not registered"
                (error-text (lambda () (settings-update provider "missing" '())))))))

(test a-read-only-provider-refuses-before-persisting
  "The write control a surface disables is the same check the service makes."
  (let* ((ctx (booted (list :doc '() :writable nil)))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (is (search "read-only"
                (error-text (lambda () (settings-scope-update scope (list :theme "light"))))))
    (is (null (persisted-sections provider)))))

(test replace-removes-overrides-wholesale
  "Keys left out re-inherit the composition base, and an empty object resets all."
  (let* ((ctx (booted (theme-config (list "ui-theme" (list :theme "light" :font-size 20)))))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+
                                   (list :base (list :font-size 16)))))
    (settings-scope-replace scope (list :theme "light"))
    (is (same (list :theme "light" :font-size 16) (settings-scope-get scope)))
    (settings-scope-replace scope +empty-object+)
    (is (same (list :theme "dark" :font-size 16) (settings-scope-get scope)))
    (is (same (list (list :theme "light") +empty-object+) (persisted-sections provider)))))

(test a-write-snapshots-its-input-so-the-caller-cannot-leak-into-storage
  "Nothing the caller may keep mutating reaches the stored section."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "workspace" +nested-schema+))
         (inner (list :attempts 7))
         (patch (list :retry inner)))
    (settings-scope-update scope patch)
    (setf (getf inner :attempts) 99)
    (is (= 7 (getf (getf (settings-scope-get scope) :retry) :attempts)))))

;;; ---------------------------------------------------------------------------
;;; Publishing
;;; ---------------------------------------------------------------------------

(test publish-notifies-observers-with-source-provider
  "A storage change reaches the same observer and the same event."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (seen '())
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (record-updates ctx)
    (settings-scope-watch scope (lambda (next prev) (push (list next prev) seen)))
    (push-external provider (list "ui-theme" (list :theme "light")))
    (is (same (list (list (list :theme "light" :font-size 14)
                          (list :theme "dark" :font-size 14)))
              seen))
    (is (eq :provider (getf (first (recorded-updates)) :source)))))

(test publish-stays-silent-when-the-resolved-value-is-deep-equal
  "Committing the same value is not a change."
  (let* ((ctx (booted (theme-config (list "ui-theme" (list :theme "light")))))
         (provider (cordis:context-get ctx 'settings))
         (seen '())
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (record-updates ctx)
    (settings-scope-watch scope (lambda (next prev) (push (list next prev) seen)))
    (push-external provider (list "ui-theme" (list :theme "light")))
    (is (null seen))
    (is (null *updates*))))

(test publish-keeps-the-last-good-value-while-the-other-namespaces-commit
  "A broken section strands only its own namespace."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (theme (settings-register provider ctx "ui-theme" +theme-schema+))
         (workspace (settings-register provider ctx "workspace" +nested-schema+)))
    (record-updates ctx)
    (capture-logger-warnings ctx)
    (push-external provider (list "ui-theme" (list :font-size "broken")
                                  "workspace" (list :retry (list :attempts 9))))
    (is (same (list :theme "dark" :font-size 14) (settings-scope-get theme)))
    (is (same (list :retry (list :attempts 9 :delay-ms 100) :tags #("default"))
              (settings-scope-get workspace)))
    (is (same (list "workspace")
              (mapcar (lambda (event) (getf event :ns)) (recorded-updates))))
    (is (warned-about-p "keeping last good \"ui-theme\""))))

(test publish-recovers-once-storage-turns-valid-again
  "The namespace is not stranded by a document that was repaired."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (capture-logger-warnings ctx)
    (push-external provider (list "ui-theme" (list :font-size "broken")))
    (is (same (list :theme "dark" :font-size 14) (settings-scope-get scope)))
    (push-external provider (list "ui-theme" (list :font-size 18)))
    (is (same (list :theme "dark" :font-size 18) (settings-scope-get scope)))))

(test a-throwing-listener-cannot-starve-the-ones-behind-it
  "Containment is the reviewed listener-lifecycle contract, and it is reported."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (seen 0)
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (capture-logger-warnings ctx)
    (cordis:context-on ctx 'settings/updated
                       (lambda (ns next prev source)
                         (declare (ignore ns next prev source))
                         (error "first listener boom")))
    (cordis:context-on ctx 'settings/updated
                       (lambda (ns next prev source)
                         (declare (ignore ns next prev source))
                         (incf seen)))
    (settings-scope-update scope (list :theme "light"))
    (is (= 1 seen))
    (is (same (list :theme "light" :font-size 14) (settings-scope-get scope)))
    (is (warned-about-p "settings/updated listener for \"ui-theme\" failed"))
    (is (warned-about-p "first listener boom"))))

;;; ---------------------------------------------------------------------------
;;; Observation
;;; ---------------------------------------------------------------------------

(test a-watch-disposer-stops-the-observer
  "After the disposer runs the callback is never invoked again."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (seen '())
         (scope (settings-register provider ctx "ui-theme" +theme-schema+))
         (dispose (settings-scope-watch scope (lambda (next prev)
                                                (declare (ignore prev))
                                                (push next seen)))))
    (funcall dispose)
    (push-external provider (list "ui-theme" (list :theme "light")))
    (is (null seen))))

(test a-throwing-observer-is-contained-without-blocking-the-commit
  "One broken observer cannot wedge the commit path."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (second-seen '())
         (scope (settings-register provider ctx "ui-theme" +theme-schema+)))
    (record-updates ctx)
    (capture-logger-warnings ctx)
    (settings-scope-watch scope (lambda (next prev)
                                  (declare (ignore next prev))
                                  (error "watcher boom")))
    (settings-scope-watch scope (lambda (next prev)
                                  (declare (ignore prev))
                                  (push next second-seen)))
    (push-external provider (list "ui-theme" (list :theme "light")))
    (is (same (list (list :theme "light" :font-size 14)) second-seen))
    (is (= 1 (length *updates*)))
    (is (warned-about-p "watcher for \"ui-theme\" failed"))))

;;; ---------------------------------------------------------------------------
;;; installSection
;;; ---------------------------------------------------------------------------

(defun helper-schema ()
  "A namespace whose single field has a default, for the installSection cases."
  (schemastery:schema-object
   (list :theme (schemastery:schema-default (schemastery:schema-string) "default"))))

(test install-section-drives-the-source-through-attach-commits-and-detach
  "The entry is authoritative until the provider mounts, and again once it goes."
  (let* ((ctx (cordis:make-context))
         (entry (list :theme "entry"))
         (current (lambda () entry))
         (changes 0))
    (cordis:context-inject
     ctx (list 'settings)
     (lambda (settings-ctx config)
       (declare (ignore config))
       (settings-install-section (cordis:context-get settings-ctx 'settings)
                                 settings-ctx "helper-ns" (helper-schema) entry
                                 (list :set-source (lambda (source) (setf current source))
                                       :on-change (lambda () (incf changes)))
                                 :owner ctx)))
    ;; No provider mounted: nothing ran and the entry stays authoritative.
    (is (same (list :theme "entry") (funcall current)))
    (is (= 0 changes))

    (multiple-value-bind (provider fiber)
        (eikonal.harness.test-support.settings-testkit:mount-native-settings
         ctx :document (list "helper-ns" (list :theme "user")))
      (declare (ignore provider))
      (is (same (list :theme "user") (funcall current)))
      (is (= 1 changes))
      (settings-update (cordis:context-get ctx 'settings) "helper-ns" (list :theme "live"))
      (is (same (list :theme "live") (funcall current)))
      (is (= 2 changes))
      (cordis:fiber-dispose fiber)
      (is (same (list :theme "entry") (funcall current)))
      (is (= 3 changes)))))

(cordis:defplugin helper-consumer (:inject '(settings)) (ctx config)
  "A consumer that installs its section from its own context."
  (declare (ignore config))
  (setf *scope* nil)
  (settings-install-section
   (cordis:context-get ctx 'settings) ctx "helper-ns" (helper-schema)
   (list :theme "entry")
   (list :set-source (lambda (source) (setf *scope* source))
         :on-change (lambda () (push (funcall *scope*) *seen*)))))

(test install-section-stays-silent-when-the-consumer-itself-unloads
  "The consumer's own teardown must not re-derive anything."
  (let ((*seen* '())
        (*scope* nil))
    (let* ((ctx (booted (list :doc (list "helper-ns" (list :theme "user")))))
           (consumer (cordis:context-plugin ctx 'helper-consumer)))
      (is (same (list (list :theme "user")) *seen*))
      (cordis:fiber-dispose consumer)
      (is (same (list (list :theme "user")) *seen*)))))

;;; ---------------------------------------------------------------------------
;;; Redaction
;;; ---------------------------------------------------------------------------

(defun profile-schema ()
  "An object with a secret, a credential reference, and a plain field."
  (schemastery:schema-object
   (list :api-key (schemastery:schema-role (schemastery:schema-string) :secret)
         :api-key-env (schemastery:schema-role (schemastery:schema-string) :credential-ref)
         :base-url (schemastery:schema-string))))

(test redact-secrets-strips-object-dictionary-and-array-containers
  "Every reachable secret position is recorded, set or not."
  (let* ((adapter (schemastery:schema-object
                   (list :api-key (schemastery:schema-role (schemastery:schema-string) :secret)
                         :providers (schemastery:schema-dict (profile-schema))
                         :fallbacks (schemastery:schema-array (profile-schema))
                         :nested (schemastery:schema-object
                                  (list :token (schemastery:schema-role
                                                (schemastery:schema-string) :secret))))))
         (redacted (redact-secrets
                    adapter
                    (list :api-key "top-secret"
                          :providers (list :openai (list :api-key "sk-live"
                                                         :api-key-env "OPENAI_API_KEY"
                                                         :base-url "https://x")
                                           :anthropic (list :api-key-env "ANTHROPIC_API_KEY"))
                          :fallbacks #((:api-key "fb" :base-url "https://y"))
                          :nested +empty-object+))))
    (is (same (list :providers
                    (list :openai (list :api-key-env "OPENAI_API_KEY" :base-url "https://x")
                          :anthropic (list :api-key-env "ANTHROPIC_API_KEY"))
                    :fallbacks #((:base-url "https://y"))
                    :nested +empty-object+)
              (redacted-value-value redacted)))
    (is (same (vector (list :path #(:api-key) :set t)
                      (list :path #(:providers :openai :api-key) :set t)
                      (list :path #(:providers :anthropic :api-key) :set nil)
                      (list :path #(:fallbacks "0" :api-key) :set t)
                      (list :path #(:nested :token) :set nil))
              (redacted-value-secrets redacted)))))

(test redact-secrets-enumerates-unset-slots-and-passes-malformed-containers-through
  "A form learns the slot exists, and a value the schema does not describe stands."
  (let ((redacted (redact-secrets (profile-schema)
                                  (list :providers "not-a-dict" :fallbacks "not-an-array"))))
    (is (same (list :providers "not-a-dict" :fallbacks "not-an-array")
              (redacted-value-value redacted)))
    (is (same (vector (list :path #(:api-key) :set nil))
              (redacted-value-secrets redacted)))))

(test a-descriptor-redacts-every-layer-and-enumerates-the-secret-slots
  "A wire surface passes `:redact-secrets`, and never receives the value."
  (let* ((ctx (booted (list :doc (list "adapter" (list :api-key "user-key"
                                                        :base-url "https://user")))))
         (provider (cordis:context-get ctx 'settings)))
    (settings-register provider ctx "adapter" (profile-schema)
                       (list :base (list :api-key "entry-key")))
    (let ((descriptor (aref (settings-describe provider (list :redact-secrets t)) 0)))
      (is (same (list :base-url "https://user") (settings-descriptor-value descriptor)))
      (is (same +empty-object+ (settings-descriptor-base descriptor)))
      (is (same (list :base-url "https://user") (settings-descriptor-user descriptor)))
      (is (same (vector (list :path #(:api-key) :set t))
                (settings-descriptor-secrets descriptor))))
    ;; Without the switch the value rides verbatim, which is for same-process use.
    (is (same (list :api-key "user-key" :base-url "https://user")
              (settings-descriptor-value (aref (settings-describe provider) 0))))))

(test reads-settings-options-with-base-presence
  (let ((options (make-settings-options
                  (list :base (list :a 1) :applies :restart :validate #'identity))))
    (is (settings-options-p options))
    (is (equal (list :a 1) (settings-options-base options)))
    (is (settings-options-base-present-p options))
    (is (eq :restart (settings-options-applies options)))
    (is (functionp (settings-options-validate options)))
    (is (eq options (make-settings-options options))))
  (is (not (settings-options-base-present-p (make-settings-options nil)))))

(test reads-settings-hooks-into-an-object
  (let* ((set-source #'identity)
         (on-change #'identity)
         (validate #'identity)
         (hooks (make-settings-hooks
                 (list :set-source set-source
                       :on-change on-change
                       :validate validate))))
    (is (settings-hooks-p hooks))
    (is (eq set-source (settings-hooks-set-source hooks)))
    (is (eq on-change (settings-hooks-on-change hooks)))
    (is (eq validate (settings-hooks-validate hooks)))
    (is (eq hooks (make-settings-hooks hooks)))))

(test reads-a-resolved-config-object
  (let* ((plist (list :a 1 :b nil))
         (config (make-resolved-config plist)))
    (is (resolved-config-p config))
    (is (equal plist (resolved-config-value config)))
    (is (eq plist (resolved-config-raw config)))
    (is (eq config (make-resolved-config config)))
    (multiple-value-bind (value present) (resolved-config-field config :a)
      (is (= 1 value))
      (is (not (null present))))
    (multiple-value-bind (value present) (resolved-config-field config :missing)
      (is (null value))
      (is (not present)))))

;;; ---------------------------------------------------------------------------
;;; Legacy bridge
;;; ---------------------------------------------------------------------------
;;; The tree row still mounts the legacy provider while consumers switch their
;;; imports, so the two directions are exercised here: the native operations over
;;; a legacy provider, and the legacy provider protocol and operations over a
;;; native one.

(test native-operations-run-over-the-legacy-provider
  "A native consumer holding the object the tree provides sees no difference."
  (let* ((ctx (cordis:make-context))
         (path (format nil "/tmp/dsh-settings-bridge-~a.json" (random 1000000)))
         (provider (make-instance 'eikonal.harness.settings.settings:settings-file
                                  :ctx ctx :config (list :path path))))
    (unwind-protect
         (progn
           (settings-register provider ctx "bridge" (helper-schema))
           (settings-update provider "bridge" (list :theme "light"))
           (is (same (list :theme "light") (settings-get provider "bridge"))))
      (ignore-errors (delete-file path)))))

(test legacy-provider-hooks-and-operations-run-over-the-native-provider
  "A legacy caller holding a native provider sees the same state."
  (let* ((ctx (cordis:make-context))
         (provider (eikonal.harness.test-support.settings-testkit:make-memory-settings
                    :context ctx)))
    (is (eikonal.harness.settings.settings:settings-provider-writable-p provider))
    (is (null
         (eikonal.harness.settings.settings:settings-provider-load provider)))
    (eikonal.harness.settings.settings:settings-register provider ctx "bridge"
                                                         (helper-schema))
    (eikonal.harness.settings.settings:settings-update provider "bridge"
                                                       (list :theme "light"))
    (is (same (list :theme "light")
              (eikonal.harness.settings.settings:settings-get provider "bridge")))))
