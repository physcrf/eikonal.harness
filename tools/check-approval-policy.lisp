;;;; check-approval-policy.lisp --- diff the generated preset table.
;;;;
;;;;   sbcl --non-interactive --load tools/check-approval-policy.lisp
;;;;
;;;; Regenerates the table from native.permission-presets' shipped defaults and
;;;; compares it with the block between the markers in docs/approval-policy.md.

(cl:in-package #:cl-user)

(push :eikonal-approval-policy-loaded *features*)
(load (merge-pathnames "approval-policy.lisp"
                       (directory-namestring *load-truename*)))
(uiop:quit (if (zerop (check)) 0 1))
