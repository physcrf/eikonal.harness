;;;; index.lisp --- the model-facing `ask_user_question' tool
;;;;
;;;; Port of `packages/interaction/tool-ask-user/src/index.ts'.
;;;;
;;;; The model-facing Consumer of the `ctx.userQuestions' capability seam.  The
;;;; tool hands the model's questions to the seam, which pauses until a UI
;;;; provider returns a human answer, and feeds that answer back into the agent
;;;; loop as an ordinary tool result.  It authors no failure of its own and
;;;; performs no validation beyond the declared schema, so it forwards whatever
;;;; the seam refuses with.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `apply' is REGISTER-TOOL-ASK-USER
;;;;     The original exports an `apply(ctx)' function for a programmatic load.
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding, so the
;;;;     entry point is REGISTER-TOOL-ASK-USER; the plugin calls the same
;;;;     function.
;;;;
;;;;   A tool definition is a plist and its callbacks are closures
;;;;     `defineTool({…})' becomes DEFINE-TOOL over a plist, the reading every
;;;;     ported tool settled on; the body receives the arguments as a wire object
;;;;     and the execution as a plist.
;;;;
;;;;   The author schema spec is compiled by DEFINE-TOOL
;;;;     `parameters' and `output.schema' are the author value-schema DSL here,
;;;;     compiled at definition time, so the declared parameter and output
;;;;     contracts are the same ones the original writes.  Root objects are
;;;;     implicit in the DSL, and `additionalProperties' is explicit on the two
;;;;     nested objects, which is the closed/open distinction the original states.
;;;;
;;;;   The model's arguments and the returned value are wire objects
;;;;     The argument object the body sees and the value the body returns are both
;;;;     wire shapes keyed by the upstream field names, so they are read with
;;;;     EIKONAL.HARNESS.UTIL.JSON:JSON-OBJECT-FIELD rather than by property access.  The one
;;;;     snake_case field, `multi_select', keeps its upstream spelling.
;;;;
;;;;   The user-questions request is a keyword-keyed plist
;;;;     The seam's own shapes are the keyword-keyed plists its docstring states —
;;;;     `:multi-select' here, not `multi_select' — so the request is assembled in
;;;;     that vocabulary and only the answers, which leave the seam as this tool's
;;;;     value, are projected back onto wire field names.
;;;;
;;;;   An absent execution agent is an absent key
;;;;     The original spreads `agent' in only when `exec.agent !== undefined'; the
;;;;     port reads the execution's `:AGENT' member and adds it only when it is
;;;;     present.
;;;;
;;;;   The plugin's `inject' names are the port's service symbols
;;;;     Upstream injects the strings `['tools', 'userQuestions']'.  See
;;;;     EIKONAL.HARNESS.CORE.AGENT's +AGENTS-SERVICE-NAME+ for why this port uses exported
;;;;     symbols instead, so a consumer imports the name rather than each spelling
;;;;     the same string.
;;;;
;;;;   There is no errors.lisp
;;;;     The original authors no error type.  It forwards the seam's refusals
;;;;     unchanged, and the tool runtime is what turns those into a structured
;;;;     `isError' result, so there is no package-local condition to declare; see
;;;;     the .asd's long-description.

(in-package #:eikonal.harness.native.tool-ask-user)

;;; ---------------------------------------------------------------------------
;;; Names and the description
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-name+ "ask_user_question"
  :test #'equalp
  :documentation "The model-facing tool name.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces an equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

(defparameter +description+
  (concatenate 'string
               "Ask the user a concise question when you need confirmation, a choice, "
               "or missing information before proceeding. "
               "Send one or more questions, each with a stable id that will be echoed "
               "in the answer.")
  "The tool description the model reads, the original's two-part string verbatim.")

(alexandria:define-constant +questions-description+ "Questions to ask the user before continuing."
  :test #'equalp
  :documentation "What the `questions' parameter is described as, verbatim.")

(alexandria:define-constant +id-description+ "Stable id for this question; echoed in the answer."
  :test #'equalp
  :documentation "What the `id' property is described as, verbatim.")

(alexandria:define-constant +question-description+ "The specific question to ask the user."
  :test #'equalp
  :documentation "What the `question' property is described as, verbatim.")

(alexandria:define-constant +header-description+ "Optional short heading for the question, such as \"Confirm\" or \"Choose Mode\"."
  :test #'equalp
  :documentation "What the `header' property is described as, verbatim.")

(alexandria:define-constant +options-description+ "Optional choices to show the user. If you recommend one, put it first and append \"(Recommended)\" to that label."
  :test #'equalp
  :documentation "What the `options' property is described as, verbatim.")

(alexandria:define-constant +label-description+ "Short user-facing option label."
  :test #'equalp
  :documentation "What an option's `label' is described as, verbatim.")

(alexandria:define-constant +option-description-description+ "One sentence explaining the tradeoff or impact."
  :test #'equalp
  :documentation "What an option's `description' is described as, verbatim.")

(alexandria:define-constant +multi-select-description+ "Whether the user may select more than one option. Defaults to false."
  :test #'equalp
  :documentation "What the `multi_select' property is described as, verbatim.")

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(defun %wire (object key)
  "KEY's value in the wire object OBJECT, or NIL when it is absent."
  (json-object-field object key))

(defun %stated-p (object key)
  "Whether OBJECT states KEY, whether or not its value is NIL."
  (nth-value 1 (json-object-field object key)))

;;; ---------------------------------------------------------------------------
;;; Projecting the model's questions onto the seam's request
;;; ---------------------------------------------------------------------------

(defun %request-option (option)
  "One wire option projected onto the seam's `(:label [:description])' shape."
  (append (list :label (%wire option "label"))
          (when (%stated-p option "description")
            (list :description (%wire option "description")))))

(defun %request-question (question)
  "One wire question projected onto the seam's keyword-keyed shape.

The optional members follow the original's spreads: each is present only when the
model stated it, so an omitted one stays omitted rather than becoming a nil the
seam would read as a chosen value."
  (append (list :id (%wire question "id")
                :question (%wire question "question"))
          (when (%stated-p question "header")
            (list :header (%wire question "header")))
          (when (%stated-p question "options")
            (list :options (map 'vector #'%request-option (%wire question "options"))))
          (when (%stated-p question "multi_select")
            (list :multi-select (%wire question "multi_select")))))

(defun %request (args exec)
  "The seam request for the model's ARGS, carrying EXEC's agent and signal.

The agent is added only when EXEC holds one, exactly as the original spreads it,
because an agentless call takes the seam's own agentless path."
  (append (list :questions (map 'vector #'%request-question (%wire args "questions")))
          (when (execution-agent exec)
            (list :agent (execution-agent exec)))
          (list :signal (execution-signal exec))))

;;; ---------------------------------------------------------------------------
;;; Projecting the seam's answers onto the declared value
;;; ---------------------------------------------------------------------------

(defun %answer-option (answer)
  "One seam answer projected onto the declared output's wire object.

The selected choices are copied into a fresh vector, which is what the original's
`[...answer.selected]' spread buys; `custom' is present only when the seam stated
it, so an absent override stays absent."
  (append (list "id" (getf answer :id)
                "selected" (coerce (getf answer :selected) 'vector))
          (when (member :custom answer)
            (list "custom" (getf answer :custom)))))

(defun %canonical-answers (result)
  "The seam's RESULT projected onto the declared output's wire object."
  (list "answers" (map 'vector #'%answer-option (getf result :answers))))

;;; ---------------------------------------------------------------------------
;;; The tool body
;;; ---------------------------------------------------------------------------

(defun %execute (ctx service args exec)
  "The `ask_user_question' body: forward the questions, project the answers.

CTX is read for nothing the body needs — the service was resolved when the tool
was defined — and is accepted so the definition's closure matches the runtime's
execute arity, which is why it is declared ignored."
  (declare (ignore ctx))
  (%canonical-answers (user-question-service-ask service (%request args exec))))

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(defun %parameters-spec ()
  "The `ask_user_question' parameter map, as the author value-schema DSL spells it.

The root object is implicit, so only the property map is written; `questions' is
required, and every nested object declares its own openness, which is what the
original's explicit `additionalProperties' does."
  (list
   "questions"
   (list "type" "array"
         "required" t
         "description" +questions-description+
         "items"
         (list "type" "object"
               "additionalProperties" t
               "properties"
               (list "id" (list "type" "string" "required" t
                                "description" +id-description+)
                     "question" (list "type" "string" "required" t
                                      "description" +question-description+)
                     "header" (list "type" "string"
                                    "description" +header-description+)
                     "options" (list "type" "array"
                                     "description" +options-description+
                                     "items"
                                     (list "type" "object"
                                           "additionalProperties" t
                                           "properties"
                                           (list "label" (list "type" "string" "required" t
                                                               "description" +label-description+)
                                                 "description" (list "type" "string"
                                                                     "description"
                                                                     +option-description-description+))))
                     "multi_select" (list "type" "boolean"
                                          "description" +multi-select-description+))))))

(defun %output-schema-spec ()
  "The `ask_user_question' output contract, as the author value-schema DSL spells it.

One closed object holding one required `answers' array of closed answer objects,
each with a required `id', a required `selected' array of strings, and an optional
`custom' string."
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "answers"
              (list "type" "array"
                    "required" t
                    "items"
                    (list "type" "object"
                          "additionalProperties" nil
                          "properties"
                          (list "id" (list "type" "string" "required" t)
                                "selected" (list "type" "array" "required" t
                                                 "items" (list "type" "string"))
                                "custom" (list "type" "string")))))))

(define-tool ask-user
    (:name +tool-name+ :safety :read
     :slots ((ctx) (service)))
  ()
  (%execute (ask-user-tool-ctx tool)
            (ask-user-tool-service tool)
            (tool-argument-raw args)
            exec))

(defun ask-user-tool-definition (ctx service)
  "Build the registry-ready `ask_user_question' definition for CTX and SERVICE.

SERVICE is the user-questions seam the body asks through; it is captured here
rather than resolved per call, because the plugin's injection is what guarantees
it is present when the definition is built."
  (tool-definition-plist
   (make-ask-user-tool
    :ctx ctx
    :service service
    :name +tool-name+
    :description +description+
    :parameters (%parameters-spec)
    :output (list :schema (%output-schema-spec)
                  :render (lambda (args value)
                            (declare (ignore args))
                            (vector (list :type :text
                                          :text (json-stringify value))))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(define-service ask-user-tool-service
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.user-questions:+user-questions-service-name+)
     :documentation
     "The model-facing ask_user_question tool as a native service.

REGISTRY, CONTEXT, and the user-questions seam are injected by the composition
root; ACTIVATE registers the definition and DEACTIVATE withdraws it.")
  ((registry :initarg :registry :reader ask-user-tool-registry)
   (context :initarg :context :reader ask-user-tool-context)
   (questions :initarg :questions :reader ask-user-tool-questions)
   (disposer :initform nil :accessor ask-user-tool-disposer)))

(defmethod activate ((service ask-user-tool-service))
  (setf (ask-user-tool-disposer service)
        (tool-runtime-register
         (ask-user-tool-registry service)
         (ask-user-tool-context service)
         (ask-user-tool-definition (ask-user-tool-context service)
                                   (ask-user-tool-questions service))))
  service)

(defmethod deactivate ((service ask-user-tool-service))
  (let ((disposer (ask-user-tool-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (ask-user-tool-disposer service) nil))
    (values)))
