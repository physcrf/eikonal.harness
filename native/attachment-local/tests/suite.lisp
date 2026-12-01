;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   The module is mounted as a native service
;;;;     The original loads the Cordis plugin `local-attachment-store' with its
;;;;     configuration.  Here BOOT-FIBER constructs LOCAL-ATTACHMENT-STORE from the
;;;;     row's configuration and mounts it through the compat bridge with
;;;;     `:provide nil': the provider publishes no service of its own, and the
;;;;     attachment seam's key is the tree row's to map, so the fixture keeps the
;;;;     instance it built.  A refused configuration fails the bridge's
;;;;     activation, which is what the configuration case observes on the fiber.
;;;;   The direct-construction case drives the lifecycle
;;;;     The original constructs the class to prove the constructor's range check.
;;;;     The native class resolves its configuration in ACTIVATE, so the case
;;;;     calls ACTIVATE on the instance it built: the same programmatic path, with
;;;;     the refusal in the lifecycle that a mount would run.

(in-package #:eikonal.harness.native.attachment-local/tests)

(def-suite attachment-local-suite
  :description "The local attachment backend: digests, publication, files, and the service.")

(in-suite attachment-local-suite)

;;; ---------------------------------------------------------------------------
;;; Structural comparison and errors
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a batch of references or a
vector of chunks would never match what the provider produced.  Conses and strings
it already compares pairwise."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (every #'same a b)))
        (t (equal a b))))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun error-code (thunk)
  "The attachment code THUNK signals, or NIL when it returns or signals otherwise."
  (handler-case (progn (funcall thunk) nil)
    (attachment-error (condition) (attachment-error-code condition))
    (error () :other)))

;;; ---------------------------------------------------------------------------
;;; Octets
;;; ---------------------------------------------------------------------------

(defun digest-ref (data &optional name)
  "A normalized image reference for DATA, with an optional NAME."
  (append (list :attachment-id (format nil "sha256:~a" (sha256-hex data))
                :media-type "image/png"
                :bytes (length data)
                :width 8
                :height 8)
          (when name (list :name name))))

(defun octets (string)
  "STRING's UTF-8 octets."
  (sb-ext:string-to-octets string :external-format :utf-8))

(defun octets-of (code)
  "One octet vector holding CODE repeated 3 times."
  (make-array 3 :element-type '(unsigned-byte 8) :initial-element code))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun make-scratch-dir ()
  "Create a fresh directory under the temporary directory and answer its path."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/dsh-attachment-local-~6,'0x" base (incf *counter*))
        when (handler-case (progn (ensure-directories-exist
                                   (uiop:ensure-directory-pathname path))
                                  t)
               (error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((stats (handler-case (sb-posix:lstat path)
                 (sb-posix:syscall-error () nil))))
    (when stats
      (let ((mode (sb-posix:stat-mode stats)))
        (cond ((sb-posix:s-islnk mode) (sb-posix:unlink path))
              ((sb-posix:s-isdir mode)
               (let ((base (uiop:ensure-directory-pathname path)))
                 (dolist (entry (append (uiop:directory-files base)
                                        (uiop:subdirectories base)))
                   (remove-tree (strip-slashes (namestring entry)))))
               ;; Published objects are read-only; a directory's own mode does not
               ;; stop a descendant file's removal, but a read-only parent would.
               (sb-posix:chmod path #o700)
               (sb-posix:rmdir path))
              (t (sb-posix:unlink path))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun permission-bits (path)
  "PATH's permission bits, without the file-type bits."
  (logand (sb-posix:stat-mode (sb-posix:lstat path)) #o777))

(defun read-octets (path)
  "PATH's complete contents as one octet vector."
  (with-open-file (stream path :element-type '(unsigned-byte 8))
    (let ((buffer (make-array (file-length stream) :element-type '(unsigned-byte 8))))
      (subseq buffer 0 (read-sequence buffer stream)))))

(defun drain-chunks (reader)
  "Every chunk READER answers, as a list."
  (loop for chunk = (funcall reader)
        while chunk
        collect chunk))

;;; ---------------------------------------------------------------------------
;;; Mounting the native provider
;;; ---------------------------------------------------------------------------

(defun attachment-root (directory)
  "The versioned storage root inside DIRECTORY."
  (format nil "~a/attachments/v1" (strip-slashes directory)))

(defun boot-fiber (config)
  "Mount the native provider with CONFIG and answer (VALUES CTX STORE FIBER).

The instance is constructed from the row's own configuration and mounted through
the compat bridge with `:provide nil': the attachment seam's key is the tree
row's to map through the adapter's `:provide' alist, so the fixture keeps the
instance it built rather than reading it back from a context key.  A refused
configuration fails the bridge's activation, so the fiber carries the reason and
this answers it without signalling."
  (let ((ctx (cordis:make-context))
        (store (make-instance 'local-attachment-store :configuration config)))
    (values ctx store
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list store) :provide nil)))))

(defun boot (config)
  "Load the provider with CONFIG and answer (VALUES CTX STORE)."
  (multiple-value-bind (ctx store fiber) (boot-fiber config)
    (when (cordis:fiber-error fiber)
      (error (cordis:fiber-error fiber)))
    (values ctx store)))

(defun boot-at (directory &rest config)
  "Load the provider over DIRECTORY and answer (VALUES CTX STORE)."
  (boot (append (list :dsh-home directory) config)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status."
  (unwind-protect
       (let* ((results (run 'attachment-local-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Harness local attachment backend Common Lisp port~%"
                 passed)
         (unless passed
           (error "The harness local attachment backend test suite failed."))
         passed)
    (dolist (directory *scratch-dirs*)
      (ignore-errors (remove-tree directory)))
    (setf *scratch-dirs* '())))
