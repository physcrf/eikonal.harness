;;;; suite.lisp --- the suites, their fixtures, and the entry point
;;;;
;;;; The subject is a thin model-facing adapter over the subagent seam, so a case
;;;; either pins the definition the model reads or the exact seam call a route
;;;; makes.  The seam's four operations are replaced through their own function
;;;; cells — the boundary the tool itself reaches for — while the tool registry,
;;;; prompt registry, session-projection registry, and job registry are the real
;;;; ones, because a case asserts what they hold afterwards.

(in-package #:eikonal.harness.native.tool-subagent/tests)

(def-suite tool-suite
  :description "The delegation tool: its configuration, its model-facing definition, its mount lifecycle, and its three execution routes.")

(def-suite model-selection-suite
  :description "Child LLM route resolution: request merging, Session authority, the route preflight, and the durable policy projection.")

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(eval-when (:compile-toplevel :load-toplevel :execute)
  (defun %capability-list (form)
    "The capability list the macro argument FORM denotes, as a literal list.

A macro's keyword argument arrives as the written form, so an explicit
`:capabilities '(:agent-options)' is `(quote (:agent-options))' here while an
omitted one is already the list the default expression produced."
    (if (and (consp form) (eq (car form) 'quote)) (second form) form)))

(defclass test-agent (agent) ()
  (:documentation "A live agent over one session, with the members this module never reads unbound."))

(defstruct tool-fixture
  ctx config provider-name providers start-answer
  start-calls continuable-calls preflights disposed)

(defun test-parent (&key (id "parent") options (ctx (cordis:make-context)))
  "One calling agent named ID, carrying OPTIONS as its Agent options.

CTX is the agent's own scope, which an owned background job's cleanup is attached
through; a fresh context is one no case has to dispose."
  (make-instance 'test-agent :id id :session (session-create id)
                             :options options :ctx ctx))

(defun live-parent (fixture &key (id "parent") options)
  "One calling agent registered in FIXTURE's live registry.

A background job names its owner, and the registry accepts only a live registered
Agent as an owner — so this is the caller every job-owning case uses."
  (let* ((ctx (tool-fixture-ctx fixture))
         (agent (make-instance 'test-agent :id id :session (session-create id)
                                          :options options :ctx ctx)))
    (agent-registry-register (cordis:context-get ctx +agents-service-name+) ctx agent)
    agent))

(defun child-result (&key (text "child answer") (stop-reason :completed)
                          diagnostic diagnostic-p output)
  "One terminal result whose output is TEXT unless OUTPUT states blocks."
  (make-subagent-result
   :output (or output (vector (list :type :text :text text)))
   :stop-reason stop-reason
   :diagnostic diagnostic :diagnostic-p diagnostic-p))

(defun completed-run (fixture &key (run-id "run-1") result)
  "One settled run whose disposal is recorded in FIXTURE."
  (let ((completion (make-job-completion)))
    (job-completion-settle completion (or result (child-result)))
    (make-subagent-run :run-id run-id
                       :result completion
                       :dispose (lambda () (push run-id (tool-fixture-disposed fixture))))))

(defun test-provider (&key (name "spawn")
                           (capabilities '(:agent-options :output-schema
                                           :depth-limit :tool-filter :persona))
                           inherits-parent-context
                           (continuable-capability t))
  "One seam provider named NAME, carrying CAPABILITIES.

CONTINUABLE-CAPABILITY decides whether the provider serves continuable creation,
which is what `backgroundMode: continuable' requires; the starter itself is never
reached in a case that observes the request, because the tool's own start is
replaced."
  (make-subagent-provider
   :name name
   :capabilities capabilities
   :inherits-parent-context inherits-parent-context
   :start (lambda (request) (declare (ignore request)) nil)
   :prepare-continuable (when continuable-capability
                          (lambda (request) (declare (ignore request)) '()))))

(defmacro with-tool-fixture ((fixture &key config
                                        (capabilities '(:agent-options :output-schema
                                                        :depth-limit :tool-filter :persona))
                                        inherits-parent-context
                                        (continuable-capability t)
                                        (provider-name "spawn")
                                        (present t)
                                        (dependencies t)
                                        selection selection-document
                                        jobs)
                             &body body)
  "Run BODY over a context carrying every service the tool reads, a placeholder
subagent runtime, and a provider PRESENT unless the case asks for its absence.

CONFIG defaults to the fixed-route one-provider configuration.  The seam's four
operations are replaced for the duration and restored afterwards; DEPENDENCIES
says whether the shared test kit's services are mounted, which the route preflight
needs (it resolves the LLM service) and a case about that refusal does not.
SELECTION, when stated, is the configuration this system's model-selection service
is mounted with — so a case can drive the model-selection-enabled composition —
and SELECTION-DOCUMENT is the raw user section a stub settings provider serves for
it."
  `(let* ((start-original (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-start))
          (continuable-original
            (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-start-continuable))
          (provider-original
            (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-get-provider))
          (depth-original
            (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-resolve-max-depth))
          (llm-original (symbol-function 'eikonal.harness.native.llm:llm-resolve-call-config))
          (,fixture (make-tool-fixture :ctx (cordis:make-context)
                                       :provider-name ,provider-name
                                       :config (or ,config (list :provider ,provider-name)))))
     (unwind-protect
          (progn
            ,@(when dependencies
                `((mount-agent-loop-test-dependencies (tool-fixture-ctx ,fixture))))
            ,@(when jobs
                ;; The registry serves jobs; TOOL-JOBS is what attaches the
                ;; per-owner controller a registration through an Agent owner
                ;; requires.
                `((eikonal.harness.test-support.jobs-testkit:mount-native-jobs
                   (tool-fixture-ctx ,fixture)
                   (eikonal.harness.native.jobs-local:make-local-job-registry
                    :configuration (list :id-mode "sequential")
                    :agents (eikonal.harness.native.compat:host-service
                             (tool-fixture-ctx ,fixture)
                             eikonal.harness.native.agent:+agents-service-name+)))
                  (cordis:context-plugin
                   (tool-fixture-ctx ,fixture) 'eikonal.harness.native.compat:native-context-plugin
                   (list :services
                         (list (eikonal.harness.native.tool-jobs:make-tool-jobs-service
                                :context (tool-fixture-ctx ,fixture)
                                :services (list
                                           :jobs (eikonal.harness.native.compat:host-service
                                                  (tool-fixture-ctx ,fixture)
                                                  eikonal.harness.native.jobs:+jobs-service-name+)
                                           :prompts (eikonal.harness.native.compat:host-service
                                                     (tool-fixture-ctx ,fixture)
                                                     eikonal.harness.native.system-prompt:+system-prompt-service-name+)
                                           :tools (eikonal.harness.native.compat:host-service
                                                   (tool-fixture-ctx ,fixture)
                                                   eikonal.harness.native.tools:+tool-runtime-service-name+))
                                :configuration nil))
                         :provide nil))))
            ,@(when selection-document
                `((eikonal.harness.test-support.settings-testkit:mount-native-settings
                   (tool-fixture-ctx ,fixture)
                   :document (list +subagent-model-selection-namespace+
                                   ,selection-document)
                   :writable nil)))
            ,@(when selection
                `((mount-native-model-selection-config
                   (tool-fixture-ctx ,fixture)
                   :configuration ,(if (eq selection t) '(list) selection))))
            (cordis:context-provide (tool-fixture-ctx ,fixture) +subagents-service-name+
                                    (list :placeholder t))
            (when ,present
              (setf (tool-fixture-providers ,fixture)
                    (list (test-provider :name ,provider-name
                                         :capabilities ',(%capability-list capabilities)
                                         :inherits-parent-context ,inherits-parent-context
                                         :continuable-capability ,continuable-capability))))
            (setf
             (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-get-provider)
             (lambda (runtime name)
               (declare (ignore runtime))
               (find name (tool-fixture-providers ,fixture)
                     :key #'subagent-provider-name :test #'string=))
             (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-resolve-max-depth)
             (lambda (runtime &optional configured)
               (declare (ignore runtime))
               ;; The seam's own resolution: an explicit limit wins, the
               ;; `provider-managed' marker means no cap, and an omission reads the
               ;; Host setting — one here, so a case can see it reach the request.
               (if (eq configured :provider-managed) nil (or configured 1)))
             (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-start)
             (lambda (runtime name request)
               (declare (ignore runtime))
               (push (list name request) (tool-fixture-start-calls ,fixture))
               (let ((answer (tool-fixture-start-answer ,fixture)))
                 (if answer
                     (funcall answer name request)
                     (completed-run ,fixture))))
             (symbol-function
              'eikonal.harness.native.subagent:subagent-runtime-start-continuable)
             (lambda (runtime spec)
               (declare (ignore runtime))
               (push spec (tool-fixture-continuable-calls ,fixture))
               (list :child-id "child-1" :message-id "message-1"))
             (symbol-function 'eikonal.harness.native.llm:llm-resolve-call-config)
             (lambda (ctx config &optional signal)
               (declare (ignore ctx))
               (push (list config signal) (tool-fixture-preflights ,fixture))
               nil))
            ,@body)
       (setf (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-start) start-original
             (symbol-function
              'eikonal.harness.native.subagent:subagent-runtime-start-continuable)
             continuable-original
             (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-get-provider)
             provider-original
             (symbol-function 'eikonal.harness.native.subagent:subagent-runtime-resolve-max-depth)
             depth-original
             (symbol-function 'eikonal.harness.native.llm:llm-resolve-call-config) llm-original))))

(defmacro with-llm-catalog ((&key providers models model-info) &body body)
  "Run BODY with the LLM discovery operations replaced by a canned catalog.

PROVIDERS, MODELS, and MODEL-INFO are the values the three answer; the LLM service
itself is the one the shared test kit mounted."
  `(let ((providers-original (symbol-function 'eikonal.harness.native.llm:llm-list-providers))
         (models-original (symbol-function 'eikonal.harness.native.llm:llm-list-models))
         (info-original (symbol-function 'eikonal.harness.native.llm:llm-resolve-model-info)))
     (unwind-protect
          (progn
            (setf (symbol-function 'eikonal.harness.native.llm:llm-list-providers)
                  (lambda (ctx) (declare (ignore ctx)) ,providers)
                  (symbol-function 'eikonal.harness.native.llm:llm-list-models)
                  (lambda (ctx provider) (declare (ignore ctx provider)) ,models)
                  (symbol-function 'eikonal.harness.native.llm:llm-resolve-model-info)
                  (lambda (ctx provider model &optional signal)
                    (declare (ignore ctx provider model signal))
                    ,model-info))
            ,@body)
       (setf (symbol-function 'eikonal.harness.native.llm:llm-list-providers) providers-original
             (symbol-function 'eikonal.harness.native.llm:llm-list-models) models-original
             (symbol-function 'eikonal.harness.native.llm:llm-resolve-model-info) info-original))))

(defun test-policy (&rest routes)
  "One captured route policy over ROUTES, each `(provider model)'."
  (list :routes (map 'vector (lambda (route)
                               (make-allowed-model-route (first route) (second route)))
                     routes)))

(defun definition-parameters (definition)
  "DEFINITION's compiled argument object, whose `properties' hold the parameters."
  (json-object-field (json-object-field definition "parameters") "properties"))

(defun parameter-named (definition name)
  "The compiled parameter NAME DEFINITION declares, or NIL."
  (json-object-field (definition-parameters definition) name))

(defun fixture-provider (fixture)
  "The seam provider FIXTURE's configuration names."
  (first (tool-fixture-providers fixture)))

(defun fixture-definition (fixture &key policy)
  "The delegation definition FIXTURE's mounted provider produces."
  (let ((ctx (tool-fixture-ctx fixture)))
    (subagent-tool-definition
     ctx (tool-fixture-config fixture) (fixture-provider fixture)
     :policy policy
     :subagents (cordis:context-get ctx +subagents-service-name+)
     :llm (cordis:context-get ctx 'eikonal.harness.native.llm:llm)
     :jobs (handler-case
               (cordis:context-get ctx eikonal.harness.native.jobs:+jobs-service-name+)
             (error () nil)))))

(defun apply-fixture-tool (fixture &key config session)
  "Install FIXTURE's delegation composition over its mounted services.

The native service takes every collaborator as a constructor argument, so this
composes the bundle from what the fixture mounted instead of letting a plugin
resolve them from the tree."
  (let* ((ctx (tool-fixture-ctx fixture))
         (services (collect-subagent-services ctx)))
    (apply-tool-subagent
     ctx
     (or config (tool-fixture-config fixture))
     :session session
     :tools (eikonal.harness.native.subagent:subagent-services-tool-runtime services)
     :subagents (eikonal.harness.native.compat:host-service ctx +subagents-service-name+)
     :prompts (eikonal.harness.native.subagent:subagent-services-system-prompt services)
     :projections (eikonal.harness.native.subagent:subagent-services-projections services)
     :sessions (eikonal.harness.native.subagent:subagent-services-sessions services)
     :settings (handler-case
                   (eikonal.harness.native.compat:host-service
                    ctx +subagent-model-selection-service-name+)
                 (error () nil))
     :services services)))

(defun execute-tool (fixture arguments &key policy agent signal definition)
  "Run DEFINITION's body with ARGUMENTS from AGENT, as the registry would."
  (funcall (json-object-field (or definition (fixture-definition fixture :policy policy))
                              "execute")
           arguments
           (list :agent (or agent (test-parent)) :signal signal)))

(defun render-tool (definition arguments value)
  "Run DEFINITION's renderer with ARGUMENTS and VALUE, as the registry would."
  (funcall (json-object-field (json-object-field definition "output") "render")
           arguments value))

(defun rendered-text (blocks)
  "The text of the single text block BLOCKS carries."
  (is (= 1 (length blocks)) "one content block")
  (getf (aref blocks 0) :text))

(defun section-text (fixture name)
  "The text the prompt registry assembles for section NAME, or NIL when absent."
  (let* ((registry (cordis:context-get (tool-fixture-ctx fixture)
                                       +system-prompt-service-name+))
         (assembly (system-prompt-assemble registry (tool-fixture-ctx fixture)
                                           (list :scope nil))))
    (loop for section across (getf assembly :sections)
          when (string= name (getf section :name))
            return (getf section :text))))

(defun registered-tool (fixture name)
  "The definition NAME resolves to for the fixture's context, or NIL."
  (tool-runtime-get (cordis:context-get (tool-fixture-ctx fixture)
                                        +tool-runtime-service-name+)
                    name nil))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run both suites and report; signals when anything failed."
  (let* ((results (run '(tool-suite model-selection-suite)))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness subagent delegation tool Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness subagent delegation tool test suite failed."))
    passed))
