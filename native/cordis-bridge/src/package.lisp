;;;; package.lisp --- the Cordis diversion shared by the drivers
;;;;
;;;; This system is temporary.  Native services still call the Cordis context
;;;; operations they were ported against; the bridge diverts those calls to the
;;;; native host when the receiver is a host value, and leaves Cordis values
;;;; untouched.  It goes away with the last service import (the driver's
;;;; hosted rules already name the host directly).

(defpackage #:eikonal.harness.native.cordis-bridge
  (:use #:cl)
  (:export
   #:install-cordis-bridge))
