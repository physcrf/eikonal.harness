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
       (let ((own (%fields-of (%js-get (%fields-of declared) "dsh"))))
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
                                :capabilities (capabilities-of entry)))
                  entries))))
      (when (null entries)
        (error 'eikonal.harness.llm.llm:llm-error
               :code "INVALID_RESPONSE"
               :message "DeepSeek model listing contains no model entry"))
      (list :entries (coerce (nreverse entries) 'vector)
            :skipped (- (length rows) (length entries))))))
