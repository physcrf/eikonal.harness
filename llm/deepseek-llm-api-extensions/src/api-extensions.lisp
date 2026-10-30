;;;; api-extensions.lisp --- the DeepSeek top-level request-field registry
;;;;
;;;; Port of @deepseek-ai/dsh-deepseek-llm-api-extensions (src/index.ts).
;;;;
;;;; One provider owns one top-level request field.  Preparation asks every
;;;; registered provider for a value, detaches each answer, and hands back the
;;;; fields plus one joint acceptance transaction: a provider's commit runs only
;;;; after that provider confirmed acceptance, every commit settles before any
;;;; failure is reported, and repeated calls join the same settlement.
;;;;
;;;; Shapes, which TYPES.TS upstream declares:
;;;;
;;;;   request   (:body PLIST [:session-id "…"] [:purpose "compaction"]
;;;;              :signal ABORT-SIGNAL)
;;;;   answer    (:value JSON [:accept FUNCTION])
;;;;   result    (:fields PLIST :accept FUNCTION)
;;;;
;;;; The body and the prepared fields are wire objects: their keys are the
;;;; provider's own field names, so they are strings and GETF cannot read them.
;;;; API-EXTENSION-FIELD is the reader for both.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   A provider is a function
;;;;     `DeepSeekLlmApiExtensionProvider` is an object with one `prepare` method,
;;;;     and the original binds that method to its own result so that a commit can
;;;;     be a method receiver.  A function of one request says the same thing, and
;;;;     a provider that wants its result as a receiver closes over it.
;;;;
;;;;   There is no asynchrony
;;;;     `Promise.all` over the providers, `Promise.allSettled` over the commits,
;;;;     and the `abortable` race all go.  Preparation is one synchronous pass,
;;;;     and what that costs is mid-flight cancellation: a provider here cannot be
;;;;     abandoned while it runs, so the signal is checked before the pass instead
;;;;     of being raced against it.
;;;;
;;;;   A field value is detached by the JSON snapshot
;;;;     `freezeJson(structuredClone(value))` clones and then freezes.  Common
;;;;     Lisp cannot freeze, and the clone is what makes the provider's own object
;;;;     unreachable; EIKONAL.HARNESS.UTIL.VALUES:SNAPSHOT-JSON-VALUE is that clone.  It also
;;;;     refuses a value with no lossless JSON spelling, which the original's
;;;;     compile-time type cannot.
;;;;
;;;;   Several acceptance failures are this package's own condition
;;;;     The original throws the platform's `AggregateError` with a custom
;;;;     message.  CORDIS:AGGREGATE-ERROR exists but reports itself as failed
;;;;     listeners, which these are not, so this package defines
;;;;     API-EXTENSION-ACCEPTANCE-ERROR with the same one-or-many shape.
;;;;
;;;;   The field table keeps its own order
;;;;     The original iterates a `Map`, so the prepared fields and the failures of
;;;;     a joint acceptance both come back in registration order.  A hash table
;;;;     has no order, so a list of field names is kept beside it.
;;;;
;;;;   Every entry point takes the reading context
;;;;     The original reads `this.ctx`, which Cordis' traceable proxy rebinds to
;;;;     the caller, so a registration's effect belongs to the caller's fiber.
;;;;     There is no proxy here, so the reading context is an explicit first
;;;;     argument and the service is resolved from it.

(in-package #:eikonal.harness.llm.deepseek-llm-api-extensions)

;;; ---------------------------------------------------------------------------
;;; Several acceptance failures at once
;;; ---------------------------------------------------------------------------

(define-condition api-extension-acceptance-error (error)
  ((errors :initarg :errors :reader api-extension-acceptance-errors))
  (:documentation
   "Several field-acceptance commits failed at once.

One failure is re-signalled as it stands, so this condition always carries at
least two.  See the file header for why it is not CORDIS:AGGREGATE-ERROR.")
  (:report (lambda (condition stream)
             (format stream "DeepSeek LLM API extension acceptance failed:~{~%  - ~a~}"
                     (mapcar #'princ-to-string
                             (api-extension-acceptance-errors condition))))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice deepseek-llm-api-extensions (cordis:service)
    ((providers :initform (make-hash-table :test 'equal)
                :accessor api-extensions-providers)
     (provider-order :initform '() :accessor api-extensions-provider-order))
  :documentation
  "Registry of independently owned top-level fields for official DeepSeek requests.

Registered under the name `deepseek-llm-api-extensions`, the hyphenated form of
the original's `deepseekLlmApiExtensions` context property.  Each field is owned
by exactly one provider, a registration belongs to the fiber that asked for it,
and one request's fields are prepared and accepted together.

The order slot keeps registration order, which the original gets from a
JavaScript Map and a hash table does not; both the prepared fields and the
failures of a joint acceptance follow it.")

(defun %service (ctx)
  "The API extension registry CTX resolves, the way `ctx.get` resolves it.

`ctx.get` reads the reflection store, which every context in one isolation scope
shares, so a registry a sibling plugin mounted is visible to a registering
provider.  The property read — CONTEXT-GET — walks the reading fiber's chain
instead and sees only what is provided at or above it, which is not what the
original's callers ask."
  (cordis:reflect-get (cordis:context-reflect ctx) ctx 'deepseek-llm-api-extensions))

;;; ---------------------------------------------------------------------------
;;; Reading the shapes
;;; ---------------------------------------------------------------------------

(defun api-extension-request-body (request)
  "The base request body REQUEST carries, before extension fields are merged."
  (getf request :body))

(defun api-extension-request-session-id (request)
  "The session identity REQUEST carries, or NIL when it carries none."
  (getf request :session-id))

(defun api-extension-request-purpose (request)
  "The auxiliary request classification REQUEST carries, or NIL.

Upstream declares `purpose?: string', an open vocabulary; the shipped producers
send the wire spellings `\"compaction\"' and `\"session-title\"'.  A keyword is
also accepted for callers that name a purpose that way.  Consumers should compare
by name rather than by representation."
  (getf request :purpose))

(defun api-extension-request-signal (request)
  "The cancellation REQUEST carries."
  (getf request :signal))

(defun api-extension-value (answer)
  "The field value one provider's ANSWER carries."
  (getf answer :value))

(defun api-extension-accept (answer)
  "The commit ANSWER carries, or NIL when it has nothing to commit."
  (getf answer :accept))

(defun api-extensions-fields (prepared)
  "The detached top-level fields PREPARED carries, to merge into the base request."
  (getf prepared :fields))

(defun api-extensions-accept (prepared)
  "The joint acceptance transaction PREPARED carries.

Calling it commits every provider whose answer had one, once; a later call joins
the same settlement rather than committing again."
  (getf prepared :accept))

(defun api-extension-field (object name)
  "The value NAME holds in one wire-keyed OBJECT, or NIL when it states none.

Both the request body and the prepared fields are JSON objects keyed by the
provider's own wire field names, so their keys are strings and GETF cannot read
them.  This is the reader for both."
  (loop for (key value) on object by #'cddr
        when (equal key name) return value))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun %trimmed-p (field)
  "Whether FIELD is a non-empty string with no surrounding whitespace.

The original asks `fieldName.length === 0 || fieldName.trim() !== fieldName`, and
`trim` strips the JavaScript whitespace set, which is wider than this one: a name
padded with a non-breaking space is refused there and admitted here.  A field name
is a declaration-merged interface key, so the difference is unobservable."
  (and (stringp field)
       (plusp (length field))
       (string= field (string-trim '(#\Space #\Tab #\Newline #\Return #\Page) field))))

(defun api-extension-register (ctx field provider)
  "Register PROVIDER as the sole provider of the top-level request FIELD.

FIELD is the wire key PROVIDER owns, so it must be a non-blank trimmed string.  A
field another registration already owns is refused, and this registration belongs
to CTX's fiber, so unloading that fiber releases the field.  PROVIDER is a
function of one request returning an answer plist or NIL.  Returns the disposer
that releases the field."
  (let ((service (%service ctx)))
    (unless (%trimmed-p field)
      (error 'invalid-field-name-error))
    (cordis:context-effect
     ctx
     (lambda ()
       (when (gethash field (api-extensions-providers service))
         (error 'field-already-registered-error :field field))
       (setf (gethash field (api-extensions-providers service)) provider)
       (setf (api-extensions-provider-order service)
             (append (api-extensions-provider-order service) (list field)))
       (lambda ()
         (remhash field (api-extensions-providers service))
         (setf (api-extensions-provider-order service)
               (delete field (api-extensions-provider-order service)
                       :test #'equal :count 1))
         nil))
     (format nil "deepseekLlmApiExtensions.register(~s)" field))))

;;; ---------------------------------------------------------------------------
;;; Preparation
;;; ---------------------------------------------------------------------------

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted.

The original's `signal.throwIfAborted()` throws the abort reason.  A reason that
is a condition is re-signalled as it stands, so its identity survives; any other
reason becomes an error carrying its text."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (let ((reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error "~a" (or reason "the request was cancelled"))))))

(defun %detached-field-value (field value)
  "VALUE detached from whoever produced it, or signal that it is not JSON.

The original clones and then freezes; the clone is what makes the provider's own
object unreachable, and the snapshot is that clone here.  A value with no lossless
JSON spelling is refused rather than half-copied."
  (multiple-value-bind (copy lossless) (eikonal.harness.util.values:snapshot-json-value value)
    (unless lossless
      (error 'field-not-lossless-json-error :field field :value value))
    copy))

(defun %accept-all (callbacks)
  "Run every CALLBACK, then report the failures.

Every callback runs even when an earlier one failed, so one provider's commit
cannot starve another's.  One failure is re-signalled verbatim and several become
an API-EXTENSION-ACCEPTANCE-ERROR."
  (let ((failures '()))
    (dolist (callback callbacks)
      (handler-case (funcall callback)
        (error (condition) (push condition failures))))
    (setf failures (nreverse failures))
    (cond ((null failures) nil)
          ((null (cdr failures)) (error (first failures)))
          (t (error 'api-extension-acceptance-error :errors failures)))))

(defun api-extensions-prepare (ctx request)
  "Prepare every registered field from one immutable base REQUEST.

Returns a plist carrying :FIELDS, the detached top-level fields to merge into the
base request, and :ACCEPT, the joint acceptance transaction.  A provider that
contributes nothing for this request is left out of both, and one that fails
refuses the whole preparation before any field is handed back.

A request whose signal has already aborted is refused before any provider runs;
see the file header for why the check cannot also abandon a provider mid-flight."
  (let ((service (%service ctx)))
    (%throw-if-aborted (api-extension-request-signal request))
    (let ((answers '()))
      (dolist (field (api-extensions-provider-order service))
        (push (list field (funcall (gethash field (api-extensions-providers service))
                                   request))
              answers))
      (let ((fields '())
            (callbacks '()))
        ;; PREPENDED and reversed at the end, so the spine is consed once per
        ;; contributed field rather than copied once per contributed field.
        (dolist (answer (nreverse answers))
          (let ((result (second answer)))
            (when result
              (setf fields (revappend (list (first answer)
                                            (%detached-field-value
                                             (first answer)
                                             (api-extension-value result)))
                                      fields))
              (let ((accept (api-extension-accept result)))
                (when accept (push accept callbacks))))))
        (setf fields (nreverse fields))
        (let ((callbacks (nreverse callbacks))
              (settled nil)
              (failure nil))
          (list :fields fields
                :accept (lambda ()
                          (unless settled
                            (setf settled t)
                            (handler-case (%accept-all callbacks)
                              (error (condition) (setf failure condition))))
                          (when failure (error failure)))))))))
