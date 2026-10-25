(defsystem "eikonal.harness.util.plugin-detail"
  :description "Common Lisp port of the plugin detail document reader"
  :long-description
  "Port of @deepseek-ai/dsh-plugin-detail from TypeScript to Common Lisp.

Upstream added this package in 0.2.1-rc.2: the Markdown detail documents that
bundle and market entry pages show, chosen from a package's locale `meta.detail`
or its README, with the images beside a document.  It is state-free by design —
every source is a reader a Host route instantiates per request — because the
documents come from local package directories and from published npm versions on
public file CDNs.

Differences from the original:
  Files answer octets, not text
    A detail document and the images beside it come from the same reader, so
    DETAIL-FILES-READ answers a UTF-8 octet vector and MARKDOWN-OF decodes it.  The
    original carries `Uint8Array` throughout for the same reason.
  The response is a plist
    There is no `Response` object in this port; DETAIL-IMAGE-RESPONSE answers
    `(:status … :headers … :body …)`, which is what the port's HTTP seams already
    speak.
  Abort is a signal object
    `AbortSignal` becomes an optional ABORT-SIGNAL the caller passes down; a
    NIL signal simply means no cancellation."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("quri"
               "eikonal.harness.util.json"
               "eikonal.harness.util.http"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "files")
                             (:file "document")
                             (:file "response"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.plugin-detail/tests"))))

(defsystem "eikonal.harness.util.plugin-detail/tests"
  :description "FiveAM test suite for the plugin detail document reader"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.plugin-detail"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.plugin-detail/tests
                          '#:run-tests)))
