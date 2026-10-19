;;;; local-service.lisp --- the worktrees service
;;;;
;;;; Port of the `WorktreeService' class: it owns the resolved configuration
;;;; and the seam objects, resolves the calling Session's sandbox policy, and
;;;; runs the checkout orchestration CHECKOUT.LISP declares.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The seams are captured at construction
;;;;     `ctx.subprocess', `ctx.sandbox', and the rest are read once and kept
;;;;     in SEAMS, which is what lets a test substitute them.
;;;;   The policy is resolved per create
;;;;     It depends on the calling Agent's Session, so the service resolves it
;;;;     inside `worktree-service-create' rather than at mount time.

(in-package #:eikonal.harness.experimental.worktree)

;;; ---------------------------------------------------------------------------
;;; The mounted service
;;; ---------------------------------------------------------------------------

(defun check-worktree-config (config)
  "Validate CONFIG for the service's CONFIG slot.

Answers `(VALUES RESOLVED NIL)' on success, or `(VALUES NIL ISSUES)' with one
issue when resolution refuses CONFIG — the shape cordis expects."
  (handler-case (values (resolve-worktree-config config) nil)
    (error (condition)
      (values nil (list (list (princ-to-string condition) nil))))))

(cordis:defservice local-worktree-service (worktree-service cordis:service)
    ((resolved-config :initform nil :accessor local-worktree-service-config)
     (seams :initform nil :accessor local-worktree-service-seams))
  :provide +worktrees-service-name+
  :inject (list +subprocess-service-name+ +sandbox-service-name+
                +fs-service-name+ +sandbox-policy-service-name+
                +working-directory-service-name+)
  :config #'check-worktree-config
  :documentation
  "The worktree runtime, registered as the `worktrees' service.

It owns the resolved configuration and the seam objects the create flow reads;
`worktree-service-create' resolves the calling Session's sandbox policy and runs
the checkout orchestration."
  )

(defun build-worktree-seams (ctx config)
  "The seam plist CTX's services provide for the worktree runtime."
  (let ((root (loop for current = ctx then (cordis:context-parent current)
                    while (and current (cordis:context-parent current))
                    finally (return current))))
    (list :subprocess (cordis:context-get root +subprocess-service-name+)
          :sandbox (cordis:context-get root +sandbox-service-name+)
          :fs (cordis:context-get root +fs-service-name+)
          :policy-service (cordis:context-get root +sandbox-policy-service-name+)
          :working-directory (cordis:context-get root +working-directory-service-name+)
          :ensure-directory
          (let ((wd (cordis:context-get root +working-directory-service-name+)))
            (lambda (agent signal)
              (working-directory-service-ensure wd agent :signal signal)))
          :publish-directory
          (let ((wd (cordis:context-get root +working-directory-service-name+)))
            (lambda (agent path signal)
              (working-directory-service-set wd agent path :signal signal)))
          :config config)))

(defmethod initialize-instance :after ((service local-worktree-service)
                                       &key &allow-other-keys)
  "Resolve the configuration and capture the seam objects.

An absent seam is left NIL here and refused when a create is attempted, so the
service still mounts on a host that lacks one of them."
  (let* ((ctx (cordis:service-ctx service))
         ;; The CONFIG slot's validator already answers the resolved structure, so
         ;; a configuration that arrives here is either raw (a direct
         ;; MAKE-INSTANCE) or resolved.
         (supplied (or (cordis:service-config service) '()))
         (config (if (worktree-config-p supplied)
                     supplied
                     (resolve-worktree-config supplied))))
    (setf (local-worktree-service-config service) config)
    (when ctx
      (handler-case
          (setf (local-worktree-service-seams service)
                (build-worktree-seams ctx config))
        (error () nil))))
  nil)

(defmethod worktree-service-create ((service local-worktree-service) agent request
                                    &key signal)
  "Resolve AGENT's policy and run the checkout orchestration."
  (let* ((config (local-worktree-service-config service))
         (seams (local-worktree-service-seams service))
         (policy-service (getf seams :policy-service)))
    (unless (and seams (getf seams :subprocess) (getf seams :sandbox) (getf seams :fs))
      (error "worktree: the service is not wired to a subprocess, sandbox, and filesystem provider"))
    (let ((policy (if policy-service
                      (sandbox-policy-resolve policy-service
                                              (list :session (agent-session agent)))
                      (getf seams :policy))))
      (create-worktree (append seams (list :policy policy))
                       config agent request :signal signal))))
