;;;; message-projections.lisp --- the installed interpretation definitions
;;;;
;;;; Port of packages/session/session-format-catalog/src/message-projections.ts,
;;;; whose whole body is `export const currentSessionMessageProjections =
;;;; [imageOffloadProjection]'.  A detached current-format replay must interpret
;;;; the plugin-owned events whose model-visible effect no reader can reconstruct
;;;; without the owning plugin's interpreter, and `image/offload' is the one such
;;;; event a first-party build owns; the value is the list of interpreters a
;;;; restore registers.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The value is a general vector and its name carries the constant markers
;;;;     A JavaScript array is a general vector here.  The name is the kebab
;;;;     spelling of `currentSessionMessageProjections' with the `+…+' a
;;;;     DEFPARAMETER constant is spelled with throughout this port, the reading
;;;;     EIKONAL.HARNESS.COMPACTION.COMPACTION-IMAGE-OFFLOAD records for its
;;;;     `+image-offload-projection+'.

(in-package #:eikonal.harness.session.session-format-catalog)

(alexandria:define-constant +current-session-message-projections+ (vector +image-offload-projection+)
  :test #'equalp
  :documentation "The first-party message interpreters an installed current replay registers.

A session store registers these so the surface fold interprets their event types
instead of refusing them; recovery listeners are mounted separately by the plugin
that owns each one.  The value is a constant definition, so a restore and a
detached fold register the same definitions and cannot drift.")
