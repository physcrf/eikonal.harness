;;;; request-files.lisp --- one model request's Files state
;;;;
;;;; Port of `common/request-files.ts`.  It resolves retained images under their
;;;; own deadline, tracks which occurrence each resolved id came from, and
;;;; classifies a provider rejection well enough to invalidate exactly the
;;;; mappings the provider named and to attribute a normalized-image rejection to
;;;; the occurrences that produced it.
;;;;
;;;;   location  (:message N :image N)
;;;;   used      (:version VERSION :file-id "…" :location LOCATION)
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The per-image deadline is gone
;;;;     `using limit = deadline(this.signal, this.timeoutMs, …)` bounds one
;;;;     upload and is disposed when it settles.  A deadline exists to abandon a
;;;;     wait, and this port has no cancellation model: the store's operations
;;;;     take no signal and cannot be abandoned mid-flight.  A timer around a
;;;;     synchronous call would abort a signal nothing polls, so it is not kept.
;;;;     The configuration value it read is validated and unused; see the log.
;;;;
;;;;   The transport-activity pulse is gone
;;;;     `activity()` re-arms the caller's idle watchdog after each resolution.
;;;;     That watchdog belongs to the streaming adapters, which are synchronous
;;;;     here and have no idle window to re-arm.
;;;;
;;;;   The Unicode word-boundary test is ASCII
;;;;     `detailNamesFileId` asks whether a file id appears in the provider's
;;;;     text as a whole token, with `[\\p{L}\\p{N}_-]` as the token character
;;;;     set.  CL-PPCRE reaches the Unicode properties only through an optional
;;;;     companion system this port does not load, so the set is the ASCII one.
;;;;     Every identifier this class looks for is ASCII, so the two agree on
;;;;     every input that can occur.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun image-wire-location-message (location)
  "The conversation message index LOCATION names, counting from one."
  (getf location :message))

(defun image-wire-location-image (location)
  "The image occurrence index LOCATION names within its message, counting from one."
  (getf location :image))

(define-condition file-resolution-failure (error)
  ((cause :initarg :cause :reader file-resolution-failure-cause))
  (:documentation
   "A file upload failure eligible for request-wide inline fallback.

The cause is kept rather than rendered: a caller only asks whether the request
should be retried with inline image bytes instead.")
  (:report (lambda (condition stream)
             (format stream "DeepSeek Files API could not resolve a request image: ~a"
                     (file-resolution-failure-cause condition)))))

;;; ---------------------------------------------------------------------------
;;; Classifying a provider rejection
;;; ---------------------------------------------------------------------------

(defun %matches-p (pattern text)
  "Whether PATTERN matches TEXT, case-insensitively.

The flag is written into the pattern rather than passed as a scanner option,
because CL-PPCRE's SCAN takes no such option in every version this port may meet."
  (and (stringp text)
       (cl-ppcre:scan (concatenate 'string "(?i)" pattern) text)))

(defun %provider-rejected-normalized-image-p (detail)
  "Whether DETAIL says the provider refused bytes this harness normalized."
  (or (%matches-p "(?:unsupported|invalid|cannot read|failed to (?:decode|process)).{0,40}image" detail)
      (%matches-p "image.{0,40}(?:unsupported|invalid|cannot be decoded)" detail)))

(defun %provider-rejected-file-id-p (detail)
  "Whether DETAIL says a submitted file id is stale."
  (and (%matches-p "\\bfile(?:[_ -]?(?:id|api|not[_ -]?found|deleted|expired))?" detail)
       (or (%matches-p "(?:expired|not[_ -]?found|deleted|do(?:es)? not exist|not created under (?:this|your) account)"
                       detail)
           (%matches-p "(?:invalid.{0,20}file[_ -]?(?:id|api)|file[_ -]?(?:id|api).{0,20}invalid)"
                       detail))))

(defun %token-character-p (character)
  "Whether CHARACTER can be part of the token a file id is looked for in.

The original's `[\\p{L}\\p{N}_-]`; see the file header for why this is ASCII."
  (and character
       (or (digit-char-p character)
           (char<= #\a character #\z)
           (char<= #\A character #\Z)
           (char= character #\_)
           (char= character #\-))))

(defun %detail-names-file-id-p (detail file-id)
  "Whether DETAIL names FILE-ID as a whole token rather than inside another word.

The walk exits by RETURN-FROM because a loop's value is discarded, and the answer
is what the loop found rather than the loop itself."
  (when (and (stringp detail) (stringp file-id) (plusp (length file-id)))
    (block found
      (let ((start 0))
        (loop
          (let ((index (search file-id detail :start2 start)))
            (when (null index) (return-from found nil))
            (when (and (not (%token-character-p (if (plusp index) (char detail (1- index)) nil)))
                       (not (%token-character-p (if (< (+ index (length file-id)) (length detail))
                                                     (char detail (+ index (length file-id)))
                                                     nil))))
              (return-from found t))
            (setf start (1+ index))))))))

(defun %unique-by (items key)
  "ITEMS without duplicates under KEY, keeping the first of each.

A JavaScript `Map` built from a list keeps the first occurrence of a key and the
insertion order, which is what both callers rely on."
  (let ((seen (make-hash-table :test 'equal))
        (result '()))
    (dolist (item items (nreverse result))
      (let ((k (funcall key item)))
        (unless (gethash k seen)
          (setf (gethash k seen) t)
          (push item result))))))

(defun %stale-mappings (files detail)
  "The used occurrences one stale-id DETAIL implicates.

A detail that names exact file ids implicates only those; one that names none
implicates every distinct mapping, which is the conservative reading."
  (let* ((unique (%unique-by files
                             (lambda (file)
                               (format nil "~a~c~a"
                                       (getf (getf file :version) :variant-id)
                                       (code-char 0)
                                       (getf file :file-id)))))
         (exact (remove-if-not (lambda (file) (%detail-names-file-id-p detail (getf file :file-id)))
                               unique)))
    (if exact exact unique)))

;;; ---------------------------------------------------------------------------
;;; Attributing a normalized-image rejection
;;; ---------------------------------------------------------------------------

(defun %normalized-image-facts (file)
  "What one used occurrence says about the image it uploaded."
  (let* ((version (getf file :version))
         (attachment (getf version :attachment))
         (location (getf file :location))
         (name (or (eikonal.harness.native.llm:attachment-ref-name attachment)
                   (eikonal.harness.native.llm:attachment-ref-attachment-id attachment)))
         (colour (if (getf version :has-alpha) "sRGBA" "sRGB")))
    (format nil "\"~a\" at message ~a, image ~a (~a, 8-bit ~a, ~ax~a)"
            name
            (image-wire-location-message location)
            (image-wire-location-image location)
            (getf version :media-type)
            colour
            (getf version :width)
            (getf version :height))))

(alexandria:define-constant +normalized-image-tail+ "The provider rejected bytes already normalized by the harness; PNG, JPEG, WebP, and GIF remain supported input formats."
  :test #'equalp
  :documentation "The sentence every normalized-image diagnostic ends with.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

(defun %normalized-image-diagnostic (files provider-message provider-detail)
  "Attribute one normalized-image rejection to the occurrences that produced it.

A detail naming one file id attributes the rejection to that occurrence; a
request that uploaded exactly one image attributes it to that one; otherwise
every distinct occurrence is named as a candidate."
  (let ((exact (find-if (lambda (file) (%detail-names-file-id-p provider-detail (getf file :file-id)))
                        files)))
    (let ((target (or exact (and (= (length files) 1) (first files)))))
      (if target
          (format nil "DeepSeek rejected normalized image ~a: ~a. ~a"
                  (%normalized-image-facts target) provider-message +normalized-image-tail+)
          (let ((candidates (%unique-by files
                                        (lambda (file)
                                          (let ((location (getf file :location)))
                                            (format nil "~a~c~a~c~a"
                                                    (getf (getf file :version) :variant-id)
                                                    (code-char 0)
                                                    (image-wire-location-message location)
                                                    (code-char 0)
                                                    (image-wire-location-image location)))))))
            (format nil "DeepSeek rejected a normalized request image: ~a. Candidate images: ~{~a~^; ~}. ~a"
                    provider-message
                    (mapcar #'%normalized-image-facts candidates)
                    +normalized-image-tail+))))))

;;; ---------------------------------------------------------------------------
;;; One request's Files state
;;; ---------------------------------------------------------------------------

(defclass request-files ()
  ((files :initarg :files :reader %request-files-store)
   (connection :initarg :connection :reader %request-files-connection)
   (policy :initarg :policy :reader %request-files-policy)
   (used :initform '() :accessor %request-files-used)
   (retried :initform nil :accessor %request-files-retried))
  (:documentation
   "Files state owned by one model request, including at most one stale-id retry.

The occurrence list is what makes a rejection diagnosable: it remembers which
request version produced which provider id and where in the conversation that
occurrence sat."))

(defun make-request-files (files connection policy)
  "Files state for one request over FILES, CONNECTION, and POLICY."
  (make-instance 'request-files :files files :connection connection :policy policy))

(defun request-files-begin-attempt (state)
  "Reset occurrence tracking before serializing the next HTTP attempt."
  (setf (%request-files-used state) '())
  nil)

(defun request-files-resolve (state version location)
  "Resolve a retained image to a reusable provider id.

VERSION is the prepared request image and LOCATION the occurrence, which a
provider-rejection diagnostic uses.  A failure that is not a quota or an invalid
response becomes a FILE-RESOLUTION-FAILURE, which is what makes the caller retry
the whole request with inline image bytes."
  (let* ((reference (handler-case
                        (deepseek-file-store-ensure-uploaded (%request-files-store state)
                                                            version
                                                            (%request-files-connection state)
                                                            (%request-files-policy state))
                      (error (condition) (error 'file-resolution-failure :cause condition))))
         (file-id (upload-record-file-id (file-reference-record reference))))
    (push (list :version version :file-id file-id :location location)
          (%request-files-used state))
    file-id))

(defun request-files-retry (state detail)
  "Invalidate rejected mappings; only the first stale-id response permits another request.

Answers whether the caller should serialize and dispatch again."
  (let ((used (%request-files-used state)))
    (when (or (null used) (not (%provider-rejected-file-id-p detail)))
      (return-from request-files-retry nil))
    (dolist (file (%stale-mappings used detail))
      (deepseek-file-store-invalidate (%request-files-store state)
                                      (getf file :version)
                                      (getf file :file-id)
                                      (%request-files-connection state)))
    (when (%request-files-retried state)
      (return-from request-files-retry nil))
    (setf (%request-files-retried state) t)
    t))

(defun request-files-error-message (state status message detail)
  "Attribute a normalized-image rejection to the actual uploaded occurrences.

A rejection that is not a 400 about normalized bytes, or a request that uploaded
nothing, reports the provider's own message unchanged."
  (let ((used (%request-files-used state)))
    (if (and (= status 400) used (%provider-rejected-normalized-image-p detail))
        (%normalized-image-diagnostic used message detail)
        message)))
