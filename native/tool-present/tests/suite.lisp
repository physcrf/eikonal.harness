;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `packages/deliverables/tool-present/tests/present.spec.ts'.  One
;;;; fixture mounts the composition every case drives — the prompt registry, the
;;;; tool registry, a recording filesystem backend, the projection registry with
;;;; the turn-boundary projection, and the present plugin — then builds one live
;;;; agent over a session whose working directory is the scratch root and opens
;;;; one model turn.  A helper executes the registered `present' tool and another
;;;; reads the deliveries the session recorded.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `built-errors.e2e.ts' is not ported
;;;;     That spec is an end-to-end probe of a BUILT bundle: it runs a Node
;;;;     process against `lib/index.js' and asserts that the structured error
;;;;     codes survive the build.  There is no build step here — the system is
;;;;     loaded from source by ASDF — and the property it pins, that a harness
;;;;     error's code reaches the tool result and its observer, is already what
;;;;     the filesystem-not-found and invalid-argument cases below assert through
;;;;     the real registry.  Porting it would test the absence of a bundler.
;;;;
;;;;   Reads are observed through a recording backend, not a spy
;;;;     The original spies on `ctx.fs.readBytes' and mocks `ctx.fs.stat'.  There
;;;;     is no spy here, so the local backend is subclassed: a request counter
;;;;     proves the declared file's contents were never read, and a scripted
;;;;     `stat' answer stands in for the mock that reports a directory after the
;;;;     final component was probed.
;;;;
;;;;   The scratch directory is a real directory, and symlinks are made directly
;;;;     `mkdtemp' is UIOP's temporary directory plus a fresh owned child;
;;;;     `symlink' is SB-POSIX's.  Cleanup removes the scratch trees without
;;;;     following a link, exactly as the tool-fs suite's own cleanup does.
;;;;
;;;;   The session is detached and its projection is folded on read
;;;;     `Session.create' is SESSION-CREATE over a header carrying the working
;;;;     directory, and the turn is a direct `turn/start' append; the projection
;;;;     registry's lazy cell build folds that log on the first read, so no
;;;;     session store is needed to observe the boundary.

(in-package #:eikonal.harness.native.tool-present/tests)

(def-suite tool-present-suite
  :description "The present delivery tool: file validation, delivery recording, scope shadowing, and configuration.")

(in-suite tool-present-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions and small readers
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded."
  (deep-equal-json a b))

(defun signals-with (fragment thunk)
  "Whether THUNK signalled an error whose message names FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun result-files (result)
  "The files a successful `present' RESULT carries, or NIL."
  (json-object-field (getf result :value) "files"))

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name and agent id this run mints distinct.")

(defvar *call-counter* 0
  "Makes every tool call id this run mints distinct.")

(defvar *tool-signal* (make-abort-signal)
  "The one cancellation signal every test call shares.")

(defun make-scratch-dir ()
  "Create an owned scratch directory under the temporary directory."
  (let* ((path (format nil "~a/dsh-present-~d-~d/"
                       (string-right-trim "/" (namestring (uiop:temporary-directory)))
                       (get-universal-time) (incf *counter*)))
         (dir (uiop:ensure-directory-pathname path)))
    (ensure-directories-exist dir)
    (push (namestring dir) *scratch-dirs*)
    (namestring dir)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (string-right-trim "/" path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (string-right-trim "/" (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir (string-right-trim "/" path)))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, reporting a failure without failing the run."
  (handler-case
      (progn (remove-tree path) t)
    (error (condition)
      (format *error-output* "~&present scratch cleanup: cannot remove ~a: ~a~%"
              path condition)
      nil)))

(defun write-text (path content)
  "Write CONTENT to PATH as UTF-8."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :external-format :utf-8)
    (write-string content stream))
  path)

(defun write-bytes (path octets)
  "Write OCTETS to PATH as raw bytes."
  (with-open-file (stream path :direction :output :if-exists :supersede
                               :if-does-not-exist :create
                               :element-type '(unsigned-byte 8))
    (write-sequence octets stream))
  path)

;;; ---------------------------------------------------------------------------
;;; The recording filesystem
;;; ---------------------------------------------------------------------------

(defclass recording-file-system (eikonal.harness.native.fs-local:local-file-system)
  ((stat-override :initform nil :accessor recording-stat-override)
   (read-bytes-count :initform 0 :accessor recording-read-bytes-count))
  (:documentation
   "The local backend with its metadata answer and its byte reads observable.

STAT-OVERRIDE scripts the one `stat' answer a case needs in place of the real
probe; READ-BYTES-COUNT proves a declared file's contents were never read."))

(defun mount-local-file-system (ctx root)
  "Mount a plain native local backend under the fs key."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.fs-local:make-local-file-system
                :configuration (eikonal.harness.native.fs-local:validate-config
                                (list :cwd root))))
         :provide (list (cons :local-file-system
                              eikonal.harness.native.fs:+fs-service-name+)))))

(defun mount-recording-file-system (ctx root)
  "Mount a recording backend under the fs key."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-instance 'recording-file-system
                              :name :recording-file-system
                              :config (eikonal.harness.native.fs-local:validate-config
                                       (list :cwd root))))
         :provide (list (cons :recording-file-system
                              eikonal.harness.native.fs:+fs-service-name+)))))

(defmethod file-system-read-bytes ((filesystem recording-file-system)
                                   target max-bytes &optional signal)
  (incf (recording-read-bytes-count filesystem))
  (call-next-method filesystem target max-bytes signal))

(defmethod file-system-stat ((filesystem recording-file-system) target &optional signal)
  (or (recording-stat-override filesystem)
      (call-next-method filesystem target signal)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun tools-of (ctx)
  "The tool registry mounted on CTX."
  (context-get ctx +tool-runtime-service-name+))

(defun projections-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun agents-of (ctx)
  "The agent registry CTX provides, read by the name a consumer would use."
  (context-get ctx eikonal.harness.native.agent:+agents-service-name+))

(defun fs-of (ctx)
  "The filesystem backend mounted on CTX."
  (context-get ctx +fs-service-name+))

(defclass present-agent (agent) ()
  (:documentation "A live agent over one detached session."))

(defun make-agent (ctx cwd)
  "Build a live agent over a session whose working directory is CWD.

Answers two values: the agent and the scope minted for it, so a case can register
a shadowing tool or a second plugin mount in the agent's own scope."
  (let* ((id (format nil "present-owner-~d" (incf *counter*)))
         (header (list* :version +session-format-version+ :id id :created-at 0
                        :is-seeded nil
                        (when cwd (list :cwd cwd))))
         (session (session-create id :header header))
         (agent (make-instance 'present-agent
                               :id id :session session
                               :inbox (create-inbox-stub) :status :running :ctx ctx))
         (scope (create-scope ctx agent)))
    (values agent scope)))

(defun open-turn (agent)
  "Open the first model turn on AGENT's session."
  (session-append (agent-session agent) :turn/start (list :turn 1)))


(defun mount-present (ctx config)
  "Mount the native present service over the mounted seams, as the tree's row does."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.tool-present:make-present-tool-service
                :context ctx
                :services (list :tools (eikonal.harness.native.compat:host-service
                                        ctx +tool-runtime-service-name+)
                                :fs (eikonal.harness.native.compat:host-service
                                     ctx eikonal.harness.native.fs:+fs-service-name+)
                                :agents (eikonal.harness.native.compat:host-service
                                         ctx eikonal.harness.native.agent:+agents-service-name+))
                :configuration config))
         :provide nil)))

(defun boot (&key stat-override)
  "Mount the composition, plug present, and answer a (:CTX :ROOT :FIBER :AGENT :SCOPE) list."
  (let* ((root (make-scratch-dir))
         (ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (mount-recording-file-system ctx root)
    (setf (recording-stat-override (fs-of ctx)) stat-override)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    ;; The agent registry owns the turn-boundary unit and registers it itself.
    (plug ctx 'agent-registry)
    (let ((fiber (mount-present ctx (list :max-files 2))))
      (multiple-value-bind (agent scope) (make-agent ctx root)
        (open-turn agent)
        (list :ctx ctx :root root :fiber fiber :agent agent :scope scope)))))

;;; ---------------------------------------------------------------------------
;;; Executing and reading the result
;;; ---------------------------------------------------------------------------

(defun mint-call ()
  "A fresh tool call id."
  (format nil "call-~d" (incf *call-counter*)))

(defun execute (ctx agent files)
  "Execute `present' with FILES under AGENT, or detached when AGENT is NIL."
  (tool-runtime-execute
   (tools-of ctx)
   (append (list :signal *tool-signal*
                 :call-id (mint-call)
                 :name "present"
                 :arguments (list "files" (coerce files 'vector)))
           (when agent (list :agent agent)))))

(defun deliveries (agent)
  "Every `deliverables/presented' event on AGENT's session, in order."
  (remove-if-not (lambda (event) (eq :deliverables/presented (event-type event)))
                 (coerce (session-events (agent-session agent) 0 nil :decode nil) 'list)))

(defun delivery-files (agent)
  "The files the first delivery on AGENT's session carries, or NIL.

The event's own members are keyword-keyed, this port's spelling of a Session
event payload; only the declared-file objects inside are the string-keyed wire
value model."
  (let ((event (first (deliveries agent))))
    (and event (getf (event-data event) :files))))

;;; ---------------------------------------------------------------------------
;;; The delivery itself
;;; ---------------------------------------------------------------------------

(test declares-binary-files-without-reading-or-copying-contents
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent))
         (fiber (getf mounted :fiber)))
    (write-bytes (concatenate 'string root "report.docx") (vector 80 75 0 255))
    (let ((result (execute ctx agent
                           (list (list "path" "report.docx" "description" "Report")))))
      (is (not (getf result :is-error)))
      (let ((files (result-files result)))
        (is (= 1 (length files)))
        (is (same files (vector (list "path" "report.docx" "description" "Report"))))
        (is (same (delivery-files agent) files)))
      (is (zerop (recording-read-bytes-count (fs-of ctx))))
      (is (null (context-get ctx 'attachments :strict nil)))
      (fiber-dispose fiber)
      (is (null (tool-runtime-get (tools-of ctx) "present" agent))))))

(test ignores-a-different-present-definition-in-the-calling-agent-scope
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (agent (getf mounted :agent))
         (scope (getf mounted :scope)))
    (tool-runtime-register
     (tools-of ctx) (scope-ctx scope)
     (define-tool
       (list :name "present"
             :description "Scoped replacement."
             :parameters +empty-object+
             :output (list :schema
                           (list "type" "object" "additionalProperties" nil
                                 "properties"
                                 (list "turn" (list "type" "integer" "required" t)
                                       "files" (list "type" "array" "required" t
                                                     "items" (list "type" "string"))))
                           :render (lambda (args value)
                                     (declare (ignore args value))
                                     (vector)))
             :execute (lambda (args exec)
                        (declare (ignore args exec))
                        (list "turn" 1 "files" (vector))))))
    (is (not (getf (execute ctx agent '()) :is-error)))
    (is (null (deliveries agent)))))

(test records-once-when-ancestor-and-agent-scopes-both-mount-present
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent))
         (scope (getf mounted :scope)))
    (mount-present (scope-ctx scope) (list :max-files 2))
    (write-text (concatenate 'string root "a") "a")
    (is (not (getf (execute ctx agent (list (list "path" "a"))) :is-error)))
    (let* ((deliveries (deliveries agent))
           (event (first deliveries))
           (files (and event (getf (event-data event) :files))))
      (is (= 1 (length deliveries)))
      (is (equal "a" (json-object-field (aref files 0) "path"))))))

(test does-not-publish-deliveries-after-post-execute-blocks
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent)))
    (write-text (concatenate 'string root "a") "a")
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result))
                  (funcall next)
                  (list :kind :block
                        :feedback (vector (list :type :text :text "blocked")))))
    (is (getf (execute ctx agent (list (list "path" "a"))) :is-error))
    (is (null (deliveries agent)))))

(test rejects-missing-non-file-empty-and-excessive-inputs
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent)))
    (write-text (concatenate 'string root "large") "four")
    (sb-posix:symlink (make-scratch-dir) (concatenate 'string root "outside"))
    (dolist (files (list '()
                         (list (list "path" ""))
                         (list (list "path" "missing"))
                         (list (list "path" "."))
                         (list (list "path" "outside"))
                         (list (list "path" "large")
                               (list "path" "large")
                               (list "path" "large"))))
      (is (getf (execute ctx agent files) :is-error)))
    (is (null (deliveries agent)))))

(test validates-deployment-limits-before-registering-the-tool
  (dolist (config (list (list :max-files 0)
                        (list :max-files 1.5)
                        (list :max-files sb-ext:double-float-positive-infinity)))
    (is (signals-with "positive integer maxFiles"
                      (lambda ()
                        (apply-tool-present (make-context)
                                            (list :tools nil :fs nil :agents nil)
                                            (make-hash-table :test #'eq)
                                            config))))))

(test requires-an-agent-an-open-turn-and-a-workspace
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (agent (getf mounted :agent)))
    (is (getf (execute ctx nil (list (list "path" "a"))) :is-error))
    (session-append (agent-session agent) :turn/end
                    (list :turn 1 :reason (list :kind :completed)))
    (is (getf (execute ctx agent (list (list "path" "a"))) :is-error))
    (multiple-value-bind (no-workspace scope) (make-agent ctx nil)
      (declare (ignore scope))
      (open-turn no-workspace)
      (is (getf (execute ctx no-workspace (list (list "path" "a"))) :is-error)))))

(test declares-readable-files-outside-the-session-directory
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent))
         (outside (make-scratch-dir))
         (file (concatenate 'string outside "report.txt"))
         (name (car (last (pathname-directory (pathname outside)))))
         (relative (format nil "../~a/report.txt" name)))
    (write-text file "external report")
    (is (not (getf (execute ctx agent (list (list "path" file)
                                            (list "path" relative)))
                   :is-error)))
    (let ((files (delivery-files agent)))
      (is (= 2 (length files)))
      (is (equal file (json-object-field (aref files 0) "path")))
      (is (equal relative (json-object-field (aref files 1) "path"))))))

(test refuses-a-final-symlink-to-an-ordinary-file
  (let* ((mounted (boot))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent)))
    (write-text (concatenate 'string root "source") "source")
    (sb-posix:symlink (concatenate 'string root "source")
                      (concatenate 'string root "link"))
    (is (getf (execute ctx agent (list (list "path" "link"))) :is-error))))

(test refuses-a-file-replaced-by-a-directory-after-inspecting-its-final-component
  (let* ((mounted (boot :stat-override (list :version "scripted" :type :directory)))
         (ctx (getf mounted :ctx))
         (root (getf mounted :root))
         (agent (getf mounted :agent)))
    (write-text (concatenate 'string root "source") "source")
    (is (getf (execute ctx agent (list (list "path" "source"))) :is-error))))

;;; ---------------------------------------------------------------------------
;;; The plugin's shape and configuration
;;; ---------------------------------------------------------------------------

(test rejects-an-invalid-max-files-at-load
  (dolist (value (list 0 -1 1.5))
    (let ((ctx (make-context)))
      (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
      (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
      (mount-local-file-system ctx (make-scratch-dir))
      (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
      (plug ctx 'agent-registry)
      (let ((fiber (mount-present ctx (list :max-files value))))
        (is (eq :failed (fiber-state fiber)))
        (is (search "present requires a positive integer maxFiles"
                    (princ-to-string (fiber-error fiber))))))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (unwind-protect
       (let* ((results (run 'tool-present-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Harness present tool suite Common Lisp port~%"
                 passed)
         (unless passed
           (error "The harness present tool test suite failed."))
         passed)
    (dolist (path (reverse *scratch-dirs*))
      (remove-scratch path))
    (setf *scratch-dirs* '())))
