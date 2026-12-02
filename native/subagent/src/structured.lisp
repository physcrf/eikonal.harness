;;;; structured.lisp --- the child-scoped structured-output tool
;;;;
;;;; Port of `subagent/src/structured.ts' (it moved here from the in-process driver
;;;; when managed activation took over the child's setup window).
;;;;
;;;; One child's structured-output contract: a capture tool registered on the
;;;; child's own scope with the caller's trusted schema, the instruction that
;;;; demands it, a terminal guard that keeps a settled run from reopening, and the
;;;; two-phase commit that reads the immutable, authoritative `tools/result'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The staging map is an EQ hash table, not a `WeakMap'
;;;;     The original keys a `WeakMap' by the execution object.  An execution here
;;;;     is a plist — a fresh cons per call — so an EQ hash table gives the same
;;;;     per-call identity, and an entry is deleted when its own `tools/result'
;;;;     arrives, which is what the original's `staged.delete' does.
;;;;
;;;;   The definition is assembled here rather than by DEFINE-TOOL
;;;;     What this tool publishes is the caller's trusted wire JSON Schema, not an
;;;;     author spec, so the definition is built exactly as DEFINE-TOOL assembles
;;;;     one from an already-compiled schema; the original casts the same value
;;;;     for the same reason.  The arguments are validated here too, because there
;;;;     is no compiled schema wrapper to do it.
;;;;
;;;;   `exec.concludeTurn()' is a callback the execution carries
;;;;     The port puts the method on the execution as a function under
;;;;     `:conclude-turn', which CORE/TOOLS reads when it settles the deployment;
;;;;     calling it is the same act, and a caller that wrote the field instead
;;;;     would replace the callback and conclude nothing.
;;;;
;;;;   The capture reader answers two values
;;;;     The original's `captured()' answers `undefined' or `{value}'.  A JSON
;;;;     `null' is a value here, so the reader answers presence and value
;;;;     separately rather than leaving `NIL' ambiguous.

(in-package #:eikonal.harness.native.subagent)

(alexandria:define-constant +structured-output-tool+ "structured_output"
  :test #'equalp
  :documentation "The model-facing tool name a structured child must call to finish.")

(defparameter +structured-output-instruction+
  (concatenate 'string
               "When you have your final answer, you MUST report it by calling the "
               "`structured_output` tool with arguments matching its parameter schema exactly. "
               "Do not finish with a plain text answer: only the tool call counts as your result.")
  "The demand, registered as the child's trailing scoped prompt section.

It travels with the tool, as ordinary prompt state of exactly one agent, so a
concurrent run cannot see it.")

(defparameter +structured-output-description+
  (concatenate 'string
               "Report your final structured result. Call this exactly once, when your "
               "answer is complete; the arguments must match this tool's parameter "
               "schema exactly.")
  "The tool's own model-facing description.")

(alexandria:define-constant +structured-output-render-text+ "Structured output recorded."
  :test #'equalp
  :documentation "The one line the accepted call answers with.")

(defun %structured-output-schema ()
  "The capture tool's own output contract, as a wire JSON Schema object.

`additionalProperties' is stated false rather than left off, so a settled run's
result is exactly the acknowledged boolean; JSON false is NIL here, which is why
the key has to be present."
  (list "type" "object"
        "properties" (list "recorded" (list "type" "boolean" "const" t))
        "required" (vector "recorded")
        "additionalProperties" nil))

(defstruct (structured-attachment
             (:constructor %make-structured-attachment (captured accepts-input)))
  "One structured run's live handle.

CAPTURED is a thunk answering two values — whether a value was committed, and
that value.  ACCEPTS-INPUT answers whether the activation can accept another
message: input stays closed from capture staging through the final result,
including an enclosing PTC execution, and a failed result reopens it."
  (captured nil :read-only t)
  (accepts-input nil :read-only t))

(defun attach-structured-runtime (child-ctx schema can-complete services)
  "Attach the scoped capture tool, instruction, and enforcement to CHILD-CTX.

SCHEMA is the trusted, already-asserted wire JSON Schema the run must satisfy;
CAN-COMPLETE is asked whether accepted input and owned child work have finished,
so a child cannot report a result while its delegated work is still pending.
SERVICES is the composition's SUBAGENT-SERVICES bundle: the tool registry and the
prompt registry the attachment registers on are constructor-supplied instances.
Every registration is made through CHILD-CTX, so disposing the child removes all
of it and concurrent runs cannot interact.

Answers a STRUCTURED-ATTACHMENT; read its captured value once the child settles."
  (let ((staged (make-hash-table :test #'eq))
        (pending-p nil)
        (pending-parent nil)
        (pending-value nil)
        (captured-p nil)
        (captured-value nil))
    (let ((tools (subagent-services-tool-runtime services))
          (prompts (subagent-services-system-prompt services)))
      (tool-runtime-register
       tools child-ctx
       (list "name" +structured-output-tool+
             "description" +structured-output-description+
             ;; The caller's schema goes to the model as it stands: the argument
             ;; half of the tool is the schema, not a spec compiled into one.
             "parameters" schema
             "output" (list "schema" (%structured-output-schema)
                            "render" (lambda (arguments value)
                                       (declare (ignore arguments value))
                                       (vector (list :type :text
                                                     :text +structured-output-render-text+))))
             "execute" (lambda (arguments exec)
                         ;; ToolArgsError becomes an isError result with
                         ;; INVALID_ARGS, so the model retries within the same turn,
                         ;; exactly like a schema-validated DEFINE-TOOL body.
                         (let ((violations (validate-json-schema-value schema arguments "")))
                           (when violations
                             (error 'tool-args-error :violations violations)))
                         (unless (funcall can-complete)
                           (error "Wait for all delegated child tasks to finish and process pending messages before submitting structured output."))
                         ;; Two-phase commit, keyed by THIS execution: later
                         ;; waterfall stages may still turn the success into an
                         ;; error, so the value is only staged here.
                         (setf (gethash (execution-token exec) staged) arguments)
                         ;; The execution carries the method: calling it is what
                         ;; records this deployment as concluding the turn.
                         (let ((conclude (execution-conclude-turn exec)))
                           (when conclude (funcall conclude)))
                         (list "recorded" t))))
      (system-prompt-section
       prompts child-ctx
       (list :name (format nil "tool:~a" +structured-output-tool+)
             :order (system-prompt-get-section-order prompts :structured-output)
             :text +structured-output-instruction+))
      ;; Terminal WITHIN the step.  Guards compose monotonically — deny or
      ;; abstain, never allow — so a later prepended listener cannot resurrect
      ;; dispatch, and calls that preceded the capture in the same response are
      ;; untouched.
      (tool-runtime-guard
       tools child-ctx
       (lambda (exec)
         (when (or captured-p pending-p)
           (format nil "structured output already recorded: the run is complete, so `~a` is not executed"
                   (execution-name exec)))))
      ;; The commit observes the immutable, authoritative result after the whole
      ;; pipeline and the outer error normalization: this notification cannot
      ;; transform the outcome, so nothing is wrapped around the verdict.
      (cordis:context-on
       child-ctx 'tools/result
       (lambda (exec result)
         (let* ((execution (execution-from-plist exec))
                (token (execution-token execution)))
         (cond
           ((equal (execution-name execution) +structured-output-tool+)
            (multiple-value-bind (value present) (gethash token staged)
              (when present
                (remhash token staged)
                (unless (getf result :is-error)
                  (if (null (execution-parent execution))
                      (unless captured-p
                        (setf captured-p t
                              captured-value value))
                      (when (and (not captured-p) (not pending-p))
                        (setf pending-p t
                              pending-parent token
                              pending-value value)))))))
           ;; A successful nested capture waits for its enclosing transport to
           ;; commit, which is the PTC mode's outer execution.
           ((and pending-p (eq pending-parent token))
            (setf pending-p nil)
            (unless (getf result :is-error)
              (unless captured-p
                (setf captured-p t
                      captured-value pending-value))))))))
      (%make-structured-attachment
       (lambda () (values captured-p captured-value))
       (lambda ()
         (and (zerop (hash-table-count staged))
              (not pending-p)
              (not captured-p)))))))
