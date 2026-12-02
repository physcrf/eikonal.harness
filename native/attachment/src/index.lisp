;;;; index.lisp --- the durable attachment storage seam
;;;;
;;;; Port of `packages/attachment/attachment/src/index.ts'.  ATTACHMENT-STORE is
;;;; the seam's one service, provided to the surrounding tree as the `attachments'
;;;; service: subclass it, implement the abstract members, and mount the subclass
;;;; as one native service.  One implementation per tree key is the adapter's
;;;; `:provide' step, which is what makes a second implementation fail on the key.
;;;; A provider validates bytes before publishing a reference; the default members
;;;; below refuse the operations a provider that implements nothing for them
;;;; cannot serve.
;;;;
;;;; This file is the whole of what the filesystem tools and the provider
;;;; adapters read through.  The two members that delegate to the wire-form
;;;; admission — ADMIT-PROMPT-CONTENT and ADMIT-ENCODED-FILE — have their
;;;; generic functions here and their methods in ADMISSION.LISP, so the file
;;;; whose functions they call owns the methods that call them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service name is +ATTACHMENTS-SERVICE-NAME+, a string
;;;;     `super(ctx, 'attachments')' names the service with a string, and the
;;;;     sibling LLM seam resolves the attachment store under that same key, so
;;;;     the constant stays the string "attachments".  Authored here: the tree's
;;;;     `:provide' alist maps the native service's keyword name onto it.
;;;;   The service is a plain native service, not a `cordis:service'
;;;;     `cordis:defservice attachment-store (cordis:service)' becomes a
;;;;     DEFINE-SERVICE class.  The adapter provides the instance under
;;;;     +ATTACHMENTS-SERVICE-NAME+, and a framework service would be activated a
;;;;     second time by that provide (see docs/migration-playbook.md §2.8).
;;;;     ACTIVATE resets the disposer list and DEACTIVATE runs it in reverse; the
;;;;     abstract seam owns no registration of its own, so the list is normally
;;;;     empty.  No body resolves a service through `cordis:context-get'.
;;;;   An abstract member is a generic function whose base method signals
;;;;     `imageLimits', `validateImage', `saveImage', and `readImage' are
;;;;     TypeScript `abstract'; nothing is abstract here, so each is a generic
;;;;     function whose method on the base class refuses through
;;;;     UNIMPLEMENTED-OPERATION-ERROR.
;;;;   A promise is its value, and a rejection is a signal
;;;;     Every member that answered a promise answers its value, so SAVE-IMAGES
;;;;     and ADMIT-PROMPT-CONTENT return their vectors directly.  The default
;;;;     SAVE-FILE, SAVE-FILE-STREAM, READ-FILE-STREAM, and READ-IMAGE-REQUEST
;;;;     reject a promise upstream; here they signal their ATTACHMENT-ERROR, and
;;;;     a caller catches it.  Cancellation happens in the call, so the default
;;;;     members check the signal first and refuse synchronously, exactly as the
;;;;     original's `signal.throwIfAborted()' does before its `Promise.reject'.
;;;;   `AbortSignal' is EIKONAL.HARNESS.UTIL.TIMEOUT's signal
;;;;     The two default members that read one call ABORT-SIGNAL-ABORTED-P and
;;;;     re-signal ABORT-SIGNAL-REASON, which is the whole of `throwIfAborted'.
;;;;   The `declare module' augmentation is not ported
;;;;     `interface Context { attachments: AttachmentStore }' is a compile-time
;;;;     declaration with no runtime counterpart; a consumer resolves the service
;;;;     by +ATTACHMENTS-SERVICE-NAME+.

(in-package #:eikonal.harness.native.attachment)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +attachments-service-name+ "attachments"
  :test #'equalp
  :documentation "The name the attachment store is provided under, as a tree key.

A string, not a symbol, because the sibling LLM seam and the tools that read it
spell the key as the string \"attachments\" — the source's `ctx.attachments'.  A
DEFPARAMETER rather than a DEFCONSTANT would be forced by the value being a
string: SBCL compares a redefined constant by EQL and two equal strings never are,
which signals DEFCONSTANT-UNEQL on every reload.  ALEXANDRIA:DEFINE-CONSTANT's
EQUALP test avoids that, which is why the sibling service-name constants use it.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service attachment-store
    (:documentation
     "Abstract immutable-binary attachment service, provided as `attachments'.

Subclass it, implement the abstract members, and mount the subclass as one native
service.  A provider validates bytes before publishing a reference.  One
implementation per tree key: the adapter's provide fails on a duplicate, which is
the same one-provider-per-context rule the source got from Cordis' duplicate-
service guard.

A native provider's own service name is what the native context knows it by, so
the adapter's `:provide' entry maps that name onto +ATTACHMENTS-SERVICE-NAME+;
two native providers may coexist in one native context, and only the tree key is
shared.

Implementations must honor these semantics:

  - VALIDATE-IMAGE validates one image without persisting it.  A batch caller
    validates every member before saving any member.
  - SAVE-IMAGES commits one ordered batch; a validation failure starts no write,
    and a storage failure returns no partial references, though an already
    published content-addressed object may stay unreachable.
  - ADMIT-PROMPT-CONTENT replaces each uploaded image with its durable reference;
    text and durable file references pass through unchanged, and a prompt without
    image parts performs no storage operation.
  - The verbatim-file members are refused by the base unless a backend implements
    them; files carry no admission limits and are stored byte-for-byte when they
    are.

DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse.  The abstract
seam owns no registration of its own, so the list starts empty; a concrete
provider that registers something pushes each disposer here.")
  ((disposers :initform '() :accessor attachment-store-disposers)))

(defmethod activate ((store attachment-store))
  "Start STORE and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete provider that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which is
what makes a partial ACTIVATE safe to roll back."
  (setf (attachment-store-disposers store) '())
  store)

(defmethod deactivate ((store attachment-store))
  "Run every disposer STORE owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete provider's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (attachment-store-disposers store)))
    (funcall dispose))
  (setf (attachment-store-disposers store) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; The stand-in for an abstract member
;;; ---------------------------------------------------------------------------

(defun %unimplemented (store operation)
  "Report that STORE implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of store))
         :operation operation))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted, and answer NIL otherwise.

The original's `signal.throwIfAborted()' throws the abort reason; a reason that is
a condition is re-signalled as it stands, so its identity survives, and any other
reason becomes an error carrying its text."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (let ((reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error 'simple-error
                 :format-control "~a"
                 :format-arguments (list (or reason "the request was cancelled")))))))

;;; ---------------------------------------------------------------------------
;;; Deployment limits and validation
;;; ---------------------------------------------------------------------------

(defgeneric attachment-store-image-limits (store)
  (:documentation
   "STORE's deployment-resolved image policy, used by authoritative and fast-path
validation.

An `ImageAttachmentLimits' plist; see TYPES.LISP."))

(defmethod attachment-store-image-limits ((store attachment-store))
  (%unimplemented store 'image-limits))

(defgeneric attachment-store-validate-image (store input)
  (:documentation
   "Validate one image without persisting it.

INPUT is a `SaveImageAttachment' plist: encoded bytes, declared media type, and
an optional display name.  Batch callers validate every member before saving any
member.  Answers nothing; completes only after the encoded raster is fully
decoded.")
  (:method ((store attachment-store) input)
    (declare (ignore input))
    (%unimplemented store 'validate-image)))

(defgeneric attachment-store-validate-image-batch (store inputs)
  (:documentation
   "Validate one ordered image batch before committing any member.

INPUTS is a vector of `SaveImageAttachment' plists in their owning message order.
Count, aggregate-byte, and deployment media-type limits are enforced here before
any member reaches VALIDATE-IMAGE, so a refused batch starts no validation and no
write.  Answers nothing.

The original's member is `protected'; here it is an exported generic function, so
a provider can reuse or extend the batch gate.")
  (:method ((store attachment-store) inputs)
    (let* ((limits (attachment-store-image-limits store))
           (max-images (image-attachment-limits-max-images-per-message limits))
           (max-bytes (image-attachment-limits-max-message-image-bytes limits))
           (media-types (image-attachment-limits-media-types limits)))
      (when (> (length inputs) max-images)
        (%attachment-error "Image batch exceeds the configured image-count limit."
                           :too-many-images))
      (let ((total-bytes (loop for input across inputs
                               sum (length (save-image-attachment-data input)))))
        (when (> total-bytes max-bytes)
          (%attachment-error
           "Image batch exceeds the configured aggregate image-byte limit."
           :images-too-large)))
      (loop for input across inputs
            for media-type = (save-image-attachment-media-type input)
            unless (find media-type media-types :test #'string=)
              do (%attachment-error
                  (format nil "Image type ~a is not accepted by this deployment."
                          media-type)
                  :unsupported-image-type)))))

(defgeneric attachment-store-save-images (store inputs)
  (:documentation
   "Validate and durably commit one ordered image batch.

INPUTS is a vector of `SaveImageAttachment' plists in owning-message order.  Every
member is validated before any member is saved.  Answers a vector of durable
normalized attachment references in the same order, after every member succeeds.")
  (:method ((store attachment-store) inputs)
    (attachment-store-validate-image-batch store inputs)
    (loop for input across inputs
          do (attachment-store-validate-image store input))
    (coerce (loop for input across inputs
                  collect (attachment-store-save-image store input))
            'vector)))

(defgeneric attachment-store-save-image (store input)
  (:documentation
   "Validate and durably commit one image before its owning session event is appended.

INPUT is a `SaveImageAttachment' plist.  Answers the durable content-addressed
normalized image reference.  When normalization reduces the raster, the
reference's `originalDimensions' records the orientation-applied input
dimensions.")
  (:method ((store attachment-store) input)
    (declare (ignore input))
    (%unimplemented store 'save-image)))

(defgeneric attachment-store-read-image (store ref &optional signal)
  (:documentation
   "Read one image and verify its bytes still match the recorded reference.

REF is a durable reference from the session log and SIGNAL an optional
EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL.  Answers a `StoredImageAttachment' plist: the
verified bytes and the normalized attachment reference.  Signals the signal's
reason when aborted, or a storage failure when verification fails.")
  (:method ((store attachment-store) ref &optional signal)
    (declare (ignore ref signal))
    (%unimplemented store 'read-image)))

(defgeneric attachment-store-image-host-path (store ref)
  (:documentation
   "The provider-owned normalized object's absolute host path, or NIL.

REF is a durable normalized attachment reference.  NIL is the base answer for a
backend that is not host-file-backed; a backend that is signals an
ATTACHMENT-ERROR on an invalid reference.")
  (:method ((store attachment-store) ref)
    (declare (ignore store ref))
    nil))

;;; ---------------------------------------------------------------------------
;;; Prompt admission and failure classification
;;; ---------------------------------------------------------------------------

(defgeneric attachment-store-admit-prompt-content (store content)
  (:documentation
   "Admit one Host prompt, replacing each uploaded image with its durable reference.

CONTENT is a vector of `AttachmentAdmissionPart' plists in message order, after
file receipt resolution.  Text and durable file references pass through
unchanged, and a prompt without image parts performs no storage operation.
Answers a vector of admitted prompt parts in the same order.  Signals an
ATTACHMENT-ERROR when the image batch is refused.

The sole method is defined in ADMISSION.LISP, beside the wire-form admission it
delegates to, because the class is defined here and the file that holds the
functions it calls owns it."))

(defgeneric attachment-store-admit-encoded-file (store input)
  (:documentation
   "Decode and durably commit one canonical base64 file upload.

INPUT is an `EncodedFileAttachment' plist: canonical base64 bytes and an optional
display name.  Answers the durable content-addressed file reference.  Signals an
ATTACHMENT-ERROR when the encoding or the storage operation is refused.

The sole method is defined in ADMISSION.LISP."))

(defgeneric attachment-store-is-attachment-error (store error)
  (:documentation
   "Whether ERROR is a failure emitted by this attachment capability.

Identified by its class, which is the reading IS-ATTACHMENT-ERROR records.")
  (:method ((store attachment-store) error)
    (declare (ignore store))
    (is-attachment-error error)))

;;; ---------------------------------------------------------------------------
;;; The verbatim-file members
;;; ---------------------------------------------------------------------------

(defgeneric attachment-store-save-file (store input)
  (:documentation
   "Durably commit one file byte-for-byte before its owning session event is appended.

INPUT is a `SaveFileAttachment' plist.  Files carry no admission limits: any byte
content and length is accepted, and the stored object is the exact submitted
bytes.  Answers the durable content-addressed file reference.  A backend without
verbatim file storage keeps this default rejection.")
  (:method ((store attachment-store) input)
    (declare (ignore store input))
    (%attachment-error "The mounted attachment provider cannot store verbatim files."
                       :attachment-files-unsupported)))

(defgeneric attachment-store-save-file-stream (store input)
  (:documentation
   "Durably commit one file byte-for-byte from bounded chunks.

INPUT is a `SaveFileStreamAttachment' plist.  A provider must apply backpressure
and must not collect the complete file in memory.  Answers the durable
content-addressed file reference.  A backend without streamed verbatim storage
keeps this default rejection.")
  (:method ((store attachment-store) input)
    (declare (ignore store input))
    (%attachment-error "The mounted attachment provider cannot stream verbatim files."
                       :attachment-files-unsupported)))

(defgeneric attachment-store-read-file-stream (store ref &optional signal)
  (:documentation
   "Read and verify one verbatim stored file as bounded chunks.

REF is a durable file reference from the session log and SIGNAL an optional
EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL.  A provider must not collect the complete file in
memory.  Answers an iterable of exact file bytes in order; an integrity failure
signals.  A backend without verbatim file reads keeps this default rejection, and
an already-aborted SIGNAL is signalled before it.")
  (:method ((store attachment-store) ref &optional signal)
    (declare (ignore store ref))
    (%throw-if-aborted signal)
    (%attachment-error "The mounted attachment provider cannot read verbatim files."
                       :attachment-files-unsupported)))

(defgeneric attachment-store-file-host-path (store ref)
  (:documentation
   "The verbatim stored file object's absolute host path, or NIL.

REF is a durable file reference.  NIL is the base answer for a backend that is not
host-file-backed; a backend that is signals an ATTACHMENT-ERROR on an invalid
reference.")
  (:method ((store attachment-store) ref)
    (declare (ignore store ref))
    nil))

;;; ---------------------------------------------------------------------------
;;; Request-image derivation
;;; ---------------------------------------------------------------------------

(defgeneric attachment-store-read-image-request (store ref target &optional signal)
  (:documentation
   "Generate or read one deterministic model-request version of a stored image.

REF is a durable provider-independent normalized attachment reference and TARGET
a route-chosen `ImageRequestTarget' plist: dimensions and a byte target, where an
unmet byte target yields the smallest ladder output.  SIGNAL is an optional
EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL.  Answers a `RequestImageAttachment' plist: request
bytes and the cache/upload identity covering every transform input.  A backend
without request-image derivation keeps this default rejection, and an
already-aborted SIGNAL is signalled before it.")
  (:method ((store attachment-store) ref target &optional signal)
    (declare (ignore store ref target))
    (%throw-if-aborted signal)
    (%attachment-error
     "The mounted attachment provider cannot derive model-request images."
     :attachment-projection-unsupported)))
