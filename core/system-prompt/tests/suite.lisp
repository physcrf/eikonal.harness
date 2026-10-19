;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:eikonal.harness.core.system-prompt/tests)

(def-suite system-prompt-suite
  :description "Ordered prompt sections, runtime context, tool schemas, and variables.")

(in-suite system-prompt-suite)

;;; ---------------------------------------------------------------------------
;;; The built-ins and the allocated placements
;;; ---------------------------------------------------------------------------

(defparameter +identity+ "You are an AI agent powered by DeepSeek Harness."
  "The text of the section the registry registers for itself.")

(defparameter +built-in+
  (list "harness:identity" +persona-prefix-section+ +persona-suffix-section+)
  "Every assembly carries the plugin's own sections.

A test about registry MECHANICS strips them with CONTRIBUTED to stay focused on
its own sections; the built-ins' behavior has its own cases.")

(defparameter +section-order-names+
  '(:harness-identity :deployment-persona-prefix
    :plan-policy :team-policy :ptc-only :file-reference :tool-bash
    :tool-pwsh :tool-read :tool-write :tool-edit :tool-glob
    :tool-grep :tool-jobs :tool-pty :tool-web-search :tool-web-fetch
    :tool-lsp :tool-session-query :tool-goal :tool-cordis :tool-workflow
    :tool-ralph :tool-subagent :tool-report :tool-computer-use :mcp-servers
    :tools-sdk :deliverable-file-references :structured-output
    :harness-source :web-surface :deployment-persona-suffix)
  "Every allocated prompt-section placement, in ascending order.

The original's spec lists all but `TOOL_COMPUTER_USE' and `MCP_SERVERS'; this list
is complete, because the placement table is what it checks and both entries are
part of it.")

(defparameter +context-order-names+
  '(:sandbox-policy :approval-policy :subagent-delegation)
  "Every allocated runtime-context placement.")

(defun order-name (placement)
  "PLACEMENT's name as the original spells it.

The original uses one string for both the placement and the section name — a
section registered at `TOOL_BASH' is named `\"TOOL_BASH\"' — so a test that
registers one section per placement needs the original's spelling back from this
port's keyword."
  (substitute #\_ #\- (string-upcase (symbol-name placement))))

(defparameter +reusable-section-orders+
  (remove-if (lambda (placement)
               (member placement '(:harness-identity :deployment-persona-prefix
                                   :harness-source :web-surface
                                   :deployment-persona-suffix)))
             +section-order-names+)
  "The placements whose instructions are reusable across local environments.

The four that name a local path, an endpoint, or the deployment's own persona are
left out, because those are exactly the instructions that differ per machine.")

;;; ---------------------------------------------------------------------------
;;; Reading an assembly
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a tool list or a section
list would never match a literal one; EQUALP would, but it is case-insensitive on
strings, which would let a model-facing text of the wrong case pass.  This
compares vectors element-wise and conses pairwise, in order, and falls back to
EQUAL."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun joined (&rest texts)
  "TEXTS joined with blank lines, which is what the prompt is."
  (format nil "~{~a~^~%~%~}" texts))

(defun substitute-string (text old new)
  "TEXT with its first occurrence of OLD replaced by NEW."
  (let ((position (search old text)))
    (concatenate 'string (subseq text 0 position) new (subseq text (+ position (length old))))))

(defparameter +snapshot-prefix+
  (concatenate 'string
               "Current runtime context. "
               "This snapshot supersedes earlier runtime-context snapshots."
               (string #\Newline) (string #\Newline))
  "The sentence every runtime-context snapshot opens with, pinned literally
because it is model-facing text.")

(defparameter +non-finite+
  sb-ext:single-float-positive-infinity
  "A number that is not finite, for the order checks.

The original's case uses `NaN'; SBCL signals on the arithmetic that would build
one, so the infinity stands in.  Both are non-finite, which is the whole of what
the order check asks, and neither is an integer.")

(defun section-records (assembly)
  "ASSEMBLY's section records, as a list."
  (coerce (getf assembly :sections) 'list))

(defun context-records (assembly)
  "ASSEMBLY's context records, as a list."
  (coerce (getf assembly :contexts) 'list))

(defun tool-records (assembly)
  "ASSEMBLY's tool schemas, as a list."
  (coerce (getf assembly :tools) 'list))

(defun section-names (assembly)
  "The names of ASSEMBLY's sections, in order."
  (mapcar (lambda (section) (getf section :name)) (section-records assembly)))

(defun section-texts (assembly)
  "The resolved texts of ASSEMBLY's sections, in order."
  (mapcar (lambda (section) (getf section :text)) (section-records assembly)))

(defun tool-names (assembly)
  "The names of ASSEMBLY's tools, in order."
  (mapcar (lambda (tool) (getf tool :name)) (tool-records assembly)))

(defun contributed (assembly)
  "ASSEMBLY's sections without the plugin's own built-ins."
  (remove-if (lambda (section) (member (getf section :name) +built-in+ :test #'equal))
             (section-records assembly)))

(defun variable-value (assembly name)
  "The value ASSEMBLY records for the variable NAME, or NIL.

A variable name is a lowercase identifier and a keyword is the port's spelling for
one, so the caller writes the name it registered and this interns it."
  (getf (getf assembly :variables) (intern (string-upcase name) :keyword)))

(defun variable-names (assembly)
  "The names ASSEMBLY's variables are registered under, in order."
  (loop for (key) on (getf assembly :variables) by #'cddr
        collect (string-downcase (symbol-name key))))

;;; ---------------------------------------------------------------------------
;;; Driving a registry
;;; ---------------------------------------------------------------------------

(defun registry-of (ctx)
  "The prompt registry mounted on CTX."
  (context-get ctx +system-prompt-service-name+))

(defun mount (&optional (config '()))
  "Mount the registry on a fresh context with CONFIG.
Answers (VALUES CTX REGISTRY)."
  (let ((ctx (make-context)))
    (load-plugin ctx 'system-prompt config)
    (values ctx (registry-of ctx))))

(defun load-plugin (ctx plugin config)
  "Mount PLUGIN with CONFIG under CTX, signalling the error its fiber recorded.

A plugin body that signals marks its fiber failed and keeps the condition there
rather than throwing it, which is the framework's behavior; a caller that wants a
failed load to fail loudly re-signals what the fiber kept."
  (let ((fiber (context-plugin ctx plugin config)))
    (when (eq :failed (cordis:fiber-state fiber))
      (error (cordis:fiber-error fiber)))
    fiber))

(defun assembled (ctx &optional context)
  "Assemble through CTX's registry with CONTEXT."
  (system-prompt-assemble (registry-of ctx) ctx context))

(defun add-section (ctx section)
  "Register SECTION through CTX's registry, in CTX's scope."
  (system-prompt-section (registry-of ctx) ctx section))

(defun add-context (ctx context)
  "Register CONTEXT through CTX's registry, in CTX's scope."
  (system-prompt-context (registry-of ctx) ctx context))

(defun add-tools (ctx provider)
  "Register the tool PROVIDER through CTX's registry, in CTX's scope."
  (system-prompt-tools (registry-of ctx) ctx provider))

(defun add-variable (ctx name provider)
  "Register the prompt variable NAME through CTX's registry, in CTX's scope."
  (system-prompt-variable (registry-of ctx) ctx name provider))

(defun suppress-context (ctx)
  "Suppress runtime context for CTX's scope."
  (system-prompt-suppress-runtime-context (registry-of ctx) ctx))

(defun tool (name &optional (description name))
  "One tool schema named NAME, as a provider answers it."
  (list :name name
        :description description
        :parameters (list :type :object :properties +empty-object+)))

(defun schema (name)
  "One tool schema named NAME, with the description the scoped cases use."
  (tool name (format nil "tool ~a" name)))

(defun tool-provider (&rest schemas)
  "A tool provider contributing SCHEMAS."
  (let ((schemas (coerce schemas 'vector)))
    (lambda (context)
      (declare (ignore context))
      (list :schemas schemas))))

;;; ---------------------------------------------------------------------------
;;; Scopes
;;; ---------------------------------------------------------------------------

(defun mint-scope (ctx name)
  "Mint a scope under CTX, the way the original's helper mounts one.

The minting plugin declares the registry as a dependency, because a scoped
context resolves services through the MINTING plugin's dependency chain: a
sibling plugin's service is not visible from a child of the root."
  (let ((scope nil))
    (context-inject ctx (list +system-prompt-service-name+)
                    (lambda (inner config)
                      (declare (ignore config))
                      (setf scope (create-scope inner name))))
    scope))

(defun scope-key-of (scope)
  "The key SCOPE was minted with.

SCOPE-OF never answers NIL for a context the scope itself minted."
  (scope-of (scope-ctx scope)))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The original matches its failures by message, because most of them are plain
Errors with no class to match; the same report is what this port can match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'system-prompt-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness system prompt Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness system prompt test suite failed."))
    passed))
