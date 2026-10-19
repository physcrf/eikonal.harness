;;;;
;;;; signal.lisp --- the abort signal, and the fuse that combines two of them
;;;;
;;;; The original gets its signal from the platform.  `AbortSignal` is a Web API
;;;; that Node also ships, so a TypeScript caller never defines one; this port has
;;;; no such global, and the signal has to live somewhere.  It lives here because
;;;; this package is the only thing that fuses signals and the only thing that
;;;; classifies their reasons.  The peripheral trees that listen for an abort
;;;; (`lsp-stdio`, `credentials/authorization`, `web-search`) already import
;;;; TIMEOUT-OF from here to do that classification, so the dependency exists
;;;; either way.
;;;;
;;;; Three differences from the platform object:
;;;;
;;;;   Only the parts this port uses
;;;;     The original's signal is an EventTarget carrying `aborted`, `reason`,
;;;;     `throwIfAborted`, and the whole listener protocol.  What survives is the
;;;;     latch, the reason, a listener, and the fuse.  `throwIfAborted` is a
;;;;     caller-side helper that signals the reason, which a Common Lisp capability
;;;;     writes as an ordinary `error`; the rest has no counterpart.
;;;;
;;;;   The fuse latches eagerly
;;;;     `AbortSignal.any` adopts the reason of whichever source aborts first, and
;;;;     keeps it when a later source aborts too.  A fuse that only polled its
;;;;     sources could not tell which fired first once both had, so each source
;;;;     pushes into the fuse the moment it fires; see FUSE-ABORT-SIGNALS.
;;;;
;;;;   Aborting is one-way
;;;;     A platform signal is also one-way, and this port makes that explicit: the
;;;;     first reason latches and every later abort is a no-op.  A caller that
;;;;     needs to reuse a signal makes a new one.
;;;;
;;;; A fuse holds a listener on each of its sources, so a source that outlives the
;;;; fuse keeps the fuse alive until it aborts.  A deadline's fuse is short-lived
;;;; and its upstream is the per-request signal it came from, so nothing outlives
;;;; anything in practice; a long-lived controller that fuses many short deadlines
;;;; would accumulate them, and the original's `AbortSignal.any` has the same
;;;; retention.

(in-package #:eikonal.harness.util.timeout)

(defstruct (abort-signal (:constructor %make-abort-signal)
                         (:conc-name %abort-signal-))
  "A one-way cancellation flag carrying the reason it was cancelled for.

ABORTED is the latch and REASON is what the first abort stored.  HOOKS holds the
functions to call at that moment, which is what FUSE-ABORT-SIGNALS registers on
each of its sources."
  (aborted nil)
  (reason nil)
  (hooks '()))

(defun make-abort-signal ()
  "Return a fresh signal that has not been aborted."
  (%make-abort-signal))

(defun abort-signal-aborted-p (signal)
  "Return T when SIGNAL has been aborted."
  (%abort-signal-aborted signal))

(defun abort-signal-reason (signal)
  "Return the reason SIGNAL was aborted with, or NIL when it has not been."
  (%abort-signal-reason signal))

(defun abort-signal-abort (signal &optional reason)
  "Abort SIGNAL with REASON, then tell its listeners.

The first abort wins, so a signal that already fired keeps its reason and a later
abort changes nothing.  That is what makes a deadline's classification stable once
its timer and its upstream have raced: the loser's reason is dropped rather than
overwriting the winner's."
  (unless (%abort-signal-aborted signal)
    (setf (%abort-signal-reason signal) reason)
    ;; The latch is set before the listeners run, so a listener that reads the
    ;; signal back sees the state that woke it.
    (setf (%abort-signal-aborted signal) t)
    (dolist (hook (%abort-signal-hooks signal))
      (funcall hook reason)))
  signal)

(defun abort-signal-listen (signal hook)
  "Call HOOK with SIGNAL's reason when it aborts, and return an unsubscribe function.

A signal that has already aborted calls HOOK at once, which is what lets a fuse
adopt the reason of a source that was gone before the fuse was built."
  (if (%abort-signal-aborted signal)
      (funcall hook (%abort-signal-reason signal))
      (push hook (%abort-signal-hooks signal)))
  (lambda ()
    (setf (%abort-signal-hooks signal)
          (remove hook (%abort-signal-hooks signal) :test #'eq :count 1))
    nil))

(defun fuse-abort-signals (signals)
  "Return a signal that aborts when the first of SIGNALS does, carrying its reason.

The counterpart of `AbortSignal.any`.  SIGNALS is read in order, so a source that
had already aborted wins over every source after it, which is why the caller lists
the upstream cancellation before its own timer.  Each source pushes into the fuse
as it fires rather than the fuse polling them, so the reason belongs to whichever
source fired first and not to whichever is found first later."
  (let ((fused (%make-abort-signal)))
    (dolist (source signals)
      (abort-signal-listen source (lambda (reason) (abort-signal-abort fused reason))))
    fused))
