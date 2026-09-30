;;;; index.lisp --- the exported image/offload projection value
;;;;
;;;; The composed value the package publishes: the `image/offload' interpreter
;;;; built from the definition in `projection.lisp'.  It is the counterpart of
;;;; `projection.ts`'s single exported `imageOffloadProjection', which a reader of
;;;; the fold registers so the event type it interprets is not refused with
;;;; DSH.CORE.SESSION's `projection-required-error'; the split from
;;;; `projection.lisp' keeps the module's headline value at its entry point, as
;;;; DSH.CORE.SESSION's own header records for its `index.ts'.
;;;;
;;;; NOT PORTED: `packages/compaction/compaction-image-offload/src/index.ts'.
;;;; The original's `index.ts' is the Cordis plugin — it registers this projection
;;;; on a session store and mounts one recovery listener on `agent/request-error'
;;;; and another on `compaction/summary-error'.  Each listener reacts to
;;;; `@deepseek-ai/dsh-llm's IMAGE_OFFLOAD_REQUIRED_CODE' and calls
;;;; OFFLOAD-OLDEST-IMAGES; the summary listener also reads
;;;; `@deepseek-ai/dsh-compaction' and `@deepseek-ai/dsh-agent', windows of whose
;;;; seam are not ported yet.  The plugin's exported `name', `inject', and `apply'
;;;; are therefore left behind, and the pure half — the projection and its two
;;;; helpers — is what this system carries.  See the `.asd' long-description.

(in-package #:dsh.compaction.compaction-image-offload)

(defparameter +image-offload-projection+
  (make-message-projection :image/offload #'%project-image-offload)
  "The `image/offload' message projection: validation and reconstruction of one
durable image-selection decision.

A session store registers this so the surface fold interprets `image/offload'
events instead of refusing them; the value is a constant definition, so a session
and a detached fold register the same one and cannot drift.  A DEFPARAMETER rather
than a DEFCONSTANT because Common Lisp compares a redefined constant by EQL and
the list this rebuilds on reload never is.")
