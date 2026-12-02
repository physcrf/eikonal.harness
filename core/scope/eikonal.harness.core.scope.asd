(defsystem "eikonal.harness.core.scope"
  :description "Common Lisp port of the harness scoped-context primitive"
  :long-description
  "Port of @deepseek-ai/dsh-scope from TypeScript to Common Lisp.

Mints native host scopes that tag their registrations with an opaque identity,
and builds routing-only event carriers for that identity.  One parent relation
powers both directions of scope nesting: registration views inherit down the
chain, so a child scope sees its ancestors' layers, while event admission
extends up it, so a listener owned by an enclosing scope receives every
descendant scope's events.

The two constructs a JavaScript port has no counterpart for are the WeakMap and
the dispatch receiver.  Identity tables are SBCL weak hash tables with
`:weakness :key', and a carrier is a context derived from the dispatching
context rather than an opaque object standing in for `this', because a Common
Lisp listener has no receiver to filter against — see SCOPE-TARGET."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "index")
                             (:file "store"))))
  :in-order-to ((test-op (test-op "eikonal.harness.core.scope/tests"))))

(defsystem "eikonal.harness.core.scope/tests"
  :description "FiveAM test suite for the scoped-context primitive port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.core.scope"
               "eikonal.harness.native.host" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "scope")
                             (:file "store"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.core.scope/tests '#:run-tests)))
