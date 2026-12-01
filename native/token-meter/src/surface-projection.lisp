;;;; surface-projection.lisp --- the pressure projection's O(1) surface-token fold
;;;;
;;;; Port of `token-meter/src/surface-projection.ts'.  The checkpoint keeps
;;;; scalar totals rather than a retained surface.  Replacements ride the
;;;; compaction seam's shadow-price protocol: the metering event immediately
;;;; before a surface `replace' (`compaction/summary' or `compaction/prune')
;;;; states the heuristic price of the exact replaced range, so the fold keeps a
;;;; running total plus at most one pending claim and never retains per-node
;;;; prices.  A replacement without an armed claim folds with zero delta because
;;;; bounded state cannot reconstruct the replaced range.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A claim is a plain-JSON plist
;;;;     `ShadowPriceClaim' is a plain object and part of the persisted state, so
;;;;     it is a plist here with the three readers below; nothing about it is a
;;;;     struct that could not be written back.

(in-package #:eikonal.harness.native.token-meter)

;;; ---------------------------------------------------------------------------
;;; One armed shadow price
;;; ---------------------------------------------------------------------------

(defun make-shadow-price-claim (start end tokens)
  "One armed shadow price: the heuristic tokens of the range the next event replaces."
  (list :start start :end end :tokens tokens))

(defun shadow-price-claim-start (claim)
  "CLAIM's declared inclusive first surface-node seq."
  (getf claim :start))

(defun shadow-price-claim-end (claim)
  "CLAIM's declared inclusive last surface-node seq."
  (getf claim :end))

(defun shadow-price-claim-tokens (claim)
  "CLAIM's heuristic tokens for the priced range."
  (getf claim :tokens))

;;; ---------------------------------------------------------------------------
;;; The fold
;;; ---------------------------------------------------------------------------

(defun fold-surface-projection (claim event)
  "Fold one committed EVENT onto a running surface-token total.

CLAIM is the claim armed by the immediately preceding event, if any.  Answers
`(:DELTA-TOKENS N :CLAIM CLAIM-OR-NIL)`.  A shadow-price event arms a claim; any
other event expires it, and a surface replacement consumes the claim naming its
exact range.  A replacement whose armed claim names another range signals, because
the producers write the metering event and the replacement synchronously adjacent."
  (let ((type (event-type event)))
    (cond
      ((or (eq type :compaction/summary) (eq type :compaction/prune))
       (let* ((data (event-data event))
              (range (getf data :shadowed-range)))
         (list :delta-tokens 0
               :claim (make-shadow-price-claim (getf range :start)
                                               (getf range :end)
                                               (getf data :shadowed-token-count)))))
      ((not (is-surface-event event))
       (list :delta-tokens 0 :claim nil))
      (t
       (let* ((message (derive-event-message event))
              (tokens (if message (estimate-message message) 0))
              (op (event-surface-op event)))
         (if (eq op :append)
             (list :delta-tokens tokens :claim nil)
             (if (null claim)
                 ;; Recorded before the shadow-price protocol: fold neutrally.
                 (list :delta-tokens 0 :claim nil)
                 (if (or (/= (shadow-price-claim-start claim) (getf op :start-seq))
                         (/= (shadow-price-claim-end claim) (getf op :end-seq)))
                     (error 'token-meter-error
                            :message (format nil
                                             "token surface: replace at seq ~a over range ~a-~a has no adjacent shadow price (armed claim covers ~a-~a)"
                                             (event-seq event) (getf op :start-seq) (getf op :end-seq)
                                             (shadow-price-claim-start claim)
                                             (shadow-price-claim-end claim)))
                     (list :delta-tokens (- tokens (shadow-price-claim-tokens claim))
                           :claim nil)))))))))
