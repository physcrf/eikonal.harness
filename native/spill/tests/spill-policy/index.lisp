;;;; index.lisp --- the native service's post-execute hook
;;;;
;;;; The source suite loaded the Cordis plugin `spill-policy' and drove the
;;;; `tools/post-execute' waterfall.  This suite does the same through the native
;;;; service: MOUNT-SPILL-POLICY constructs SPILL-POLICY-SERVICE from the
;;;; instances HOST-SERVICE resolves and mounts it through the native host with
;;;; `:provide nil', so the service registers only the waterfall listener and
;;;; publishes no service back to the tree.
;;;
;;;; The plugin-metadata cases — a failed CONFIG channel, a fiber state — are
;;;; replaced by the same behavior read at the native seam: a refused budget
;;;; fails the mount, and the listener's presence is observed by what the
;;;; waterfall decided.

(in-package #:eikonal.harness.native.spill-policy/tests)

(in-suite spill-policy-suite)

(defclass fake-spill-store (spill-store)
  ((saved :initform '() :accessor fake-store-saved)))

(defmethod save-text ((store fake-spill-store) input)
  "Record INPUT and answer a ref the notice can render."
  (push input (fake-store-saved store))
  (list :locator "spill://tool-result.txt"
        :retrieval-hint "Use read to view the saved result."))

(defclass fake-agent ()
  ((session :initarg :session :reader agent-session)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun optional-host-service (ctx name)
  "The service NAME as CTX sees it, or NIL when this composition mounts none.

The spill store, the llm runtime, the attachment store, and the filesystem are the
optional members of the native service's plist: the source read each of them
defensively, so a deployment without one keeps its inline result."
  (host:host-service ctx name))

(defun spill-policy-services (ctx)
  "The instances and capabilities the native policy is constructed from.

CTX is the context the listener lands in.  The tool registry is the source's
injected dependency, kept in the plist so the composition starts it first; the
four optional services are what the source read from the root context per call.
ON and ON-PREPEND are the listener capabilities — the source registered with
`:prepend t', so ON-PREPEND wins when supplied — and WARN is the host's warning
sink for a contained retention failure."
  (flet ((service (name)
           (host:host-service ctx name)))
    (list :tools (service +tool-runtime-service-name+)
          :spill-store (optional-host-service ctx +spill-store-service-name+)
          :llm (optional-host-service ctx 'llm)
          :attachments (optional-host-service ctx "attachments")
          :fs (optional-host-service ctx "fs")
          :on (host:listener-capability ctx)
          :on-prepend (lambda (name handler)
                        (host:context-on ctx name handler :prepend t))
          :warn (let ((logger (host:context-logger ctx)))
                  (lambda (control &rest arguments)
                    (apply #'host:logger-warn logger control arguments))))))

(defun mount-spill-policy (ctx &optional config)
  "Mount the native policy over CTX's services, as the tree's row does.

The bridge constructs the service from the instances SPILL-POLICY-SERVICES reads
and provides nothing to the surrounding tree: the service only registers a
waterfall listener, so a scoped mount behaves like the plugin's.  Answers the
plugin's fiber, whose disposal stops the service and withdraws the listener."
  (host:context-mount-bundle ctx (list (make-spill-policy-service
                :services (spill-policy-services ctx)
                :configuration (make-spill-policy-config config)))
        :provide nil))

(defun mount-fake-spill-store (ctx)
  "Mount a fresh recording spill backend over CTX under the seam's key.

The source constructed the class with the context, because the Cordis base class
registered itself on construction.  A native backend is a plain class, so the
fixture mounts it through the native host and maps its own native service name
onto +SPILL-STORE-SERVICE-NAME+."
  (let ((store (make-instance 'fake-spill-store)))
    (host:context-mount-bundle ctx (list store) :provide (list (cons (eikonal.harness.native.service:service-name store)
                                +spill-store-service-name+)))
    store))

(defun policy-context (&key (max-inline-tokens 20) (store t))
  "A fresh context with the native policy mounted and STORE provided when asked.

The tool registry is provided as a token value: the service takes the registry as
its injected dependency, while the hook itself only needs the waterfall, which any
context can run.  The fake spill store is mounted as a native service and provided
under the seam's own key when STORE is true."
  (let ((ctx (host:make-context)))
    (host:context-provide ctx +tool-runtime-service-name+ t)
    (when store
      (mount-fake-spill-store ctx))
    (mount-spill-policy ctx (list :max-inline-tokens max-inline-tokens))
    ctx))

(defun post-execute (ctx exec result)
  "Drive the `tools/post-execute' waterfall through the service's hook."
  (host:context-waterfall
   ctx 'tools/post-execute exec result
   (lambda (exec result next)
     (declare (ignore exec result next))
     (list :kind :accept))))

(defun exec-for (name &key parent)
  (list :name name :call-id "call-1" :parent parent
        :agent (make-instance 'fake-agent
                              :session (session-create "spill-policy-session"))))

;;; ---------------------------------------------------------------------------
;;; The budget and the hook's presence
;;; ---------------------------------------------------------------------------

(test a-negative-budget-is-refused
  ;; A configuration failure fails the mount; awaiting it reports why.  The
  ;; `tools' dependency is supplied so the failure is the budget, not a missing
  ;; registration dependency.
  (dolist (cap (list -1 1.5))
    (let* ((ctx (host:make-context)))
      (host:context-provide ctx +tool-runtime-service-name+ t)
      (let ((fiber (mount-spill-policy ctx (list :max-inline-tokens cap))))
        (is (eq :failed (host:fiber-state fiber)))
        (signals error (host:fiber-await fiber))))))

(test the-service-registers-no-hook-when-the-budget-is-omitted
  (let* ((ctx (host:make-context))
         (exec (exec-for "bash"))
         (result (list :content (vector (text "hello")))))
    (host:context-provide ctx +tool-runtime-service-name+ t)
    (mount-spill-policy ctx)
    (let ((decision (post-execute ctx exec result)))
      (is (eq :accept (getf decision :kind)))
      (is (null (getf decision :content))))))

(test a-result-within-the-budget-is-left-alone
  (let* ((ctx (policy-context :max-inline-tokens 100))
         (exec (exec-for "bash"))
         (result (list :content (vector (text "hello"))))
         (decision (post-execute ctx exec result)))
    (is (eq :accept (getf decision :kind)))
    (is (null (getf decision :content)))))

(test an-over-budget-result-is-retained-behind-a-spill-notice
  ;; The budget must still fit the worst notice, so a real spill needs room for
  ;; the notice text plus the retained ends; 2000 characters against 200 tokens
  ;; leaves both.
  (let* ((ctx (policy-context :max-inline-tokens 200))
         (exec (exec-for "bash"))
         (result (list :content (vector (text (make-string 2000 :initial-element #\a)))))
         (decision (post-execute ctx exec result))
         (content (getf decision :content))
         (store (host:host-service ctx +spill-store-service-name+))
         (rendered (with-output-to-string (out)
                     (loop for block across content
                           do (format out "~a" (getf block :text))))))
    (is (eq :accept (getf decision :kind)))
    (is (not (null content)))
    ;; The full text was saved, and the model sees a shortened preview plus the
    ;; notice that says where the rest went.
    (is (= 1 (length (fake-store-saved store))))
    (is (= 2000 (length (getf (first (fake-store-saved store)) :content))))
    (is (< (length rendered) 2000))
    (is (search "Omitted" rendered))
    (is (search "spill://tool-result.txt" rendered))))

(test a-missing-store-keeps-the-inline-content
  (let* ((ctx (policy-context :max-inline-tokens 20 :store nil))
         (exec (exec-for "bash"))
         (result (list :content (vector (text (make-string 200 :initial-element #\a)))))
         (decision (post-execute ctx exec result)))
    (is (eq :accept (getf decision :kind)))
    (is (null (getf decision :content)))))

(test a-failed-retention-signals-and-offers-both-restarts
  ;; A storage/pricing failure is observable as a typed condition, not a silent
  ;; NIL.  The handler can retry retention or keep the inline content; the
  ;; latter is the documented fallback.
  (let* ((ctx (policy-context :max-inline-tokens 20 :store nil))
         (exec (exec-for "bash"))
         (result (list :content (vector (text (make-string 200 :initial-element #\a)))))
         (notified nil)
         (retry-found nil)
         (inline-found nil)
         (decision
           (handler-bind ((spill-retention-failed
                            (lambda (condition)
                              (setf notified condition
                                    retry-found (find-restart 'retry-retention)
                                    inline-found (find-restart 'use-inline-content))
                              (invoke-restart 'use-inline-content))))
             (post-execute ctx exec result))))
    (is (typep notified 'spill-retention-failed))
    (is (string= "bash" (spill-retention-failed-tool-name notified)))
    (is (string= "call-1" (spill-retention-failed-call-id notified)))
    (is (not (null retry-found)))
    (is (not (null inline-found)))
    (is (eq :accept (getf decision :kind)))
    (is (null (getf decision :content)))))
