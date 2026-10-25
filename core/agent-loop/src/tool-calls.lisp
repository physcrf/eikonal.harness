;;;; tool-calls.lisp --- the loop's entry into the tool batch scheduler
;;;;
;;;; The scheduler and its worker pool moved to EIKONAL.HARNESS.CORE.TOOLS
;;;; (BATCH.LISP and DISPATCH-POOL.LISP) in the 0.2.1-rc.3 pass: a batch is the
;;;; tool layer's unit of work, and an executor owns it.  This file keeps the
;;;; loop's own entry point so the loop and its tests name one function, and so the
;;;; move stays a change of ownership rather than of call sites.

(in-package #:eikonal.harness.core.agent-loop)

(defun execute-tool-calls (ctx turn step tool-calls signal accept-context pool
                           &optional tool-set)
  "Schedule one assistant step's tool calls through the selected executor.

CTX is the loop context that reaches the tool registry and carries the initiating
Agent that becomes each call's `:agent'.  TOOL-CALLS are the assistant's calls in
model order, SIGNAL is the step's abort signal, ACCEPT-CONTEXT receives every
committed result's context for the next step boundary, POOL is the workers a
parallel group's dispatch stage runs on — NIL runs every call on this thread — and
TOOL-SET is the step's admission, copied onto every call so the registry can refuse
a name the step never admitted.  Answers `(:CONCLUDED p)'.

The scheduler itself lives in EIKONAL.HARNESS.CORE.TOOLS; this function only resolves
which executor owns the batch.  A composition that cleared its executor cannot run
tools at all, which is TOOL-EXECUTOR-UNAVAILABLE-ERROR rather than a silent native
fallback."
  (let* ((registry (cordis:context-get ctx +tool-runtime-service-name+))
         (executor (tool-runtime-executor registry)))
    (unless executor
      (error 'tool-executor-unavailable-error))
    (tool-executor-execute
     executor
     (list :ctx ctx :turn turn :step step :calls tool-calls :signal signal
           :accept-context accept-context :pool pool :tool-set tool-set))))
