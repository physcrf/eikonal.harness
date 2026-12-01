;;;; index.lisp --- the agent skill provider registry
;;;;
;;;; Port of `packages/skill/skill/src/index.ts', the Service Definition role of
;;;; the skill capability seam.  Concrete providers decide where skills come
;;;; from; this service merges provider catalogs, resolves the winning skill for
;;;; a name, and exposes the winning summaries and definitions to consumers.
;;;;
;;;; This is the P3 port.  SKILL-REGISTRY is a plain DEFINE-SERVICE class, not a
;;;; `cordis:service'; the registration context arrives as a constructor
;;;; argument, ACTIVATE resets the disposer list, and DEACTIVATE runs it in
;;;; reverse.  The service owns no registration of its own — provider and runtime
;;;; registrations are filed by the caller's context — so the list is empty today
;;;; and the empty case is still the contract that makes a partial ACTIVATE safe
;;;; to roll back.
;;;;
;;;; Differences from the source port:
;;;;
;;;;   The vocabulary is shared with the legacy package
;;;;     A summary, candidate, definition, provider control, observation, and
;;;;     catalog snapshot are structures.  Two packages defining them would be
;;;;     two runtime classes, so PACKAGE.LISP imports the legacy definitions and
;;;;     re-exports them.  This is what lets a native provider register into a
;;;;     legacy registry (still mounted by `boot/standard-driver') and a legacy
;;;;     provider register into this one while both containers exist.
;;;;
;;;;   The provider protocol is copied, and bridged both ways
;;;;     `skill-provider', SKILL-PROVIDER-NAME, SKILL-PROVIDER-LIST, and
;;;;     SKILL-PROVIDER-GET are re-homed here.  Each legacy spelling is
;;;;     specialized on this class and each native spelling on the legacy class,
;;;;     so whichever object a registry holds it dispatches through the code that
;;;;     can answer it.
;;;;
;;;;   The registry operations are generics
;;;;     The source's entry points were plain functions over one concrete class.
;;;;     They are generic here so a native consumer handed the legacy registry the
;;;;     tree still provides dispatches to the legacy implementation, while a
;;;;     native registry runs the ported one.  The lambda lists are unchanged.
;;;;
;;;;   The context is a constructor argument, not a service lookup
;;;;     The source read `cordis:service-ctx registry' for its logger and for the
;;;;     `skills/change' dispatch.  CONTEXT is supplied by the composition and is
;;;;     read through SKILL-REGISTRY-CONTEXT; no body calls `cordis:context-get'.
;;;;     The logging and event facilities themselves are still the host's, so
;;;;     `cordis:context-logger' and `cordis:context-parallel' remain at those two
;;;;     sites.
;;;;
;;;;   The configuration is resolved by the service
;;;;     The source got its one bound from the Cordis configuration channel.  Here
;;;;     the constructor takes CONFIGURATION and INITIALIZE-INSTANCE resolves and
;;;;     validates it, so a direct construction and a row mount refuse the same
;;;;     value.  The schema is kept for a composition that validates before
;;;;     constructing.
;;;;
;;;; The rest — synchronous providers, the structure-typed observation and
;;;; invocation policy, the weak scope table, the revision/retry cache, and the
;;;; exact refusal wording — is unchanged from the source port.

(in-package #:eikonal.harness.native.skill)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +skill-name-pattern+ "\\A[a-z0-9]+(?:-[a-z0-9]+)*\\z"
  :test #'equalp
  :documentation "The public skill-name grammar: kebab-case, no leading or trailing hyphen.

The anchors are CL-PPCRE's modeless `\\A' and `\\z', not `^' and `$': a bare `$'
also matches before a trailing newline, so `\"demo\n\"' would pass a check the
original's RegExp refuses.")

(alexandria:define-constant +default-collect-cache-entries+ 128
  :test #'equalp
  :documentation "How many completed catalogs one registry keeps when the config names none.")

(alexandria:define-constant +max-collect-attempts+ 2
  :test #'equalp
  :documentation "How many times one `collect' retries a catalog invalidated while it ran.

Two, so a busy registry that mutates under every read still answers rather than
retrying forever; the second result is returned uncached when it too raced.")

(alexandria:define-constant +runtime-provider+ "runtime"
  :test #'equalp
  :documentation "The provider name runtime contributions are addressed by, and the one name a
provider registration may not claim.")

(alexandria:define-constant +runtime-rank+ 250
  :test #'equalp
  :documentation "The rank a runtime contribution carries.

Lower than +BUNDLED-SKILL-RANK+, so a packaged provider's skill outranks a
runtime registration of the same name within one layer.")

;;; +BUNDLED-SKILL-RANK+ and +SKILLS-SERVICE-NAME+ are imported from the legacy
;;; package: the filesystem provider and the tree's `:provide' mapping must name
;;; the exact symbols the legacy package exports.  They are re-exported above.

;;; ---------------------------------------------------------------------------
;;; The name grammar and the invocation policy
;;; ---------------------------------------------------------------------------
;;; SKILL-INVOCATION-POLICY, its constructor, predicate, and two readers are
;;; imported: a policy crosses between the two registries, so it must be one
;;; structure class.  The two predicates below read it through the shared readers.

(defun skill-name-p (name)
  "Return whether NAME is a valid kebab-case skill name."
  (and (stringp name)
       (ppcre:scan +skill-name-pattern+ name)
       t))

(defun skill-model-invocable-p (skill)
  "Return whether SKILL may be advertised to and loaded by a model."
  (skill-invocation-policy-model-invocable (skill-summary-invocation skill)))

(defun skill-user-invocable-p (skill)
  "Return whether SKILL may be advertised to and loaded by a human-facing command."
  (skill-invocation-policy-user-invocable (skill-summary-invocation skill)))

;;; ---------------------------------------------------------------------------
;;; The provider protocol
;;; ---------------------------------------------------------------------------

(defclass skill-provider ()
  ((name :initarg :name :reader skill-provider-name))
  (:documentation
   "One source of skills, such as a local directory or a remote registry.

A provider plugin registers synchronously during apply; anything the original
awaited inside `list' — remote initialization, authentication, discovery — is
answered synchronously by this port's implementation of it.

The class is re-homed here so a native provider is a native instance, while the
bridge at the end of this file lets a legacy provider register into this
registry and a native provider register into the legacy one."))

(defgeneric skill-provider-list (provider options)
  (:documentation
   "Answer PROVIDER's candidates for OPTIONS, or NIL when discovery was skipped.

OPTIONS is the reader's own plist, borrowed: a provider reads `:CWD' and
`:SIGNAL' from it.  The answer is either a vector of candidates — the
complete-array shorthand — or a SKILL-PROVIDER-OBSERVATION when the candidates
came from incomplete discovery.")
  (:method ((provider skill-provider) options)
    (declare (ignore options))
    (error 'skill-provider-output-error
           :message (format nil "skill provider \"~a\" does not implement list()"
                            (skill-provider-name provider)))))

(defgeneric skill-provider-get (provider candidate options)
  (:documentation
   "Load CANDIDATE's complete body for PROVIDER, or NIL when it is no longer
loadable.  OPTIONS is borrowed the same way SKILL-PROVIDER-LIST borrows it.")
  (:method ((provider skill-provider) candidate options)
    (declare (ignore candidate options))
    (error 'skill-provider-output-error
           :message (format nil "skill provider \"~a\" does not implement get()"
                            (skill-provider-name provider)))))

(defclass skill-runtime-provider (skill-provider)
  ()
  (:documentation
   "The provider that owns runtime contributions' `get'.

Runtime skills are injected directly by the registry, so this provider's list is
always empty and its `get' answers the definition the candidate already locates."))

(defmethod skill-provider-list ((provider skill-runtime-provider) options)
  (declare (ignore provider options))
  (vector))

(defmethod skill-provider-get ((provider skill-runtime-provider) candidate options)
  (declare (ignore provider options))
  (skill-candidate-locator candidate))

(defparameter +runtime-skill-provider+
  (make-instance 'skill-runtime-provider :name +runtime-provider+)
  "The one runtime provider every layer's runtime contributions address.")

;;; ---------------------------------------------------------------------------
;;; Rendering one skill for the model
;;; ---------------------------------------------------------------------------

(defun escape-attr (value)
  "VALUE escaped for an attribute position in skill markup."
  (with-output-to-string (out)
    (loop for char across value
          do (case char
               (#\& (write-string "&amp;" out))
               (#\" (write-string "&quot;" out))
               (#\< (write-string "&lt;" out))
               (t (write-char char out))))))

(defun escape-text (value)
  "VALUE escaped for a prose position in skill markup.

Provider-supplied text must not be able to open or close the framing tags, so
the three delimiters are escaped; an apostrophe is not a delimiter and is left
alone."
  (with-output-to-string (out)
    (loop for char across value
          do (case char
               (#\& (write-string "&amp;" out))
               (#\< (write-string "&lt;" out))
               (#\> (write-string "&gt;" out))
               (t (write-char char out))))))

(defun %render-resource-hint (skill)
  "The two-line resource hint for SKILL, as a list of strings."
  (let ((base (skill-summary-resource-base skill)))
    (if (null base)
        (list (format nil "Resources for this skill are managed by provider \"~a\"."
                      (escape-text (skill-summary-provider skill)))
              "Load referenced resources only as needed.")
        (ecase (skill-resource-base-kind base)
          (:directory
           (list (format nil "Base directory for this skill: ~a"
                         (escape-text (skill-resource-base-path base)))
                 (concatenate 'string
                              "Resolve relative paths mentioned by this skill against the base"
                              " directory before using them. Load referenced resources only as needed.")))
          (:url
           (list (format nil "Base URL for this skill: ~a"
                         (escape-text (skill-resource-base-url base)))
                 (concatenate 'string
                              "Resolve relative URLs mentioned by this skill against the base URL"
                              " before using them. Load referenced resources only as needed.")))
          (:opaque
           (list (format nil "Resources for this skill: ~a"
                         (escape-text (skill-resource-base-description base)))
                 "Load referenced resources only as needed."))))))

(defun render-skill-content (skill)
  "The complete model-facing `<skill_content>' block for SKILL.

Shared verbatim by the `skill' tool result and the user-explicit invocation
injection, so the model sees one canonical shape on both paths.  The name rides
an escaped attribute; the body is embedded verbatim, because skills are trusted
local content and the caller's own invocation text stays outside this wrapper."
  (format nil
          "<skill_content name=\"~a\">~%<skill_resources>~%~{~a~%~}</skill_resources>~%~%<skill_instructions>~%~a~%</skill_instructions>~%</skill_content>"
          (escape-attr (skill-summary-name skill))
          (%render-resource-hint skill)
          (skill-definition-content skill)))

;;; ---------------------------------------------------------------------------
;;; The context message source a user-explicit invocation injects
;;; ---------------------------------------------------------------------------

(defun skill-invocation-source (name)
  "The durable source one user-explicit skill invocation's context message carries.

The user's own words ride a plain user message and the rendered skill body
follows as injected `instructions'-form context carrying this source, so
transcript consumers present the injection from metadata instead of re-parsing
the model-facing text."
  (list :kind :skill-invocation :form :instructions :name name))

(defun skill-invocation-source-p (source)
  "Whether SOURCE is the source SKILL-INVOCATION-SOURCE builds."
  (and (consp source) (eq (getf source :kind) :skill-invocation)))

;;; ---------------------------------------------------------------------------
;;; Cancellation and failure rendering
;;; ---------------------------------------------------------------------------

(defun %error-message (value)
  "VALUE rendered as a string without letting a hostile renderer escape.

The original's `String(error)' answers a string for every value; PRINC-TO-STRING
is the same total renderer here, and the case it cannot serve — a value whose
own printer fails — is contained rather than propagated."
  (handler-case (princ-to-string value)
    (error () "[unrenderable thrown value]")))

(defun %to-error (value)
  "VALUE as a condition to signal: itself when it is one, else a rendered wrapper.

A condition reason is re-signalled whole, so a caller that aborted a lookup with
its own condition reads that condition back rather than a wrapper around it."
  (if (typep value 'condition)
      value
      (make-condition 'skill-thrown-error :message (%error-message value))))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when SIGNAL has already aborted."
  (when (and signal (abort-signal-aborted-p signal))
    (error (%to-error (abort-signal-reason signal)))))

(defun %wait-with-abort (thunk signal)
  "Call THUNK and answer its value, re-signalling SIGNAL's reason on the way out."
  (%throw-if-aborted signal)
  (prog1 (funcall thunk)
    (%throw-if-aborted signal)))

;;; ---------------------------------------------------------------------------
;;; Validation
;;; ---------------------------------------------------------------------------

(defun %assert-positive-integer (name value &optional (minimum 1))
  "Refuse VALUE when it is not an integer at or above MINIMUM, naming NAME."
  (unless (and (integerp value) (>= value minimum))
    (error 'skill-config-error :name name :minimum minimum :value value))
  value)

(defun %validate-invocation (invocation subject class)
  "Refuse INVOCATION unless it is absent or a policy, naming SUBJECT in CLASS.

The original's two non-boolean arms have no reachable failure here: a policy's
two members are booleans by construction, so only the object-shaped arm can fire."
  (when (and invocation (not (skill-invocation-policy-p invocation)))
    (error class
           :message (format nil "~a with a non-object invocation policy" subject))))

(defun %validate-candidate (candidate provider-name)
  "Refuse CANDIDATE unless it is well formed for PROVIDER-NAME."
  (let ((name (skill-summary-name candidate))
        (description (skill-summary-description candidate)))
    (unless (stringp name)
      (error 'skill-provider-candidate-error
             :message (format nil "skill provider \"~a\" returned a non-string skill name"
                              provider-name)))
    (unless (skill-name-p name)
      (error 'skill-provider-candidate-error
             :message (format nil "skill provider \"~a\" returned invalid skill name \"~a\""
                              provider-name name)))
    (unless (stringp description)
      (error 'skill-provider-candidate-error
             :message (format nil "skill provider \"~a\" returned skill \"~a\" with a non-string description"
                              provider-name name)))
    (when (zerop (length description))
      (error 'skill-provider-candidate-error
             :message (format nil "skill provider \"~a\" returned skill \"~a\" without a description"
                              provider-name name)))
    (%validate-invocation (skill-summary-invocation candidate)
                          (format nil "skill provider \"~a\" returned skill \"~a\""
                                  provider-name name)
                          'skill-provider-candidate-error)
    (let ((when-to-use (skill-summary-when-to-use candidate)))
      (when (and when-to-use (not (stringp when-to-use)))
        (error 'skill-provider-candidate-error
               :message (format nil "skill provider \"~a\" returned skill \"~a\" with a non-string whenToUse"
                                provider-name name))))
    (unless (stringp (skill-summary-source candidate))
      (error 'skill-provider-candidate-error
             :message (format nil "skill provider \"~a\" returned skill \"~a\" with a non-string source"
                              provider-name name)))
    (unless (realp (skill-candidate-rank candidate))
      (error 'skill-provider-candidate-error
             :message (format nil "skill provider \"~a\" returned skill \"~a\" with an invalid rank"
                              provider-name name)))
    (let ((provider (skill-summary-provider candidate)))
      (unless (stringp provider)
        (error 'skill-provider-candidate-error
               :message (format nil "skill provider \"~a\" returned skill \"~a\" with a non-string provider"
                                provider-name name)))
      (unless (equal provider provider-name)
        (error 'skill-provider-candidate-error
               :message (format nil "skill provider \"~a\" returned skill \"~a\" for provider \"~a\""
                                provider-name name provider))))
    (let ((path (skill-summary-path candidate)))
      (when (and path (not (stringp path)))
        (error 'skill-provider-candidate-error
               :message (format nil "skill provider \"~a\" returned skill \"~a\" with a non-string path"
                                provider-name name)))))
  candidate)

(defun %validate-runtime-skill (skill)
  "Refuse SKILL unless it may enter a layer as a runtime contribution."
  (let ((name (getf skill :name))
        (description (getf skill :description)))
    (unless (skill-name-p name)
      (error 'skill-registration-error
             :message (format nil "invalid skill name \"~a\"" (princ-to-string name))))
    (unless (and (stringp description) (plusp (length description)))
      (error 'skill-registration-error
             :message (format nil "skill \"~a\" requires a description" name)))
    (%validate-invocation (getf skill :invocation)
                          (format nil "runtime skill \"~a\"" name)
                          'skill-registration-error))
  skill)

(defun %validate-definition (definition)
  "Refuse DEFINITION unless the body a provider loaded is well formed.

Checked separately from the candidate that addressed it, because a provider's
own parser or remote source is what produced this, not the registry."
  (let ((name (skill-definition-name definition))
        (description (skill-definition-description definition)))
    (unless (stringp name)
      (error 'skill-definition-error :message "loaded skill name must be a string"))
    (unless (skill-name-p name)
      (error 'skill-definition-error
             :message (format nil "loaded skill has invalid name \"~a\"" name)))
    (unless (stringp description)
      (error 'skill-definition-error
             :message (format nil "loaded skill \"~a\" description must be a string" name)))
    (when (zerop (length description))
      (error 'skill-definition-error
             :message (format nil "loaded skill \"~a\" requires a description" name)))
    (%validate-invocation (skill-definition-invocation definition)
                          (format nil "loaded skill \"~a\"" name)
                          'skill-definition-error)
    (let ((when-to-use (skill-definition-when-to-use definition)))
      (when (and when-to-use (not (stringp when-to-use)))
        (error 'skill-definition-error
               :message (format nil "loaded skill \"~a\" whenToUse must be a string" name))))
    (unless (stringp (skill-definition-source definition))
      (error 'skill-definition-error
             :message (format nil "loaded skill \"~a\" source must be a string" name)))
    (unless (stringp (skill-definition-provider definition))
      (error 'skill-definition-error
             :message (format nil "loaded skill \"~a\" provider must be a string" name)))
    (unless (stringp (skill-definition-content definition))
      (error 'skill-definition-error
             :message (format nil "loaded skill \"~a\" content must be a string" name)))
    (let ((path (skill-definition-path definition)))
      (when (and path (not (stringp path)))
        (error 'skill-definition-error
               :message (format nil "loaded skill \"~a\" path must be a string" name)))))
  definition)

;;; ---------------------------------------------------------------------------
;;; Projections and ordering
;;; ---------------------------------------------------------------------------

(defun %to-summary (skill)
  "SKILL projected to a summary, dropping its rank, locator, body and metadata."
  (make-skill-summary
   :name (skill-summary-name skill)
   :path (skill-summary-path skill)
   :description (skill-summary-description skill)
   :when-to-use (skill-summary-when-to-use skill)
   :invocation (skill-summary-invocation skill)
   :source (skill-summary-source skill)
   :provider (skill-summary-provider skill)
   :resource-base (skill-summary-resource-base skill)))

(defun %runtime-candidate (skill)
  "SKILL as the candidate this registry's own layer contributes for DEFINITION."
  (make-skill-candidate
   :name (skill-definition-name skill)
   :description (skill-definition-description skill)
   :when-to-use (skill-definition-when-to-use skill)
   :invocation (skill-definition-invocation skill)
   :source (skill-definition-source skill)
   :provider (skill-definition-provider skill)
   :resource-base (skill-definition-resource-base skill)
   :path (skill-definition-path skill)
   :rank +runtime-rank+
   :locator skill
   :metadata (skill-definition-metadata skill)))

(defun %registration-definition (skill)
  "The definition a runtime registration SKILL installs, with its two defaults."
  (make-skill-definition
   :name (getf skill :name)
   :description (getf skill :description)
   :when-to-use (getf skill :when-to-use)
   :invocation (or (getf skill :invocation) (make-skill-invocation-policy))
   :source (getf skill :source)
   :provider (or (getf skill :provider) +runtime-provider+)
   :resource-base (getf skill :resource-base)
   :path (getf skill :path)
   :content (getf skill :content)
   :metadata (getf skill :metadata)))

(defun %compare-skill-summaries (left right)
  "Order two summaries by name code point.

STRING< answers the mismatching index, which is 0 for two names whose first
character differs; the port's truth values are T and NIL, so the index is
normalized here rather than left as a generalized boolean."
  (and (string< (skill-summary-name left) (skill-summary-name right)) t))

(defun %compare-indexed-candidates (left right)
  "Order two indexed candidates by rank, then provider order, then local order."
  (let ((rank (- (skill-candidate-rank (indexed-candidate-candidate left))
                 (skill-candidate-rank (indexed-candidate-candidate right)))))
    (if (not (zerop rank))
        (minusp rank)
        (let ((order (- (indexed-candidate-provider-order left)
                        (indexed-candidate-provider-order right))))
          (if (not (zerop order))
              (minusp order)
              (< (indexed-candidate-local-order left)
                 (indexed-candidate-local-order right)))))))

(defun %string-less-p (left right)
  "Whether LEFT sorts before RIGHT by code point, as T or NIL."
  (and (string< left right) t))

(defun %hash-table-values (table)
  "TABLE's values as a fresh list."
  (loop for value being the hash-values of table collect value))

;;; ---------------------------------------------------------------------------
;;; One scope's contribution
;;; ---------------------------------------------------------------------------

(defstruct (skill-layer
            (:constructor %make-skill-layer (scope providers runtime)))
  "One scope's complete skill-registry contribution."
  (scope nil :read-only t)
  (providers nil :read-only t)
  (runtime nil :read-only t))

(defun make-skill-layer (scope)
  "Build the layer for SCOPE, or for NIL meaning the context-global one.

The duplicate diagnostic names the collision as scoped only when there is a
scope to name, which is the one sentence the original spells two ways."
  (%make-skill-layer
   scope
   (make-named-entries
    (lambda (name)
      (make-condition 'skill-provider-already-registered-error
                      :name name
                      :scoped (and scope t))))
   (make-hash-table :test #'equal)))

(defmethod layer-empty-p ((layer skill-layer))
  "Whether LAYER holds nothing a scope could still contribute."
  (and (named-entries-empty-p (skill-layer-providers layer))
       (zerop (hash-table-count (skill-layer-runtime layer)))))

(defstruct (indexed-candidate
            (:constructor make-indexed-candidate (candidate provider provider-order
                                                           local-order layer)))
  "One candidate together with where it came from and what it is ranked against.

LAYER is retained so a stale-definition invalidation can verify the exact
registration that produced the entry is still live."
  (candidate nil :read-only t)
  (provider nil :read-only t)
  (provider-order 0 :read-only t)
  (local-order 0 :read-only t)
  (layer nil :read-only t))

(defstruct (registered-provider
            (:constructor make-registered-provider (provider order)))
  "One provider registration retained by its layer."
  (provider nil :read-only t)
  (order 0 :read-only t))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :collect-cache-max-entries
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-collect-cache-entries+)))
  "The service's configuration shape: one completed-catalog cache bound.

No schema default beyond the schema's own bound, so a deployment that names
nothing gets the same 128 the direct-construction path resolves.")

(defun validate-config (config)
  "Validate CONFIG against the service's schema, for a composition that asks first."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service skill-registry
    (:documentation
     "Layered registry of skill providers, provided to the tree as `skills'.

The shape the tools registry established: a registration files into the layer of
its calling context's scope, a read merges the global layer with the viewing
scope's chain, the nearest layer's entry wins a duplicate name outright, and
rank decides duplicates only within one layer.

CONTEXT is the registration context: it supplies the logger a warning is reported
through and the event bus `skills/change' is dispatched on.  CONFIGURATION is the
row's own configuration; INITIALIZE-INSTANCE resolves its cache bound so a direct
construction and a row mount refuse the same value.

The class is a plain native service, not a `cordis:service': the compat adapter
provides the instance under the imported +SKILLS-SERVICE-NAME+ key, which is why
it is not a framework service.  ACTIVATE resets DISPOSERS and DEACTIVATE runs
them reversed; the seam owns no registration of its own, so the list is empty
today and the empty case is still the contract that makes a partial ACTIVATE safe
to roll back.")
  ((context :initarg :context
            :reader skill-registry-context)
   (configuration :initarg :configuration
                  :initform nil
                  :reader skill-registry-configuration)
   (collect-cache-max-entries :initform +default-collect-cache-entries+
                              :accessor %collect-cache-max-entries)
   (layers :initform nil :accessor %layers)
   (collect-cache :initform nil :accessor %collect-cache)
   (collect-cache-order :initform '() :accessor %collect-cache-order)
   (revision :initform 0 :accessor %revision)
   (next-provider-order :initform 0 :accessor %next-provider-order)
   (scope-ids :initform nil :accessor %scope-ids)
   (next-scope-id :initform 1 :accessor %next-scope-id)
   (disposers :initform '() :accessor skill-registry-disposers)))

(defmethod initialize-instance :after ((registry skill-registry)
                                       &key &allow-other-keys)
  "Resolve the cache bound and build the layer store.

The bound is resolved here as well as by VALIDATE-CONFIG, because a direct
construction never passes through a composition's validator."
  (let* ((config (skill-registry-configuration registry))
         (entries (or (getf config :collect-cache-max-entries)
                      +default-collect-cache-entries+)))
    (setf (%collect-cache-max-entries registry) entries)
    (%assert-positive-integer "collectCacheMaxEntries" entries 1)
    (setf (%collect-cache registry) (make-hash-table :test #'equal)
          ;; Weak, so a registry's own bookkeeping does not keep a scope key
          ;; alive — the original's WeakMap, spelled with weak hash keys.
          (%scope-ids registry) (make-hash-table :test 'eq :weakness :key))
    (setf (%layers registry)
          (make-scoped-layers
           (lambda (scope) (make-skill-layer scope))
           ;; Unfiltered on purpose: a global change concerns every agent's next
           ;; catalog read, so a scoped listener subscribing here sees it too.
           (lambda () (%invalidate-cache registry)))))
  nil)

(defmethod activate ((registry skill-registry))
  "Start REGISTRY and reset its disposer list.

The seam owns no registration of its own: providers and runtime contributions
are filed by the caller's context, not by the service's activation.  The list is
still reset here, and DEACTIVATE still runs it reversed, because that is the
contract a future activation step and a partial rollback both rely on."
  (setf (skill-registry-disposers registry) '())
  registry)

(defmethod deactivate ((registry skill-registry))
  "Run every disposer REGISTRY owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state.  The list is
cleared afterwards so a reload starts clean."
  (dolist (dispose (reverse (skill-registry-disposers registry)))
    (funcall dispose))
  (setf (skill-registry-disposers registry) '())
  (values))

(defmethod cordis:service-ctx ((registry skill-registry))
  "The context REGISTRY was constructed with.

This class is not a framework service, so the framework accessor answers the
constructor argument instead of a framework slot.  A legacy consumer that reads
the context through the service instance keeps working."
  (skill-registry-context registry))

;;; ---------------------------------------------------------------------------
;;; The registry protocol
;;; ---------------------------------------------------------------------------
;;; Generic so a native consumer handed the legacy registry the tree still
;;; provides dispatches to the legacy implementation, while this registry runs
;;; the ported one.  The lambda lists are the source's.

(defgeneric skill-registry-register-provider (registry ctx create)
  (:documentation
   "Register a borrowed same-process provider for REGISTRY, answering its disposer.

CREATE is a synchronous factory receiving this registration's lifecycle and
invalidation control.  CTX decides the layer: a scope-carrying context registers
for that scope alone, a plain one registers context-globally."))

(defgeneric skill-registry-register (registry ctx skill)
  (:documentation
   "Register a borrowed readonly runtime skill SKILL, answering its disposer.

CTX decides the layer exactly as it does for a provider registration.  SKILL is
a plist carrying at least `:NAME', `:DESCRIPTION', `:SOURCE' and `:CONTENT'."))

(defgeneric skill-registry-list (registry &optional options)
  (:documentation "All sorted winning summaries for OPTIONS."))

(defgeneric skill-registry-snapshot (registry &optional options)
  (:documentation
   "Sorted summaries plus whether discovery completed within a stable revision."))

(defgeneric skill-registry-get (registry name &optional options)
  (:documentation "Load and validate NAME's winning candidate, or answer NIL."))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defmethod skill-registry-register-provider ((registry skill-registry) ctx create)
  "Register a borrowed same-process provider for REGISTRY, answering its disposer.

CREATE is a synchronous factory receiving this registration's lifecycle and
invalidation control.  CTX decides the layer: a scope-carrying context registers
for that scope alone, a plain one registers context-globally.  The original
takes the owning context from the service member `ctx.skills' resolves to; the
port passes it explicitly, on the pattern EIKONAL.HARNESS.INTERACTION.COMMANDS set.
Duplicate names within one layer and the reserved runtime name are refused.
Fiber disposal unregisters the provider, aborts its lifetime, and invalidates
the catalog caches."
  (let* ((lifecycle (make-abort-signal))
         (registration nil)
         (provider nil))
    (flet ((invalidate ()
             (let ((active registration))
               (when active
                 (let ((registered (named-entries-get
                                    (skill-layer-providers (car active))
                                    (cdr active))))
                   (when (and registered
                              (eq (registered-provider-provider registered) provider))
                     (%invalidate-cache registry)))))))
      (let ((control (make-skill-provider-control lifecycle #'invalidate)))
        (handler-case
            (progn
              (setf provider (funcall create control))
              (let ((name (skill-provider-name provider)))
                (when (equal name +runtime-provider+)
                  (error 'skill-provider-name-reserved-error :name name))
                (let ((order (%next-provider-order registry)))
                  ;; Charged before the insertion, so a registry that refuses
                  ;; this name still spends the order exactly once.
                  (incf (%next-provider-order registry))
                  (scoped-layers-effect
                   (%layers registry)
                   ctx
                   (lambda (layer)
                     (let ((undo (named-entries-insert
                                  (skill-layer-providers layer)
                                  name
                                  (make-registered-provider provider order))))
                       (setf registration (cons layer name))
                       (lambda ()
                         (setf registration nil)
                         (funcall undo)
                         (abort-signal-abort
                          lifecycle
                          (make-condition 'skill-provider-disposed-error :name name)))))
                   :label "skills.registerProvider()"))))
          (error (condition)
            (abort-signal-abort lifecycle condition)
            (error condition)))))))

(defmethod skill-registry-register ((registry skill-registry) ctx skill)
  "Register a borrowed readonly runtime skill SKILL, answering its disposer.

CTX decides the layer exactly as it does for a provider registration.  SKILL is
a plist carrying at least `:NAME', `:DESCRIPTION', `:SOURCE' and `:CONTENT';
`:WHEN-TO-USE', `:INVOCATION', `:PROVIDER', `:RESOURCE-BASE', `:PATH' and
`:METADATA' are optional.  A same-name runtime entry in one layer is first-wins:
the duplicate is warned about and receives a no-op disposer, so it cannot remove
the winner."
  (%validate-runtime-skill skill)
  (let* ((layers (%layers registry))
         (scope (scope-of ctx))
         (existing (if scope
                       (scoped-layers-peek layers scope)
                       (scoped-layers-global layers)))
         (name (getf skill :name)))
    (if (and existing
             (nth-value 1 (gethash name (skill-layer-runtime existing))))
        (progn
          (cordis:logger-warn
           (cordis:context-logger (skill-registry-context registry))
           (format nil "runtime skill \"~a\" ignored because it is already registered"
                   name))
          (lambda () nil))
        (let ((definition (%registration-definition skill)))
          (scoped-layers-effect
           layers
           ctx
           (lambda (layer)
             (setf (gethash name (skill-layer-runtime layer)) definition)
             (lambda () (remhash name (skill-layer-runtime layer))))
           :label "skills.register()")))))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defmethod skill-registry-list ((registry skill-registry) &optional options)
  "All sorted winning summaries for OPTIONS."
  (skill-catalog-snapshot-skills (skill-registry-snapshot registry options)))

(defmethod skill-registry-snapshot ((registry skill-registry) &optional options)
  "Sorted summaries plus whether discovery completed within a stable revision.

An incomplete observation is never cached, so a consumer may retain last-good
state and retry at its next request boundary."
  (let ((collected (%collect registry options)))
    (%make-skill-catalog-snapshot
     (coerce (sort (mapcar (lambda (entry)
                             (%to-summary (indexed-candidate-candidate entry)))
                           (%hash-table-values (getf collected :entries)))
                   #'%compare-skill-summaries)
             'vector)
     (getf collected :cacheable))))

(defmethod skill-registry-get ((registry skill-registry) name &optional options)
  "Load and validate NAME's winning candidate, or answer NIL.

The candidate's opaque discovery locator goes back to the provider that produced
it.  A definition whose name no longer matches the candidate that addressed it
invalidates the entry and answers NIL, which is how a provider that re-pointed
a name is noticed."
  ;; An absent OPTIONS needs no normalization: reading a plist for an absent
  ;; member answers NIL, so NIL already reads as the original's empty object.
  (when (skill-name-p name)
    (let* ((collected (%collect registry options))
           (match (progn
                    (%throw-if-aborted (getf options :signal))
                    (gethash name (getf collected :entries)))))
      (when match
        (let ((definition
                (%wait-with-abort
                 (lambda ()
                   (skill-provider-get (indexed-candidate-provider match)
                                       (indexed-candidate-candidate match)
                                       options))
                 (getf options :signal))))
          (when definition
            (%validate-definition definition)
            (if (equal (skill-definition-name definition)
                       (skill-summary-name (indexed-candidate-candidate match)))
                definition
                (progn
                  (%invalidate-entry registry match)
                  nil))))))))

;;; ---------------------------------------------------------------------------
;;; Collecting
;;; ---------------------------------------------------------------------------

(defun %collect (registry options)
  "The catalog for OPTIONS as (:ENTRIES TABLE :CACHEABLE BOOL).

A revision that moved while discovery ran is retried, because the catalog that
was read may already describe a registry that no longer exists; a busy registry
answers its second, uncached result instead of retrying forever."
  (let ((signal (getf options :signal)))
    (%throw-if-aborted signal)
    (block attempt-loop
      (loop with attempt = 1
            do (let* ((revision (%revision registry))
                      (key (%collect-cache-key registry
                                               (getf options :cwd)
                                               (scope-chain-of (getf options :scope))
                                               revision))
                      (cached (gethash key (%collect-cache registry))))
                 (when cached
                   (return-from attempt-loop (list :entries cached :cacheable t)))
                 (let ((result (%collect-fresh registry options)))
                   (%throw-if-aborted signal)
                   (cond ((/= revision (%revision registry))
                          (if (< attempt +max-collect-attempts+)
                              (incf attempt)
                              (return-from attempt-loop
                                (list :entries (getf result :entries)
                                      :cacheable nil))))
                         (t
                          (when (getf result :cacheable)
                            (%cache-collect registry key (getf result :entries)))
                          (return-from attempt-loop result)))))))))

(defun %collect-fresh (registry options)
  "Merge the global layer with OPTIONS's scope chain, nearest scope last."
  (let ((merged (make-hash-table :test #'equal))
        (cacheable t))
    (dolist (layer (cons (scoped-layers-global (%layers registry))
                         (scoped-layers-chain-layers (%layers registry)
                                                     (getf options :scope))))
      (let ((collected (%collect-layer registry layer options)))
        (unless (getf collected :cacheable)
          (setf cacheable nil))
        (dolist (entry (getf collected :entries))
          (setf (gethash (skill-summary-name (indexed-candidate-candidate entry))
                         merged)
                entry))))
    (list :entries merged :cacheable cacheable)))

(defun %collect-layer (registry layer options)
  "LAYER's own winner per name, after rank order and same-layer shadowing."
  (let* ((collected (%list-layer-candidates registry layer options))
         (entries (stable-sort (copy-list (getf collected :entries))
                               #'%compare-indexed-candidates))
         (seen (make-hash-table :test #'equal))
         (result '()))
    (dolist (entry entries)
      (let ((candidate (indexed-candidate-candidate entry)))
        (if (gethash (skill-summary-name candidate) seen)
            (cordis:logger-warn
             (cordis:context-logger (skill-registry-context registry))
             (format nil "skill \"~a\" from ~a ignored because a higher-priority skill already exists"
                     (skill-summary-name candidate)
                     (skill-summary-source candidate)))
            (progn
              (setf (gethash (skill-summary-name candidate) seen) t)
              (push entry result)))))
    (list :entries (nreverse result) :cacheable (getf collected :cacheable))))

(defun %list-layer-candidates (registry layer options)
  "Every candidate LAYER contributes, tagged with where it came from.

Runtime contributions lead, sorted by name, each carrying the reserved provider
order -1; provider candidates follow in registration order with their own local
order.  A provider that fails merely makes the catalog non-cacheable, unless the
caller's signal is what aborted, in which case the reason replaces the failure."
  (%throw-if-aborted (getf options :signal))
  (let ((signal (getf options :signal))
        (ctx (skill-registry-context registry))
        (candidates '())
        (cacheable t)
        (runtime-order 0))
    (dolist (skill (sort (%hash-table-values (skill-layer-runtime layer))
                         #'%string-less-p :key #'skill-definition-name))
      (push (make-indexed-candidate (%runtime-candidate skill)
                                    +runtime-skill-provider+
                                    -1
                                    runtime-order
                                    layer)
            candidates)
      (incf runtime-order))
    (dolist (registered (named-entries-values (skill-layer-providers layer)))
      (let ((provider (registered-provider-provider registered))
            (order (registered-provider-order registered))
            (local-order 0)
            (output nil))
        (handler-case
            (setf output (%wait-with-abort
                          (lambda () (skill-provider-list provider options))
                          signal))
          (error (condition)
            (if (and signal (abort-signal-aborted-p signal))
                (error (%to-error (abort-signal-reason signal)))
                (progn
                  (setf cacheable nil)
                  (cordis:logger-warn
                   (cordis:context-logger ctx)
                   (format nil "skill provider \"~a\" skipped: ~a"
                           (skill-provider-name provider)
                           (%error-message condition)))))))
        (when output
          (let ((observation (%normalize-provider-observation
                              output (skill-provider-name provider))))
            (unless (skill-provider-observation-complete observation)
              (setf cacheable nil))
            (loop for candidate across (skill-provider-observation-candidates observation)
                  do (%validate-candidate candidate (skill-provider-name provider))
                     (push (make-indexed-candidate candidate provider order local-order layer)
                           candidates)
                     (incf local-order))))))
    (list :entries (nreverse candidates) :cacheable cacheable)))

(defun %candidate-array-p (value)
  "Whether VALUE is one of this port's candidate arrays.

A string IS a vector, and `Array.isArray' says false for one, so the string case
has to be excluded by name rather than left to VECTORP."
  (and (vectorp value) (not (stringp value))))

(defun %normalize-provider-observation (output provider-name)
  "OUTPUT as an observation, or the refusal naming PROVIDER-NAME."
  (cond ((%candidate-array-p output)
         (make-skill-provider-observation output t))
        ((skill-provider-observation-p output)
         (unless (%candidate-array-p (skill-provider-observation-candidates output))
           (error 'skill-provider-output-error
                  :message (format nil "skill provider \"~a\" list() must return an array or { candidates, complete } observation"
                                   provider-name)))
         output)
        (t (error 'skill-provider-output-error
                  :message (format nil "skill provider \"~a\" list() must return an array or { candidates, complete } observation"
                                   provider-name)))))

;;; ---------------------------------------------------------------------------
;;; The catalog cache
;;; ---------------------------------------------------------------------------

(defun %scope-id (registry key)
  "KEY's stable identity, minted on first sight.

Scope keys are opaque identity-compared values, so the cache key has to hold a
number for a key rather than the key itself."
  (or (gethash key (%scope-ids registry))
      (let ((id (%next-scope-id registry)))
        (incf (%next-scope-id registry))
        (setf (gethash key (%scope-ids registry)) id))))

(defun %collect-cache-key (registry cwd chain revision)
  "The cache key for one lookup context.

The chain is part of the key rather than assumed stable: a blank-session
recompose re-parents an existing scope without touching this registry, and only
a chain-bearing key makes the next read see the new preset."
  (json-stringify
   (append (unless (null cwd) (list "cwd" cwd))
           (list "scopes" (coerce (mapcar (lambda (key) (%scope-id registry key)) chain)
                                  'vector)
                 "revision" revision))))

(defun %cache-collect (registry key entries)
  "Retain ENTRIES under KEY, evicting the oldest catalog past the bound."
  (setf (gethash key (%collect-cache registry)) entries)
  (setf (%collect-cache-order registry)
        (append (%collect-cache-order registry) (list key)))
  (when (> (hash-table-count (%collect-cache registry))
           (%collect-cache-max-entries registry))
    (let ((oldest (pop (%collect-cache-order registry))))
      (remhash oldest (%collect-cache registry))))
  entries)

(defun %invalidate-cache (registry)
  "Drop every cached catalog, bump the revision, and tell the observers."
  (incf (%revision registry))
  (clrhash (%collect-cache registry))
  (setf (%collect-cache-order registry) '())
  (%notify-change registry))

(defun %invalidate-entry (registry entry)
  "Invalidate after a stale definition load, only while ENTRY's registration is live."
  (let ((provider (indexed-candidate-provider entry)))
    (let ((registered (named-entries-get
                       (skill-layer-providers (indexed-candidate-layer entry))
                       (skill-provider-name provider))))
      (when (and registered
                 (eq (registered-provider-provider registered) provider))
        (%invalidate-cache registry)))))

(defun %notify-change (registry)
  "Tell every `skills/change' observer, containing each failure.

Dispatched with CONTEXT-PARALLEL rather than CONTEXT-EMIT because the port's
emit does not contain a throwing listener, and an observer must not veto the
mutation that notified it."
  (let ((ctx (skill-registry-context registry)))
    (handler-case (cordis:context-parallel ctx 'skills/change)
      (cordis:aggregate-error (condition)
        (dolist (failure (cordis:aggregate-error-errors condition))
          (cordis:logger-warn
           (cordis:context-logger ctx)
           (format nil "skills/change listener threw: ~a" (%error-message failure))))))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, provider -> native consumer
;;; ---------------------------------------------------------------------------
;;; The tree's row still mounts the legacy registry, and a native consumer may
;;; be handed that instance.  Each native registry operation therefore forwards
;;; a legacy registry to the legacy implementation, so both spellings answer from
;;; the same state.  No call shape moves.
;;;
;;; The data vocabulary is shared already (PACKAGE.LISP imports it), so the
;;; legacy implementation's candidates, observations, snapshots, and conditions
;;; are the objects this package reads and signals.

(defmethod skill-registry-register-provider
    ((registry eikonal.harness.skill.skill:skill-registry) ctx create)
  (eikonal.harness.skill.skill:skill-registry-register-provider registry ctx create))

(defmethod skill-registry-register
    ((registry eikonal.harness.skill.skill:skill-registry) ctx skill)
  (eikonal.harness.skill.skill:skill-registry-register registry ctx skill))

(defmethod skill-registry-list
    ((registry eikonal.harness.skill.skill:skill-registry) &optional options)
  (eikonal.harness.skill.skill:skill-registry-list registry options))

(defmethod skill-registry-snapshot
    ((registry eikonal.harness.skill.skill:skill-registry) &optional options)
  (eikonal.harness.skill.skill:skill-registry-snapshot registry options))

(defmethod skill-registry-get
    ((registry eikonal.harness.skill.skill:skill-registry) name &optional options)
  (eikonal.harness.skill.skill:skill-registry-get registry name options))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, provider -> native consumer (the provider protocol)
;;; ---------------------------------------------------------------------------
;;; A provider is a class plus two generic functions, so this direction is a
;;; method on each native generic specialized on the legacy class.  A legacy
;;; provider registered into a native registry dispatches through it.

(defmethod skill-provider-name
    ((provider eikonal.harness.skill.skill:skill-provider))
  (eikonal.harness.skill.skill:skill-provider-name provider))

(defmethod skill-provider-list
    ((provider eikonal.harness.skill.skill:skill-provider) options)
  (eikonal.harness.skill.skill:skill-provider-list provider options))

(defmethod skill-provider-get
    ((provider eikonal.harness.skill.skill:skill-provider) candidate options)
  (eikonal.harness.skill.skill:skill-provider-get provider candidate options))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge, native provider -> legacy consumer
;;; ---------------------------------------------------------------------------
;;; The other direction: a native provider registered into the legacy registry
;;; the tree still mounts dispatches through the legacy generic, which forwards
;;; to the native method above.  The provider control, observation, and all the
;;; record types are shared structures, so either side reads the other's values.

(defmethod eikonal.harness.skill.skill:skill-provider-name
    ((provider skill-provider))
  (skill-provider-name provider))

(defmethod eikonal.harness.skill.skill:skill-provider-list
    ((provider skill-provider) options)
  (skill-provider-list provider options))

(defmethod eikonal.harness.skill.skill:skill-provider-get
    ((provider skill-provider) candidate options)
  (skill-provider-get provider candidate options))
