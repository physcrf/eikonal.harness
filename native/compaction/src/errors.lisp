;;;; errors.lisp --- the refusal family, re-exported rather than re-authored
;;;;
;;;; Port of the refusal sites of `compaction/src' (index.ts and tool-pairing.ts).
;;;; Every condition lives in EIKONAL.HARNESS.COMPACTION.COMPACTION and is imported
;;;; into this package's namespace, because the legacy providers still signal
;;;; them: BASIC-COMPACTION-ENGINE throws MANUAL-COMPACTION-ERROR, the
;;;; tool-pairing fold of a legacy instance throws TOOL-PAIRING-ERROR, and both
;;;; are values a native consumer must be able to catch.  Two packages spelling
;;;; the same condition would be two classes, and a handler around one would miss
;;;; the other.
;;;;
;;;; The names are therefore imported in PACKAGE.LISP and exported unchanged; no
;;;; condition class is defined here.  The source's five refusal sites keep the
;;;; same class, the same `code' slots, and the same reports:
;;;;
;;;;   COMPACTION-ERROR                 the seam's own base, with a stable CODE
;;;;   UNIMPLEMENTED-OPERATION-ERROR    one abstract engine member owes nothing
;;;;   ABSTRACT-COMPACTION-ENGINE-ERROR the abstract seam was mounted as a row
;;;;   TOOL-PAIRING-ERROR               one corrupt surface the fold refuses
;;;;   MANUAL-COMPACTION-ERROR          one classified manual-compaction failure

(in-package #:eikonal.harness.native.compaction)
