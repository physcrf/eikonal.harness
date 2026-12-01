;;;; surface-fold.lisp --- positional pricing shared by measurement and breakdown
;;;;
;;;; Port of `token-meter/src/surface-fold.ts'.  Measurement retains attachment
;;;; details for route pricing; the context-breakdown fold keeps only retained node
;;;; identities, heuristic prices, and system classification.  The fold is a
;;;; plan/commit pair: PLAN runs every fallible step read-only and COMMIT splices
;;;; the priced surface, so a throw leaves the caller's state untouched and the
;;;; same malformed event fails identically on every retry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The surface is a vector and COMMIT answers a new one
;;;;     `nodes.push' and `nodes.splice' mutate a JavaScript array in place.  A
;;;;     Common Lisp vector is fixed-length, so COMMIT builds the next vector and
;;;;     the caller stores it.  The plan is still computed against the vector the
;;;;     caller passes, so a refused plan still changes nothing.
;;;;   `deriveEventMessage(event)' returning null is NIL
;;;;     A surface event that derives no message prices as an empty node, exactly
;;;;     as the original's null arm does.
;;;;   Node identity is read through two internal generics
;;;;     `Pick<MeterSurfaceNode, 'seq'|'heuristicTokens'>' lets the breakdown fold
;;;;     pass its own compact node shape.  The two generics below stand in, with
;;;;     methods for the priced node and for the breakdown fold's plist.

(in-package #:eikonal.harness.native.token-meter)

;;; ---------------------------------------------------------------------------
;;; The priced node
;;; ---------------------------------------------------------------------------

(defstruct (meter-surface-node
            (:constructor make-meter-surface-node
                (&key seq heuristic-tokens image-structural-tokens
                      file-structural-tokens images files)))
  "One priced surface node with the occurrences route pricing replaces.

SEQuence is the durable surface event's number; HEURISTIC-TOKENS prices the
node's exact message; IMAGE/FILE-STRUCTURAL-TOKENS are the structural JSON prices
replaced when the routed request projects images or files; IMAGES and FILES are
the durable occurrences in message order."
  (seq 0 :read-only t)
  (heuristic-tokens 0 :read-only t)
  (image-structural-tokens 0 :read-only t)
  (file-structural-tokens 0 :read-only t)
  (images #() :read-only t)
  (files #() :read-only t))

;;; ---------------------------------------------------------------------------
;;; Reading a node's identity, whatever shape the fold holds
;;; ---------------------------------------------------------------------------

(defgeneric %node-seq (node)
  (:documentation "NODE's durable surface event sequence number.")
  (:method ((node meter-surface-node)) (meter-surface-node-seq node))
  (:method ((node cons)) (getf node :seq)))

(defgeneric %node-heuristic-tokens (node)
  (:documentation "NODE's fixed-heuristic token price.")
  (:method ((node meter-surface-node)) (meter-surface-node-heuristic-tokens node))
  (:method ((node cons)) (getf node :heuristic-tokens)))

;;; ---------------------------------------------------------------------------
;;; Building one node
;;; ---------------------------------------------------------------------------

(defun %collect-projected-attachments (blocks)
  "Collect BLOCKS' image and file occurrences and their structural prices.

Answers four values: the image structural price, the file structural price, the
image occurrences in message order, and the file attachment refs in message order.
Tool-result content is walked recursively."
  (let ((image-tokens 0)
        (file-tokens 0)
        (images '())
        (files '()))
    (labels ((walk (content)
               (loop for block across content
                     do (case (content-block-type block)
                          (:image
                           (push block images)
                           (incf image-tokens (estimate-structural-block block)))
                          (:file
                           (push (getf block :attachment) files)
                           (incf file-tokens (estimate-structural-block block)))
                          (:tool-result (walk (getf block :content)))
                          (otherwise nil)))))
      (walk blocks))
    (values image-tokens file-tokens
            (coerce (nreverse images) 'vector)
            (coerce (nreverse files) 'vector))))

(defun %analyze-node (seq message)
  "Build one priced node from a surface event's derived MESSAGE, or NIL."
  (if (null message)
      (make-meter-surface-node :seq seq :heuristic-tokens 0
                               :image-structural-tokens 0
                               :file-structural-tokens 0
                               :images #() :files #())
      (multiple-value-bind (image-tokens file-tokens images files)
          (%collect-projected-attachments (message-content message))
        (make-meter-surface-node :seq seq
                                 :heuristic-tokens (estimate-message message)
                                 :image-structural-tokens image-tokens
                                 :file-structural-tokens file-tokens
                                 :images images
                                 :files files))))

;;; ---------------------------------------------------------------------------
;;; Plan and commit
;;; ---------------------------------------------------------------------------

(defun plan-surface-tokens (nodes event)
  "Validate and price one surface EVENT without changing NODES.

NODES is the priced surface preceding EVENT.  Answers a plan plist carrying
`:TOKENS' (the event's own message price), `:DELTA-TOKENS' (its signed effect on
the surface total), `:NODE' (the priced node to insert), and `:TARGET' — either
`:APPEND' or `(:START-IDX I :END-IDX J)'.

Signals when a replacement names a range absent from NODES: committed logs are
surface-validated at append time, so an unresolvable range is log corruption."
  (let* ((node (%analyze-node (event-seq event) (derive-event-message event)))
         (tokens (meter-surface-node-heuristic-tokens node))
         (op (event-surface-op event)))
    (if (eq op :append)
        (list :tokens tokens :delta-tokens tokens :node node :target :append)
        (let ((start-idx (position (getf op :start-seq) nodes :key #'%node-seq))
              (end-idx (position (getf op :end-seq) nodes :key #'%node-seq)))
          (when (or (null start-idx) (null end-idx) (> start-idx end-idx))
            (error 'token-meter-error
                   :message (format nil "token surface: replace at seq ~a has invalid current range ~a-~a"
                                    (event-seq event) (getf op :start-seq) (getf op :end-seq))))
          (let ((removed 0))
            (loop for index from start-idx to end-idx
                  do (incf removed (%node-heuristic-tokens (aref nodes index))))
            (list :tokens tokens
                  :delta-tokens (- tokens removed)
                  :node node
                  :target (list :start-idx start-idx :end-idx end-idx)))))))

(defun commit-surface-tokens (nodes plan)
  "Answer the priced surface NODES with PLAN applied.

An append copies NODES and appends the plan's node; a replacement copies NODES
and splices the inclusive range with that node.  Infallible, so it cannot leave a
half-applied surface behind."
  (let ((target (getf plan :target))
        (node (getf plan :node)))
    (if (eq target :append)
        (let ((out (make-array (1+ (length nodes)))))
          (replace out nodes)
          (setf (aref out (length nodes)) node)
          out)
        (let* ((start (getf target :start-idx))
               (end (getf target :end-idx))
               (out (make-array (- (+ (length nodes) 1) (1+ (- end start))))))
          (replace out nodes :end1 start)
          (setf (aref out start) node)
          (replace out nodes :start1 (1+ start) :start2 (1+ end))
          out))))
