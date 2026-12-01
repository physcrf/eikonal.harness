;;;; suite.lisp --- the native fs_read slice's checks
;;;;
;;;; A real local backend (mounted from the port's own fs-local service) is
;;;; injected into the native tool.  The cases pin the three answers a read can
;;;; give: content, an FS_NOT_FOUND failure, and a refusal over the configured
;;;; maximum — each carried by the registry's outcome projection, not by this
;;;; system.

(in-package #:eikonal.harness.native.tool-fs/tests)

(def-suite fs-read-suite
  :description "Native fs_read: injected capability, reads, and FS outcome mapping.")

(in-suite fs-read-suite)

(defvar *scratch-dirs* '())
(defvar *counter* 0)

(defun scratch-root ()
  "A checkout-local scratch root.

The temporary directory is not usable here: a sandboxed /tmp can be read-only, and
pointing TMPDIR into the checkout breaks three discovery suites that derive their
roots from it.  .scratch-home/ is the checkout's gitignored scratch area."
  (merge-pathnames "../../.scratch-home/native-fs/"
                   (asdf:system-source-directory "eikonal.harness.native.tool-fs")))

(defun make-scratch-dir ()
  (let ((path (merge-pathnames
               (format nil "case-~6,'0x/" (incf *counter*))
               (ensure-directories-exist (scratch-root)))))
    (ensure-directories-exist path)
    (push (namestring path) *scratch-dirs*)
    path))

(defun cleanup-scratch ()
  (dolist (dir *scratch-dirs*)
    (ignore-errors (uiop:delete-directory-tree (uiop:ensure-directory-pathname dir)
                                               :validate t :if-does-not-exist :ignore)))
  (setf *scratch-dirs* '())
  0)

(defun write-file (dir name text)
  (let ((path (merge-pathnames name dir)))
    (with-open-file (out path :direction :output :if-exists :supersede
                              :if-does-not-exist :create)
      (write-string text out))
    path))

(defun a-composition (&key (max-bytes 1024))
  "DIR, FS, REGISTRY, SERVICE, CONTEXT: a real backend behind a native tool."
  (let* ((dir (make-scratch-dir))
         (ctx (cordis:make-context))
         (fs (progn
               (cordis:context-plugin ctx 'eikonal.harness.fs.fs-local:local-file-system
                                      (list :cwd (namestring dir)))
               (cordis:context-get ctx eikonal.harness.fs.fs:+fs-service-name+)))
         (registry (progn
                     (cordis:context-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
                     (cordis:context-plugin ctx 'eikonal.harness.core.tools:tool-runtime '())
                     (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+)))
         (service (make-fs-read-tool
                   :filesystem fs
                   :registry registry
                   :context ctx
                   :configuration (make-fs-config (list :max-bytes max-bytes)))))
    (values dir fs registry service)))

(defun execute (registry path)
  (eikonal.harness.core.tools:tool-runtime-execute
   registry
   (list :call-id "c1"
         :name +fs-read-tool-name+
         :arguments (list "file_path" path)
         :signal (make-abort-signal))
   :result-form :plist))

(defun error-code (result)
  (let ((info (getf (getf result :error) :info)))
    (getf info :code)))

(test a-file-is-read-through-the-injected-capability
  (multiple-value-bind (dir fs registry service) (a-composition)
    (declare (ignore fs))
    (write-file dir "a.txt" "hello")
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let* ((result (execute registry "a.txt"))
             (value (getf result :value)))
        (is (not (getf result :is-error)))
        (is (equal "hello" (nth-value 0 (json-object-field value "content"))))
        (is (= 5 (nth-value 0 (json-object-field value "size")))))
      (context-stop context))))

(test a-missing-file-projects-to-fs-not-found
  (multiple-value-bind (dir fs registry service) (a-composition)
    (declare (ignore dir fs))
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((result (execute registry "nope.txt")))
        (is (eq t (getf result :is-error)))
        (is (equal "FS_NOT_FOUND" (error-code result))))
      (context-stop context))))

(test a-file-over-the-configured-maximum-is-refused
  (multiple-value-bind (dir fs registry service) (a-composition :max-bytes 2)
    (declare (ignore fs))
    (write-file dir "big.txt" "hello")
    (let ((context (make-service-context :services (list service))))
      (context-start context)
      (let ((result (execute registry "big.txt")))
        (is (eq t (getf result :is-error)))
        (is (equal "FS_TOO_LARGE" (error-code result))))
      (context-stop context))))

(test deactivation-withdraws-the-tool
  (multiple-value-bind (dir fs registry service) (a-composition)
    (declare (ignore dir fs))
    (let ((context (make-service-context :services (list service)))
          (names (lambda ()
                   (loop for schema across
                         (eikonal.harness.core.tools:tool-runtime-schemas registry)
                         collect (getf schema :name)))))
      (context-start context)
      (is (member +fs-read-tool-name+ (funcall names) :test #'equal))
      (context-stop context)
      (is (not (member +fs-read-tool-name+ (funcall names) :test #'equal))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests fs-read-suite "Native fs_read tool" :cleanup #'cleanup-scratch)
