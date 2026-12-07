;;;; check-capabilities.lisp --- regenerate the capability snapshot and diff it.
;;;;
;;;;   sbcl --non-interactive --load tools/check-capabilities.lisp
;;;;
;;;; Boots the standard tree and compares the registered tool rows with
;;;; docs/capabilities.sexp.  Non-zero when a tool was added, removed, or changed
;;;; its description/parameters without regenerating the snapshot.

(cl:in-package #:cl-user)

(push :eikonal-capabilities-loaded *features*)
(load (merge-pathnames "export-capabilities.lisp"
                       (directory-namestring *load-truename*)))
(uiop:quit (if (zerop (check-capabilities)) 0 1))
