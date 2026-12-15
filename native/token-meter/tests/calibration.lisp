;;;; calibration.lisp --- the estimator against the recorded provider usage
;;;;
;;;; The fixture is `fixtures/token-calibration.sexp`, written by
;;;; `tools/token-calibration.py`.  These cases prove two things:
;;;;
;;;;   1. the fixture still quotes the estimator's own calibrated constants, so a
;;;;      weight change cannot silently drift away from the measurements that
;;;;      justified it;
;;;;   2. every committed sample stays within an explicit error bound of the
;;;;      provider usage recorded beside it.
;;;;
;;;; The bounds are per-sample and aggregate, chosen after the calibration run:
;;;; the per-sample limit is 20% and the mean absolute percentage error across
;;;; the text samples is 10%.  The measured text error sits around 13% worst and
;;;; 6% mean, so the bounds catch a regression without demanding a tokenizer the
;;;; provider does not expose.  Structured, image, and tool samples have their
;;;; own tighter or equal limits where their measured error is smaller.

(in-package #:eikonal.harness.native.token-meter/tests)

(in-suite token-meter-suite)

(defparameter +calibration-text-sample-error+ 0.20
  "Largest accepted relative error for one text or structured sample.")

(defparameter +calibration-text-mean-error+ 0.10
  "Largest accepted mean relative error across the text samples.")

(defparameter +calibration-request-error+ 0.15
  "Largest accepted relative error for a whole system/tool-call/tool-schema sample.")

(defparameter +calibration-image-error+ 0.10
  "Largest accepted relative error for the image request estimate.")

(defparameter +calibration-request-framing+ 3
  "Provider tokens a one-user-message, single-text-block request adds before content.

DeepSeek Messages adds one shared request token, two role tokens, and one block
token.  The fixture stores each text sample's total minus this number as its
expected content price.")

(defparameter *calibration-path*
  (merge-pathnames
   "fixtures/token-calibration.sexp"
   (uiop:pathname-parent-directory-pathname
    (uiop:pathname-parent-directory-pathname
     (asdf:system-source-directory "eikonal.harness.native.token-meter"))))
  "The checked-in provider measurement fixture.")

(defun calibration-fixture ()
  "Read the fixture as one plist, without letting the reader evaluate anything."
  (with-open-file (stream *calibration-path* :external-format :utf-8)
    (let ((*read-eval* nil))
      (read stream))))

(defun calibration-samples ()
  (getf (calibration-fixture) :samples))

(defun calibration-sample (id)
  "The fixture sample called ID."
  (find id (calibration-samples) :key (lambda (sample) (getf sample :id))
        :test #'string=))

(defun calibration-total (sample)
  "The provider's total prompt tokens for SAMPLE."
  (getf (getf sample :provider-usage) :total-prompt-tokens))

(defun calibration-blocks (sample)
  "SAMPLE's blocks as the vector the estimator takes."
  (coerce (getf sample :blocks) 'vector))

(defun calibration-user-message (sample)
  (create-user-message (calibration-blocks sample) (list :kind :user)))

(defun calibration-image-block (sample)
  "The image block SAMPLE describes, with its attachment reference."
  (let ((image (getf sample :image)))
    (list :type :image
          :attachment (list :attachment-id (getf image :attachment-id)
                            :media-type (getf image :media-type)
                            :bytes (getf image :bytes)
                            :width (getf image :width)
                            :height (getf image :height)))))

(defun relative-error (estimate actual)
  "|ESTIMATE-ACTUAL| / ACTUAL, with a non-positive ACTUAL treated as one."
  (/ (abs (- estimate actual)) (max 1 actual)))

(defun calibration-message (spec)
  "Build SAMPLE's wire message SPEC as the harness message type."
  (let ((blocks (coerce (getf spec :blocks) 'vector)))
    (case (getf spec :role)
      (:user (create-user-message blocks (list :kind :user)))
      (:assistant (create-assistant-message blocks "deepseek" "deepseek-flash"))
      (:tool (create-tool-result-message (getf spec :tool-call-id) blocks nil))
      (otherwise (error "calibration: unknown message role ~s" (getf spec :role))))))

;;; ---------------------------------------------------------------------------
;;; Fixture and estimator stay in sync
;;; ---------------------------------------------------------------------------

(test calibration-fixture-quotes-the-estimator-constants
  "Every calibrated weight in the fixture is the constant the estimator uses."
  (let* ((fixture (calibration-fixture))
         (calibration (getf fixture :calibration))
         (text (getf calibration :text))
         (framing (getf calibration :framing))
         (tool-call (getf calibration :tool-call))
         (tool-schema (getf calibration :tool-schema)))
    (is (= 1 (getf fixture :version)))
    (is (eq :messages (getf fixture :protocol)))
    (is (= 1 (getf calibration :formula-version)))
    (is (= +calibration-request-framing+ (getf fixture :request-framing-tokens)))
    (is (= +cjk-token-hundredths+ (getf text :cjk-hundredths)))
    (is (= +word-token-hundredths+ (getf text :word-hundredths)))
    (is (= +dense-character-hundredths+ (getf text :dense-character-hundredths)))
    (is (= +punctuation-token-hundredths+ (getf text :punctuation-hundredths)))
    (is (= +script-switch-token-hundredths+ (getf text :script-switch-hundredths)))
    (is (= +block-overhead+ (getf framing :block-overhead)))
    (is (= +role-overhead+ (getf framing :role-overhead)))
    (is (= +system-role-overhead+ (getf framing :system-role-overhead)))
    (is (= +tool-call-overhead+ (getf tool-call :overhead)))
    (is (= +tool-call-argument-key-tokens+ (getf tool-call :argument-key-tokens)))
    (is (= +tool-call-scalar-base-tokens+ (getf tool-call :scalar-base-tokens)))
    (is (= +tool-call-array-base-tokens+ (getf tool-call :array-base-tokens)))
    (is (= +tool-call-nested-key-tokens+ (getf tool-call :nested-key-tokens)))
    (is (= +tool-call-nested-object-base-tokens+
           (getf tool-call :nested-object-base-tokens)))
    (is (= +tool-call-array-value-base-tokens+
           (getf tool-call :array-value-base-tokens)))
    (is (= +tool-call-literal-tokens+ (getf tool-call :literal-tokens)))
    (is (= +tool-schema-overhead+ (getf tool-schema :overhead)))
    (is (= +tool-schema-density-hundredths+
           (getf tool-schema :density-hundredths)))))

(test calibration-fixture-covers-the-required-content
  "The fixture keeps the text classes, structured blocks, tools, and images."
  (let ((ids '())
        (categories '())
        (kinds '()))
    (dolist (sample (calibration-samples))
      (push (getf sample :id) ids)
      (push (getf sample :category) categories)
      (push (getf sample :kind) kinds)
      ;; The arithmetic of each derived expectation is part of the fixture.
      (let ((usage (getf sample :provider-usage)))
        (is (= (getf usage :total-prompt-tokens)
               (+ (getf usage :input-tokens)
                  (getf usage :cache-read-tokens)
                  (getf usage :cache-write-tokens))))
        (when (getf sample :expected-content-tokens)
          (is (= (getf sample :expected-content-tokens)
                 (- (getf usage :total-prompt-tokens)
                    +calibration-request-framing+))))))
    (is (= (length ids) (length (remove-duplicates ids :test #'string=))))
    (dolist (category '(:prose :code :chinese :mixed :json :structured))
      (is (member category categories)))
    (dolist (kind '(:text :system :tool-call :tools :image :image-reference))
      (is (member kind kinds)))))

;;; ---------------------------------------------------------------------------
;;; The recorded text samples
;;; ---------------------------------------------------------------------------

(test calibration-text-samples-match-provider-usage
  "Each text sample is within 20% of provider usage, and the mean within 10%."
  (let ((errors '())
        (count 0))
    (dolist (sample (calibration-samples))
      (when (eq (getf sample :kind) :text)
        (let* ((estimate (estimate-content (calibration-blocks sample)))
               (actual (getf sample :expected-content-tokens))
               (error (relative-error estimate actual)))
          (incf count)
          (push error errors)
          (is (<= error +calibration-text-sample-error+)))))
    (is (plusp count))
    (when errors
      (is (<= (/ (reduce #'+ errors) (length errors))
              +calibration-text-mean-error+)))))

(test calibration-structured-sample-matches-provider-usage
  "A message of several text blocks prices by the sum of its block units."
  (let* ((sample (calibration-sample "message-blocks"))
         (estimate (estimate-content (calibration-blocks sample)))
         (actual (getf sample :expected-content-tokens)))
    (is (not (null sample)))
    (is (<= (relative-error estimate actual) +calibration-text-sample-error+))))

;;; ---------------------------------------------------------------------------
;;; Role, tool call, tool schema
;;; ---------------------------------------------------------------------------

(test calibration-system-sample-matches-provider-usage
  "A system prompt and its user message price within the request bound."
  (let* ((sample (calibration-sample "system-plus-user"))
         (system (create-system-message (getf sample :system) "calibration"))
         (user (calibration-user-message sample))
         (estimate (+ (estimate-message system) (estimate-message user)))
         (actual (calibration-total sample)))
    (is (<= (relative-error estimate actual) +calibration-request-error+))))

(test calibration-tool-call-sample-matches-provider-usage
  "A tool call and its result price within the request bound."
  (let* ((sample (calibration-sample "tool-call-roundtrip"))
         (estimate
           (loop for spec in (getf sample :messages)
                 sum (estimate-message (calibration-message spec))))
         (actual (calibration-total sample)))
    (is (<= (relative-error estimate actual) +calibration-request-error+))))

(test calibration-tool-schema-samples-match-provider-usage
  "A tool catalog prices through the schema preamble and density."
  (dolist (id '("tool-schema-two" "tool-schema-seven"))
    (let* ((sample (calibration-sample id))
           (user (calibration-user-message sample))
           (header (canonical-header
                    (list :config (list :provider "deepseek" :model "deepseek-flash")
                          :tools (coerce (getf sample :tools) 'vector))))
           (estimate (+ (estimate-message user)
                        (estimate-tools-tokens header)))
           (actual (calibration-total sample)))
      (is (<= (relative-error estimate actual) +calibration-request-error+)))))

;;; ---------------------------------------------------------------------------
;;; Images
;;; ---------------------------------------------------------------------------

(test calibration-image-sample-matches-provider-usage
  "The route-priced image request prices within the image bound."
  (let* ((sample (calibration-sample "image-tiny-png"))
         (image (getf sample :image))
         (block (calibration-image-block sample))
         (handle (getf sample :handle-text))
         (visual (deepseek-image-tokens (getf image :width) (getf image :height)))
         (image-total (calibration-total sample))
         (handle-total (getf (getf sample :handle-only-usage)
                             :total-prompt-tokens))
         (message (create-user-message (vector block) (list :kind :user)))
         (node (make-meter-surface-node
                :seq 0
                :heuristic-tokens (estimate-message message)
                :image-structural-tokens (estimate-structural-block block)
                :images (vector block)))
         (pricing (list :price-images
                        (lambda (images)
                          (declare (ignore images))
                          (vector (list :visual-tokens visual :text handle)))))
         (estimate (getf (price-surface (vector node) pricing nil) :surface-tokens)))
    ;; Adding the prompt image adds exactly the provider's vision tokens: the
    ;; handle-only request and the image request differ only by the image part.
    (is (= visual (- image-total handle-total)))
    (is (<= (relative-error estimate image-total) +calibration-image-error+))))

(test calibration-image-reference-matches-provider-usage
  "The structural image reference prices within the text bound."
  (let* ((sample (calibration-sample "image-reference-json"))
         (block (calibration-image-block sample))
         (estimate (estimate-structural-block block))
         (actual (getf sample :expected-content-tokens)))
    (is (string= (getf sample :reference-text) (json-stringify block)))
    (is (<= (relative-error estimate actual) +calibration-text-sample-error+))))
