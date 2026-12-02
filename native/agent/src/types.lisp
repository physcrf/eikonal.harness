;;;; types.lisp --- the agent route vocabulary, re-authored on the shared classes
;;;;
;;;; Port of packages/core/agent/src/types.ts and src/runtime-types.ts.  The
;;;; interfaces, their accessors, and their generic functions are imported from
;;;; EIKONAL.HARNESS.CORE.AGENT and re-exported, because a backend in another
;;;; package (EIKONAL.HARNESS.CORE.AGENT-LOOP) implements the same generic
;;;; functions and a native consumer has to reach those methods.  What this file
;;;; adds is the small value-shape surface that is plain functions: one agent's
;;;; provider route.
;;;;
;;;; The value shapes, with the keys this port spells them with:
;;;;
;;;;   agent options    (:provider "p" :model "m" [:reasoning-effort "high"]
;;;;                     [:max-tokens 8192])
;;;;                    The reasoning effort is the adapter-owned string the
;;;;                    original brands; a brand is an identity cast and is not
;;;;                    ported, so it stays the string.
;;;;   cancel options   (:keep-inbox t) — the key is stated only when the caller
;;;;                    wants queued work preserved.
;;;;   pre-step decision  (:kind :reject) or (:kind :enter :messages #(…)
;;;;                    [:starts-request-series t])
;;;;   request error action  (:kind :retry) or NIL for "the failure is terminal"
;;;;   inbox state      (:next-turn #(…) :next-step #(…)), the complete pending
;;;;                    value reconstructed from durable splices.
;;;;   turn boundaries  (:open-turn-start-seq N :last-step-start-seq N
;;;;                    :last-step-boundary (:kind :start|:end :seq N) :last-turn N)
;;;;   stream frame     (:type :start|:chunk|:end …) — one process-local assistant
;;;;                    streaming publication.

(in-package #:eikonal.harness.native.agent)

(defun make-agent-options (&key provider model reasoning-effort max-tokens)
  "Build one agent's provider route and model.

Every member is optional: an absent PROVIDER or MODEL leaves the route to the
adapter's default, and an absent REASONING-EFFORT restores the selected model's
provider default rather than inheriting a previous choice."
  (append (when provider (list :provider provider))
          (when model (list :model model))
          (when reasoning-effort (list :reasoning-effort reasoning-effort))
          (when max-tokens (list :max-tokens max-tokens))))

(defun agent-options-provider (options)
  "The provider route OPTIONS names, or NIL for the adapter's default."
  (getf options :provider))

(defun agent-options-model (options)
  "The model id OPTIONS names, or NIL for the adapter's default."
  (getf options :model))

(defun agent-options-reasoning-effort (options)
  "The adapter-owned reasoning effort OPTIONS names, or NIL for provider default."
  (getf options :reasoning-effort))

(defun agent-options-max-tokens (options)
  "The maximum output tokens per request OPTIONS names, or NIL for the default."
  (getf options :max-tokens))
