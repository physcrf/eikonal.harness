;;;; attribution.lisp --- the product identity every provider request carries

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +fork-identity+
  (list :product "fork-agent" :version "9.9.9" :url "https://example.com/fork-agent")
  "A white-label identity exercising every override hook.")

(test the-version-comes-from-the-system-definition
  ;; The number is stated once, in the system definition, so the User-Agent
  ;; cannot drift from it.
  (is (same (asdf:component-version (asdf:find-system "eikonal.harness.native.llm"))
             (app-identity-version +app-identity+))))

(test carries-only-static-public-product-facts
  (is (same "deepseek-harness" (app-identity-product +app-identity+)))
  (is (same "https://github.com/deepseek-ai/deepseek-harness"
             (app-identity-url +app-identity+))))

(test renders-product-version-and-the-url-comment
  (is (same (format nil "deepseek-harness/~a (+https://github.com/deepseek-ai/deepseek-harness)"
                     (app-identity-version +app-identity+))
             (user-agent)))
  (is (same "fork-agent/9.9.9 (+https://example.com/fork-agent)"
             (user-agent +fork-identity+))))

(test maps-an-identity-onto-the-user-agent-header-only
  ;; The provider-neutral baseline is the User-Agent and nothing else.
  (is (same (list :user-agent (user-agent)) (attribution-headers)))
  (is (same (list :user-agent "fork-agent/9.9.9 (+https://example.com/fork-agent)")
             (attribution-headers +fork-identity+))))
