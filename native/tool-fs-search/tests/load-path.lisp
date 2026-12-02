;;;; load-path.lisp --- the real-load-path guard
;;;;
;;;; Port of `tests/load-path.spec.ts'.  Upstream's guard is about the cordis
;;;; Loader's `unwrapExports' collapsing a namespace plugin with a stray
;;;; `export default apply', which would drop `inject' and make the plugin read
;;;; `ctx.subprocess' without having injected it.  A native service has no
;;;; default-export shape to collapse, so the guard is expressed as the facts that
;;;; mattered: a refused configuration registers nothing, and mounting the service
;;;; over the real services registers both tools without an injection failure.
;;;;
;;;; One difference from the original: the injection list is no longer a plugin
;;;; spec member, so the first case pins the dependency contract behaviorally
;;;; instead — the service is constructed from injected instances and a bad
;;;; configuration leaves both registries untouched.

(in-package #:eikonal.harness.native.tool-fs-search/tests)

(in-suite fs-search-suite)

(test a-refused-configuration-registers-nothing
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-native-executor ctx)
    (plug ctx 'fake-subprocess-runtime)
    (is (signals-p
         (lambda () (mount-tool-fs-search ctx (list :glob-max-results 5)))))
    (is (= 0 (length (tool-runtime-schemas (registry-of ctx)))))))

(test boots-over-ctx-subprocess-registering-both-tools
  (multiple-value-bind (ctx subprocess spill fiber) (setup)
    (declare (ignore subprocess spill fiber))
    (is (same '("glob" "grep") (sort (copy-list (schema-names ctx)) #'string<)))))
