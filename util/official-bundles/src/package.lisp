;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.official-bundles
  (:use #:cl)
  (:export #:+default-profile-bundles+
           #:+optional-bundles+
           #:+profile-templates+
           #:+on-demand-bundles+
           #:+official-on-demand-catalog+
           #:official-bundle-catalog
           #:official-bundle-entry
           #:official-bundle-platforms
           #:official-bundle-platform-supported-p
           #:official-bundle-listed-by-default
           #:*host-platform*
           #:official-bundle-p))
