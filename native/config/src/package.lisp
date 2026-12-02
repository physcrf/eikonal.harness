;;;; package.lisp --- typed configuration objects

(defpackage #:eikonal.harness.native.config
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:defconfig
   #:defconfig-view
   #:defconfig-error
   #:defconfig-error-code
   #:defconfig-error-message
   #:config-schema #:config-schema-name #:config-schema-fields
   #:config-field #:config-field-name #:config-field-type
   #:config-field-default #:config-field-required-p
   #:config-from-plist
   #:config-error #:config-error-message
   #:config-unknown-field #:config-unknown-field-name
   #:config-type-error #:config-type-error-field #:config-type-error-value
   #:config-missing-field #:config-missing-field-name))
