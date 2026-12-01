;;;; package.lisp --- mount helper and in-memory provider for the native settings seam

(defpackage #:eikonal.harness.test-support.settings-testkit
  (:use #:cl #:eikonal.harness.native.settings)
  (:export
   ;; the mount helper
   #:mount-native-settings
   ;; the in-memory provider the migrated consumer suites share
   #:memory-settings-service
   #:make-memory-settings
   #:memory-settings-document
   #:memory-settings-writable
   #:memory-settings-persisted
   #:memory-settings-sections
   #:push-external))
