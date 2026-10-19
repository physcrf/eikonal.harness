;;;; index.lisp --- the exclusive transaction the reloader and the editor share
;;;;
;;;; Port of `Hmr.runExclusive' in `packages/boot/hmr/src/index.ts'.  The reloader owns the
;;;; whole package, which this port does not have (no watcher, no module graph); what the
;;;; configuration editor needs from it is one contract: a transaction that cannot nest,
;;;; that refuses to start once the hub is disposed, and whose failure does not poison the
;;;; next attempt.
;;;;
;;;; Differences from the original:
;;;;   There is no queue
;;;;     The original chains operations on a promise so an async reload and an async edit
;;;;     never interleave.  This port is synchronous: a transaction has already finished
;;;;     before the next call begins, so serialization reduces to refusing a nested one —
;;;;     which is exactly the rule the original states in its first line.
;;;;   Ownership is a dynamic flag
;;;;     `AsyncLocalStorage` tells the original whether the current call is inside a
;;;;     transaction.  A special variable does the same for a synchronous tree.

(in-package #:eikonal.harness.boot.hmr)

(define-condition hmr-nested-error (error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "HMR transactions cannot be nested" stream))))

(define-condition hmr-disposed-error (error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "HMR is disposed" stream))))

(defvar *hmr-executing* nil
  "Whether the current call is already inside a transaction.")

(defstruct (hmr-hub (:constructor make-hmr-hub))
  "The reloader's exclusion point, as far as the configuration editor needs it."
  (disposed-p nil)
  (runs 0))

(defun hmr-disposed-p (hub)
  "Whether HUB has been disposed."
  (hmr-hub-disposed-p hub))

(defun hmr-run-exclusive (hub thunk)
  "Run THUNK as HUB's exclusive transaction, answering what it answers.

Nesting is refused rather than queued: an operation that starts a reload or an edit from
inside one would interleave two mutations of the same tree.  A disposed hub refuses
everything, and a failed transaction does not affect the next."
  (when (hmr-hub-disposed-p hub)
    (error 'hmr-disposed-error))
  (when *hmr-executing*
    (error 'hmr-nested-error))
  (let ((*hmr-executing* t))
    (incf (hmr-hub-runs hub))
    (funcall thunk)))

(defun hmr-dispose (hub)
  "Dispose HUB: no further transaction may start."
  (setf (hmr-hub-disposed-p hub) t)
  nil)
