;;;; attachments.lisp --- command attachment admission
;;;;
;;;; Port of the `command attachments' describe of tests/commands.spec.ts.
;;;;
;;;; The original's `storeOf()' is an object literal asserting against
;;;; `AttachmentStore.prototype'; here the double is a real subclass of the native
;;;; ATTACHMENT-STORE, so the base batch gate is genuinely reused, and COMPOSED-STORE
;;;; mounts it through the compat adapter under the seam's own key — the two steps a
;;;; deployment row performs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A subclass stands in for the prototype-wired object literal
;;;;     `storeOf()' wires `validateImageBatch' and `saveImages' to the prototype
;;;;     so the base class's own limits and members apply.  A subclass inherits
;;;;     both members directly, so only the deployment limits and the two abstract
;;;;     members are overridden.
;;;;   A settled promise is its value
;;;;     `saveImage' answers a reference directly rather than a resolved promise,
;;;;     and a rejection is a signal.  `mockRejectedValueOnce' becomes a hook that
;;;;     fires once and is cleared, which is how the cancellation and the plain
;;;;     storage failure are injected during admission.
;;;;   The store is composed before the registry is mounted
;;;;     The native executor takes the attachment store as a constructor
;;;;     argument, so MOUNTED's `:store' thunk composes the double first; the
;;;;     cases then read the same instance back through STORE-OF.

(in-package #:eikonal.harness.native.commands/tests)

(in-suite commands-suite)

;;; ---------------------------------------------------------------------------
;;; The attachment store double
;;; ---------------------------------------------------------------------------

(defclass test-store (attachment-store)
  ((saved :initform 0 :accessor test-store-saved)
   (hook :initform nil :accessor test-store-hook))
  (:documentation
   "An attachment store whose image writes are counted and hookable.

The hook stands in for the original's `mockImplementationOnce' and
`mockRejectedValueOnce': it fires on the next save and is then cleared, so a case
can abort the request signal or signal a storage failure at the exact moment
admission is writing."))

(defmethod attachment-store-image-limits ((store test-store))
  (declare (ignore store))
  (list :max-image-bytes 1024
        :max-images-per-message 2
        :max-message-image-bytes 1024
        :max-image-pixels 1000000
        :max-image-dimension 2000
        :media-types (vector "image/png")))

(defmethod attachment-store-validate-image ((store test-store) input)
  (declare (ignore store input))
  nil)

(defmethod attachment-store-save-image ((store test-store) input)
  (let ((hook (test-store-hook store)))
    (setf (test-store-hook store) nil)
    (when hook (funcall hook input)))
  (incf (test-store-saved store))
  (append (list :attachment-id (format nil "att-~a" (test-store-saved store))
                :media-type (save-image-attachment-media-type input)
                :bytes 3 :width 1 :height 1)
          (when (save-image-attachment-name input)
            (list :name (save-image-attachment-name input)))))

(defun composed-store (ctx)
  "Compose a fresh double as CTX's attachment store and answer it.

A case passes this function to MOUNTED's `:store' argument, because the registry
snapshots the store at construction time.  The double is mounted through the
compat adapter and provided under the seam's own key, which is how a deployment
row publishes a provider; the native service is not a Cordis service, so
constructing it registers nothing by itself."
  (let ((store (make-instance 'test-store :name :test-store)))
    (load-plugin ctx 'eikonal.harness.native.compat:native-context-plugin
                 (list :services (list store)
                       :provide (list (cons :test-store +attachments-service-name+))))
    store))

(defun store-of (ctx)
  "The attachment store composed over CTX, read the way a deployment reads it."
  (host-service ctx +attachments-service-name+))

(defun png-image (&optional name)
  "One submitted image attachment, the original's `{ type: 'image', ... }'."
  (append (list :type :image :media-type "image/png" :data "AAAA")
          (when name (list :name name))))

(defun file-attachment (receipt-id)
  "One submitted file attachment, the original's `{ type: 'file', receiptId }'."
  (list :type :file :receipt-id receipt-id))

(defun block-names (blocks)
  "Every BLOCK's type and attachment display name, in order."
  (map 'list (lambda (block)
               (list (getf block :type)
                     (getf (getf block :attachment) :name)))
       blocks))

;;; ---------------------------------------------------------------------------
;;; Descriptors
;;; ---------------------------------------------------------------------------

(test rejects-a-non-boolean-images-flag-at-registration
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx)))
    (is (signalled-with "command \"flag-type\" input attachments flag must be a boolean"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "flag-type"
                                                  "description" "command flag-type"
                                                  "input" (list "hint" "x"
                                                                "attachments" "yes")
                                                  "handler" (lambda (invocation)
                                                              (declare (ignore invocation))
                                                              (list :kind :success)))))))))

(test lists-attachment-acceptance-and-omits-a-false-flag
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (by-name (make-hash-table :test 'equal)))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (declare (ignore invocation))
                                   (list :kind :success))))
    (register-command runtime ctx
                      (list "name" "plain-input"
                            "description" "command plain-input"
                            "input" (list "hint" "x" "attachments" nil)
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (list :kind :success))))
    (loop for descriptor across (command-runtime-list runtime agent)
          do (setf (gethash (wire-field descriptor "name") by-name) descriptor))
    (is (equal (list "hint" "<objective>" "attachments" t)
               (wire-field (gethash "vision" by-name) "input")))
    (is (equal (list "hint" "x")
               (wire-field (gethash "plain-input" by-name) "input")))))

;;; ---------------------------------------------------------------------------
;;; Admission and settlement
;;; ---------------------------------------------------------------------------

(test settles-attachments-to-a-non-declaring-command-before-the-handler
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (called nil))
    (register-command runtime ctx
                      (list "name" "deploy"
                            "description" "command deploy"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (setf called t)
                                        (list :kind :success))))
    (let* ((execution (command-runtime-execute runtime agent "/deploy now"
                                               (vector (png-image))
                                               (make-abort-signal)))
           (lifecycle (lifecycle-of agent))
           (run (getf (first lifecycle) :data))
           (done (getf (second lifecycle) :data)))
      (is (equal (list :kind :error :text "/deploy does not accept attachments")
                 (getf execution :result)))
      (is (not called))
      (is (equal "deploy" (getf run :name)))
      (is (eq :error (getf done :kind)))
      (is (equal "/deploy does not accept attachments" (getf done :text))))))

(test settles-a-declaring-command-when-no-attachment-store-is-composed
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (declare (ignore invocation))
                                   (list :kind :success))))
    (is (equal (list :kind :error
                     :text "/vision: attachments are unavailable because no attachment store is composed")
               (getf (command-runtime-execute runtime agent "/vision x"
                                              (vector (png-image))
                                              (make-abort-signal))
                     :result)))))

(test admits-a-mixed-batch-in-selection-order-and-keeps-plain-invocations-empty
  (let* ((ctx (mounted :store #'composed-store))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (seen nil))
    (command-runtime-register-file-receipt-resolver
     runtime
     (lambda (receiving-agent receipt-id)
       (declare (ignore receiving-agent))
       (when (equal receipt-id "receipt-notes")
         (list :attachment-id "file-notes" :name "notes.txt" :bytes 5))))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (setf seen invocation)
                                   (list :kind :success))))
    (command-runtime-execute runtime agent "/vision x"
                             (vector (png-image "a.png")
                                     (file-attachment "receipt-notes")
                                     (png-image "b.png"))
                             (make-abort-signal))
    (is (equal '((:image "a.png") (:file "notes.txt") (:image "b.png"))
               (block-names (getf seen :attachments))))
    (command-runtime-execute runtime agent "/vision y" (vector) (make-abort-signal))
    (is (equalp (vector) (getf seen :attachments)))))

(test requires-a-same-session-file-receipt-resolver-and-keeps-it-single-owner
  (let* ((ctx (mounted :store #'composed-store))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (store (store-of ctx))
         (called nil))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (declare (ignore invocation))
                                   (setf called t)
                                   (list :kind :success))))
    (is (equal (list :kind :error
                     :text "File upload receipt is unknown for this session.")
               (getf (command-runtime-execute runtime agent "/vision x"
                                              (vector (file-attachment "missing"))
                                              (make-abort-signal))
                     :result)))
    (is (not called))
    (is (equal (list :kind :error
                     :text "File upload receipt is unknown for this session.")
               (getf (command-runtime-execute runtime agent "/vision x"
                                              (vector (png-image)
                                                      (file-attachment "missing"))
                                              (make-abort-signal))
                     :result)))
    (is (zerop (test-store-saved store)))
    (let ((first (command-runtime-register-file-receipt-resolver
                  runtime (lambda (receiving-agent receipt-id)
                            (declare (ignore receiving-agent receipt-id))
                            nil))))
      (is (signalled-with "commands: a file receipt resolver is already registered"
                          (lambda ()
                            (command-runtime-register-file-receipt-resolver
                             runtime (lambda (receiving-agent receipt-id)
                                       (declare (ignore receiving-agent receipt-id))
                                       nil)))))
      (funcall first)
      (let ((second (command-runtime-register-file-receipt-resolver
                     runtime (lambda (receiving-agent receipt-id)
                               (declare (ignore receiving-agent receipt-id))
                               nil))))
        (funcall first)
        (is (signalled-with "commands: a file receipt resolver is already registered"
                            (lambda ()
                              (command-runtime-register-file-receipt-resolver
                               runtime (lambda (receiving-agent receipt-id)
                                         (declare (ignore receiving-agent receipt-id))
                                         nil)))))
        (funcall second)))))

(test settles-an-admission-limit-failure-as-a-logged-error-result
  (let* ((ctx (mounted :store #'composed-store))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (called nil))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (declare (ignore invocation))
                                   (setf called t)
                                   (list :kind :success))))
    (let ((execution (command-runtime-execute
                      runtime agent "/vision x"
                      (vector (png-image) (png-image) (png-image))
                      (make-abort-signal))))
      (is (equal (list :kind :error
                       :text "Image batch exceeds the configured image-count limit.")
                 (getf execution :result)))
      (is (not called))
      (let ((last (car (last (lifecycle-of agent)))))
        (is (eq :command/done (getf last :type)))
        (is (eq :error (getf (getf last :data) :kind)))))))

(test honors-a-cancellation-during-admission-before-entering-the-handler
  (let* ((ctx (mounted :store #'composed-store))
         (runtime (runtime-of ctx))
         (signal (make-abort-signal))
         (store (store-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (called nil))
    (setf (test-store-hook store)
          (lambda (input)
            (declare (ignore input))
            (abort-signal-abort signal "operator cancelled during admission")))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (declare (ignore invocation))
                                   (setf called t)
                                   (list :kind :success))))
    (is (signalled-with "operator cancelled during admission"
                        (lambda ()
                          (command-runtime-execute runtime agent "/vision x"
                                                   (vector (png-image)) signal))))
    (is (not called))
    (let ((last (car (last (lifecycle-of agent)))))
      (is (eq :command/done (getf last :type)))
      (is (eq :error (getf (getf last :data) :kind)))
      (is (equal "operator cancelled during admission" (getf (getf last :data) :text))))))

(test logs-and-rethrows-a-non-attachment-admission-failure
  (let* ((ctx (mounted :store #'composed-store))
         (runtime (runtime-of ctx))
         (store (store-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (setf (test-store-hook store)
          (lambda (input)
            (declare (ignore input))
            (error "disk gone")))
    (register-command runtime ctx
                      (accepting (lambda (invocation)
                                   (declare (ignore invocation))
                                   (list :kind :success))))
    (is (signalled-with "disk gone"
                        (lambda ()
                          (command-runtime-execute runtime agent "/vision x"
                                                   (vector (png-image))
                                                   (make-abort-signal)))))
    (let ((last (car (last (lifecycle-of agent)))))
      (is (eq :command/done (getf last :type)))
      (is (eq :error (getf (getf last :data) :kind)))
      (is (equal "disk gone" (getf (getf last :data) :text))))))
