;;;; plugin.lisp --- the recovery plugin and its two decisions
;;;;
;;;; Port of the plugin half of
;;;; `compaction-image-offload/tests/image-offload.spec.ts' — `describe(\'compaction-image-offload\')'.
;;;; The original's cases drive a whole agent loop with an LLM adapter and
;;;; `@deepseek-ai/dsh-compaction-basic' plus `@deepseek-ai/dsh-token-meter', the
;;;; last of which this build does not carry (see log.md §4.6); what is ported here
;;;; is what the plugin itself decides, exercised through the two exported
;;;; functions its listeners call, plus the mount and withdrawal of its
;;;; fiber-scoped registrations.  The adaptations are stated once here:
;;;;
;;;;   * the original's `logs one exact image selection and retries without
;;;;     replacing the message', `counts the adapter prefix …', and
;;;;     `advances across consecutive failures …' cases observe the decision through
;;;;     a failed HTTP-shaped request; here the same decisions are made directly
;;;;     on the listener payload;
;;;;   * `removes the recovery listener when its plugin is disposed' is ported as
;;;;     the projection's withdrawal, which is the observable half of the same
;;;;     fiber scope; the waterfall's own withdrawal is EIKONAL.HARNESS.CORDIS's tested
;;;;     behavior and not re-tested here;
;;;;   * `leaves every other failure to downstream recovery' and `delegates
;;;;     IMAGE_OFFLOAD_REQUIRED once nothing remains to offload' are ported in
;;;;     full, for both listeners.
;;;;
;;;; The native service is mounted through the compat bridge with `:provide nil'.
;;;; Its session store and agent registry arrive through HOST-SERVICE and its
;;;; listener capability through LISTENER-CAPABILITY, so no atom resolves a
;;;; service through `cordis:context-get'.  Disposing the mounted fiber runs the
;;;; service's DEACTIVATE, which withdraws the projection registration and both
;;;; listeners; the mount case observes the projection half, exactly as the
;;;; original's disposition case does.

(in-package #:eikonal.harness.native.compaction-image-offload/tests)

(in-suite image-offload-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (cordis:context-plugin ctx plugin)))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))

(defun mount-image-offload (ctx)
  "Mount the native image-offload service over CTX and answer its fiber.

The store and agent registry are the instances HOST-SERVICE resolves; the service
publishes nothing back to the tree, so the fixture needs only the fiber that owns
its lifecycle."
  (let ((service
          (make-compaction-image-offload-service
           :sessions (host-service ctx +sessions-service-name+)
           :agents (host-service ctx +agents-service-name+)
           :context ctx
           :on (listener-capability ctx))))
    (let ((fiber (cordis:context-plugin
                  ctx 'native-context-plugin
                  (list :services (list service) :provide nil))))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber))
      fiber)))

(defun plugin-context ()
  "A context carrying the two services the service takes as constructor arguments."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (plug ctx 'agent-registry)
    ctx))

(defun store-of (ctx)
  "The session store mounted on CTX."
  (cordis:context-get ctx +sessions-service-name+))

(defun stub-agent (session)
  "The minimum agent the recovery listener reads: one owning a session."
  (make-instance 'eikonal.harness.native.agent:agent
                 :id "agent-1"
                 :session session
                 :inbox nil
                 :ctx nil))

(defun image-offload-failure (&optional (count 1))
  "One typed IMAGE_OFFLOAD_REQUIRED failure naming COUNT retained occurrences."
  (make-llm-error "image budget" +image-offload-required-code+ :offload-images count))

;;; ---------------------------------------------------------------------------
;;; The mount
;;; ---------------------------------------------------------------------------

(test mounts-the-projection-and-withdraws-it-with-the-fiber
  (let* ((ctx (plugin-context))
         (store (store-of ctx)))
    (is (null (projection-list-find (session-store-message-projections store)
                                    :image/offload)))
    (let ((fiber (mount-image-offload ctx)))
      (is (not (null (projection-list-find (session-store-message-projections store)
                                           :image/offload))))
      (cordis:fiber-dispose fiber)
      (is (null (projection-list-find (session-store-message-projections store)
                                      :image/offload))))))

;;; ---------------------------------------------------------------------------
;;; The summary listener
;;; ---------------------------------------------------------------------------

(test the-summary-listener-records-an-omission-and-asks-for-a-retry
  (let* ((session (offload-session))
         (source (append-input session (vector (image-block) (text-block "keep"))))
         (payload (list :session session
                        :source-event-seqs (vector (event-seq source))
                        :error (image-offload-failure 1))))
    (is (eq t (offload-recover-summary-error payload (lambda () :delegated))))
    (is (= 1 (length (decisions session))))
    (is (deep-equal-json
         (vector (make-image-offload-target (event-seq source) (vector 0)))
         (getf (first (decisions session)) :targets)))))

(test the-summary-listener-delegates-an-unrelated-failure
  (let* ((session (offload-session))
         (source (append-input session (vector (image-block))))
         (seqs (vector (event-seq source))))
    ;; A failure with another code is not this plugin's.
    (is (eq :delegated
            (offload-recover-summary-error
             (list :session session :source-event-seqs seqs
                   :error (make-llm-error "other" "SOMETHING_ELSE" :offload-images 1))
             (lambda () :delegated))))
    ;; A plain condition is not a typed LLM failure.
    (is (eq :delegated
            (offload-recover-summary-error
             (list :session session :source-event-seqs seqs
                   :error (make-condition 'simple-error :format-control "boom"))
             (lambda () :delegated))))
    (is (null (decisions session)))))

(test the-summary-listener-rethrows-an-already-aborted-signal
  (let* ((session (offload-session))
         (source (append-input session (vector (image-block))))
         (signal (eikonal.harness.util.timeout:make-abort-signal))
         (reason (make-condition 'simple-error :format-control "cancelled")))
    (eikonal.harness.util.timeout:abort-signal-abort signal reason)
    (is (eq reason
            (handler-case
                (progn (offload-recover-summary-error
                        (list :session session
                              :source-event-seqs (vector (event-seq source))
                              :error (image-offload-failure 1)
                              :signal signal)
                        (lambda () :delegated))
                       nil)
              (error (condition) condition))))
    ;; The abort wins before anything is recorded.
    (is (null (decisions session)))))

;;; ---------------------------------------------------------------------------
;;; The request listener
;;; ---------------------------------------------------------------------------

(test the-request-listener-retries-when-an-image-offload-failure-remains
  (let* ((session (offload-session))
         (source (append-input session (vector (image-block) (text-block "keep"))))
         (payload (list :agent (stub-agent session)
                        :failure (llm-error-failure (image-offload-failure 1)))))
    (is (equal '(:kind :retry)
               (offload-recover-request-error payload (lambda () :delegated))))
    (is (= 1 (length (decisions session))))
    (is (deep-equal-json
         (vector (make-image-offload-target (event-seq source) (vector 0)))
         (getf (first (decisions session)) :targets)))))

(test the-request-listener-delegates-when-nothing-remains-to-offload
  ;; The failure names occurrences, but the only message carries no image, so
  ;; nothing remains and the downstream owns the decision.
  (let* ((session (offload-session))
         (payload (list :agent (stub-agent session)
                        :failure (llm-error-failure (image-offload-failure 1)))))
    (append-input session (vector (text-block "no images")))
    (is (eq :delegated (offload-recover-request-error payload (lambda () :delegated))))
    (is (null (decisions session))))
  ;; A failure that is not this plugin's delegates too.
  (let* ((session (offload-session))
         (payload (list :agent (stub-agent session)
                        :failure (list :code "OTHER" :offload-images 1))))
    (is (eq :delegated (offload-recover-request-error payload (lambda () :delegated))))
    (is (null (decisions session)))))
