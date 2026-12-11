;;;; read-image.lisp --- the model-facing `read_image' tool
;;;;
;;;; Port of `fs/tool-fs/src/read-image.ts'.  Commits a PNG/JPEG/WebP/GIF file to
;;;; the mounted attachment store.  A path without a file extension is identified
;;;; from its file signature, while the attachment service's full decode stays
;;;; authoritative.  The mounted filesystem owns path resolution and read access;
;;;; names only declare media type.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Bytes are a general vector of (UNSIGNED-BYTE 8)
;;;;     `Uint8Array' is this port's general octet vector, which is what the
;;;;     filesystem seam's READ-BYTES already answers, so the signature matchers
;;;;     index it directly.
;;;;   An attachment reference is a keyword-keyed plist
;;;;     `ImageAttachmentRef' is an in-memory value, so IMAGE-REF-FROM-VALUE
;;;;     re-keys the canonical value's wire members onto the seam's own
;;;;     vocabulary, which is what SAVE-IMAGE returns.
;;;;   `AttachmentError' is this port's condition
;;;;     The attachment seam's ATTACHMENT-ERROR carries a keyword code; the
;;;;     seventeen message arms keep their exact upstream wording and the codes
;;;;     they route on.
;;;;   `ctx.get("llm")' is an injected llm runtime instance
;;;;     The exact-model gate reads LLM-RESOLVE-MODEL-INFO through the runtime's
;;;;     own context, which resolves the route's declared input modalities without
;;;;     this package depending on the adapter registry.
;;;;   `toFixed(2)' is a fixed-format number
;;;;     The coordinate multiplier is rendered with two decimals as upstream's
;;;;     `toFixed(2)' does.

(in-package #:eikonal.harness.native.tool-fs)

(defparameter +image-extensions+
  (let ((table (make-hash-table :test #'equal)))
    (dolist (entry '((".png" . "image/png")
                     (".jpg" . "image/jpeg")
                     (".jpeg" . "image/jpeg")
                     (".webp" . "image/webp")
                     (".gif" . "image/gif")))
      (setf (gethash (car entry) table) (cdr entry)))
    table)
  "Extensions `read_image' accepts; magic-byte validation at the attachment
service stays authoritative.")

(defparameter +png-signature+ #(137 80 78 71 13 10 26 10)
  "The PNG file signature.")

(defparameter +jpeg-signature+ #(255 216 255)
  "The JPEG file signature prefix.")

(defun %matches-bytes (data offset expected)
  "Whether DATA carries EXPECTED at OFFSET."
  (loop for index from 0 below (length expected)
        always (and (< (+ offset index) (length data))
                    (= (aref data (+ offset index)) (aref expected index)))))

(defun %matches-ascii (data offset value)
  "Whether DATA carries the ASCII VALUE at OFFSET."
  (loop for index from 0 below (length value)
        always (and (< (+ offset index) (length data))
                    (= (aref data (+ offset index))
                       (char-code (char value index))))))

(defun sniff-image-media-type (data)
  "Identify the media type declared by a supported image file signature.

Answers the detected supported media type, or NIL for other bytes."
  (cond ((%matches-bytes data 0 +png-signature+) "image/png")
        ((%matches-bytes data 0 +jpeg-signature+) "image/jpeg")
        ((or (%matches-ascii data 0 "GIF87a") (%matches-ascii data 0 "GIF89a"))
         "image/gif")
        ((and (%matches-ascii data 0 "RIFF") (%matches-ascii data 8 "WEBP"))
         "image/webp")
        (t nil)))

(alexandria:define-constant +image-value-schema+ (list "type" "object" "additionalProperties" nil "required" t
        "properties"
        (list "attachmentId" (list "type" "string" "required" t)
              "mediaType" (list "type" "string" "required" t
                                "enum" (vector "image/png" "image/jpeg"
                                               "image/webp" "image/gif"))
              "bytes" (list "type" "integer" "required" t)
              "width" (list "type" "integer" "required" t)
              "height" (list "type" "integer" "required" t)
              "name" (list "type" "string")
              "originalDimensions"
              (list "type" "object" "additionalProperties" nil
                    "properties"
                    (list "width" (list "type" "integer" "required" t)
                          "height" (list "type" "integer" "required" t)))))
  :test #'equalp
  :documentation "The structured image outcome declared by the `read_image' output schema.")

(defun image-media-type-for-path (file-path)
  "Map a model-supplied path to its declared image media type by extension."
  (let* ((slash (max (or (position #\/ file-path :from-end t) -1)
                     (or (position #\\ file-path :from-end t) -1)))
         (base (subseq file-path (1+ slash)))
         (dot (position #\. base :from-end t)))
    (when dot
      (gethash (string-downcase (subseq base dot)) +image-extensions+))))

(defun %extension-for-path (file-path)
  "FILE-PATH's extension including its dot, or the empty string.

A dotfile's leading dot is not an extension; a trailing dot is."
  (let* ((slash (max (or (position #\/ file-path :from-end t) -1)
                     (or (position #\\ file-path :from-end t) -1)))
         (base (subseq file-path (1+ slash)))
         (dot (position #\. base :from-end t)))
    (if (and dot (plusp dot)) (subseq base dot) "")))

;;; ---------------------------------------------------------------------------
;;; The gates
;;; ---------------------------------------------------------------------------

(defun assert-image-capable-route (exec requested-path llm)
  "Enforce the strict image-capability gate for the calling route.

Resolves the session's latest routed provider/model and requires the exact
resolved route to declare `image' input explicitly.  LLM is the injected llm
runtime instance (or NIL when this composition mounts none); LLM-RESOLVE-MODEL-INFO
is a context-taking function, so the runtime's own context is the
constructor-injected equivalent of the plugin's `ctx.get("llm")'."
  (let* ((routed (%routed-config exec))
         (options (%agent-options exec))
         (provider (or (and routed (getf routed :provider)) (getf options :provider)))
         (model (or (and routed (getf routed :model)) (getf options :model))))
    (when (or (null provider) (null model) (null llm))
      (image-refusal "cannot read \"~a\" as an image: the current model route could not be resolved"
                     requested-path))
    (let* ((active (llm-resolve-model-info (host:service-ctx llm) provider model
                                           (execution-signal exec)))
           (modalities (getf active :input-modalities)))
      ;; MODALITIES is the LLM seam's keyword vector (`#(:text :image)'), not a
      ;; list of the wire spellings: MEMBER cannot read it and STRING= would never
      ;; match a keyword.
      (unless (and modalities (find :image modalities))
        (image-refusal
         "cannot read \"~a\" as an image: model \"~a\" does not declare image input; switch to an image-capable model to read images"
         requested-path model)))))

(defun %assert-deployment-accepts (attachments media-type display-path)
  "Refuse a media type outside the deployment's accepted set."
  (let ((media-types (image-attachment-limits-media-types
                      (attachment-store-image-limits attachments))))
    (unless (member media-type (coerce media-types 'list) :test #'string=)
      (image-refusal "cannot read \"~a\": ~a images are not accepted by this deployment"
                     display-path media-type))))

;;; ---------------------------------------------------------------------------
;;; Projection
;;; ---------------------------------------------------------------------------

(defun %wire-field (value key)
  "KEY's value in the canonical VALUE plist."
  (json-object-field value key))

(defun image-ref-from-value (image)
  "Re-brand a structured image outcome into the durable attachment reference an
`ImageBlock' carries."
  (append (list :attachment-id (%wire-field image "attachmentId")
                :media-type (%wire-field image "mediaType")
                :bytes (%wire-field image "bytes")
                :width (%wire-field image "width")
                :height (%wire-field image "height"))
          (let ((name (%wire-field image "name")))
            (when name (list :name name)))
          (let ((original (%wire-field image "originalDimensions")))
            (when original
              (list :original-dimensions
                    (list :width (%wire-field original "width")
                          :height (%wire-field original "height")))))))

(defun %fixed-2 (value)
  "VALUE rendered with two decimal places, the original's `toFixed(2)'."
  (format nil "~,2f" (coerce value 'double-float)))

(defun format-image-read-output (display-path image)
  "Format an image read as the model-facing envelope beside its image block.

A downscaled read names the on-disk dimensions and the multiplier that maps
coordinates measured on the attached image back onto the original file."
  (let* ((original (%wire-field image "originalDimensions"))
         (scaled (if original
                     (let* ((width (%wire-field image "width"))
                            (height (%wire-field image "height"))
                            (ow (%wire-field original "width"))
                            (oh (%wire-field original "height"))
                            (x (%fixed-2 (/ ow width)))
                            (y (%fixed-2 (/ oh height))))
                       (format nil " (downscaled from ~dx~d px; ~a to locate features in the original file)"
                               ow oh
                               (if (string= x y)
                                   (format nil "multiply coordinates by ~a" x)
                                   (format nil "multiply x coordinates by ~a and y coordinates by ~a"
                                           x y))))
                     "")))
    (format nil "<path>~a</path>~%<type>image</type>~%<content>~%~a image, ~dx~d px, ~d bytes~a~%</content>"
            display-path
            (%wire-field image "mediaType")
            (%wire-field image "width")
            (%wire-field image "height")
            (%wire-field image "bytes")
            scaled)))

(defun image-read-content (value)
  "Project one structured image read into its envelope and image blocks."
  (vector (list :type :text :text (format-image-read-output
                                   (%wire-field value "path")
                                   (%wire-field value "image")))
          (list :type :image :attachment
                (image-ref-from-value (%wire-field value "image")))))

;;; ---------------------------------------------------------------------------
;;; The service gate
;;; ---------------------------------------------------------------------------

(defun %rethrow-image-failure (condition display-path extension declared media-type limits)
  "Map one attachment failure to its model-facing refusal, or re-signal it."
  (let ((code (attachment-error-code condition)))
    (cond
      ((eq code :image-dimension-too-large)
       (image-refusal
        "cannot read \"~a\": at least one image side exceeds the ~dpx limit; downscale the image and read the smaller copy"
        display-path (image-attachment-limits-max-image-dimension limits)))
      ((eq code :image-too-many-pixels)
       (image-refusal
        "cannot read \"~a\": the image exceeds the ~d-pixel decoded-size limit; downscale the image and read the smaller copy"
        display-path (image-attachment-limits-max-image-pixels limits)))
      ((eq code :image-too-large)
       (image-refusal
        "cannot read \"~a\": the image cannot be stored within the deployment's byte limits; downscale the image and read the smaller copy"
        display-path))
      ((eq code :attachment-write-failed)
       ;; The attachment layer now names the obstacle (16-bit PNG, GIF,
       ;; metadata, ...); project that sentence instead of special-casing one
       ;; substring and rethrowing every other re-encode failure.
       (image-refusal
        "cannot read \"~a\": ~a"
        display-path (attachment-error-message condition)))
      ((and (eq code :invalid-image) (null declared))
       (image-refusal
        "cannot read \"~a\": the bytes do not decode as a supported PNG/JPEG/WebP/GIF image; the file may be truncated or corrupt"
        display-path))
      ((not (eq code :image-type-mismatch))
       (error condition))
      ((null declared)
       (image-refusal
        "cannot read \"~a\": the file signature claims ~a, but the bytes decode as a different image format; the file may be corrupt"
        display-path media-type))
      (t
       (image-refusal
        "cannot read \"~a\": the ~a extension declares ~a, but the bytes use a different image format; rename the file to match its actual format if it is PNG/JPEG/WebP/GIF, or convert it to one of those formats"
        display-path extension media-type)))))

(defun %save-read-image (attachments target data media-type extension declared limits)
  "Durably commit DATA and answer the reference, mapping any refusal."
  (handler-case
      (attachment-store-save-image
       attachments
       (list :data data
             :media-type media-type
             :name (%basename (fs-target-display-path target))))
    (attachment-error (condition)
      (%rethrow-image-failure condition (fs-target-display-path target)
                              extension declared media-type limits))))

;;; ---------------------------------------------------------------------------
;;; The typed value
;;; ---------------------------------------------------------------------------
;;; The body owns the structure; TOOL-VALUE->JSON turns it into the wire value
;;; once, before the output schema, the renderer, and the durable log see it.

(defstruct (read-image-outcome
              (:constructor make-read-image-outcome
                  (&key attachment-id media-type bytes width height name original-dimensions)))
  "One committed image, as `read_image' answers it."
  (attachment-id "" :read-only t :type string)
  (media-type "" :read-only t :type string)
  (bytes 0 :read-only t :type integer)
  (width 0 :read-only t :type integer)
  (height 0 :read-only t :type integer)
  (name nil :read-only t)
  ;; A `(:width W :height H)' plist when the read was downscaled, else NIL.
  (original-dimensions nil :read-only t))

(defstruct (read-image-value (:constructor make-read-image-value (path image)))
  "One `read_image' outcome: the display path and its committed image."
  (path "" :read-only t :type string)
  (image nil :read-only t))

(defmethod tool-value->json ((value read-image-outcome))
  "Convert VALUE to the `image' object the output schema declares."
  (append
   (list "attachmentId" (read-image-outcome-attachment-id value)
         "mediaType" (read-image-outcome-media-type value)
         "bytes" (read-image-outcome-bytes value)
         "width" (read-image-outcome-width value)
         "height" (read-image-outcome-height value))
   (let ((name (read-image-outcome-name value)))
     (when name (list "name" name)))
   (let ((original (read-image-outcome-original-dimensions value)))
     (when original
       (list "originalDimensions"
             (list "width" (getf original :width)
                   "height" (getf original :height)))))))

(defmethod tool-value->json ((value read-image-value))
  "Convert VALUE to the `read_image' wire value."
  (list "path" (read-image-value-path value)
        "image" (tool-value->json (read-image-value-image value))))

(defun %image-value (target ref)
  "The structured `read_image' outcome for TARGET and its committed REF."
  (make-read-image-value
   (fs-target-display-path target)
   (make-read-image-outcome
    :attachment-id (image-attachment-ref-attachment-id ref)
    :media-type (image-attachment-ref-media-type ref)
    :bytes (image-attachment-ref-bytes ref)
    :width (image-attachment-ref-width ref)
    :height (image-attachment-ref-height ref)
    :name (image-attachment-ref-name ref)
    :original-dimensions (image-attachment-ref-original-dimensions ref))))

;;; ---------------------------------------------------------------------------
;;; The definition
;;; ---------------------------------------------------------------------------

(defparameter +image-description+
  (concatenate
   'string
   "Read a PNG/JPEG/WebP/GIF file and return the image itself. "
   "A path without a file extension is accepted; the format is detected from the file content, so normalized attachment paths can be passed directly without copying or renaming. "
   "Harness validates supported images before the next model request and admits a clean source byte-for-byte; this build refuses an image it would have to re-encode (a GIF, a 16-bit raster, one carrying metadata, or one over the normalized pixel budget). Use this tool directly instead of installing image libraries or creating thumbnails merely to inspect an image. "
   "Independent files may be read concurrently in small batches. Requires the current model to accept image input.")
  "The `read_image' tool description, verbatim.")

(defparameter +image-output-schema+
  (list "type" "object" "additionalProperties" nil
        "properties"
        (list "path" (list "type" "string" "required" t)
              "image" +image-value-schema+))
  "The `read_image' output contract, as the author value-schema DSL spells it.")

(defun %read-image-execute (ctx args exec services)
  "The `read_image' body: every pre-read gate, then the read, commit, and value.

SERVICES is the plist of the injected filesystem, attachment store, and llm
runtime; a missing store still refuses defensively for a direct caller."
  (let ((file-path (%wire args "file_path")))
    (when (%blank-p file-path)
      (image-refusal "file_path must be a non-empty string"))
    (let ((extension (%extension-for-path file-path))
          (declared (image-media-type-for-path file-path))
          (attachments (getf services :attachments)))
      (when (and (null declared) (plusp (length extension)))
        (image-refusal
         "cannot read \"~a\": the ~a extension does not declare a supported image format; read_image accepts PNG/JPEG/WebP/GIF files, including extension-less files in those formats"
         file-path extension))
      (when (null attachments)
        (image-refusal
         "cannot read \"~a\" as an image: no attachment service is mounted"
         file-path))
      (when declared
        (%assert-deployment-accepts attachments declared file-path))
      (assert-image-capable-route exec file-path (getf services :llm))
      (multiple-value-bind (target info)
          (resolve-regular-read-target ctx (getf services :fs) exec file-path)
        (let* ((fs (getf services :fs))
               (limits (attachment-store-image-limits attachments))
               (byte-cap (min (image-attachment-limits-max-image-bytes limits)
                              (image-attachment-limits-max-message-image-bytes limits)))
               (data (file-system-read-bytes fs target byte-cap (execution-signal exec)))
               (media-type (or declared (sniff-image-media-type data))))
          (when (null media-type)
            (image-refusal
             "cannot read \"~a\": the file content is not a supported image format; read_image accepts PNG/JPEG/WebP/GIF"
             (fs-target-display-path target)))
          (unless declared
            (%assert-deployment-accepts attachments media-type
                                        (fs-target-display-path target)))
          (let ((ref (%save-read-image attachments target data media-type
                                       extension declared limits)))
            (host:context-emit ctx 'fs/observed target
                                 (list :kind :present :version (fs-info-version info))
                                 (%actor exec))
            (%image-value target ref)))))))

(defun %present-read-image-call (args)
  "Present one pending call: a read-family card on the image file."
  (list :card :generic
        :title (format nil "Read image ~a" (%wire args "file_path"))
        :kind :read
        :locations (vector (list :path (%wire args "file_path")))))

(define-tool read-image
    (:name "read_image" :safety :read
     :slots ((ctx) (filesystem) (attachments) (llm)))
  ((file-path string :required t :wire "file_path"
              :description "Path to the image file, resolved by the filesystem backend."))
  (%read-image-execute
   (read-image-tool-ctx tool)
   (list "file_path" (read-image-args-file-path args))
   exec
   (list :fs (read-image-tool-filesystem tool)
         :attachments (read-image-tool-attachments tool)
         :llm (read-image-tool-llm tool))))

(defun read-image-tool-definition (ctx services)
  "Build the registry-ready `read_image' definition from CTX and SERVICES."
  (tool-definition-plist
   (make-read-image-tool
    :ctx ctx
    :filesystem (getf services :fs)
    :attachments (getf services :attachments)
    :llm (getf services :llm)
    :description +image-description+
    :parameters (list "file_path"
                      (list "type" "string" "required" t
                            "description" "Path to the image file, resolved by the filesystem backend."))
    :output (list
             :schema +image-output-schema+
             :render (lambda (args value)
                       (declare (ignore args))
                       (image-read-content value))
             :presentation-meta (lambda (args value)
                                  (declare (ignore args))
                                  (list "path" (json-object-field value "path"))))
    :is-concurrency-safe (lambda (args) (declare (ignore args)) t)
    :present-call #'%present-read-image-call)))

(defun register-read-image-tool (ctx services)
  "Register the `read_image' tool into the injected tool registry.

The composing service owns the attachments gate: it calls this only when an
attachment store instance was supplied, so the tool exists only while a durable
store is composed.  Execution still re-checks the store for a direct caller and
gates on the calling route's declared image input.  Answers the registration
disposer."
  (tool-runtime-register
   (getf services :tools)
   ctx
   (read-image-tool-definition ctx services)))
