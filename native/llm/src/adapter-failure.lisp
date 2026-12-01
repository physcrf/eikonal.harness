;;;; adapter-failure.lisp --- normalizing a value thrown by an adapter
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/adapter-failure.ts).
;;;;
;;;; The last adapter boundary turns whatever a provider SDK threw into
;;;; serializable provider-neutral facts suitable for a terminal finish chunk.
;;;; Nothing here may propagate the thrown value itself: an SDK error carries
;;;; class identity, prototypes, and possibly credentials, none of which belong
;;;; in a durable log.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   There are no accessors to defend against
;;;;     Most of the original's length is reflection defence: it reads `code`
;;;;     and `failure` through `Object.getOwnPropertyDescriptor` so an SDK
;;;;     accessor cannot run, and it guards every read because a Proxy can throw
;;;;     from `getOwnPropertyDescriptor`.  A Common Lisp slot has no accessor to
;;;;     trap and a structure has no proxy, so the whole group goes.
;;;;
;;;;   A cross-package copy cannot arise
;;;;     The original trusts a carried failure only when its code equals the
;;;;     error's own `code`, because a second copy of the class in another bundle
;;;;     keeps the data but loses `instanceof`.  One image holds one class, so
;;;;     the check can only ever agree; it is kept because it is the stated
;;;;     contract, not because it can fail here.
;;;;
;;;;   The carried failure is a generic function
;;;;     `error.failure` is an own data property that `LlmError` sets.  That
;;;;     class is defined in the original's `index.ts` and lands with the service
;;;;     in this port, so the seam is a generic function here and LLM-ERROR
;;;;     supplies the method.  A condition that carries no facts answers NIL.
;;;;
;;;;   The message fallback is one function, not three
;;;;     `thrownMessage` guards `String(value)`, `errorMessage` guards
;;;;     `error.message`, and both fall back to the same text.  One guarded read
;;;;     serves both here.

(in-package #:eikonal.harness.native.llm)

(alexandria:define-constant +adapter-failure-fallback+ "LLM adapter failed"
  :test #'equalp
  :documentation "What an adapter failure renders as when the thrown value names nothing.")

(defgeneric %carried-failure (condition)
  (:documentation
   "The serializable failure CONDITION carries, or NIL.

The original reads an own `failure` data property.  Here the seam is a generic
function so that the class owning such a property — LLM-ERROR, which lands with
the service — can answer, and every other condition answers NIL by default.")
  (:method ((condition condition)) (declare (ignore condition)) nil))

(defgeneric %harness-code (condition)
  (:documentation
   "The stable code CONDITION owns as a harness failure, or NIL.

Third-party codes are not this taxonomy, so a condition that is not a
HARNESS.ERROR answers NIL and the caller falls back to UNKNOWN.  The original
says the same thing by testing `instanceof HarnessError`.")
  (:method ((condition condition)) (declare (ignore condition)) nil)
  (:method ((condition harness.error)) (harness.error.code condition)))

(defun %thrown-message (value)
  "Render a non-condition throw without letting hostile printing escape.

The original guards `String(value)` and substitutes a fixed text for an empty
result; a value that prints as nothing has nothing to say about the failure."
  (handler-case
      (let ((text (princ-to-string value)))
        (if (plusp (length text)) text +adapter-failure-fallback+))
    (error () +adapter-failure-fallback+)))

(defun %condition-message (condition)
  "The message CONDITION reports, or the fixed fallback when it reports nothing.

The original guards `error.message` the same way, because a message accessor that
throws would otherwise replace the primary failure with its own."
  (handler-case
      (let ((text (%render-node condition)))
        (if (plusp (length text)) text +adapter-failure-fallback+))
    (error () +adapter-failure-fallback+)))

(defun %validate-failure (value)
  "Return VALUE as a detached failure plist, or NIL when it is malformed.

Every member is checked against the shape the accessors in TYPES.LISP document,
and a failure that fails any check is refused whole rather than in part: a
half-trusted snapshot beside a live condition is worse than the condition alone.
An absent member stays absent, so the result never states a fact the input did
not."
  (when (and (consp value) (stringp (getf value :message)))
    (let ((message (getf value :message))
          (code (getf value :code))
          (status (getf value :status))
          (retry-after (getf value :provider-retry-after-ms))
          (request-id (getf value :request-id))
          (offload (getf value :offload-images)))
      (when (and (plusp (length message))
                 (stringp code)
                 (plusp (length code))
                 (or (null status) (and (integerp status) (<= 100 status 599)))
                 (or (null retry-after)
                     (and (%finite-real-p retry-after) (plusp retry-after)))
                 (or (null request-id) (and (stringp request-id) (plusp (length request-id))))
                 (or (null offload) (and (%safe-integer-p offload) (plusp offload))))
        (let ((result (list :message message :code code)))
          (when status (setf result (append result (list :status status))))
          (when retry-after
            (setf result (append result (list :provider-retry-after-ms retry-after))))
          (when request-id (setf result (append result (list :request-id request-id))))
          (when offload (setf result (append result (list :offload-images offload))))
          result)))))

(defun normalize-llm-failure (value)
  "Return immutable provider-neutral facts for VALUE, whatever was thrown.

VALUE is the arbitrary value caught during adapter dispatch or iteration.  A
condition is described as it stands; anything else is first wrapped in a
HARNESS.ERROR with the UNKNOWN code, so the caller always receives the same
shape.  A condition that carries its own validated facts and whose code agrees
with its own answers those facts, which is how an LLM-ERROR keeps the provider's
status and retry hint; otherwise the message and the harness code are read
directly."
  (let* ((condition (if (typep value 'condition)
                        value
                        (make-condition 'harness.error
                                        :message (%thrown-message value)
                                        :code "UNKNOWN"
                                        :cause value)))
         (carried (%validate-failure (%carried-failure condition)))
         (own-code (%harness-code condition)))
    (if (and carried (equal (getf carried :code) own-code))
        carried
        (list :message (%condition-message condition)
              :code (or own-code "UNKNOWN")))))
