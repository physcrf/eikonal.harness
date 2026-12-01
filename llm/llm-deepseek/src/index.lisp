;;;; index.lisp --- the Cordis plugin
;;;;
;;;; Port of `index.ts`.  One plugin with one job: read whichever configuration
;;;; generation is authoritative right now, register one provider route with the
;;;; adapter that serves it, and hand that adapter the per-request resolution
;;;; hooks.  Nothing here knows a wire protocol; every fact it reads comes from a
;;;; seam this port has.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `export const name`, `export const inject`, and `apply(ctx, config)` are
;;;;     one Cordis plugin here.  CORDIS:DEFPLUGIN registers the metadata on the
;;;;     function's name symbol, so the name a configuration row writes is that
;;;;     symbol's hyphenated form and the inject list is read at load time.  The
;;;;     `Config` schema becomes the same macro's `:config`, which is the
;;;;     validator the framework runs before the body.
;;;;
;;;;   There is no asynchrony
;;;;     `resolveApiKey` and `prepareExtensions` answer promises upstream.  Every
;;;;     service they consult — the credentials store, the launch environment, the
;;;;     extension registry — answers synchronously here, so both are plain
;;;;     functions and the adapter's own call sites are synchronous too.
;;;;
;;;;   The memo needs two flags, not a sentinel
;;;;     `raw === lastRaw && lastGood !== undefined` distinguishes "never
;;;;     resolved" from "resolved to this".  NIL cannot carry that distinction,
;;;;     being both the unbound value and the empty configuration, so RAW-SEEN and
;;;;     GOOD-SEEN carry it.
;;;;
;;;;   The attachment store and the filesystem are strings
;;;;     `ctx.get('attachments')` and `ctx.get('fs')` name services this port does
;;;;     not have.  EIKONAL.HARNESS.LLM.LLM already reaches both by those strings, and the two
;;;;     operations the adapter asks of them are generic functions a provider
;;;;     writes a method on.  The other three service names are imported symbols,
;;;;     because a context matches a symbol-registered service by the caller's own
;;;;     symbol and by nothing else, and each is read with `ctx.get` — the
;;;;     reflection store, not the property read; see %OPTIONAL-SERVICE.
;;;;
;;;;   The image-access bridge names the store read itself
;;;;     `resolveImageAttachmentAccess(attachments, …)` reads the host path through
;;;;     the store's own `imageHostPath` method.  The store is an opaque value
;;;;     here, so the bridge is built from EIKONAL.HARNESS.LLM.LLM's
;;;;     ATTACHMENT-STORE-FILE-HOST-PATH.
;;;;
;;;;   The default extension answer states no fields
;;;;     `{ fields: {}, accept: () => {} }` is a plist whose :FIELDS is the empty
;;;;     list, which is how this port spells "no contributed fields" — the
;;;;     registry answers the same empty list when no provider contributes.
;;;;
;;;;   The settings section registers on the injection fiber
;;;;     `settingsCtx.settings.installSection(ctx, …)` keeps its section while the
;;;;     settings service is present and falls back to the composition entry when
;;;;     it goes away.  The registration therefore belongs to the injection fiber
;;;;     while the unloading check follows the consumer, which is what
;;;;     SETTINGS-INSTALL-SECTION's two context arguments are for.

(in-package #:eikonal.harness.llm.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +provider-id+ "deepseek-official"
  :test #'equalp
  :documentation "The provider route this plugin registers.

Not exported: the route is a fact about the adapter, and a consumer reads it back
from the LLM service rather than from this package.")

(alexandria:define-constant +settings-ns+ "llm-deepseek"
  :test #'equalp
  :documentation "The settings namespace this plugin's section is stored under.

The plugin's own name, which is also the section key a user's settings document
shows.  A DEFPARAMETER rather than a DEFCONSTANT because the value is a string.")

;;; ---------------------------------------------------------------------------
;;; Service seams
;;; ---------------------------------------------------------------------------

(defun %optional-service (ctx name)
  "The service NAME as CTX reads it with `ctx.get`, or NIL when nothing provides it.

`ctx.get` reads the reflection store, which every context in one isolation scope
shares, so a service a sibling plugin provided is visible and an unprovided name
is simply absent.  The property read — CONTEXT-GET — walks the reading fiber's
chain instead and so sees only what is provided at or above it, which is why it
is not the counterpart of this call."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx name))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(cordis:defplugin-class llm-deepseek () ()
  :inject '(llm)
  :config #'validate-config)

(defmethod cordis:activate ((plugin llm-deepseek) scope)
  "Register DeepSeek with protocol selection and request-local settings and credentials.

CONFIG is the composition entry, already validated and defaulted by the schema.
The plugin resolves it once here, which is where a bad composition fails loud, and
again on every operation: a settings section committed later reaches the next
request without re-registration, and the one fact per-request resolution cannot
refresh — the retry policy the registry captures — is re-read by an observer."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (config (cordis:lifecycle-plugin-config plugin))
         (current (lambda () config))
        (last-raw nil)
        (raw-seen nil)
        (last-good nil)
        (good-seen nil)
        (user-id nil))
    (labels
        ((options ()
           "The current configuration generation, validated and detached.

Every credential and endpoint fact comes from one resolution, so a request can
never pair a stale endpoint with a newer key.  A generation that fails a
beyond-schema bound keeps the last good facts and says so once per bad snapshot:
static composition resolves before anything registers, so this branch only ever
sees a live settings section."
           (let ((raw (funcall current)))
             (when (and raw-seen good-seen (eq raw last-raw))
               (return-from options last-good))
             (handler-case
                 (let ((next (resolve-adapter-options
                              raw (eikonal.harness.util.launch-environment:launch-environment-of ctx))))
                   (setf last-raw raw)
                   (setf raw-seen t)
                   (setf last-good next)
                   (setf good-seen t)
                   next)
               (error (condition)
                 (unless good-seen (error condition))
                 (setf last-raw raw)
                 (setf raw-seen t)
                 (let ((logger (cordis:context-logger ctx)))
                   (cordis:logger-error
                    logger "~a"
                    "llm-deepseek: keeping the last good configuration after an invalid settings section")
                   (cordis:logger-error logger "~a" condition))
                 last-good))))
         (resolve-api-key (connection)
           "One request's bearer token, resolved from the caller's own snapshot.

A configured credentials seam ranks against its managed store; without one the
launching environment is the whole credential plane.  REF travels with the
endpoint on purpose, so the diagnostic always names the setting to change and
never any part of the secret."
           (let* ((ref (connection-api-key-env connection))
                  (store (%optional-service ctx 'credentials))
                  (environment (eikonal.harness.util.launch-environment:launch-environment-of ctx)))
             (if store
                 (let ((hit (eikonal.harness.credentials.credentials:credential-resolve store ref)))
                   (when hit
                     (return-from resolve-api-key
                       (eikonal.harness.llm.llm:assert-usable-api-key
                        (eikonal.harness.credentials.credentials:resolved-credential-value hit)
                        "llm-deepseek" ref))))
                 (let* ((entry (eikonal.harness.util.launch-environment:launch-environment-get
                                environment ref))
                        (value (and entry
                                    (eikonal.harness.util.launch-environment:launch-environment-entry-value
                                     entry))))
                   (when (and value (plusp (length value)))
                     (return-from resolve-api-key
                       (eikonal.harness.llm.llm:assert-usable-api-key value "llm-deepseek" ref)))))
             (error (eikonal.harness.llm.llm:make-llm-error
                     (format nil
                             "llm-deepseek: no API key for provider route ~s; store ~a through the credentials service (the web Models page writes it), or export ~a in the launching environment"
                             +provider-id+ ref ref)
                     "MISSING_CREDENTIAL"))))
         (resolve-user-id ()
           "The harness home's anonymous id, minted on first use and then memoized."
           (or user-id (setf user-id (eikonal.harness.identity.anonymous-user-id:get-or-create-anonymous-user-id)))))
      (options)
      (let ((adapter
              (make-deepseek-adapter
               (list
                :options #'options
                ;; The transport seam.  The schema is loose, so a host that
                ;; states a `:fetch' in the composition entry keeps it here and
                ;; the adapters call it; without one the seam's own refusal
                ;; stands (HTTP.LISP's NO-HTTP-TRANSPORT).
                :fetch (getf config :fetch)
                :on-replay-degrade
                (lambda (facts)
                  (cordis:logger-warn
                   (cordis:context-logger ctx) "~a"
                   (format nil
                           "llm-deepseek: unusable Messages replay state on assistant history for route \"~a/~a\"; sending provider-neutral content (~a)"
                           (getf facts :provider) (getf facts :model) (getf facts :reason))))
                :resolve-api-key #'resolve-api-key
                :resolve-user-id #'resolve-user-id
                :resolve-attachments (lambda () (%optional-service ctx "attachments"))
                :resolve-image-access
                (lambda (attachments ref)
                  (eikonal.harness.llm.llm:resolve-image-attachment-access
                   (lambda (ref)
                     (eikonal.harness.llm.llm:attachment-store-image-host-path attachments ref))
                   (lambda (host-path)
                     (let ((filesystem (%optional-service ctx "fs")))
                       (when filesystem
                         (eikonal.harness.llm.llm:filesystem-process-path-from-host-path
                          filesystem host-path))))
                   ref))
                :prepare-extensions
                (lambda (request)
                  (if (%optional-service ctx 'deepseek-llm-api-extensions)
                      (eikonal.harness.llm.deepseek-llm-api-extensions:api-extensions-prepare ctx request)
                      (list :fields '() :accept (lambda () nil))))))))
        (eikonal.harness.llm.llm:llm-register-configurable-providers
         ctx (list (list :provider +provider-id+ :display-name "DeepSeek"
                         :settings-ns +settings-ns+ :settings-path '())))
        (multiple-value-bind (dispose replace)
            (eikonal.harness.llm.llm:llm-register-adapter ctx (list +provider-id+) adapter)
          (declare (ignore dispose))
          (let ((registered-policy (connection-retry-policy (options))))
            (labels
                ((ensure-registration-facts ()
                   "Re-read the one fact per-request resolution cannot refresh.

The registry captures the retry policy at registration, so a changed policy needs
a replacement.  REPLACE swaps the route set in one synchronous registry section:
disposing and re-registering instead would publish an empty route set between the
two, and an observer that reacted to it would see this provider disappear and come
back."
                   (let ((policy (connection-retry-policy (options))))
                     (when (eikonal.harness.util.values:deep-equal-json policy registered-policy)
                       (return-from ensure-registration-facts nil))
                     (funcall replace (list +provider-id+))
                     (setf registered-policy policy))))
              (cordis:context-inject
               ctx (list 'settings)
               (lambda (settings-ctx settings-config)
                 (declare (ignore settings-config))
                 (eikonal.harness.settings.settings:settings-install-section
                  (cordis:context-get settings-ctx 'settings)
                  settings-ctx +settings-ns+ +config-schema+ config
                  (list :set-source (lambda (source) (setf current source))
                        :on-change #'ensure-registration-facts)
                  :owner ctx)))))))))
  nil)
