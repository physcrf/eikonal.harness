;;;; suite.lisp --- the native host's checks
;;;;
;;;; The cases are grouped by the surface they pin:
;;;;
;;;;   context.lisp    provide/get, the parent chain, effects, injection,
;;;;                   scoped disposal
;;;;   events.lisp     on/emit, prepend order, listener disposal, waterfall,
;;;;                   parallel
;;;;   lifecycle.lisp  dependency order, missing dependency, cycle, rollback,
;;;;                   reload, unmount, scoped disposal of services
;;;;   logger.lisp     format control and arguments, sink, threshold
;;;;   loader.lisp     tree mount with groups/inject/provide, patches, the
;;;;                   adapter's `native-context-plugin' row, inactive reporting
;;;;
;;;; Every suite is a FiveAM suite of this one root, so the system's RUN-TESTS
;;;; epilogue reports all of them together.

(in-package #:eikonal.harness.native.host/tests)

(def-suite host-suite
  :description "The native host runtime: context, lifecycle, events, loader.")

(in-suite host-suite)

(define-test-runner run-tests host-suite "Native host runtime")
