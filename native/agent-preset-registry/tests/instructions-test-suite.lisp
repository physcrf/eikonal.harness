;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.agent-instructions/tests)

(def-suite agent-instructions-suite
  :description "The workspace instruction loader: discovery, rendering, session state, and request injection.")

(in-suite agent-instructions-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '())
(defvar *counter* 0)
(defvar *agent-counter* 0)

(defun strip-slashes (path)
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %suffix ()
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun scratch-dir (&optional (prefix "dsh-workspace-context-"))
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

(defun write-file (path content)
  "Write CONTENT to PATH, creating parent directories."
  (ensure-directories-exist path)
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create :external-format :utf-8)
    (write-string content stream))
  path)

(defun ensure-dir (path)
  "Create PATH as a directory."
  (sb-posix:mkdir path #o700))

;;; ---------------------------------------------------------------------------
;;; Mounting and agents
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun mount-local-filesystem (ctx &optional (cwd "/"))
  "Mount the native local filesystem backend over CTX under the consumer's `fs' key.

The source fixture loaded the backend as a Cordis plugin with a `:cwd' config.  The
native service is constructed from that configuration with an explicit :NAME and
mounted through the native host, which provides it under the consumer key;
answers the compat fiber."
  (nth-value
   1
   (eikonal.harness.test-support.fs-testkit:mount-native-fs
    ctx
    (make-local-file-system :name :fs-local-test
                            :configuration
                            (eikonal.harness.native.fs-local:make-local-file-system-config
                             (list :cwd cwd))))))

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

The filesystem is the native loader's one optional dependency, and absence is a
value here rather than a failed mount: a providerless deployment must be a no-op."
  (host-service ctx name))

(defun warn-sink (ctx)
  "A warning sink writing through CTX's logger.

The loader takes the sink as a constructor argument instead of reading the
context's logger at each warning site, so this fixture is the composition's one
translation."
  (let ((logger (host:context-logger ctx)))
    (lambda (format-control &rest arguments)
      (host:logger-warn logger (apply #'format nil format-control arguments)))))

(defun mount-agent-instructions (ctx config)
  "Mount the native loader over CTX's services.

Answers (VALUES FIBER SERVICE).  The agent registry is required and read through
HOST-SERVICE; the filesystem is optional.  The adapter provides nothing back to
the tree: the loader only registers listeners, exactly like the plugin it
replaces.  A refused configuration is re-signalled here, as PLUG does for a failed
plugin load."
  (let* ((service (make-agent-instructions-service
                   :agents (host-service ctx +agents-service-name+)
                   :filesystem (optional-host-service ctx +fs-service-name+)
                   :on (listener-capability ctx)
                   :warn (warn-sink ctx)
                   :configuration
                   (make-agent-instructions-config config)))
         (fiber (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list service) :provide nil))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    (values fiber service)))

(defclass test-agent (agent) ())

;;; ---------------------------------------------------------------------------
;;; A minimal inbox
;;; ---------------------------------------------------------------------------
;;; The production inbox lives in native/agent-loop and folds a durable projection;
;;; the loader only reads and rewrites the pending next-step list, so a plain
;;; ordered list is enough scaffolding for the injection cases.

(defclass test-inbox ()
  ((next-step :initform '() :accessor test-inbox-next-step)
   (next-turn :initform '() :accessor test-inbox-next-turn)))

(defmethod inbox-next-step ((box test-inbox))
  (coerce (test-inbox-next-step box) 'vector))

(defmethod inbox-prepend ((box test-inbox) target message)
  (declare (ignore target))
  (setf (test-inbox-next-step box) (cons message (test-inbox-next-step box)))
  nil)

(defmethod inbox-replace ((box test-inbox) id new-message)
  (let ((found (find id (test-inbox-next-step box) :key #'message-id :test #'equal)))
    (when found
      (setf (test-inbox-next-step box)
            (substitute new-message found (test-inbox-next-step box) :test #'eq))
      t)))

(defmethod inbox-remove ((box test-inbox) id)
  (let ((before (test-inbox-next-step box)))
    (setf (test-inbox-next-step box)
          (remove id before :key #'message-id :test #'equal))
    (not (= (length before) (length (test-inbox-next-step box))))))

(defun make-agent (cwd &key seed)
  "A detached agent over a real session at CWD, with optional seed events."
  (let* ((id (format nil "agent-instructions-~d" (incf *agent-counter*)))
         (header (list :version +session-format-version+ :id id :created-at 0
                       :is-seeded nil :cwd cwd))
         (session (session-create id :header header)))
    (dolist (event seed)
      (session-append session (getf event :type) (getf event :data)))
    (session-append session :session/end-seed eikonal.harness.util.json:+empty-object+)
    (make-instance 'test-agent :id id :session session :ctx nil
                               :inbox (make-instance 'test-inbox))))

(defun mount (config &key (fs t))
  "Mount the projection registry (with the turn boundary) and the loader.

FS, when true, also mounts the local filesystem backend rooted at `/`."
  (let ((ctx (make-context)))
    (when fs
      (mount-local-filesystem ctx "/"))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    ;; The agent registry owns the turn-boundary unit and registers it itself.
    (plug ctx 'agent-registry)
    (mount-agent-instructions ctx config)
    ctx))

(defun inbox-instructions (agent)
  "The agent-instructions messages pending on AGENT's next step, as a list."
  (coerce (remove-if-not (lambda (message) (eq (message-source-kind (message-source message))
                                               :agent-instructions))
                         (inbox-next-step (agent-inbox agent)))
          'list))

(defun pre-step (ctx agent messages step &key (turn 1))
  "Dispatch one `agent/pre-step' through AGENT's events with MESSAGES."
  (agent-dispatch-waterfall
   (agent-events ctx agent) 'agent/pre-step
   (list :messages (coerce messages 'vector) :turn turn :step step
         :signal (eikonal.harness.util.timeout:make-abort-signal))
   (lambda () (list :kind :enter :messages (coerce messages 'vector)))))

(defun message-text (message)
  (format nil "~{~a~}"
          (map 'list (lambda (block) (or (getf block :text) "")) (message-content message))))

(defun repeat (unit count)
  "UNIT repeated COUNT times, the original's `'x'.repeat(n)'."
  (with-output-to-string (out)
    (loop repeat count do (write-string unit out))))

(defun %bytes (text)
  "TEXT's UTF-8 octet count, the original's `Buffer.byteLength'."
  (length (sb-ext:string-to-octets text :external-format :utf-8)))

(defun count-close (text)
  "How many literal closing delimiters TEXT contains."
  (let ((count 0) (start 0) (needle "</system-reminder>"))
    (loop (let ((match (search needle text :start2 start)))
            (when (null match) (return count))
            (incf count)
            (setf start (+ match (length needle)))))))

(defun count-occurrences (needle text)
  "How many times NEEDLE occurs in TEXT."
  (let ((count 0) (start 0))
    (loop (let ((match (search needle text :start2 start)))
            (when (null match) (return count))
            (incf count)
            (setf start (+ match (length needle)))))))

;;; ---------------------------------------------------------------------------
;;; Failures
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  (let ((*scratch-dirs* '())
        (*counter* 0)
        (*agent-counter* 0)
        (passed nil)
        (leaked 0))
    (unwind-protect
         (let ((results (run 'agent-instructions-suite)))
           (setf passed (results-status results))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Harness workspace instruction loader Common Lisp port~%" passed)
           (unless passed
             (error "The harness workspace instruction loader test suite failed."))
           passed)
      (dolist (directory *scratch-dirs*)
        (unless (remove-scratch directory) (incf leaked))))
    (when (plusp leaked)
      (error "~d scratch dir(s) could not be removed" leaked))))
