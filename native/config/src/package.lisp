;;;; package.lisp --- typed configuration objects

(defpackage #:eikonal.harness.native.config
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-object-field
                #:json-object-p)
  (:export
   ;; the native schema system
   #:schema #:schema-p #:make-schema #:schema-copy #:schema-from
   #:schema-uid #:schema-type #:schema-meta #:schema-sk #:schema-inner
   #:schema-list #:schema-dict-entries #:schema-callback #:schema-constructor
   #:schema-builder #:schema-value #:schema-preserve
   ;; bearers
   #:schema-any #:schema-const #:schema-string #:schema-number #:schema-natural
   #:schema-boolean #:schema-function #:schema-is #:schema-array #:schema-dict
   #:schema-object
   #:schema-union #:schema-intersect #:schema-transform #:schema-lazy
   ;; meta builders
   #:schema-required #:schema-hidden #:schema-loose #:schema-disabled
   #:schema-collapse #:schema-default #:schema-comment #:schema-description
   #:schema-link #:schema-max #:schema-min #:schema-step #:schema-extra
   #:schema-role #:schema-deprecated #:schema-experimental
   ;; validation
   #:schema-resolve #:schema-parse #:schema-validate #:schema-to-string
   #:schema-to-json
   #:validation-error #:validation-error-message #:validation-error-path
   #:validation-error-text #:validation-error-issues
   #:schema-inference-error #:schema-inference-error-source
   ;; configuration objects
   #:defconfig
   #:defconfig-view
   #:defconfig-error
   #:defconfig-error-code
   #:defconfig-error-message
   #:config-schema #:config-schema-name #:config-schema-fields
   #:config-field #:config-field-name #:config-field-type
   #:config-field-default #:config-field-required-p
   #:config-schema->schema
   #:config-from-plist
   #:config-option
   #:config-error #:config-error-message
   #:config-unknown-field #:config-unknown-field-name
   #:config-type-error #:config-type-error-field #:config-type-error-value
   #:config-missing-field #:config-missing-field-name))
