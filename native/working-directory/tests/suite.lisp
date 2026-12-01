;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The fixture mounts the production AgentLoop testkit, the real local
;;;; filesystem backend, the native working-directory service, and the loop
;;;; harness — the same order the original's `fixture' uses.  Agents are real
;;;; production Agents, so a notice is read through the Inbox's own claim
;;;; operation and a cancellation travels the same path a tool's signal does.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service is mounted as a native service
;;;;     The original loads the Cordis plugin `working-directory-service'.  Here
;;;;     MOUNT-WORKING-DIRECTORY constructs WORKING-DIRECTORY-SERVICE from the
;;;;     filesystem, projection registry, and prompt registry instances
;;;;     HOST-SERVICE resolves, plus the host's warning sink, and mounts it
;;;;     through the compat bridge with `:provide nil': the service registers a
;;;;     projection unit and a runtime-context contribution and publishes no
;;;;     service back to the tree, so the fixture keeps the instance instead of
;;;;     reading it from a context key.
;;;;
;;;;   Disposal is the mounted fiber's
;;;;     The original disposes the plugin fiber to prove the registrations die
;;;;     with it.  The native service is stopped by the adapter's own fiber
;;;;     disposal, whose DEACTIVATE withdraws the projection handle and the
;;;;     prompt contribution, so the case drives the deployment lifecycle.

(in-package #:eikonal.harness.native.working-directory/tests)

(def-suite working-directory-suite
  :description "The session working directory: durable changes, recovery, notices, context, and cancellation.")

(in-suite working-directory-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  "Whether THUNK signals an error whose report names FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun same (a b)
  "Whether A and B are EQUAL, with vectors compared element-wise."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun json (text)
  "TEXT as a JSON string literal, which is the quoting the notices and context use."
  (format nil "~s" text))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  Each fixture removes its own, and
RUN-TESTS sweeps anything a failed case left behind.")

(defvar *counter* 0)

(defun make-scratch-dir (&optional (prefix "dsh-wd-test-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (string-right-trim "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a~6,'0x" base prefix
                           (logand (+ (incf *counter*) (random #x1000000)) #xffffff))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (push path *scratch-dirs*)
             (return path)))

(defun join (directory name)
  "DIRECTORY and NAME as one path."
  (format nil "~a/~a" (string-right-trim "/" directory) name))

(defun make-dir (path)
  "Create PATH and every missing parent, answering PATH."
  (ensure-directories-exist (concatenate 'string path "/"))
  path)

(defun make-file (path)
  "Create an empty regular file at PATH."
  (with-open-file (stream path :direction :output :if-exists :supersede)
    stream)
  path)

(defun remove-tree (path)
  "Remove PATH and everything below it, ignoring an absent path."
  (when (probe-file path)
    (uiop:delete-directory-tree (uiop:ensure-directory-pathname
                                     (uiop:parse-native-namestring path))
                                :validate t :if-does-not-exist :ignore))
  (values))

(defun sweep ()
  "Remove every scratch directory this run created."
  (dolist (path *scratch-dirs*) (ignore-errors (remove-tree path)))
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

(defun mount-local-filesystem (ctx cwd)
  "Mount the native local filesystem backend over CTX, rooted at CWD.

The source fixture loaded the backend as a Cordis plugin; the native service is
constructed from the row's configuration with an explicit :NAME and mounted
through the compat adapter, which provides it under the consumer's `fs' key.
Answers the compat fiber."
  (nth-value
   1
   (eikonal.harness.test-support.fs-testkit:mount-native-fs
    ctx
    (make-local-file-system :name :fs-local-test
                            :configuration (list :cwd cwd)))))

(defun warn-capability (ctx)
  "A function (CONTROL &REST ARGS) logging at WARN through CTX's logger.

The service names no cordis symbol: this is the host's warning sink, exactly as
the compat bridge's LISTENER-CAPABILITY is the host's listener sink."
  (let ((logger (cordis:context-logger ctx)))
    (lambda (control &rest arguments)
      (apply #'cordis:logger-warn logger control arguments))))

(defun mount-working-directory (ctx &key default-directory)
  "Mount the native working-directory service over CTX's dependencies.

The filesystem, the projection registry, and the prompt registry are instances
HOST-SERVICE resolves, which keeps every service lookup out of the service body.
The bridge provides nothing back to the tree because the service publishes no
service of its own.  Answers `(VALUES SERVICE FIBER)`; a failed activation is
re-signalled the way PLUG does for a failed plugin load."
  (let ((service
          (make-working-directory-service
           :context ctx
           :filesystem (host-service ctx +fs-service-name+)
           :projections (host-service ctx +session-projections-service-name+)
           :prompts (host-service ctx +system-prompt-service-name+)
           :warn (warn-capability ctx)
           :configuration (when default-directory
                            (list :default-directory default-directory)))))
    (let ((fiber (cordis:context-plugin
                  ctx 'native-context-plugin
                  (list :services (list service) :provide nil))))
      (when (eq :failed (cordis:fiber-state fiber))
        (cordis:fiber-await fiber))
      (values service fiber))))

(defun boot (&key default-directory)
  "Mount the fixture and answer a plist of CTX, ROOT, HARNESS, and SERVICE.

The order is the original's: the AgentLoop prerequisites, the local filesystem
backend rooted at a scratch directory, this service, then the loop harness the
cases create their Agents from."
  (let* ((root (make-scratch-dir))
         (ctx (cordis:make-context)))
    (mount-agent-loop-test-dependencies ctx)
    (mount-local-filesystem ctx root)
    (multiple-value-bind (service fiber)
        (mount-working-directory ctx :default-directory default-directory)
      (let ((harness (mount-agent-loop-test-harness ctx)))
        (list :ctx ctx :root root :harness harness
              :service service :fiber fiber)))))

(defmacro with-wd-fixture ((fixture &rest options) &body body)
  "Run BODY with FIXTURE bound to a fresh mount, disposing it afterwards."
  `(let ((,fixture (boot ,@options)))
     (unwind-protect (progn ,@body)
       (ignore-errors
         (cordis:fiber-dispose
          (cordis:context-fiber (getf ,fixture :ctx))))
       (ignore-errors (remove-tree (getf ,fixture :root))))))

(defvar *agent-counter* 0)

(defun create-agent (fixture &key cwd)
  "A production Agent over a fresh Session at CWD, which may be absent."
  (harness.create (getf fixture :harness)
                  (format nil "working-directory-~d" (incf *agent-counter*))
                  '()
                  (when cwd (list :cwd cwd))))

(defun service-of (fixture)
  "The native working-directory service FIXTURE mounts."
  (getf fixture :service))

;;; ---------------------------------------------------------------------------
;;; Reading a claim
;;; ---------------------------------------------------------------------------

(defun claim (fixture agent)
  "Admit AGENT's pending next-step messages, answering them as a list."
  (coerce (harness.claim (getf fixture :harness) agent :next-step 1) 'list))

(defun message-text (message)
  "MESSAGE's text blocks joined."
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) ""))
               (getf message :content))))

(defun change-events (session)
  "Every committed working-directory change of SESSION."
  (remove-if-not (lambda (event) (eq (event-type event) :working-directory/change))
                 (coerce (session-events session 0 nil :decode nil) 'list)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (unwind-protect
       (let* ((results (run 'working-directory-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Native working-directory service~%"
                 passed)
         (unless passed
           (error "The native working-directory test suite failed."))
         passed)
    (sweep)))
