;;;; failure.lisp --- the localizable rejection profile management shares
;;;;
;;;; Port of `packages/boot/plugin-manager/src/failure.ts`.
;;;;
;;;; The original carries a code and lets the caller's locale dictionary render
;;;; it, so the same rejection reads correctly in every surface that shows it.
;;;; A Common Lisp condition reports through the same slot, which means a caller
;;;; that wants a localized line catches the condition and ignores its report.

(in-package #:eikonal.harness.boot.plugin-manager)

(deftype management-code ()
  "The management rejections a caller can render."
  '(member :management-required :unaddressable :unknown-plugin :invalid-spec
           :ambiguous-install :not-bundle :not-removable :stop-profile
           :bundle-in-use :stale-approval :operation-error))

(define-condition management-failure (error)
  ((code :initarg :code :reader management-failure-code
         :type management-code))
  (:documentation
   "An expected management rejection, named by a code the caller renders.

The original's `ManagementFailure` answers its code as its `message`, so a
condition that had no code to print would be a different thing; the report below
is what stands in for that.")
  (:report (lambda (condition stream)
             (princ (management-failure-code condition) stream))))
