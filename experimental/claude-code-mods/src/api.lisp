;;;; api.lisp --- the `$` a hook receives
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/api.ts': each method
;;;; shapes its arguments into the mods API event of the same name and hands it to
;;;; the binding's invoke, which runs the mods loaded before this one and then the
;;;; engine's implementation.  The hook's clock pauses while a call is awaited,
;;;; except for `$.clock.sleep`, which counts as the hook's own time.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The API is a structure of methods
;;;;     `ModsApi' is an object literal whose namespaces are frozen objects; here a
;;;;     MODS-API holds a table from `"<namespace>.<method>"' to a closure, so a
;;;;     caller (and the test kit) can reach one method by name.
;;;;   Unserved members are a lookup answer
;;;;     A Proxy turns an unknown member into a rejecting function; MODS-API-CALL
;;;;     answers the same `no implementation for <namespace>.<member>' refusal.
;;;;   `call' and `fire' are the same two paths
;;;;     `call' pauses the clock around the invoke; `fire' reports a rejected
;;;;     fire-and-forget call rather than answering it.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (api-binding
            (:constructor make-api-binding (&key mod clock invoke timers report)))
  "What one `$' instance is bound to."
  (mod nil :read-only t)
  (clock nil :read-only t)
  (invoke nil :read-only t)
  (timers nil :read-only t)
  (report nil :read-only t))

(defstruct (mods-api
            (:constructor %make-mods-api (binding methods)))
  "The `$` one hook invocation receives."
  (binding nil :read-only t)
  (methods (make-hash-table :test #'equal) :read-only t))

(defun mods-api-invoke (api op input)
  "Raise one mods API call as its event and answer the chain's value."
  (funcall (api-binding-invoke (mods-api-binding api)) op input))

(defun %pause (clock)
  (when clock (budget-clock-pause clock)))

(defun %resume (clock)
  (when clock (budget-clock-resume clock)))

(defun mods-api-call (api op input)
  "Call OP with INPUT, pausing the hook's clock while it runs."
  (let ((clock (api-binding-clock (mods-api-binding api))))
    (%pause clock)
    (unwind-protect (mods-api-invoke api op input)
      (%resume clock))))

(defun mods-api-fire (api op input)
  "Call OP with INPUT fire-and-forget, reporting a rejection."
  (handler-case (progn (mods-api-invoke api op input) nil)
    (error (condition)
      (let ((report (api-binding-report (mods-api-binding api))))
        (when report
          (funcall report (format nil "~a: $.~a failed: ~a"
                                  (loaded-mod-name (api-binding-mod (mods-api-binding api)))
                                  op condition)))))))

(defun %method (api path function)
  (setf (gethash path (mods-api-methods api)) function))

(defun mods-api-call-method (api path &rest arguments)
  "Call the served method PATH with ARGUMENTS.

An unserved method answers the same refusal the original's Proxy produces, naming
the mod and the member."
  (let ((function (gethash path (mods-api-methods api))))
    (if function
        (apply function arguments)
        (error "~a: no implementation for ~a"
               (loaded-mod-name (api-binding-mod (mods-api-binding api)))
               (substitute #\. #\/ path)))))

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun make-mods-api (binding)
  "Build the `$` for one hook invocation."
  (let ((api (%make-mods-api binding (make-hash-table :test #'equal))))
    (let ((mod (api-binding-mod binding)))
      ;; plugin: facts, not methods.
      (%method api "plugin" (lambda () (list "name" (loaded-mod-name mod)
                                             "root" (loaded-mod-root mod)))))
    (%method api "ui/log"
             (lambda (text &optional options)
               (mods-api-fire api "ui.log"
                              (list "text" text
                                    "to" (or (%field (or options '()) "to") "transcript")))))
    (%method api "ui/toast"
             (lambda (text &optional options)
               (let ((timeout (%field (or options '()) "timeoutMs")))
                 (mods-api-fire api "ui.toast"
                                (append (list "text" text)
                                        (when timeout (list "timeoutMs" timeout)))))))
    (%method api "ui/status"
             (lambda (&optional text)
               (mods-api-fire api "ui.status" (list "text" text))))
    (%method api "ui/invalidate"
             (lambda (event)
               (mods-api-fire api "ui.invalidate" (list "event" event))))
    (%method api "state/get"
             (lambda (reference)
               (mods-api-call api "state.get"
                              (list "plugin" (%field reference "plugin")
                                    "key" (%field reference "key")))))
    (%method api "state/set"
             (lambda (reference value)
               (mods-api-call api "state.set"
                              (list "plugin" (%field reference "plugin")
                                    "key" (%field reference "key")
                                    "value" value))))
    (%method api "store/get" (lambda (key) (mods-api-call api "store.get" (list "key" key))))
    (%method api "store/set"
             (lambda (key value) (mods-api-call api "store.set" (list "key" key "value" value))))
    (%method api "store/delete" (lambda (key) (mods-api-call api "store.delete" (list "key" key))))
    (%method api "store/keys" (lambda () (mods-api-call api "store.keys" '())))
    (%method api "clock/now" (lambda () (mods-api-call api "clock.now" '())))
    ;; Every timer a mod schedules belongs to the binding's set, which the engine
    ;; closes when the mod unloads; the object a mod receives exposes `cancel'.
    (flet ((timer-object (timer)
             (list "cancel" (lambda () (mod-timer-cancel timer)))))
      (%method api "clock/after"
               (lambda (ms handler)
                 (timer-object (timer-set-after (api-binding-timers (mods-api-binding api))
                                                ms handler))))
      (%method api "clock/every"
               (lambda (ms handler)
                 (timer-object (timer-set-every (api-binding-timers (mods-api-binding api))
                                                ms handler)))))
    ;; `clock.sleep' is the one call the clock does NOT pause around.
    (%method api "clock/sleep" (lambda (ms) (mods-api-invoke api "clock.sleep" (list "ms" ms))))
    (%method api "fs/read" (lambda (path) (mods-api-call api "fs.read" (list "path" path "as" "text"))))
    (%method api "fs/write"
             (lambda (path text) (mods-api-call api "fs.write" (list "path" path "text" text))))
    (%method api "fs/list"
             (lambda (&optional (path ".")) (mods-api-call api "fs.list" (list "path" path))))
    (%method api "fs/exists" (lambda (path) (mods-api-call api "fs.exists" (list "path" path))))
    (%method api "fs/stat"
             (lambda (path) (mods-api-call api "fs.stat" (list "path" path "resolve" t))))
    (%method api "process/run"
             (lambda (argv &optional init)
               (mods-api-call api "process.run"
                              (append (list "argv" argv) (when init (list "init" init))))))
    (%method api "http/fetch"
             (lambda (url &optional init)
               (mods-api-call api "http.fetch"
                              (append (list "url" url) (when init (list "init" init))))))
    (%method api "env/get" (lambda (name) (mods-api-call api "env.get" (list "name" name))))
    (%method api "env/set"
             (lambda (name &optional value)
               (mods-api-call api "env.set"
                              (append (list "name" name) (when value (list "value" value))))))
    api))
