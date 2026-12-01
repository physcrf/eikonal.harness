;;;; images.lisp --- vision-token accounting and request-image geometry

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

;;; The identifiers the Files tests share with these ones, defined here because
;;; this file is the first of the two to be compiled.

(defparameter +variant-a+
  "sha256:1111111111111111111111111111111111111111111111111111111111111111")

(defparameter +variant-b+
  "sha256:2222222222222222222222222222222222222222222222222222222222222222")

(defparameter +attachment-a+
  "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")

(defparameter +scope-a+ "0123456789abcdef0123456789abcdef")

(defparameter +scope-b+ "ffffffffffffffffffffffffffffffff")

(defun image-ref (&key (id +attachment-a+)
                       (width 100) (height 100) (name "x.png"))
  "One durable image reference, shaped as EIKONAL.HARNESS.LLM.LLM declares it."
  (list :attachment-id id :media-type "image/png" :bytes 4000
        :width width :height height :name name))

(defun image-block (&key offloaded)
  (list* :type :image :attachment (image-ref) (when offloaded (list :offloaded t))))

;;; ---------------------------------------------------------------------------
;;; Request geometry
;;; ---------------------------------------------------------------------------

(test long-edge-dimensions-preserve-the-aspect
  (is (same '(:width 100 :height 100) (long-edge-dimensions 100 100 200)))
  (is (same '(:width 250 :height 125) (long-edge-dimensions 1000 500 250)))
  (is (same '(:width 125 :height 250) (long-edge-dimensions 500 1000 250)))
  ;; A long edge below the source's is applied to the long edge exactly.
  (is (same '(:width 4096 :height 51) (long-edge-dimensions 8000 100 4096))))

(test request-image-dimensions-fit-the-budget
  (is (same '(:width 1000 :height 1000) (request-image-dimensions 1000 1000 2000000)))
  (is (same '(:width 512 :height 512) (request-image-dimensions 1000 1000 262144)))
  (let ((projected (request-image-dimensions 4000 3000 262144)))
    (is (<= (* (projected-dimensions-width projected)
               (projected-dimensions-height projected))
            262144))
    ;; The aspect ratio is kept to within a pixel of rounding.
    (is (< (abs (- (/ 4 3)
                   (/ (projected-dimensions-width projected)
                      (projected-dimensions-height projected))))
           0.01))))

;;; ---------------------------------------------------------------------------
;;; Vision tokens
;;; ---------------------------------------------------------------------------

(test image-tokens-match-the-published-calculator
  ;; A small image is scaled up to the 544x544 floor and then aligned to the
  ;; patch grid: 544 pads to 546, which is 13 token cells an axis.
  (is (= 184 (deepseek-image-tokens 100 100)))
  ;; 1024 pads to 1036, which is 25 cells an axis.
  (is (= 652 (deepseek-image-tokens 1024 1024))))

(test image-tokens-are-capped-and-positive
  (dolist (geometry '((4000 3000) (8000 100) (1 1) (4096 4096) (37 4001)))
    (let ((tokens (deepseek-image-tokens (first geometry) (second geometry))))
      (is (and (integerp tokens) (plusp tokens) (<= tokens +max-image-tokens+))
          "~a yields ~a" geometry tokens))))

(test request-image-dimensions-keep-small-images
  ;; The source itself when its patch-padded grid fits the token cap.
  (is (same '(:width 8000 :height 100) (deepseek-request-image-dimensions 8000 100)))
  (is (same '(:width 100 :height 100) (deepseek-request-image-dimensions 100 100)))
  ;; A grid that does not fit is solved down to the budget's long edge.
  (let ((dimensions (deepseek-request-image-dimensions 4000 3000)))
    (is (< (projected-dimensions-width dimensions) 4000))
    (is (< (projected-dimensions-height dimensions) 3000))
    (is (<= (deepseek-image-tokens (projected-dimensions-width dimensions)
                                   (projected-dimensions-height dimensions))
            +max-image-tokens+))))

;;; ---------------------------------------------------------------------------
;;; The per-route target
;;; ---------------------------------------------------------------------------

(defun catalog-model (&rest overrides)
  (let ((model (list :id "m"
                     :input-modalities #(:text :image)
                     :image-max-bytes +default-request-image-max-bytes+)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf model key) value))
    model))

(test target-uses-the-published-grid-by-default
  (let ((target (resolve-request-image-target (catalog-model) (image-ref :width 100 :height 100))))
    (is (= 100 (projected-dimensions-width target)))
    (is (= +default-request-image-max-bytes+ (request-image-target-max-bytes target)))))

(test target-honours-a-pixel-budget
  (let ((target (resolve-request-image-target
                 (catalog-model :image-pixel-budget :low)
                 (image-ref :width 1000 :height 1000))))
    (is (= 512 (projected-dimensions-width target)))
    (is (= 512 (projected-dimensions-height target)))))

(test target-caps-the-provider-per-side-limit
  ;; The per-side limit applies to every request image, so the image count never
  ;; changes a projection.
  (let ((target (resolve-request-image-target (catalog-model) (image-ref :width 8000 :height 100))))
    (is (= +request-image-max-dimension+ (projected-dimensions-width target)))
    (is (= 51 (projected-dimensions-height target)))))

(test target-max-bytes-follows-the-model
  (is (= 4096 (request-image-target-max-bytes
               (resolve-request-image-target (catalog-model :image-max-bytes 4096)
                                             (image-ref)))))
  (is (= +default-request-image-max-bytes+
         (resolve-request-image-max-bytes (catalog-model)))))

;;; ---------------------------------------------------------------------------
;;; Pricing one route
;;; ---------------------------------------------------------------------------

(test text-only-route-prices-every-occurrence-as-text
  (let* ((connection (resolve-default))
         (pricing (deepseek-image-request-pricing connection "deepseek-v4-pro"))
         (prices (funcall (getf pricing :price-images) (vector (image-block)))))
    (is (= 1 (length prices)))
    (is (= 0 (getf (aref prices 0) :visual-tokens)))
    (is (string= "[image omitted because this model accepts text only; attachment sha256:aaaaaaaa]"
                 (getf (aref prices 0) :text)))))

(test uncatalogued-route-prices-every-occurrence-as-text
  (let* ((connection (resolve-default))
         (pricing (deepseek-image-request-pricing connection "no-such-model"))
         (prices (funcall (getf pricing :price-images) (vector (image-block)))))
    (is (= 0 (getf (aref prices 0) :visual-tokens)))))

(test image-route-prices-at-the-request-target
  (let* ((connection (resolve-default))
         (pricing (deepseek-image-request-pricing connection "deepseek-flash"))
         (prices (funcall (getf pricing :price-images) (vector (image-block)))))
    (is (= (deepseek-image-tokens 100 100) (getf (aref prices 0) :visual-tokens)))
    (is (search "request preview 100x100" (getf (aref prices 0) :text)))
    (is (search "x.png" (getf (aref prices 0) :text)))))

(test offloaded-occurrences-price-as-their-placeholder
  (let* ((connection (resolve-default))
         (pricing (deepseek-image-request-pricing connection "deepseek-flash"))
         (prices (funcall (getf pricing :price-images)
                          (vector (image-block :offloaded t)))))
    (is (= 0 (getf (aref prices 0) :visual-tokens)))
    (is (search "image omitted to fit request image limits" (getf (aref prices 0) :text)))))

(test pricing-resolves-access-when-it-is-given-one
  ;; The handle text is built through the same access resolution the serializer
  ;; uses, so the price matches what the request sends.
  (let* ((connection (resolve-default))
         (pricing (deepseek-image-request-pricing
                   connection "deepseek-flash"
                   (lambda (ref)
                     (declare (ignore ref))
                     (list :readonly-path "/tmp/normalized/x.png"))))
         (prices (funcall (getf pricing :price-images) (vector (image-block)))))
    (is (search "/tmp/normalized/x.png" (getf (aref prices 0) :text)))))
