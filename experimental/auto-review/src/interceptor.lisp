;;;; interceptor.lisp --- the review gate on tool execution
;;;;
;;;; Port of `apply()' in `packages/experimental/auto-review/src/index.ts': the
;;;; `tools/pre-execute' listener that reviews a call when the Session's preset is
;;;; Auto, renders the reviewer's failure or denial, and leaves the downstream
;;;; decision alone when it is not an allow.
;;;;
;;;; Differences from the original:
;;;;   The gate is a function of a service plist
;;;;     `REVIEW-EXEC' takes the services and the review function, so a test can
;;;;     drive the whole decision table without an llm adapter.
;;;;   The lifecycle is one abort signal
;;;;     A closing integration cancels calls the reviewer had already accepted;
;;;;     the port has no promises to settle, so cancellation is read from the
;;;;     signal.

(in-package #:eikonal.harness.experimental.auto-review)

(alexandria:define-constant +auto-review-failed-error-name+ "AutoReviewFailedError"
  :test #'equalp
  :documentation "The name of the structured error a reviewer failure carries.")

(alexandria:define-constant +auto-review-failed-code+ "AUTO_REVIEW_FAILED"
  :test #'equalp
  :documentation "The structured code a reviewer failure carries.")

(defun %auto-review-error (format-string &rest arguments)
  (error 'simple-error
         :format-control format-string
         :format-arguments arguments))

(defun %failure-text (failure)
  (let ((message (getf failure :message))
        (code (getf failure :code)))
    (format nil "~@[~a~]~@[ (~a)~]" message code)))

(defun read-review-decision (chunks)
  "Read CHUNKS as the reviewer's answer: reasoning blocks, then one text block, stop.

Signals when the stream ends with an error/abort, emits no terminal finish, or
contains any other block shape."
  (let ((text-by-index (make-hash-table :test #'eql))
        (blocks '())
        (finished nil))
    (loop for chunk across chunks
          for type = (getf chunk :type)
          do (cond
               (finished
                (%auto-review-error "reviewer emitted data after its terminal finish"))
               ((eq type :block-start) nil)
               ((eq type :block-end)
                (let ((block (getf chunk :block)))
                  (push (getf block :type) blocks)))
               ((eq type :text-delta)
                (let ((index (getf chunk :index)))
                  (setf (gethash index text-by-index)
                        (concatenate 'string (or (gethash index text-by-index) "")
                                     (or (getf chunk :text) "")))))
               ((eq type :reasoning-delta) nil)
               ((eq type :tool-call-delta)
                (%auto-review-error "reviewer must emit no tool calls"))
               ((eq type :usage) nil)
               ((eq type :finish)
                (setf finished t)
                (let ((reason (getf chunk :reason)))
                  (case (getf reason :kind)
                    (:stop nil)
                    ((:error :aborted)
                     (%auto-review-error "reviewer ended with ~(~a~) ~a"
                                         (getf reason :kind)
                                         (%failure-text (getf reason :failure))))
                    (t (%auto-review-error "reviewer ended with ~(~a~)"
                                           (getf reason :kind))))))))
    (unless finished
      (%auto-review-error "reviewer emitted no terminal finish"))
    (let ((ordered (nreverse blocks)))
      (unless (and ordered
                   (eq (first (last ordered)) :text)
                   (every (lambda (type) (eq type :reasoning)) (butlast ordered)))
        (%auto-review-error
         "reviewer must emit zero or more reasoning blocks followed by exactly one text block"))
      (let ((text (gethash (1- (length ordered)) text-by-index)))
        (unless (and text (plusp (length text)))
          (%auto-review-error "reviewer emitted no text"))
        (parse-decision text)))))

(defun classify-risk (ctx agent exec signal shown &key cwd)
  "Review EXEC once through CTX's llm stream, answering the parsed decision.

SHOWN is the per-Session schema table later reviews extend; CWD overrides the
working-directory service, which is how a test reviews without mounting one."
  (let* ((working (cordis:context-get ctx +working-directory-service-name+))
         (cwd (or cwd
                  (working-directory-service-ensure working agent :signal signal)))
         (snapshot (review-snapshot agent exec :cwd cwd))
         (pending (json-object-field snapshot "pending")))
    (setf (gethash (getf pending "key") shown) (getf pending "schema"))
    (let ((chunks
            (llm-stream
             ctx
             (list :provider (json-object-field snapshot "provider")
                   :model (json-object-field snapshot "model")
                   :system +review-policy+
                   :messages (review-messages snapshot)
                   :temperature 0
                   :session-id (session-id (agent-session agent))
                   :purpose "auto-review"
                   :signal signal))))
      (read-review-decision chunks))))

(defun review-denied (exec &optional reason)
  "The final denial of EXEC, with REASON when the reviewer gave one."
  (list :kind :deny
        :reason (format nil "Auto review rejected tool \"~a\"; its body was not executed"
                        (execution-name exec))
        :info (append (list :name +auto-review-denied-error-name+
                            :code +auto-review-denied-code+)
                      (when reason (list :reason reason)))))

(defun review-ask-user (exec &optional reason)
  "Ask the user to decide EXEC after the reviewer denied it."
  (let ((denial (format nil "Auto review denied tool \"~a\"" (execution-name exec))))
    (list :kind :ask
          :reason (if reason (format nil "~a: ~a" denial reason) denial))))

(defun review-failed (exec condition)
  "The failure decision for EXEC, naming the reviewer's error rather than denying it."
  (list :kind :deny
        :reason (format nil "Auto review of tool \"~a\" failed; its body was not executed: ~a"
                        (execution-name exec) condition)
        :info (list :name +auto-review-failed-error-name+
                    :code +auto-review-failed-code+)))

(defun review-exec (services exec next)
  "The pre-execute decision for EXEC, reviewing it when its Session selects Auto.

SERVICES is a plist:
  :REVIEW      (AGENT EXEC SIGNAL SHOWN) -> decision
  :PRESETS     the permission-presets service
  :APPROVAL    the approval service, or NIL
  :SHOWN       a hash table from Session to its schema table
  :LIFECYCLE   an abort signal, or NIL
  :CURRENT-PRESET    (SESSION) -> preset name
  :APPROVAL-OVERRIDE (SESSION) -> :never / :ask / NIL
  :ACCEPTING-P a function answering whether the integration still admits calls
  :FUSE        how to fuse the caller signal with the lifecycle signal"
  (let* ((agent (execution-agent exec))
         (presets (getf services :presets))
         (lifecycle (getf services :lifecycle))
         (accepting (funcall (getf services :accepting-p)))
         (aborted (and lifecycle
                       (eikonal.harness.util.timeout:abort-signal-aborted-p lifecycle))))
    (cond
      ((or (null agent)
           (and (null (execution-parent exec))
                (equal (execution-name exec) +run-code-name+)))
       (funcall next))
      ((not (equal (funcall (getf services :current-preset) (agent-session agent))
                   +auto-preset+))
       (funcall next))
      ((or (not accepting) aborted)
       (list :kind :cancel))
      (t
       (let* ((signal (funcall (getf services :fuse) exec lifecycle))
              (shown (or (gethash (agent-session agent) (getf services :shown))
                         (let ((table (make-hash-table :test #'equal)))
                           (setf (gethash (agent-session agent) (getf services :shown)) table)
                           table)))
              (review nil)
              (error-text nil))
         (handler-case
             (setf review (funcall (getf services :review) agent exec signal shown))
           (error (condition) (setf error-text (princ-to-string condition))))
         (cond
           ((and lifecycle
                 (eikonal.harness.util.timeout:abort-signal-aborted-p lifecycle))
            (list :kind :cancel))
           ((null review)
            (review-failed exec error-text))
           ((and (equal (auto-review-decision-decision review) "deny")
                 (equal (funcall (getf services :approval-override)
                                 (agent-session agent))
                        :never))
            (review-denied exec (auto-review-decision-reason review)))
           (t
            (let ((downstream (funcall next)))
              (cond
                ((and lifecycle
                      (eikonal.harness.util.timeout:abort-signal-aborted-p lifecycle))
                 (list :kind :cancel))
                ((or (equal (auto-review-decision-decision review) "allow")
                     (not (eq (getf downstream :kind) :allow)))
                 downstream)
                (t (review-ask-user exec (auto-review-decision-reason review))))))))))))

(defun %fuse-review-signal (exec lifecycle)
  "EXEC's caller signal fused with LIFECYCLE, or whichever one exists."
  (let ((signals (remove nil (list (execution-signal exec) lifecycle))))
    (cond ((null signals) nil)
          ((null (cdr signals)) (first signals))
          (t (eikonal.harness.util.timeout:fuse-abort-signals signals)))))

(defun %shutdown (ctx services)
  "Stop admitting reviews; when the root fiber is live, move Auto Sessions off Auto."
  (setf (getf services :accepting) nil)
  (let* ((root (cordis:context-root ctx))
         (root-live (eq (cordis:fiber-state (cordis:context-fiber root)) :active)))
    (when root-live
      (dolist (session (session-store-list (getf services :sessions)))
        (when (equal (permission-preset-service-current (getf services :presets) session)
                     +auto-preset+)
          (permission-preset-service-set (getf services :presets) session
                                         "danger-full-access"))))
    (let ((lifecycle (getf services :lifecycle)))
      (when lifecycle
        (eikonal.harness.util.timeout:abort-signal-abort
         lifecycle "auto-review integration disposed")))))

(cordis:defplugin-class experimental-auto-review () ()
  :inject (list +approval-service-name+
                'eikonal.harness.native.llm:llm
                +permission-presets-service-name+
                +sessions-service-name+
                +tool-runtime-service-name+
                +working-directory-service-name+))

(defmethod cordis:activate ((plugin experimental-auto-review) scope)
  "Review tool calls for Sessions whose preset is Auto."
  (declare (ignore scope))
  (let* ((ctx (cordis:lifecycle-plugin-ctx plugin))
         (services
           (list :presets (cordis:context-get ctx +permission-presets-service-name+)
                 :approval (cordis:context-get ctx +approval-service-name+)
                 :sessions (cordis:context-get ctx +sessions-service-name+)
                 :shown (make-hash-table :test #'eq)
                 :accepting t
                 :lifecycle (eikonal.harness.util.timeout:make-abort-signal)))
         (review (lambda (agent exec signal shown)
                   (classify-risk ctx agent exec signal shown))))
    (setf (getf services :accepting-p) (lambda () (getf services :accepting))
          (getf services :review) review
          (getf services :fuse) #'%fuse-review-signal
          (getf services :current-preset)
          (lambda (session)
            (permission-preset-service-current (getf services :presets) session))
          (getf services :approval-override)
          (lambda (session)
            (if (getf services :approval)
                (approval-service-override-of (getf services :approval) session)
                nil)))
    (cordis:context-on ctx 'tools/pre-execute
                       (lambda (exec next) (review-exec services exec next))
                       :prepend t)
    (permission-preset-service-register-auto
     (getf services :presets) ctx
     (lambda ()
       (unless (getf services :accepting)
         (%auto-review-error "auto-review: integration is closing"))))
    (cordis:context-effect ctx
                           (lambda ()
                             (lambda () (%shutdown ctx services)))
                           "auto-review lifecycle")
    nil))
