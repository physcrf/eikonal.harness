;;;; control.lisp --- the inherited control channel
;;;;
;;;; Port of `packages/subprocess/subprocess/src/control.ts'.
;;;;
;;;; A launcher can hand its child one extra descriptor beside the three stdio
;;;; streams, so the two can speak a byte protocol that is neither the child's
;;;; input nor its output.  The child's side of that agreement is here: it reads
;;;; the launch marker that authorizes the channel, removes it, and opens the
;;;; descriptor the launch reserved.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The channel is a binary stream, not a socket
;;;;     Node opens the inherited descriptor as a `net.Socket', which is a duplex
;;;;     byte stream with no address attached to it.  A Common Lisp binary stream
;;;;     over the same descriptor is the same thing, and SB-SYS:MAKE-FD-STREAM is
;;;;     what opens one; CORDIS needs no stream protocol here.
;;;;
;;;;   The marker and the descriptor number are constants of this package
;;;;     Both are exported so a launcher in another system can spell them, which
;;;;     is what the original's two exports are for as well.  A launcher that
;;;;     arranges the descriptor uses +SUBPROCESS-CONTROL-FD+ rather than writing
;;;;     seven twice.
;;;;
;;;;   An unopenable descriptor keeps the platform's own failure
;;;;     The original's Socket construction raises Node's own error for a
;;;;     descriptor that is not there, and that error is more useful than any
;;;;     sentence this file could write: it names the descriptor and the operating
;;;;     system's reason.  Only the missing marker, which the original reports
;;;;     itself, is a condition of this package's.
;;;;
;;;; The descriptor is the *child's* seventh, which the launch arranged; this
;;;; function is called by the child before it executes application code, so the
;;;; endpoint is inherited rather than negotiated.  Messages on it stay untrusted
;;;; all the same: an inherited descriptor says where the bytes came from, never
;;;; who wrote them.

(in-package #:eikonal.harness.subprocess.subprocess)

(defconstant +subprocess-control-fd+ 7
  "The descriptor reserved for the optional subprocess control channel.

A constant because it is a number, which SBCL compares by EQL on a reload.")

(defparameter +subprocess-control-env+ "DSH_SUBPROCESS_CONTROL"
  "The launch marker the child consumes before it opens the control channel.

A parameter rather than a constant because it is a string, which SBCL refuses to
redefine on reload: the literal read from the fasl is never EQL to the one
compile-time evaluation installed.")

(defun open-inherited-control-channel ()
  "Consume the launch marker and open the inherited control descriptor.

Answers a connected bidirectional binary stream that owns the descriptor.  Call
once, before executing untrusted code; a second call has no marker left to
consume and refuses.

Signals INHERITED-CONTROL-CHANNEL-ERROR when the marker is missing or is not the
word `pipe'.  The marker is removed from the environment either way, so a child
that handles its own failure cannot be made to open the channel a second time by
whatever started it."
  (let ((marker (sb-posix:getenv +subprocess-control-env+)))
    (sb-posix:unsetenv +subprocess-control-env+)
    (unless (equal marker "pipe")
      (error 'inherited-control-channel-error))
    (sb-sys:make-fd-stream +subprocess-control-fd+
                           :input t
                           :output t
                           :element-type '(unsigned-byte 8)
                           :buffering :none
                           :name "subprocess control channel")))
