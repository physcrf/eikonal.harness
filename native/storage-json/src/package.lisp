;;;; package.lisp --- package definition
;;;;
;;;; The one package this system defines.  It uses the storage hub because every
;;;; name this backend implements — STORAGE-BACKEND, KV-OPEN-UNIT, KV-UNIT, the
;;;; descriptor accessors, and the condition classes it signals — is the hub's,
;;;; and it uses EIKONAL.HARNESS.UTIL.JSON because the medium is JSON text and the value model
;;;; it parses into is that package's.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  The storage hub instance
;;;; and the row's configuration arrive as constructor arguments, so no body
;;;; resolves a service through `cordis:context-get'; the lifecycle-only service
;;;; key is provided through the host's provide capability, which arrives the same
;;;; way.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: the standard cannot
;;;; create a file exclusively at stated permission bits in the same call, cannot
;;;; fsync a directory, and cannot list a directory's entries, and this backend
;;;; needs all three.  EIKONAL.HARNESS.UTIL.ATOMIC-WRITE loads it the same way.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.storage-json
  (:use #:cl
        #:eikonal.harness.native.storage-protocol
        #:eikonal.harness.util.json
        #:eikonal.harness.native.service)
        (:import-from #:eikonal.harness.native.config
          #:schema-object
          #:schema-required
          #:schema-string
          #:schema-validate
          #:validation-error)
  (:export
   ;; the native service a configuration row mounts
   #:storage-json-service
   #:make-storage-json-service
   #:storage-json-service-hub
   #:storage-json-service-configuration
   #:storage-json-service-provide
   #:storage-json-service-backend
   #:storage-json-service-disposers
   ;; its configuration shape
   #:+config-schema+
   #:validate-config
   #:resolve-configuration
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
