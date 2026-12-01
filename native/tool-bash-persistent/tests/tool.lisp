;;;; tool.lisp --- the tool definition, its two refusals, and the native service
;;;;
;;;; The upstream spec drives the tool through the framework's dispatcher.  What
;;;; matters for the port is asserted here instead: the definition the registry
;;;; receives (name, description, parameters, the render projection, and the
;;;; pending-state presenter), the two things the body refuses, and that the native
;;;; service registers exactly one `bash' tool and withdraws it on deactivation.

(in-package #:eikonal.harness.native.tool-bash-persistent/tests)

(in-suite tool-bash-persistent-suite)

(defun schema-names (registry)
  "The registered tool names, oldest first."
  (loop for schema across (tool-runtime-schemas registry)
        collect (getf schema :name)))

(defun definition-for (ctx &optional config)
  "A `bash' definition over a fresh shell table on CTX."
  (let ((config (or config (resolved))))
    (bash-tool-definition (make-persistent-shells (terminals ctx) config)
                          config)))

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(test the-definition-names-the-tool-and-describes-its-one-parameter
  (let* ((ctx (boot-deployment :tools nil))
         (definition (definition-for ctx)))
    (is (equal +tool-name+ (json-object-field definition "name")))
    (is (string= (getf (resolved) :description)
                 (json-object-field definition "description")))
    (let ((parameters (json-object-field definition "parameters")))
      (is (equal "object" (json-object-field parameters "type")))
      (let ((command (json-object-field (json-object-field parameters "properties")
                                        "command")))
        (is (equal "string" (json-object-field command "type")))
        (is (not (null (json-object-field command "description")))))
      (is (equal '("command")
                 (coerce (json-object-field parameters "required") 'list))))))

(test the-definition-carries-a-description-a-deployment-overrides
  (let* ((ctx (boot-deployment :tools nil))
         (config (resolved :description "a deployment's own words"))
         (definition (definition-for ctx config)))
    (is (string= "a deployment's own words"
                 (json-object-field definition "description")))))

(test the-render-projection-hands-the-value-back-as-one-text-block
  (let* ((ctx (boot-deployment :tools nil))
         (definition (definition-for ctx))
         (render (json-object-field (json-object-field definition "output") "render"))
         (blocks (funcall render (list "command" "ls") "out")))
    (is (equalp (vector (list :type :text :text "out")) blocks))))

(test the-presenter-marks-the-call-as-a-terminal-card-titled-by-the-command
  (let* ((ctx (boot-deployment :tools nil))
         (definition (definition-for ctx))
         (present (json-object-field definition "present-call")))
    (is (equal (list :card :terminal :title "echo hi")
               (funcall present (list "command" "echo hi"))))))

;;; ---------------------------------------------------------------------------
;;; The two refusals
;;; ---------------------------------------------------------------------------

(test the-body-refuses-a-blank-command
  (let* ((ctx (boot-deployment :tools nil))
         (definition (definition-for ctx))
         (agent (make-agent ctx "agent")))
    (is (signalled-with "command must be a non-empty string"
                        (lambda () (run-tool definition agent "   "))))
    (let ((condition (signalled-condition (lambda () (run-tool definition agent "")))))
      (is (typep condition 'empty-command-error)))))

(test the-body-refuses-a-call-with-no-owning-agent
  (let* ((ctx (boot-deployment :tools nil))
         (definition (definition-for ctx)))
    (is (signalled-with "bash requires an owning agent session"
                        (lambda ()
                          (funcall (json-object-field definition "execute")
                                   (list "command" "echo hi")
                                   (list :agent nil :signal (make-abort-signal))))))))

(test the-body-refuses-a-call-whose-signal-has-already-fired
  (let* ((ctx (boot-deployment :tools nil))
         (definition (definition-for ctx))
         (agent (make-agent ctx "agent"))
         (signal (make-abort-signal)))
    (abort-signal-abort signal "the turn ended")
    (is (signalled-with "the turn ended"
                        (lambda () (run-tool definition agent "echo hi"
                                             :signal signal))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(test the-service-registers-exactly-one-bash-tool-and-withdraws-it
  (let* ((ctx (boot-deployment))
         (fiber (mount-tool-bash-persistent ctx (list :backend-type "shell"))))
    (is (equal (list +tool-name+) (schema-names (tool-runtime-of ctx))))
    ;; Disposing the mount is what an unload does: DEACTIVATE withdraws the tool
    ;; registration before the table's cleanup effect closes the shells.
    (cordis:fiber-dispose fiber)
    (is (equal '() (schema-names (tool-runtime-of ctx))))))

(test the-service-refuses-a-configuration-whose-bounds-do-not-compose
  (let* ((ctx (boot-deployment))
         (fiber (mount-tool-bash-persistent-fiber ctx (list :timeout-ms 0))))
    (is (eq :failed (cordis:fiber-state fiber)))
    (is (signalled-with "timeout-ms must be a positive safe integer"
                        (lambda () (cordis:fiber-await fiber))))
    ;; A refused load registers nothing.
    (is (equal '() (schema-names (tool-runtime-of ctx))))))
