;;;; package.lisp --- test package definition
;;;;
;;;; The native module is USEd, because the runtime vocabulary, the plan reader,
;;;; and the engine class are resolved by the names a consumer would read.  CORDIS
;;;; is not needed: the native engine is activated by the fixture directly and its
;;;; events are delivered through the emitter capability the constructor takes.

(defpackage #:eikonal.harness.native.workflow-ptc/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.workflow-ptc)
  (:export #:run-tests #:workflow-ptc-suite))
