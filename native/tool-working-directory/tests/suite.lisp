;;;; suite.lisp --- the suite, its fixture, and its entry point
;;;;
;;;; The fixture mounts the production AgentLoop testkit, the real local filesystem
;;;; backend, the working-directory service, and the tool — the composition the
;;;; standard preset ships, reduced to what this tool needs.

(in-package #:eikonal.harness.native.tool-working-directory/tests)

(def-suite tool-working-directory-suite
  :description "The model-facing working_directory tool: its schema, its read and cd routes, and its agent requirement.")

(in-suite tool-working-directory-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '())
(defvar *counter* 0)

(defun make-scratch-dir (&optional (prefix "dsh-wd-tool-test-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (string-right-trim "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a~6,'0x" base prefix
                           (logand (+ (incf *counter*) (random #x1000000)) #xffffff))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (push path *scratch-dirs*)
             (return path)))

(defun join (directory name)
  (format nil "~a/~a" (string-right-trim "/" directory) name))

(defun make-dir (path)
  (ensure-directories-exist (concatenate 'string path "/"))
  path)

(defun sweep ()
  (dolist (path *scratch-dirs*)
    (when (probe-file path)
      (ignore-errors
        (uiop:delete-directory-tree
         (uiop:ensure-directory-pathname (uiop:parse-native-namestring path))
         :validate t :if-does-not-exist :ignore))))
  (setf *scratch-dirs* '()))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (cordis:context-plugin ctx plugin config)
                   (cordis:context-plugin ctx plugin))))
    (when (eq :failed (cordis:fiber-state fiber))
      (cordis:fiber-await fiber))
    fiber))


(defun mount-working-directory (ctx)
  "Mount the native working-directory service under the tree's consumer key.

The service's filesystem, projection registry, and prompt registry are read from
CTX, and the compat adapter publishes the instance under
+WORKING-DIRECTORY-SERVICE-NAME+ so the tool's own context lookup resolves it."
  (let ((service
          (make-working-directory-service
           :context ctx
           :filesystem (eikonal.harness.native.compat:host-service
                        ctx eikonal.harness.native.fs:+fs-service-name+)
           :projections (eikonal.harness.native.compat:host-service
                         ctx eikonal.harness.native.session-projection:+session-projections-service-name+)
           :prompts (eikonal.harness.native.compat:host-service
                     ctx eikonal.harness.native.system-prompt:+system-prompt-service-name+)
           :warn (lambda (control &rest arguments)
                   (declare (ignore control arguments))
                   nil)
           :configuration nil)))
    (let ((fiber
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list service)
                   :provide (list (cons :working-directory-service
                                        +working-directory-service-name+))))))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber))
      service)))

(defun mount-tool (ctx)
  "Mount the native working-directory tool over the mounted service."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-working-directory-tool
                :registry (cordis:context-get ctx +tool-runtime-service-name+)
                :context ctx
                :directory (cordis:context-get ctx +working-directory-service-name+)
                :configuration (make-working-directory-tool-config '())))
         :provide nil)))

(defun mount-native-fs-local (ctx root)
  "Mount a native local backend under the fs key."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.fs-local:make-local-file-system
                :configuration (eikonal.harness.native.fs-local:validate-config
                                (list :cwd root))))
         :provide (list (cons :local-file-system
                              eikonal.harness.native.fs:+fs-service-name+)))))

(defun boot ()
  "Mount the fixture and answer a plist of CTX, ROOT, HARNESS, and SERVICE."
  (let* ((root (make-scratch-dir))
         (ctx (cordis:make-context)))
    (mount-agent-loop-test-dependencies ctx)
    (mount-native-fs-local ctx root)
    (mount-working-directory ctx)
    (mount-tool ctx)
    (let ((harness (mount-agent-loop-test-harness ctx)))
      (list :ctx ctx :root root :harness harness
            :service (cordis:context-get ctx +working-directory-service-name+)))))

(defmacro with-tool-fixture ((fixture) &body body)
  "Run BODY with FIXTURE bound to a fresh mount, disposing it afterwards."
  `(let ((,fixture (boot)))
     (unwind-protect (progn ,@body)
       (ignore-errors
         (cordis:fiber-dispose
          (cordis:context-fiber (getf ,fixture :ctx))))
       (ignore-errors
         (dolist (path (list (getf ,fixture :root)))
           (when (probe-file path)
             (uiop:delete-directory-tree
              (uiop:ensure-directory-pathname (uiop:parse-native-namestring path))
              :validate t :if-does-not-exist :ignore)))))))

(defvar *agent-counter* 0)

(defun create-agent (fixture &key cwd)
  "A production Agent over a fresh Session at CWD."
  (harness.create (getf fixture :harness)
                  (format nil "wd-tool-~d" (incf *agent-counter*))
                  '()
                  (list :cwd cwd)))

(defun registry-of (fixture)
  (cordis:context-get (getf fixture :ctx) +tool-runtime-service-name+))

;;; ---------------------------------------------------------------------------
;;; Calling
;;; ---------------------------------------------------------------------------

(defvar *call-counter* 0)

(defun call (fixture args &key agent)
  "Execute the tool through the registry and answer the final result."
  (tool-runtime-execute
   (registry-of fixture)
   (append (list :call-id (format nil "wd-call-~d" (incf *call-counter*))
                 :name +tool-name+
                 :arguments args
                 :signal (make-abort-signal))
           (when agent (list :agent agent)))))

(defun text (result)
  "RESULT's text blocks joined."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf result :content))))

(defun schema-of (fixture)
  (find +tool-name+ (tool-runtime-schemas (registry-of fixture))
        :key (lambda (schema) (getf schema :name)) :test #'equal))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report."
  (unwind-protect
       (let* ((results (run 'tool-working-directory-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Harness working_directory tool Common Lisp port~%"
                 passed)
         (unless passed
           (error "The working_directory tool test suite failed."))
         passed)
    (sweep)))
