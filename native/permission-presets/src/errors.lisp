;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; The definitions live here now that the legacy anchor has retired; no
;;;; consumer resolves them through another package.
;;;;
;;;; Port of the plain throws in
;;;; `packages/interaction/permission-presets/src/index.ts'.  The original throws
;;;; a `new Error' at each misconfiguration its fail-loud contract names — a table
;;;; entry named `custom' or `auto', a non-confining executor, composition
;;;; defaults that match no preset, a missing permissions projection, an unknown
;;;; preset, a duplicate Auto integration, and a persisted Auto without its live
;;;; integration.  Here each gets a condition class on the module root, so a
;;;; caller catches a type rather than matching a message, and could route on a
;;;; code.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `Error' carries no domain type, so the classes are new information rather
;;;;     than a ported shape.  PERMISSION-PRESETS-ERROR-CODE is the programmatic
;;;;     tag; no caller parses a report.
;;;;
;;;;   The sentence is reproduced verbatim, carried in slots or rebuilt
;;;;     The original interpolates the offending names into its diagnostics and the
;;;;     ported cases assert those substrings, so each family keeps the rendered
;;;;     sentence or rebuilds it from the same slots the original read.

(in-package #:eikonal.harness.native.permission-presets)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition permission-presets-error (error)
  ((code :initarg :code :reader permission-presets-error-code))
  (:documentation
   "Base for every refusal this module authors itself.

CODE is the stable machine-readable tag — `:custom-name-reserved',
`:auto-name-reserved', `:unconfined-executor', `:default-preset-unmatched',
`:projection-missing', `:unknown-preset', `:auto-already-registered',
`:auto-without-integration' — and is what a caller routes on.  The base states no
report: each family renders its own sentence, because each has a different one."))

;;; ---------------------------------------------------------------------------
;;; Configuration refusals
;;; ---------------------------------------------------------------------------

(define-condition custom-preset-name-reserved-error (permission-presets-error)
  ()
  (:default-initargs :code :custom-name-reserved)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: \"custom\" is reserved for the derived not-a-preset state and cannot name a table entry"
                           stream)))
  (:documentation
   "The preset table carried an entry named `custom'.

`custom' is what CURRENT derives when the effective knobs match no preset, so it
can never also be a bundle a user selects."))

(define-condition auto-preset-name-reserved-error (permission-presets-error)
  ()
  (:default-initargs :code :auto-name-reserved)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: \"auto\" is reserved and cannot name a configured preset"
                           stream)))
  (:documentation
   "The preset table carried an entry named `auto'.

`auto' belongs to the live review integration, which publishes one fixed preset
for its own effect lifetime; a configured entry would collide with it."))

(define-condition unconfined-executor-error (permission-presets-error)
  ()
  (:default-initargs :code :unconfined-executor)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: the mounted bash executor does not confine (no sandboxMode) — presets bundle a sandbox mode, so composing this plugin over an unconfined executor is a misconfiguration"
                           stream)))
  (:documentation
   "The mounted shell executor reports no sandbox mode.

Every preset bundles a sandbox mode, so composing this plugin over an executor
that confines nothing would advertise a control that changes no behaviour."))

(define-condition default-preset-unmatched-error (permission-presets-error)
  ()
  (:default-initargs :code :default-preset-unmatched)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: composed sandbox and approval defaults match no preset; configure defaultPreset explicitly"
                           stream)))
  (:documentation
   "The composition defaults match no preset and no explicit default was configured.

`defaultPreset' is inferred from the composed sandbox and approval defaults; when
nothing matches there is no honest default to pin into a new session."))

(define-condition permission-projection-missing-error (permission-presets-error)
  ()
  (:default-initargs :code :projection-missing)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: permissions session projection is not registered"
                           stream)))
  (:documentation
   "The `permissions' projection key is not registered in the projection registry.

The service registers the unit itself, so an absent key means something removed
it or the registry is not the one this service registered into."))

;;; ---------------------------------------------------------------------------
;;; Runtime refusals
;;; ---------------------------------------------------------------------------

(define-condition unknown-preset-error (permission-presets-error)
  ((name :initarg :name :reader unknown-preset-error-name)
   (known :initarg :known :reader unknown-preset-error-known))
  (:default-initargs :code :unknown-preset)
  (:report (lambda (condition stream)
             (format stream "permission: unknown preset \"~a\" (known: ~{~a~^, ~})"
                     (unknown-preset-error-name condition)
                     (unknown-preset-error-known condition))))
  (:documentation
   "A preset name is neither configured nor the currently live `auto'.

NAME is the offending name and KNOWN the advertised names, so the report reads
exactly as the original's does."))

(define-condition auto-preset-already-registered-error (permission-presets-error)
  ()
  (:default-initargs :code :auto-already-registered)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: preset \"auto\" is already registered" stream)))
  (:documentation
   "A second Auto integration tried to register while one was already live.

One live integration owns the `auto` contribution, so a second is a
misconfiguration rather than a replacement."))

(define-condition auto-preset-without-integration-error (permission-presets-error)
  ()
  (:default-initargs :code :auto-without-integration)
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "permission: cannot restore preset \"auto\" without its active integration"
                           stream)))
  (:documentation
   "A session whose durable selection is `auto' was published with no live integration.

The stored identity requires its admission check, which only a live integration
supplies; refusing before publication keeps a session from claiming a preset
nothing can service."))
