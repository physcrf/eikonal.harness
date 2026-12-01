;;;; call-config.lisp --- the conversation call header and its identity
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/call-config.ts).
;;;;
;;;; Provider routing, model, reasoning effort, and sampling values are
;;;; request-header state that can affect cache reuse.  A request waterfall
;;;; replaces them, and the loop logs a changed snapshot rather than allowing
;;;; silent per-call drift, which is what the field-wise comparison below is for.
;;;;
;;;;   call config  (:provider "…" :model "…" [:reasoning-effort "…"]
;;;;                 [:temperature 0.5] [:max-tokens 100] [:stop #("…")])
;;;;
;;;; Three differences from the original:
;;;;
;;;;   A request is a plist
;;;;     `GenerateOptions` is the plist TYPES.LISP documents, so the process-local
;;;;     identity set is keyed by object identity over plists rather than over
;;;;     JavaScript objects.
;;;;
;;;;   The identity set is weakly keyed
;;;;     `WeakSet` holds its members only while something else does.  A hash table
;;;;     with :WEAKNESS :KEY does the same here, which matters because a
;;;;     long-running process builds one request per model call and a strong table
;;;;     would retain every one of them.
;;;;
;;;;   Immutability is not re-implemented
;;;;     `callConfigEquals` only reads, and the `deepFreeze` the loop applies to
;;;;     each built request has no counterpart; see EIKONAL.HARNESS.UTIL.VALUES, which drops
;;;;     it, and MESSAGE.LISP, where the detaching copy takes its place.

(in-package #:eikonal.harness.native.llm)

(defparameter *agent-loop-requests*
  (make-hash-table :test #'eq :weakness :key)
  "The request objects this process's agent loop assembled.

Identity is the point: the marker distinguishes a request the loop built, whose
content is a pure function of the session log, from a hand-built one-shot that
merely looks the same.

A special variable rather than a constant: the table is written when a request is
assembled and read when it is identified, so it is mutable process-local state.")

(defun call-config-equals (a b)
  "Whether A and B state the same call configuration.

Every field is compared, including the stop list element-wise, because this is
the comparison a caller runs to decide whether a proposed configuration is a real
change worth a logged header snapshot or the held one restated."
  (when (and (equal (getf a :provider) (getf b :provider))
             (equal (getf a :model) (getf b :model))
             (equal (getf a :reasoning-effort) (getf b :reasoning-effort))
             (equal (getf a :temperature) (getf b :temperature))
             (equal (getf a :max-tokens) (getf b :max-tokens)))
    (let ((stop-a (getf a :stop))
          (stop-b (getf b :stop)))
      (if (or (null stop-a) (null stop-b))
          (eq stop-a stop-b)
          (and (= (length stop-a) (length stop-b))
               (every #'string= stop-a stop-b))))))

(defun mark-agent-loop-request (request)
  "Record REQUEST as assembled by this process's agent loop, and return it."
  (setf (gethash request *agent-loop-requests*) t)
  request)

(defun is-agent-loop-request (request)
  "Whether REQUEST is the exact object MARK-AGENT-LOOP-REQUEST recorded.

A copy with the same content is not one, which is the distinction the marker
exists to make."
  (and (gethash request *agent-loop-requests*) t))

;;; ---------------------------------------------------------------------------
;;; Per-call configuration
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +call-control-keys+ '(:reasoning-effort :temperature :max-tokens :stop)
  :test #'equalp
  :documentation "The sampling controls a caller may propose or an adapter may default.")

(defun merge-call-controls (base over)
  "BASE's controls with OVER's stated fields replacing them.

Later writes replace earlier ones, which is what composing configuration functions
means; an ABSENT member in OVER keeps BASE's."
  (let ((merged (copy-list base)))
    (loop for (key value) on over by #'cddr
          do (setf (getf merged key) value))
    merged))

(defun %assert-controls (controls)
  "Refuse a controls plist carrying a member no control names."
  (loop for (key nil) on controls by #'cddr
        unless (member key +call-control-keys+ :test #'eq)
          do (error "llm: ~s is not a call control" key))
  controls)

(defun apply-call-configuration (controls model configure)
  "CONTROLS after CONFIGURE, or CONTROLS itself without one.

CONFIGURE is the `ConfigureCall' hook: a pure function of the detached proposed
controls and the captured model's metadata, answering the concrete controls.  It
cannot change the route — that is request-header state — so a result naming another
provider or model is refused here."
  (unless configure
    (return-from apply-call-configuration controls))
  (let ((result (funcall configure (copy-list controls) model)))
    (when (or (member :provider result :test #'eq)
              (member :model result :test #'eq))
      (error "llm: a call configuration cannot change the captured route"))
    (%assert-controls result)))

(defun resolve-call-config (header controls adapter-defaults)
  "The concrete call configuration of one request.

HEADER supplies `:provider' and `:model' — the captured route — and the controls it
states; CONTROLS are the caller's proposals, which win; ADAPTER-DEFAULTS apply only to
a control neither of them stated.  Answers a plist in the header's own vocabulary."
  (let* ((proposed (merge-call-controls header controls))
         (defaults (or adapter-defaults '()))
         (resolved (copy-list proposed)))
    (dolist (key '(:reasoning-effort :max-tokens))
      (when (and (null (member key proposed :test #'eq))
                 (getf defaults key))
        (setf (getf resolved key) (getf defaults key))))
    resolved))
