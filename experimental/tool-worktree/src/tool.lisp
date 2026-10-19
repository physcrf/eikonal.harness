;;;; tool.lisp --- the create_worktree model tool
;;;;
;;;; Port of `packages/experimental/tool-worktree/src/index.ts': the tool's name,
;;;; description, parameter and output schemas, its render, and the execute path
;;;; that hands the request to the worktree service.
;;;;
;;;; Differences from the original:
;;;;   Creation is a supplied function
;;;;     The original calls `ctx.worktrees.create(agent, args, signal)'; this port
;;;;     has no worktree service, so the tool takes a CREATE function of
;;;;     `(AGENT ARGUMENTS SIGNAL)' answering a plist of `"path"', `"branch"',
;;;;     `"baseCommit"', and `"repositoryRoot"'.  A composition that ports the
;;;;     service wires the two together.
;;;;   The rendered value is JSON text
;;;;     The original renders `JSON.stringify(value)'; the same text here.

(in-package #:eikonal.harness.experimental.tool-worktree)

(defparameter +create-worktree-description+
  (concatenate 'string
               "Create a new Git branch and worktree from a local commit, branch, or tag, "
               "then change this session's working directory to it. Defaults to HEAD and a "
               "generated name. Uncommitted files stay in the source checkout. Existing names "
               "fail. Use working_directory with cd to leave; the checkout and branch remain.")
  "The tool's model-facing description.")

(defun create-worktree-output (value)
  "VALUE as the output the output schema declares.

VALUE is a plist of `\"path\"', `\"branch\"', `\"baseCommit\"', and `\"repositoryRoot\"'."
  (list "path" (json-object-field value "path")
        "branch" (json-object-field value "branch")
        "baseCommit" (json-object-field value "baseCommit")
        "repositoryRoot" (json-object-field value "repositoryRoot")))

(defun make-create-worktree-tool (create)
  "The create_worktree tool definition over CREATE.

CREATE receives `(AGENT ARGUMENTS SIGNAL)' and answers the created checkout."
  (define-tool
    (list :name "create_worktree"
          :description +create-worktree-description+
          :parameters
          (list "name" (list "type" "string"
                             "description" "New branch name, also used as the checkout directory. Omit to generate a unique name.")
                "from" (list "type" "string"
                             "description" "Local commit, branch, or tag to start from. Defaults to HEAD; no fetch is performed."))
          :output (list :schema
                        (list "type" "object" "additionalProperties" nil
                              "properties"
                              (list "path" (list "type" "string" "required" t)
                                    "branch" (list "type" "string" "required" t)
                                    "baseCommit" (list "type" "string" "required" t)
                                    "repositoryRoot" (list "type" "string" "required" t)))
                        :render (lambda (arguments value)
                                  (declare (ignore arguments))
                                  (vector (list :type :text
                                                :text (json-stringify (create-worktree-output value))))))
          :execute
          (lambda (arguments exec)
            (let ((agent (getf exec :agent)))
              (unless agent
                (error "create_worktree requires a calling agent"))
              (create-worktree-output
               (funcall create agent arguments (getf exec :signal)))))
          :present-call (lambda (arguments)
                          (list :card "generic"
                                :title "create_worktree"
                                :kind "execute"
                                :raw-input arguments)))))

(defun create-worktree-tool (create)
  "The registered entry the original's `apply' hands to the tool registry."
  (list :name "create_worktree"
        :definition (make-create-worktree-tool create)))
