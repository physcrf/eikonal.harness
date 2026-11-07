;; tools/warning-budget.sexp --- the ratchet for non-fatal project style warnings
;;
;; `tools/check-warnings.lisp' fails when a project WARNING appears.  Style
;; warnings do not fail on their own, but their count may not rise above this
;; number: a change that adds one must fix it or record a deliberate increase.
;; A change that lowers the count should run
;;
;;     HARNESS_WARN_UPDATE=1 tools/check-warnings.sh
;;
;; so the lower number is recorded and cannot drift back up.
(:style 27)
