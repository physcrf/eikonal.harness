;;;; provider.lisp --- the Exa-backed search provider
;;;;
;;;; Port of `packages/web/web-search-exa/src/provider.ts'.
;;;;
;;;; `POST /search' with highlight contents.  The first non-blank highlight becomes
;;;; the snippet, `publishedDate' becomes `publishedAt', an entry with no snippet
;;;; is dropped (the seam has no other field to derive one from), and `content' is
;;;; omitted because Exa returns no generated answer.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The transport is an injected function
;;;;     `fetch' is `EIKONAL.HARNESS.UTIL.HTTP:HTTP-REQUEST' by default and a slot on the
;;;;     provider otherwise, which is how every HTTP consumer in this port takes
;;;;     its seam (see the llm-deepseek row).
;;;;   JSON is the port's value model
;;;;     A response body is a plist whose keys may be strings or keywords, so
;;;;     every member is read through JSON-OBJECT-FIELD and `results' is a general
;;;;     vector.
;;;;   `URL.canParse' is an http(s) prefix check
;;;;     The original accepts any absolute URL and then lets the transport fail.
;;;;     This port has no URL parser dependency, so the same cheap check states
;;;;     the schemes the seam actually calls.
;;;;   There is no thrown AbortError
;;;;     Cancellation is the caller's abort signal, checked around the transport
;;;;     call.  A transport that throws after an abort reads as a provider failure
;;;;     here, which is the one place the original's `instanceof' judgment has no
;;;;     counterpart; the seam itself reports cancellation from the signal.

(in-package #:eikonal.harness.web.web-search-exa)

(defparameter +exa-provider-id+ "exa"
  "Stable id this provider registers under.")

(defparameter +exa-default-base-url+ "https://api.exa.ai"
  "Default Exa endpoint; `/search' is the operation.")

(defparameter +exa-default-search-type+ "auto"
  "Default retrieval mode: let Exa pick between keyword and neural search.")

(defparameter +exa-default-highlights-per-result+ 1
  "Default number of highlight sentences requested per result.")

(defparameter +user-agent+ "deepseek-harness/0.0.1"
  "Attribution header sent on every request.  Bump with the package version.")

(defparameter +search-suffix+ "/search"
  "The operation appended to the endpoint base.")

;;; ---------------------------------------------------------------------------
;;; Options
;;; ---------------------------------------------------------------------------

(defun make-exa-options (&key api-key base-url search-type num-results
                              highlights-per-result (fetch #'http-request))
  "Resolved provider options, with the plugin supplying env-var and constant defaults.

NUM-RESULTS is NIL when the deployment stated none, which keeps the request body
member absent."
  (list :api-key (or api-key "")
        :base-url (or base-url +exa-default-base-url+)
        :search-type (or search-type +exa-default-search-type+)
        :num-results num-results
        :highlights-per-result (or highlights-per-result
                                   +exa-default-highlights-per-result+)
        :fetch fetch))

;;; ---------------------------------------------------------------------------
;;; Response mapping
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "The value NAME holds in the JSON OBJECT, or NIL when it states none."
  (nth-value 0 (json-object-field object name)))

(defun %non-blank-highlight (highlights)
  "The first highlight with content, or NIL."
  (loop for highlight across (or highlights #())
        when (and (stringp highlight)
                  (plusp (length (string-trim '(#\Space #\Tab #\Newline) highlight))))
          return highlight))

(defun %non-empty-string (value)
  (and (stringp value) (plusp (length value)) value))

(defun map-exa-result (result)
  "Map one Exa result to a normalized source, or NIL without a portable snippet.

An entry with no highlight is dropped: the seam has no other field to derive a
snippet from, and inventing one would lie."
  (let ((snippet (%non-blank-highlight (%field result "highlights"))))
    (unless snippet
      (return-from map-exa-result nil))
    (make-web-search-source
     :url (%non-empty-string (%field result "url"))
     :title (%non-empty-string (%field result "title"))
     :snippet snippet
     :published-at (%non-empty-string (%field result "publishedDate")))))

(defun map-exa-response (response)
  "Map an Exa response envelope to a normalized search result.

Snippet-less entries are dropped; `content' is omitted because Exa returns no
generated answer.  This provider reports `truncated: false': the web service owns
the final bound."
  (let ((sources '()))
    (loop for result across (or (%field response "results") #())
          for source = (map-exa-result result)
          when source do (push source sources))
    (make-web-search-result :sources (coerce (nreverse sources) 'vector)
                            :truncated nil)))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(defclass exa-search-provider (web-search-provider)
  ((options :initarg :options :reader exa-search-provider-options))
  (:documentation
   "The Exa-backed search provider; HTTP errors fail as WEB_PROVIDER_ERROR."))

(defun make-exa-search-provider (&key options)
  (make-instance 'exa-search-provider :id +exa-provider-id+ :options options))

(defun %positive-integer-p (value)
  (and (integerp value) (plusp value)))

(defun %valid-base-url-p (url)
  "Whether URL is an absolute http(s) URL, the cheap local config check.

`URL.canParse' accepts every absolute scheme; the seam only ever calls http(s)
endpoints, so those two are what this accepts."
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

(defmethod web-search-provider-available-p ((provider exa-search-provider))
  (let ((options (exa-search-provider-options provider)))
    (and (plusp (length (getf options :api-key)))
         (%valid-base-url-p (getf options :base-url))
         (%positive-integer-p (getf options :highlights-per-result))
         (or (null (getf options :num-results))
             (%positive-integer-p (getf options :num-results))))))

(defun %request-body (options request)
  "The `POST /search' body for REQUEST.

A per-request bound wins over the configured default; either may be absent, which
keeps the member out of the body."
  (let ((num-results (or (web-search-request-max-results request)
                         (getf options :num-results))))
    (append
     (list "query" (web-search-request-query request)
           "type" (getf options :search-type))
     (list "contents"
           (list "highlights"
                 (list "highlightsPerUrl" (getf options :highlights-per-result))))
     (when num-results (list "numResults" num-results)))))

(defun %http-failure-message (status body)
  "The provider message for one non-2xx response.

A JSON error body's own detail wins; a malformed or non-JSON body (normal for a
gateway 5xx or 429) can only cost a richer message, never the real status."
  (let ((message (format nil "Exa API error (HTTP ~a)" status))
        (detail nil))
    (handler-case
        (let ((parsed (json-parse body)))
          (when (json-object-p parsed)
            (setf detail (or (%field parsed "error") (%field parsed "message")))))
      (error () nil))
    (if (and (stringp detail) (plusp (length detail)))
        detail
        message)))

(defmethod web-search-provider-search ((provider exa-search-provider) request
                                       &optional signal)
  (declare (ignore signal))
  (let* ((options (exa-search-provider-options provider))
         (api-key (getf options :api-key))
         (endpoint (concatenate 'string (getf options :base-url) +search-suffix+))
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
                      :message (format nil "Exa search request failed: ~a" condition)
                      :code "WEB_PROVIDER_ERROR"
                      :cause condition)))))
    (let ((status (getf response :status))
          (body (getf response :body)))
      (unless (and (integerp status) (<= 200 status) (< status 300))
        (error 'web-error
               :message (%http-failure-message status body)
               :code "WEB_PROVIDER_ERROR"))
      (handler-case
          (map-exa-response (json-parse body))
        (error (condition)
          (error 'web-error
                 :message (format nil "Exa returned an unprocessable response body: ~a"
                                  condition)
                 :code "WEB_PROVIDER_ERROR"
                 :cause condition))))))
