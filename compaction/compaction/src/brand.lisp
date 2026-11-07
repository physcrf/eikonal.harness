;;;; brand.lisp --- one compaction transaction identity
;;;;
;;;; Port of `compaction/src/brand.ts'.
;;;;
;;;; The original's `CompactionId` is both a type and a constructor that returns
;;;; its argument branded.  `@deepseek-ai/dsh-brand' is recorded as not ported
;;;; throughout this repository — a brand is a compile-time phantom type whose
;;;; runtime counterpart is the same string — so an identity is a plain string
;;;; here and the constructor is an identity function under the same name.

(in-package #:eikonal.harness.compaction.compaction)

(defun compaction-id (id)
  "Brand ID as a compaction identity, answering it unchanged.

The original returns `id as CompactionId'; no validation is performed.  ID is the
opaque transaction identity a backend mints, shared by one
start/summary/checkpoint/end lifecycle."
  id)
