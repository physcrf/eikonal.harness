(defsystem "eikonal.harness.util.time"
  :description "Common Lisp port of the shared instant and calendar vocabulary"
  :long-description
  "Port of @deepseek-ai/dsh-util-time from TypeScript to Common Lisp.

Upstream added this package in 0.2.1-rc.2 to fold the duplicated time parsing of
the Session format, schedules, and the time-context tools into one vocabulary: a
strict RFC 3339 instant parser, the canonical four-digit-year UTC profile that
durable records carry, a local-calendar reader, and IANA zone canonicalization.

Every entry that reads untrusted text answers a discrimination result instead of
signalling, because the library carries no failure vocabulary and each caller maps
a reason onto its own domain code.

Differences from the original:
  Results are plists
    `{ kind: 'accepted', epoch }' is `(:kind :accepted :epoch N)'; a refusal is
    `(:kind :rejected :reason :not-rfc3339)'.  A caller dispatches on the reason
    exactly as the TypeScript caller dispatches on the discriminated union.
  The zone half is not ported
    `canonicalizeTimeZone' resolves through `Intl' and `resolveLocalInstant' through
    `Temporal'; this port has neither, and its one consumer (SCHEDULE) resolves wall
    clock against the process zone in its own module.  The entry points would need a
    time-zone database the port does not carry, so they are left out rather than
    approximated — see CANONICALIZE-TIME-ZONE below for what a caller had."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cl-ppcre")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "instant"))))
  :in-order-to ((test-op (test-op "eikonal.harness.util.time/tests"))))

(defsystem "eikonal.harness.util.time/tests"
  :description "FiveAM test suite for the shared time vocabulary"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.util.time"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.util.time/tests
                          '#:run-tests)))
