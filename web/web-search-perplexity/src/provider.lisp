;;;; provider.lisp --- the Perplexity-backed search provider
;;;;
;;;; Port of `packages/web/web-search-perplexity/src/provider.ts'.
;;;;
;;;; Perplexity's OpenAI-compatible chat-completions endpoint.  The generated answer
;;;; becomes `content'; sources prefer the structured `search_results[]' and fall
;;;; back to URL-only `citations[]' only when `search_results' is absent.  The wire
;;;; format and the HTTP client are provider-private and do not go through `llm'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The transport is an injected function
;;;;     `fetch' is `EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST' by default, as in the other web
;;;;     providers of this port.
;;;;   JSON is the port's value model
;;;;     Members are read through JSON-OBJECT-FIELD, so string and keyword keys both
;;;;     work and an absent member is NIL.
;;;;   `URL.canParse' is an http(s) prefix check
;;;;     The seam only calls http(s) endpoints, so the cheap local check states
;;;;     those two schemes.
;;;;   Cancellation is the caller's signal
;;;;     The original inspects a thrown DOMException; here the signal is the
;;;;     contract and the transport call is wrapped so a transport failure is a
;;;;     provider error with its cause attached.

(in-package #:eikonal.harness.web.web-search-perplexity)

(defparameter +perplexity-provider-id+ "perplexity"
  "Stable id this provider registers under.")

(defparameter +perplexity-default-base-url+ "https://api.perplexity.ai"
  "Default Perplexity endpoint; `/chat/completions' is the operation.")

(defparameter +perplexity-default-model+ "sonar"
  "Default search model.")

(defparameter +perplexity-default-max-tokens+ 1024
  "Default upper bound on generated answer tokens.")

(defparameter +user-agent+ "deepseek-harness/0.0.1"
  "Attribution header sent on every request.  Bump with the package version.")

(defparameter +chat-suffix+ "/chat/completions"
  "The operation appended to the endpoint base.")

(defparameter +recency-values+ '("day" "week" "month" "year")
  "Recency filter values Perplexity accepts for `search_recency_filter'.")

;;; ---------------------------------------------------------------------------
;;; Options
;;; ---------------------------------------------------------------------------

(defun make-perplexity-options (&key api-key base-url model max-tokens
                                     search-recency (fetch #'http-request))
  "Resolved provider options, with the plugin supplying env-var and constant defaults.

SEARCH-RECENCY is NIL when the deployment stated none, which keeps the request
body member absent."
  (list :api-key (or api-key "")
        :base-url (or base-url +perplexity-default-base-url+)
        :model (or model +perplexity-default-model+)
        :max-tokens (or max-tokens +perplexity-default-max-tokens+)
        :search-recency search-recency
        :fetch fetch))

;;; ---------------------------------------------------------------------------
;;; Response mapping
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "The value NAME holds in the JSON OBJECT, or NIL when it states none."
  (nth-value 0 (json-object-field object name)))

(defun %non-empty-string (value)
  (and (stringp value) (plusp (length value)) value))

(defun map-perplexity-result (result)
  "Map one structured Perplexity result to a normalized source.

Blank fields are omitted rather than set empty."
  (make-web-search-source
   :url (%non-empty-string (%field result "url"))
   :title (%non-empty-string (%field result "title"))
   :snippet (%non-empty-string (%field result "snippet"))
   :published-at (%non-empty-string (%field result "date"))))

(defun %answer-content (response)
  "The first choice's generated answer, or NIL when it is empty."
  (let* ((choices (%field response "choices"))
         (choice (and choices (plusp (length choices)) (aref choices 0)))
         (message (and choice (%field choice "message"))))
    (and message (%non-empty-string (%field message "content")))))

(defun map-perplexity-response (response)
  "Map a Perplexity response envelope to a normalized search result.

Structured `search_results' wins; URL-only `citations' is the fallback only when
`search_results' is absent.  `content' is omitted when the answer is empty."
  (let* ((structured (%field response "search_results"))
         (sources
           (if structured
               (coerce (loop for result across structured
                             collect (map-perplexity-result result))
                       'vector)
               (coerce (loop for url across (or (%field response "citations") #())
                             collect (make-web-search-source :url url))
                       'vector)))
         (content (%answer-content response)))
    (make-web-search-result :content content
                            :sources sources
                            :truncated nil)))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(defclass perplexity-search-provider (web-search-provider)
  ((options :initarg :options :reader perplexity-search-provider-options))
  (:documentation
   "The Perplexity-backed search provider; HTTP errors fail as WEB_PROVIDER_ERROR."))

(defun make-perplexity-search-provider (&key options)
  (make-instance 'perplexity-search-provider
                 :id +perplexity-provider-id+
                 :options options))

(defun %positive-integer-p (value)
  (and (integerp value) (plusp value)))

(defun %valid-base-url-p (url)
  "Whether URL is an absolute http(s) URL, the cheap local config check."
  (and (stringp url)
       (let* ((start (cond ((and (>= (length url) 7)
                                 (string-equal "http://" url :end2 7))
                            7)
                           ((and (>= (length url) 8)
                                 (string-equal "https://" url :end2 8))
                            8))))
         (and start
              (let ((end (position #\/ url :start start)))
                (plusp (- (or end (length url)) start)))))))

(defmethod web-search-provider-available-p ((provider perplexity-search-provider))
  (let ((options (perplexity-search-provider-options provider)))
    (and (plusp (length (getf options :api-key)))
         (%valid-base-url-p (getf options :base-url))
         (%positive-integer-p (getf options :max-tokens)))))

(defun %request-body (options request)
  "The `POST /chat/completions' body for REQUEST.

The seam's `maxResults' bound is not part of this provider's wire shape: the
generated answer is the result, and its length is bounded by `max_tokens'."
  (declare (ignore request))
  (append
   (list "model" (getf options :model)
         "max_tokens" (getf options :max-tokens)
         "messages" (vector (list "role" "user" "content" (web-search-request-query request))))
   (when (getf options :search-recency)
     (list "search_recency_filter" (getf options :search-recency)))))

(defun %http-failure-message (status body)
  "The provider message for one non-2xx response.

A JSON error body's detail wins; a malformed or non-JSON body costs only a richer
message, never the real status."
  (let ((message (format nil "Perplexity API error (HTTP ~a)" status))
        (detail nil))
    (handler-case
        (let ((parsed (json-parse body)))
          (when (json-object-p parsed)
            (let ((error-value (%field parsed "error")))
              (setf detail (cond ((stringp error-value) error-value)
                                 ((json-object-p error-value)
                                  (%field error-value "message"))
                                 (t (%field parsed "message")))))))
      (error () nil))
    (if (and (stringp detail) (plusp (length detail)))
        detail
        message)))

(defmethod web-search-provider-search ((provider perplexity-search-provider) request
                                       &optional signal)
  (declare (ignore signal))
  (let* ((options (perplexity-search-provider-options provider))
         (api-key (getf options :api-key))
         (endpoint (concatenate 'string (getf options :base-url) +chat-suffix+))
         (response
           (handler-case
               (funcall (getf options :fetch)
                        (list :url endpoint
                              :method :post
                              :redirect :error
                              :headers (list "authorization"
                                             (format nil "Bearer ~a" api-key)
                                             "content-type" "application/json"
                                             "accept" "application/json"
                                             "user-agent" +user-agent+)
                              :body (json-stringify (%request-body options request))))
             (error (condition)
               (error 'web-error
                      :message (format nil "Perplexity search request failed: ~a" condition)
                      :code "WEB_PROVIDER_ERROR"
                      :cause condition)))))
    (let ((status (getf response :status))
          (body (getf response :body)))
      (unless (and (integerp status) (<= 200 status) (< status 300))
        (error 'web-error
               :message (%http-failure-message status body)
               :code "WEB_PROVIDER_ERROR"))
      (handler-case
          (map-perplexity-response (json-parse body))
        (error (condition)
          (error 'web-error
                 :message (format nil "Perplexity returned an unprocessable response body: ~a"
                                  condition)
                 :code "WEB_PROVIDER_ERROR"
                 :cause condition))))))
