;;;; errors.lisp --- the refusal a runtime that implements nothing returns
;;;;
;;;; Port of `ptc-runtime/ptc-runtime/src/errors.lisp'.  The original declares
;;;; `language', `isolation', `resolve' and `run' as `abstract', so an unimplemented
;;;; one is a compile-time obligation there.  Nothing is abstract in a dynamically
;;;; typed language, so the port puts a default method on the base class that
;;;; refuses, and this file names that refusal.  The other three members —
;;;; execution instructions, sandbox mode and timeout — have real defaults and
;;;; never reach it.
;;;;
;;;; PTC-RUNTIME-ERROR and UNIMPLEMENTED-OPERATION-ERROR are the legacy package's,
;;;; imported and re-exported by PACKAGE.LISP: the still-loaded providers and the
;;;; legacy base methods signal that exact family, and a second class under this
;;;; package would be an unrelated type no shared HANDLER-CASE could catch.  What
;;;; stays here is the stand-in the four native base methods reach.

(in-package #:eikonal.harness.native.ptc-runtime)

(defun %unimplemented (runtime operation)
  "Report that RUNTIME implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of runtime))
         :operation operation))
