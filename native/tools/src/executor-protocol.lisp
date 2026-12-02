;;;; executor-protocol.lisp --- the executor seam's generic functions
;;;;
;;;; The protocol is declared before the registry because the registry's own
;;;; WIRE-SCHEMAS asks the selected executor how to describe a step's capabilities;
;;;; the classes and methods that implement it live in EXECUTOR.LISP, which loads
;;;; after the registry it extends.

(in-package #:eikonal.harness.native.tools)

(defgeneric tool-executor-describe (executor definitions)
  (:documentation
   "EXECUTOR's model-facing description of DEFINITIONS.

Answers `(:schemas <vector> :known-names <list>)'.  The schemas are what the
request declares; the names are the order-validation surface, which is wider than
the declarations when a condition excluded a tool, because a model naming an
unadmitted tool must still read as an unknown tool rather than a broken prompt."))

(defgeneric tool-executor-execute (executor input)
  (:documentation
   "Run one assistant step's calls under EXECUTOR.

INPUT is the batch input plist: `:ctx' (the loop context the batch runs under),
`:turn', `:step', `:calls' (the assistant's tool-call blocks in model order),
`:signal' (the caller's abort signal), `:accept-context' (receives each committed
result's context), `:pool' (the workers a parallel group dispatches on, or NIL), and
`:tool-set' (the step's admission, or NIL).

Answers `(:concluded <boolean>)'.  An abort or an internal failure signals; the
started calls keep the rows they committed."))

(defgeneric tool-executor-mode (executor)
  (:documentation
   "Which presentation EXECUTOR asks the registry for: `:NATIVE' or `:PTC'.

The mode is what the model SEES — native declarations, or one program-running
transport with the collapse section.  It belongs to the executor rather than to the
registry because it is the executor's own interaction choice: a composition selects
one and the declarations, the dispatch denial, and the prompt sections all follow
from it."))
