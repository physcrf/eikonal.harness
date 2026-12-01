;;;; files-api.lisp --- the DeepSeek Files API transport
;;;;
;;;; Port of `common/files-api.ts`.  One client serves both wire protocols: the
;;;; endpoint differs, the authentication header differs, and the file object a
;;;; response carries differs, so the protocol is a slot rather than a subclass.
;;;;
;;;;   file object  (:id "…" :bytes N :created-at N :filename "…"
;;;;                   :purpose :user-data [:expires-at N])
;;;;   file page    (:data #(OBJECT…) [:first-id "…"] [:last-id "…"]
;;;;                   :has-more BOOLEAN)
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The transport is a value
;;;;     `fetch` is a platform global upstream.  Here the client holds a function
;;;;     and the caller supplies it; see HTTP.LISP.  `redirect: 'error'` is not
;;;;     modelled by that seam, so a host that follows redirects has to refuse
;;;;     them itself before the bearer token can leave the origin.
;;;;
;;;;   The multipart body is built here
;;;;     `FormData` and `Blob` are platform classes.  A body is octets in this
;;;;     port, so the one multipart document this client sends — two or three
;;;;     text fields and one file part — is written out with its boundary.
;;;;
;;;;   `Date.parse` is one RFC 3339 reader
;;;;     The Messages protocol dates a file with an ISO string.  `Date.parse`
;;;;     accepts far more spellings than a provider sends; this reader accepts
;;;;     `YYYY-MM-DDTHH:MM:SS[.fff][Z|±HH:MM]` and answers NIL for anything else,
;;;;     which the caller turns into the same invalid-response failure a failed
;;;;     `Date.parse` produced.
;;;;
;;;;   A query value is percent-encoded here
;;;;     `URLSearchParams` does it upstream.  The values this client sends are a
;;;;     provider-issued file id, a number, and one of two ordering words, so the
;;;;     two encodings agree on every value it can produce; a space would be
;;;;     written `%20` here where the original writes `+`, and both decode to a
;;;;     space.
;;;;
;;;;   Errors are this package's own condition
;;;;     `DeepSeekFilesError extends LlmError` and carries the provider's
;;;;     classification text beside it.  That is a condition subclass here, built
;;;;     by a function for the reason EIKONAL.HARNESS.LLM.LLM's own constructor is: SBCL
;;;;     allocates a condition without running INITIALIZE-INSTANCE.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; Provider limits
;;; ---------------------------------------------------------------------------

(defconstant +min-file-expiry-seconds+ 3600
  "Minimum provider-supported file lifetime.")

(defconstant +max-file-expiry-seconds+ 2592000
  "Maximum provider-supported file lifetime.")

(defconstant +max-file-upload-bytes+ 134217728
  "Maximum Files API upload size, 128 MiB.")

(defconstant +max-stored-file-count+ 10000
  "Current per-key file-count quota.")

(defconstant +max-stored-file-bytes+ 26843545600
  "Current per-key storage quota, 25 GiB.")

(alexandria:define-constant +files-path+ "/files"
  :test #'equalp
  :documentation "The resource path every Files API operation hangs off.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

;;; ---------------------------------------------------------------------------
;;; Failure
;;; ---------------------------------------------------------------------------

(define-condition deepseek-files-error (eikonal.harness.native.llm:llm-error)
  ((detail :initarg :detail :reader deepseek-files-error-detail))
  (:documentation
   "A Files API operation failure with its HTTP status retained for recovery.

DETAIL is the provider's own error fields joined, kept only so quota recovery
can classify a failure; nothing renders it to a user."))

(defun %files-error-code (status)
  "The stable code one Files API HTTP status maps to."
  (cond ((or (= status 401) (= status 403)) "AUTH")
        ((= status 429) "RATE_LIMIT")
        ((>= status 500) "SERVER")
        (t "FILES_API")))

(defun %make-files-error (message status detail)
  "Build one DEEPSEEK-FILES-ERROR."
  (make-condition 'deepseek-files-error
                  :message message
                  :code (%files-error-code status)
                  :status status
                  :detail detail))

(defun is-files-quota-error (condition)
  "Whether CONDITION reports a provider storage or file-count quota.

Such a failure may recover from one bounded remote cleanup and one upload retry,
which is why the classification is a predicate rather than a code."
  (and (typep condition 'deepseek-files-error)
       (let ((detail (deepseek-files-error-detail condition)))
         (cl-ppcre:scan "(?i)(?:quota|storage|stored files|file count|too many files)" detail))))

;;; ---------------------------------------------------------------------------
;;; The file object
;;; ---------------------------------------------------------------------------

(defun file-object-id (object)
  "The provider file identifier OBJECT carries."
  (getf object :id))

(defun file-object-bytes (object)
  "The byte length OBJECT reports."
  (getf object :bytes))

(defun file-object-created-at (object)
  "When OBJECT's file was created, in Unix seconds."
  (getf object :created-at))

(defun file-object-filename (object)
  "The name OBJECT was uploaded under."
  (getf object :filename))

(defun file-object-purpose (object)
  "The purpose OBJECT declares, :USER-DATA for both protocols.

Chat Completions reports it; Messages omits it, and this client synthesizes the
same value so a caller reads one shape."
  (getf object :purpose))

(defun file-object-expires-at (object)
  "When OBJECT expires, in Unix seconds, or NIL when the provider omits it.

Chat Completions reports an expiry; Messages omits it, and the caller derives one
from the upload's creation time and the requested lifetime."
  (getf object :expires-at))

(defun file-page-data (page)
  "The file objects PAGE carries."
  (getf page :data))

(defun file-page-first-id (page)
  "The first cursor PAGE carries, or NIL."
  (getf page :first-id))

(defun file-page-last-id (page)
  "The last cursor PAGE carries, or NIL."
  (getf page :last-id))

(defun file-page-has-more (page)
  "Whether another page follows PAGE."
  (getf page :has-more))

(defun %invalid-response (operation)
  "The failure a malformed OPERATION response is reported as."
  (eikonal.harness.native.llm:make-llm-error
   (format nil "DeepSeek Files API returned an invalid ~a response." operation)
   "INVALID_RESPONSE"))

(defun %wire-object-p (value)
  "Whether VALUE is a JSON object rather than an array, a scalar, or null."
  (eikonal.harness.util.json:json-object-p value))

(defun %wire-field (value name)
  "The field NAME VALUE carries, or NIL when VALUE is not an object.

A JSON object here is a plist keyed by strings, which GETF cannot read; see
EIKONAL.HARNESS.UTIL.JSON.  A non-object answers NIL rather than signalling, which is the
original's optional chaining: a provider that fills a field with a scalar is
read as stating nothing rather than as a malformed response."
  (if (%wire-object-p value)
      (eikonal.harness.util.json:json-object-field value name)
      nil))

(defun %wire-nullish (value)
  "VALUE with JSON null read as absent.

A provider field the wire type spells `T | null' — a stream's `choices', a
delta's `tool_calls', a cache counter — states null to mean absent, which is what
the original's `??' reads.  JSON null is the symbol `NULL' here, a value a plain
read would treat as present."
  (if (eikonal.harness.util.json:json-null-p value) nil value))

(defun %wire-field-stated-p (value name)
  "Whether VALUE states NAME, whether or not the entry's value is NIL.

NIL is JSON false on the wire, so a value read cannot tell a stated false from an
absent field; this is the original's `Object.hasOwn'."
  (and (%wire-object-p value)
       (nth-value 1 (eikonal.harness.util.json:json-object-field value name))))

(defun %wire-cursor (client value name)
  "The cursor VALUE states as NAME, with Messages' stated null read as absent.

Messages omits a cursor rather than stating null, and its reader maps a stated
null to absent — the original's `wire.first_id ?? undefined'.  Chat Completions
passes the value through, so a stated null there is refused by the string test
that follows."
  (let ((cursor (%wire-field value name)))
    (if (and (eq (%client-protocol client) :messages)
             (eikonal.harness.util.json:json-null-p cursor))
        nil
        cursor)))

(defun %set-wire-field (object name value)
  "OBJECT with its NAME entry bound to VALUE.

A wire object's keys are strings, so SETF GETF cannot address them: the plist's
entries would have to be walked with EQUAL.  The entry is replaced in place when
it is already there and appended otherwise, which is what a JavaScript object
does when a property is assigned."
  (let ((cell (loop for tail on object by #'cddr
                    when (equal (car tail) name) return tail)))
    (if cell
        (progn (setf (second cell) value) object)
        (nconc object (list name value)))))

(defun %parse-file-object (value operation)
  "The file object VALUE states in the Chat Completions shape."
  (unless (%wire-object-p value)
    (error (%invalid-response operation)))
  (let ((id (%wire-field value "id"))
        (object (%wire-field value "object"))
        (bytes (%wire-field value "bytes"))
        (created-at (%wire-field value "created_at"))
        (filename (%wire-field value "filename"))
        (purpose (%wire-field value "purpose"))
        (expires-at (%wire-field value "expires_at")))
    (unless (and (and (stringp id) (plusp (length id)))
                 (equal object "file")
                 (%non-negative-integer-p bytes)
                 (%non-negative-integer-p created-at)
                 (and (stringp filename) (plusp (length filename)))
                 (equal purpose "user_data")
                 (or (null expires-at) (%non-negative-integer-p expires-at)))
      (error (%invalid-response operation)))
    (list* :id id
           :bytes bytes
           :created-at created-at
           :filename filename
           :purpose :user-data
           (when expires-at (list :expires-at expires-at)))))

(defun %parse-messages-file (value operation)
  "The file object VALUE states in the Messages shape.

The Messages wire object names its fields differently and dates its file with a
string, so it is normalized into the Chat Completions shape rather than read
directly.  An omitted expiration is not read as permanence: the caller derives a
deadline from the upload's creation time."
  (unless (%wire-object-p value)
    (error (%invalid-response operation)))
  (let ((created-at (%parse-instant-seconds (%wire-field value "created_at"))))
    (unless (and (equal (%wire-field value "type") "file")
                 (stringp (%wire-field value "mime_type"))
                 (integerp created-at)
                 (<= (abs created-at) +max-safe-integer+))
      (error (%invalid-response operation)))
    (%parse-file-object
     (list "id" (%wire-field value "id")
           "object" "file"
           "bytes" (%wire-field value "size_bytes")
           "created_at" created-at
           "filename" (%wire-field value "filename")
           "purpose" "user_data")
     operation)))

;;; ---------------------------------------------------------------------------
;;; Timestamps
;;; ---------------------------------------------------------------------------

(defun %digits-at (text start end)
  "The integer TEXT holds from START below END, or NIL when it is not all digits."
  (when (and (<= end (length text)) (< start end))
    (let ((value 0))
      (loop for index from start below end
            for digit = (digit-char-p (char text index))
            do (if digit
                   (setf value (+ (* value 10) digit))
                   (return-from %digits-at nil)))
      value)))

(defparameter +month-names+ #("Jan" "Feb" "Mar" "Apr" "May" "Jun"
                              "Jul" "Aug" "Sep" "Oct" "Nov" "Dec")
  "The three-letter month names an RFC 1123 HTTP date uses.")

(defun %parse-http-date-seconds (text)
  "TEXT as whole Unix seconds when it is an RFC 1123 HTTP date, else NIL.

`Sun, 06 Nov 1994 08:49:37 GMT` is the form an HTTP `Retry-After` header uses
when it states an instant rather than a number of seconds, and `Date.parse`
accepts it."
  (when (and (>= (length text) 29)
             (char= (char text 3) #\,)
             (char= (char text 7) #\Space)
             (char= (char text 11) #\Space)
             (char= (char text 16) #\Space)
             (char= (char text 19) #\:)
             (char= (char text 22) #\:))
    (let ((day (%digits-at text 5 7))
          (month (position (subseq text 8 11) +month-names+ :test #'string-equal))
          (year (%digits-at text 12 16))
          (hour (%digits-at text 17 19))
          (minute (%digits-at text 20 22))
          (second (%digits-at text 23 25)))
      (when (and day month year hour minute second)
        (handler-case
            (- (encode-universal-time second minute hour day (1+ month) year 0)
               2208988800)
          (error () nil))))))

(defun %parse-rfc3339-seconds (text)
  "TEXT as whole Unix seconds when it is an RFC 3339 instant, else NIL."
  (when (and (stringp text) (>= (length text) 19))
    (let ((year (%digits-at text 0 4))
          (month (%digits-at text 5 7))
          (date (%digits-at text 8 10))
          (hour (%digits-at text 11 13))
          (minute (%digits-at text 14 16))
          (second (%digits-at text 17 19)))
      (when (and year month date hour minute second
                 (char= (char text 4) #\-)
                 (char= (char text 7) #\-)
                 (member (char text 10) '(#\T #\t #\Space))
                 (char= (char text 13) #\:)
                 (char= (char text 16) #\:))
        (let ((position 19)
              (offset nil))
          (when (and (< position (length text)) (char= (char text position) #\.))
            (incf position)
            (loop while (and (< position (length text))
                             (digit-char-p (char text position)))
                  do (incf position)))
          (when (< position (length text))
            (let ((marker (char text position)))
              (cond ((or (char= marker #\Z) (char= marker #\z))
                     (setf offset 0))
                    ((or (char= marker #\+) (char= marker #\-))
                     (let ((hours (%digits-at text (1+ position) (+ position 3)))
                           (minutes (%digits-at text (+ position 4) (+ position 6))))
                       (when (and hours minutes)
                         (setf offset (* (if (char= marker #\+) 1 -1)
                                         (+ (* hours 3600) (* minutes 60))))))))))
          (when offset
            (handler-case
                (- (encode-universal-time second minute hour date month year 0)
                   2208988800
                   offset)
              (error () nil))))))))

(defun %parse-instant-seconds (text)
  "TEXT as whole Unix seconds, or NIL when it is not a timestamp this reader knows.

Two forms are accepted, which are the two `Date.parse` is asked about here: an
RFC 3339 instant, which is how the Messages protocol dates a file, and an
RFC 1123 HTTP date, which is how a `Retry-After` header states one.  `Date.parse`
is far more lenient, but every caller only needs to tell a usable timestamp from
an unusable one, and NIL plays the part NaN played there."
  (or (%parse-rfc3339-seconds text)
      (%parse-http-date-seconds text)))

;;; ---------------------------------------------------------------------------
;;; Multipart
;;; ---------------------------------------------------------------------------

(defun %octets (string)
  "STRING as UTF-8 octets."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun %form-encode (value)
  "VALUE as one `application/x-www-form-urlencoded` component.

The unreserved set is `URLSearchParams`': the alphanumerics and `*-._`.  A space
is written `%20` here where the serializer writes `+`; both decode to a space,
and no value this client sends contains one."
  (with-output-to-string (out)
    (loop for character across value
          do (if (or (digit-char-p character)
                     (char<= #\a character #\z)
                     (char<= #\A character #\Z)
                     (find character "*-._"))
                 (write-char character out)
                 (loop for byte across (%octets (string character))
                       do (format out "%~2,'0X" byte))))))

(defun %multipart-boundary ()
  "A boundary no field or file content is expected to contain."
  (format nil "----dshform~a" (cosmokit:binary-to-hex (eikonal.harness.util.crypto:random-octets 16))))

(defun %multipart-part (boundary name &optional filename content-type)
  "The header block of one multipart part.

A part is a text field unless FILENAME names a file, which is the only part of
this document that carries a content type."
  (%octets (if filename
               (format nil "--~a~c~cContent-Disposition: form-data; name=\"~a\"; filename=\"~a\"~c~cContent-Type: ~a~c~c~c~c"
                       boundary #\Return #\Newline name filename
                       #\Return #\Newline content-type #\Return #\Newline #\Return #\Newline)
               (format nil "--~a~c~cContent-Disposition: form-data; name=\"~a\"~c~c~c~c"
                       boundary #\Return #\Newline name
                       #\Return #\Newline #\Return #\Newline))))

(defun %multipart-body (boundary fields data media-type filename)
  "FIELDS and one file part written as a `multipart/form-data` body.

FIELDS is a plist of wire field name to text value, in the order the original
sets them, which is the order the provider reads."
  (let ((parts '()))
    (loop for (name value) on fields by #'cddr
          do (push (%multipart-part boundary name) parts)
             (push (%octets value) parts)
             (push (%octets (format nil "~c~c" #\Return #\Newline)) parts))
    (push (%multipart-part boundary "file" filename media-type) parts)
    (push data parts)
    (push (%octets (format nil "~c~c--~a--~c~c"
                           #\Return #\Newline boundary #\Return #\Newline))
          parts)
    (apply #'concatenate '(vector (unsigned-byte 8)) (nreverse parts))))

;;; ---------------------------------------------------------------------------
;;; The client
;;; ---------------------------------------------------------------------------

(defun %header-plist (plist)
  "PLIST as wire header names: a symbol key spelled by its downcased name."
  (loop for (key value) on plist by #'cddr
        append (list (if (stringp key) key (string-downcase (symbol-name key))) value)))

(defclass deepseek-files-client ()
  ((base-url :initarg :base-url :reader %client-base-url)
   (api-key :initarg :api-key :reader %client-api-key)
   (fetch :initarg :fetch :initform #'no-http-transport :reader %client-fetch)
   (protocol :initarg :protocol :reader %client-protocol))
  (:documentation
   "A direct Files client retaining the configured URL root.

The root is normalized once, at construction, so a Messages endpoint's `/v1`
suffix is not duplicated by an operation and a Chat Completions endpoint's
trailing slashes cannot produce a doubled separator."))

(defun make-deepseek-files-client (&key base-url api-key protocol fetch)
  "A Files client for BASE-URL under one API-KEY and PROTOCOL.

FETCH defaults to NO-HTTP-TRANSPORT, which refuses rather than pretending; a
caller that omits it is told which value is missing."
  (make-instance 'deepseek-files-client
                 :base-url (if (eq protocol :messages)
                               (messages-api-root base-url)
                               (string-right-trim "/" base-url))
                 :api-key api-key
                 :protocol protocol
                 :fetch (or fetch #'no-http-transport)))

(defun %client-path (client path)
  "PATH as an absolute URL on CLIENT's endpoint."
  (concatenate 'string (%client-base-url client) path))

(defun %files-request (client path method headers body)
  "Send one Files API request and answer its response, or signal a failure.

A transport failure becomes TRANSPORT; a non-success status becomes a
DEEPSEEK-FILES-ERROR carrying the provider's classification text, which is what
quota recovery reads."
  (let ((request (list :url (%client-path client path)
                       :method method
                       :headers (append (%header-plist (eikonal.harness.native.llm:attribution-headers))
                                        headers)
                       :body body)))
    (let ((response (handler-case (funcall (%client-fetch client) request)
                      (error (condition)
                        (error (eikonal.harness.native.llm:make-llm-error
                                (format nil "DeepSeek Files API request to ~a failed"
                                        (%client-base-url client))
                                "TRANSPORT"
                                :cause condition))))))
      (if (http-response-ok-p response)
          response
          (let* ((status (http-response-status response))
                 (parsed (handler-case (eikonal.harness.util.json:json-parse
                                        (or (http-response-body response) ""))
                           (error () nil)))
                 (message (%provider-error-message parsed))
                 (detail (%provider-error-detail parsed)))
            (error (%make-files-error
                    (or message (format nil "DeepSeek Files API error (HTTP ~a)" status))
                    status
                    detail)))))))

(defun %provider-error-message (value)
  "The provider's message text in VALUE, or NIL when it states none."
  (let ((error (%wire-field value "error")))
    (when (%wire-object-p error)
      (let ((message (%wire-field error "message")))
        (and (stringp message) message)))))

(defun %provider-error-detail (value)
  "The provider's code, type, and message in VALUE, joined for classification."
  (let ((error (%wire-field value "error")))
    (if (%wire-object-p error)
        (format nil "~{~a~^ ~}"
                (remove-if #'null
                           (list (%wire-field error "code")
                                 (%wire-field error "type")
                                 (%wire-field error "message"))))
        "")))

(defun %response-json (response)
  "The JSON body RESPONSE carries, or NIL when it is not a document."
  (handler-case (eikonal.harness.util.json:json-parse (or (http-response-body response) ""))
    (error () nil)))

(defun %parse-file (client value operation)
  "The file object VALUE states, read in CLIENT's protocol's shape."
  (if (eq (%client-protocol client) :messages)
      (%parse-messages-file value operation)
      (%parse-file-object value operation)))

(defun %auth-headers (client)
  "The authentication headers CLIENT's protocol requires."
  (if (eq (%client-protocol client) :messages)
      (list "x-api-key" (%client-api-key client)
            "anthropic-version" "2023-06-01"
            "anthropic-beta" +messages-files-beta+)
      (list "authorization" (format nil "Bearer ~a" (%client-api-key client)))))

;;; ---------------------------------------------------------------------------
;;; The operations
;;; ---------------------------------------------------------------------------

(defun deepseek-files-client-upload (client data media-type filename expires-after-seconds)
  "Upload one image with an explicit expiry.

DATA is the deterministic request-version bytes, MEDIA-TYPE and FILENAME the
wire metadata, and EXPIRES-AFTER-SECONDS the requested lifetime.  Messages omits
expiry metadata, so its deadline is the upload's creation time plus that
lifetime; Chat Completions reports one and it is validated instead."
  (when (> (length data) +max-file-upload-bytes+)
    (error (eikonal.harness.native.llm:make-llm-error "DeepSeek Files API upload exceeds 128 MiB."
                                       "INVALID_REQUEST")))
  (unless (and (integerp expires-after-seconds)
               (<= +min-file-expiry-seconds+ expires-after-seconds +max-file-expiry-seconds+))
    (error (eikonal.harness.native.llm:make-llm-error
            "DeepSeek file expiry must be between 3600 and 2592000 seconds."
            "INVALID_REQUEST")))
  (let* ((boundary (%multipart-boundary))
         (messages-p (eq (%client-protocol client) :messages))
         (fields (append (unless messages-p (list "purpose" "user_data"))
                         (list "expires_after[anchor]" "created_at"
                               "expires_after[seconds]" (princ-to-string expires-after-seconds))))
         (body (%multipart-body boundary fields data media-type filename))
         (response (%files-request client +files-path+ :post
                                   (append (%auth-headers client)
                                           (list "content-type"
                                                 (format nil "multipart/form-data; boundary=~a"
                                                         boundary)))
                                   body))
         (file (%parse-file client (%response-json response) "upload")))
    (if messages-p
        (append file (list :expires-at (+ (file-object-created-at file) expires-after-seconds)))
        (progn
          (unless (file-object-expires-at file)
            (error (%invalid-response "upload")))
          file))))

(defun %query-string (client after limit order)
  "The query string CLIENT's protocol expects for one page request."
  (let ((parts '()))
    (unless (eq (%client-protocol client) :messages)
      (push (concatenate 'string "purpose=" (%form-encode "user_data")) parts))
    (when after
      (push (format nil "~a=~a"
                    (if (eq (%client-protocol client) :messages) "after_id" "after")
                    (%form-encode after))
            parts))
    (when limit
      (push (format nil "limit=~a" (%form-encode (princ-to-string limit))) parts))
    (when (and order (not (eq (%client-protocol client) :messages)))
      (push (format nil "order=~a" (%form-encode order)) parts))
    (format nil "~{~a~^&~}" (nreverse parts))))

(defun deepseek-files-client-list (client &key after limit order)
  "List one page of files.

Ordering applies only to Chat Completions; Messages owns its page order, and a
null cursor is omitted rather than carried as an absent identifier."
  (let* ((query (%query-string client after limit order))
         (response (%files-request client (concatenate 'string +files-path+ "?" query)
                                   :get (%auth-headers client) nil))
         (value (%response-json response)))
    (unless (%wire-object-p value)
      (error (%invalid-response "list")))
    (let ((object (%wire-field value "object"))
          (data (%wire-field value "data"))
          (first-id (%wire-cursor client value "first_id"))
          (last-id (%wire-cursor client value "last_id"))
          (has-more (%wire-field value "has_more")))
      (unless (and (or (eq (%client-protocol client) :messages) (equal object "list"))
                   (vectorp data)
                   ;; `typeof has_more !== 'boolean'' refuses null and absence
                   ;; alike, so presence is asked before the value.
                   (%wire-field-stated-p value "has_more")
                   (or (eq has-more t) (null has-more))
                   (or (null first-id) (stringp first-id))
                   (or (null last-id) (stringp last-id)))
        (error (%invalid-response "list")))
      (append (list :data (map 'vector (lambda (item) (%parse-file client item "list")) data))
              (when (stringp first-id) (list :first-id first-id))
              (when (stringp last-id) (list :last-id last-id))
              (list :has-more (eq has-more t))))))

(defun deepseek-files-client-retrieve (client file-id)
  "Retrieve one file object."
  (let ((response (%files-request client
                                  (concatenate 'string +files-path+ "/"
                                               (%form-encode file-id))
                                  :get (%auth-headers client) nil)))
    (%parse-file client (%response-json response) "retrieve")))

(defun deepseek-files-client-delete (client file-id)
  "Delete one provider file."
  (let ((response (%files-request client
                                  (concatenate 'string +files-path+ "/"
                                               (%form-encode file-id))
                                  :delete (%auth-headers client) nil)))
    (let ((value (%response-json response)))
      (unless (%wire-object-p value)
        (error (%invalid-response "delete")))
      (let ((id (%wire-field value "id"))
            (object (%wire-field value "object"))
            (deleted (%wire-field value "deleted"))
            (type (%wire-field value "type")))
        (unless (and (equal id file-id)
                     (if (eq (%client-protocol client) :messages)
                         (equal type "file_deleted")
                         (and (equal object "file") (eq deleted t))))
          (error (%invalid-response "delete"))))))
  nil)
