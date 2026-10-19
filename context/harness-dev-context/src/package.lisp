;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.context.harness-dev-context
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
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
   #:admitted-value))
