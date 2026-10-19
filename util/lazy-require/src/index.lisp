;;;; index.lisp --- the caller-relative lazy loader
;;;;
;;;; Port of `packages/util/lazy-require/src/index.ts'.
;;;;
;;;; The original builds a zero-argument loader over Node's caller-relative
;;;; `require`: the loader resolves a literal CommonJS dependency of the calling
;;;; package relative to that package's `import.meta.url` on first use, caches the
;;;; successful module value, and leaves a failed load uncached so a corrected
;;;; installation can be retried.
;;;;
;;;; A Common Lisp image has no runtime module resolution.  A dependency this
;;;; port once reached through `require` is a loaded system or function before
;;;; any caller runs, so there is no resolution to defer and no module value to
;;;; fetch: the loader answers the already-loaded value it was handed (the same
;;;; value on every call), and the success cache and failed-load retry the
;;;; original exists for have no counterpart.  SPECIFIER and PARENT-URL are the
;;;; caller's own dependency declaration — what the original passes to
;;;; `createRequire` — and are carried for the call's shape but read by nothing.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   There is no resolution, so the loader is handed its value
;;;;     `require(specifier)` is replaced by a VALUE the caller supplies, already
;;;;     loaded; CREATE-LAZY-REQUIRE returns a closure over it.  SPECIFIER and
;;;;     PARENT-URL name the dependency the original would have resolved and are
;;;;     otherwise inert.
;;;;   The success cache and the failed-load retry are not ported
;;;;     Both exist to make first-use resolution happen once and to survive a
;;;;     transient failure.  The value is already loaded here, so there is no
;;;;     deferred resolution to memoize and nothing that can fail, which is why
;;;;     the returned loader answers its value directly.  The caller's own module
;;;;     system (ASDF) owns load-once semantics.
;;;;   The `<T>` type parameter erases
;;;;     A TypeScript generic is a compile-time device with no runtime presence,
;;;;     so it has no counterpart in a dynamically typed language.

(in-package #:eikonal.harness.util.lazy-require)

(defun create-lazy-require (specifier parent-url value)
  "Return a zero-argument loader that answers VALUE on every call.

SPECIFIER and PARENT-URL are the caller's declaration of a CommonJS-compatible
dependency and the owner of its resolution, exactly as the original states them;
a Common Lisp image performs no runtime module resolution, so both are carried
for the call's shape and read by nothing.  VALUE is the already-loaded dependency
the original would have resolved on first use.

The answer is a closure, so repeated calls answer the same object, which is the
one behavior of the original that survives the move: a successful load is
returned once and every later call sees it.  Nothing here can fail, so the
original's uncached-failure retry has no counterpart."
  (declare (ignore specifier parent-url))
  (lambda () value))
