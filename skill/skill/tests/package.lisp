;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its readers, its two
;;;; rendering entry points, and the whole condition family are resolved by the
;;;; names a consumer would read.
;;;;
;;;; DSH.CORE.SCOPE is imported from rather than used: the scoped-layer cases
;;;; mint contexts whose key decides which layer a registration lands in, and
;;;; USE would adopt the whole scope vocabulary into this namespace.  CORDIS is
;;;; used, as the sibling service suites use it, because the fixtures mount
;;;; plugins and read services through it and none of its exported names collide
;;;; with the module's.

(defpackage #:dsh.skill.skill/tests
  (:use #:cl #:fiveam #:cordis #:dsh.skill.skill)
  (:import-from #:dsh.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose
                #:scope-of
                #:bind-scope-parent)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-abort)
  (:export #:run-tests))