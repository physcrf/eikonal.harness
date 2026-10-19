;;;; revision.lisp --- the opaque backend revision token
;;;;
;;;; Port of packages/session/session-persistence/src/revision.ts.
;;;;
;;;; A revision identifies both one storage source and one revision of a
;;;; persisted session log, and it is comparable only against revisions from the
;;;; same service instance and session id: equal revisions may be treated as an
;;;; unchanged log, and unequal ones promise nothing.  It exists so a derived
;;;; read-model cache can skip work, and it plays no part in open, read, or
;;;; resume.

(in-package #:eikonal.harness.session.session-persistence)

(defun session-persistence-revision (value)
  "Brand VALUE as a backend revision for the provider-neutral persistence contract.

The brand is what stops a plain string being passed where a revision is meant.
It is not ported — `dsh-brand' is recorded as not ported, its two constructors
being identity casts — so this is the identity, kept under the original's name
because it is part of the package's exported surface and the original's own case
calls it, the same reading EIKONAL.HARNESS.SPILL.SPILL gives its locator."
  value)
