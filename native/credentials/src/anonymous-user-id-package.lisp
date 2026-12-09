;;;; package.lisp --- package definition
;;;;
;;;; The system is named for its upstream path rather than its npm name, as
;;;; every ported package is: `@deepseek-ai/dsh-anonymous-user-id` lives in
;;;; `packages/identity/anonymous-user-id`; the native port lives at
;;;; `native/anonymous-user-id`, so the package prefix is `eikonal.harness.native.`.
;;;;
;;;; The two packages this one consumes are reached by :IMPORT-FROM rather than
;;;; by :USE, so every name this file needs is visible in one place.

(defpackage #:eikonal.harness.native.anonymous-user-id
  (:use #:cl)
  (:import-from #:eikonal.harness.util.home-paths #:resolve-dsh-home #:join-path)
  (:import-from #:eikonal.harness.util.crypto #:random-uuid)
  (:export
   #:+anonymous-user-id-file-name+
   #:get-or-create-anonymous-user-id))
