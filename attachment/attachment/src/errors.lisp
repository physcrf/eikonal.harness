;;;; errors.lisp --- the stable failures of the attachment seam
;;;;
;;;; Port of `packages/attachment/attachment/src/error.ts'.  One failure class
;;;; carries a stable machine-routing code, and two closed code sets tell a
;;;; caller-correctable image-admission failure from a storage fault.
;;;;
;;;; The original deliberately re-implements the `HarnessError' shape instead of
;;;; extending it: the base lives in `@deepseek-ai/dsh-llm', which itself depends
;;;; on this package (`ImageBlock' references `ImageAttachmentRef'), so sharing
;;;; the base would create a dependency cycle.  The same reading holds here, for
;;;; the same reason: this system does not depend on EIKONAL.HARNESS.LLM.LLM, so the class
;;;; stands on the bare `error'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   One class, not one class per code
;;;;     `AttachmentError' is already one class discriminated by its `code', so
;;;;     the port keeps one condition with a CODE slot, which is its own base.
;;;;     Code membership — not the class — is what separates a caller-correctable
;;;;     image admission failure from a storage fault, exactly as upstream.
;;;;   A code is a keyword and a message a slot
;;;;     Every code is a member of a closed vocabulary, so it is a keyword here,
;;;;     which is what the port's sibling families (SHELL-ERROR-CODE,
;;;;     JOB-REGISTRY-ERROR-CODE) do.  MESSAGE stays a slot rather than a derived
;;;;     report, because a provider authors its own wording and the fixed texts
;;;;     of the members this file shares are the caller's; the report prints it.
;;;;   Cross-installation recognition is not ported
;;;;     `isAttachmentError' accepts any `Error' whose `code' is in the set, so a
;;;;     failure from a duplicate package installation is recognized.  A Common
;;;;     Lisp condition's class is its identity, so the test is TYPEP — the same
;;;;     narrowing EIKONAL.HARNESS.LLM.LLM's IS-HARNESS-ERROR performs, and for the same
;;;;     reason: there is one installation of a system in an image, and a foreign
;;;;     condition that happens to carry a code slot is not one.

(in-package #:eikonal.harness.attachment.attachment)

;;; ---------------------------------------------------------------------------
;;; The failure class
;;; ---------------------------------------------------------------------------

(define-condition attachment-error (error)
  ((code :initarg :code :reader attachment-error-code)
   (message :initarg :message :reader attachment-error-message))
  (:documentation
   "A stable failure suitable for host RPC error mapping.

CODE is the machine-routing tag from +ATTACHMENT-ERROR-CODES+ and MESSAGE is
human-readable, without raw bytes or host paths.  A consumer routes on CODE,
never on the class name or the wording.")
  (:report (lambda (condition stream)
             (write-string (attachment-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; The closed code sets
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +image-admission-error-codes+ '(:too-many-images
    :images-too-large
    :unsupported-image-type
    :invalid-image-base64
    :invalid-image
    :image-type-mismatch
    :image-too-large
    :image-too-many-pixels
    :image-dimension-too-large)
  :test #'equalp
  :documentation "Caller-correctable image-admission codes, raised while validating image input.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +attachment-error-codes+ '(:too-many-images
    :images-too-large
    :unsupported-image-type
    :invalid-image-base64
    :invalid-image
    :image-type-mismatch
    :image-too-large
    :image-too-many-pixels
    :image-dimension-too-large
    :invalid-file-base64
    :invalid-attachment-ref
    :attachment-corrupt
    :attachment-write-failed
    :attachment-not-found
    :attachment-read-failed
    :attachment-projection-unsupported
    :attachment-files-unsupported)
  :test #'equalp
  :documentation "Every stable attachment failure code used for protocol error routing.

The image-admission codes come first, then the storage and read faults; the
order is the original's and carries no meaning.")

;;; ---------------------------------------------------------------------------
;;; Classifying a caught failure
;;; ---------------------------------------------------------------------------

(defun is-attachment-error (value)
  "Whether VALUE is an ATTACHMENT-ERROR.

The original recognizes a structurally compatible failure from another package
installation by its code; see the file header for why the class is the identity
here."
  (typep value 'attachment-error))

(defun is-image-admission-error (value)
  "Whether VALUE is a caller-correctable image-admission failure.

Distinguishes a batch or image the caller can correct from a storage fault, by
code rather than by class, as upstream does."
  (and (typep value 'attachment-error)
       (not (null (member (attachment-error-code value)
                          +image-admission-error-codes+)))))

;;; ---------------------------------------------------------------------------
;;; The abstract members nothing overrides
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation :reader unimplemented-operation-error-operation))
  (:documentation
   "An abstract member was called on a provider that implements nothing for it.

The members upstream are TypeScript `abstract', so a provider that omits one is a
build failure; nothing is abstract here, so each is a generic function whose base
method signals this.  OBJECT-CLASS is the class the call reached and OPERATION
the member's name.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; Constructing one
;;; ---------------------------------------------------------------------------

(defun %attachment-error (message code)
  "Signal an ATTACHMENT-ERROR carrying MESSAGE and CODE."
  (error 'attachment-error :message message :code code))
