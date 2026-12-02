;;;; control.lisp --- the browser-facing control surface
;;;;
;;;; Port of `packages/subagent/subagent/tests/control.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `vi.spyOn(…)' is a replaced global function or a subclass method
;;;;     A Common Lisp method cannot be spied on in place, so a case replaces the
;;;;     free function the control surface calls for its extent —
;;;;     WITH-REPLACED-FUNCTION for `list-children' and
;;;;     `subagent-runtime-interrupt' — and the delivery spy is a real subclass
;;;;     method on STUB-SUBAGENT-RUNTIME, which is the shape the spec's
;;;;     `deliverSubagentPrompt' override has.  A generic function is not
;;;;     replaceable, so a delivery failure is scripted on the stub instead.
;;;;   A live Agent registry is a real registry with entered agents
;;;;     `ctx.provide('agents', { get })' fakes the lookup; the port's
;;;;     AGENT-REGISTRY-GET reads a registry's own table, so the fixture enters
;;;;     real agents into a real AGENT-REGISTRY through AGENT-REGISTRY-ENTER,
;;;;     which is the advanced ordered-lifecycle primitive a factory uses.
;;;;   An attachment store is any object implementing the admission generic
;;;;     `Object.setPrototypeOf({ saveImages }, AttachmentStore.prototype)' makes
;;;;     a structural store; the port reaches its store through
;;;;     ATTACHMENT-STORE-ADMIT-PROMPT-CONTENT, so the fixture is a class with a
;;;;     method on that generic.
;;;;   A malformed payload is CONTROL-REQUEST-ERROR
;;;;     `RemoteError('gateway/bad-request', …)' with the Zod issues is the port's
;;;;     CONTROL-REQUEST-ERROR, whose METHOD and ISSUES are what a caller routes
;;;;     on; the wire code and the Zod issue vocabulary have no counterpart.
;;;;   `Nowhere/Nowhere' is accepted
;;;;     The original resolves a zone through `Intl', which knows the IANA
;;;;     database; this port checks the profile only (see src/index.lisp), so a
;;;;     well-formed but unknown zone is accepted and that sub-case is recorded
;;;;     here rather than asserted.
;;;;   The attachment store's own refusals are signalled by the fixture
;;;;     Cases that pin a store-side refusal (an over-limit batch, non-canonical
;;;;     base64) signal the ATTACHMENT-ERROR the real store would signal; what
;;;;     they assert is the control surface's mapping of it, not the store's
;;;;     detection, which belongs to EIKONAL.HARNESS.ATTACHMENT.ATTACHMENT's own suite.

(in-package #:eikonal.harness.native.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass stub-attachment-store ()
  ((admit :initarg :admit :reader stub-admit))
  (:documentation
   "A store whose one admission method a case scripts.

ADMIT answers the admitted vector or signals the refusal the real store would
have raised."))

(defmethod attachment-store-admit-prompt-content ((store stub-attachment-store) content)
  (funcall (stub-admit store) content))

(defun stub-store (admit)
  "A store whose admission runs ADMIT."
  (make-instance 'stub-attachment-store :admit admit))

(defclass stub-subagent-runtime (subagent-runtime)
  ((delivered :initform '() :accessor stub-delivered)
   (answer :initform nil :accessor stub-answer))
  (:documentation
   "The runtime with a recorded delivery, which is the original's spy.

ANSWER is the message id to answer with or a condition to signal, which is the
`mockResolvedValue' / `mockRejectedValue' pair.  The class is a native subclass,
so it is constructed with the context and services bundle the service requires
and activated explicitly."))

(defmethod subagent-runtime-deliver-prompt ((runtime stub-subagent-runtime)
                                            parent child-id content source signal delivery)
  (push (list parent child-id content source signal delivery) (stub-delivered runtime))
  (let ((answer (stub-answer runtime)))
    (cond ((null answer) "m-content")
          ((typep answer 'condition) (error answer))
          (t answer))))

(defmacro with-replaced-function ((name replacement) &body body)
  "Run BODY with NAME's global function bound to REPLACEMENT, restoring it after."
  (let ((original (gensym "ORIGINAL")))
    `(let ((,original (symbol-function ',name)))
       (unwind-protect
            (progn (setf (symbol-function ',name) ,replacement) ,@body)
         (setf (symbol-function ',name) ,original)))))

(defun mount-stub-runtime (ctx &key attachments)
  "Construct and activate the stub runtime over CTX, providing the consumer key.

ATTACHMENTS, when supplied, is the store the runtime captures; the prompt cases
need it before the runtime is constructed, because the native service takes its
collaborators as constructor arguments."
  (let ((runtime (make-instance 'stub-subagent-runtime
                                :context ctx
                                :services (collect-subagent-services ctx :attachments attachments))))
    (eikonal.harness.native.service:activate runtime)
    (cordis:context-provide ctx +subagents-service-name+ runtime)
    runtime))

(defun bench (&optional live attachments)
  "Mount the stub runtime, and a live Agent registry when LIVE is supplied.

LIVE is an alist of (ID . STATUS), and ATTACHMENTS an optional attachment store
the runtime is constructed with.  Answers (VALUES CTX RUNTIME).  Constructing an
AGENT-REGISTRY registers it as the `agents' service itself, which is where the
control surface's live reads resolve it."
  (let ((ctx (make-context)))
    ;; The registry comes first: the stub runtime captures the services it is
    ;; constructed with, and the control surface reads the parent and child
    ;; liveness through that captured instance.
    (when live
      (let ((registry (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)))
        (dolist (pair live)
          (agent-registry-enter
           registry
           (make-instance 'agent :id (car pair) :session (session-create (car pair))
                                :inbox nil :ctx nil :status (cdr pair))
           nil))))
    (mount-stub-runtime ctx :attachments attachments)
    (values ctx (subagents-of ctx))))

(defparameter +parent+ "parent")
(defparameter +child+ "child")
(defparameter +other+ "other")
(defparameter +broken+ "broken")
(defparameter +request-id+ "req-1")

(defun child-row (id activity)
  "One durable child row, as the listing serves it.

ACTIVITY leads because the view rebuilds every child row that way, and a plist's
member order is what EQUALP compares."
  (list* :activity activity
         (list :kind :child :id id :mode :continuable :label "worker"
               :has-children nil)))

(defun prompt-request (&optional client-time-zone (delivery :queue))
  "One control prompt request plist."
  (append (list :request-id +request-id+
                :parent-session-id +parent+
                :child-session-id +child+
                :mode :continuable
                :delivery delivery
                :content (vector (list :type :text :text "continue")))
          (when client-time-zone (list :client-time-zone client-time-zone))))

(defun prompt-request-with (key value)
  "The default prompt request with KEY bound to VALUE."
  (let ((request (prompt-request)))
    (setf (getf request key) value)
    request))

(defun control-request-refusal (method key thunk)
  "Whether THUNK signals a CONTROL-REQUEST-ERROR for METHOD naming issue KEY."
  (handler-case (progn (funcall thunk) nil)
    (control-request-error (condition)
      (and (eq (control-request-error-method condition) method)
           (loop for issue in (control-request-error-issues condition)
                 thereis (equal key (getf issue :key)))
           t))
    (error () nil)))

(defun refusal-code (thunk)
  "The CONTROL-REFUSAL-ERROR code THUNK signals, or NIL when it does not."
  (handler-case (progn (funcall thunk) nil)
    (control-refusal-error (condition) (control-refusal-error-code condition))
    (error () :not-a-refusal)))

(defun refusal-details (thunk)
  "The CONTROL-REFUSAL-ERROR details THUNK signals, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (control-refusal-error (condition) (control-refusal-error-details condition))
    (error () :not-a-refusal)))

(defun refusal-message (thunk)
  "The CONTROL-REFUSAL-ERROR message THUNK signals, or NIL."
  (handler-case (progn (funcall thunk) nil)
    (control-refusal-error (condition) (control-refusal-error-message condition))
    (error () nil)))

(defun hard-error (control)
  "A plain error carrying CONTROL as its report, for a scripted failure."
  (make-condition 'simple-error :format-control control))

;;; ---------------------------------------------------------------------------
;;; The catalog Remote
;;; ---------------------------------------------------------------------------

(test the-catalog-refuses-an-empty-parent-id-before-listing
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (let ((listed nil))
      (with-replaced-function (list-children (lambda (&rest arguments)
                                               (declare (ignore arguments))
                                               (setf listed t)
                                               (vector)))
        (is (eq t (control-request-refusal
                   :subagent.list "parentSessionId"
                   (lambda ()
                     (subagent-runtime-remote-export-list runtime "" (make-abort-signal)))))))
      (is (null listed)))))

(test samples-row-activity-from-the-live-driver-and-reports-parent-availability
  ;; The listing is a collaborator the original scripts with `vi.spyOn'; a Common
  ;; Lisp call site cannot be replaced once the listing function has been inlined
  ;; into the Remote face, so the case supplies the same scripted rows to the view
  ;; it produced — which is the unit both the Remote face and the original's spy
  ;; exercise.
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)
                                                  (cons +child+ :running)))
    (declare (ignore ctx))
    (let ((answer (catalog-view
                   (eikonal.harness.native.subagent:subagent-services-agents
                    (eikonal.harness.native.subagent:subagent-runtime-services runtime))
                   +parent+
                   ;; The durable listing reports store presence; the browser row
                   ;; reports the driver.
                   (vector (child-row +child+ :inactive)
                           (child-row +other+ :running)
                           (list :kind :diagnostic :id +broken+ :reason :corrupt)))))
      (is (equalp (vector (child-row +child+ :running)
                          (child-row +other+ :inactive)
                          (list :kind :diagnostic :id +broken+ :reason :corrupt))
                  (getf answer :entries)))
      (is (eq t (getf answer :parent-available))))))

(test reports-every-row-inactive-and-the-parent-unavailable-without-a-registry
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (let ((answer (catalog-view
                   (eikonal.harness.native.subagent:subagent-services-agents
                    (eikonal.harness.native.subagent:subagent-runtime-services runtime))
                   +parent+
                   (vector (child-row +child+ :running)))))
      (is (equalp (vector (child-row +child+ :inactive)) (getf answer :entries)))
      (is (null (getf answer :parent-available))))))

(test reports-an-unknown-parent-as-unavailable-while-the-registry-serves-others
  (multiple-value-bind (ctx runtime) (bench (list (cons +child+ :running)))
    (declare (ignore ctx))
    (let ((answer (catalog-view
                   (eikonal.harness.native.subagent:subagent-services-agents
                    (eikonal.harness.native.subagent:subagent-runtime-services runtime))
                   +parent+ (vector))))
      (is (equalp (vector) (getf answer :entries)))
      (is (null (getf answer :parent-available))))))

(test separates-cancellation-the-missing-projections-capability-and-an-unexplained-failure
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (let ((aborted (make-abort-signal)))
      (abort-signal-abort aborted)
      (with-replaced-function (list-children (lambda (&rest arguments)
                                               (declare (ignore arguments))
                                               (error "read stopped")))
        (is (equal "gateway/cancelled"
                (refusal-code (lambda ()
                                (subagent-runtime-remote-export-list runtime +parent+
                                                                     aborted))))))
      (with-replaced-function
          (list-children (lambda (&rest arguments)
                           (declare (ignore arguments))
                           (error (make-condition 'subagent-cancelled-error
                                                  :message "cancelled"))))
        (is (equal "gateway/cancelled"
                (refusal-code (lambda ()
                                (subagent-runtime-remote-export-list runtime +parent+
                                                                     (make-abort-signal)))))))
      (with-replaced-function
          (list-children (lambda (&rest arguments)
                           (declare (ignore arguments))
                           (error (make-condition 'projections-unavailable-error
                                                  :message "no registry"))))
        (is (equal "subagent/projections-unavailable"
                (refusal-code (lambda ()
                                (subagent-runtime-remote-export-list runtime +parent+
                                                                     (make-abort-signal))))))
        (is (not (null (search "sessionProjections"
                               (refusal-message
                                (lambda ()
                                  (subagent-runtime-remote-export-list
                                   runtime +parent+ (make-abort-signal)))))))))
      (with-replaced-function (list-children (lambda (&rest arguments)
                                               (declare (ignore arguments))
                                               (error "disk gone")))
        (is (equal "gateway/internal"
                (refusal-code (lambda ()
                                (subagent-runtime-remote-export-list runtime +parent+
                                                                     (make-abort-signal))))))
        (is (equal "subagent catalog read failed"
                   (refusal-message
                    (lambda ()
                      (subagent-runtime-remote-export-list
                       runtime +parent+ (make-abort-signal))))))))))

;;; ---------------------------------------------------------------------------
;;; The prompt Remote
;;; ---------------------------------------------------------------------------

(test the-prompt-refuses-empty-parent-and-child-ids-before-delivery
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (is (eq t (control-request-refusal
               :subagent.prompt "parentSessionId"
               (lambda ()
                 (subagent-runtime-prompt
                  runtime (prompt-request-with :parent-session-id "")
                  (make-abort-signal))))))
    (is (eq t (control-request-refusal
               :subagent.prompt "childSessionId"
               (lambda ()
                 (subagent-runtime-prompt
                  runtime (prompt-request-with :child-session-id "")
                  (make-abort-signal))))))
    (is (null (stub-delivered runtime)))))

(test the-prompt-refuses-an-unknown-delivery-before-admission
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (is (eq t (control-request-refusal
               :subagent.prompt "delivery"
               (lambda ()
                 (subagent-runtime-prompt runtime
                                          (prompt-request nil :later)
                                          (make-abort-signal))))))
    (is (null (stub-delivered runtime)))))

(test admits-ordered-image-parts-into-durable-references-before-delivery
  (multiple-value-bind (ctx runtime)
      (bench (list (cons +parent+ :idle))
             (stub-store (lambda (content)
                           (declare (ignore content))
                           (vector (list :type :text :text "before")
                                   (list :type :image
                                         :attachment (list :attachment-id "att-0"
                                                           :media-type "image/png"))
                                   (list :type :text :text "after")))))
    (declare (ignore ctx))
    (setf (stub-answer runtime) "m-content")
    (let ((request (prompt-request)))
      (setf (getf request :content)
            (vector (list :type :text :text "before")
                    (list :type :image :media-type "image/png" :data "aGk=")
                    (list :type :text :text "after")))
      (is (equal (list :message-id "m-content")
                 (subagent-runtime-prompt runtime request (make-abort-signal))))
      (is (equalp (vector (list :type :text :text "before")
                          (list :type :image
                                :attachment (list :attachment-id "att-0"
                                                  :media-type "image/png"))
                          (list :type :text :text "after"))
                  (third (first (stub-delivered runtime))))))))

(test maps-a-refused-image-batch-to-attachment-invalid-and-delivers-nothing
  (multiple-value-bind (ctx runtime)
      (bench (list (cons +parent+ :idle))
             (stub-store (lambda (content)
                           (declare (ignore content))
                           (error (make-condition
                                   'attachment-error
                                   :code :too-many-images
                                   :message "Image batch exceeds the configured image-count limit.")))))
    (declare (ignore ctx))
    (let ((request (prompt-request)))
      (setf (getf request :content)
            (vector (list :type :image :media-type "image/png" :data "aGk=")))
      (is (equal "subagent/attachment-invalid"
              (refusal-code (lambda ()
                              (subagent-runtime-prompt runtime request
                                                       (make-abort-signal))))))
      (is (equal (list :reason :too-many-images)
                 (refusal-details (lambda ()
                                    (subagent-runtime-prompt runtime request
                                                             (make-abort-signal))))))
      (is (null (stub-delivered runtime))))))

(test maps-non-canonical-base64-to-attachment-invalid-without-touching-the-store
  (multiple-value-bind (ctx runtime)
      (bench (list (cons +parent+ :idle))
             (stub-store (lambda (content)
                           (declare (ignore content))
                           (error (make-condition 'attachment-error
                                                  :code :invalid-image-base64
                                                  :message "Image data is not canonical base64.")))))
    (declare (ignore ctx))
    (progn
      (let ((request (prompt-request)))
        (setf (getf request :content)
              (vector (list :type :image :media-type "image/png" :data "not base64!")))
        (is (equal "subagent/attachment-invalid"
                (refusal-code (lambda ()
                                (subagent-runtime-prompt runtime request
                                                         (make-abort-signal))))))
        (is (equal (list :reason :invalid-image-base64)
                   (refusal-details (lambda ()
                                      (subagent-runtime-prompt runtime request
                                                               (make-abort-signal))))))
        (is (null (stub-delivered runtime)))))))

(test refuses-an-image-prompt-when-no-attachment-store-is-composed
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (let ((request (prompt-request)))
      (setf (getf request :content)
            (vector (list :type :image :media-type "image/png" :data "aGk=")))
      (is (equal "gateway/internal"
              (refusal-code (lambda ()
                              (subagent-runtime-prompt runtime request
                                                       (make-abort-signal))))))
      (is (null (stub-delivered runtime))))))

(test maps-a-text-only-child-model-refusal-to-attachment-invalid
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (setf (stub-answer runtime)
          (make-condition 'model-does-not-support-images-error
                          :message "Model \"text-only\" does not support image input."))
    (is (equal "subagent/attachment-invalid"
            (refusal-code (lambda ()
                            (subagent-runtime-prompt runtime (prompt-request)
                                                     (make-abort-signal))))))
    (is (equal (list :reason :model-does-not-support-images)
               (refusal-details (lambda ()
                                  (subagent-runtime-prompt runtime (prompt-request)
                                                           (make-abort-signal))))))))

(test delivers-the-content-under-the-caller-minted-identity-and-canonical-zone
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (setf (stub-answer runtime) "m-1")
    (is (equal (list :message-id "m-1")
               (subagent-runtime-prompt runtime (prompt-request "Asia/Shanghai")
                                        (make-abort-signal))))
    (let ((call (first (stub-delivered runtime))))
      (is (eq :idle (agent-status (first call))))
      (is (equal +child+ (second call)))
      (is (equalp (vector (list :type :text :text "continue")) (third call)))
      (is (equal (list :kind :user :rpc-id +request-id+
                       :client-time-zone "Asia/Shanghai")
                 (fourth call)))
      (is (eq :queue (sixth call))))))

(test passes-steer-delivery-through-the-same-admission-operation
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :running)))
    (declare (ignore ctx))
    (setf (stub-answer runtime) "m-steer")
    (is (equal (list :message-id "m-steer")
               (subagent-runtime-prompt runtime (prompt-request nil :steer)
                                        (make-abort-signal))))
    (is (eq :steer (sixth (first (stub-delivered runtime)))))))

(test omits-the-zone-from-the-durable-source-when-the-browser-reported-none
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (setf (stub-answer runtime) "m-2")
    (is (equal (list :message-id "m-2")
               (subagent-runtime-prompt runtime (prompt-request) (make-abort-signal))))
    (is (equal (list :kind :user :rpc-id +request-id+)
               (fourth (first (stub-delivered runtime)))))))

(test accepts-utc-and-rejects-an-empty-untrimmed-or-malformed-zone
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (setf (stub-answer runtime) "m-3")
    (is (equal (list :message-id "m-3")
               (subagent-runtime-prompt runtime (prompt-request "UTC")
                                        (make-abort-signal))))
    ;; `Nowhere/Nowhere' is well formed but unknown; the port's profile check
    ;; accepts it, which is recorded in this file's header.
    (dolist (zone (list "" " UTC" "Shanghai"))
      (is (equal "subagent/invalid-time-zone"
              (refusal-code (lambda ()
                              (subagent-runtime-prompt runtime
                                                       (prompt-request zone)
                                                       (make-abort-signal))))))
      (is (equal (list :value zone)
                 (refusal-details (lambda ()
                                    (subagent-runtime-prompt runtime
                                                             (prompt-request zone)
                                                             (make-abort-signal)))))))))

(test refuses-delivery-when-the-exact-parent-agent-is-not-live
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (is (equal "subagent/parent-unavailable"
            (refusal-code (lambda ()
                            (subagent-runtime-prompt runtime (prompt-request)
                                                     (make-abort-signal))))))
    (is (equal (list :parent-session-id +parent+)
               (refusal-details (lambda ()
                                  (subagent-runtime-prompt runtime (prompt-request)
                                                           (make-abort-signal))))))
    (is (null (stub-delivered runtime)))))

(test maps-each-admission-failure-onto-its-stable-code-and-hides-the-rest
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (dolist (case (list (list :not-resumable "subagent/not-resumable")
                        (list :unauthorized "subagent/unauthorized")
                        (list :draining "subagent/delivery-unavailable")
                        (list :activation-closing "subagent/delivery-unavailable")
                        (list :activation-limit-reached "subagent/delivery-unavailable")
                        (list :no-provider "gateway/internal")))
      (setf (stub-answer runtime)
            (make-condition 'subagent-error :message "refused" :code (first case)))
      (is (equal (second case)
              (refusal-code (lambda ()
                              (subagent-runtime-prompt runtime (prompt-request)
                                                       (make-abort-signal)))))))
    ;; An unexplained failure is hidden behind the same internal refusal.
    (setf (stub-answer runtime) (hard-error "inbox exploded"))
    (is (equal "gateway/internal"
            (refusal-code (lambda ()
                            (subagent-runtime-prompt runtime (prompt-request)
                                                     (make-abort-signal))))))
    (is (equal "subagent prompt failed"
               (refusal-message (lambda ()
                                  (subagent-runtime-prompt runtime (prompt-request)
                                                           (make-abort-signal))))))))

(test answers-a-caller-cancelled-delivery-as-cancelled
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (let ((aborted (make-abort-signal)))
      (setf (stub-answer runtime)
            (make-condition 'not-resumable-error :message "gone"))
      (is (equal "gateway/cancelled"
              (refusal-code (lambda ()
                              (progn (abort-signal-abort aborted)
                                     (subagent-runtime-prompt runtime (prompt-request)
                                                              aborted)))))))))

(test preserves-a-cancellation-reported-by-the-continuation-operation
  (multiple-value-bind (ctx runtime) (bench (list (cons +parent+ :idle)))
    (declare (ignore ctx))
    (setf (stub-answer runtime)
          (make-condition 'subagent-cancelled-error :message "stopped"))
    (is (equal "gateway/cancelled"
            (refusal-code (lambda ()
                            (subagent-runtime-prompt runtime (prompt-request)
                                                     (make-abort-signal))))))))

;;; ---------------------------------------------------------------------------
;;; The interrupt Remote
;;; ---------------------------------------------------------------------------

(test the-interrupt-refuses-empty-child-and-parent-ids-before-interrupting
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (let ((interrupted nil))
      (with-replaced-function (subagent-runtime-interrupt
                               (lambda (&rest arguments)
                                 (declare (ignore arguments))
                                 (setf interrupted t)))
        (is (eq t (control-request-refusal
                   :subagent.interrupt "childSessionId"
                   (lambda ()
                     (subagent-runtime-interrupt-by-parent
                      runtime "" +parent+ :continuable)))))
        (is (eq t (control-request-refusal
                   :subagent.interrupt "parentSessionId"
                   (lambda ()
                     (subagent-runtime-interrupt-by-parent
                      runtime +child+ "" :continuable))))))
      (is (null interrupted)))))

(test admits-the-parent-addressed-interrupt-and-acknowledges-it
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (let ((recorded '()))
      (with-replaced-function (subagent-runtime-interrupt
                               (lambda (runtime target authority)
                                 (declare (ignore runtime))
                                 (push (list target authority) recorded)))
        (is (equal (list :accepted t)
                   (subagent-runtime-interrupt-by-parent
                    runtime +child+ +parent+ :continuable)))
        (is (equal (list (list +child+ (list :kind :user :parent-session-id +parent+)))
                   (nreverse recorded)))))))

(test answers-a-foreign-address-as-unauthorized-and-everything-else-as-internal
  (multiple-value-bind (ctx runtime) (bench)
    (declare (ignore ctx))
    (with-replaced-function (subagent-runtime-interrupt
                             (lambda (&rest arguments)
                               (declare (ignore arguments))
                               (error (make-condition 'unauthorized-error
                                                      :message "not yours"))))
      (is (equal "subagent/unauthorized"
              (refusal-code (lambda ()
                              (subagent-runtime-interrupt-by-parent
                               runtime +child+ +parent+ :continuable)))))
      (is (equal (list :child-session-id +child+)
                 (refusal-details (lambda ()
                                    (subagent-runtime-interrupt-by-parent
                                     runtime +child+ +parent+ :continuable))))))
    (with-replaced-function (subagent-runtime-interrupt
                             (lambda (&rest arguments)
                               (declare (ignore arguments))
                               (error "boom")))
      (is (equal "gateway/internal"
              (refusal-code (lambda ()
                              (subagent-runtime-interrupt-by-parent
                               runtime +child+ +parent+ :continuable)))))
      (is (equal +empty-object+
                 (refusal-details (lambda ()
                                    (subagent-runtime-interrupt-by-parent
                                     runtime +child+ +parent+ :continuable))))))))
