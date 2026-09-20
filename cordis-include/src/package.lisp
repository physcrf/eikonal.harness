;;;; package.lisp --- package definition

(defpackage #:cordis-include
  ;; CORDIS-LOADER is used rather than prefixed because the include names its
  ;; entries' plugins through the same `loader` symbol the loader service is
  ;; registered under, and because the tree's own vocabulary is all there.
  (:use #:cl #:cordis-loader)
  (:export
   ;; patching
   #:apply-entry-patches
   ;; the file-backed tree
   #:include #:include-p #:make-include #:include-config #:include-filename
   #:include-readonly #:include-data #:include-directory
   #:include-read #:include-refresh #:include-stop #:include-apply-patches))
