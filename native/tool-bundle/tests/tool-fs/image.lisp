;;;; image.lisp --- the `read_image' tool
;;;;
;;;; Port of `tests/read-image.spec.ts'.  Extension routing, extension-less
;;;; content sniffing, the strict image-modality gate, durable commit and
;;;; image-block rendering, deployment admission failures, and the regression that
;;;; `read' keeps its text-only contract.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The store and the model catalog are local fixtures
;;;;     The original mounts `dsh-attachment-local' and a fake LLM adapter.  The
;;;;     provider is not ported (LOG.MD §4.3), so the cases mount a recording
;;;;     in-memory store that echoes the reference it is asked for; the model
;;;;     catalog is a local adapter registered with the real LLM runtime, so the
;;;;     exact-model gate is exercised for real.
;;;;   The nested PTC-mode case is not ported
;;;;     It drives `run_code' through a fake PTC runtime; `native/tools' covers that
;;;;     transport itself, and the image tool's contribution is the two content
;;;;     blocks `imageReadContent' already answers as a pure value.
;;;;   The host-path case is not ported
;;;;     An extension-less attachment object path needs a provider that owns host
;;;;     files (`imageHostPath'); the fixture store is in-memory, so it has none.

(in-package #:eikonal.harness.native.tool-fs/tests)

(in-suite fs-suite)

;;; ---------------------------------------------------------------------------
;;; Bytes and the sniffing helpers
;;; ---------------------------------------------------------------------------

(defparameter *png-signature-bytes* #(137 80 78 71 13 10 26 10)
  "The PNG signature, followed by one IHDR byte in the cases below.")

(defun octets (text)
  "TEXT's UTF-8 bytes as a general vector."
  (sb-ext:string-to-octets text :external-format :utf-8))

;;; ---------------------------------------------------------------------------
;;; The recording image store
;;; ---------------------------------------------------------------------------

(defclass fake-image-store (attachment-store)
  ((saves :initform '() :accessor %saves)
   (fail-with :initform nil :accessor %fail-with)
   (options :initarg :options :initform '() :reader %options))
  (:documentation
   "An in-memory attachment store: SAVE-IMAGE echoes a reference over the declared
media type and the configured dimensions, and FAIL-WITH scripts a storage fault.
Its policy and geometry ride the constructor's OPTIONS plist, as every native
service's configuration does."))

(defun %store-option (store key default)
  "STORE's OPTIONS member KEY, or DEFAULT when it states none."
  (let ((value (getf (%options store) key)))
    (if (null value) default value)))

(defmethod attachment-store-image-limits ((store fake-image-store))
  (list :max-image-bytes (%store-option store :max-image-bytes 1024)
        :max-images-per-message 4
        :max-message-image-bytes (%store-option store :max-image-bytes 1024)
        :max-image-pixels (%store-option store :max-image-pixels 1000000)
        :max-image-dimension (%store-option store :max-image-dimension 2000)
        :media-types (%store-option store :media-types
                                    (vector "image/png" "image/jpeg"
                                            "image/webp" "image/gif"))))

(defmethod attachment-store-validate-image ((store fake-image-store) input)
  (declare (ignore store input))
  nil)

(defmethod attachment-store-save-image ((store fake-image-store) input)
  (when (getf (%options store) :fail-with)
    (error (getf (%options store) :fail-with)))
  (when (%fail-with store)
    (error (%fail-with store)))
  (when (%store-option store :mismatch nil)
    ;; The fixture cannot decode bytes, so a scripted disagreement stands in for
    ;; the real store's signature-versus-decoded-format check.
    (error (make-condition 'attachment-error
                           :code :image-type-mismatch
                           :message "Declared image type does not match its bytes.")))
  (setf (%saves store) (append (%saves store) (list input)))
  (let ((input-media (save-image-attachment-media-type input)))
    (unless (member input-media
                    (coerce (image-attachment-limits-media-types
                             (attachment-store-image-limits store))
                            'list)
                    :test #'string=)
      (error (make-condition 'attachment-error
                             :code :image-type-mismatch
                             :message "Declared image type does not match its bytes.")))
    (append (list :attachment-id (format nil "sha256:~d" (length (%saves store)))
                  :media-type input-media
                  :bytes (length (save-image-attachment-data input))
                  :width (%store-option store :width 1)
                  :height (%store-option store :height 1))
            (let ((name (save-image-attachment-name input)))
              (when name (list :name name)))
            (let ((original (%store-option store :original-dimensions nil)))
              (when original (list :original-dimensions original))))))

;;; ---------------------------------------------------------------------------
;;; The model catalog adapter
;;; ---------------------------------------------------------------------------

(defclass catalog-adapter (llm-adapter)
  ((models :initarg :models :reader %models))
  (:documentation "An exact-route fake whose declared modalities are scripted."))

(defmethod adapter-list-models ((adapter catalog-adapter) provider)
  (declare (ignore provider))
  (coerce (%models adapter) 'vector))

(defmethod adapter-resolve-model ((adapter catalog-adapter) provider model
                                  &optional signal)
  (declare (ignore signal))
  (let ((resolved (find model (%models adapter)
                        :key (lambda (entry) (field entry "id")) :test #'equal)))
    (append (list :provider provider :id model
                  :name (or (and resolved (field resolved "name")) model))
            (let ((modalities (and resolved (field resolved "input-modalities"))))
              (when modalities (list :input-modalities (coerce modalities 'vector)))))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun boot-image (&key (attachments t) (llm t) (store-config '()))
  "Mount the deployment a `read_image' case runs inside, answering the record."
  (let* ((root (make-scratch-dir "dsh-tool-fs-img-"))
         (ctx (host:make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-local-backend ctx :cwd root)
    ;; Since 0.2.1 the filesystem tools require the working-directory service.
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-native-working-directory ctx)
    (when attachments
      (plug ctx 'native-context-plugin
            (list :services (list (make-instance 'fake-image-store
                                                 :name :fake-image-store
                                                 :options store-config))
                  :provide (list (cons :fake-image-store
                                       +attachments-service-name+)))))
    (when llm
      (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
      (llm-register-adapter
       ctx (list "visual")
       (make-instance 'catalog-adapter
                      :models (list (list "provider" "visual" "id" "vision-model"
                                          "name" "Vision"
                                          "input-modalities" #(:text :image))
                                    (list "provider" "visual" "id" "text-model"
                                          "name" "Text"
                                          "input-modalities" #(:text))
                                    (list "provider" "visual" "id" "legacy-model"
                                          "name" "Legacy")))))
    (list :ctx ctx :root root :fiber (mount-tool-fs ctx))))

(defun image-owner (root &key (model "vision-model"))
  "A structural calling agent whose fallback route names MODEL.

The route comes from the agent's own options, which is the original's
`requestHeader() ?? options' fallback with no header logged yet."
  (let ((id (format nil "tool-fs-img-~d" (incf *agent-counter*))))
    (list :options (append (list :provider "visual")
                           (when model (list :model model)))
          :session (session-create
                    id
                    :header (list :version +session-format-version+
                                  :id id
                                  :created-at 0 :is-seeded nil :cwd root)))))

;;; ---------------------------------------------------------------------------
;;; imageMediaTypeForPath / sniffImageMediaType / imageRefFromValue
;;; ---------------------------------------------------------------------------

(test image-media-type-for-path-maps-the-four-extensions-case-insensitively
  (is (equal "image/png" (image-media-type-for-path "a.png")))
  (is (equal "image/jpeg" (image-media-type-for-path "a.JPG")))
  (is (equal "image/jpeg" (image-media-type-for-path "b.jpeg")))
  (is (equal "image/webp" (image-media-type-for-path "c.webp")))
  (is (equal "image/gif" (image-media-type-for-path "d.Gif")))
  (is (null (image-media-type-for-path "note.txt")))
  (is (null (image-media-type-for-path "png"))))

(test sniff-identifies-each-supported-container-from-its-signature
  (is (equal "image/png" (sniff-image-media-type (concatenate 'vector
                                                              *png-signature-bytes*
                                                              #(0)))))
  (is (equal "image/jpeg" (sniff-image-media-type #(255 216 255 224))))
  (is (equal "image/gif" (sniff-image-media-type (octets "GIF87a..."))))
  (is (equal "image/gif" (sniff-image-media-type (octets "GIF89a..."))))
  (is (equal "image/webp" (sniff-image-media-type (octets (format nil "RIFF~c~c~c~cWEBPVP8 "
                                                                      #\Nul #\Nul #\Nul #\Nul))))))

(test sniff-returns-nil-for-other-bytes-incomplete-signatures-and-other-riff
  (is (null (sniff-image-media-type (vector))))
  (is (null (sniff-image-media-type (octets "plain text"))))
  (is (null (sniff-image-media-type #(137 80 78))))
  (is (null (sniff-image-media-type #(255 216))))
  (is (null (sniff-image-media-type (octets "GIF90a"))))
  (is (null (sniff-image-media-type (octets (format nil "RIFF~c~c~c~cWAVE"
                                                    #\Nul #\Nul #\Nul #\Nul)))))
  (is (null (sniff-image-media-type (octets "RIFF")))))

(test image-ref-from-value-rebrands-with-and-without-the-optional-members
  (let ((base (list "attachmentId" "sha256:00" "mediaType" "image/png"
                    "bytes" 1 "width" 1 "height" 1)))
    (is (same (list :attachment-id "sha256:00" :media-type "image/png"
                    :bytes 1 :width 1 :height 1)
              (image-ref-from-value base)))
    (is (same (list :attachment-id "sha256:00" :media-type "image/png"
                    :bytes 1 :width 1 :height 1 :name "a.png")
              (image-ref-from-value (append base (list "name" "a.png")))))
    (is (same (list :attachment-id "sha256:00" :media-type "image/png"
                    :bytes 1 :width 1 :height 1
                    :original-dimensions (list :width 4 :height 2))
              (image-ref-from-value
               (append base (list "originalDimensions"
                                  (list "width" 4 "height" 2))))))))

(test format-names-one-multiplier-when-both-axes-round-the-same
  (is (search "image/png image, 2x1 px, 7 bytes (downscaled from 4x2 px; multiply coordinates by 2.00 to locate features in the original file)"
              (format-image-read-output
               "/img/red.png"
               (list "attachmentId" "sha256:feed" "mediaType" "image/png" "bytes" 7
                     "width" 2 "height" 1
                     "originalDimensions" (list "width" 4 "height" 2))))))

(test format-names-per-axis-multipliers-when-the-ratios-differ
  (is (search "downscaled from 5x2 px; multiply x coordinates by 2.50 and y coordinates by 2.00 to locate features in the original file"
              (format-image-read-output
               "/img/photo.jpg"
               (list "attachmentId" "sha256:feed" "mediaType" "image/jpeg" "bytes" 9
                     "width" 2 "height" 1
                     "originalDimensions" (list "width" 5 "height" 2))))))

;;; ---------------------------------------------------------------------------
;;; The conditional registration
;;; ---------------------------------------------------------------------------

(test read-image-is-absent-without-a-mounted-store-and-appears-with-one
  ;; The Cordis plugin registered `read_image' inside a `context-inject' child, so
  ;; the tool appeared when a store mounted afterwards.  A native service reads
  ;; the store as a constructor argument, so the gate is the composition: no store
  ;; at mount means no tool, a supplied store means the tool is present.
  (let* ((without (boot-image :attachments nil))
         (absence-ctx (getf without :ctx))
         (absence-names (lambda ()
                          (sort (copy-list (schema-names absence-ctx)) #'string<))))
    (is (same '("edit" "read" "write") (funcall absence-names)))
    (is (null (schema-of absence-ctx "read_image")))
    (let ((result (call absence-ctx "read_image" (list "file_path" "a.png"))))
      (is (getf result :is-error))
      (is (search "unknown tool \"read_image\"" (text result))))
    ;; A composition that supplies the store mounts the tool.
    (let* ((with (boot-image))
           (ctx (getf with :ctx))
           (fiber (getf with :fiber)))
      (is (same '("edit" "read" "read_image" "write")
                (sort (copy-list (schema-names ctx)) #'string<)))
      ;; Disposing the whole plugin withdraws every tool, read_image included.
      (host:fiber-dispose fiber)
      (is (same '() (sort (copy-list (schema-names ctx)) #'string<))))))

(test read-image-defensively-refuses-execution-without-a-store
  (let* ((bench (boot-image :attachments nil))
         (ctx (getf bench :ctx)))
    (register-read-image-tool ctx (tool-fs-services ctx))
    (let ((result (call ctx "read_image" (list "file_path" "a.png"))))
      (is (getf result :is-error))
      (is (search "no attachment service is mounted" (text result))))))

(test read-image-declares-parallel-safe-and-presents-a-read-family-card
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx)))
    (is (same (list :kind :parallel)
              (tool-runtime-execution-mode
               (registry-of ctx)
               (list :name "read_image" :arguments (list "file_path" "a.png")
                     :signal (make-abort-signal)))))
    (is (same (list :card :generic :title "Read image shot.png" :kind :read
                    :locations (vector (list :path "shot.png")))
              (present-call-of ctx "read_image" (list "file_path" "shot.png"))))))

(test read-image-rejects-an-empty-path-and-a-non-image-extension
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx)))
    (let ((empty (call ctx "read_image" (list "file_path" "   "))))
      (is (getf empty :is-error))
      (is (search "non-empty" (text empty))))
    (let ((non-image (call ctx "read_image" (list "file_path" "notes.txt"))))
      (is (getf non-image :is-error))
      (is (search "the .txt extension does not declare a supported image format"
                  (text non-image))))))

(test read-image-refuses-a-trailing-dot-and-reads-a-dotfile-through-sniffing
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root)))
    (write-text-file (display root ".hidden") "GIF89a...")
    (let ((trailing (call ctx "read_image" (list "file_path" "foo.") :agent (image-owner root))))
      (is (getf trailing :is-error))
      (is (search "cannot read \"foo.\": the . extension does not declare a supported image format"
                  (text trailing))))
    (let ((dotfile (call ctx "read_image" (list "file_path" ".hidden") :agent (image-owner root))))
      (is (not (getf dotfile :is-error)))
      (is (equal "image/gif" (field (field (getf dotfile :value) "image") "mediaType")))
      (is (equal ".hidden" (field (field (getf dotfile :value) "image") "name"))))))

(test read-image-refuses-extension-less-bytes-that-are-not-an-image
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root)))
    (write-text-file (display root "notes") "plain text, not an image")
    (let ((result (call ctx "read_image" (list "file_path" (display root "notes"))
                        :agent (image-owner root))))
      (is (getf result :is-error))
      (is (search "the file content is not a supported image format" (text result))))))

(test read-image-commits-the-bytes-and-renders-the-envelope-beside-an-image-block
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "red.png")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (not (getf result :is-error)))
      (is (= 2 (length (getf result :content))))
      (let ((image (aref (getf result :content) 1)))
        (is (eq :image (getf image :type)))
        (is (equal "image/png" (getf (getf image :attachment) :media-type)))
        (is (equal 1 (getf (getf image :attachment) :width)))
        (is (equal 1 (getf (getf image :attachment) :height)))
        (is (equal "red.png" (getf (getf image :attachment) :name))))
      (is (string= (format-image-read-output path (list "attachmentId" "sha256:1"
                                                        "mediaType" "image/png"
                                                        "bytes" 13 "width" 1 "height" 1))
                   (text result))))))

(test read-image-persists-the-path-only-in-presentation-meta
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "red.png")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (same (list "path" path) (getf result :meta))))))

(test the-strict-image-modality-gate-refuses-a-non-image-route
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "red.png")))
    (write-text-file path "PNG-ish bytes")
    (dolist (model '("text-model" "legacy-model" "unknown-model"))
      (let ((result (call ctx "read_image" (list "file_path" path)
                          :agent (image-owner root :model model))))
        (is (getf result :is-error))
        (is (search "does not declare image input" (text result)))))
    (let ((no-route (call ctx "read_image" (list "file_path" path)
                          :agent (image-owner root :model nil))))
      (is (getf no-route :is-error))
      (is (search "route could not be resolved" (text no-route))))))

(test the-image-gate-refuses-when-no-llm-service-is-mounted
  (let* ((bench (boot-image :llm nil))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "red.png")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (getf result :is-error))
      (is (search "route could not be resolved" (text result))))))

(test read-image-refuses-a-media-type-the-deployment-does-not-accept
  (let* ((bench (boot-image :store-config (list :media-types (vector "image/jpeg"))))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "red.png")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (getf result :is-error))
      (is (search "image/png images are not accepted by this deployment"
                  (text result))))))

(test read-image-projects-an-attachment-normalization-refusal
  ;; The attachment layer names the obstacle; read_image must project that
  ;; sentence instead of rethrowing the internal condition.
  (let* ((condition (make-condition 'attachment-error
                                    :code :attachment-write-failed
                                    :message "the 16-bit PNG cannot be converted to the normalized 8-bit sRGB form in this build; convert it to an 8-bit PNG/JPEG/WebP and retry"))
         (bench (boot-image :store-config (list :fail-with condition)))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "wide.png")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (getf result :is-error))
      (is (search "16-bit PNG" (text result))))))

(test read-image-explains-a-declared-actual-media-type-mismatch
  (let* ((bench (boot-image :store-config (list :mismatch t)))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "wrong.jpg")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (getf result :is-error))
      (is (search "the .jpg extension declares image/jpeg" (text result)))
      (is (search "rename the file to match its actual format" (text result))))))

(test read-image-names-the-on-disk-dimensions-when-storage-downscales
  (let* ((bench (boot-image :store-config (list :width 2 :height 1
                                                :original-dimensions (list :width 4 :height 2))))
         (ctx (getf bench :ctx))
         (root (getf bench :root))
         (path (display root "red.png")))
    (write-text-file path "PNG-ish bytes")
    (let ((result (call ctx "read_image" (list "file_path" path)
                        :agent (image-owner root))))
      (is (not (getf result :is-error)))
      (is (search "multiply coordinates by 2.00 to locate features in the original file"
                  (text result))))))

(test read-image-reports-a-missing-file-and-a-directory-target
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root)))
    (sb-posix:mkdir (display root "folder.png") #o700)
    (let ((missing (call ctx "read_image" (list "file_path" (display root "absent.png"))
                         :agent (image-owner root))))
      (is (getf missing :is-error))
      (is (search "not found" (text missing))))
    (let ((directory (call ctx "read_image" (list "file_path" (display root "folder.png"))
                           :agent (image-owner root))))
      (is (getf directory :is-error))
      (is (search "not a regular file" (text directory))))))

(test read-keeps-its-text-only-contract
  (let* ((bench (boot-image))
         (ctx (getf bench :ctx))
         (root (getf bench :root)))
    (write-bytes (display root "red.png") #(0 1 2))
    (write-text-file (display root "note.txt") (format nil "hello~%world"))
    (let ((binary (call ctx "read" (list "file_path" (display root "red.png"))
                        :agent (image-owner root))))
      (is (getf binary :is-error))
      (is (search "binary file" (text binary))))
    (let ((note (call ctx "read" (list "file_path" (display root "note.txt"))
                      :agent (image-owner root :model "text-model"))))
      (is (not (getf note :is-error)))
      (is (search "1: hello" (text note)))
      (is (search "<type>file</type>" (text note))))))
