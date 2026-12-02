;;;; config.lisp --- one MCP server's configuration, resolved
;;;;
;;;; Port of the configuration half of `packages/mcp/mcp-client/src/index.ts': the two
;;;; transports, the server-name namespace rule, the defaults each transport carries, and
;;;; the two refusals a loader depends on (a duplicate namespace and a startup failure).
;;;;
;;;; Differences from the original:
;;;;   Resolution is one function
;;;;     The original declares a schemastery union and validates it at load.  `RESOLVE-MCP-CONFIG'
;;;;     answers the resolved configuration and refuses what the union refuses, so a caller that
;;;;     built its config in Lisp is judged by the same rules as one that came from YAML.

(in-package #:eikonal.harness.native.mcp-client)

(alexandria:define-constant +default-tool-call-timeout-ms+ 60000
  :test #'equalp
  :documentation "The per-call timeout a server gets when its configuration states none.")

(alexandria:define-constant +default-max-instruction-bytes+ 32768
  :test #'equalp
  :documentation "The instruction budget an MCP server's prompt may spend when none is stated.

Declared here rather than in CONNECTION.LISP, which loads later: this file is the
first reader, and a forward reference would make the compiler warn about an
undefined variable.")

(alexandria:define-constant +server-name-pattern+ "^[A-Za-z0-9_-]{1,32}$"
  :test #'equalp
  :documentation "The `serverName' namespace rule: it must also stay inside the public tool-name budget.")

(defparameter +server-name-scanner+ (ppcre:create-scanner +server-name-pattern+)
  "The compiled namespace rule.")

(defun %require-string (config name)
  (let ((value (getf config name)))
    (unless (and (stringp value) (plusp (length value)))
      (error "mcp-client: ~(~a~) must be a non-empty string" name))
    value))

(defun %string-map (config name)
  "CONFIG's NAME as a list of `(key . value)' strings, or the empty list."
  (let ((value (getf config name)))
    (cond
      ((null value) '())
      ((listp value)
       (dolist (entry value)
         (unless (and (consp entry) (stringp (car entry)) (stringp (cdr entry)))
           (error "mcp-client: ~(~a~) must map strings to strings" name)))
       value)
      (t (error "mcp-client: ~(~a~) must be an object of strings" name)))))

(defun %string-list (config name)
  (let ((value (getf config name)))
    (cond
      ((null value) '())
      ((listp value)
       (unless (every #'stringp value)
         (error "mcp-client: ~(~a~) must be an array of strings" name))
       value)
      (t (error "mcp-client: ~(~a~) must be an array of strings" name)))))

(defun resolve-mcp-config (config)
  "CONFIG resolved into one server's settings.

The server name is the namespace its tools are published under, so it is the strictest
member: a violation would either be unaddressable by the model or escape the public
namespace.  The two transports carry different members, and the defaults are the ones the
original declares."
  (let* ((transport (getf config :transport))
         (server-name (getf config :server-name)))
    (unless (member transport '(:stdio :streamable-http) :test #'eq)
      (error "mcp-client: transport must be stdio or streamable-http"))
    (unless (and (stringp server-name) (ppcre:scan +server-name-scanner+ server-name))
      (error "mcp-client: serverName must match [A-Za-z0-9_-]{1,32}"))
    (let ((timeout (or (getf config :tool-call-timeout-ms) +default-tool-call-timeout-ms+))
          (instructions (or (getf config :max-instruction-bytes)
                            +default-max-instruction-bytes+)))
      (unless (and (realp timeout) (plusp timeout))
        (error "mcp-client: toolCallTimeoutMs must be positive"))
      (unless (and (integerp instructions) (plusp instructions))
        (error "mcp-client: maxInstructionBytes must be a positive integer"))
      (append (list :transport transport
                    :server-name server-name
                    :tool-call-timeout-ms timeout
                    :fail-on-startup-error (and (getf config :fail-on-startup-error) t)
                    :max-instruction-bytes instructions)
              (if (eq transport :stdio)
                  (list :command (%require-string config :command)
                        :args (%string-list config :args)
                        :env (%string-map config :env)
                        :cwd (or (getf config :cwd) ""))
                  (list :url (%require-string config :url)
                        :headers (%string-map config :headers)))
              (list :reconnect (resolve-reconnect-policy (getf config :reconnect)
                                                         (format nil "mcp-client(~a): reconnect"
                                                                 server-name)))))))

(defun assert-server-name-free (reserved server-name)
  "Refuse SERVER-NAME when RESERVED already holds it.

The namespace is what the model addresses, so two live instances sharing one would produce
two different tools behind one name.  The refusal names the file a user fixes."
  (when (member server-name reserved :test #'equal)
    (error "mcp-client: serverName \"~a\" is already in use by another mcp-client instance — pick a unique serverName in cordis.yml"
           server-name))
  reserved)

(defun startup-failure-message (server-name)
  "The refusal a `failOnStartupError' server raises when its first attempt fails."
  (format nil "mcp-client(~a): initial connection or tool synchronization failed" server-name))

(defun mcp-call-arguments (arguments)
  "ARGUMENTS as the object an MCP call takes.

The agent loop hands over `JSON.parse(model_arguments)', which is usually an object but can
be any JSON value when the model misbehaves.  Answering the empty object lets the server
produce its own \"missing required parameter\" error, which the model can learn from; refusing
here would report the bridge's opinion instead."
  (if (and (consp arguments) (stringp (first arguments)))
      arguments
      (list :empty-object)))
