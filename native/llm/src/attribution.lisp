;;;; attribution.lisp --- the non-secret product identity every request carries
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/attribution.ts).
;;;;
;;;; Every provider request sends one `User-Agent` naming the product, so
;;;; adapters cannot drift apart.  Every field is a public product fact, safe on
;;;; every request: no secrets, local paths, session ids, prompt text, or
;;;; per-user identifiers belong here, and nothing per-request may influence the
;;;; values.
;;;;
;;;;   identity  (:product "deepseek-harness" :version "1.0.0" :url "https://…")
;;;;   headers   (:user-agent "deepseek-harness/1.0.0 (+https://…)")
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The version comes from the system definition
;;;;     Upstream reads its own `package.json` so the `User-Agent` cannot drift
;;;;     from what is published.  The counterpart here is the ASDF system's
;;;;     `:version`, read through ASDF at load time, which keeps the same
;;;;     property: the number is stated once, in LLM/LLM/EIKONAL.HARNESS.LLM.LLM.ASD.
;;;;     ASDF names the accessor COMPONENT-VERSION rather than SYSTEM-VERSION.
;;;;
;;;;   Headers are a plist
;;;;     `Record<string, string>` is a plist whose keys are the lowercase header
;;;;     names, which is what a caller merges into a provider request.

(in-package #:eikonal.harness.native.llm)

(defun app-identity-product (identity)
  "The `User-Agent` product token IDENTITY carries, lowercase and hyphenated."
  (getf identity :product))

(defun app-identity-version (identity)
  "The product version IDENTITY carries."
  (getf identity :version))

(defun app-identity-url (identity)
  "The repository home URL IDENTITY carries, used as the `User-Agent` comment."
  (getf identity :url))

(alexandria:define-constant +app-identity+ (list :product "deepseek-harness"
        :version (asdf:component-version (asdf:find-system "eikonal.harness.native.llm"))
        :url "https://github.com/deepseek-ai/deepseek-harness")
  :test #'equalp
  :documentation "The harness's own identity, the default every adapter sends.

A deployment needing a white-label identity passes its own to USER-AGENT or
ATTRIBUTION-HEADERS; omission falls back to this default, and nothing can
suppress attribution entirely.")

(defun user-agent (&optional (identity +app-identity+))
  "The standard `User-Agent` value for IDENTITY: `product/version (+url)`.

The parenthesized `+url` comment is the conventional self-identification form of
RFC 9110 section 10.1.5, product followed by comment."
  (format nil "~a/~a (+~a)"
          (app-identity-product identity)
          (app-identity-version identity)
          (app-identity-url identity)))

(defun attribution-headers (&optional (identity +app-identity+))
  "The headers an adapter must send on every provider request.

Header names are lowercase, HTTP field names being case-insensitive on the wire.
IDENTITY defaults to +APP-IDENTITY+, so omission cannot suppress attribution."
  (list :user-agent (user-agent identity)))
