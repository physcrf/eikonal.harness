;;;; request-pricing.lisp --- provider-side request-image pricing
;;;;
;;;; Port of `common/request-pricing.ts`.  It prices every retained surface
;;;; occurrence at its per-model request target with the published vision-token
;;;; accounting, and every occurrence the surface marks offloaded as its
;;;; placeholder text.  The token meter consumes it synchronously through
;;;; `LlmAdapter.imageRequestPricing`; provider usage remains the authoritative
;;;; anchor for a completed request.
;;;;
;;;;   pricing   (:price-images FN)
;;;;   price     (:visual-tokens N :text "…")
;;;;
;;;; The images a pricing function receives are image content blocks, which is
;;;; the vocabulary EIKONAL.HARNESS.LLM.LLM declares: `(:type :image :attachment REF
;;;; [:offloaded t])`.  The access resolver is a function of one reference
;;;; answering an access plist or NIL, which is what the original's optional
;;;; `resolveAccess` is.
;;;;
;;;; One difference from the original, and it is a widening rather than a
;;;; translation: a model's image limits are read from the catalog entry, which
;;;; RESOLVE-ADAPTER-OPTIONS has already validated and defaulted.  The original
;;;; trusts the entry it was handed, because its schema ran first; this port's
;;;; resolver is the one that ran, and it leaves the same facts.

(in-package #:eikonal.harness.native.llm-deepseek)

(defconstant +default-max-request-files-bytes+ 134217728
  "Default bound on accumulated file-referenced image bytes per request, 128 MiB.")

(defconstant +default-max-images-per-request+ 600
  "Provider request image-count limit.")

(defconstant +default-low-detail-image-pixel-budget+ 262144
  "Total-pixel budget matching provider low-detail image input, 512x512.")

(defconstant +default-request-image-max-bytes+ 2097152
  "Encoded-byte target for one deterministic model-request image, 2 MiB.

The smallest quality-ladder output is used when no quality fits.")

(defconstant +request-image-max-dimension+ 4096
  "Provider per-side limit for a request carrying 15 or more images.

It is applied to every request image, so the image count never changes a
projection.")

(defun request-image-target-max-bytes (target)
  "The encoded-byte target a resolved request-image TARGET carries."
  (getf target :max-bytes))

(defun resolve-request-image-max-bytes (model)
  "The encoded-byte target MODEL applies to every request image."
  (or (catalog-model-image-max-bytes model) +default-request-image-max-bytes+))

(defun resolve-request-image-target (model source)
  "The deterministic request target MODEL chooses for one source image.

The published token grid unless the model overrides it with a pixel budget, then
the provider per-side limit, then the route's encoded-byte target.  SOURCE
carries the intrinsic dimensions of the normalized attachment.  Small images are
never enlarged."
  (let* ((budget (catalog-model-image-pixel-budget model))
         (budget (if (eq budget :low) +default-low-detail-image-pixel-budget+ budget))
         (projected (if budget
                        (request-image-dimensions (getf source :width)
                                                  (getf source :height)
                                                  budget)
                        (deepseek-request-image-dimensions (getf source :width)
                                                           (getf source :height))))
         (capped (if (> (max (getf projected :width) (getf projected :height))
                       +request-image-max-dimension+)
                     (long-edge-dimensions (getf source :width)
                                           (getf source :height)
                                           +request-image-max-dimension+)
                     projected)))
    (append capped (list :max-bytes (resolve-request-image-max-bytes model)))))

(defun %text-only-price (block)
  "Price one occurrence a text-only route substitutes with deterministic text.

This reproduces the substitution EIKONAL.HARNESS.LLM.LLM's PROJECT-IMAGES-FOR-TEXT-MODEL
applies before dispatching to a route without the :IMAGE modality."
  (list :visual-tokens 0
        :text (eikonal.harness.native.llm:text-only-image-text (eikonal.harness.native.llm:content-block-attachment block))))

(defun deepseek-image-request-pricing (connection model &optional resolve-access)
  "The request-image pricing one DeepSeek route applies, as a pricing plist.

CONNECTION is the validated connection facts of the pricing resolution, MODEL
the exact model id named by the request, and RESOLVE-ACCESS the current
execution-world access resolution shared with request serialization.

An uncatalogued and a text-only model price every occurrence as its
deterministic text substitution.  An image-capable model prices an offloaded
occurrence as its placeholder text and a retained one by its projected request
dimensions, each occurrence's handle built through the same access resolution
the serializer uses.  Access paths resolve at pricing time, so a path that
changes before the request only shifts the text price by its own length."
  (let ((catalog-model (find model (connection-models connection)
                             :key #'catalog-model-id :test #'equal)))
    (if (and catalog-model
             (find :image (catalog-model-input-modalities catalog-model)))
        (list :price-images
              (lambda (images)
                (map 'vector
                     (lambda (block)
                       (let ((ref (eikonal.harness.native.llm:content-block-attachment block)))
                         (if (eikonal.harness.native.llm:content-block-offloaded-p block)
                             (list :visual-tokens 0
                                   :text (eikonal.harness.native.llm:offloaded-image-text
                                          ref (and resolve-access (funcall resolve-access ref))))
                             (let ((target (resolve-request-image-target catalog-model ref)))
                               (list :visual-tokens (deepseek-image-tokens
                                                     (getf target :width) (getf target :height))
                                     :text (eikonal.harness.native.llm:request-image-handle-text
                                            ref target
                                            (and resolve-access (funcall resolve-access ref))))))))
                     images)))
        (list :price-images (lambda (images) (map 'vector #'%text-only-price images))))))
