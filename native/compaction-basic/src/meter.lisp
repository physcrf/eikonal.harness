;;;; meter.lisp --- the conversation meter this backend consumes
;;;;
;;;; `@deepseek-ai/dsh-token-meter' is not ported in this checkout, so this file
;;;; defines the seam the backend reads it through: a measurement plist with its
;;;; readers, and the two generic functions the engine calls — `measure' and
;;;; `estimateMessage'.  The service is registered under the `token-meter' name,
;;;; exactly as `ctx.tokenMeter' is upstream, so a composition that mounts a real
;;;; meter reaches this seam unchanged.
;;;;
;;;; This is a seam, not a port.  The original package builds its measurement from
;;;; plugin-owned session projections and a replay fold, prices images per routed
;;;; adapter, and keeps a running baseline; none of that is here.  What is here is
;;;; the exact shape a backend reads off a measurement and the two operations it
;;;; asks for, so `selectCompactableRange', `prepareCompaction', and the shrink
;;;; comparison are written against a named contract rather than a duck-typed
;;;; object.
;;;;
;;;; The shapes, spelled once:
;;;;
;;;;   one node             (:seq N :tokens N :heuristic-tokens N)
;;;;   one measurement      (:nodes #(NODE ...) :total-tokens N
;;;;                          [:surface-tokens N] [:baseline BASELINE]
;;;;                          [:surface-delta-tokens N])
;;;;
;;;; `:tokens' is the route-priced count retention and the shrink comparison read;
;;;; `:heuristic-tokens' is the fixed, model-independent shadow price the
;;;; replacement protocol records.  `:nodes' is aligned one-to-one with the
;;;; session's current surface.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The measurement is a plist with named readers
;;;;     A `TokenMeasurement' is a plain data shape, so a plist carries it and
;;;;     each member has a reader in place of the original's property read.
;;;;   `measure' and `estimateMessage' are generic functions on this seam
;;;;     Upstream they are methods of a concrete `TokenMeter' service.  A meter
;;;;     implementation subclasses TOKEN-METER and defines them; the base refuses
;;;;     through MISSING-TOKEN-METER-ERROR, the reading every seam in this port
;;;;     takes.

(in-package #:eikonal.harness.native.compaction-basic)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +token-meter-service-name+ 'token-meter
  "The name the conversation meter registers under, as a context key.

See EIKONAL.HARNESS.SHELL.SHELL's +SHELL-SERVICE-NAME+ for why this port's service names are
symbols a consumer imports rather than strings it spells.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service token-meter
    (:documentation
     "The conversation meter the basic compaction backend prices a history through.

`@deepseek-ai/dsh-token-meter' is not ported here, so this is the seam alone:
subclass it and implement TOKEN-METER-MEASURE and TOKEN-METER-ESTIMATE-MESSAGE.
The composition provides the implementation under +TOKEN-METER-SERVICE-NAME+; the
service's own DEFINE-SERVICE name is its keyword, and the row's :PROVIDE mapping
is what makes the shared spelling resolve."))

(defgeneric token-meter-measure (meter session &optional request-header)
  (:documentation
   "The unified pressure and surface measurement of SESSION, as a measurement plist.

The nodes align one-to-one with SESSION's current surface, and each carries both
the route price retention reads and the fixed heuristic the replacement protocol
records.  REQUEST-HEADER, when given, is the request envelope to price instead of
the session's committed one — a model switch prices the proposed route.  A meter
that cannot price the conversation signals, as the original's projection-bound
measurement does.")
  (:method ((meter token-meter) session &optional request-header)
    (declare (ignore meter session request-header))
    (error 'missing-token-meter-error)))

(defgeneric token-meter-estimate-message (meter message)
  (:documentation
   "The route-priced token cost of one standalone MESSAGE, as an integer.

Used to ask whether a framed replacement checkpoint would lower the next
request's pressure.  This is the original's `estimateMessage'.")
  (:method ((meter token-meter) message)
    (declare (ignore meter message))
    (error 'missing-token-meter-error)))

;;; ---------------------------------------------------------------------------
;;; The measurement plist
;;; ---------------------------------------------------------------------------

(defun make-token-measurement-node (seq tokens &optional heuristic-tokens)
  "Build one priced surface node: its sequence, route price, and shadow price.

HEURISTIC-TOKENS defaults to TOKENS, which is the original's own fallback for a
node whose fixed heuristic the meter does not distinguish."
  (list :seq seq :tokens tokens :heuristic-tokens (or heuristic-tokens tokens)))

(defun token-measurement-node-seq (node)
  "The surface sequence NODE prices."
  (getf node :seq))

(defun token-measurement-node-tokens (node)
  "NODE's route-priced token count."
  (getf node :tokens))

(defun token-measurement-node-heuristic-tokens (node)
  "NODE's fixed-heuristic token count, the shadow price the replacement records."
  (getf node :heuristic-tokens))

(defun make-token-measurement (nodes total-tokens
                               &optional surface-tokens baseline surface-delta-tokens)
  "Build one measurement over NODES and TOTAL-TOKENS.

NODES is a vector aligned with the session's surface.  The optional members are
recorded only when stated, which is the collapse every optional member here
takes."
  (append (list :nodes nodes :total-tokens total-tokens)
          (when surface-tokens (list :surface-tokens surface-tokens))
          (when baseline (list :baseline baseline))
          (when surface-delta-tokens (list :surface-delta-tokens surface-delta-tokens))))

(defun token-measurement-nodes (measurement)
  "MEASUREMENT's priced surface nodes, in surface order."
  (getf measurement :nodes))

(defun token-measurement-total-tokens (measurement)
  "MEASUREMENT's total pressure in route-priced tokens."
  (getf measurement :total-tokens))
