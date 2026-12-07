;;;; errors.lisp --- the web seam's typed failure
;;;;
;;;; Port of `class WebError extends HarnessError' in
;;;; `packages/web/web/src/types.ts'.  The original carries a machine-routable,
;;;; open-string `code' and a chained `cause'; both already live on the harness
;;;; error base, so this condition adds no slot of its own — it is the domain
;;;; type a caller narrows to.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The codes stay strings
;;;;     The original's codes are upper-case strings — `WEB_DUPLICATE_PROVIDER',
;;;;     `WEB_PROVIDER_UNAVAILABLE', and friends.  Harness errors keep their
;;;;     programmatic tag in a string slot here too, so the ported class does not
;;;;     have to translate them into keywords; a caller routes on
;;;;     HARNESS.ERROR.CODE against the same text.
;;;;
;;;;   Consumers must tolerate provider-specific codes
;;;;     Nothing here enumerates the codes.  The seam's own five are spelled at
;;;;     their signalling sites; a provider's codes are open, exactly as the
;;;;     original's docstring requires.

(in-package #:eikonal.harness.native.web)

(define-condition web-error (harness.error) ()
  (:documentation
   "Typed web failure, carrying a machine-routable CODE and a chained CAUSE.

CODE is the stable tag a caller routes on.  The seam's own codes cover
unavailable, missing, unusable, ambiguous, and duplicate providers.  A concrete
provider additionally distinguishes cancellation, blocked URLs, redirects, size
and timeout limits, and unsupported content types, and a consumer must tolerate
the provider-specific codes it cannot know."))
