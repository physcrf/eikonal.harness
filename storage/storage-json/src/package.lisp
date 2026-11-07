;;;; package.lisp --- package definition
;;;;
;;;; The one package this system defines.  It uses the storage hub because every
;;;; name this backend implements — STORAGE-BACKEND, KV-OPEN-UNIT, KV-UNIT, the
;;;; descriptor accessors, and the condition classes it signals — is the hub's,
;;;; and it uses EIKONAL.HARNESS.UTIL.JSON because the medium is JSON text and the value model
;;;; it parses into is that package's.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: the standard cannot
;;;; create a file exclusively at stated permission bits in the same call, cannot
;;;; fsync a directory, and cannot list a directory's entries, and this backend
;;;; needs all three.  EIKONAL.HARNESS.UTIL.ATOMIC-WRITE loads it the same way.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.storage.storage-json
  (:use #:cl #:eikonal.harness.storage.storage #:eikonal.harness.util.json)
  (:export
   ;; the plugin a configuration row loads
   #:storage-json
   ;; the backend and its constructor
   #:json-storage-backend
   #:make-json-storage-backend
   #:json-storage-backend-root
   ;; the refusals this backend authors for caller bugs
   #:storage-json-error
   #:unit-already-open-error
   #:undeclared-table-error
   #:undeclared-global-slot-error
   #:unsafe-record-key-error))
