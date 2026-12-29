;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.tools/tests)

(def-suite tools-suite
  :description "The enforced JSON Schema subset, the author schema DSL that compiles to it, and the tool registry that runs one call through its pipeline.")

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded.

EIKONAL.HARNESS.UTIL.VALUES' comparison is what the original's `toEqual' is: key order is not
part of an object's identity, and a general vector compares element-wise.  These
tests need it, because a compiled schema node is compared entry by entry and the
order it was built in is not the point of the comparison."
  (deep-equal-json a b))

(defun field (object name)
  "NAME's value in OBJECT, a wire object of the model the schema layer uses."
  (json-object-field object name))

(defun stated-p (object name)
  "Whether OBJECT states NAME, whether or not its value is NIL."
  (nth-value 1 (json-object-field object name)))

(defun plist-keys (plist)
  "PLIST's keys, in order."
  (loop for (key) on plist by #'cddr collect key))

(defun put (plist key value)
  "PLIST with KEY bound to VALUE, an entry already present rewritten in place.

The port's wire objects are keyed by field names, which GETF cannot compare (two
equal strings are not EQL), so a case that rewrites one member of a fixture needs
this instead of SETF GETF.  Editing in place is safe here because every caller
built the plist it passes."
  (let ((cursor plist))
    (loop while cursor
          do (when (equal (car cursor) key)
               (setf (cadr cursor) value)
               (return-from put plist))
             (setf cursor (cddr cursor)))
    (append plist (list key value))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun violations-of (schema &optional object-root)
  "The violations SCHEMA is refused with, or an error when it is accepted.

The original's helper of the same name: a schema outside the subset must be
refused by the assertion, and what the tests compare is the violation list it
carries rather than a message."
  (let ((condition (signalled-condition
                    (lambda ()
                      (if object-root
                          (assert-object-json-schema schema)
                          (assert-supported-json-schema schema))))))
    (cond ((null condition) (error "expected schema rejection"))
          ((typep condition 'json-schema-error)
           (json-schema-error-violations condition))
          (t (error "expected a JSON-SCHEMA-ERROR, got ~a" condition)))))

(defun accepted-p (schema)
  "Whether SCHEMA is accepted by the raw-schema assertion."
  (not (signals-p (lambda () (assert-supported-json-schema schema)))))

(defun asserted (schema)
  "SCHEMA, asserted, so a value can be validated against it."
  (assert-supported-json-schema schema))

(defun validated (spec value)
  "The violations of VALUE against the parameter schema SPEC, at the argument root."
  (validate-json-schema-value (parameter-schema-spec-to-json-schema spec) value ""))

;;; ---------------------------------------------------------------------------
;;; Values the JSON model has no literal for
;;; ---------------------------------------------------------------------------

(defparameter +non-finite+ sb-ext:single-float-positive-infinity
  "A number JSON carries without loss it does not: an infinity.

The original's cases use `NaN' here, and SBCL signals on the arithmetic that
would build one, so the infinity stands in — both are non-finite, which is the
whole of what these cases ask.")

(defun a-ratio ()
  "A number whose JSON spelling does not exist."
  1/2)

(defun a-cycle ()
  "A plist that holds itself, which has no snapshot."
  (let ((plist (list "self" nil)))
    (setf (cadr plist) plist)
    plist))

(defun tool (name description parameters output)
  "One tool SDK schema: the model-facing schema plus the canonical output schema.

Both projections read this one shape, which is what `ToolSdkSchema' is in the
original — a `ToolSchema' with the output schema added."
  (list "name" name "description" description "parameters" parameters "output" output))

(defun described-tool (description)
  "A tool whose DESCRIPTION reaches both emission sites of the Python projection.

One field carries the same text, so a case about escaping sees the docstring and
the field comment in one rendering."
  (tool "weird" description
        (parameter-schema-spec-to-json-schema
         (list "field" (list "type" "string" "required" t "description" description)))
        (list "type" "string")))

(defun text-occurrences (needle text)
  "How many times NEEDLE appears in TEXT."
  (loop with start = 0
        for position = (search needle text :start2 start)
        while position
        do (setf start (+ position (length needle)))
        count 1))

(defun index-of (needle text)
  "Where NEEDLE first appears in TEXT, or NIL."
  (search needle text))

;;; ---------------------------------------------------------------------------
;;; Mounting the registry
;;; ---------------------------------------------------------------------------
;;; Cordis records a startup failure on the fiber instead of signalling out of
;;; the load, so a case that means to observe the failure calls FIBER-AWAIT,
;;; which rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun warn-capability (ctx)
  "A function (CONTROL &REST ARGS) logging at WARN through CTX's logger.

The registry names no Cordis logger: this is the host's warning sink, taken as a
constructor argument, exactly as the native command registry takes it."
  (let ((logger (context-logger ctx)))
    (lambda (control &rest arguments)
      (apply #'logger-warn logger control arguments))))

(defun mount-tool-runtime (ctx &key configuration ptc-runtime sandbox-policy
                                 approval working-directory)
  "Construct the native tool registry over CTX and mount it through the adapter.

The prompt registry is a constructor argument (resolved from the tree here, in the
fixture), and the four capability seams default to NIL, which is the documented
degrade for a deployment that mounts none of them.  The adapter's `:PROVIDE'
entry maps the service's own name (`:TOOL-RUNTIME-SERVICE') onto
+TOOL-RUNTIME-SERVICE-NAME+, the key a consumer resolves.  Answers the service."
  (let* ((prompts (host-service ctx +system-prompt-service-name+))
         (service (make-tool-runtime-service
                   :context ctx
                   :system-prompt prompts
                   :configuration
                   (eikonal.harness.native.tools:make-tool-runtime-config
                    configuration)
                   :ptc-runtime ptc-runtime
                   :sandbox-policy sandbox-policy
                   :approval approval
                   :working-directory working-directory
                   :warn (warn-capability ctx)))
         (name (eikonal.harness.native.service:service-name service)))
    (load-plugin ctx 'native-context-plugin
                 (list :services (list service)
                       :provide (list (cons name +tool-runtime-service-name+))))
    service))

(defun mounted (&optional config &key (executor t) ptc-runtime sandbox-policy
                                      approval working-directory)
  "A fresh context with the prompt registry and the native tool registry mounted.

The prompt registry is mounted first because the tool registry takes its instance
as a constructor argument.  EXECUTOR defaults to T, which selects the native
executor the way a shipped composition does; a case about a registry with no
executor passes NIL, because the execution form is a composition decision with no
built-in fallback.

The capability seams are constructor arguments too.  A case that wants one mounts
the instance before calling this (or constructs it here) so the registry holds the
same object the tree provides."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (let ((service (mount-tool-runtime
                    ctx
                    :configuration config
                    :ptc-runtime ptc-runtime
                    :sandbox-policy sandbox-policy
                    :approval approval
                    :working-directory working-directory)))
      (when executor
        (tool-runtime-set-executor service (make-native-tool-executor)))
      ctx)))

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (host-service ctx +tool-runtime-service-name+))

(defun tool-signal ()
  "A fresh un-aborted signal, which is the caller-owned cancellation a call needs."
  (make-abort-signal))

;;; ---------------------------------------------------------------------------
;;; Tool definitions
;;; ---------------------------------------------------------------------------
;;; Two builders, because upstream has two kinds of fixture.  STRING-TOOL is the
;;; hand-written definition whose value is a string — the shape `scoped.spec'
;;; registers — and PARAMETERIZED-TOOL is the same thing with a real parameter
;;; map.  A definition is a plist keyed by the wire field names, so its readers
;;; are the wire-object reader, not GETF.

(defun string-tool (name &key (reply (format nil "ran:~a" name))
                                (description (format nil "tool ~a" name))
                                (parameters +empty-object+)
                                (output-schema (list "type" "string"))
                                (timeout-ms nil)
                                (render nil)
                                retryable
                                safety
                                execute)
  "One tool whose canonical value is a string, rendered as one text block.

PARAMETERS is an author parameter schema specification, compiled here; an omitted
one is the empty map, which is this port's spelling of `{}'.  RETRYABLE, when
stated, is the definition's recovery declaration (T or a predicate).  SAFETY,
when stated, is the tool's declared safety class (the registry default is
unclassified), which the built-in approval gate reads."
  (list* "name" name
         "description" description
         "parameters" (parameter-schema-spec-to-json-schema parameters)
         "output" (list "schema" output-schema
                        "render" (or render
                                     (lambda (args value)
                                       (declare (ignore args))
                                       (vector (list :type :text :text value)))))
         "execute" (or execute
                        (lambda (args exec)
                          (declare (ignore args exec))
                          reply))
         (append (when timeout-ms (list "timeout-ms" timeout-ms))
                 (when retryable (list "retryable" retryable))
                 (when safety (list "safety" safety)))))

(defun content-tool (name value &key (description (format nil "tool ~a" name))
                                      (parameters +empty-object+)
                                      is-concurrency-safe
                                      present-call
                                      present-result
                                      finalize-content)
  "One fixture whose canonical value IS its rendered content array.

A convenience wrapper over DEFINE-CONTENT-TOOL-FIXTURE, the port of the upstream
`defineContentToolFixture' the registry cases register.  VALUE is the blocks the
body answers, or a function of no arguments answering them."
  (define-content-tool-fixture
    (append (list :name name
                  :description description
                  :parameters parameters
                  :execute (lambda (args exec)
                             (declare (ignore args exec))
                             (if (functionp value) (funcall value) value)))
            (when is-concurrency-safe (list :is-concurrency-safe is-concurrency-safe))
            (when present-call (list :present-call present-call))
            (when present-result (list :present-result present-result))
            (when finalize-content (list :finalize-content finalize-content)))))

(defun raw-tool (name &key (description (format nil "tool ~a" name))
                            (parameters (list "type" "object" "properties" +empty-object+))
                            (output-schema (list "type" "null"))
                            render
                            is-concurrency-safe
                            execute)
  "One hand-written definition, the shape an MCP-style producer registers.

Nothing is compiled or validated here beyond what the registry checks, which is
exactly what these cases are about: a raw definition states raw JSON Schema and
keeps its own argument handling."
  (list* "name" name
         "description" description
         "parameters" parameters
         "output" (list "schema" output-schema
                        "render" (or render
                                     (lambda (args value)
                                       (declare (ignore args value))
                                       (vector))))
         "execute" (or execute
                        (lambda (args exec)
                          (declare (ignore args exec))
                          nil))
         (when is-concurrency-safe (list "is-concurrency-safe" is-concurrency-safe))))

;;; ---------------------------------------------------------------------------
;;; Calling and reading a result
;;; ---------------------------------------------------------------------------

(defun call (ctx name &key (arguments +empty-object+ arguments-supplied-p) agent parent tool-signal)
  "Execute NAME through CTX's registry and answer the final result.

An omitted ARGUMENTS is the empty object, which is what the upstream cases pass as
`{}'; a stated NIL is JSON null, which is the shape a case means when it says so.
An omitted TOOL-SIGNAL is a fresh un-aborted one."
  (declare (ignore arguments-supplied-p))
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id "c1" :name name :arguments arguments
                 :signal (or tool-signal (tool-signal)))
           (when agent (list :agent agent))
           (when parent (list :parent parent)))))

(defun content (result)
  "RESULT's content blocks, as a list."
  (coerce (getf result :content) 'list))

(defun text-of (result)
  "RESULT's first text block, or its whole content rendered as JSON.

The upstream `run' helper's answer: a case asserting on a tool's reply reads the
text, and one asserting on an unexpected shape reads the structure instead."
  (let ((block (first (content result))))
    (if (eq :text (getf block :type))
        (getf block :text)
        (json-stringify (getf result :content)))))

(defun ran (ctx name &key agent)
  "The text one call to NAME answers."
  (text-of (call ctx name :agent agent)))

(defun error-info (result)
  "RESULT's structured failure identity, or NIL for a success."
  (getf (getf result :error) :info))

(defun error-code (result)
  "RESULT's structured failure code, or NIL for a success."
  (getf (error-info result) :code))

(defun contains (needle haystack)
  "Whether NEEDLE appears in HAYSTACK."
  (and (search needle haystack) t))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  Each case removes its own; RUN-TESTS
sweeps anything a failed case left behind.")

(defvar *scratch-counter* 0)

(defun make-scratch-dir (&optional (prefix "dsh-tools-test-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (string-right-trim "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a~6,'0x" base prefix
                           (logand (+ (incf *scratch-counter*) (random #x1000000)) #xffffff))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (push path *scratch-dirs*)
             (return path)))

(defun remove-scratch-dir (path)
  "Remove PATH and everything below it, ignoring an absent path."
  (when (probe-file path)
    (ignore-errors
      (uiop:delete-directory-tree
       (uiop:ensure-directory-pathname (uiop:parse-native-namestring path))
       :validate t :if-does-not-exist :ignore)))
  (setf *scratch-dirs* (remove path *scratch-dirs* :test #'equal))
  (values))

(defun sweep-scratch-dirs ()
  "Remove every scratch directory this run created."
  (dolist (path *scratch-dirs*) (remove-scratch-dir path))
  (setf *scratch-dirs* '()))

;;; ---------------------------------------------------------------------------
;;; Scopes and agents
;;; ---------------------------------------------------------------------------

(defun open-session (id)
  "A detached session named ID, inside an open turn."
  (let ((session (session-create id)))
    (session-append session :turn/start (list :turn 1))
    session))

(defun agent-key (id &optional (session (open-session id)))
  "One live agent over an open session, usable as a scope key and a call's agent.

The original mints the key as a plain `{ id }' object and casts it; an interface is
a class here, so the key is an instance of it.  The session is what a sub-dispatch
appends its durable record to."
  (make-instance 'agent :id id :session session :inbox nil :ctx nil))

(defun mint-scope (ctx key)
  "Mint a scope whose key is KEY, resolving services through CTX.

The minter injects the two services a scope holder reaches, which is the role the
agent loop's own inject list plays in production: a scoped context resolves
through the MINTING plugin's dependency chain."
  (let ((scope nil))
    (context-inject ctx (list +tool-runtime-service-name+ +system-prompt-service-name+)
                    (lambda (inner config)
                      (declare (ignore config))
                      (setf scope (create-scope inner key))))
    scope))

(defun mint-child-scope (ctx key parent)
  "Mint a child scope parented to PARENT, as a subagent's creation window does."
  (bind-scope-parent key parent)
  (mint-scope ctx key))

(defun scope-names (ctx &optional key)
  "The names CTX's registry presents to KEY's scope, or to the global view, sorted."
  (sort (map 'list (lambda (schema) (getf schema :name))
             (tool-runtime-schemas (registry-of ctx) key))
        #'string<))

;;; ---------------------------------------------------------------------------
;;; The PTC runtime stand-in
;;; ---------------------------------------------------------------------------
;;; No backend is ported, so every `run_code' case supplies its own runtime: the
;;; seam is a class with two abstract methods, and a backend answers the run's
;;; outcome as a field rather than by signalling.  The stand-in's knobs ride in a
;;; constructor argument, which keeps one class covering the presentable and the
;;; unpresentable cases alike.  It is a plain native service, so the shared testkit
;;; mounts it through the adapter and provides it under the consumer-visible key
;;; the tree's row uses.

(defclass scripted-runtime (ptc-runtime)
  ((spec :initform nil :accessor scripted-runtime-spec)
   (config :initarg :config :initform '() :accessor scripted-runtime-config))
  (:documentation
   "A PTC runtime whose `run' is the function the mounting case passed.

The resolved spec is kept so a case can assert on what the transport asked for.
CONFIG carries the knobs the source read from the plugin config; it arrives as a
constructor argument because a native service has no framework config object."))

(defun scripted-option (runtime key)
  "One knob RUNTIME was mounted with."
  (getf (scripted-runtime-config runtime) key))

(defmethod ptc-runtime-language ((runtime scripted-runtime))
  "The language this stand-in reports, for the schema-flavor cases."
  (or (scripted-option runtime :language) "typescript"))

(defmethod ptc-runtime-isolation ((runtime scripted-runtime))
  "The substrate descriptor, which nothing in the transport reads."
  "worker-thread")

(defmethod ptc-runtime-sandbox-mode ((runtime scripted-runtime))
  "The file-policy mode RUNTIME confines with, or NIL when it confines nothing."
  (scripted-option runtime :sandbox))

(defmethod ptc-runtime-timeout ((runtime scripted-runtime))
  "The budget descriptor RUNTIME supports, or NIL when it supports none."
  (scripted-option runtime :budget))

(defmethod ptc-runtime-run ((runtime scripted-runtime) spec)
  "Run RUNTIME's program and answer its outcome, keeping SPEC."
  (setf (scripted-runtime-spec runtime) spec)
  (let ((program (scripted-option runtime :program)))
    (if program
        (funcall program runtime spec)
        (or (scripted-option runtime :outcome) (list :logs (vector))))))

(defmethod ptc-runtime-resolve ((runtime scripted-runtime) request)
  "Answer the spec RUNTIME's `run' takes.

A real backend resolves a working directory and caps the budget here.  The
stand-in has no filesystem and no cap, so it answers the request unchanged — which
keeps every case about what the TRANSPORT asked for honest."
  (declare (ignore runtime))
  request)

(defmethod ptc-runtime-program-format ((runtime scripted-runtime))
  "The program syntax RUNTIME reports, or the base class's function body."
  (or (scripted-option runtime :program-format) :function-body))

(defun mount-scripted-runtime (ctx runtime)
  "Mount RUNTIME through the shared testkit, re-signalling a failed load."
  (let ((fiber
          (nth-value
           1
           (eikonal.harness.test-support.ptc-runtime-testkit:mount-native-ptc-runtime
            ctx runtime))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    runtime))

(defun make-scripted-runtime (&key program (sandbox :workspace-write) budget language
                                   program-format)
  "Construct (but do not mount) the PTC runtime stand-in.

The registry takes the instance as a constructor argument, so a fixture that wants
a program at mount time builds the runtime first and mounts it afterwards."
  (make-instance 'scripted-runtime
                 :config (list :program program :sandbox sandbox
                               :budget budget :language language
                               :program-format program-format)))

(defun scripted-run (ctx program &key (sandbox :workspace-write) budget language
                                    program-format)
  "Mount a stand-in under CTX whose `run' is PROGRAM, answering the instance.

SANDBOX, when non-NIL, is the file-policy mode the runtime confines with, which is
what makes the escalation controls and the sandbox guidance appear; BUDGET, when
non-NIL, is the timeout descriptor a `timeoutMs' case needs.  Both default to the
capability being ABSENT, because a case that wants a control has to say so."
  (mount-scripted-runtime
   ctx
   (make-scripted-runtime :program program :sandbox sandbox :budget budget
                          :language language :program-format program-format)))

(defun bound-spec (runtime key)
  "One entry of the resolved spec RUNTIME's run received, or NIL."
  (getf (scripted-runtime-spec runtime) key))

(defun stand-in-of (ctx)
  "The PTC runtime stand-in CTX provides, read by the name a consumer uses."
  (host-service ctx +ptc-runtime-service-name+))

(defun scripted-runtime-set-program (runtime program)
  "Replace RUNTIME's `run' function.

A case that needs the same mounting to run a different program per assertion
rewrites the knob rather than remounting, because a context holds one runtime."
  (setf (getf (scripted-runtime-config runtime) :program) program))

(defun ptc-session-events (session)
  "SESSION's `run_code' sub-dispatch events, oldest first, as `(TYPE DATA)' pairs."
  (loop for event across (session-events session 0 nil :decode nil)
        when (member (event-type event) '(:tool/ptc-dispatch :tool/ptc-dispatch-start)
                     :test #'eq)
          collect (list (event-type event) (event-data event))))

;;; ---------------------------------------------------------------------------
;;; Watching a dispatch
;;; ---------------------------------------------------------------------------

(defparameter +hidden-events+
  '(internal/dispatch internal/get internal/service internal/listener)
  "The framework's own diagnostics.

A case that counts what a listener heard subscribes to a real event and would
otherwise have to filter these out by hand.")

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

;;; ---------------------------------------------------------------------------
;;; Closed result forms (P8.2)
;;;

(test the-scheduled-result-forms-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-result
          (result-form result) eikonal.harness.native.tools::+scheduled-result-forms+
        (:plist nil)))))

(test a-malformed-execution-access-is-refused-at-expansion
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.native.tools::define-execution-access
          42 %execution-name :name))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests tools-suite "Harness tools Common Lisp port")
