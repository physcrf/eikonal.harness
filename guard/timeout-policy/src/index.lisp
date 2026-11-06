;;;; index.lisp --- the cooperative tool-call timeout enforcer
;;;;
;;;; Port of `packages/guard/timeout-policy/src/index.ts'.  A tool declares a
;;;; cooperative budget in its definition's `timeout-ms' and promises to honour
;;;; `exec.signal'; this plugin wraps `tools/execute', arms that deadline on the
;;;; signal the body receives, and, when its own timer fired first, replaces
;;;; whatever the body returned (its own abort result, say) with the structured
;;;; TOOL_TIMEOUT the model sees.  The signal only notifies: the body is expected
;;;; to watch it and reach quiescence on its own, and the wrapper never races or
;;;; abandons the body.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The listener is registered through CONTEXT-ON
;;;;     `apply(ctx)' calls `ctx.on("tools/execute", ...)'.  A DEFPLUGIN's body
;;;;     runs with its own context, so CORDIS:CONTEXT-ON registers the listener as
;;;;     an effect on the plugin's fiber, and disposing that fiber removes it —
;;;;     the HMR-safety property the original's last case proves.
;;;;
;;;;   The budget is milliseconds, and the deadline seconds
;;;;     `timeout-ms' is the shared definition spelling, so the field is read in
;;;;     milliseconds, while durations are seconds throughout this port.  The
;;;;     conversion happens at this one boundary, the same division
;;;;     EIKONAL.HARNESS.JOBS.JOBS-LOCAL makes when it arms a wait deadline.
;;;;
;;;;   The definition is read with a wire-object reader, not GETF
;;;;     A definition is a plist whose keys are the wire field-name strings, and
;;;;     GETF compares with EQ, where two strings built from the same text are
;;;;     never EQ.  JSON-OBJECT-FIELD answers the value, so the budget is read
;;;;     through it exactly as the registry reads the same field.
;;;;
;;;;   The result is authored, not derived from a condition
;;;;     `toolTimeoutResult' builds the `isError' result by hand, and the info's
;;;;     name is the literal `"ToolTimeoutError"' rather than a condition class
;;;;     name — the registry's own cancellation result likewise hardcodes
;;;;     `"AbortError"'.  The wrapper therefore owns the exact structured failure
;;;;     a retry or sandbox policy can route on.
;;;;
;;;;   There is no loader-unwrap guard
;;;;     The original also guards that a default export cannot collapse the module
;;;;     namespace and drop `inject'.  A DEFPLUGIN registers its metadata on the
;;;;     name symbol instead, so the same facts are read from the plugin spec; see
;;;;     the test suite.

(in-package #:eikonal.harness.guard.timeout-policy)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defparameter +tool-timeout+ "TOOL_TIMEOUT"
  "The code this plugin owns.

Used BOTH to classify its own deadline through TIMEOUT-OF and as the structured
`code' on the replacement result.  Scoping the classification to it keeps a nested
outer deadline — another `tools/execute' wrapper's timer that fired first — from
being misread as this plugin's own timeout, because that cancellation carries the
outer code instead.

A parameter rather than a constant: SBCL compares a string constant's new value
with the old one by EQL when it reloads a fasl, and two strings built from the
same text are never EQL, so a string constant cannot be reloaded.")

;;; ---------------------------------------------------------------------------
;;; Reading a definition
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in the plist OBJECT, or NIL when absent.

A definition is keyed by the wire field names, which GETF cannot compare, so the
wire-object reader is what reads one member."
  (nth-value 0 (json-object-field object name)))

;;; ---------------------------------------------------------------------------
;;; The result this plugin substitutes
;;; ---------------------------------------------------------------------------

(defun %tool-timeout-result (timeout-ms)
  "The structured failure substituted when this plugin's deadline wins.

CONTENT is the model-facing message; `error.code' is the same +TOOL-TIMEOUT+ this
plugin owns, so a retry or sandbox policy — and replay — can route on it."
  (let ((message (format nil "tool call timed out after ~ams" timeout-ms)))
    (list :content (vector (list :type :text :text (format nil "Error: ~a" message)))
          :is-error t
          :error (list :message message
                       :info (list :name "ToolTimeoutError" :code +tool-timeout+)))))

;;; ---------------------------------------------------------------------------
;;; The wrapper
;;; ---------------------------------------------------------------------------

(defun apply-timeout-policy (ctx)
  "Register the timeout wrapper through CTX and answer NIL.

The wrapper resolves the caller-visible tool definition, temporarily replaces
`exec.signal' with the derived deadline for dispatch, delegates, restores the
caller's own signal so post-execute listeners never see this plugin's (possibly
already aborted) timeout signal, and replaces the result only when this wrapper's
own timer fired.

A body that throws is not special-cased: the registry has already turned its
failure into a result by the time this wrapper sees it, and the deadline check
runs on that result exactly as on a success."
  (let ((tools (cordis:context-get ctx +tool-runtime-service-name+)))
    (cordis:context-on
     ctx 'tools/execute
     (lambda (exec next)
       (let* ((definition (tool-runtime-get tools (getf exec :name) (getf exec :agent)))
              (timeout-ms (and definition (%field definition "timeout-ms"))))
         ;; A tool that declares no budget: no deadline, delegate unchanged.
         (if (null timeout-ms)
             (funcall next)
             (let* ((upstream (getf exec :signal))
                    (deadline (make-deadline upstream (/ timeout-ms 1000) +tool-timeout+)))
               (setf (getf exec :signal) (deadline-signal deadline))
               (unwind-protect
                    (let ((result (funcall next)))
                      ;; If OUR timer fired — scoped by code, so a nested outer
                      ;; deadline reads as an ordinary cancel here — the body saw
                      ;; the abort and reached quiescence; replace whatever it
                      ;; returned with the structured TOOL_TIMEOUT the model sees.
                      (if (timeout-of (deadline-signal deadline) +tool-timeout+)
                          (%tool-timeout-result timeout-ms)
                          result))
                 (setf (getf exec :signal) upstream)
                 (deadline-dispose deadline)))))))
    nil))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class timeout-policy () ()
  :inject (list +tool-runtime-service-name+))

(defmethod cordis:activate ((plugin timeout-policy) scope)
  "Register the cooperative tool-call timeout enforcer.

The inject list makes activation conditional on the tool registry, whose live
definitions carry the budgets this wrapper arms.  The budget is the tool's own
declaration; the timeout is deployment policy the definition states."
  (declare (ignore scope))
  (apply-timeout-policy (cordis:lifecycle-plugin-ctx plugin)))
