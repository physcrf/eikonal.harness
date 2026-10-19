;;;; suite.lisp --- the suite, its shared helpers, and its entry point
;;;;
;;;; Port of the three spec files of packages/session/session-format-catalog to
;;;; FiveAM.  Each case builds physical rows or logical artifacts as plists — the
;;;; same value the released JSON decoder hands the codec — and drives them
;;;; through the one catalog value.
;;;;
;;;; One fixture is not carried verbatim.  `catalog.spec.ts` asserts the exact
;;;; generated `system/message' identity `v2-to-v3-system-9673c4ed…' of the v2-to-v3
;;;; migration, which upstream digests with SHA-256.  This port digests that
;;;; identity with MD5 (see EIKONAL.HARNESS.SESSION.SESSION-FORMAT-V2-TO-V3's header and
;;;; log.md §4.5), so the case checks the identity's prefix and hex shape rather
;;;; than the upstream literal.  The behavior under test — that a system head is
;;;; inserted with a stable, collision-checked identity — is unchanged.

(in-package #:eikonal.harness.session.session-format-catalog/tests)

(def-suite catalog-suite
  :description "The first-party Session format catalog, its current validators, and its projections.")

(in-suite catalog-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, object entry order disregarded."
  (deep-equal-json a b))

(defun raised-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun raised-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Catalog access
;;; ---------------------------------------------------------------------------

(defun catalog ()
  "The one composed catalog value."
  +session-format-catalog+)

(defun restore-of (header &optional (validation :current))
  "One catalog restore over HEADER, strict, under VALIDATION."
  (session-format-catalog-create-restore
   (catalog) header (list :recovery :strict :validation validation)))

(defun feed (restore rows)
  "Decode every ROW of ROWS through RESTORE, in order.

ROWS is a list or a vector, because a case may build rows as either and the
round-trip re-decodes the vector its encoder answered."
  (loop for row across (coerce rows 'vector)
        do (session-format-restore-decode-row restore row)))

;;; ---------------------------------------------------------------------------
;;; Event helpers
;;; ---------------------------------------------------------------------------

(defun event (type seq time data &rest extra)
  "One logical or physical event carrying EXTRA members as a plist."
  (append (list :type type :seq seq :time time :data data) extra))

(defun with-seq (value seq)
  "VALUE with its :SEQ replaced by SEQ."
  (let ((copy (copy-list value)))
    (setf (getf copy :seq) seq)
    copy))

(defun with-type (value type)
  "VALUE with its :TYPE replaced by TYPE."
  (let ((copy (copy-list value)))
    (setf (getf copy :type) type)
    copy))

(defun with-seq-and-data (value seq data)
  "VALUE with its :SEQ and :DATA replaced."
  (let ((copy (copy-list value)))
    (setf (getf copy :seq) seq)
    (setf (getf copy :data) data)
    copy))

(defun artifacts-equal (a b)
  "Whether two detached artifacts hold the same JSON data."
  (same a b))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'catalog-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness session-format-catalog Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness session-format-catalog test suite failed."))
    passed))