;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.context.harness-dev-context/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.context.harness-dev-context
                #:+harness-source+
                #:+web-surface+
                #:+harness-source-guidance+
                #:+harness-source-prompt+
                #:+web-surface-guidance+
                #:+web-surface-prompt+
                #:+legacy-source+
                #:+legacy-web-surface+
                #:+admitted-nothing+
                #:legacy-paragraph
                #:fold-legacy-prompt
                #:admitted-value)
  (:export #:run-tests #:dev-context-suite))
