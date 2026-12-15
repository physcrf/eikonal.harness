;;;; errors.lisp --- the package-private configuration condition
;;;;
;;;; Upstream throws two different things.  A runtime failure is `WebError',
;;;; which this port signals as the seam's own condition.  A rejected
;;;; configuration value is a plain `Error' raised by `assertPositiveFinite',
;;;; `assertTimeoutMs', and `assertNonNegativeInteger' before any provider is
;;;; built.  A plain `Error' has no Lisp counterpart that carries the same fact
;;;; — the hard rule against a bare `(error "…")' forbids it — so the
;;;; configuration refusal gets a condition of its own here rather than borrowing
;;;; `web-error', whose codes name runtime retrieval failures and not a nonsense
;;;; limit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A named condition stands in for the plain `Error'
;;;;     `throw new Error("web-fetch-http: …")' becomes
;;;;     WEB-FETCH-CONFIG-ERROR, carrying the same message in a slot and
;;;;     rendering it the same way.  The condition is a plain `error' subclass,
;;;;     not the seam's `web-error': it exists before the seam is reached, and
;;;;     the seam's error carries a machine-routable code that a configuration
;;;;     mistake has none of.

(in-package #:eikonal.harness.native.web-fetch-http)

(define-condition web-fetch-config-error (error)
  ((message :initarg :message :reader web-fetch-config-error-message))
  (:documentation
   "A configuration value the service refuses at activation.
MESSAGE names the offending field and the shape it must have.")
  (:report (lambda (condition stream)
             (write-string (web-fetch-config-error-message condition) stream))))

(define-condition web-fetch-resolver-error (error)
  ((hostname :initarg :hostname :reader web-fetch-resolver-error-hostname)
   (message :initarg :message :reader web-fetch-resolver-error-message))
  (:documentation
   "The default address resolver could not produce addresses for HOSTNAME.

This is the resolver's own failure; the provider catches every resolver error,
including this one, and refuses the fetch with WEB-ERROR `WEB_BLOCKED_ADDRESS'
instead of treating an unverified destination as safe.")
  (:report (lambda (condition stream)
             (write-string (web-fetch-resolver-error-message condition) stream))))
