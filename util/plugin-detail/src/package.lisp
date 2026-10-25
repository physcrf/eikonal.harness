;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.plugin-detail
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-parse
                #:json-object-field)
  (:import-from #:eikonal.harness.util.http
                #:http-request)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:export
   ;; errors
   #:detail-failure
   #:detail-failure-reason
   #:detail-failure-message
   ;; the files protocol
   #:detail-files-key
   #:detail-files-read
   #:detail-files-readme
   #:join-path
   #:+readme-names+
   #:readme-name
   #:readme-by-name
   #:local-files
   #:fetched-body
   #:fetched-body-ok-p
   #:fetched-body-bytes
   #:fetched-body-status
   #:fetch-body
   #:+npm-file-sources+
   #:npm-file-source-order
   #:encode-path
   #:npm-files
   ;; documents
   #:language-chain
   #:detail-path
   #:markdown-of
   #:package-document
   #:package-document-origin
   #:package-document-path
   #:package-document-markdown
   #:read-package-document
   #:detail-image
   #:detail-image-p
   #:detail-image-path
   #:detail-image-media-type
   ;; responses
   #:image-body
   #:make-image-body
   #:image-body-p
   #:image-body-bytes
   #:image-body-media-type
   #:detail-image-response))
