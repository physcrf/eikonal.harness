;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.home-paths
  (:use #:cl)
  (:export
   #:+dsh-home-dir-name+ #:+default-dsh-home-display+ #:+eikonal.harness.home-env+
   #:home-directory
   #:default-dsh-home #:expand-home-path #:resolve-dsh-home
   #:eikonal.harness.home-path #:eikonal.harness.cache-path #:eikonal.harness.home-display
   ;; The three generic string-path helpers the harness home is built from.
   ;; They are exported because app boot resolves its own paths with the same
   ;; three operations, and a second lexical normalizer would be a second place
   ;; for the same `.`/`..` rules to drift.
   #:join-path #:absolute-path-p #:normalize-path))
