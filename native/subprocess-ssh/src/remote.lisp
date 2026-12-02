;;;; remote.lisp --- a remote spawn's arguments and its exit facts
;;;;
;;;; Port of the pure half of `packages/ssh/subprocess-ssh/src/index.ts': the environment a remote
;;;; process receives, and the exit facts a remote outcome carries.  Everything else in that provider
;;;; is transport — sockets, streams, the prepared-process handshake — which belongs to composition.
;;;;
;;;; Differences from the original:
;;;;   The environment keeps an explicit tombstone
;;;;     `Object.fromEntries` maps a missing value to `null`, which the remote helper reads as "unset
;;;;     this inherited variable".  A Lisp alist cannot hold a NIL value and an absent entry apart, so
;;;;     the tombstone is the keyword `:null` and the absent case is a missing key — the same
;;;;     distinction the wire carries.
;;;;   Exit facts are a plist
;;;;     `(:exit-code N|NIL :signal "NAME"|NIL)' is the seam's `SubprocessOutcome'.

(in-package #:eikonal.harness.native.subprocess-ssh)

(defun remote-environment (environment)
  "ENVIRONMENT as the alist a remote spawn request carries, or NIL when it was absent.

Every entry states a value or an explicit `:null' tombstone: an inherited variable must be *unset* on
the remote side, and merely omitting it would let the remote's own environment leak into the child."
  (when (null environment)
    (return-from remote-environment nil))
  (loop for (name . value) in environment
        do (unless (and (stringp name) (plusp (length name)))
             (error "environment variable names must be non-empty strings"))
           (unless (or (null value) (stringp value))
             (error "environment variable ~a must be a string or nil" name))
        collect (cons name (or value :null))))

(defun remote-outcome (exit-code signal)
  "The seam's outcome from a remote process's exit facts.

A process killed by a signal has no exit code and one that exited normally has no signal, so both
fields are nullable — and a caller that treats `0' as success must not see a signal death as success."
  (unless (or (null exit-code) (integerp exit-code))
    (error "exit code must be an integer or nil"))
  (unless (or (null signal) (stringp signal))
    (error "signal must be a string or nil"))
  (list :exit-code exit-code :signal signal))

(defun remote-exit-facts (outcome)
  "OUTCOME validated as a remote helper's exit facts, answering it normalized."
  (unless (and (consp outcome) (stringp (first outcome)))
    (error "exit facts must be an object"))
  (remote-outcome (eikonal.harness.util.json:json-object-field outcome "exitCode")
                  (eikonal.harness.util.json:json-object-field outcome "signal")))
