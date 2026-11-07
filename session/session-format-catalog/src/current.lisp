;;;; current.lisp --- current installed Session validation after restoration
;;;;
;;;; Port of packages/session/session-format-catalog/src/current.ts.  A
;;;; vocabulary-aware format restoration answers a detached current logical
;;;; artifact; these two functions then build an installed Session from it through
;;;; EIKONAL.HARNESS.CORE.SESSION's own constructor, which is the only layer that can decide
;;;; whether the artifact is one this build may replay — the header, the event
;;;; envelopes, the messages, the surface operations, and the seed cut are all
;;;; checked there.  `restoreCurrentHeader' validates the header alone, without
;;;; reading an event body.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The version skew is a package condition
;;;;     The original throws a bare `Error' at each site.  Both are one class
;;;;     here, INSTALLED-SESSION-FORMAT-VERSION-ERROR, on the package base with a
;;;;     code slot; its report reproduces the original's wording, which is what a
;;;;     caller matches.
;;;;   The installed vocabulary is a projection list
;;;;     `currentSessionMessageProjections' is a plain array upstream and a
;;;;     general vector here; the constructor wants a projection list, so the
;;;;     vector's definitions are handed to MAKE-PROJECTION-LIST.
;;;;   The identity is a header read
;;;;     `SessionId(header.id)' brands a string; here the header's own id is read
;;;;     with SESSION-HEADER-ID, which is the same string the constructor takes.

(in-package #:eikonal.harness.session.session-format-catalog)

(defun validate-installed-current-session-header (header)
  "Validate one detached current logical header through the installed Session package.

Signals INSTALLED-SESSION-FORMAT-VERSION-ERROR when HEADER is not the installed
format version, before any Session is built, and otherwise signals whatever
EIKONAL.HARNESS.CORE.SESSION refuses about the header.  Answers nothing on success."
  (unless (eql (getf header :version) +session-format-version+)
    (error 'installed-session-format-version-error
           :expected +session-format-version+
           :actual (getf header :version)))
  (session-from-restore (session-header-id header)
                        #()
                        header
                        (session-log-offset 0)
                        :detached)
  nil)

(defun validate-installed-current-session-artifact (artifact)
  "Validate one vocabulary-restored current logical artifact through the installed Session package.

Signals INSTALLED-SESSION-FORMAT-VERSION-ERROR when the artifact's header is not
the installed format version, and otherwise builds an installed Session from the
artifact's events, header, and inherited cut under the installed message
interpreters, signalling whatever EIKONAL.HARNESS.CORE.SESSION refuses.  Answers nothing on
success."
  (let ((header (getf artifact :header)))
    (unless (eql (getf header :version) +session-format-version+)
      (error 'installed-session-format-version-error
             :expected +session-format-version+
             :actual (getf header :version)))
    (session-from-restore (session-header-id header)
                          (getf artifact :events)
                          header
                          (session-log-offset (getf artifact :inherited-event-count))
                          :detached
                          :projections
                          (make-projection-list
                           (coerce +current-session-message-projections+ 'list)))
    nil))
