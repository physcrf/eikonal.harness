;;;; execution.lisp --- the typed view of one scheduled tool execution
;;;;
;;;; The scheduler and the waterfalls still carry the execution as the wire plist
;;;; batch builds; this is the read-only view a registry function can take when it
;;;; only reads the facts (name, agent, token, signal).  Mutating paths keep the
;;;; plist, because the waterfalls and the tool body receive that shape.

(in-package #:eikonal.harness.core.tools)

(defstruct (execution
            (:constructor %make-execution
                (&key call-id name arguments agent signal tool-set parent token
                      defer-context conclude-turn raw)))
  "One tool execution's read-only facts, decoded from its wire plist.

RAW is the plist this view was read from; EXECUTION-TO-PLIST answers it unchanged.
A view built by hand reconstructs the members in batch's own order."
  (call-id nil :read-only t)
  (name nil :read-only t)
  (arguments nil :read-only t)
  (agent nil :read-only t)
  (signal nil :read-only t)
  (tool-set nil :read-only t)
  (parent nil :read-only t)
  (token nil :read-only t)
  (defer-context nil :read-only t)
  (conclude-turn nil :read-only t)
  (raw nil :read-only t))

(defun execution-from-plist (value)
  "Read VALUE (execution or wire plist) into an EXECUTION."
  (if (execution-p value)
      value
      (flet ((field (key) (json-object-field value key)))
        (%make-execution
         :call-id (field :call-id)
         :name (field :name)
         :arguments (field :arguments)
         :agent (field :agent)
         :signal (field :signal)
         :tool-set (field :tool-set)
         :parent (field :parent)
         :token (field :token)
         :defer-context (field :defer-context)
         :conclude-turn (field :conclude-turn)
         :raw value))))

(defun execution-to-plist (execution)
  "Answer EXECUTION as its wire plist."
  (if (execution-p execution)
      (or (execution-raw execution)
          (list :call-id (execution-call-id execution)
                :name (execution-name execution)
                :arguments (execution-arguments execution)
                :agent (execution-agent execution)
                :signal (execution-signal execution)
                :tool-set (execution-tool-set execution)
                :parent (execution-parent execution)
                :token (execution-token execution)
                :defer-context (execution-defer-context execution)
                :conclude-turn (execution-conclude-turn execution)))
      execution))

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
          (if (execution-raw execution) "source plist" "constructed")))
