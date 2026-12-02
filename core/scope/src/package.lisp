;;;; package.lisp --- package definition
;;;;
;;;; Everything the module's two files publish is exported, because both halves
;;;; are the module's API: the identity and routing functions in INDEX are what
;;;; a caller mints scopes and dispatches through, and the layer store in STORE
;;;; is what a scope-aware registry builds its own tables from.
;;;;
;;;; SCOPE-BASE-ADMITS-P is exported so a caller can teach SCOPE-TARGET about a
;;;; subject type the port does not know, which is the seam the original gets
;;;; from reading a symbol-keyed filter property off the receiver object.

(defpackage #:eikonal.harness.core.scope
  (:use #:cl #:eikonal.harness.native.host)
  (:export
   ;; scope identity and the parent chain
   #:scope-of
   #:bind-scope-parent #:scope-parent-of #:scope-chain-of
   ;; minting
   #:scope #:scope-ctx #:scope-fiber
   #:create-scope #:scope-raw-dispose #:scope-dispose
   ;; routing
   #:scope-target #:scope-base-admits-p #:is-scope-carrier #:carrier-key-of
   ;; layer storage
   #:layer-empty-p
   #:named-entries #:make-named-entries #:named-entries-duplicate-error
   #:named-entries-insert #:named-entries-get #:named-entries-has
   #:named-entries-keys #:named-entries-entries #:named-entries-values
   #:named-entries-empty-p
   #:anonymous-entries #:make-anonymous-entries
   #:anonymous-entries-append #:anonymous-entries-values
   #:anonymous-entries-empty-p
   #:scoped-layers #:make-scoped-layers
   #:scoped-layers-global #:scoped-layers-scoped
   #:scoped-layers-peek #:scoped-layers-chain-layers
   #:scoped-layers-merge #:scoped-layers-effect
   ;; refusals this module authors itself
   #:scope-error #:scope-error-code
   #:scope-cycle-error
   #:scope-already-bound-error))
