;;;; testing.lisp --- canonical tool-definition fixtures for repository tests
;;;;
;;;; Port of @deepseek-ai/dsh-tools/testing (src/testing.ts).  One factory builds a
;;;; tool whose canonical value IS its rendered content array, which is what lets a
;;;; registry test assert on a result's content without inventing a domain DTO for
;;;; every fixture.  Product tools declare their own output contract instead.
;;;;
;;;; Difference from the original: the options arrive as a plist, so the one member
;;;; the fixture overrides is removed rather than shadowed.  The original spreads
;;;; `...options' and then names `output' and `execute' after it, so its `const S'
;;;; argument inference is what keeps a caller from passing them at all; a plist
;;;; read by GETF answers the FIRST occurrence of a key, so the override has to be
;;;; a removal.

(in-package #:eikonal.harness.native.tools)

(alexandria:define-constant +content-value-spec+ (list "type" "array" "items" (list "type" "json"))
  :test #'equalp
  :documentation "The fixture's canonical output schema: an array of unconstrained JSON.

The blocks a fixture returns ARE the value it declares, so the array's items are
the author-only `json' node rather than a narrowed block schema.")

(defun %fixture-options (options)
  "OPTIONS without the `:EXECUTE' member, which the fixture supplies itself."
  (loop for (name value) on options by #'cddr
        unless (eq name :execute)
          append (list name value)))

(defun define-content-tool-fixture (options)
  "Define a test fixture whose content blocks are its canonical JSON value.

OPTIONS is one tool definition's own plist of `:NAME', `:DESCRIPTION',
`:PARAMETERS', and the optional callbacks and budgets, plus the content-producing
`:EXECUTE'.  The answer is a registry-ready tool with an explicit JSON-array
output contract and a render projection that hands the value back unchanged."
  (let ((execute (getf options :execute)))
    (define-tool
     (append (%fixture-options options)
             (list :output (list :schema +content-value-spec+
                                 :render (lambda (args value)
                                           (declare (ignore args))
                                           value))
                   :execute (lambda (args exec) (funcall execute args exec)))))))
