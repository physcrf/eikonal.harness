;;;; index.lisp --- the working-directory tool as a native service
;;;;
;;;; Ported from SESSION/TOOL-WORKING-DIRECTORY with the registration changed: the
;;;; tool registry, the registration context, and the working-directory service
;;;; arrive as constructor arguments.  The body is unchanged: an agent is
;;;; required, `cd' changes the directory, omitting it reads the current one, and
;;;; the answer is the wire object `{"cwd": ...}'.

(in-package #:eikonal.harness.native.tool-working-directory)

(defconfig working-directory-tool-config
  ((tool-name :type :string :default "working_directory"
              :documentation "The model-facing name of the tool.")))

(alexandria:define-constant +tool-name+ "working_directory"
  :test #'equalp
  :documentation "The model-facing tool name.")

(alexandria:define-constant +description+ "Read the current working directory, or change it with cd. Relative paths use the current directory. Existing shells and running processes keep their own directories."
  :test #'equalp)

(alexandria:define-constant +cd-description+ "Directory to change to: absolute, or relative to the current working directory."
  :test #'equalp)

(alexandria:define-constant +cwd-description+ "The current working directory, absolute."
  :test #'equalp)

(defun %parameters-spec ()
  (list "cd" (list "type" "string" "description" +cd-description+)))

(defun %output-schema-spec ()
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "cwd" (list "type" "string" "required" t
                          "description" +cwd-description+))))

(defun %execute (service args exec)
  "Read or change the calling session's directory and answer `cwd'."
  (let ((agent (execution-agent exec)))
    (unless agent
      (error 'working-directory-agent-required-error))
    (multiple-value-bind (cd present) (json-object-field args "cd")
      (let ((directory
              (if present
                  (working-directory-service-set
                   (working-directory-tool-directory service) agent cd
                   :signal (execution-signal exec))
                  (working-directory-service-ensure
                   (working-directory-tool-directory service) agent
                   :signal (execution-signal exec)))))
        (list "cwd" directory)))))

(defun %definition (service tool-name)
  (define-tool
   (list :name tool-name :safety :session
         :description +description+
         :parameters (%parameters-spec)
         :output (list :schema (%output-schema-spec)
                       :render (lambda (args value)
                                 (declare (ignore args))
                                 (vector (list :type :text
                                               :text (nth-value
                                                      0 (json-object-field value "cwd"))))))
         :execute (lambda (args exec) (%execute service args exec)))))

(define-service working-directory-tool
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.working-directory:+working-directory-service-name+)
     :documentation
     "The working-directory tool: registry, registration context, and the service it
reads or changes, all injected by the composition root.")
  ((registry :initarg :registry :reader working-directory-tool-registry)
   (registration-context :initarg :context :reader working-directory-tool-registration-context)
   (directory :initarg :directory :reader working-directory-tool-directory)
   (configuration :initarg :configuration :reader working-directory-tool-configuration)
   (disposer :initform nil :accessor working-directory-tool-disposer)))

(defmethod activate ((service working-directory-tool))
  (setf (working-directory-tool-disposer service)
        (tool-runtime-register
         (working-directory-tool-registry service)
         (working-directory-tool-registration-context service)
         (%definition service
                      (working-directory-tool-config-tool-name
                       (working-directory-tool-configuration service)))))
  service)

(defmethod deactivate ((service working-directory-tool))
  (let ((disposer (working-directory-tool-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (working-directory-tool-disposer service) nil))
    (values)))
