;;;; route-pricing.lisp --- request-projected surface pricing
;;;;
;;;; Port of `token-meter/src/route-pricing.ts'.  A route that declares image
;;;; pricing replaces the fixed image heuristic with the projected request
;;;; representation; a mounted llm service's file handle projection replaces the
;;;; fixed file heuristic the same way.  Both are all-or-nothing per node.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Pricing is a plist carrying a function
;;;;     `LlmImageRequestPricing' is an object with a `priceImages' method; the
;;;;     port's adapters build `(:price-images FN)' (see llm-deepseek's
;;;;     request-pricing.lisp), so this reads that one member.
;;;;   `Math.max`/`flatMap` are the loops below
;;;;     Occurrence vectors are concatenated in node order, and the per-node
;;;;     cursor advances exactly once per occurrence, which is the original's
;;;;     alignment; a mismatched answer count still fails loud.

(in-package #:eikonal.harness.native.token-meter)

(defun %node-images (nodes)
  "Every node's image occurrences in node order, as one vector."
  (let ((out '()))
    (loop for node across nodes
          do (loop for image across (meter-surface-node-images node)
                   do (push image out)))
    (coerce (nreverse out) 'vector)))

(defun %surface-has-files-p (nodes)
  "Whether any node holds a file occurrence."
  (loop for node across nodes
        thereis (plusp (length (meter-surface-node-files node)))))

(defun %text-block-price (text)
  "The fixed heuristic price of one text block holding TEXT."
  (estimate-content (vector (list :type :text :text text))))

(defun price-surface (nodes pricing file-text)
  "Price an ordered surface NODES under its model-request attachment projection.

PRICING is the routed model's image pricing plist, or NIL to keep the fixed
heuristic; FILE-TEXT is the exact file handle projection of a mounted llm service,
or NIL.  Answers `(:NODES VECTOR :SURFACE-TOKENS N)' with detached public nodes.
Signals when the pricing answers a different occurrence count than it was asked,
because misalignment would silently misprice nodes."
  (let ((images (if pricing (%node-images nodes) #()))
        (has-files (and file-text (%surface-has-files-p nodes))))
    (if (and (or (null pricing) (zerop (length images))) (not has-files))
        ;; No node needs replacement pricing: every public node is the heuristic.
        (let ((surface-tokens 0)
              (out (make-array (length nodes))))
          (loop for index from 0 below (length nodes)
                for node = (aref nodes index)
                for tokens = (meter-surface-node-heuristic-tokens node)
                do (incf surface-tokens tokens)
                   (setf (aref out index)
                         (list :seq (meter-surface-node-seq node)
                               :tokens tokens
                               :heuristic-tokens tokens)))
          (list :nodes out :surface-tokens surface-tokens))
        (let ((prices (if pricing (funcall (getf pricing :price-images) images) #())))
          (when (and pricing (/= (length prices) (length images)))
            (error 'token-meter-error
                   :message (format nil "token meter: route image pricing answered ~a prices for ~a occurrences"
                                    (length prices) (length images))))
          (let ((cursor 0)
                (surface-tokens 0)
                (out (make-array (length nodes))))
            (loop for index from 0 below (length nodes)
                  for node = (aref nodes index)
                  for heuristic = (meter-surface-node-heuristic-tokens node)
                  for tokens = heuristic
                  do ;; Files first, then images, as the original subtracts and re-adds.
                     (let ((files (meter-surface-node-files node)))
                       (when (and file-text (plusp (length files)))
                         (decf tokens (meter-surface-node-file-structural-tokens node))
                         (loop for file across files
                               do (incf tokens (%text-block-price (funcall file-text file))))))
                     (let ((node-images (meter-surface-node-images node)))
                       (when (and pricing (plusp (length node-images)))
                         (decf tokens (meter-surface-node-image-structural-tokens node))
                         (loop repeat (length node-images)
                               do (let ((price (aref prices cursor)))
                                    (incf cursor)
                                    (incf tokens (+ (getf price :visual-tokens)
                                                    (%text-block-price (getf price :text))))))))
                     (incf surface-tokens tokens)
                     (setf (aref out index)
                           (list :seq (meter-surface-node-seq node)
                                 :tokens tokens
                                 :heuristic-tokens heuristic)))
            (list :nodes out :surface-tokens surface-tokens))))))
