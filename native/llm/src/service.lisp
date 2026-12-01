;;;; service.lisp --- the LLM service: an adapter registry and a streaming call
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/index.ts), the half that needs Cordis.
;;;;
;;;; The service half is three things.  A registry maps a provider route to the
;;;; adapter that streams it, and publishes an `llm/adapters-updated` notice
;;;; whenever the route set changes.  A model-call API resolves one route's exact
;;;; model metadata, materializes adapter-owned call defaults, and dispatches the
;;;; request, with the whole call wrapped in the `llm/stream` waterfall so a
;;;; listener can route, retry, or replay it.  Beside them sit the model-discovery
;;;; directory and the two seams through which the service reads the attachment
;;;; store and the filesystem without depending on either package.
;;;;
;;;; Twelve differences from the original:
;;;;
;;;;   Every entry point takes the reading context
;;;;
;;;;     The original reads `this.ctx`, which Cordis' traceable proxy rebinds to
;;;;     the caller, so an effect a service registers belongs to the caller's
;;;;     fiber and unloading that plugin withdraws its registrations.  There is no
;;;;     proxy here, so the reading context is an explicit first argument — the
;;;;     convention EIKONAL.HARNESS.CORDIS.TIMER's helpers already follow — and the service
;;;;     itself is resolved from it.  The same context is what the `llm/stream`
;;;;     waterfall dispatches from and what the two seams are looked up on, which
;;;;     is what `this.ctx` supplies there too.
;;;;
;;;;   There is no asynchrony
;;;;
;;;;     `Promise` and `AsyncIterable` have no counterpart here, and the port has
;;;;     none anywhere: EIKONAL.HARNESS.SPILL.SPILL-LOCAL's startup sweep, which the original
;;;;     launches without awaiting, already runs synchronously.  So every method
;;;;     that answered a promise answers its value, and a chunk stream is a
;;;;     general vector of chunks — the shape this port spells a JSON array with.
;;;;     What that removes is exactly the machinery around laziness: `stream`
;;;;     returns the whole chunk vector instead of an iterator, so
;;;;     `iterator.return` cleanup, downstream early close, and the consumer
;;;;     failures that resume into the generator all have no corresponding case.
;;;;     The `llm/stream` waterfall's `next` therefore returns a vector too.
;;;;
;;;;   The typert RPC face is not ported
;;;;
;;;;     `@Remote`, `remoteDiscoverModels`, and `RemoteError` belong to the
;;;;     typert protocol package, which this port does not have.  The one spec
;;;;     that pins `remoteDiscoverModels`' error mapping goes with them.
;;;;     `discoverModels`, the local method behind them, is here.
;;;;
;;;;   An adapter is a class with generic functions
;;;;
;;;;     `LlmAdapter` is an abstract class whose methods a backend overrides.
;;;;     Here it is a CLOS class and each overridable method is a generic
;;;;     function with the same default, so a backend writes a method instead of
;;;;     subclassing; `adapter-stream`, which the original declares abstract,
;;;;     signals from its base method the way SAVE-TEXT does.
;;;;
;;;;   A registration handle is two values
;;;;
;;;;     `AdapterRegistrationHandle` is a callable carrying a `.replace` data
;;;;     property, which a Common Lisp function cannot do.  `register-adapter`
;;;;     and `register-configurable-providers` return (VALUES DISPOSE REPLACE)
;;;;     instead, and `register-model-discovery` returns its single disposer.
;;;;
;;;;   A listener throw is contained by hand
;;;;
;;;;     `emitAdaptersUpdated` calls `ctx.events.dispatch('emit', …)` to reach the
;;;;     raw listener list, because Cordis' own emit lets one synchronous throw
;;;;     starve the listeners behind it.  `context-emit` is faithful to that
;;;;     behaviour, so this file reaches for the unexported
;;;;     `CORDIS::EVENTS-DISPATCH` to get the same raw list.  This is the only
;;;;     place in the port that uses another package's internals; the alternative
;;;;     was to change Cordis' emit, which is a documented framework behaviour.
;;;;     The INVARIANT rethrow is narrower than the original's: that one reads a
;;;;     duck-typed `code` off any thrown value, and a value here that is not a
;;;;     HARNESS.ERROR has no code to read.
;;;;
;;;;   The attachment and filesystem seams are strings
;;;;
;;;;     `ctx.get('attachments')` and `ctx.get('fs')` name services this port
;;;;     does not have, and the comment beside the original's call says it is a
;;;;     structural face: DSH-LLM must not depend on either package.  The names
;;;;     stay the original's strings, which work because a context resolves a
;;;;     name by symbol or by EQUAL string, and the two operations the service
;;;;     asks of them are generic functions a provider writes a method on.
;;;;     The read is `ctx.get`, the reflection store, so a sibling plugin's
;;;;     service is visible; see %OPTIONAL-SERVICE.
;;;;
;;;;   Immutability is not re-implemented
;;;;
;;;;     `structuredClone` plus `deepFreeze` becomes MESSAGE.LISP's `%DETACHED`,
;;;;     which is the detaching copy both were taken for.  `Object.isFrozen` has
;;;;     no counterpart and no caller in the port.
;;;;
;;;;   Registration order is kept explicitly
;;;;
;;;;     `listProviders` and `listConfigurableProviders` promise declaration
;;;;     order, which a JavaScript Map has and a Common Lisp hash table does not.
;;;;     Each registry therefore carries a list of names beside its table, and
;;;;     both commits delete then re-add — the move-to-the-end a Map performs,
;;;;     which is what makes a `replace` reorder its own entries.
;;;;
;;;;   A configuration key is hyphenated
;;;;
;;;;     `settingsNs` is `:settings-ns`, `settingsPath` is `:settings-path`,
;;;;     `baseURL` is `:base-url`, and so on, which is how this port spells every
;;;;     multi-word key.
;;;;
;;;;   A system prompt update mode is a keyword
;;;;
;;;;     `SystemPromptUpdate = 'in-history'` is a one-member union, and every
;;;;     closed union tag in this port is a keyword, so the value is `:IN-HISTORY`.
;;;;
;;;;   LLM-ERROR is built by a function
;;;;
;;;;     The original's constructor validates its arguments before calling
;;;;     `super`, and throws a plain Error rather than an LlmError when they are
;;;;     malformed.  That cannot be a method here: SBCL's MAKE-CONDITION
;;;;     allocates a condition without running INITIALIZE-INSTANCE, so a
;;;;     validating method would never run.  The counterpart of the constructor is
;;;;     the function MAKE-LLM-ERROR, and every LlmError this file raises is built
;;;;     through it.  The refusals that are not LlmErrors — the constructor's five
;;;;     argument checks and ADAPTER-STREAM's unimplemented default method — keep
;;;;     the original's wording and are typed conditions in ERRORS.LISP.  The
;;;;     serializable facts are read from the condition's slots rather than stored
;;;;     beside them, so a condition built with MAKE-CONDITION directly answers the
;;;;     same plist.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; The typed error
;;; ---------------------------------------------------------------------------

;;; LLM-ERROR, MAKE-LLM-ERROR, LLM-ERROR-FAILURE, its accessors, and
;;; ASSERT-USABLE-API-KEY are imported from the legacy package: the class
;;; identity is what lets a legacy consumer catch a failure this service signals
;;; and lets a native consumer catch one a legacy provider signals.  The one
;;; method below is this package's because %CARRIED-FAILURE is this module's
;;; generic, not the legacy package's.

(defmethod %carried-failure ((condition llm-error))
  "The facts CONDITION carries, which is the original's own `failure' property."
  (llm-error-failure condition))

;;; ---------------------------------------------------------------------------
;;; The structural seams
;;; ---------------------------------------------------------------------------

(defgeneric attachment-store-image-host-path (store ref)
  (:documentation
   "The host filesystem path of the normalized image REF as STORE holds it, or NIL.

The attachment store upstream is a package this port does not have, and DSH-LLM
must not depend on it, so the service consumes this operation through a generic
function and a provider writes the method.  The default answers NIL, which is what
an absent store answers.

This is a separate operation from ATTACHMENT-STORE-FILE-HOST-PATH, as it is
upstream: a normalized image object and a verbatim stored file object are
different things, a store may be host-file-backed for one and not the other, and
each takes its own reference type.  Reading one through the other's method would
silently answer the no-path case.")
  (:method ((store t) ref)
    (declare (ignore store ref))
    nil))

(defgeneric attachment-store-file-host-path (store ref)
  (:documentation
   "The host filesystem path of the verbatim stored file REF as STORE holds it, or NIL.

The attachment store upstream is a package this port does not have, and DSH-LLM
must not depend on it, so the service consumes this one operation through a
generic function and a provider writes the method.  The default answers NIL,
which is what an absent store answers.  For images see
ATTACHMENT-STORE-IMAGE-HOST-PATH.")
  (:method ((store t) ref)
    (declare (ignore store ref))
    nil))

(defgeneric filesystem-process-path-from-host-path (filesystem host-path)
  (:documentation
   "HOST-PATH as the current execution world spells it, or NIL when it has no mapping.

The filesystem provider upstream is likewise a package this port does not have,
and only this one mapping is consumed.  The default answers NIL.")
  (:method ((filesystem t) host-path)
    (declare (ignore filesystem host-path))
    nil))

;;; ---------------------------------------------------------------------------
;;; The adapter
;;; ---------------------------------------------------------------------------

(defclass llm-adapter () ()
  (:documentation
   "Provider-wire adapter for the harness message and stream vocabulary.

Register an instance with LLM-REGISTER-ADAPTER.  Every provider HTTP request must
carry ATTRIBUTION-HEADERS; prove it in the wire request or a library header hook.
The default methods below describe an adapter that knows nothing, and a backend
writes a method for each one it can answer."))

(defgeneric adapter-provider-info (adapter provider)
  (:documentation
   "Detached display metadata for one route ADAPTER owns.

PROVIDER is a route passed to LLM-REGISTER-ADAPTER.  The returned id must equal
PROVIDER, which the registry checks.")
  (:method ((adapter llm-adapter) provider)
    (declare (ignore adapter))
    (list :id provider :name provider)))

(defgeneric adapter-provider-retry-policy (adapter provider)
  (:documentation
   "The provider-owned retry policy captured with this route, or NIL for the defaults.")
  (:method ((adapter llm-adapter) provider)
    (declare (ignore adapter provider))
    nil))

(defgeneric adapter-image-request-pricing (adapter provider model)
  (:documentation
   "Provider-side request-image pricing for one exact route, or NIL when none is declared.

Implementations answer synchronously and perform no I/O; the token meter resolves
this per measurement.  NIL means the consumer falls back to its own neutral
estimate.")
  (:method ((adapter llm-adapter) provider model)
    (declare (ignore adapter provider model))
    nil))

(defgeneric adapter-list-models (adapter provider)
  (:documentation
   "The models ADAPTER can currently advertise for one owned route, as a vector.

The result is advisory: an adapter may accept unlisted model ids, and a consumer
must not turn absence into request rejection.")
  (:method ((adapter llm-adapter) provider)
    (declare (ignore adapter provider))
    #()))

(defgeneric adapter-resolve-model (adapter provider model &optional signal)
  (:documentation
   "All metadata ADAPTER can supply for one exact model, as a resolved model plist.

This query is independent of the advisory catalog and does not validate request
routing.  SIGNAL is cancellation for this exact-model lookup; an implementation
that waits on I/O must settle promptly after it aborts.")
  (:method ((adapter llm-adapter) provider model &optional signal)
    (declare (ignore adapter signal))
    (list :provider provider :id model :name model)))

(defgeneric adapter-prepare-call (adapter provider model &optional signal)
  (:documentation
   "Bind exact model metadata and the eventual dispatch to one adapter generation.

Returns a plist carrying :MODEL, the resolved metadata, and :STREAM, a function of
one request and the `&KEY ON-CHUNK' ADAPTER-STREAM documents.  A dynamic adapter
overrides this so a settings change between preparation and dispatch cannot
combine one generation's capabilities with another's endpoint.  SIGNAL is
cancellation for model resolution.")
  (:method ((adapter llm-adapter) provider model &optional signal)
    (list :model (adapter-resolve-model adapter provider model signal)
          :stream (lambda (options &key on-chunk)
                    (adapter-stream adapter options :on-chunk on-chunk)))))

(defgeneric adapter-stream (adapter options &key on-chunk)
  (:documentation
   "Stream one model call as raw chunks, as a vector — or through ON-CHUNK.

The only required method, and the only one with no useful default: the base
method signals, the way SAVE-TEXT does for a spill backend that implements
nothing.  Implementations must honor `options.signal` and obey the adapter
contract documented on the stream chunk shape in TYPES.LISP.

ON-CHUNK, when given, is a function of one chunk, and an adapter that honors it
delivers every chunk through it **as the provider produces it** and answers an
empty vector; the chunks have then already been delivered, and answering them
again would duplicate them.  An adapter that does not honor it answers the whole
vector, which is what a caller that passed no ON-CHUNK gets either way.  This is
the port's answer to the original's async iterator: a pull loop cannot be
expressed through a synchronously-answering seam, and the live view a caller
draws is what needs the pieces early rather than the iteration itself.")
  (:method ((adapter llm-adapter) options &key on-chunk)
    (declare (ignore options on-chunk))
    (error 'adapter-stream-not-implemented-error
           :adapter-class (class-name (class-of adapter)))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service llm-runtime
    (:documentation
     "The LLM seam: an adapter registry plus a streaming model-call API.

The class is a plain native service, not a `cordis:service'.  A composition
constructs one when its dependencies are available and the adapter provides it
under the imported LLM key, so a consumer's `context-get' answers the same
object the native side holds; a framework service would be activated a second
time by that provide (docs/migration-playbook.md §2.8).

CONTEXT is the host context this instance belongs to.  It is the registration
context when a caller passes the service instead of a context, and it is where
the `llm/adapters-updated` notice and the `llm/stream' waterfall are dispatched
from.  ATTACHMENTS and FILESYSTEM are the two structural capabilities the
service consumes; they arrive as constructor arguments so no body has to look a
service up, and they may be NIL when the composition has neither.

ACTIVATE resets DISPOSERS and DEACTIVATE runs them in reverse.  The seam owns no
registration of its own today, so the list starts empty; a future activation
step that installs a listener or a subscription pushes its disposer here, and
the empty case is still the contract that makes a partial ACTIVATE safe to roll
back.

The two order slots exist because LLM-LIST-PROVIDERS and
LLM-LIST-CONFIGURABLE-PROVIDERS promise declaration order, which a hash table does
not keep.")
  ((context :initarg :context :initform nil :accessor llm-runtime-context)
   (attachments :initarg :attachments :initform nil :accessor llm-runtime-attachments)
   (filesystem :initarg :filesystem :initform nil :accessor llm-runtime-filesystem)
   (adapters :initform (make-hash-table :test 'equal)
              :accessor llm-runtime-adapters)
   (adapter-order :initform '() :accessor llm-runtime-adapter-order)
   (directory :initform (make-hash-table :test 'equal)
              :accessor llm-runtime-directory)
   (directory-order :initform '() :accessor llm-runtime-directory-order)
   (discoveries :initform (make-hash-table :test 'equal)
                :accessor llm-runtime-discoveries)
   (disposers :initform '() :accessor llm-runtime-disposers)))

(defmethod activate ((service llm-runtime))
  "Start SERVICE and reset its disposer list.

The seam owns no registration of its own, so the list starts empty.  A future
activation step that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which
is what makes a partial ACTIVATE safe to roll back."
  (setf (llm-runtime-disposers service) '())
  service)

(defmethod deactivate ((service llm-runtime))
  "Run every disposer SERVICE owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
seam registers nothing itself.  The list is cleared afterwards so a reload
starts clean."
  (dolist (dispose (reverse (llm-runtime-disposers service)))
    (funcall dispose))
  (setf (llm-runtime-disposers service) '())
  (values))

(defmethod cordis:service-ctx ((service llm-runtime))
  "The host context SERVICE was constructed with.

This class is not a framework service, so the framework accessor answers the
constructor argument instead of a framework slot.  A consumer that still reads
the context through a service instance — the reading
EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC, EIKONAL.HARNESS.NATIVE.TOOL-FS, and the
summarizer take — keeps working against the native instance."
  (llm-runtime-context service))

;;; ---------------------------------------------------------------------------
;;; Resolving the seam from a context or a service instance
;;; ---------------------------------------------------------------------------
;;; Every entry point keeps the source's context-first shape, because that is
;;; what its consumers call.  A native consumer may also hand the service
;;; instance itself, which is how the composition-constructed object travels
;;; without a lookup.  A context is resolved through NATIVE.COMPAT's HOST-SERVICE
;;; — the one adapter that knows both containers — and never through a
;;; `cordis:context-get' written here.  When the context still provides the
;;; legacy service, the public entry points below delegate to the legacy
;;; implementation, so a composition that has not swapped its row keeps working.

(defun %context-llm (ctx)
  "The LLM seam CTX provides, or NIL when it provides none.

Both keys are tried: the imported legacy LLM key is what the adapter's
`:provide' mapping uses during the transition, and `:LLM-RUNTIME' is the native
service's own name for a composition that mounts it natively."
  (or (handler-case (eikonal.harness.native.compat:host-service ctx 'llm)
        (error () nil))
      (handler-case (eikonal.harness.native.compat:host-service ctx :llm-runtime)
        (error () nil))))

(defun %resolve-service (source)
  "The LLM service SOURCE names, a native instance, a legacy instance, or NIL."
  (cond ((typep source 'llm-runtime) source)
        ((typep source 'eikonal.harness.llm.llm:llm-runtime) source)
        (t (%context-llm source))))

(defun %native-llm (source)
  "The native LLM runtime SOURCE names, or NIL when it names the legacy one."
  (let ((service (%resolve-service source)))
    (and (typep service 'llm-runtime) service)))

(defun %llm-context (source)
  "The context a registration or a waterfall dispatch through SOURCE uses.

A native service names its constructor context, a legacy service names the
context the framework gave it, and a context is itself.  The caller's context is
kept when one is given: a registration belongs to the fiber that asked for it,
not to the service's construction context."
  (cond ((typep source 'llm-runtime) (llm-runtime-context source))
        ((typep source 'eikonal.harness.llm.llm:llm-runtime)
         (cordis:service-ctx source))
        (t source)))

(defun %llm (ctx)
  "The native LLM service CTX resolves."
  (let ((service (%context-llm ctx)))
    (unless (typep service 'llm-runtime)
      (error (make-llm-error "no native LLM runtime is mounted" "NO_ADAPTER")))
    service))

(defun %warn-adapters-listener-failure (ctx error)
  "Report one contained `llm/adapters-updated` listener failure.

Both lines go to the context logger, as they do in the original.  The message is
passed as an argument rather than as the control string, so a failure whose text
holds a tilde cannot be read as format syntax."
  (let ((logger (cordis:context-logger ctx)))
    (cordis:logger-warn logger "~a" "llm: an llm/adapters-updated listener failed")
    (cordis:logger-warn logger "~a" error)))

(defun %emit-adapters-updated (ctx)
  "Notify topology observers without letting one broken listener veto the commit.

Registry notifications are non-vetoing, so each listener is contained
independently; an INVARIANT-coded failure is remembered and re-signalled once the
rest have run.  See the file header for why this reaches past CONTEXT-EMIT."
  (let ((invariant nil))
    (dolist (listener (cordis:events-dispatch (cordis:context-events ctx)
                                               :emit 'llm/adapters-updated '() ctx))
      (handler-case (funcall listener)
        (error (condition)
          (if (and (typep condition 'harness.error)
                   (equal "INVARIANT" (harness.error.code condition)))
              (unless invariant (setf invariant condition))
              (%warn-adapters-listener-failure ctx condition)))))
    (when invariant (error invariant))))

;;; ---------------------------------------------------------------------------
;;; The adapter registry
;;; ---------------------------------------------------------------------------

(defun %registration (service provider)
  "The adapter registration serving PROVIDER, or signal that none does."
  (or (gethash provider (llm-runtime-adapters service))
      (error (make-llm-error (format nil "no adapter registered for provider ~s" provider)
                             "NO_ADAPTER"))))

(defun %prepare-routes (service providers adapter owned)
  "Validate one candidate route set for ADAPTER, treating OWNED as available.

OWNED is the list of routes this registration already holds.  Nothing is mutated:
a rejected candidate leaves the registry exactly as it was, which is what makes
the whole set all-or-nothing.  The result is a list of registration plists in the
order the routes were given."
  (let ((unique '())
        (registrations '()))
    (dolist (provider providers)
      (when (zerop (length provider))
        (error (make-llm-error "adapter provider names must be non-empty"
                               "INVALID_ADAPTER")))
      (when (or (member provider unique :test #'equal)
                (and (gethash provider (llm-runtime-adapters service))
                     (not (member provider owned :test #'equal))))
        (error (make-llm-error
                (format nil "an adapter for provider ~s is already registered" provider)
                "DUPLICATE_ADAPTER")))
      (let* ((info (adapter-provider-info adapter provider))
             (id (getf info :id))
             (name (getf info :name)))
        (unless (and (stringp id) (equal id provider)
                     (stringp name) (plusp (length name)))
          (error (make-llm-error
                  (format nil "adapter metadata for provider ~s must preserve its id and have a non-empty name"
                          provider)
                  "INVALID_ADAPTER")))
        (push provider unique)
        (push (list :adapter adapter
                    :provider (list :id id :name name)
                    :retry-policy (or (adapter-provider-retry-policy adapter provider)
                                      (resolve-retry-policy
                                       nil
                                       (format nil "llm: provider ~s retryPolicy" provider))))
              registrations)))
    (nreverse registrations)))

(defun %commit-routes (service owned registrations)
  "Swap SERVICE's routes for this registration to REGISTRATIONS, in one section.

OWNED is read and rebound by the caller through the returned value: the released
routes are deleted and the prepared ones added with no point in between at which
an observer could see the registry, and the event is published once at the end.
Deleting before adding is also what moves a re-registered route to the end of the
declaration order, the way a JavaScript Map does."
  (dolist (provider owned)
    (remhash provider (llm-runtime-adapters service)))
  (setf (llm-runtime-adapter-order service)
        (delete-if (lambda (provider) (member provider owned :test #'equal))
                   (llm-runtime-adapter-order service)))
  (let ((next '()))
    (dolist (registration registrations)
      (let ((id (getf (getf registration :provider) :id)))
        (setf (gethash id (llm-runtime-adapters service)) registration)
        (setf (llm-runtime-adapter-order service)
              (append (llm-runtime-adapter-order service) (list id)))
        (push id next)))
    (setf owned (nreverse next)))
  (%emit-adapters-updated (llm-runtime-context service))
  owned)

(defun %llm-register-adapter (ctx providers adapter)
  "Register ADAPTER for the provider routes PROVIDERS, owned by CTX's fiber.

Signals LLM-ERROR with code DUPLICATE_ADAPTER when any route already has an
adapter, or INVALID_ADAPTER for an empty set or bad metadata; the whole set is
refused together, so nothing is registered.  Returns (VALUES DISPOSE REPLACE):
DISPOSE releases every route the registration currently holds, and REPLACE swaps
the route set in one section, which is what lets a settings section that emptied
hold zero routes without ever publishing an empty registry.  REPLACE signals
REGISTRATION_DISPOSED once the registration has been released, because its routes
are gone and nothing would be left to release what it added."
  (let ((service (%llm ctx))
        (owned '())
        (released nil))
    (labels ((commit (registrations)
               (setf owned (%commit-routes service owned registrations))))
      (let ((dispose
              (cordis:context-effect
               ctx
               (lambda ()
                 (when (null providers)
                   (error (make-llm-error "an adapter must register at least one provider"
                                          "INVALID_ADAPTER")))
                 (commit (%prepare-routes service providers adapter owned))
                 (lambda ()
                   (setf released t)
                   (setf owned (%commit-routes service owned '()))
                   nil))
               "llm.registerAdapter()")))
        (values (lambda () (funcall dispose))
                (lambda (next)
                  (when released
                    (error (make-llm-error "a disposed adapter registration cannot replace its routes"
                                           "REGISTRATION_DISPOSED")))
                  (commit (%prepare-routes service next adapter owned))))))))

(defun %llm-list-providers (ctx)
  "Describe CTX's provider routes, in registration order, detached."
  (let ((service (%llm ctx)))
    (map 'vector
         (lambda (provider)
           (let ((info (getf (gethash provider (llm-runtime-adapters service)) :provider)))
             (list :id (getf info :id) :name (getf info :name))))
         (llm-runtime-adapter-order service))))

(defun %llm-provider-retry-policy (ctx provider)
  "The retry policy captured when PROVIDER was registered, with defaults resolved."
  (getf (%registration (%llm ctx) provider) :retry-policy))

(defun %llm-image-request-pricing (ctx provider model)
  "The owning adapter's image pricing for one exact route, or NIL.

An unregistered provider degrades to NIL rather than signalling, because callers
price durable history whose route may no longer be mounted."
  (let ((registration (gethash provider (llm-runtime-adapters (%llm ctx)))))
    (and registration
         (adapter-image-request-pricing (getf registration :adapter) provider model))))

;;; ---------------------------------------------------------------------------
;;; The configurable-provider directory
;;; ---------------------------------------------------------------------------

(defun %directory-commit (service held candidates)
  "Validate CANDIDATES in full, then publish them as this registration's entries.

HELD is the list of entries the registration currently holds.  Nothing is written
until the whole set passes, so a refused candidate leaves the current entries in
place — the property that makes a replacement a swap rather than a
delete-then-add that can strand the directory empty.  Returns the new HELD."
  (let ((own (mapcar (lambda (entry) (getf entry :provider)) held))
        (detached '()))
    (dolist (entry candidates)
      (let ((provider (getf entry :provider))
            (display-name (getf entry :display-name))
            (settings-ns (getf entry :settings-ns)))
        (when (or (not (stringp provider)) (zerop (length provider))
                  (not (stringp display-name)) (zerop (length display-name))
                  (not (stringp settings-ns)) (zerop (length settings-ns)))
          (error (make-llm-error
                  "configurable providers need a non-empty provider, displayName, and settingsNs"
                  "INVALID_DIRECTORY")))
        (when (some (lambda (segment) (zerop (length segment))) (getf entry :settings-path))
          (error (make-llm-error
                  (format nil "configurable provider ~s has an empty settingsPath segment"
                          provider)
                  "INVALID_DIRECTORY")))
        (when (or (and (gethash provider (llm-runtime-directory service))
                       (not (member provider own :test #'equal)))
                  (some (lambda (seen) (equal (getf seen :provider) provider)) detached))
          (error (make-llm-error
                  (format nil "configurable provider ~s is already declared" provider)
                  "DUPLICATE_DIRECTORY")))
        (push (%plist-put entry :settings-path (subseq (getf entry :settings-path) 0))
              detached)))
    (setf detached (nreverse detached))
    (dolist (entry held)
      (remhash (getf entry :provider) (llm-runtime-directory service)))
    (setf (llm-runtime-directory-order service)
          (delete-if (lambda (provider) (member provider own :test #'equal))
                     (llm-runtime-directory-order service)))
    (dolist (entry detached)
      (let ((provider (getf entry :provider)))
        (setf (gethash provider (llm-runtime-directory service)) entry)
        (setf (llm-runtime-directory-order service)
              (append (llm-runtime-directory-order service) (list provider)))))
    (%emit-adapters-updated (llm-runtime-context service))
    detached))

(defun %llm-register-configurable-providers (ctx entries)
  "Declare provider routes an adapter plugin can activate through configuration.

Registration is all-or-nothing: an empty list, an invalid entry, or a provider
another registration already declares signals LLM-ERROR — INVALID_DIRECTORY or
DUPLICATE_DIRECTORY — without registering the rest.  Owned by CTX's fiber.
Returns (VALUES DISPOSE REPLACE), the directory counterpart of
LLM-REGISTER-ADAPTER's handle; an empty REPLACE is legal here, unlike an empty
initial registration."
  (let ((service (%llm ctx))
        (held '())
        (disposed nil))
    (labels ((commit (candidates)
               (setf held (%directory-commit service held candidates))))
      (let ((dispose
              (cordis:context-effect
               ctx
               (lambda ()
                 (when (null entries)
                   (error (make-llm-error
                           "a configurable-provider registration must declare at least one provider"
                           "INVALID_DIRECTORY")))
                 (commit entries)
                 (lambda ()
                   (setf disposed t)
                   (setf held (%directory-commit service held '()))
                   nil))
               "llm.registerConfigurableProviders()")))
        (values (lambda () (funcall dispose))
                (lambda (next)
                  (when disposed
                    (error (make-llm-error "this configurable-provider registration was disposed"
                                           "REGISTRATION_DISPOSED")))
                  (commit next)))))))

(defun %llm-list-configurable-providers (ctx)
  "List every declared configurable provider, registered or dormant, detached.

The entries come back in declaration order, with each one's path copied."
  (let ((service (%llm ctx)))
    (map 'vector
         (lambda (provider)
           (let ((entry (gethash provider (llm-runtime-directory service))))
             (%plist-put entry :settings-path (subseq (getf entry :settings-path) 0))))
         (llm-runtime-directory-order service))))

;;; ---------------------------------------------------------------------------
;;; Model discovery
;;; ---------------------------------------------------------------------------

(defun %llm-register-model-discovery (ctx settings-ns discover)
  "Offer to interrogate provider endpoints on behalf of one settings namespace.

SETTINGS-NS is the key because that is what a configuration surface already holds
from the configurable-provider directory, and because a provider being *added* has
no route to name yet.  DISCOVER takes a request and an optional signal and returns
a vector of discovered models.  Owned by CTX's fiber.  Returns the disposer that
withdraws the offer."
  (let ((service (%llm ctx)))
    (let ((dispose
            (cordis:context-effect
             ctx
             (lambda ()
               (when (zerop (length settings-ns))
                 (error (make-llm-error "model discovery needs a non-empty settings namespace"
                                        "INVALID_DISCOVERY")))
               (when (gethash settings-ns (llm-runtime-discoveries service))
                 (error (make-llm-error
                         (format nil "model discovery for ~s is already registered"
                                 settings-ns)
                         "DUPLICATE_DISCOVERY")))
               (setf (gethash settings-ns (llm-runtime-discoveries service)) discover)
               (lambda ()
                 (remhash settings-ns (llm-runtime-discoveries service))
                 nil))
             "llm.registerModelDiscovery()")))
      (lambda () (funcall dispose)))))

(defun %llm-discover-models (ctx settings-ns request &optional signal)
  "Interrogate one provider endpoint for the models it advertises.

REQUEST describes a draft, not a stored route, so nothing here reads or writes
settings or credentials; the caller owns both, and the reply is candidate metadata
a surface may offer for adoption.  The result is deduplicated in endpoint order,
and a model with no usable id is dropped rather than refusing the rest."
  (let ((discover (gethash settings-ns (llm-runtime-discoveries (%llm ctx)))))
    (unless discover
      (error (make-llm-error
              (format nil "no model discovery is registered for ~s" settings-ns)
              "NO_DISCOVERY")))
    ;; One of the two identifies what to describe: a route the adapter knows, or
    ;; an endpoint to ask.  Neither leaves nothing to answer about.
    (when (and (or (null (getf request :provider))
                   (zerop (length (getf request :provider))))
               (or (null (getf request :base-url))
                   (zerop (length (getf request :base-url)))))
      (error (make-llm-error "model discovery needs a provider route or a baseURL"
                             "INVALID_DISCOVERY")))
    (let ((discovered (if signal (funcall discover request signal) (funcall discover request)))
          (seen '())
          (models '()))
      (loop for model across discovered
            for id = (getf model :id)
            do (when (and (stringp id) (plusp (length id))
                          (not (member id seen :test #'equal)))
                 (push id seen)
                 (let ((entry (list :id id)))
                   (dolist (member (list (cons :name (getf model :name))
                                         (cons :context-window (getf model :context-window))
                                         (cons :max-tokens (getf model :max-tokens))))
                     (when (cdr member)
                       (setf entry (append entry (list (car member) (cdr member))))))
                   (when (getf model :input-modalities)
                     (setf entry (append entry (list :input-modalities
                                                     (subseq (getf model :input-modalities) 0)))))
                   (push entry models))))
      (coerce (nreverse models) 'vector))))

;;; ---------------------------------------------------------------------------
;;; Exact model resolution
;;; ---------------------------------------------------------------------------

(defun %detached-modalities (modalities)
  "MODALITIES as a fresh vector, or NIL when none was declared.

The copy is the point: capability metadata an adapter owns must not be reachable
from the caller's snapshot of it."
  (and modalities (subseq modalities 0)))

(defun %normalize-model-info (registration model resolved)
  "Validate and detach one adapter-returned exact model result.

REGISTRATION supplies the route the answer must name, and MODEL the exact id it
must answer for.  Every member is checked against the shape TYPES.LISP documents,
and capability metadata rides through unchanged: an explicit modality omission is
negative capability downstream preflights act on."
  (let* ((provider (getf (getf registration :provider) :id))
         (resolved-provider (getf resolved :provider))
         (resolved-id (getf resolved :id))
         (name (getf resolved :name))
         (description (getf resolved :description))
         (context (getf resolved :context))
         (default-max-tokens (getf resolved :default-max-tokens))
         (system-prompt-update (getf resolved :system-prompt-update))
         (tool-update (getf resolved :tool-update))
         (reasoning (getf resolved :reasoning)))
    (unless (and (stringp resolved-provider) (equal resolved-provider provider)
                 (stringp resolved-id) (equal resolved-id model)
                 (stringp name) (plusp (length name))
                 (or (null description) (stringp description)))
      (error (make-llm-error
              (format nil "adapter returned invalid exact model metadata for provider ~s model ~s"
                      provider model)
              "INVALID_MODEL_INFO")))
    (when (and context (not (and (integerp (getf context :context-window))
                                 (plusp (getf context :context-window)))))
      (error (make-llm-error
              (format nil "adapter returned invalid context metadata for provider ~s model ~s"
                      provider model)
              "INVALID_MODEL_CONTEXT")))
    (when (and system-prompt-update (not (eq system-prompt-update :in-history)))
      (error (make-llm-error
              (format nil "adapter returned invalid system prompt update mode for provider ~s model ~s"
                      provider model)
              "INVALID_MODEL_INFO")))
    (when (and tool-update (not (member tool-update '(:in-history :addition-only) :test #'eq)))
      (error (make-llm-error
              (format nil "adapter returned invalid tool update mode for provider ~s model ~s"
                      provider model)
              "INVALID_MODEL_INFO")))
    (when (and default-max-tokens
               (not (and (%safe-integer-p default-max-tokens) (plusp default-max-tokens))))
      (error (make-llm-error
              (format nil "adapter returned invalid default maxTokens for provider ~s model ~s"
                      provider model)
              "INVALID_MODEL_MAX_TOKENS")))
    (let ((info (list :provider provider :id model :name name)))
      (when description
        (setf info (append info (list :description description))))
      (let ((modalities (%detached-modalities (getf resolved :input-modalities))))
        (when modalities
          (setf info (append info (list :input-modalities modalities)))))
      (when context
        (setf info (append info (list :context (list :context-window (getf context :context-window))))))
      (when default-max-tokens
        (setf info (append info (list :default-max-tokens default-max-tokens))))
      (when system-prompt-update
        (setf info (append info (list :system-prompt-update system-prompt-update))))
      (when tool-update
        (setf info (append info (list :tool-update tool-update))))
      (if (null reasoning)
          info
          (let ((efforts (getf reasoning :efforts)))
            (when (or (null efforts) (zerop (length efforts)))
              (error (make-llm-error
                      (format nil "adapter returned invalid reasoning metadata for provider ~s model ~s"
                              provider model)
                      "INVALID_MODEL_REASONING")))
            (let ((seen '())
                  (detached '()))
              (loop for effort across efforts
                    for id = (getf effort :id)
                    for effort-name = (getf effort :name)
                    for effort-description = (getf effort :description)
                    do (when (or (not (stringp id)) (zerop (length id))
                                 (not (stringp effort-name)) (zerop (length effort-name))
                                 (and effort-description (not (stringp effort-description)))
                                 (member id seen :test #'equal))
                         (error (make-llm-error
                                 (format nil "adapter returned invalid or duplicate reasoning effort metadata for provider ~s model ~s"
                                         provider model)
                                 "INVALID_MODEL_REASONING")))
                       (push id seen)
                       (let ((entry (list :id id :name effort-name)))
                         (when effort-description
                           (setf entry (append entry (list :description effort-description))))
                         (push entry detached)))
              (let ((default (getf reasoning :default-effort)))
                (when (and default (not (member default seen :test #'equal)))
                  (error (make-llm-error
                          (format nil "adapter returned an unknown default reasoning effort for provider ~s model ~s"
                                  provider model)
                          "INVALID_MODEL_REASONING")))
                (let ((result (list :efforts (coerce (nreverse detached) 'vector))))
                  (when default
                    (setf result (append result (list :default-effort default))))
                  (append info (list :reasoning result))))))))))

(defun %resolve-model-info-for (service registration model &optional signal)
  "Resolve and validate one exact model through the adapter REGISTRATION names."
  (declare (ignore service))
  (%normalize-model-info
   registration model
   (adapter-resolve-model (getf registration :adapter)
                          (getf (getf registration :provider) :id)
                          model signal)))

(defun %llm-resolve-model-info (ctx provider model &optional signal)
  "Resolve and validate all metadata the adapter owning PROVIDER has for MODEL.

The result is detached from adapter-owned objects, and catalog membership remains
advisory: it does not control request routing."
  (%resolve-model-info-for (%llm ctx) (%registration (%llm ctx) provider) model signal))

(defun %resolve-call-with-info (config info)
  "Validate one call config against an already-bound exact model result.

Unsupported explicit efforts are refused before any provider I/O; nothing is
clamped or aliased.  The returned plist carries :CONFIG, the :MODEL-INFO it was
resolved against, and :CONTEXT when the model declared one.  CONFIG comes back
identical when no adapter-owned default had to be materialized, which is what
lets a caller compare with EQ."
  (let* ((defaulted (if (and (null (getf config :max-tokens))
                             (getf info :default-max-tokens))
                        (%plist-put config :max-tokens (getf info :default-max-tokens))
                        config))
         (reasoning (getf info :reasoning))
         (requested (getf defaulted :reasoning-effort))
         (resolved defaulted))
    (if (null reasoning)
        (when requested
          (error (make-llm-error
                  (format nil "provider ~s model ~s does not support reasoning effort ~s"
                          (getf config :provider) (getf config :model) requested)
                  "UNSUPPORTED_REASONING_EFFORT")))
        (let ((effective (or requested (getf reasoning :default-effort))))
          (when effective
            (unless (some (lambda (effort) (equal (getf effort :id) effective))
                          (getf reasoning :efforts))
              (error (make-llm-error
                      (format nil "provider ~s model ~s does not support reasoning effort ~s"
                              (getf config :provider) (getf config :model) effective)
                      "UNSUPPORTED_REASONING_EFFORT")))
            (unless (equal requested effective)
              (setf resolved (%plist-put defaulted :reasoning-effort effective))))))
    (let ((result (list :config resolved :model-info info)))
      (when (getf info :context)
        (setf result (append result (list :context (getf info :context)))))
      result)))

(defun %resolve-call-for (service registration config &optional signal)
  "Resolve one call config under one adapter registration."
  (%resolve-call-with-info
   config
   (%resolve-model-info-for service registration (getf config :model) signal)))

(defun %llm-resolve-call-config (ctx config &optional signal)
  "Validate CONFIG against its exact model capability, materializing adapter defaults.

This standalone query does not bind a later dispatch; use LLM-PREPARE-CALL when
logging and streaming must share one adapter registration."
  (let ((service (%llm ctx)))
    (getf (%resolve-call-for service (%registration service (getf config :provider))
                             config signal)
          :config)))

(defun %llm-list-models (ctx provider)
  "Discover the models the adapter owning PROVIDER advertises, in its preferred order.

Catalog membership is advisory and never changes routing or request validation.
Every returned model must name PROVIDER and its own id, and a duplicate id refuses
the whole catalog."
  (let ((models (adapter-list-models (getf (%registration (%llm ctx) provider) :adapter)
                                     provider))
        (seen '())
        (result '()))
    (loop for model across models
          for model-provider = (getf model :provider)
          for id = (getf model :id)
          for name = (getf model :name)
          for description = (getf model :description)
          do (when (or (not (stringp model-provider)) (not (equal model-provider provider))
                       (not (stringp id)) (zerop (length id))
                       (not (stringp name)) (zerop (length name))
                       (and description (not (stringp description)))
                       (member id seen :test #'equal))
               (error (make-llm-error
                       (format nil "adapter returned invalid or duplicate model metadata for provider ~s"
                               provider)
                       "INVALID_CATALOG")))
             (push id seen)
             (let ((entry (list :provider model-provider :id id :name name)))
               (when description
                 (setf entry (append entry (list :description description))))
               (let ((modalities (%detached-modalities (getf model :input-modalities))))
                 (when modalities
                   (setf entry (append entry (list :input-modalities modalities)))))
               (push entry result)))
    (coerce (nreverse result) 'vector)))

;;; ---------------------------------------------------------------------------
;;; One prepared call
;;; ---------------------------------------------------------------------------

(defun %normalize-request-messages (options)
  "OPTIONS with any typed MESSAGE objects in :MESSAGES converted to wire plists.

The request path, its waterfall listeners, and the adapters still speak the wire
shape; a caller may hand this boundary objects, and everything above it sees the
same plists it always did.  A request with no typed message is returned as-is."
  (let ((messages (getf options :messages)))
    (if (and messages (some #'message-p messages))
        (%plist-put options :messages
                    (map 'vector #'encode-message messages))
        options)))

(defun %llm-prepare-call (ctx config &optional signal)
  "Resolve one call under its current adapter registration.

The returned plist is a one-shot handle that keeps that registration across
logging and dispatch, so a hot reload cannot combine one adapter's capability
result with another's.  It carries :CONFIG, a detached config with adapter-owned
defaults materialized, :RETRY-POLICY, :ADAPTER-DEFAULTS naming the fields the
adapter rather than the caller supplied, :CONTEXT, :INPUT-MODALITIES,
:SYSTEM-PROMPT-UPDATE, and :STREAM, the dispatch entry point — a function of the
request and the `&KEY ON-CHUNK' ADAPTER-STREAM documents.

STREAM must be called with a request whose call-config fields equal :CONFIG; a
mismatch, or a second call, signals INVALID_PREPARED_CALL."
  (let* ((config (%normalize-request-messages config))
         (registration (%registration (%llm ctx) (getf config :provider)))
         (adapter-call (adapter-prepare-call (getf registration :adapter)
                                             (getf config :provider)
                                             (getf config :model) signal))
         (model-info (%normalize-model-info registration (getf config :model)
                                            (getf adapter-call :model)))
         (resolved (%resolve-call-with-info config model-info))
         (resolved-config (%detached (getf resolved :config)))
         (context (let ((declared (getf resolved :context)))
                    (and declared (%detached declared))))
         (defaults '()))
    (when (and (null (getf config :reasoning-effort))
               (getf resolved-config :reasoning-effort))
      (setf defaults (append defaults (list :reasoning-effort t))))
    (when (and (null (getf config :max-tokens))
               (getf resolved-config :max-tokens))
      (setf defaults (append defaults (list :max-tokens t))))
    (let ((dispatched nil)
          (handle (list :config resolved-config
                        :retry-policy (getf registration :retry-policy)
                        :adapter-defaults (%detached defaults))))
      (when context
        (setf handle (append handle (list :context context))))
      (let ((modalities (getf model-info :input-modalities)))
        (when modalities
          (setf handle (append handle (list :input-modalities
                                            (%detached-modalities modalities))))))
      (when (getf model-info :system-prompt-update)
        (setf handle (append handle (list :system-prompt-update
                                          (getf model-info :system-prompt-update)))))
      (append handle
              (list :stream
                    (lambda (options &key on-chunk)
                      (when dispatched
                        (error (make-llm-error "a prepared LLM call can only be dispatched once"
                                               "INVALID_PREPARED_CALL")))
                      (unless (call-config-equals options resolved-config)
                        (error (make-llm-error
                                "prepared LLM call config changed before adapter dispatch"
                                "INVALID_PREPARED_CALL")))
                      (setf dispatched t)
                      (%stream-with-registration
                       ctx options
                       (list :registration registration
                             :config resolved-config
                             :model-info model-info
                             :dispatch (getf adapter-call :stream))
                       :on-chunk on-chunk)))))))

;;; ---------------------------------------------------------------------------
;;; Request assembly
;;; ---------------------------------------------------------------------------

(defun %plist-put (plist key value)
  "PLIST with KEY bound to VALUE.

KEY keeps its position when PLIST already states it and is appended otherwise,
which is what the original's object spread `{...x, key: value}` does.  CONTENT.LISP
has the replace-only half of this for a key it knows is present."
  (if (message-p plist)
      (%message-with-field plist key value)
      (if (loop for (existing) on plist by #'cddr thereis (eq existing key))
          (%plist-set plist key value)
          (append plist (list key value)))))

(defun %merge-call-config (options config)
  "OPTIONS with every call-config field CONFIG states bound to CONFIG's value.

The counterpart of `{...options, ...resolvedConfig}`: the resolved config wins
field by field, and a field only it states is appended."
  (let ((result options))
    (loop for (key value) on config by #'cddr
          do (setf result (%plist-put result key value)))
    result))

(defun %file-read-path (service ref)
  "The current execution-world read path of one durable file REF, or NIL.

The attachment store and the filesystem provider are the two constructor
capabilities SERVICE was built with.  A malformed durable reference degrades
this occurrence to the no-path handle instead of failing every later request
over the same log, which is why the attachment read is guarded."
  (let ((store (llm-runtime-attachments service)))
    (if (null store)
        nil
        (let ((host-path (handler-case (attachment-store-file-host-path store ref)
                           (error () nil))))
          (if (null host-path)
              nil
              (let ((filesystem (llm-runtime-filesystem service)))
                (and filesystem
                     (filesystem-process-path-from-host-path filesystem host-path))))))))

(defun %llm-file-request-text (ctx ref)
  "The exact text one durable file occurrence contributes to every provider request.

This is the same deterministic handle text the adapter receives at dispatch, which
is what a caller logging durable history needs."
  (file-handle-text ref (%file-read-path (%llm ctx) ref)))

(defun %for-adapter (service options adapter)
  "OPTIONS with replay state dropped from messages another adapter owns.

Replay state is adapter-private, so a message whose historical route belongs to a
different adapter instance keeps its provider and model but loses the state.  The
request comes back identical when nothing was stripped."
  (let ((messages (getf options :messages))
        (changed nil))
    (let ((filtered
            (map 'vector
                 (lambda (message)
                   (let ((source (message-source message)))
                     (if (or (not (eq (message-role message) :assistant))
                             (not (eq (message-source-kind source) :model))
                             (null (message-source-replay-state source))
                             (let ((registration (gethash (message-source-provider source)
                                                          (llm-runtime-adapters service))))
                               (and registration
                                    (eq (getf registration :adapter) adapter))))
                         message
                         (progn
                           (setf changed t)
                           (freeze-message
                            (%plist-put message :source
                                        (list :kind :model
                                              :provider (message-source-provider source)
                                              :model (message-source-model source))))))))
                 messages)))
      (if changed (%plist-put options :messages filtered) options))))

;;; ---------------------------------------------------------------------------
;;; Dispatching a call
;;; ---------------------------------------------------------------------------

(defun %adapter-failure-chunk (error signal)
  "Convert one adapter throw into the stream protocol's terminal outcome.

A request whose signal has aborted, or a failure that classifies itself as
ABORTED, ends the stream as `aborted`; everything else ends it as `error`."
  (let ((failure (normalize-llm-failure error)))
    (list :type :finish
          :reason (list :kind (if (or (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
                                      (equal "ABORTED" (getf failure :code)))
                                  :aborted
                                  :error)
                        :failure failure))))

(defun %adapter-stream (ctx options prepared &key on-chunk)
  "The final adapter boundary: selection, dispatch, and projection, in one vector.

ON-CHUNK travels to the adapter's own `:stream' closure, which is the one the
prepared call captured; see ADAPTER-STREAM for what honoring it means.

Adapter selection, dispatch, and iteration failures become one terminal failure
chunk, so nothing a provider SDK threw escapes as a raw condition.  Middleware
and downstream consumer failures are not caught here, because they happen outside
this function: a listener runs in the waterfall above it.

PREPARED, when given, is the dispatch record LLM-PREPARE-CALL captured.  The
call-config comparison runs twice on that path — once in the prepared handle and
once here — because a waterfall listener runs between them and may rewrite the
request."
  (handler-case
      (let* ((service (%llm ctx))
             (registration (or (getf prepared :registration)
                               (%registration service (getf options :provider))))
             (adapter (getf registration :adapter))
             (model-info nil)
             (resolved-config nil)
             (dispatch nil))
        (if (null prepared)
            (let ((adapter-call (adapter-prepare-call adapter
                                                      (getf options :provider)
                                                      (getf options :model)
                                                      (getf options :signal))))
              (setf model-info (%normalize-model-info registration (getf options :model)
                                                      (getf adapter-call :model)))
              (setf resolved-config (getf (%resolve-call-with-info options model-info) :config))
              (setf dispatch (getf adapter-call :stream)))
            (setf model-info (getf prepared :model-info)
                  resolved-config (getf prepared :config)
                  dispatch (getf prepared :dispatch)))
        (when (and prepared (not (call-config-equals options resolved-config)))
          (error (make-llm-error "prepared LLM call config changed before adapter dispatch"
                                 "INVALID_PREPARED_CALL")))
        (let* ((resolved-options (if (call-config-equals options resolved-config)
                                     options
                                     (%merge-call-config options resolved-config)))
               (messages (getf resolved-options :messages))
               ;; Files are never dispatched natively: every route receives handle
               ;; text.
               (projected (if (some (lambda (message) (content-has-file (message-content message)))
                                   messages)
                              (project-files-to-text
                               messages (lambda (ref) (%file-read-path service ref)))
                              messages)))
          (let ((modalities (getf model-info :input-modalities)))
            (when (and modalities
                       (not (find :image modalities))
                       (some (lambda (message) (content-has-image (message-content message)))
                             projected))
              (setf projected (project-images-for-text-model projected))))
          ;; Developer updates are projected last: the route's mode and the folded
          ;; history decide which declarations and messages the adapter sees.
          (let* ((tool-projection (project-tool-updates
                                   projected (getf resolved-options :tools)
                                   (getf model-info :tool-update)
                                   (getf resolved-options :tool-history)))
                 (final-messages (getf tool-projection :messages))
                 (final-tools (getf tool-projection :tools))
                 (base (if (eq final-messages messages)
                           resolved-options
                           (%plist-put resolved-options :messages final-messages)))
                 (projected-options (if (eq final-tools (getf resolved-options :tools))
                                        base
                                        (%plist-put base :tools final-tools))))
            ;; The keyword travels only when there is a callback: a dispatch the
            ;; host built for the whole-vector contract is a function of one
            ;; argument, and the port must not require every one of them to know
            ;; about a streaming caller it will never serve.
            (if on-chunk
                (funcall dispatch (%for-adapter service projected-options adapter)
                         :on-chunk on-chunk)
                (funcall dispatch (%for-adapter service projected-options adapter))))))
    (error (condition)
      (vector (%adapter-failure-chunk condition (getf options :signal))))))

(defun %stream-with-registration (ctx options prepared &key on-chunk)
  "Wrap one dispatch in the `llm/stream` waterfall.

The last argument is the innermost continuation, which reaches the adapter's
stream when every listener has passed the request along; a listener that returns
without calling `next` replaces the stream instead.  A listener receives the
request and the continuation, and returns the chunk vector."
  (cordis:context-waterfall
   ctx
   'llm/stream
   options
   (lambda (options next)
     (declare (ignore next))
     (%adapter-stream ctx options prepared :on-chunk on-chunk))))

(defun %llm-stream (ctx options &key on-chunk)
  "Stream one model call as raw chunks, as a vector, or through ON-CHUNK.

OPTIONS is the full request and its :PROVIDER selects the adapter.  Replay state
is retained only when the same adapter instance owns its historical provider and
the target provider.  Adapter selection, dispatch, and iteration failures become
a terminal `error` or `aborted` finish chunk; middleware and consumer failures
remain signalled."
  (%stream-with-registration ctx (%normalize-request-messages options) nil
                             :on-chunk on-chunk))

;;; ---------------------------------------------------------------------------
;;; The public entry points
;;; ---------------------------------------------------------------------------
;;; The source's functions take the reading context first and resolve the
;;; service from it.  That shape is preserved because every consumer calls it,
;;; and a native consumer may also hand the service instance directly.  When the
;;; context resolves the legacy service instead of this one, the call forwards to
;;; the legacy function unchanged so a composition whose row has not swapped yet
;;; keeps its behaviour.  The wrappers go away with the legacy package.

(defun llm-register-adapter (ctx providers adapter)
  "Register ADAPTER for the provider routes PROVIDERS, owned by CTX's fiber.

CTX is a context or this service; see %LLM-CONTEXT.  When it names the legacy
service the legacy implementation performs the registration, so a staged
composition keeps one registry."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-register-adapter (%llm-context ctx) providers adapter)
        (eikonal.harness.llm.llm:llm-register-adapter
         (%llm-context ctx) providers adapter))))

(defun llm-list-providers (ctx)
  "Describe CTX's provider routes, in registration order, detached."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-list-providers (%llm-context ctx))
        (eikonal.harness.llm.llm:llm-list-providers (%llm-context ctx)))))

(defun llm-provider-retry-policy (ctx provider)
  "The retry policy captured when PROVIDER was registered, with defaults resolved."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-provider-retry-policy (%llm-context ctx) provider)
        (eikonal.harness.llm.llm:llm-provider-retry-policy
         (%llm-context ctx) provider))))

(defun llm-image-request-pricing (ctx provider model)
  "The owning adapter's image pricing for one exact route, or NIL."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-image-request-pricing (%llm-context ctx) provider model)
        (eikonal.harness.llm.llm:llm-image-request-pricing
         (%llm-context ctx) provider model))))

(defun llm-register-configurable-providers (ctx entries)
  "Declare provider routes an adapter plugin can activate through configuration."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-register-configurable-providers (%llm-context ctx) entries)
        (eikonal.harness.llm.llm:llm-register-configurable-providers
         (%llm-context ctx) entries))))

(defun llm-list-configurable-providers (ctx)
  "List every declared configurable provider, registered or dormant, detached."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-list-configurable-providers (%llm-context ctx))
        (eikonal.harness.llm.llm:llm-list-configurable-providers (%llm-context ctx)))))

(defun llm-register-model-discovery (ctx settings-ns discover)
  "Offer to interrogate provider endpoints on behalf of one settings namespace."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-register-model-discovery (%llm-context ctx) settings-ns discover)
        (eikonal.harness.llm.llm:llm-register-model-discovery
         (%llm-context ctx) settings-ns discover))))

(defun llm-discover-models (ctx settings-ns request &optional signal)
  "Interrogate one provider endpoint for the models it advertises."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-discover-models (%llm-context ctx) settings-ns request signal)
        (eikonal.harness.llm.llm:llm-discover-models
         (%llm-context ctx) settings-ns request signal))))

(defun llm-resolve-model-info (ctx provider model &optional signal)
  "Resolve and validate all metadata the adapter owning PROVIDER has for MODEL."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-resolve-model-info (%llm-context ctx) provider model signal)
        (eikonal.harness.llm.llm:llm-resolve-model-info
         (%llm-context ctx) provider model signal))))

(defun llm-resolve-call-config (ctx config &optional signal)
  "Validate CONFIG against its exact model capability, materializing adapter defaults."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-resolve-call-config (%llm-context ctx) config signal)
        (eikonal.harness.llm.llm:llm-resolve-call-config
         (%llm-context ctx) config signal))))

(defun llm-list-models (ctx provider)
  "Discover the models the adapter owning PROVIDER advertises, in its preferred order."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-list-models (%llm-context ctx) provider)
        (eikonal.harness.llm.llm:llm-list-models (%llm-context ctx) provider))))

(defun llm-prepare-call (ctx config &optional signal)
  "Resolve one call under its current adapter registration."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-prepare-call (%llm-context ctx) config signal)
        (eikonal.harness.llm.llm:llm-prepare-call
         (%llm-context ctx) config signal))))

(defun llm-file-request-text (ctx ref)
  "The exact text one durable file occurrence contributes to every provider request."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-file-request-text (%llm-context ctx) ref)
        (eikonal.harness.llm.llm:llm-file-request-text (%llm-context ctx) ref))))

(defun llm-stream (ctx options &key on-chunk)
  "Stream one model call as raw chunks, as a vector, or through ON-CHUNK."
  (let ((service (%native-llm ctx)))
    (if service
        (%llm-stream (%llm-context ctx) options :on-chunk on-chunk)
        (eikonal.harness.llm.llm:llm-stream
         (%llm-context ctx) options :on-chunk on-chunk))))

;;; ---------------------------------------------------------------------------
;;; The adapter protocol bridge
;;; ---------------------------------------------------------------------------
;;; The provider protocol is the seam's contract: a provider subclass implements
;;; these generic functions, and the service calls them.  A legacy provider
;;; (EIKONAL.HARNESS.LLM.LLM:LLM-ADAPTER) still specializes the legacy generics,
;;; while NATIVE.LLM-DEEPSEEK specializes these; both must dispatch for either
;;; service while the tree row is staged.  The two directions are one pair of
;;; methods per operation, with the same lambda list, so no call shape moves.
;;;
;;; The bridge goes away with the legacy package.

(defmethod adapter-provider-info
    ((adapter eikonal.harness.llm.llm:llm-adapter) provider)
  (eikonal.harness.llm.llm:adapter-provider-info adapter provider))

(defmethod adapter-provider-retry-policy
    ((adapter eikonal.harness.llm.llm:llm-adapter) provider)
  (eikonal.harness.llm.llm:adapter-provider-retry-policy adapter provider))

(defmethod adapter-image-request-pricing
    ((adapter eikonal.harness.llm.llm:llm-adapter) provider model)
  (eikonal.harness.llm.llm:adapter-image-request-pricing adapter provider model))

(defmethod adapter-list-models
    ((adapter eikonal.harness.llm.llm:llm-adapter) provider)
  (eikonal.harness.llm.llm:adapter-list-models adapter provider))

(defmethod adapter-resolve-model
    ((adapter eikonal.harness.llm.llm:llm-adapter) provider model &optional signal)
  (eikonal.harness.llm.llm:adapter-resolve-model adapter provider model signal))

(defmethod adapter-prepare-call
    ((adapter eikonal.harness.llm.llm:llm-adapter) provider model &optional signal)
  (eikonal.harness.llm.llm:adapter-prepare-call adapter provider model signal))

(defmethod adapter-stream
    ((adapter eikonal.harness.llm.llm:llm-adapter) options &key on-chunk)
  (eikonal.harness.llm.llm:adapter-stream adapter options :on-chunk on-chunk))

(defmethod eikonal.harness.llm.llm:adapter-provider-info ((adapter llm-adapter) provider)
  (adapter-provider-info adapter provider))

(defmethod eikonal.harness.llm.llm:adapter-provider-retry-policy
    ((adapter llm-adapter) provider)
  (adapter-provider-retry-policy adapter provider))

(defmethod eikonal.harness.llm.llm:adapter-image-request-pricing
    ((adapter llm-adapter) provider model)
  (adapter-image-request-pricing adapter provider model))

(defmethod eikonal.harness.llm.llm:adapter-list-models ((adapter llm-adapter) provider)
  (adapter-list-models adapter provider))

(defmethod eikonal.harness.llm.llm:adapter-resolve-model
    ((adapter llm-adapter) provider model &optional signal)
  (adapter-resolve-model adapter provider model signal))

(defmethod eikonal.harness.llm.llm:adapter-prepare-call
    ((adapter llm-adapter) provider model &optional signal)
  (adapter-prepare-call adapter provider model signal))

(defmethod eikonal.harness.llm.llm:adapter-stream
    ((adapter llm-adapter) options &key on-chunk)
  (adapter-stream adapter options :on-chunk on-chunk))
