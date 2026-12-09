;;;; execution.lisp --- the object one scheduled tool execution is
;;;;
;;;; An execution used to be a wire plist every stage decoded on demand, which
;;;; made each `getf' a second, private reader of the same ten members and let a
;;;; tool body depend on the scheduler's spelling.  The pipeline now mints one
;;;; EXECUTION object and carries that identity from the scheduler through the
;;;; policy waterfalls to the tool body; EXECUTION-FROM-PLIST exists only for a
;;;; caller at a wire boundary (an observer, a test fixture) and
;;;; EXECUTION-TO-PLIST is the one encoder back.
;;;;
;;;; EXECUTION-TO-PLIST is used at the two observer waterfalls (`tools/result'
;;;; and `tools/outcome'), whose listeners consume the wire shape.  The three
;;;; policy waterfalls (`tools/pre-execute', `tools/execute',
;;;; `tools/post-execute') receive the object itself: they are extension points
;;;; inside the pipeline, not wire boundaries.
;;;;
;;;; The slots are mutable because the pipeline exactly mirrors what the
;;;; original mutates: the caller's signal is fused with an around-wrapper's,
;;;; the arguments are frozen after a lossless snapshot, and the body's two
;;;; thunks are installed after the object exists.

(in-package #:eikonal.harness.native.tools)

(defstruct (execution
            (:conc-name %execution-)
            (:constructor %make-execution
                (&key call-id root-call-id name arguments agent signal tool-set
                      parent schema token retryable defer-context conclude-turn
                      safety raw)))
  "One tool execution's facts, as the scheduler and the pipeline carry them.

CALL-ID and ROOT-CALL-ID identify the model call; NAME is the tool; ARGUMENTS is
the frozen wire argument object; AGENT and PARENT are the calling agent and, for a
nested dispatch, the enclosing execution's token; SIGNAL is the cancellation
signal the body currently sees; TOOL-SET is the step admission; SCHEMA is the
per-call schema override, when the planner supplied one; TOKEN is the correlation
symbol the registry keys its own tables by; RETRYABLE is the tool's declared
recovery policy snapshot; DEFER-CONTEXT and CONCLUDE-TURN are the body's two
installed thunks.

RAW is the plist this view was read from, when one was, and is NIL for an object
the scheduler built directly.  EXECUTION-TO-PLIST never answers RAW: every slot is
mutable, so the encoder rebuilds from the current facts rather than replaying a
stale snapshot."
  (call-id nil)
  (root-call-id nil)
  (name nil)
  (arguments nil)
  (agent nil)
  (signal nil)
  (tool-set nil)
  (parent nil)
  (schema nil)
  (token nil)
  (retryable nil)
  (defer-context nil)
  (conclude-turn nil)
  (safety :unknown)
  (raw nil))

;;; ---------------------------------------------------------------------------
;;; Domain type (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; The scheduler, the policy waterfalls, and the observer waterfalls all call
;;; the same thing a tool call: the typed EXECUTION object inside the pipeline and
;;; the wire plist at a boundary (an observer listener, a hand-built fixture).
;;; TOOL-CALL is that union, the same shape EVENT is for the session log, so a
;;; signature can say "one call" without picking a representation.

(deftype tool-call ()
  "One tool call: the typed EXECUTION or the wire plist an observer carries."
  '(or execution list))

(declaim
 (ftype (function (tool-call) execution) execution-from-plist)
 (ftype (function (tool-call) list) execution-to-plist))

(defun execution-from-plist (value)
  "Read VALUE (an EXECUTION or a wire plist) into an EXECUTION.

One pass over the plist: every field used to be a separate JSON-OBJECT-FIELD
scan, which measured at 72.7% of the tool-call-conversion bench case.  A string
key (if any) is not a symbol and hits no clause, which is the same answer the
per-field lookup gave."
  (check-type value tool-call)
  (if (execution-p value)
      value
      (let (token call-id root-call-id name retryable signal agent parent
            tool-set schema arguments defer-context conclude-turn)
        (when (consp value)
          (loop for (key item) on value by #'cddr
                do (case key
                     (:token (setf token item))
                     (:call-id (setf call-id item))
                     (:root-call-id (setf root-call-id item))
                     (:name (setf name item))
                     (:retryable (setf retryable item))
                     (:signal (setf signal item))
                     (:agent (setf agent item))
                     (:parent (setf parent item))
                     (:tool-set (setf tool-set item))
                     (:schema (setf schema item))
                     (:arguments (setf arguments item))
                     (:defer-context (setf defer-context item))
                     (:conclude-turn (setf conclude-turn item))
                     (otherwise nil))))
        (%make-execution
         :token token
         :call-id call-id
         :root-call-id root-call-id
         :name name
         :retryable retryable
         :signal signal
         :agent agent
         :parent parent
         :tool-set tool-set
         :schema schema
         :arguments arguments
         :defer-context defer-context
         :conclude-turn conclude-turn
         :raw value))))

;;; ---------------------------------------------------------------------------
;;; The accessors, and the transitional plist reader
;;; ---------------------------------------------------------------------------
;;; Every reader accepts either shape.  The pipeline only ever builds an
;;; EXECUTION, but a direct caller -- a test fixture, a tool body invoked by
;;; hand -- may still hold the wire plist that used to be the one representation.
;;; Reading a plist here keeps that caller working without putting a second
;;; representation back into the pipeline; a writer mutates whichever shape it
;;; was handed.  The wire reader is JSON-OBJECT-FIELD rather than GETF because
;;; the wire keys are the same keywords but the objects are the same plists.

(defmacro define-execution-access (name slot key)
  "Define NAME as a reader/writer over SLOT, or over KEY when handed a plist."
  (unless (and (symbolp name) (symbolp slot)
               (or (keywordp key) (symbolp key)))
    (error "DEFINE-EXECUTION-ACCESS ~s: NAME, SLOT, and KEY must be symbols" name))
  `(progn
     (defun ,name (execution)
       (if (execution-p execution)
           (,slot execution)
           (json-object-field execution ,key)))
     (defun (setf ,name) (value execution)
       (if (execution-p execution)
           (setf (,slot execution) value)
           (setf (getf execution ,key) value)))))

(define-execution-access execution-call-id %execution-call-id :call-id)
(define-execution-access execution-root-call-id %execution-root-call-id :root-call-id)
(define-execution-access execution-name %execution-name :name)
(define-execution-access execution-arguments %execution-arguments :arguments)
(define-execution-access execution-agent %execution-agent :agent)
(define-execution-access execution-signal %execution-signal :signal)
(define-execution-access execution-tool-set %execution-tool-set :tool-set)
(define-execution-access execution-parent %execution-parent :parent)
(define-execution-access execution-schema %execution-schema :schema)
(define-execution-access execution-token %execution-token :token)
(define-execution-access execution-retryable %execution-retryable :retryable)
(define-execution-access execution-safety %execution-safety :safety)
(define-execution-access execution-defer-context %execution-defer-context :defer-context)
(define-execution-access execution-conclude-turn %execution-conclude-turn :conclude-turn)

(defun execution-to-plist (execution)
  "Answer EXECUTION as the wire plist the observer waterfalls receive.

The member order is the order CREATE-EXECUTION builds, because a durable test
compares the encoder's answer with the scheduler's own spelling."
  (check-type execution tool-call)
  (if (not (execution-p execution))
      execution
      (append (list :token (execution-token execution)
                    :call-id (execution-call-id execution)
                    :root-call-id (execution-root-call-id execution)
                    :name (execution-name execution)
                    :retryable (execution-retryable execution)
                    :signal (execution-signal execution))
              (when (execution-agent execution)
                (list :agent (execution-agent execution)))
              (when (execution-parent execution)
                (list :parent (execution-parent execution)))
              (when (execution-tool-set execution)
                (list :tool-set (execution-tool-set execution)))
              (when (execution-schema execution)
                (list :schema (execution-schema execution)))
              (list :arguments (execution-arguments execution)
                    :defer-context (execution-defer-context execution)
                    :conclude-turn (execution-conclude-turn execution)))))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------
;;; An execution is what a tool-call debugger reaches for first, and the default
;;; printer showed only `#<EXECUTION {id}>'.  The arguments and the signal stay
;;; out of the printer: one call can carry a whole file body.

(defmethod print-object ((execution execution) stream)
  "Print EXECUTION as the tool it names and the call it correlates."
  (print-unreadable-object (execution stream :type t :identity t)
    (format stream "~a call=~a~@[ agent=~a~]"
            (execution-name execution)
            (execution-call-id execution)
            (execution-agent execution))))

(defmethod describe-object ((execution execution) stream)
  "Describe EXECUTION's facts, not its wire plist."
  (format stream "~&~a~%  name: ~a~%  call-id: ~a~%  agent: ~a~%  parent: ~a~%  token: ~a~%"
          execution
          (execution-name execution)
          (execution-call-id execution)
          (execution-agent execution)
          (execution-parent execution)
          (execution-token execution))
  (format stream "  conclude-turn: ~a~%  signal: ~a~%  raw: ~a~%"
          (execution-conclude-turn execution)
          (execution-signal execution)
          (if (%execution-raw execution) "source plist" "constructed")))

;;; ---------------------------------------------------------------------------
;;; The pre-execute decision
;;; ---------------------------------------------------------------------------
;;; `tools/pre-execute' is an extensible waterfall whose listeners are plugins;
;;; they still author a plist.  The pipeline normalizes that one return value into
;;; a TOOL-DECISION before it reads it, so the `allow/deny/ask/cancel' switch and
;;; the reason/info/source fields have names rather than a private spelling.
;;;
;;; ASK is the original plist of an `ask' decision, kept for provenance: the
;;; approval seam renders its reason and the pipeline never re-reads it by key.

(defstruct (tool-decision
            (:constructor %make-tool-decision
                (&key (kind :allow) reason info source ask)))
  "One `tools/pre-execute' decision.

KIND is :ALLOW, :DENY, :ASK, or :CANCEL.  REASON is the model-facing sentence a
deny or ask carries; INFO is the structured error info a deny may attach; SOURCE
names who decided (:LISTENER, :GUARD, :APPROVAL, or :CANCEL); ASK is the original
plist of an ask decision."
  (kind :allow)
  (reason nil)
  (info nil)
  (source nil)
  (ask nil))

(defun tool-decision-from-plist (value)
  "Read VALUE (a TOOL-DECISION or the listener's plist) into a TOOL-DECISION."
  (if (tool-decision-p value)
      value
      (%make-tool-decision
       :kind (or (json-object-field value :kind) :allow)
       :reason (json-object-field value :reason)
       :info (json-object-field value :info)
       :source (json-object-field value :source)
       :ask value)))

(defun tool-decision-to-plist (decision)
  "Answer DECISION as the plist the policy waterfall originally spoke."
  (if (not (tool-decision-p decision))
      decision
      (append (list :kind (tool-decision-kind decision))
              (when (tool-decision-reason decision)
                (list :reason (tool-decision-reason decision)))
              (when (tool-decision-info decision)
                (list :info (tool-decision-info decision)))
              (when (tool-decision-source decision)
                (list :source (tool-decision-source decision))))))

(defmethod print-object ((decision tool-decision) stream)
  "Print DECISION as its kind and, for a refusal, its reason."
  (print-unreadable-object (decision stream :type t :identity t)
    (format stream "~(~a~)~@[ ~a~]~@[ from ~(~a~)~]"
            (tool-decision-kind decision)
            (tool-decision-reason decision)
            (tool-decision-source decision))))

(defmethod describe-object ((decision tool-decision) stream)
  "Describe DECISION's closed fields for the REPL."
  (format stream "~&~a~%  kind: ~(~a~)~%  reason: ~a~%  source: ~a~%  info: ~a~%"
          decision
          (tool-decision-kind decision)
          (tool-decision-reason decision)
          (tool-decision-source decision)
          (tool-decision-info decision)))
