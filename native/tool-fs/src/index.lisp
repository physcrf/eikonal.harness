;;;; index.lisp --- the native fs_read tool
;;;;
;;;; P2's second slice (docs/native-roadmap.md): a filesystem capability, injected
;;;; as the `file-system' object the port already defines, behind a native tool.
;;;; The interesting part is the boundary: an FS failure is an ordinary condition,
;;;; and the registry's outcome projection turns it into the structured tool
;;;; failure the model sees — this slice proves that path without a single
;;;; cordis symbol.
;;;;
;;;; Differences from the ported `read' tool, stated so the slice is not mistaken
;;;; for parity: whole-file text only (no line windowing), no streaming threshold,
;;;; no image reads, and no `fs/observed' emit.  The tool is registered as
;;;; `fs_read', a native name, so mounting it beside `read' is a duplicate-name
;;;; error rather than a silent shadow.

(in-package #:eikonal.harness.native.tool-fs)

(defconfig fs-config
  ((max-bytes :type :positive-integer :default 262144
              :documentation "Largest file this deployment reads.")))

(alexandria:define-constant +fs-read-tool-name+ "fs_read"
  :test #'equalp
  :documentation "The tool name this slice registers.")

(defun %parameters ()
  (list "file_path"
        (list "type" "string" "required" t
              "description" "Path to read, resolved by the filesystem backend.")))

(defun %output-schema ()
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "path" (list "type" "string" "required" t)
              "content" (list "type" "string" "required" t)
              "size" (list "type" "integer" "required" t))))

(defun %render (arguments value)
  (declare (ignore arguments))
  (let ((path (nth-value 0 (json-object-field value "path")))
        (content (nth-value 0 (json-object-field value "content"))))
    (vector (list :type :text
                  :text (format nil "~a~%~a" path content)))))

(define-service fs-read-tool
    (:documentation
     "The native fs_read tool.

FILESYSTEM is the injected capability (the `file-system' object); REGISTRY and
CONTEXT are the composition root's, as in the todo slice.  A failure is signalled
as the FS condition the capability raised, so the registry's projection — not this
system — decides the wire shape the model sees.")
  ((filesystem :initarg :filesystem :reader fs-read-tool-filesystem)
   (registry :initarg :registry :reader fs-read-tool-registry)
   (registration-context :initarg :context :reader fs-read-tool-registration-context)
   (configuration :initarg :configuration :reader fs-read-tool-configuration)
   (disposer :initform nil :accessor fs-read-tool-disposer)))

(defun %execute (service arguments exec)
  (let* ((path (nth-value 0 (json-object-field arguments "file_path")))
         (filesystem (fs-read-tool-filesystem service))
         (signal (execution-signal exec))
         (target (file-system-resolve filesystem path :signal signal))
         (info (file-system-stat filesystem target signal))
         (limit (fs-config-max-bytes (fs-read-tool-configuration service))))
    (when (and info (fs-info-size info) (> (fs-info-size info) limit))
      (error (make-fs-error
              (format nil "file is ~d bytes; this deployment reads at most ~d"
                      (fs-info-size info) limit)
              +fs-too-large-code+)))
    (let ((text (file-system-read-text filesystem target signal)))
      (list "path" (fs-target-display-path target)
            "content" text
            "size" (length text)))))

(defmethod activate ((service fs-read-tool))
  (let ((definition
          (define-tool
            (list :name +fs-read-tool-name+
                  :description "Read a UTF-8 text file and return its contents."
                  :parameters (%parameters)
                  :output (list :schema (%output-schema) :render #'%render)
                  :execute (lambda (arguments exec)
                             (%execute service arguments exec))))))
    (setf (fs-read-tool-disposer service)
          (tool-runtime-register (fs-read-tool-registry service)
                                 (fs-read-tool-registration-context service)
                                 definition))
    service))

(defmethod deactivate ((service fs-read-tool))
  (let ((disposer (fs-read-tool-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (fs-read-tool-disposer service) nil))
    (values)))
