;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `index.ts' registers the scoped `present' tool, and `types.ts'
;;;; is type-only — the `PresentedFile' interface and a declaration-merge entry
;;;; adding `deliverables/presented' to the Session event map — so it has no
;;;; second package to make.  INDEX.LISP's header records the fold.
;;;;
;;;; The three service names are imported rather than written with a package
;;;; prefix, because each is the name a context matches a service by and two
;;;; packages spelling one name intern two different symbols: `tools' (the tool
;;;; registry this module registers into), `fs' (the filesystem seam it inspects
;;;; through), and `session-projections' (the registry it reads the open turn's
;;;; boundary from).  The filesystem seam's `fs' name is a string rather than a
;;;; symbol, exactly as EIKONAL.HARNESS.NATIVE.FS registers it, so the string constant is
;;;; imported rather than a second equal string spelled here.
;;;;
;;;; The harness error base is imported for the refusals; CORDIS
;;;; and the JSON model stay qualified in the source files, as the sibling
;;;; service packages keep the first one.

(defpackage #:eikonal.harness.native.tool-present
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-number
    #:schema-object
    #:schema-validate)
  (:import-from #:eikonal.harness.native.llm
                #:define-harness-error
                #:harness.error
                #:harness.error.code
                #:harness.error.message)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:tool-definition-plist
                #:tool-argument-raw)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent-registry-turn-boundary-of
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-append
                #:session-header
                #:session-header-cwd)
  (:import-from #:eikonal.harness.native.fs
                #:+fs-service-name+
                #:+fs-not-found-code+
                #:make-fs-error
                #:fs-info-type
                #:fs-path-info-type
                #:file-system-lstat
                #:file-system-resolve
                #:file-system-stat)
  (:import-from #:eikonal.harness.native.session-projection
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the Cordis plugin
   #:tool-present
   #:apply-tool-present
   #:present-tool-service #:make-present-tool-service
   #:present-tool-service-registry #:present-tool-service-services
   #:present-tool-service-configuration #:present-tool-service-disposers
   #:validate-config

   ;; the plugin's names, inject list, and configuration
   #:+tool-present-name+
   #:+present-tool-name+
   #:+tool-present-inject+
   #:+default-max-files+
   #:+config-schema+

   ;; the tool definition
   #:present-tool-definition

   ;; the refusals this module authors itself
   #:tool-present-error
   #:tool-present-error-code
   #:tool-present-config-error
   #:tool-present-invalid-argument-error
   #:tool-present-aborted-error
   #:tool-present-aborted-error-reason)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-call-id
                #:execution-from-plist
                #:execution-signal
                #:execution-token))
