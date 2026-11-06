;;;; index.lisp --- the model tool that creates and enters a worktree
;;;;
;;;; Port of `packages/experimental/tool-worktree/src/index.ts'.
;;;;
;;;; `create_worktree` creates a new Git branch and checkout from a local commit,
;;;; branch, or tag and then changes the Session's working directory to it.  The
;;;; worktree runtime owns the Git work; this tool is the model-facing contract
;;;; around it: the same name, description, parameters, and output schema.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `name', `inject', and `apply' are one CORDIS:DEFPLUGIN here.
;;;;   The value keeps its wire names
;;;;     `CreatedWorktree''s members are `path', `branch', `baseCommit', and
;;;;     `repositoryRoot'; a value schema's property names are strings, so the
;;;;     value this tool answers uses those same string keys.
;;;;   The service is reached through a generic
;;;;     `ctx.worktrees.create(agent, request, signal)' is
;;;;     WORKTREE-SERVICE-CREATE, so this tool does not depend on how the service
;;;;     obtains its subprocess, sandbox, or filesystem seams.

(in-package #:eikonal.harness.experimental.tool-worktree)

(defparameter +tool-worktree-name+ "tool-worktree"
  "The plugin's registered name.

A parameter rather than a constant: a string constant cannot be reloaded when a
fasl builds a fresh string.")

(defparameter +tool-worktree-inject+
  (list +tool-runtime-service-name+ +worktrees-service-name+)
  "The services this tool reads: the tool registry and the worktree runtime.")

(defparameter +create-worktree-description+
  "Create a new Git branch and worktree from a local commit, branch, or tag, then change this session's working directory to it. Defaults to HEAD and a generated name. Uncommitted files stay in the source checkout. Existing names fail. Use working_directory with cd to leave; the checkout and branch remain."
  "The model-facing description, verbatim from the original.")

(defun %field (object name)
  "NAME's value in OBJECT, or NIL.  NAME is a wire field name, a string."
  (nth-value 0 (json-object-field object name)))

(defun %stated-p (object name)
  (nth-value 1 (json-object-field object name)))

(defun build-create-worktree-tool (ctx)
  "The registry-ready `create_worktree' tool bound to CTX."
  (define-tool
    (list :name "create_worktree"
          :description +create-worktree-description+
          :parameters
          (list "name"
                (list "type" "string"
                      "description" "New branch name, also used as the checkout directory. Omit to generate a unique name.")
                "from"
                (list "type" "string"
                      "description" "Local commit, branch, or tag to start from. Defaults to HEAD; no fetch is performed."))
          :output
          (list :schema
                (list "type" "object"
                      "additionalProperties" nil
                      "properties"
                      (list "path" (list "type" "string" "required" t)
                            "branch" (list "type" "string" "required" t)
                            "baseCommit" (list "type" "string" "required" t)
                            "repositoryRoot" (list "type" "string" "required" t)))
                :render (lambda (args value)
                          (declare (ignore args))
                          (vector (list :type :text
                                        :text (json-stringify value)))))
          :execute
          (lambda (args exec)
            (let ((agent (getf exec :agent)))
              (unless agent
                (error "create_worktree requires a calling agent"))
              (let ((request (append (when (%stated-p args "name")
                                       (list :name (%field args "name")))
                                     (when (%stated-p args "from")
                                       (list :from (%field args "from"))))))
                (worktree-service-create
                 (cordis:context-get (cordis:context-root ctx) +worktrees-service-name+)
                 agent request :signal (getf exec :signal)))))
          :present-call
          (lambda (args)
            (declare (ignore args))
            (list :card "generic" :title "create_worktree" :raw-input args)))))

(cordis:defplugin-class tool-worktree () ()
  :inject +tool-worktree-inject+)

(defmethod cordis:activate ((plugin tool-worktree) scope)
  "Register `create_worktree' for model and PTC callers."
  (declare (ignore scope))
  (let ((ctx (cordis:lifecycle-plugin-ctx plugin)))
    (tool-runtime-register
     (cordis:context-get ctx +tool-runtime-service-name+) ctx
     (build-create-worktree-tool ctx))
    nil))
