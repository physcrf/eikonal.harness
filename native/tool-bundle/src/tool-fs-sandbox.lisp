;;;; sandbox.lisp --- the sandbox-escalation API shared by `write' and `edit'
;;;;
;;;; Port of `fs/tool-fs/src/sandbox.ts'.  The per-call policy resolution, the
;;;; advertised escalation fields, and the denial-marker mapping all delegate the
;;;; vocabulary and the fail-closed approval sequence to the sandbox seam (the
;;;; same pieces the bash tool uses), so bash and the filesystem tools escalate
;;;; identically.  Built ONCE per service from the injected filesystem's sandbox
;;;; mode and shared by every mutating tool.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The controller is an instance of one class
;;;;     `FsSandboxController' is a framework-free product of the injected instances;
;;;;     a Common Lisp class with a constructor is what carries the resolved facts
;;;;     without re-reading the context per call.
;;;;   `ctx.get("approval")' is an injected instance
;;;;     The escalation choreography needs the approval service structurally; the
;;;;     seam's abstract ESCALATION-APPROVER is what an approval service satisfies
;;;;     by subclassing, so this file defines that subclass and forwards each
;;;;     request to APPROVAL-SERVICE-REQUEST — the reading EIKONAL.HARNESS.SHELL.TOOL-BASH
;;;;     settled on.  The native service receives the approval service as a
;;;;     constructor argument and hands it to the controller.
;;;;   A sandbox policy is a plist
;;;;     `SandboxExecutionPolicy' is `(:mode :workspace-root [:session-id])', and
;;;;     its `mode' is replaced through one helper rather than an object spread.

(in-package #:eikonal.harness.native.tool-fs)

;;; ---------------------------------------------------------------------------
;;; The escalation choreography's approval channel
;;; ---------------------------------------------------------------------------

(defclass %approval-adapter (escalation-approver)
  ((service :initarg :service :reader %approval-adapter-service))
  (:documentation
   "The ESCALATION-APPROVER an approval service satisfies structurally upstream.

The class carries no state beyond the wrapped service; each request is forwarded
to the approval seam's own request path, so the audit pair and the policy gate
stay in one owner."))

(defmethod escalation-approver-request ((adapter %approval-adapter) request)
  "Forward one escalation approval request to the wrapped approval service."
  (approval-service-request (%approval-adapter-service adapter) request))

;;; ---------------------------------------------------------------------------
;;; The controller
;;; ---------------------------------------------------------------------------

(defclass fs-sandbox-controller ()
  ((escalation-modes :initarg :escalation-modes
                     :reader fs-sandbox-controller-escalation-modes)
   (policy :initarg :policy :reader %policy)
   (approval :initarg :approval :initform nil :reader %approval))
  (:documentation
   "The filesystem escalation API: advertisement gating, per-call policy
resolution, the one-approved wider retry, and denial-marker mapping.

ESCALATION-MODES is empty when no confining backend is mounted; a confining
backend without the shared policy service fails the load, because every mutation
would have to guess the per-call policy."))

(defun make-fs-sandbox-controller (filesystem policy approval)
  "Build the escalation API the injected FILESYSTEM requires.

A filesystem that confines but has no shared sandbox-policy resolver fails the
load.  APPROVAL, when supplied, is the instance the escalation adapter forwards
to; NIL means this composition composes no approval service, which the shared
choreography refuses fail-closed."
  (let ((default-mode (file-system-sandbox-mode filesystem)))
    (when (and default-mode (null policy))
      (error 'sandbox-policy-missing-composition-error))
    (make-instance 'fs-sandbox-controller
                   :escalation-modes (if default-mode
                                         (coerce +escalation-targets+ 'list)
                                         '())
                   :policy policy
                   :approval approval)))

(defun fs-sandbox-controller-schema-fields (controller)
  "The escalation schema fields for a mutating tool's parameters.

Call it only under a confining backend (guard on
FS-SANDBOX-CONTROLLER-ESCALATION-MODES); the enum pins the closed target
vocabulary, and the strict-wider check happens per call at execution."
  (list "sandbox_permissions"
        (list "type" "string"
              "enum" (map 'vector (lambda (mode) (string-downcase (symbol-name mode)))
                          (fs-sandbox-controller-escalation-modes controller))
              "description"
              (concatenate
               'string
               "The wider sandbox mode this file operation needs. Only valid as "
               "a one-shot retry of an operation the sandbox just denied; requires "
               "justification and user approval."))
        "justification"
        (list "type" "string"
              "description"
              (concatenate
               'string
               "Required with sandbox_permissions: one sentence for the user "
               "explaining why this exact file operation needs the wider access."))))

(defun %with-mode (policy mode)
  "POLICY with its `:MODE' replaced by MODE, keeping every other member."
  (list* :mode mode (loop for (key value) on policy by #'cddr
                          unless (eq key :mode) append (list key value))))

(defun fs-sandbox-controller-resolve-policy (controller tool-name args exec)
  "The policy to stamp onto this mutation, or NIL for an unsandboxed backend.

An approved escalation grant — a strictly wider retry resolved through the
approval seam before anything executes — else the session's standing mode.
Repeating the standing mode requires no approval, and the calling session's cwd
travels as the workspace root.  The escalation argument pairing is validated
first, and a non-grant fails closed inside the shared choreography."
  (validate-escalation-args (json-object-field args "sandbox_permissions")
                            (json-object-field args "justification"))
  (let* ((session (%execution-session exec))
         (service (%policy controller))
         (standing (when service
                     (sandbox-policy-resolve service
                                             (if session (list :session session) '()))))
         (requested (json-object-field args "sandbox_permissions"))
         (justification (json-object-field args "justification")))
    (when (or (null requested) (null justification))
      (return-from fs-sandbox-controller-resolve-policy standing))
    (when (null (fs-sandbox-controller-escalation-modes controller))
      (error 'sandbox-escalation-unavailable-error))
    (%with-mode
     standing
     (approve-escalation
      (list :requested-mode (intern (string-upcase requested) :keyword)
            :justification justification
            :effective-mode (getf standing :mode)
            :subject "operation")
      (list :approver (let ((approval (%approval controller)))
                        (and approval
                             (make-instance '%approval-adapter :service approval)))
            :agent (execution-agent exec)
            :call-id (execution-call-id exec)
            :tool-name tool-name
            :signal (execution-signal exec))))))

(defun fs-sandbox-controller-map-error (controller error policy)
  "Map a thrown provider error for the model.

An FS_SANDBOX_DENIED becomes a fresh FS-ERROR whose text is the shared
`[sandbox: …]' denial marker plus the same-turn escalation hint, keeping the
structured code; any other error is returned unchanged."
  (declare (ignore controller))
  (if (and (typep error 'fs-error)
           (string= (harness.error.code error) +fs-sandbox-denied-code+))
      (make-fs-error
       (format nil "~a~%~a"
               (sandbox-denial-marker (getf policy :mode))
               (escalation-hint-marker "operation"))
       +fs-sandbox-denied-code+
       :cause error)
      error))
