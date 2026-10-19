;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; A host plane with one tool and an optional PTC runtime, a scope minted the
;;;; way a preset subtree mints one, and the row mounted under it.  The runtime
;;;; stand-in never runs anything: presentation reads a runtime's language and
;;;; nothing else, because nothing here dispatches a program.

(in-package #:eikonal.harness.core.agent-tool-presentation/tests)

(def-suite presentation-suite
  :description "The agent-plane presentation selector: a row declares, for its own scope, which form of its tools the model sees.")

(in-suite presentation-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun contains (needle haystack)
  "Whether NEEDLE appears in HAYSTACK."
  (and haystack (search needle haystack) t))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------
;;; Cordis records a startup failure on the fiber instead of signalling out of
;;; the load, so a case that means to observe the failure calls FIBER-AWAIT,
;;; which rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (context-get ctx +tool-runtime-service-name+))

(defun an-agent (id)
  "One live agent keyed ID, usable as a scope key.

The original is a plain `{ id }' object cast to an Agent; an interface is a class
here, so the key is an instance of it.  No session is read by a presentation, so
a detached one stands in."
  (make-instance 'agent :id id :session (session-create id) :inbox nil :ctx nil))

(defun echo-tool ()
  "The upstream `echoTool' fixture: one required text parameter, one text block."
  (define-tool
    (list :name "echo"
          :description "Echo tool."
          :parameters (list "value" (list "type" "string" "required" t))
          :output (list :schema (list "type" "string")
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (vector (list :type :text :text value))))
          :execute (lambda (args exec)
                     (declare (ignore exec))
                     (json-object-field args "value")))))

;;; ---------------------------------------------------------------------------
;;; The PTC runtime stand-in
;;; ---------------------------------------------------------------------------
;;; No backend is ported, so a case that wants a PTC-mode assembly supplies its
;;; own runtime: the seam is a class with two abstract methods, and presentation
;;; reads only LANGUAGE, to pick the SDK renderer.

(cordis:defservice stub-presentation-runtime (ptc-runtime) ()
  :provide +ptc-runtime-service-name+
  :documentation
  "A PTC runtime that never runs anything: presentation never dispatches.")

(defmethod ptc-runtime-language ((runtime stub-presentation-runtime))
  "The language this stand-in reports, whose SDK renderer the section uses."
  (declare (ignore runtime))
  "typescript")

(defmethod ptc-runtime-isolation ((runtime stub-presentation-runtime))
  "The substrate descriptor, which nothing here reads."
  (declare (ignore runtime))
  "stub")

(defmethod ptc-runtime-resolve ((runtime stub-presentation-runtime) request)
  "The spec a run would take, which is the request unchanged."
  (declare (ignore runtime))
  request)

(defmethod ptc-runtime-run ((runtime stub-presentation-runtime) spec)
  "An empty run outcome, which nothing here reaches."
  (declare (ignore runtime spec))
  (list :logs (vector)))

(defun host (&key (runtime t))
  "A host plane with the prompt registry, the tool registry, and one tool.

A PTC runtime is mounted unless a case says otherwise, because most cases are
about a deployment that composes one and can therefore serve a code mode."
  (let ((ctx (make-context)))
    (load-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
    (load-plugin ctx 'tool-runtime '())
    (when runtime (load-plugin ctx 'stub-presentation-runtime))
    (tool-runtime-register (registry-of ctx) ctx (echo-tool))
    ctx))

(defun mount-row (ctx config &optional (id "agent"))
  "Mount the presentation row under one agent's scope, as a preset subtree does.

A scope is minted under a plugin that injects the two services a scope holder
reaches, which is the role an agent loop's own inject list plays in production.
Answers the agent, the scope-minting fiber, the row's fiber, and the inner
context."
  (let ((agent (an-agent id))
        (inner nil))
    (let ((fiber (context-inject
                  ctx (list +tool-runtime-service-name+ +system-prompt-service-name+)
                  (lambda (host-ctx host-config)
                    (declare (ignore host-config))
                    (setf inner (scope-ctx (create-scope host-ctx agent)))))))
      (when (eq :failed (fiber-state fiber)) (fiber-await fiber))
      (let ((row (context-plugin inner 'tool-presentation config)))
        (when (eq :failed (fiber-state row)) (fiber-await row))
        (list :agent agent :fiber fiber :row row :inner inner :ctx ctx)))))

;;; ---------------------------------------------------------------------------
;;; Reading an assembly
;;; ---------------------------------------------------------------------------

(defun assembly (ctx &optional scope)
  "The prompt assembly CTX's registry renders for SCOPE, or for the global view."
  (system-prompt-assemble
   (context-get ctx +system-prompt-service-name+)
   ctx (if scope (list :scope scope) '())))

(defun assembly-tool-names (ctx &optional scope)
  "The model-facing tool names one assembly presents, in the order they are listed."
  (map 'list (lambda (schema) (getf schema :name)) (getf (assembly ctx scope) :tools)))

(defun section-text (ctx name &optional scope)
  "The text of the assembly section NAME, or NIL when it is not present."
  (let ((section (find name (getf (assembly ctx scope) :sections)
                       :key (lambda (entry) (getf entry :name)) :test #'equal)))
    (and section (getf section :text))))

(defun provided-service (fiber name)
  "The service NAME a fiber's context reaches, or NIL when nothing provides it.

`reflect-get' reads the reflection store a sibling plugin's provision lives in,
which is the counterpart of the original's `ctx.get'."
  (let ((ctx (fiber-ctx fiber)))
    (reflect-get (context-reflect ctx) ctx name)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'presentation-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness agent-tool-presentation Common Lisp port~%" passed)
    (unless passed
      (error "The harness agent-tool-presentation test suite failed."))
    passed))