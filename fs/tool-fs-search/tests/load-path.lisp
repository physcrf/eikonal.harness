;;;; load-path.lisp --- the real-load-path guard
;;;;
;;;; Port of `tests/load-path.spec.ts'.  Upstream's guard is about the cordis
;;;; Loader's `unwrapExports' collapsing a namespace plugin with a stray
;;;; `export default apply', which would drop `inject' and make the plugin read
;;;; `ctx.subprocess' without having injected it.  A Common Lisp DEFPLUGIN has no
;;;; default-export shape to collapse, so the guard is expressed as the two facts
;;;; that mattered: the declared injections are the module's, and mounting the
;;;; plugin over the real services registers both tools without an injection
;;;; failure.
;;;;
;;;; One difference from the original: the config validator is not a member a
;;;; plugin spec exposes here (it lives on the plugin runtime, not on the spec),
;;;; so it is not asserted directly; its effect is pinned by the config-validation
;;;; cases in tools.lisp.

(in-package #:eikonal.harness.fs.tool-fs-search/tests)

(in-suite fs-search-suite)

(test declares-the-three-injections
  (let ((spec (cordis:lookup-plugin 'eikonal.harness.fs.tool-fs-search:tool-fs-search)))
    (is (not (null spec)))
    (is (same (list +tool-runtime-service-name+
                     +system-prompt-service-name+
                     +subprocess-service-name+)
               (cordis:plugin-spec-inject spec)))))

(test boots-over-ctx-subprocess-registering-both-tools
  (multiple-value-bind (ctx subprocess spill fiber) (setup)
    (declare (ignore subprocess spill fiber))
    (is (same '("glob" "grep") (sort (copy-list (schema-names ctx)) #'string<)))))
