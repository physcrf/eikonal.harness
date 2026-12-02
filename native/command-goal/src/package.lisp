;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; single source file: `index.ts' carries the grammar parser, the renderers,
;;;; the executor, and the plugin.  A Common Lisp package has no subpath
;;;; exports, so everything the module publishes is exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the command registry's service name, identity constructor, and
;;;; registration call, the goal service name and the lifecycle members the
;;;; executor drives, the llm seam's user-message builder, the agent seam's
;;;; follow-up call, and the utility seam's closed-union backstop.

(defpackage #:eikonal.harness.native.command-goal
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.commands
                #:+commands-service-name+
                #:command-definition-id
                #:command-runtime-register)
  (:import-from #:eikonal.harness.native.goal
                #:+goal-service-name+
                #:goal-service-clear
                #:goal-service-create
                #:goal-service-edit
                #:goal-service-get
                #:goal-service-pause
                #:goal-service-resume
                #:goal-error)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message)
  (:import-from #:eikonal.harness.native.agent
                #:agent-followup)
  (:import-from #:eikonal.harness.util.values
                #:assert-never)
  (:export
   ;; the module's own names
   #:+command-goal-name+
   #:+command-goal-inject+
   #:+goal-usage+

   ;; the grammar parser and the renderers
   #:parse-goal-command
   #:phase-label
   #:command-hint
   #:render-goal
   #:goal-ref
   #:missing-goal

   ;; the executor and its attachment hand-off
   #:submit-objective-attachments
   #:execute-goal-command

   ;; the plugin entry point and the plugin symbol
   #:register-command-goal
   #:command-goal-service #:make-command-goal-service
   #:command-goal-service-context #:command-goal-service-runtime
   #:command-goal-service-disposer
   #:command-goal

   ;; the refusal this module authors itself
   #:goal-render-invariant-error))
