;;;; errors.lisp --- the refusals the catalog authors itself
;;;;
;;;; Port of the two bare `throw new Error("installed Session format is …")'
;;;; sites of packages/session/session-format-catalog/src/current.ts.  Each throw
;;;; carries no type, so the only thing a caller can match is the wording; the
;;;; class is new information rather than a ported shape.  It lives on the one
;;;; base condition below, keeping the reading EIKONAL.HARNESS.CORE.SESSION and
;;;; EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD record for theirs: a base with a
;;;; stable `code' slot, its reader, and one subclass per refusal whose report is
;;;; computed from its slots.
;;;;
;;;; A version-skew refusal could have been rendered from the seam's
;;;; SESSION-FORMAT-ERROR, but upstream throws a plain Error here rather than the
;;;; seam's condition, and the two readings call for different words — a skew is
;;;; a caller's mistake about which build it is, not a damaged artifact — so this
;;;; package authors its own class instead of borrowing the seam's.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code for the untagged throw
;;;;     Each `throw new Error("installed Session format is …")' carries no
;;;;     type, so the class and its `code' are new information.  The report is
;;;;     computed from the class's own slots rather than restated at the throw
;;;;     site, so a report cannot disagree with the version it names.
;;;;   One class for the two sites
;;;;     `current.ts' states the same wording at the header site and at the
;;;;     artifact site, so one class carries both; the slot-based report renders
;;;;     whichever versions that site supplied.

(in-package #:eikonal.harness.session.session-format-catalog)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition session-format-catalog-error (error)
  ((code :initarg :code :reader session-format-catalog-error-code))
  (:documentation
   "Base for every refusal the catalog authors itself.

CODE is the stable discriminant a caller routes on.  Every subclass states its
own report, computed from its slots, so a report cannot disagree with its data.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (session-format-catalog-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Installed-format skew (current.ts)
;;; ---------------------------------------------------------------------------

(define-condition installed-session-format-version-error (session-format-catalog-error)
  ((expected :initarg :expected :reader installed-session-format-version-error-expected)
   (actual :initarg :actual :reader installed-session-format-version-error-actual))
  (:default-initargs :code :installed-version-skew)
  (:documentation
   "A header or artifact offered to the current-artifact validators is not the
installed format version.  EXPECTED is the version this build writes and ACTUAL
the version the value carried, so the skew is stated before the value enters the
installed Session validation at all.")
  (:report (lambda (condition stream)
             (format stream "installed Session format is v~a, got v~a"
                     (installed-session-format-version-error-expected condition)
                     (installed-session-format-version-error-actual condition)))))
