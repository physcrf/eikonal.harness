;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.workspace-path
  (:use #:cl)
  (:export
   ;; path classification and joining
   #:absolute-workspace-path-p
   #:resolve-workspace-path
   ;; POSIX string helpers shared by the native filesystem modules
   #:strip-trailing-slashes
   #:dirname
   ;; display helpers
   #:abbreviate-home-path
   #:workspace-title-of
   #:path-parts-of
   #:relativize-to-cwd
   ;; the dsh-resource://file/… address grammar
   #:session-file-address
   #:absolute-file-address
   #:parse-file-address
   #:file-address-for
   ;; failure
   #:workspace-path-error #:workspace-path-error-code
   #:malformed-escape-error #:malformed-escape-error-index
   #:malformed-escape-error-segment))
