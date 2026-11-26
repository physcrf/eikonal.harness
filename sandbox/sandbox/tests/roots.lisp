;;;; roots.lisp --- the writable-root derivation
;;;;
;;;; Port of tests/roots.spec.ts.
;;;;
;;;; The mode's meaning as a canonical allow-list, pinned here so the fs fence and
;;;; the Seatbelt profile — both deriving from WRITABLE-ROOTS — cannot drift.

(in-package #:eikonal.harness.sandbox.sandbox/tests)

(in-suite sandbox-suite)

;;; ---------------------------------------------------------------------------
;;; canonical-path
;;; ---------------------------------------------------------------------------

(test canonical-path-resolves-symlinks-an-existing-path-realpaths
  (let* ((target (make-scratch-dir))
         (link (make-scratch-path "dsh-sandbox-link"))
         (link-name (namestring link)))
    (unwind-protect
         (progn
           (sb-posix:symlink (string-right-trim "/" (namestring target)) link-name)
           ;; the resolved spelling is the target's, not the link's own
           (is (equal (canonical-path target) (canonical-path link-name)))
           (is (not (equal link-name (canonical-path link-name))))
           ;; a directory's canonical spelling carries no trailing separator, which
           ;; is what Node's realpath answers and what TRUENAME does not
           (let ((resolved (canonical-path target)))
             (is (plusp (length resolved)))
             (is (not (char= #\/ (char resolved (1- (length resolved))))))))
      (ignore-errors (sb-posix:unlink link-name)))))

(test canonical-path-returns-the-spelling-as-is-when-the-path-cannot-be-resolved
  ;; Conservative — matches nothing until it exists.
  (is (string= "/does/not/exist/anywhere-xyz"
               (canonical-path "/does/not/exist/anywhere-xyz"))))

;;; ---------------------------------------------------------------------------
;;; writable-roots
;;; ---------------------------------------------------------------------------

(test read-only-grants-nothing
  (is (zerop (length (writable-roots (list :mode :read-only
                                           :workspace-root (make-scratch-dir-name)))))))

(test workspace-write-grants-the-workspace-root-plus-the-platform-temp-areas-canonical-and-deduplicated
  (let ((workspace (make-scratch-dir-name)))
    (let ((writable (writable-roots (list :mode :workspace-write
                                          :workspace-root workspace))))
      (is (find (canonical-path workspace) writable :test #'equal))
      (is (find (canonical-path "/tmp") writable :test #'equal))
      (is (find (canonical-path (uiop:temporary-directory)) writable :test #'equal))
      ;; Deduplicated after canonicalization (/tmp and the platform temp area may
      ;; coincide).
      (is (= (length writable)
             (length (remove-duplicates writable :test #'equal)))))))

(test workspace-write-also-grants-the-deployments-extra-roots
  ;; A host states standing working areas besides the session workspace; the
  ;; allow-list is the one place both the fs fence and the profiles read the
  ;; mode's meaning, so the extra roots must appear here and nowhere else.
  (let* ((workspace (make-scratch-dir-name))
         (extra (make-scratch-dir-name))
         (writable (writable-roots (list :mode :workspace-write
                                         :workspace-root workspace
                                         :extra-roots (list extra)))))
    (is (find (canonical-path workspace) writable :test #'equal))
    (is (find (canonical-path extra) writable :test #'equal))
    ;; read-only still grants nothing, extras or not.
    (is (zerop (length (writable-roots (list :mode :read-only
                                             :workspace-root workspace
                                             :extra-roots (list extra))))))))
