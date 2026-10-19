;;;; cmdline.lisp --- the command line a launcher hands to the app it boots
;;;;
;;;; Port of `packages/boot/cmdline/src/index.ts`, minus the two parts listed
;;;; below.
;;;;
;;;; The launcher parses only its own flags and hands everything after them to the
;;;; tree verbatim, so an app owns its flag family, its `--help` text, and its
;;;; parse errors instead of the launcher knowing them.  PROVIDE-CMDLINE is that
;;;; handoff: three launcher facts published on a host context before any tree
;;;; entry mounts, and read back by any row that injects them.
;;;;
;;;; A service value is a function here.  The original's `cmdlineArgs` is an object
;;;; with one method, and its `appExit` and `appReady` are callbacks; all three are
;;;; functions in Common Lisp, which is also how the boot glue already publishes
;;;; its path resolver.  The three accessors below are that spelling, standing in
;;;; for the property access the original gets from the language.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   parseCmdline, hasAction, configureExitAndOutput, isCommanderError
;;;;     All four exist to drive `commander`: the parser itself, the structural
;;;;     read of its private `_actionHandler`, its exit and output routing, and a
;;;;     test for its control-flow error that cannot use `instanceof` because an
;;;;     out-of-tree plugin brings a copy of its own.  This port has no argument
;;;;     parser to drive, and which flags a launcher accepts is the launcher's
;;;;     business rather than a service this package could offer.
;;;;
;;;;   exitOnStdinEnd, internals, AppStdin
;;;;     Subscribes to the `end` event of the process's standard input and asks
;;;;     the launcher to exit once successful startup commits.  A Common Lisp
;;;;     stream reports end of file by returning it from a read rather than by
;;;;     signalling it to a listener, and a synchronous port has no event loop to
;;;;     deliver one on, so there is no event to subscribe to.  Its two upstream
;;;;     callers are the stdio bundles, which this port has not reached; whoever
;;;;     writes a stdio app here will have to decide how end of file reaches the
;;;;     launcher, because that is a mechanism rather than a translation.
;;;;
;;;; PROVIDE-CMDLINE does not freeze what it hands over.  The original wraps the
;;;; argument snapshot in `Object.freeze`; Common Lisp cannot freeze a list, so
;;;; the copy it takes is the whole guarantee, as it is everywhere else in this
;;;; port.  A caller that mutates the list it reads back is on its own.

(in-package #:eikonal.harness.boot.cmdline)

;;; ---------------------------------------------------------------------------
;;; The three launcher facts
;;; ---------------------------------------------------------------------------

(defparameter +cmdline-args-key+ 'cmdline-args
  "Context name carrying the invocation's inner arguments.

A symbol rather than the original's string, because this port's context store is
keyed by identity: a string key would only be found by the same string object,
which a consumer in another package cannot hold.")

(defparameter +app-exit-key+ 'app-exit
  "Context name carrying the launcher's bounded exit request.")

(defparameter +app-ready-key+ 'app-ready
  "Context name carrying the launcher's successful-startup signal.

Absent in a composition whose launcher does not mount a stdio application, which
is why PROVIDE-CMDLINE publishes it only when it is given one.")

;;; ---------------------------------------------------------------------------
;;; The handoff
;;; ---------------------------------------------------------------------------

(defun provide-cmdline (ctx &key args exit ready)
  "Publish the launcher's facts on CTX before any tree entry mounts.

ARGS are the invocation's inner arguments, in argv order: everything after the
launcher's own flags, handed to the tree verbatim.  EXIT requests bounded process
exit with a code.  READY, when given, subscribes a listener to successful
startup.

The arguments are copied, so the launcher's own list stays its own.  READY is
published only when it is supplied: a host with no stdio application has no
startup signal to give, and an app that needs one says so by failing to find it."
  (let ((snapshot (copy-list args)))
    (cordis:context-provide ctx +cmdline-args-key+ (lambda () snapshot))
    (cordis:context-provide ctx +app-exit-key+ exit)
    (when ready
      (cordis:context-provide ctx +app-ready-key+ ready)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Reading them back
;;; ---------------------------------------------------------------------------

(defun cmdline-args (ctx)
  "The invocation's inner arguments, in argv order.

Empty when the invocation carried none, so `dsh --profile tui --resume abc` reads
back as `(\"--resume\" \"abc\")`.  The same list answers every call, which is the
original's single frozen snapshot."
  (funcall (cordis:context-get ctx +cmdline-args-key+)))

(defun app-exit (ctx code)
  "Request process exit with CODE once the tree has been disposed.

The launcher owns the shutdown path, so this asks rather than exits."
  (funcall (cordis:context-get ctx +app-exit-key+) code))

(defun app-ready (ctx listener)
  "Run LISTENER once successful startup is committed.

A failed or externally terminated startup never calls it, which is what keeps
lifecycle work from masking a boot failure.  Returns a disposer that cancels a
pending listener."
  (funcall (cordis:context-get ctx +app-ready-key+) listener))
