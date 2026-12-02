;;;; index.lisp --- the DeepSeek provider service
;;;;
;;;; Port of `index.ts`.  One service with one job: read whichever configuration
;;;; generation is authoritative right now, register one provider route with the
;;;; adapter that serves it, and hand that adapter the per-request resolution
;;;; hooks.  Nothing here knows a wire protocol; every fact it reads comes from a
;;;; seam this port has.
;;;;
;;;; Differences from the source port:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defplugin-class' with its `:inject' list and `CONFIG' validator
;;;;     becomes LLM-DEEPSEEK-SERVICE.  The registration context, the row's
;;;;     configuration, the transport capability, the optional settings,
;;;;     credentials, extension-registry, attachment-store, and filesystem
;;;;     instances are constructor arguments, so no body resolves a service
;;;;     through `cordis:context-get'.  ACTIVATE validates the configuration,
;;;;     builds the adapter, declares the configurable-provider directory,
;;;;     registers the route, installs the settings section when a settings
;;;;     instance was supplied, and keeps every disposer; DEACTIVATE runs them in
;;;;     reverse.
;;;;
;;;;   The settings section belongs to an injection context
;;;;     `settingsCtx.settings.installSection(ctx, …)' keeps its section while the
;;;;     settings service is present and falls back to the composition entry when
;;;;     it goes away.  The native service reproduces that lifetime with
;;;;     CORDIS:CONTEXT-INJECT over `settings': the section is installed on the
;;;;     child context, which is disposed when the settings provider goes away or
;;;;     when this service is torn down.  The provider instance itself is the
;;;;     constructor argument, so the callback never resolves a service.
;;;;
;;;;   There is no asynchrony
;;;;     `resolveApiKey' and `prepareExtensions' answer promises upstream.  Every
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
;;;;   The attachment store, filesystem, and extension registry are constructor
;;;;     arguments.  The source read them with `ctx.get' through the reflection
;;;;     store; here the composition supplies the instances, NIL when it has
;;;;     none, exactly as the sibling native providers do.
;;;;
;;;;   The image-access bridge names the store read itself
;;;;     `resolveImageAttachmentAccess(attachments, …)' reads the host path through
;;;;     the store's own `imageHostPath' method.  The store is an opaque value
;;;;     here, so the bridge is built from EIKONAL.HARNESS.LLM.LLM's
;;;;     ATTACHMENT-STORE-FILE-HOST-PATH.
;;;;
;;;;   The default extension answer states no fields
;;;;     `{ fields: {}, accept: () => {} }` is a plist whose :FIELDS is the empty
;;;;     list, which is how this port spells "no contributed fields" — the
;;;;     registry answers the same empty list when no provider contributes.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +provider-id+ "deepseek-official"
  :test #'equalp
  :documentation "The provider route this service registers.

Not exported: the route is a fact about the adapter, and a consumer reads it back
from the LLM service rather than from this package.")

(alexandria:define-constant +settings-ns+ "llm-deepseek"
  :test #'equalp
  :documentation "The settings namespace this service's section is stored under.

The service's own name, which is also the section key a user's settings document
shows.  A DEFCONSTANT rather than a DEFPARAMETER because the value is a string.")

(alexandria:define-constant +llm-deepseek-inject+
    (list 'eikonal.harness.native.llm:llm)
  :test #'equalp
  :documentation "The services this module requires, in the original's order.

The native service takes the registration context and the seam instances as
constructor arguments; this constant is the dependency spelling a composition
row writes.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defun validate-config (config)
  "Validate CONFIG against the service's schema.

The source plugin's CONFIG slot ran this before activation; ACTIVATE calls it
first, so an unusable composition entry mounts nothing and the refusal keeps the
framework's VALIDATION-ERROR shape."
  (schemastery:schema-validate +config-schema+ config))

(defun %assert-config (config)
  "Refuse CONFIG when the service's schema reports an issue, and answer it."
  (multiple-value-bind (validated issues) (validate-config config)
    (declare (ignore validated))
    (when issues
      (error 'cordis:validation-error :issues issues)))
  config)

(define-service llm-deepseek-service
    (:documentation
     "The DeepSeek provider, registered with the `llm' seam.

CONTEXT is the registration context the seam files every registration's disposer
on and whose launch environment supplies the credential fallback; CONFIGURATION
is the row's own composition entry; FETCH is the HTTP transport capability.
SETTINGS, CREDENTIALS, EXTENSIONS, ATTACHMENTS, and FS are the optional service
instances the resolution hooks read, NIL when the composition has none.  All of
them are constructor arguments, so the composition wires the dependencies instead
of the service resolving a service through a context.

DISPOSERS is what ACTIVATE registered and DEACTIVATE runs in reverse; ADAPTER is
the registered route's adapter, kept so a reader can reach it from a test or a
diagnostic.")
  ((context :initarg :context :reader llm-deepseek-service-context)
   (configuration :initarg :configuration :initform nil
                  :reader llm-deepseek-service-configuration)
   (fetch :initarg :fetch :initform nil :reader llm-deepseek-service-fetch)
   (settings :initarg :settings :initform nil :reader llm-deepseek-service-settings)
   (credentials :initarg :credentials :initform nil
                :reader llm-deepseek-service-credentials)
   (extensions :initarg :extensions :initform nil
               :reader llm-deepseek-service-extensions)
   (attachments :initarg :attachments :initform nil
                :reader llm-deepseek-service-attachments)
   (fs :initarg :fs :initform nil :reader llm-deepseek-service-fs)
   (adapter :initform nil :accessor llm-deepseek-service-adapter)
   (disposers :initform '() :accessor llm-deepseek-service-disposers)
   (settings-context :initform nil :accessor llm-deepseek-service-settings-context)))

(defmethod activate ((service llm-deepseek-service))
  "Register DeepSeek with protocol selection and request-local settings and credentials.

CONFIG is the composition entry, already validated here, which is where a bad
composition fails loud, and again on every operation: a settings section
committed later reaches the next request without re-registration, and the one
fact per-request resolution cannot refresh — the retry policy the registry
captures — is re-read by an observer."
  (let* ((ctx (llm-deepseek-service-context service))
         (config (%assert-config (or (llm-deepseek-service-configuration service) '())))
         (current (lambda () config))
         (last-raw nil)
         (raw-seen nil)
         (last-good nil)
         (good-seen nil)
         (user-id nil)
         (credentials (llm-deepseek-service-credentials service))
         (extensions (llm-deepseek-service-extensions service))
         (attachments (llm-deepseek-service-attachments service))
         (fs (llm-deepseek-service-fs service))
         (disposers '()))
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
                  (environment (eikonal.harness.util.launch-environment:launch-environment-of ctx)))
             (if credentials
                 (let ((hit (eikonal.harness.credentials.credentials:credential-resolve
                             credentials ref)))
                   (when hit
                     (return-from resolve-api-key
                       (eikonal.harness.native.llm:assert-usable-api-key
                        (eikonal.harness.credentials.credentials:resolved-credential-value hit)
                        "llm-deepseek" ref))))
                 (let* ((entry (eikonal.harness.util.launch-environment:launch-environment-get
                                environment ref))
                        (value (and entry
                                    (eikonal.harness.util.launch-environment:launch-environment-entry-value
                                     entry))))
                   (when (and value (plusp (length value)))
                     (return-from resolve-api-key
                       (eikonal.harness.native.llm:assert-usable-api-key value "llm-deepseek" ref)))))
             (error (eikonal.harness.native.llm:make-llm-error
                     (format nil
                             "llm-deepseek: no API key for provider route ~s; store ~a through the credentials service (the web Models page writes it), or export ~a in the launching environment"
                             +provider-id+ ref ref)
                     "MISSING_CREDENTIAL"))))
         (resolve-user-id ()
           "The harness home's anonymous id, minted on first use and then memoized."
           (or user-id (setf user-id (eikonal.harness.identity.anonymous-user-id:get-or-create-anonymous-user-id))))
         (resolve-attachments () attachments)
         (resolve-image-access (store ref)
           "The host path and model path one image attachment names, when both exist.

Both mappings must be present: a missing filesystem is a missing path, and the
image operation is read rather than the file one, exactly as upstream."
           (when (and store fs)
             (eikonal.harness.native.llm:resolve-image-attachment-access
              (lambda (ref)
                (eikonal.harness.native.llm:attachment-store-image-host-path store ref))
              (lambda (host-path)
                (eikonal.harness.native.llm:filesystem-process-path-from-host-path
                 fs host-path))
              ref)))
         (prepare-extensions (request)
           (if extensions
               (eikonal.harness.native.deepseek-llm-api-extensions:api-extensions-prepare
                ctx request)
               (list :fields '() :accept (lambda () nil)))))
      (options)
      (let ((adapter
              (make-deepseek-adapter
               (list
                :options #'options
                ;; The transport seam.  The schema is loose, so a host that
                ;; states a `:fetch' in the composition entry keeps it here and
                ;; the adapters call it; without one the seam's own refusal
                ;; stands (HTTP.LISP's NO-HTTP-TRANSPORT).
                :fetch (or (llm-deepseek-service-fetch service) (getf config :fetch))
                :on-replay-degrade
                (lambda (facts)
                  (cordis:logger-warn
                   (cordis:context-logger ctx) "~a"
                   (format nil
                           "llm-deepseek: unusable Messages replay state on assistant history for route \"~a/~a\"; sending provider-neutral content (~a)"
                           (getf facts :provider) (getf facts :model) (getf facts :reason))))
                :resolve-api-key #'resolve-api-key
                :resolve-user-id #'resolve-user-id
                :resolve-attachments #'resolve-attachments
                :resolve-image-access #'resolve-image-access
                :prepare-extensions #'prepare-extensions))))
        (setf (llm-deepseek-service-adapter service) adapter)
        (flet ((register-disposer (disposer)
                 "Record DISPOSER in registration order, visible to a partial rollback."
                 (setf disposers (append disposers (list disposer)))
                 (setf (llm-deepseek-service-disposers service) disposers)))
          (register-disposer
           (eikonal.harness.native.llm:llm-register-configurable-providers
            ctx (list (list :provider +provider-id+ :display-name "DeepSeek"
                            :settings-ns +settings-ns+ :settings-path '()))))
          (multiple-value-bind (dispose replace)
              (eikonal.harness.native.llm:llm-register-adapter ctx (list +provider-id+) adapter)
            (register-disposer dispose)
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
                       (when (eikonal.harness.util.values:deep-equal-json
                              policy registered-policy)
                         (return-from ensure-registration-facts nil))
                       (funcall replace (list +provider-id+))
                       (setf registered-policy policy))))
                (let ((settings (llm-deepseek-service-settings service)))
                  (when settings
                    (setf (llm-deepseek-service-settings-context service)
                          (cordis:context-inject
                           ctx (list 'settings)
                           (lambda (settings-ctx settings-config)
                             (declare (ignore settings-config))
                             (eikonal.harness.native.settings:settings-install-section
                              settings settings-ctx +settings-ns+ +config-schema+ config
                              (list :set-source (lambda (source) (setf current source))
                                    :on-change #'ensure-registration-facts)
                              :owner ctx)))))))))))
        (setf (llm-deepseek-service-disposers service) disposers))
    service))

(defmethod deactivate ((service llm-deepseek-service))
  "Withdraw the route and the directory entry, in reverse registration order.

The settings section lives on its own injection context, which the adapter's
fiber disposes with the rest of its children; freeing it here as well would run
the fallback against a service already gone."
  (dolist (dispose (reverse (llm-deepseek-service-disposers service)))
    (funcall dispose))
  (setf (llm-deepseek-service-disposers service) '())
  (setf (llm-deepseek-service-adapter service) nil)
  (values))
