;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port, and the directory mirrors the upstream
;;;; path `packages/boot/plugin-manager`.

(defpackage #:eikonal.harness.boot.plugin-manager
  (:use #:cl)
  (:export
   ;; the localizable management rejection
   #:management-failure #:management-failure-code #:management-code
   ;; reading an install spec
   #:invalid-install-spec-error
   #:invalid-install-spec-error-spec #:invalid-install-spec-error-reason
   ;; errors.lisp --- the refusals this module authors itself
   #:plugin-manager-error #:plugin-manager-error-code
   #:patch-layer-shape-error #:patch-layer-shape-error-file
   #:parse-install-spec
   ;; registry.ts --- the plan one operation asks
   #:+official-npm-registry+ #:+npmmirror-registry+ #:+next-registry-kinds+
   #:parse-registry-url #:normalize-registry #:registry-plan #:attribute-failure
   ;; installed.lisp --- what a spec would add
   #:dependency-spec #:spec-package-name #:known-packages
   #:already-installed-reason
   ;; github-connection.lisp --- the pre-install reachability check
   #:+github-check-environment+ #:github-repository-url #:github-host-p
   #:github-check-target #:github-check-argv
   ;; official-install.lisp --- how an official bundle is offered
   #:+source-package-name+ #:+workspace-root-name+
   #:source-installation-p #:official-bundle-install-target
   #:unsupported-bundle-platform-error
   #:unsupported-bundle-platform-error-platforms #:unsupported-bundle-platform-error-platform
   #:bundle-platform-error #:assert-bundle-platform
   ;; install-registry.lisp --- the install requests one manager owns
   #:+install-phases+
   #:install-registry #:make-install-registry
   #:register-install #:install-control-for #:install-control-phase
   #:set-install-phase #:wait-for-install #:record-install-result #:cancel-install
   ;; removal.lisp --- whether a bundle may be removed now
   #:+removal-refusals+ #:removal-refusal
   ;; classifying a failed package run
   #:install-failure-kind #:classify-install-failure
   ;; the profile patch layer
   #:write-plugin-enabled
   ;; package arguments
   #:anchor-path-spec   #:plugin-command-error
   #:plugin-command-error-message
   #:plugin-command-name
   #:parse-plugin-command
   #:run-plugin-command
   #:+plugin-commands+
   #:+plugin-package-manager+
   #:plugin-run-spec
   #:plugin-command-runner
   #:plugin-pnpm-arguments
   #:make-plugin-command-deps
   #:plugin-command-line
   #:plugin-outcome-text
))
