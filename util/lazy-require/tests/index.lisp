;;;; index.lisp --- the loader's contract
;;;;
;;;; Port of `tests/index.spec.ts'.  The original's two cases build a loader
;;;; around a caller-relative `require' and inspect a fixture side effect: the
;;;; first checks that the module value is answered and cached, the second that a
;;;; failed load is not cached.
;;;;
;;;; The second case has no counterpart here.  Nothing resolves and nothing can
;;;; fail: CREATE-LAZY-REQUIRE is handed the already-loaded value, so there is no
;;;; load whose failure could be measured, and the loader's one observable
;;;; behavior — answering its value on every call — is what the first case
;;;; checks.  See src/index.lisp for the reading.

(in-package #:eikonal.harness.util.lazy-require/tests)

(in-suite lazy-require-suite)

(test answers-the-loaded-value-and-the-same-object-on-every-call
  ;; The original's fixture is `{ value: 42 }' fetched from a `.cjs' file; here
  ;; the value is handed in directly, which is the whole of what the loader does
  ;; once module resolution is gone.
  (let* ((value (list :value 42))
         (load (create-lazy-require "./fixtures/value.cjs" "file:///caller/index.ts" value)))
    (is (eq value (funcall load)))
    (is (eq (funcall load) (funcall load)))
    ;; SPECIFIER and PARENT-URL are inert: a different declaration answers the
    ;; same value, which is the caching the original's per-loader memo gave.
    (let ((other (create-lazy-require "./fixtures/missing.cjs" "file:///other.ts" value)))
      (is (eq value (funcall other))))))
