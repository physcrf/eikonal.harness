;;;; roots.lisp --- the writable-root derivation
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox/roots (src/roots.ts).
;;;;
;;;; The writable-root derivation shared by every enforcement dialect that expresses
;;;; a mode as a canonical allow-list: `workspace-write' means "the workspace root
;;;; plus the platform temp areas", and this module is that meaning's one home.  The
;;;; Seatbelt profile (`dsh-sandbox-local') and the in-process filesystem fence
;;;; (`dsh-fs-sandbox') both derive their allow-list here, so "the write tool cannot
;;;; write /tmp but bash can" asymmetries cannot arise between them.  The bwrap and
;;;; Landlock dialects keep their own grant spellings (an ephemeral /tmp mount,
;;;; launcher-owned flags) — the honest per-runner differences recorded in the
;;;; sandbox RFC — with parity pinned by test.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   `realpathSync.native' is TRUENAME, whose namestring keeps a directory's
;;;;   trailing separator
;;;;     Node's realpath answers `/tmp', with no trailing separator; TRUENAME on a
;;;;     directory answers a pathname whose namestring is `/tmp/'.  CANONICAL-PATH
;;;;     removes it, because these roots are compared against paths a caller names.
;;;;
;;;;   `tmpdir()' is UIOP:TEMPORARY-DIRECTORY, trimmed the same way
;;;;     `os.tmpdir()' answers the platform temp area with no trailing separator, and
;;;;     UIOP answers a directory pathname, which has one.
;;;;
;;;;   The policy is a plist
;;;;     `policy.mode' is `(getf policy :mode)', and a mode is a keyword, so the one
;;;;     comparison is EQL rather than a string comparison.
;;;;
;;;;   `new Set' is REMOVE-DUPLICATES
;;;;     Deduplication after canonicalization is what the original's Set does, and
;;;;     REMOVE-DUPLICATES with its default `:from-end NIL' keeps the FIRST occurrence
;;;;     of each path — the insertion order a Set keeps.

(in-package #:eikonal.harness.sandbox.sandbox)

;;; ---------------------------------------------------------------------------
;;; Canonical identity
;;; ---------------------------------------------------------------------------

(defun %strip-trailing-separator (name)
  "NAME without a trailing separator, unless NAME is the root itself."
  (if (and (> (length name) 1)
           (char= #\/ (char name (1- (length name)))))
      (subseq name 0 (1- (length name)))
      name))

(defun canonical-path (path)
  "Resolve PATH to the spelling the enforcement layer actually compares.

Canonical means symlinks resolved, because both Seatbelt filters and the fs fence's
containment check match resolved paths — `/tmp' IS `/private/tmp' on darwin, and an
as-spelled grant would match nothing.  PATH is the root as configured or
platform-reported.

Answers the canonical path, or the spelling as-is when resolution fails: a missing
root matches nothing until it exists, which is the conservative outcome, and
inventing a fallback would grant a path the caller never named."
  (handler-case
      (%strip-trailing-separator (namestring (truename path)))
    (error () path)))

(defun %tmpdir ()
  "The per-user platform temp area, as a string without a trailing separator."
  (%strip-trailing-separator (namestring (uiop:temporary-directory))))

;;; ---------------------------------------------------------------------------
;;; The allow-list
;;; ---------------------------------------------------------------------------

(defun writable-roots (policy)
  "The roots one confined execution may WRITE under — the mode's meaning as a
canonical, deduplicated allow-list.

POLICY is a resolved policy plist (see SANDBOX-CONFINE).  :READ-ONLY allows nothing.
:WORKSPACE-WRITE allows the policy's workspace root, the deployment's extra roots
(the host's standing working areas, e.g. `~/.quicklisp/local-projects' for eikonal),
the host `/tmp', and the per-user platform temp dir — the real temp area for
mkstemp-family tools, which the mode promises and omitting it would deny.

Answers a vector of canonical root strings, empty exactly under :READ-ONLY."
  (if (eq (getf policy :mode) :workspace-write)
      (coerce (remove-duplicates
               (mapcar #'canonical-path
                       (append (list (getf policy :workspace-root))
                               (getf policy :extra-roots)
                               (list "/tmp" (%tmpdir))))
               :test #'equal)
              'vector)
      #()))
