;;;; listing.lisp --- decoding the account `/models` body
;;;;
;;;; Port of the decoding half of
;;;; `packages/llm/llm-deepseek-account/src/listing.ts'.
;;;;
;;;; Differences from the original:
;;;;   The body is a JSON object with string keys
;;;;     `JS-GET' compares member names as strings, as the wire spells them, and a
;;;;     decoded entry re-keys its facts as keywords for the catalog.
;;;;   Only the decoding is here
;;;;     The request itself (fetch, redirect refusal, status and timeout mapping) is the
;;;;     caller's; `PARSE-MODEL-LISTING' answers the entries and the skipped count.

(in-package #:eikonal.harness.llm.llm-deepseek-account)

(defparameter +client-product-key+ "deepseek-harness"
  "The product token a listing keys this client's requirements and metadata under.

Upstream spells it `APP_IDENTITY.product', and both the wire and its fixtures use
that string; the short `dsh' form is not a key the account listing answers for.")

(defparameter +max-badge-text-length+ 12
  "The longest selector badge label a listing may declare, in characters.")

(defparameter +badge-tones+ '("neutral" "info" "success" "warning")
  "The tones a selector badge may declare; an unknown one keeps the least emphasis.")

(defparameter +listed-modalities+ '(:text :image)
  "The modalities this build sends, in the listing's vocabulary.")

(defparameter +listing-timeout-code+ "MODEL_LISTING_TIMEOUT"
  "The deadline code a listing exchange reports as `TIMEOUT'.")

(defun %js-get (object key)
  "OBJECT's member named by the string KEY, or NIL."
  (loop for (name value) on object by #'cddr
        when (and (stringp name) (equal name key))
          return value))

(defun %fields-of (value)
  "VALUE when it is a JSON object, else NIL.

The empty object is its own marker rather than NIL, because an empty member is still
present: `{}' is a declared capability object with nothing in it."
  (cond
    ((eq value eikonal.harness.util.json:+empty-object+) value)
    ((and (consp value) (eikonal.harness.util.json:json-object-p value)) value)
    (t nil)))

(defun %known-modalities (value)
  "VALUE's modalities this build sends, in the listing's order; NIL when not an array."
  (unless (vectorp value)
    (return-from %known-modalities nil))
  (let ((listed (coerce value 'list)))
    (loop for modality in +listed-modalities+
          when (find (string-downcase (symbol-name modality)) listed :test #'equal)
            collect modality)))

(defun %capacity (value)
  "A declared capacity: :absent when missing, :invalid when not a positive integer."
  (cond
    ((null value) :absent)
    ((and (integerp value) (plusp value)) value)
    (t :invalid)))

(defun requirement-of (entry)
  "ENTRY's client requirement under this product's token."
  (let ((declared (%js-get entry "client_requirements")))
    (cond
      ((null declared) (list :kind :none))
      ((null (%fields-of declared)) (list :kind :invalid))
      (t
       (let ((own (%fields-of (%js-get (%fields-of declared) +client-product-key+))))
         (cond
           ((null own) (list :kind :invalid))
           ((null (%js-get own "min_version")) (list :kind :none))
           ((and (stringp (%js-get own "min_version"))
                 (plusp (length (%js-get own "min_version"))))
            (list :kind :min-version :version (%js-get own "min_version")))
           (t (list :kind :invalid))))))))

(defun capabilities-of (entry)
  "ENTRY's declared capabilities, or why the Messages transport cannot drive it."
  (let* ((messages (%fields-of (%js-get (%fields-of (%js-get entry "api_capabilities"))
                                        "anthropic_messages"))))
    (unless messages
      (return-from capabilities-of
        (list :usable nil :reason "declares no api_capabilities.anthropic_messages")))
    (let ((outputs (if (null (%js-get entry "output_modalities"))
                       '(:text)
                       (%known-modalities (%js-get entry "output_modalities")))))
      (unless (and outputs (find :text outputs))
        (return-from capabilities-of
          (list :usable nil :reason "declares no text output")))
      (let ((inputs (if (null (%js-get entry "input_modalities"))
                        '(:text)
                        (%known-modalities (%js-get entry "input_modalities")))))
        (unless (and inputs (plusp (length inputs)))
          (return-from capabilities-of
            (list :usable nil :reason "declares no input modality DeepSeek Harness supports")))
        (let ((context-window (%capacity (%js-get entry "context_window")))
              (max-output (%capacity (%js-get entry "max_output_tokens"))))
          (when (or (eq context-window :invalid) (eq max-output :invalid))
            (return-from capabilities-of
              (list :usable nil :reason "declares an invalid context_window or max_output_tokens")))
          (let ((update (%js-get messages "system_prompt_update")))
            (list :usable t
                  :facts (append (list :input-modalities (coerce inputs 'vector))
                                 (when (integerp context-window)
                                   (list :context-window context-window))
                                 (when (integerp max-output)
                                   (list :max-output-tokens max-output))
                                 (when update
                                   (list :system-prompt-update
                                         (if (equal update "in-history")
                                             :in-history
                                             :leading-only)))))))))))

(defun %visible-badge-text (value)
  "VALUE as a trimmed badge label of at most the declared length, or NIL.

A label is one visible line: blank, control, and over-long text is refused rather
than truncated, because a truncated label reads as a different fact."
  (when (stringp value)
    (let ((text (string-trim '(#\Space #\Tab #\Newline #\Return) value)))
      (when (and (plusp (length text))
                 (<= (length text) +max-badge-text-length+)
                 (every (lambda (character)
                          (let ((code (char-code character)))
                            (and (>= code 32) (/= code 127))))
                        text))
        text))))

(defun %language-id-p (value)
  "Whether VALUE looks like a lowercase language id, `en' or `pt-BR'-shaped."
  (and (stringp value)
       (plusp (length value))
       (let ((primary (subseq value 0 (or (position #\- value) (length value)))))
         (and (>= (length primary) 2)
              (<= (length primary) 3)
              (every #'lower-case-p primary)))))

(defun %localized-badge-text (value)
  "VALUE as a literal label or an alist of language id to label, or NIL.

An object declares translations and must include `en'; a single invalid variant
invalidates the whole declaration, which is what the original does."
  (cond
    ((stringp value) (%visible-badge-text value))
    ((consp (%fields-of value))
     (let ((pairs '())
           (valid t))
       (loop for (language text) on (%fields-of value) by #'cddr
             do (let ((label (and (%language-id-p language)
                                  (%visible-badge-text text))))
                  (if label
                      (push (cons language label) pairs)
                      (setf valid nil))))
       (when (and valid (assoc "en" pairs :test #'string=))
         (nreverse pairs))))
    (t nil)))

(defun badge-of (entry)
  "ENTRY's selector badge under this product's metadata key, or NIL.

Answers `(:kind :badge :text TEXT :tone TONE)' when the entry declares a usable
label, `(:kind :invalid :reason TEXT)' when the declaration is malformed, and NIL
when it declares none.  A malformed badge never hides the model: the entry keeps
its id, name, and requirement, which is what the original's invalid shape means."
  (let* ((metadata (%js-get entry "client_metadata")))
    (when (null metadata)
      (return-from badge-of nil))
    (unless (%fields-of metadata)
      (return-from badge-of (list :kind :invalid
                                  :reason "client_metadata is not an object")))
    (let* ((declared-product (%js-get (%fields-of metadata) +client-product-key+)))
      (when (null declared-product)
        (return-from badge-of nil))
      (let ((own (%fields-of declared-product)))
        (unless own
          (return-from badge-of
            (list :kind :invalid
                  :reason "metadata for this product is not an object")))
        (let* ((declared-badge (%js-get own "badge")))
          (when (null declared-badge)
            (return-from badge-of nil))
          (let ((badge-fields (%fields-of declared-badge)))
            (unless badge-fields
              (return-from badge-of
                (list :kind :invalid :reason "badge is not an object")))
            (let ((text (%localized-badge-text (%js-get badge-fields "text"))))
              (unless text
                (return-from badge-of
                  (list :kind :invalid
                        :reason "badge.text is not a visible label of at most the declared length")))
              (let ((tone (%js-get badge-fields "tone")))
                (list :kind :badge
                      :text text
                      :tone (if (member tone +badge-tones+ :test #'equal)
                                (intern (string-upcase tone) :keyword)
                                :neutral))))))))))

(defun parse-model-listing (body)
  "BODY decoded entry by entry, in listing order.

Answers `(:entries #(ENTRY …) :skipped N)'.  Signals `llm-error' with
`INVALID_RESPONSE' for a body with no `data' array and for one with no usable entry."
  (let ((data (%js-get (%fields-of body) "data")))
    (unless (vectorp data)
      (error 'eikonal.harness.llm.llm:llm-error
             :code "INVALID_RESPONSE"
             :message "DeepSeek model listing has no \"data\" array"))
    (let ((rows (coerce data 'list))
          (entries '())
          (seen '()))
      (dolist (row rows)
        (let* ((entry (%fields-of row))
               (id (and entry (%js-get entry "id"))))
          (when (and entry
                     (stringp id)
                     (plusp (length id))
                     (not (member id seen :test #'equal)))
            (push id seen)
            (push (append (list :id id)
                          (let ((name (%js-get entry "name")))
                            (when (and (stringp name) (plusp (length name)))
                              (list :name name)))
                          (list :requirement (requirement-of entry)
                                :capabilities (capabilities-of entry))
                          (let ((badge (badge-of entry)))
                            (when badge (list :badge badge))))
                  entries))))
      (when (null entries)
        (error 'eikonal.harness.llm.llm:llm-error
               :code "INVALID_RESPONSE"
               :message "DeepSeek model listing contains no model entry"))
      (list :entries (coerce (nreverse entries) 'vector)
            :skipped (- (length rows) (length entries))))))
