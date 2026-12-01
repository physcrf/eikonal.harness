;;;; index.lisp --- the settings service definition
;;;;
;;;; Port of `packages/settings/settings/src/index.ts`.  The service is the
;;;; native one: a plain EIKONAL.HARNESS.NATIVE.SERVICE service, not a Cordis
;;;; service, whose registration context is a constructor argument.
;;;;
;;;; A provider stores one raw document of per-namespace sections; the base class
;;;; owns namespace registration, resolution, validation, change detection, and
;;;; the two commit events.  A plugin registers a schema and reads the resolved
;;;; value, which layers schema defaults, the registrant's composition base, and
;;;; the user document section, in that order.
;;;;
;;;; Eight differences from the original:
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice settings (cordis:service)' becomes SETTINGS-SERVICE.
;;;;     CONTEXT is a constructor argument, so no body resolves a service through
;;;;     `cordis:context-get'; ACTIVATE records the write-refusal teardown before
;;;;     loading and publishing, keeping every disposer, and DEACTIVATE runs them
;;;;     in reverse.  The class does not inherit `cordis:service', because the
;;;;     adapter provides the instance under the consumer-visible key and the
;;;;     framework would otherwise activate it a second time.  The two commit
;;;;     events still dispatch through the host's Cordis event bus, because that
;;;;     is where consumers register their observers.
;;;;
;;;;   Every entry point takes the reading context
;;;;     The original reads `this.ctx`, which Cordis' traceable proxy rebinds to
;;;;     the caller, so the registration a service makes belongs to the caller's
;;;;     fiber and unloading that plugin withdraws it.  There is no proxy here, so
;;;;     the context is an explicit argument — the convention EIKONAL.HARNESS.LLM.LLM's
;;;;     registry already follows.
;;;;
;;;;   There is no asynchrony, and with it no write queue
;;;;     Every method that answered a promise answers its value.  What that
;;;;     removes is the whole per-namespace write chain: it exists so two
;;;;     concurrent asynchronous writes apply in call order with each merging over
;;;;     the previous one's committed section, and a synchronous write has already
;;;;     finished before the next call begins.  The same is true of the watcher
;;;;     serialization, whose per-watcher promise chain existed so a slow stale
;;;;     invocation could not apply after a newer one.  A watcher callback is
;;;;     therefore invoked during the commit, contained exactly as a synchronous
;;;;     throw was.  The `stopped` flag stays, because a write can still arrive
;;;;     after the service's fiber is gone.
;;;;
;;;;   A registration is a class, and so is a watcher
;;;;     Both are state several operations mutate — a revision, a resolved value,
;;;;     a watcher list — which is the port's rule for choosing a class over a
;;;;     plist.
;;;;
;;;;   The owner scope is a class with generic functions
;;;;     The original returns an object literal of four methods.  Here it is a
;;;;     SETTINGS-SCOPE holding the registration and the provider, with one
;;;;     generic function per operation.
;;;;
;;;;   An empty object is +EMPTY-OBJECT+
;;;;     See OBJECT.LISP's header: the seam has to tell a patch of `{}` from a
;;;;     patch of null, and the port's null is the symbol `NULL'.
;;;;
;;;;   A stated member is a present key
;;;;     `undefined` is how a JavaScript object says a member was never given, so
;;;;     the descriptor's `base` and `user` appear only when the original would
;;;;     have stated them.  A caller asks with MEMBER, which is the port's
;;;;     spelling of the same question.
;;;;
;;;;   The INVARIANT rethrow is not ported
;;;;     The commit fan-out contains every listener failure except one coded
;;;;     `INVARIANT`, which is remembered and re-signalled once the rest have run.
;;;;     The only producer of that code is the `dsh-invariants` diagnostic
;;;;     service, which this port records as not ported, and the original's check
;;;;     reads a duck-typed `code` off any thrown value, so there is no condition
;;;;     type here for it to narrow to.  Containment itself — every listener runs,
;;;;     and one broken observer cannot wedge the commit path — is ported in full.

(in-package #:eikonal.harness.native.settings)

;;; ---------------------------------------------------------------------------
;;; Shared helpers
;;; ---------------------------------------------------------------------------

(defun %unimplemented (provider operation)
  "Report that PROVIDER implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :provider-class (class-name (class-of provider))
         :operation operation))

(defun detach (value)
  "A copy of VALUE sharing no structure with it.

`structuredClone` plus `deepFreeze` becomes this, which is the detaching copy both
were taken for; EIKONAL.HARNESS.UTIL.VALUES records that the freeze has no counterpart."
  (nth-value 0 (snapshot-json-value value)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service settings-service
    (:documentation
     "Abstract settings service, provided to the surrounding tree as `settings'.

Subclass it, implement the four provider hooks, and mount the subclass as one
native service.  One implementation per context: a second registration fails with
the adapter's duplicate-service condition.

CONTEXT is the registration context the service logs through and dispatches its
two events on.  It is a constructor argument, so no body resolves it from the
tree.  DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.

The `registration-order` slot exists because DESCRIBE promises registration
order, which a JavaScript Map has and a Common Lisp hash table does not.  The
`stopped` slot is set at teardown so a write arriving after the service is gone
is reported as disposed rather than as unregistered.

The class is a plain EIKONAL.HARNESS.NATIVE.SERVICE service, not a Cordis
service: the adapter provides the instance under the consumer-visible key, and a
framework service would be activated a second time by that provide.")
  ((registrations :initform (make-hash-table :test #'equal)
                  :accessor settings-registrations)
   (registration-order :initform '() :accessor settings-registration-order)
   (document :initform '() :accessor settings-document)
   (stopped :initform nil :accessor settings-stopped-p)
   (context :initarg :context :initform nil :reader settings-service-context)
   (disposers :initform '() :accessor settings-service-disposers)))

;;; ---------------------------------------------------------------------------
;;; The provider hooks
;;; ---------------------------------------------------------------------------

(defgeneric settings-provider-writable-p (provider)
  (:documentation
   "Whether SETTINGS-UPDATE may persist through PROVIDER.

A read-only provider refuses every write before it reaches PERSIST, so a
configuration surface can disable its write controls rather than fail a save.")
  (:method ((provider settings-service))
    (%unimplemented provider 'writable)))

(defgeneric settings-provider-document-path (provider)
  (:documentation
   "The absolute path of PROVIDER's user-editable document, or NIL.

Configuration surfaces use this only as availability metadata; the guarded open
operation resolves the path again.  A non-file provider leaves it NIL and exposes
no open-document affordance.")
  (:method ((provider settings-service))
    (declare (ignore provider))
    nil))

(defgeneric settings-provider-prepare-document (provider)
  (:documentation
   "Prepare PROVIDER's user-editable document for a native editor.

A file provider may materialize an absent document before returning its path; a
non-file provider answers the path it already has, which is NIL.")
  (:method ((provider settings-service))
    (settings-provider-document-path provider)))

(defgeneric settings-provider-load (provider)
  (:documentation
   "Read PROVIDER's current raw document, as a detached map of namespace to section.

The document's keys are namespace names and a section is an object of keys; see
OBJECT.LISP for both spellings.")
  (:method ((provider settings-service))
    (%unimplemented provider 'load)))

(defgeneric settings-provider-persist (provider ns section)
  (:documentation
   "Durably store NS's complete merged user SECTION.

SECTION is the section to store, not the resolved value: the composition base and
the schema's defaults are deliberately not baked into it, so a later change to
either is felt by the namespace.")
  (:method ((provider settings-service) ns section)
    (declare (ignore ns section))
    (%unimplemented provider 'persist)))

;;; ---------------------------------------------------------------------------
;;; Registrations and watchers
;;; ---------------------------------------------------------------------------

(defclass settings-registration ()
  ((ns :initarg :ns :reader registration-ns)
   (schema :initarg :schema :reader registration-schema)
   (base :initarg :base :initform nil :reader registration-base)
   (base-present :initarg :base-present :initform nil :reader registration-base-present)
   (applies :initarg :applies :initform :live :reader registration-applies)
   (validate :initarg :validate :initform nil :reader registration-validate)
   (resolved :initarg :resolved :initform nil :accessor registration-resolved)
   (revision :initform 0 :accessor registration-revision)
   (watchers :initform '() :accessor registration-watchers))
  (:documentation
   "One live namespace registration, owned by a registrant fiber.

REVISION is a monotonic counter over the namespace's RAW user section, bumped by
any change to what is stored, including one whose resolved value is unchanged —
adding an override equal to the composition base.  Editors carry it as an expected
revision to detect a concurrent write, and the document event carries it so
another editor learns a field went from inherited to overridden."))

(defclass settings-watcher ()
  ((callback :initarg :callback :reader watcher-callback)
   (active :initform t :accessor watcher-active))
  (:documentation
   "One observer of a namespace's resolved value.

ACTIVE is cleared by the disposer, and the invocation checks it, so an observer
removed between two commits is never invoked."))

(defclass settings-scope ()
  ((registration :initarg :registration :reader scope-registration)
   (provider :initarg :provider :reader scope-provider))
  (:documentation
   "One registrant's handle on its namespace.

The registration is held rather than looked up, which is what makes a read after
the registrant's fiber is gone still answer the last value it committed — the
original's own closure captures the registration the same way."))

;;; ---------------------------------------------------------------------------
;;; Reading the stored document
;;; ---------------------------------------------------------------------------

(defun stored-section (provider ns)
  "Return (VALUES SECTION PRESENT-P) for NS's raw user section.

PRESENT-P is NIL when the document states no section for NS, which is how a
descriptor tells \"no user layer\" from a section that resolved to nothing.  A
stored value that is not an object of keys signals, because only a malformed
document can produce one and every caller has a policy for it: a reload keeps the
last good value, a descriptor reports no user layer, and a write fails loud."
  (multiple-value-bind (section present) (object-field (settings-document provider) ns)
    (when present
      (unless (object-p section)
        (error 'stored-section-shape-error :namespace ns))
      (values section t))))

(defun resolve-registration (registration section present)
  "Resolve REGISTRATION's value from SECTION, which PRESENT says the document states.

An absent section is the original's `undefined`, and the composition base stands
alone then — which is why presence is an argument rather than a test on SECTION:
a section that is null (the symbol `NULL') or false (NIL) never reaches this
function, because STORED-SECTION refuses one.

The merged candidate is untyped by construction; the schema call is the runtime
validation that admits it into the namespace's type.  The owner's own check runs
on the admitted value, so it sees the defaults and the composition base exactly as
the owner will."
  (let* ((base (if (registration-base-present registration)
                   (registration-base registration)
                   nil))
         (value (funcall (registration-schema registration)
                         (schema-input (if present
                                           (merge-layers base section)
                                           base)))))
    (let ((validate (registration-validate registration)))
      (when validate (funcall validate value)))
    value))

;;; ---------------------------------------------------------------------------
;;; Contained-failure diagnostics
;;; ---------------------------------------------------------------------------
;;; Each message is passed as an argument rather than as the control string, so a
;;; namespace holding a tilde cannot be read as format syntax.

(defun warn-watcher-failure (provider ns condition)
  "Report one contained watcher failure."
  (let ((logger (cordis:context-logger (settings-service-context provider))))
    (cordis:logger-warn logger "~a" (format nil "settings: watcher for ~s failed" ns))
    (cordis:logger-warn logger "~a" condition)))

(defun warn-listener-failure (provider ns condition)
  "Report one contained listener failure."
  (let ((logger (cordis:context-logger (settings-service-context provider))))
    (cordis:logger-warn logger "~a"
                        (format nil "settings: a settings/updated listener for ~s failed" ns))
    (cordis:logger-warn logger "~a" condition)))

(defun warn-invalid-section (provider ns condition)
  "Report one stored section that the schema or the owner's check refused."
  (let ((logger (cordis:context-logger (settings-service-context provider))))
    (cordis:logger-warn logger "~a"
                        (format nil "settings: keeping last good ~s after invalid stored section"
                                ns))
    (cordis:logger-warn logger "~a" condition)))

;;; ---------------------------------------------------------------------------
;;; Contained fan-out
;;; ---------------------------------------------------------------------------
;;; Both reach the raw listener list rather than going through CONTEXT-EMIT,
;;; because that function stops at the first throwing listener and starves the
;;; ones behind it.  EIKONAL.HARNESS.LLM.LLM's own notification does the same.

(defun emit-document-updated (provider ns revision)
  "Fan `settings/document-updated` out, containing every listener failure."
  (let ((ctx (settings-service-context provider)))
    (dolist (listener (cordis:events-dispatch (cordis:context-events ctx)
                                               :emit 'settings/document-updated
                                               (list ns revision) ctx))
      (handler-case (funcall listener ns revision)
        (error (condition) (warn-listener-failure provider ns condition))))))

(defun emit-updated (provider ns next prev source)
  "Fan `settings/updated` out, containing every listener failure."
  (let ((ctx (settings-service-context provider)))
    (dolist (listener (cordis:events-dispatch (cordis:context-events ctx)
                                               :emit 'settings/updated
                                               (list ns next prev source) ctx))
      (handler-case (funcall listener ns next prev source)
        (error (condition) (warn-listener-failure provider ns condition))))))

;;; ---------------------------------------------------------------------------
;;; Commit
;;; ---------------------------------------------------------------------------

(defun bump-revision (provider registration before after)
  "Advance REGISTRATION's revision when its raw section changed, and announce it.

Deliberately independent of the resolved-value equality COMMIT-VALUE tests:
storing an override equal to the composition base leaves the resolved value alone
but changes what the document says, which is exactly what a configuration surface
must re-read."
  (unless (deep-equal-json before after)
    (incf (registration-revision registration))
    (emit-document-updated provider (registration-ns registration)
                           (registration-revision registration))))

(defun commit-value (provider registration next source)
  "Commit NEXT when it differs from the registration's resolved value.

The value is swapped, the observers are notified, and the event is emitted.  An
observer is invoked synchronously here and contained, which is what its promise
chain upstream amounts to once nothing can be interleaved."
  (let ((prev (registration-resolved registration)))
    (unless (deep-equal-json next prev)
      (setf (registration-resolved registration) next)
      (dolist (watcher (copy-list (registration-watchers registration)))
        (when (watcher-active watcher)
          (handler-case (funcall (watcher-callback watcher) next prev)
            (error (condition)
              (warn-watcher-failure provider (registration-ns registration) condition)))))
      (emit-updated provider (registration-ns registration) next prev source))))

;;; ---------------------------------------------------------------------------
;;; Writing
;;; ---------------------------------------------------------------------------

(defun write-setting (provider ns input mode &optional expected-revision)
  "Validate a write and apply it, in MODE, to NS's user section.

Every mode derives from the section as it stands now, never from whatever the
caller last saw, and the revision check belongs here for the same reason: the
caller's snapshot is what it is being compared against."
  (let* ((parsed (parse-settings-namespace ns))
         (verb (ecase mode (:merge "update") (:replace "replace") (:mutate "mutate")))
         (registration (gethash parsed (settings-registrations provider))))
    (unless registration
      (error 'namespace-unregistered-error :namespace parsed))
    (when (settings-stopped-p provider)
      (error 'service-disposed-error :namespace parsed))
    (unless (settings-provider-writable-p provider)
      (error 'provider-read-only-error :namespace parsed))
    (unless (or (eq mode :mutate) (object-p input))
      (error 'write-shape-error :verb verb :namespace parsed))
    ;; One walk both detaches the caller's object and rejects values JSON cannot
    ;; preserve, so nothing the caller may keep mutating reaches storage.
    (let* ((snapshot (snapshot-input input
                                     (lambda (label path)
                                       (error 'write-data-error
                                              :verb verb :namespace parsed
                                              :label label :path path))))
           (current (or (stored-section provider parsed) +empty-object+))
           (next-section (ecase mode
                           (:merge (merge-layers current snapshot))
                           (:replace snapshot)
                           (:mutate (reduce #'apply-path-op (object-field snapshot :ops)
                                            :initial-value current)))))
      (when (and expected-revision
                 (/= expected-revision (registration-revision registration)))
        (error 'settings-conflict-error
               :namespace parsed
               :expected expected-revision
               :actual (registration-revision registration)))
      (let ((next (resolve-registration registration next-section t)))
        (settings-provider-persist provider parsed next-section)
        ;; The write reached storage either way; the cache must say so.  Commit
        ;; only when this registration is still the namespace owner — a fiber
        ;; disposed mid-persist must not receive the notification.
        (setf (settings-document provider)
              (object-set (settings-document provider) parsed next-section))
        (when (and (eq (gethash parsed (settings-registrations provider)) registration)
                   (not (settings-stopped-p provider)))
          (bump-revision provider registration current next-section)
          (commit-value provider registration next :update))))))

(defun settings-update (provider ns patch &optional expected-revision)
  "Merge PATCH into NS's user layer, validate, persist, then commit and emit.

A validation failure signals before anything is persisted.  EXPECTED-REVISION is
the descriptor revision the caller read; a namespace that moved past it signals a
SETTINGS-CONFLICT-ERROR rather than being overwritten."
  (write-setting provider ns patch :merge expected-revision))

(defun settings-replace (provider ns section &optional expected-revision)
  "Replace NS's user section wholesale, validate, persist, then commit and emit.

Keys absent from SECTION fall back to the composition base and the schema
defaults, so replacing with an empty object re-inherits everything."
  (write-setting provider ns section :replace expected-revision))

(defun settings-mutate (provider ns ops &optional expected-revision)
  "Apply path-addressed edits to NS's user section, validate, persist, then commit.

The ops are applied to the section as it stands when the write runs, so a caller
never has to restate fields it did not touch — and cannot delete fields it never
saw.  This is the write path for any caller holding a redacted view; REPLACE
remains the wholesale reset."
  (let ((parsed (parse-settings-namespace ns)))
    (unless (and (vectorp ops) (eq (array-element-type ops) t))
      (error 'mutate-ops-shape-error :namespace parsed))
    (loop for op across ops
          do (unless (and (object-p op)
                          (member (settings-path-op-kind op) '(:set :unset)))
               (error 'mutate-op-shape-error :namespace parsed))
             (let ((path (settings-path-op-path op)))
               (unless (and (vectorp path)
                            (eq (array-element-type path) t)
                            (loop for part across path
                                  always (or (symbolp part) (stringp part))))
                 (error 'mutate-path-shape-error :namespace parsed))))
    (write-setting provider parsed (list :ops ops) :mutate expected-revision)))

;;; ---------------------------------------------------------------------------
;;; The owner-facing handle
;;; ---------------------------------------------------------------------------

(defgeneric settings-scope-get (scope)
  (:documentation
   "SCOPE's current resolved value: schema defaults, then the composition base,
then the user layer.")
  (:method ((scope settings-scope))
    (registration-resolved (scope-registration scope))))

(defgeneric settings-scope-resolved (scope)
  (:documentation
   "SCOPE's current resolved value as a RESOLVED-CONFIG object.

SETTINGS-SCOPE-GET stays the wire-compatible plist answer; this is the typed view
for a consumer that wants a section accessor without knowing the layer.")
  (:method ((scope settings-scope))
    (make-resolved-config (registration-resolved (scope-registration scope)))))

(defgeneric settings-scope-watch (scope callback)
  (:documentation
   "Observe committed changes to SCOPE's resolved value.

CALLBACK is invoked with the next and previous values after each commit, and a
throw is contained and logged rather than reaching the commit.  The result is the
disposer that removes this observer; after it runs the callback is never invoked
again.")
  (:method ((scope settings-scope) callback)
    (let* ((registration (scope-registration scope))
           (watcher (make-instance 'settings-watcher :callback callback)))
      (setf (registration-watchers registration)
            (append (registration-watchers registration) (list watcher)))
      (lambda ()
        (setf (watcher-active watcher) nil)
        (setf (registration-watchers registration)
              (remove watcher (registration-watchers registration)))
        nil))))

(defgeneric settings-scope-update (scope patch &optional expected-revision)
  (:documentation
   "Merge PATCH into SCOPE's user layer and persist it.

PATCH is an object of JSON-compatible data; a value that is not rejects with its
path before anything persists.")
  (:method ((scope settings-scope) patch &optional expected-revision)
    (settings-update (scope-provider scope)
                     (registration-ns (scope-registration scope))
                     patch expected-revision)))

(defgeneric settings-scope-replace (scope section &optional expected-revision)
  (:documentation
   "Replace SCOPE's user section wholesale.

Keys absent from SECTION re-inherit the composition base and the schema defaults,
which makes `replace` with an empty object the reset path a merge cannot express.")
  (:method ((scope settings-scope) section &optional expected-revision)
    (settings-replace (scope-provider scope)
                      (registration-ns (scope-registration scope))
                      section expected-revision)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun settings-register (provider ctx ns schema &optional options)
  "Register SCHEMA for NS and answer the owner's SETTINGS-SCOPE.

CTX is the registering context, so the registration is an effect on its fiber:
disposing that fiber removes the namespace and its observers.  OPTIONS is a plist
whose `:base` is the composition layer resolved below the user layer, `:applies`
is the owner's effect timing, and `:validate` is a check for constraints the
schema cannot express.

A stored section the schema or the check refuses fails the registration itself,
which is the earliest point where either can judge it and the only one at which
there is no last good value to keep.  A duplicate namespace fails loud, because
the second registrant would silently take the first one's place."
  (let ((parsed (parse-settings-namespace ns))
        (options (make-settings-options options)))
    (when (gethash parsed (settings-registrations provider))
      (error 'namespace-duplicate-error :namespace parsed))
    (let ((registration
            (make-instance 'settings-registration
                           :ns parsed
                           :schema schema
                           :base (settings-options-base options)
                           :base-present (settings-options-base-present-p options)
                           :applies (or (settings-options-applies options) :live)
                           :validate (settings-options-validate options))))
      (setf (registration-resolved registration)
            (multiple-value-bind (section present) (stored-section provider parsed)
              (resolve-registration registration section present)))
      (cordis:context-effect
       ctx
       (lambda ()
         (setf (gethash parsed (settings-registrations provider)) registration)
         (setf (settings-registration-order provider)
               (append (settings-registration-order provider) (list parsed)))
         (lambda ()
           (remhash parsed (settings-registrations provider))
           (setf (settings-registration-order provider)
                 (remove parsed (settings-registration-order provider) :test #'equal))
           nil))
       (format nil "settings.register(~s)" parsed))
      (make-instance 'settings-scope :registration registration :provider provider))))

(defun unloading-p (ctx)
  "Whether CTX's own fiber is tearing down, rather than losing the settings service.

A consumer's teardown must not re-derive anything from the configuration it is
releasing, so the fallback work below is suppressed while its fiber unloads.  A
disposed fiber has no uid left, and one being unloaded still reports :UNLOADING
while its disposers run."
  (let ((fiber (cordis:context-fiber ctx)))
    (or (null (cordis:fiber-uid fiber))
        (member (cordis:fiber-state fiber) '(:unloading :disposed)))))

(defun settings-install-section (provider ctx ns schema entry hooks &key owner)
  "Attach one optional-settings consumer to PROVIDER.

The consumer registers its composition ENTRY as the base layer while the provider
is present, then falls back to that entry if the provider detaches.  HOOKS is a
plist holding `:set-source`, which receives a thunk answering the currently
authoritative value, and `:on-change`, which re-judges anything derived from it;
`:validate` is passed through to SETTINGS-REGISTER.

CTX is the registering context and OWNER the consumer whose unload suppresses the
fallback, defaulting to CTX.  The two differ when a consumer installs its section
from a narrower injection context, which is the original's own shape: the
registration then belongs to the injection fiber while the unloading check follows
the consumer."
  (let* ((owner (or owner ctx))
         (hooks (make-settings-hooks hooks))
         (options (if (settings-hooks-validate hooks)
                      (list :base entry :validate (settings-hooks-validate hooks))
                      (list :base entry)))
         (scope (settings-register provider ctx ns schema options)))
    (funcall (settings-hooks-set-source hooks) (lambda () (settings-scope-get scope)))
    (cordis:context-effect
     ctx
     (lambda ()
       (lambda ()
         ;; Losing the provider leaves the consumer running; unloading the
         ;; consumer does not, so only the former needs fallback work.
         (unless (unloading-p owner)
           (funcall (settings-hooks-set-source hooks) (lambda () entry))
           (funcall (settings-hooks-on-change hooks)))
         nil))
     (format nil "settings.installSection(~s)" ns))
    (funcall (settings-hooks-on-change hooks))
    (settings-scope-watch
     scope
     (lambda (next prev)
       (declare (ignore next prev))
       (unless (unloading-p owner)
         (funcall (settings-hooks-on-change hooks)))))
    scope))

;;; ---------------------------------------------------------------------------
;;; Description
;;; ---------------------------------------------------------------------------

(defun settings-describe (provider &optional options)
  "Describe every registered namespace for a configuration surface.

The result is a vector of descriptor plists in registration order, including the
composition base and the raw user layers so a form can mark which fields the user
overrode and what a reset returns to.  OPTIONS is a plist; `:redact-secrets` t
strips every `role('secret')` field from all three layers and enumerates the
positions instead, which every wire surface must pass.

A malformed stored section already warned at publish and kept the last good
resolved value; describing it as having no user layer keeps this read total."
  (let ((redact (settings-options-redact-secrets (make-settings-options options)))
        (descriptors '()))
    (dolist (ns (settings-registration-order provider))
      (let* ((registration (gethash ns (settings-registrations provider)))
             (base-present (registration-base-present registration))
             (base (registration-base registration))
             (descriptor (list :ns ns
                               :schema (schemastery:schema-to-json
                                        (registration-schema registration))
                               :value (registration-resolved registration)
                               :revision (registration-revision registration)
                               :applies (registration-applies registration))))
        (multiple-value-bind (user present)
            (handler-case (stored-section provider ns)
              (error () (values nil nil)))
          (when base-present
            (setf descriptor (object-set descriptor :base (detach base))))
          (when present
            (setf descriptor (object-set descriptor :user (detach user))))
          (when redact
            (let* ((schema (registration-schema registration))
                   (redacted (redact-secrets schema (registration-resolved registration))))
              (setf descriptor (object-set descriptor :value
                                           (redacted-value-value redacted)))
              (when base-present
                (setf descriptor
                      (object-set descriptor :base
                                  (redacted-value-value
                                   (redact-secrets schema (detach base))))))
              (when present
                (setf descriptor
                      (object-set descriptor :user
                                  (redacted-value-value
                                   (redact-secrets schema (detach user))))))
              (setf descriptor (object-set descriptor :secrets
                                           (redacted-value-secrets redacted)))))
          (push descriptor descriptors))))
      (coerce (nreverse descriptors) 'vector)))

(defun settings-get (provider ns)
  "Read one registered namespace's resolved value, or NIL while unregistered."
  (let ((registration (gethash (parse-settings-namespace ns)
                               (settings-registrations provider))))
    (and registration (registration-resolved registration))))

;;; ---------------------------------------------------------------------------
;;; Publishing
;;; ---------------------------------------------------------------------------

(defun settings-publish (provider document &optional (source :provider))
  "Commit a complete raw document observed in storage.

Each registered namespace re-resolves; a section the schema refuses keeps that
namespace's last good value and warns, and the other namespaces still commit.  A
section belonging to no registered namespace is preserved untouched, so a plugin
that is unloaded and reloaded finds its stored configuration where it left it.

SOURCE is the change origin, `:update` or `:provider`, and defaults to the
provider because that is what a storage change is."
  (let ((before (make-hash-table :test #'equal)))
    ;; Every raw section is read BEFORE the document is swapped, so the revision
    ;; bump below compares what was stored with what now is.
    (dolist (ns (settings-registration-order provider))
      (setf (gethash ns before)
            (handler-case (stored-section provider ns)
              ;; A malformed stored section is not a readable "before"; treating
              ;; it as absent still bumps against any well-formed replacement.
              (error () nil))))
    (setf (settings-document provider) document)
    (dolist (ns (settings-registration-order provider))
      (let ((registration (gethash ns (settings-registrations provider))))
        (block continue
          (let ((next (handler-case
                          (multiple-value-bind (section present)
                              (stored-section provider ns)
                            (resolve-registration registration section present))
                        (error (condition)
                          (warn-invalid-section provider ns condition)
                          (return-from continue)))))
            (bump-revision provider registration
                           (gethash ns before) (stored-section provider ns))
            (commit-value provider registration next source)))))))

;;; ---------------------------------------------------------------------------
;;; Activate and deactivate
;;; ---------------------------------------------------------------------------

(defmethod activate ((provider settings-service))
  "Record the write-refusal teardown, then load and publish the provider's document.

The teardown is recorded before the load so a disposal that arrives during the
load still refuses new writes.  The load is deliberately not contained: a
document that exists and cannot be read or parsed must fail the activation rather
than be silently ignored or overwritten.

Every disposer this service owns is stored on the instance, and DEACTIVATE runs
them in reverse registration order.  A provider with its own initialization runs
it in its own ACTIVATE method, which calls this one after the resolved storage
facts are in place."
  (setf (settings-service-disposers provider)
        (list (lambda ()
                (setf (settings-stopped-p provider) t)
                nil)))
  (setf (settings-stopped-p provider) nil)
  (settings-publish provider (settings-provider-load provider))
  provider)

(defmethod deactivate ((provider settings-service))
  "Run every disposer this service owns, in reverse registration order.

Safe after a partial ACTIVATE: the stopped flag is set even when the load that
activation attempted signalled, so a write arriving after a failed mount is
reported as disposed rather than as unregistered."
  (dolist (dispose (reverse (settings-service-disposers provider)))
    (funcall dispose))
  (setf (settings-service-disposers provider) '())
  (setf (settings-stopped-p provider) t)
  (values))

;;; ---------------------------------------------------------------------------
;;; Legacy bridge: the native operations over the legacy classes
;;; ---------------------------------------------------------------------------
;;; The tree row is not swapped yet, so a native consumer can still be handed the
;;; legacy provider the standard driver mounts.  Every native accessor and every
;;; native provider hook therefore dispatches onto the legacy class through the
;;; legacy accessor of the same role, so both spellings see one state.

(defmethod settings-registrations
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings::settings-registrations provider))

(defmethod (setf settings-registrations)
    (value (provider eikonal.harness.settings.settings:settings))
  (setf (eikonal.harness.settings.settings::settings-registrations provider) value))

(defmethod settings-registration-order
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings::settings-registration-order provider))

(defmethod (setf settings-registration-order)
    (value (provider eikonal.harness.settings.settings:settings))
  (setf (eikonal.harness.settings.settings::settings-registration-order provider) value))

(defmethod settings-document
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings::settings-document provider))

(defmethod (setf settings-document)
    (value (provider eikonal.harness.settings.settings:settings))
  (setf (eikonal.harness.settings.settings::settings-document provider) value))

(defmethod settings-stopped-p
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings::settings-stopped-p provider))

(defmethod (setf settings-stopped-p)
    (value (provider eikonal.harness.settings.settings:settings))
  (setf (eikonal.harness.settings.settings::settings-stopped-p provider) value))

(defmethod settings-service-context
    ((provider eikonal.harness.settings.settings:settings))
  (cordis:service-ctx provider))

(defmethod settings-provider-writable-p
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings:settings-provider-writable-p provider))

(defmethod settings-provider-document-path
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings:settings-provider-document-path provider))

(defmethod settings-provider-prepare-document
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings:settings-provider-prepare-document provider))

(defmethod settings-provider-load
    ((provider eikonal.harness.settings.settings:settings))
  (eikonal.harness.settings.settings:settings-provider-load provider))

(defmethod settings-provider-persist
    ((provider eikonal.harness.settings.settings:settings) ns section)
  (eikonal.harness.settings.settings:settings-provider-persist provider ns section))

;;; ---------------------------------------------------------------------------
;;; Legacy bridge: the legacy operations over the native classes
;;; ---------------------------------------------------------------------------
;;; The other direction, so a legacy caller that still reaches the seam through
;;; its own package sees a native provider the way it saw a legacy one.  The
;;; legacy seam's plain functions read and write the four internal accessors, and
;;; its notifier reads the framework's SERVICE-CTX, so both a reader and a SETF
;;; method are needed where the slot is mutable.

(defmethod eikonal.harness.settings.settings::settings-registrations
    ((provider settings-service))
  (settings-registrations provider))

(defmethod (setf eikonal.harness.settings.settings::settings-registrations)
    (value (provider settings-service))
  (setf (settings-registrations provider) value))

(defmethod eikonal.harness.settings.settings::settings-registration-order
    ((provider settings-service))
  (settings-registration-order provider))

(defmethod (setf eikonal.harness.settings.settings::settings-registration-order)
    (value (provider settings-service))
  (setf (settings-registration-order provider) value))

(defmethod eikonal.harness.settings.settings::settings-document
    ((provider settings-service))
  (settings-document provider))

(defmethod (setf eikonal.harness.settings.settings::settings-document)
    (value (provider settings-service))
  (setf (settings-document provider) value))

(defmethod eikonal.harness.settings.settings::settings-stopped-p
    ((provider settings-service))
  (settings-stopped-p provider))

(defmethod (setf eikonal.harness.settings.settings::settings-stopped-p)
    (value (provider settings-service))
  (setf (settings-stopped-p provider) value))

(defmethod cordis:service-ctx ((provider settings-service))
  "The registration context, so a legacy caller that reads SERVICE-CTX answers it.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (settings-service-context provider))

(defmethod eikonal.harness.settings.settings:settings-provider-writable-p
    ((provider settings-service))
  (settings-provider-writable-p provider))

(defmethod eikonal.harness.settings.settings:settings-provider-document-path
    ((provider settings-service))
  (settings-provider-document-path provider))

(defmethod eikonal.harness.settings.settings:settings-provider-prepare-document
    ((provider settings-service))
  (settings-provider-prepare-document provider))

(defmethod eikonal.harness.settings.settings:settings-provider-load
    ((provider settings-service))
  (settings-provider-load provider))

(defmethod eikonal.harness.settings.settings:settings-provider-persist
    ((provider settings-service) ns section)
  (settings-provider-persist provider ns section))
