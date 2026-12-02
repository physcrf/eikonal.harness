;;;; llm-policy.lisp --- the shared route, framing, timeout, assembly, and validation policy
;;;;
;;;; Port of `session-title-llm/src/index.ts'.  One auxiliary model call generates
;;;; a title over the provider-owned subset of the eligible human messages.  The
;;;; messages are framed as JSON so user text cannot break the structural
;;;; delimiters; the framed input is bounded by bytes before dispatch, the call by
;;;; an output-token cap and one end-to-end deadline, and the answer is accepted
;;;; only when the terminal finish is a plain stop carrying text and no tool call.
;;;; The exact request is recorded as a log-only `session/title-llm-request' event
;;;; before dispatch, so replay sees what the model was asked.
;;;;
;;;; This module used to be `session/session-title-llm', a system of its own that
;;;; the first-prompt provider imported.  With that legacy system retired the
;;;; shared policy lives here, next to its only consumer; the exported names keep
;;;; their old spelling.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The call is synchronous
;;;;     `for await (const chunk of ctx.llm.stream(options))' is a loop over the
;;;;     vector EIKONAL.HARNESS.LLM.LLM's LLM-STREAM answers; there is no async iterable here,
;;;;     so the deadline is checked before, during, and after the same stack frame.
;;;;   The deadline is this port's abort signal, in seconds
;;;;     `deadline(signal, timeoutMs, code)' is MAKE-DEADLINE with the budget
;;;;     converted at this one boundary, because durations are seconds throughout
;;;;     this port; `MAX_TIMER_DELAY_MS' has no counterpart here, so the upper
;;;;     bound on `timeoutMs' is not reproduced.
;;;;   `finishError' returns a condition, not a value to throw
;;;;     The original returns an `Error' the caller throws.  The same condition is
;;;;     built here and the caller signals it; a provider `error' or `aborted'
;;;;     finish becomes the typed LLM error through MAKE-LLM-ERROR, exactly as
;;;;     `new LlmError(...)' did.
;;;;   The framed input is written by the JSON seam
;;;;     `JSON.stringify(messages)' is JSON-STRINGIFY over the same array, whose
;;;;     objects are keyed by the wire names `seq' and `text' so the framing text
;;;;     is byte-for-byte the original's.

(in-package #:eikonal.harness.native.session-title-first-prompt-llm)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +session-title-timeout-code+ "SESSION_TITLE_TIMEOUT"
  :test #'equalp
  :documentation "The capability-owned timeout reason code for auxiliary title requests.")

(alexandria:define-constant +config-keys+ '(:target-words :target-cjk-characters :max-input-bytes :max-output-tokens
    :timeout-ms :provider :model)
  :test #'equalp
  :documentation "The complete configuration key set, for direct-construction validation.")

;;; ---------------------------------------------------------------------------
;;; The shared configuration
;;; ---------------------------------------------------------------------------

(defun %positive-integer-schema ()
  "A schema accepting integers of one or more."
  (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1))

(defun session-title-llm-config-fields ()
  "The shared Loader field schemas, with no library defaults.

Each model-backed provider builds its own object schema out of these fields, which
is what the original's `SessionTitleLlmConfigFields' serves without sharing one
`Config' object.  The five limits are required, as the original's `.required()'
fields are; the route pair is optional and its completeness is checked by
RESOLVE-SESSION-TITLE-LLM-CONFIG."
  (flet ((required (schema) (schemastery:schema-required schema)))
    (list :target-words (required (%positive-integer-schema))
          :target-cjk-characters (required (%positive-integer-schema))
          :max-input-bytes (required (%positive-integer-schema))
          :max-output-tokens (required (%positive-integer-schema))
          :timeout-ms (required (%positive-integer-schema))
          :provider (schemastery:schema-string)
          :model (schemastery:schema-string))))

(defparameter +session-title-llm-config-schema+
  (schemastery:schema-object (session-title-llm-config-fields))
  "The shared Loader schema; `provider' and `model' are the optional pair.")

(defun %plist-keys (plist)
  "The keys of PLIST, in order."
  (loop for (key) on plist by #'cddr collect key))

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is an integer of one or more, naming it NAME."
  (unless (and (integerp value) (plusp value))
    (error 'session-title-llm-error
           :message (format nil "session-title-llm: ~a must be a positive integer" name)))
  value)

(defun resolve-session-title-llm-config (config)
  "Validate and detach required model-provider CONFIG.

A missing configuration, an unknown key, a non-positive or fractional limit, and a
half-stated or empty route override are each refused with the original's sentence.
The answer preserves the absence of the optional route pair."
  (unless (consp config)
    (error 'session-title-llm-error
           :message "session-title-llm: configuration is required"))
  (dolist (key (%plist-keys config))
    (unless (member key +config-keys+)
      (error 'session-title-llm-error
             :message (format nil "session-title-llm: unknown config key \"~a\""
                              (string-downcase (symbol-name key))))))
  (let ((target-words (%assert-positive-integer "targetWords" (getf config :target-words)))
        (target-cjk (%assert-positive-integer "targetCjkCharacters"
                                              (getf config :target-cjk-characters)))
        (max-input (%assert-positive-integer "maxInputBytes" (getf config :max-input-bytes)))
        (max-output (%assert-positive-integer "maxOutputTokens" (getf config :max-output-tokens)))
        (timeout (%assert-positive-integer "timeoutMs" (getf config :timeout-ms)))
        (provider (getf config :provider))
        (model (getf config :model)))
    (let ((has-provider (not (null provider)))
          (has-model (not (null model))))
      (unless (eql has-provider has-model)
        (error 'session-title-llm-error
               :message "session-title-llm: provider and model must be supplied together"))
      (when (and has-provider
                 (not (and (stringp provider) (plusp (length provider))
                           (stringp model) (plusp (length model)))))
        (error 'session-title-llm-error
               :message "session-title-llm: provider and model overrides must be non-empty strings")))
    (list :target-words target-words
          :target-cjk-characters target-cjk
          :max-input-bytes max-input
          :max-output-tokens max-output
          :timeout-ms timeout
          :provider provider
          :model model)))

;;; ---------------------------------------------------------------------------
;;; The instruction, the framing, and the finish
;;; ---------------------------------------------------------------------------

(defun %utf8-byte-length (string)
  "STRING's length in UTF-8 bytes."
  (length (sb-ext:string-to-octets string :external-format :utf-8)))

(defun %system-prompt (config)
  "The stable language-aware system instruction both providers share."
  (format nil "~{~a~^~%~}"
          (list "Create a concise title for an AI coding-assistant session from the supplied human messages."
                "Return only the title on one line, **in plain text of natural language**, with no quotes, prefix, explanation, Markdown, XML, or terminal control codes. No code is allowed."
                "Use the language of the messages."
                (format nil "Aim for about ~d words in non-CJK languages or ~d CJK characters."
                        (getf config :target-words)
                        (getf config :target-cjk-characters)))))

(defun %frame-messages (messages)
  "Frame exact MESSAGES as JSON so user text cannot break the delimiters.

The wire objects are keyed `seq' and `text' in that order, so the framing text is
the original's `JSON.stringify' output byte for byte."
  (let ((payload (map 'vector
                      (lambda (message)
                        (list "seq" (getf message :seq) "text" (getf message :text)))
                      messages)))
    (format nil "Generate the session title from this JSON array of human messages:~%~a"
            (json-stringify payload))))

(defun %resolve-route (config request)
  "The explicit pair, or REQUEST's exact logged route when none is configured."
  (let ((provider (getf config :provider))
        (model (getf config :model)))
    (if (and (stringp provider) (stringp model))
        (list :provider provider :model model)
        (let ((route (session-title-request-route request)))
          (unless route
            (error 'session-title-llm-error
                   :message "session-title-llm: no logged request route is available; configure provider and model together"))
          route))))

(defun %abort-condition (signal &optional (fallback "session-title-llm call aborted"))
  "SIGNAL's abort reason as the condition to signal."
  (let ((reason (abort-signal-reason signal)))
    (cond ((typep reason 'condition) reason)
          ((stringp reason) (make-condition 'session-title-llm-error :message reason))
          (t (make-condition 'session-title-llm-error :message fallback)))))

(defun %assert-not-aborted (signal)
  "Signal SIGNAL's abort reason when SIGNAL has already aborted."
  (when (and signal (abort-signal-aborted-p signal))
    (error (%abort-condition signal))))

(defun %finish-error (finish)
  "Map a terminal auxiliary FINISH to its fail-closed condition, or NIL.

An `error' or `aborted' finish becomes the typed LLM error carrying the failure's
own code; `max-tokens' and `tool-calls' are this module's own sentences; any other
finish names itself in the refusal."
  (let ((kind (finish-reason-kind finish)))
    (cond
      ((eq kind :stop) nil)
      ((or (eq kind :error) (eq kind :aborted))
       (let ((failure (finish-reason-failure finish)))
         (make-llm-error (llm-failure-message failure)
                         (llm-failure-code failure)
                         :cause failure)))
      ((eq kind :max-tokens)
       (make-condition 'session-title-llm-error
                       :message "session-title-llm: title output reached maxOutputTokens"))
      ((eq kind :tool-calls)
       (make-condition 'session-title-llm-error
                       :message "session-title-llm: title model unexpectedly requested a tool"))
      (t (make-condition 'session-title-llm-error
                         :message (format nil "session-title-llm: unsupported finish reason \"~a\""
                                          (string-downcase (symbol-name kind))))))))

;;; ---------------------------------------------------------------------------
;;; One auxiliary generation
;;; ---------------------------------------------------------------------------

(defun generate-session-title-with-llm (ctx config request selected-messages title-provider)
  "Generate one title through the shared auxiliary LLM call.

CTX provides the LLM service, CONFIG is the validated policy, REQUEST carries the
live session, route, cancellation, and input snapshot, SELECTED-MESSAGES is the
provider-selected subset to frame and attribute, and TITLE-PROVIDER is the
registered identity recorded with the request.  Answers a result plist holding the
normalized non-empty title, the exact source seqs, and the model route used."
  (let ((caller-signal (session-title-request-signal request)))
    (%assert-not-aborted caller-signal)
    (unless (plusp (length selected-messages))
      (error 'session-title-llm-error
             :message "session-title-llm: at least one source message is required"))
    (let* ((framed (%frame-messages selected-messages))
           (input-bytes (%utf8-byte-length framed)))
      (when (> input-bytes (getf config :max-input-bytes))
        (error 'session-title-llm-error
               :message (format nil "session-title-llm: input is ~d bytes, exceeding maxInputBytes ~d"
                                input-bytes (getf config :max-input-bytes))))
      (let* ((route (%resolve-route config request))
             (session (session-title-request-session request))
             (messages (vector (make-user-message
                                (vector (list :type :text :text framed))
                                (list :kind :dsh-session-title-llm))))
             (system (%system-prompt config))
             (deadline (make-deadline caller-signal
                                      (/ (getf config :timeout-ms) 1000)
                                      +session-title-timeout-code+))
             (signal (deadline-signal deadline))
             (options (list :provider (getf route :provider)
                            :model (getf route :model)
                            :messages messages
                            :system system
                            :max-tokens (getf config :max-output-tokens)
                            :session-id (session-id session)
                            :purpose "session-title"
                            :signal signal))
             (message-seqs (map 'vector (lambda (message) (getf message :seq))
                                selected-messages)))
        (unwind-protect
             (progn
               (session-append session :session/title-llm-request
                               (list :title-provider title-provider
                                     :message-seqs message-seqs
                                     :route route
                                     :system system
                                     :messages messages
                                     :max-tokens (getf config :max-output-tokens)))
               (%assert-not-aborted signal)
               (let ((assembler (make-block-assembler)))
                 (loop for chunk across (llm-stream ctx options)
                       do (%assert-not-aborted signal)
                          (assembler-push assembler chunk))
                 (%assert-not-aborted signal)
                 (let ((finish-error (%finish-error (assembler-finish assembler))))
                   (when finish-error (error finish-error)))
                 (let* ((blocks (assembler-blocks assembler))
                        (text (format nil "~{~a~^ ~}"
                                      (loop for block across blocks
                                            when (eq (content-block-type block) :text)
                                              collect (getf block :text)))))
                   (when (some (lambda (block)
                                 (eq (content-block-type block) :tool-call))
                               (coerce blocks 'list))
                     (error 'session-title-llm-error
                            :message "session-title-llm: title output must contain text only"))
                   (let ((title (normalize-session-title text +max-safe-integer+)))
                     (when (zerop (length title))
                       (error 'session-title-llm-error
                              :message "session-title-llm: title model produced no text"))
                     (list :title title
                           :message-seqs message-seqs
                           :model route)))))
          (deadline-dispose deadline))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-session-title-llm-provider (ctx config id automatic select-messages)
  "Register one model-backed provider through the shared configuration and call policy.

CTX provides the title and LLM services, CONFIG is the untrusted deployment
policy, ID is the stable plugin id recorded with generated titles, AUTOMATIC is the
provider-owned cadence, and SELECT-MESSAGES selects the exact source-message subset
for one revision from the eligible messages."
  (let* ((resolved (resolve-session-title-llm-config config))
         (provider-id (session-title-provider-id id)))
    (unless (functionp select-messages)
      (error 'session-title-llm-error
             :message "session-title-llm: a message selector is required"))
    (let ((service (cordis:context-get ctx +session-title-service-name+)))
      (unless service
        (error 'session-title-llm-error
               :message "session-title-llm: the sessionTitle service is not registered"))
      (session-title-register
       service
       (list :id provider-id
             :automatic automatic
             :generate (lambda (request)
                         (generate-session-title-with-llm
                          ctx resolved request
                          (coerce (funcall select-messages
                                           (session-title-request-messages request))
                                  'vector)
                          provider-id)))))))
