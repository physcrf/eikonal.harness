;;;; effect.lisp --- the composite effect a generator's yields describe
;;;;
;;;; Two of this module's effects are written upstream as a generator whose
;;;; `yield's are disposers: registering a server yields an invoker for the shared
;;;; tools and the layered registration, and installing the tools yields one
;;;; registration per tool.  Cordis collects a generator's yielded disposers in
;;;; order and releases them in reverse.
;;;;
;;;; A Common Lisp effect returns its disposers as one value, so a step that
;;;; fails while the value is still being built would leave the steps before it
;;;; registered.  This helper reproduces the generator's incremental contract:
;;;; each step runs and is recorded before the next begins, and a failure releases
;;;; everything recorded so far before it propagates.  That is load-bearing here —
;;;; the shared tools are installed while a scope is already minted, and a
;;;; duplicate tool name has to take the scope down with it.

(in-package #:eikonal.harness.native.mcp-resources)

(defun %ordered-effect (ctx label steps)
  "Register STEPS on CTX's fiber as one composite effect, answering its disposer.

STEPS is a list of thunks, each answering the disposer for what it did; they run
in order and the recorded disposers are released in reverse when the returned
disposer is called or CTX's fiber unloads.  A step that signals releases the steps
before it, in reverse, before the failure propagates."
  (cordis:context-effect
   ctx
   (lambda ()
     (let ((disposers '()))
       (handler-case
           (dolist (step steps)
             (push (funcall step) disposers))
         (error (condition)
           (dolist (disposer disposers) (funcall disposer))
           (error condition)))
       (nreverse disposers)))
   label))
