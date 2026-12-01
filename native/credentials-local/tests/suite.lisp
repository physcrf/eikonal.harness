;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.credentials-local/tests)

(def-suite credentials-local-suite
  :description "The file-backed credentials provider: layering, document, records, migration.")

(in-suite credentials-local-suite)

;;; ---------------------------------------------------------------------------
;;; Structural comparison
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a vector of record
entries would never match what the provider produced.  Conses and strings it
already compares pairwise."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        (t (equal a b))))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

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
        for path = (format nil "~a/dsh-credentials-local-~6,'0x" base (incf *counter*))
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
               (sb-posix:rmdir path))
              (t (sb-posix:unlink path))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; Files
;;; ---------------------------------------------------------------------------

(defun document-path (directory &optional (name ".credentials.json"))
  "The document path inside DIRECTORY."
  (format nil "~a/~a" (strip-slashes directory) name))

(defun read-text (path)
  "PATH's content, read as UTF-8 text."
  (with-open-file (stream path :direction :input :external-format :utf-8)
    (let ((content (make-string (file-length stream))))
      (subseq content 0 (read-sequence content stream)))))

(defun write-text (path content)
  "Write CONTENT to PATH with the process's default permissions."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defun write-document (path content)
  "Write CONTENT to PATH at 0600, as the provider itself would."
  (ensure-directories-exist path)
  (write-text path content)
  (sb-posix:chmod path #o600)
  path)

(defun permission-bits (path)
  "PATH's permission bits, without the file-type bits."
  (logand (sb-posix:stat-mode (sb-posix:lstat path)) #o777))

(defun document (path)
  "PATH read back as the port's JSON value model."
  (eikonal.harness.util.json:json-parse (read-text path)))

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun environment (&key process project user)
  "A launch-environment snapshot holding the layers the caller names.

A provided snapshot replaces the inherited environment entirely, so a test that
wants a process layer states one; a test that wants none omits it."
  (create-launch-environment-snapshot
   (list (list :source :process :values process)
         (list :source :project-env :path "/work/.env" :values project)
         (list :source :user-env :path "/home/.dsh/.env" :values user))))

(defun activation-cause (condition)
  "CONDITION with the compat adapter's native-context activation wrapper peeled away.

The native service resolves its configuration and reads its document in ACTIVATE
and signals the provider's own refusal; the compat adapter's native context start
wraps that in SERVICE-ACTIVATION-FAILED before the Cordis fiber records it.  A
failure case unwraps back to the condition the source suite asserted, so the
provider's own class and sentence stay the observable facts."
  (if (typep condition 'service-activation-failed)
      (activation-cause (service-activation-failed-cause condition))
      condition))

(defun boot-fiber (config &optional environment)
  "Mount the native provider with CONFIG and answer (VALUES CTX FIBER).

The instance is constructed from the row's own configuration and the launch
environment the caller names, then mounted through the compat bridge with the
`:provide' alist that maps its service keyword onto the seam's `credentials'
symbol.  The adapter starts the native context, so a rejected configuration or a
failing load leaves the fiber in the :FAILED state rather than signalling; this
is what a test uses when it expects a mount to go wrong."
  (let* ((ctx (cordis:make-context))
         (service (make-credentials-local-service
                   :context ctx
                   :environment environment
                   :configuration config)))
    (values ctx
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list service)
                   :provide (list (cons :credentials-local-service
                                        +credentials-service-name+)))))))

(defun host-credentials (ctx)
  "The credentials provider CTX's tree provides, resolved through the adapter.

HOST-SERVICE asks CTX and falls back to its root, which is how a sibling native
fixture resolves an instance a composition provides under the consumer-visible
key.  A missing service signals rather than answering NIL."
  (eikonal.harness.native.compat:host-service ctx +credentials-service-name+))

(defun boot (config &optional environment)
  "Load the provider with CONFIG and answer CTX, requiring the service."
  (multiple-value-bind (ctx fiber) (boot-fiber config environment)
    (when (cordis:fiber-error fiber)
      (error (activation-cause (cordis:fiber-error fiber))))
    (host-credentials ctx)
    ctx))

(defun boot-error (config &optional environment)
  "The error a mount with CONFIG failed with, or NIL when it succeeded."
  (multiple-value-bind (ctx fiber) (boot-fiber config environment)
    (declare (ignore ctx))
    (let ((error (cordis:fiber-error fiber)))
      (and error (activation-cause error)))))

(defun boot-at (directory &optional environment)
  "Load the provider over DIRECTORY's document and answer CTX."
  (boot (list :path (document-path directory)) environment))

;;; ---------------------------------------------------------------------------
;;; Committed-change sinks
;;; ---------------------------------------------------------------------------

(defun reference-updates (ctx)
  "Answer a function returning the committed references, oldest first.

The listener pushes onto a list the caller cannot reach, so the answer is a
reader rather than the list: a Common Lisp caller holds a value, and a local
variable a closure pushes onto would still read as NIL at the call site."
  (let ((seen '()))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (ref) (push ref seen)))
    (lambda () (nreverse seen))))

(defun record-updates (ctx)
  "Answer a function returning the committed record keys, oldest first."
  (let ((seen '()))
    (cordis:context-on ctx 'credentials/record-updated
                       (lambda (key) (push key seen)))
    (lambda () (nreverse seen))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status."
  (unwind-protect
       (let* ((results (run 'credentials-local-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Harness file credentials provider Common Lisp port~%"
                 passed)
         (unless passed
           (error "The harness file credentials provider test suite failed."))
         passed)
    (dolist (directory *scratch-dirs*)
      (ignore-errors (remove-tree directory)))
    (setf *scratch-dirs* '())))
