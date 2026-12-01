;;;; projection-types.lisp --- the pure, client-safe projection vocabulary
;;;;
;;;; Port of `packages/subagent/subagent/src/projection-types.ts'.
;;;;
;;;; Upstream this file is three `type' declarations and one `declare module'
;;;; block, so it has no runtime presence at all.  What survives is the
;;;; vocabulary: the shape of one catalog row, one timing value, and one identity
;;;; value, each spelled as a plist whose keys are written out below.
;;;;
;;;;   catalog entry   (:id "child" :created-at 1234
;;;;                     :mode :one-shot [:label "x"]) or
;;;;                    (:id "child" :created-at 1234 :mode :continuable :label "x")
;;;;                    `mode' is the discriminator, and the label's strength
;;;;                    follows the descriptor schema: a continuable child always
;;;;                    carries one, a one-shot child may omit it.
;;;;   timing value    (:settled-ms 12 [:active (:since 3 :through 9)])
;;;;                    milliseconds accumulated across completed
;;;;                    post-descriptor turns, plus the bounds of the currently
;;;;                    open turn when one has not reached `turn/end'.
;;;;   identity value  (:mode :one-shot [:label "x"] :seq 4) or
;;;;                    (:mode :continuable :label "x" :seq 4)
;;;;                    `seq' is the seq of the folded `subagent/descriptor'
;;;;                    event, which `session-is-own-seq' proves comes from the
;;;;                    child's own log suffix and not a fork seed's replay.
;;;;
;;;; The no-value identity is the serializable `null' sentinel, never NIL: a
;;;; `{ "identity": null }' state survives `JSON.stringify' losslessly where an
;;;; absent member would be dropped and a stale identity would survive on the
;;;; receiving side.  That is the original's own rule, and this port keeps it by
;;;; writing CL:NULL rather than omitting the key.

(in-package #:eikonal.harness.subagent.subagent)

;;; ---------------------------------------------------------------------------
;;; The closed row vocabularies
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +subagent-entry-modes+ '(:one-shot :continuable)
  :test #'equalp
  :documentation "The two child lifecycle modes a catalog row or identity value may name.")

(defun subagent-entry-mode-p (value)
  "Whether VALUE is one of the closed child lifecycle modes."
  (and (member value +subagent-entry-modes+) t))
