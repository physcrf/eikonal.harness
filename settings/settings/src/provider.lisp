;;;; provider.lisp --- the file-backed settings provider, in this package
;;;;
;;;; The service half of `packages/settings/settings-file/src/index.lisp', moved here as
;;;; the last step of folding that package into `settings'.  The document shapes, the
;;;; reconcile rule, and the exclusive create already live in FILE-LAYER.LISP and
;;;; LEGACY.LISP; what remains is the service that reads, writes, and publishes one
;;;; document.
;;;;
;;;; Differences from the original:
;;;;   The plugin is named `settings-file'
;;;;     The package this moved from registered `file-settings-provider'.  Keeping two
;;;;     packages from registering one plugin name would make the composition's registry
;;;;     order decide which service a row got, so the merged provider has its own name and
;;;;     the driver's row names it.
;;;;   There is no watcher
;;;;     An external edit is folded in when the next write reconciles from disk, which is
;;;;     the boundary the moved code already documented.
;;;;   There is no YAML
;;;;     The document is JSON; a non-JSON path is refused rather than read as something it
;;;;     is not.

(in-package #:eikonal.harness.settings.settings)

(defparameter +default-file-document-name+ "settings.json"
  "The document name the provider reads when the configuration states no path.")

(defparameter +file-provider-config-schema+
  (schemastery:schema-object
   (list :path (schemastery:schema-string)
         :dsh-home (schemastery:schema-string)))
  "The provider's configuration shape.")

(defclass provider-config ()
  ((path :initarg :path :initform nil :reader provider-config-path)
   (dsh-home :initarg :dsh-home :initform nil :reader provider-config-dsh-home))
  (:documentation
   "The settings-file provider's resolved configuration, as an object.

The loader still hands the service a plist; MAKE-PROVIDER-CONFIG is the one
boundary that reads it, so the provider body never sees the wire shape."))

(defun provider-config-p (value)
  "Whether VALUE is a PROVIDER-CONFIG."
  (typep value 'provider-config))

(defun make-provider-config (config)
  "Read CONFIG (provider-config or plist) into a PROVIDER-CONFIG."
  (if (provider-config-p config)
      config
      (make-instance 'provider-config
                     :path (object-field config :path)
                     :dsh-home (object-field config :dsh-home))))

(defun resolve-file-document (config)
  "CONFIG resolved to the document's absolute path.

An explicit `:path' wins; otherwise the document lives at `<harness home>/settings.json'.
A path whose extension is not `.json' is refused, because this port cannot read the YAML
document the original accepted."
  (let* ((config (make-provider-config config))
         (path (or (provider-config-path config)
                   (eikonal.harness.util.home-paths:join-path
                    (eikonal.harness.util.home-paths:resolve-dsh-home
                     (provider-config-dsh-home config))
                    +default-file-document-name+)))
         (filename (eikonal.harness.util.home-paths:normalize-path path))
         (extension (pathname-type filename)))
    (unless (and extension (string-equal extension "json"))
      (error 'settings-document-error
             :filename filename
             :tail "must be JSON; this port has no YAML reader"))
    filename))

(defun read-file-document (filename)
  "FILENAME's text and whether it was there."
  (if (uiop:file-exists-p filename)
      (values (uiop:read-file-string filename) t)
      (values nil nil)))

(defun parse-file-document (filename text)
  "TEXT parsed as the seam's document, refusing what is not an object.

A freshly created document is empty rather than `{}' — that is how the exclusive create
makes it — so blank text is the empty document, not a parse failure."
  (if (or (null text)
          (zerop (length (string-trim '(#\Space #\Tab #\Newline #\Return) text))))
      (return-from parse-file-document +empty-object+))
  (let ((root (eikonal.harness.util.json:json-parse text)))
    (unless (consp root)
      (error 'settings-document-error
             :filename filename
             :tail "must be a JSON object"))
    (document-from-json root)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice settings-file (settings)
    ((filename :initform nil :accessor settings-file-filename)
     (text :initform nil :accessor settings-file-text)
     (provider-config :initform nil :accessor settings-file-provider-config))
  :config (lambda (config)
            (schemastery:schema-validate +file-provider-config-schema+ config))
  :documentation
  "File-backed settings provider, registered as the `settings' service.

The document is JSON at FILENAME, defaulting to `settings.json' under the harness home.
TEXT caches the raw text of the last successfully parsed or persisted document and is NIL
while the file is absent; a reload whose content equals this cache is a no-op, which is
also the self-write suppression.")

(defmethod initialize-instance :before ((provider settings-file) &key config &allow-other-keys)
  "Read the provider configuration and resolve its document path once."
  (let ((config (make-provider-config config)))
    (setf (settings-file-provider-config provider) config)
    (setf (settings-file-filename provider) (resolve-file-document config))))

(defmethod settings-provider-writable-p ((provider settings-file))
  "The local document is always writable through SETTINGS-UPDATE."
  (declare (ignore provider))
  t)

(defmethod settings-provider-document-path ((provider settings-file))
  "The resolved document path, exposed to local configuration surfaces."
  (settings-file-filename provider))

(defmethod settings-provider-prepare-document ((provider settings-file))
  "Materialize an absent owner-only document, then answer its resolved path."
  (let ((filename (settings-file-filename provider)))
    (ensure-directories-exist (uiop:pathname-directory-pathname filename))
    (eikonal.harness.util.atomic-write:with-file-lock (filename)
      (when (create-exclusive-file filename)
        (setf (settings-file-text provider) "")
        (settings-publish provider +empty-object+)))
    filename))

(defmethod settings-provider-load ((provider settings-file))
  "Read the document, or answer the empty object while the file is absent."
  (multiple-value-bind (text present) (read-file-document (settings-file-filename provider))
    (if present
        (let ((document (parse-file-document (settings-file-filename provider) text)))
          (setf (settings-file-text provider) text)
          document)
        (progn
          (setf (settings-file-text provider) nil)
          +empty-object+))))

(defmethod settings-provider-persist ((provider settings-file) ns section)
  "Store NS's SECTION, folding in whatever is on disk first.

The replacement is atomic and owner-only, and the cache is updated to what was committed
so the next reconcile recognises this provider's own write."
  (let* ((filename (settings-file-filename provider))
         (cached (settings-file-text provider)))
    (ensure-directories-exist (uiop:pathname-directory-pathname filename))
    (eikonal.harness.util.atomic-write:with-file-lock (filename)
      (multiple-value-bind (disk present) (read-file-document filename)
        (let ((action (file-layer-reconcile-action cached present disk)))
          (when (eq (object-field action :action) :publish)
            (setf (settings-file-text provider) disk)
            (settings-publish provider (if (object-field action :empty)
                                           +empty-object+
                                           (parse-file-document filename disk))))))
      (let* ;; An empty document is the empty list here: DOCUMENT-TO-JSON spells it.
          ((current (if (settings-file-text provider)
                        (parse-file-document filename (settings-file-text provider))
                        '()))
             (output (eikonal.harness.util.json:json-stringify
                      (file-layer-rendered-document current (string ns) section))))
        (eikonal.harness.util.atomic-write:write-file-atomic filename output :mode #o600 :dir-mode #o700)
        (setf (settings-file-text provider) output)))))

;;; ---------------------------------------------------------------------------
;;; The one-time legacy import
;;; ---------------------------------------------------------------------------

(defun legacy-documents-present (directory)
  "The legacy document names DIRECTORY holds, in preference order."
  (loop for name in +legacy-document-names+
        for candidate = (eikonal.harness.util.home-paths:join-path directory name)
        when (uiop:file-exists-p candidate)
          collect candidate))

(defun import-legacy-document (provider &optional (home nil))
  "Import an older deployment's settings document once, answering the outcome.

HOME is the harness home to look in, defaulting to the directory the provider's own
document lives in.  The legacy text is parsed **before** anything is written, so a
malformed document cannot leave an empty target behind; the copy is then created
exclusively and owner-only, and the provider reconciles to it."
  (let* ((directory (or home
                        (uiop:pathname-directory-pathname
                         (settings-file-filename provider))))
         (filename (settings-file-filename provider)))
    (cond
      ((uiop:file-exists-p filename) (list :imported nil :reason :present))
      (t
       (let* ((present (legacy-documents-present directory))
              (outcome (legacy-import-outcome nil present)))
         (cond
           ((not (object-field outcome :imported)) outcome)
           (t
            (let ((text (uiop:read-file-string (object-field outcome :name) :external-format :utf-8)))
              ;; Parse first: a malformed legacy document must not create the target.
              (parse-file-document (object-field outcome :name) text)
              (ensure-directories-exist (uiop:pathname-directory-pathname filename))
              (eikonal.harness.util.atomic-write:with-file-lock (filename)
                (when (create-exclusive-file filename)
                  (eikonal.harness.util.atomic-write:write-file-atomic filename text
                                                            :mode #o600 :dir-mode #o700)
                  (setf (settings-file-text provider) text)))
              (list :imported t)))))))))
