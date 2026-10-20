;;;; config.lisp --- the minimal profile's configuration and tree lifetime
;;;;
;;;; RESOLVE-CONFIG is the one place this port turns start options and the
;;;; environment into the values the rows need, so a host that boots the tree
;;;; itself and a test that mounts it cannot disagree about them.  BOOT-TREE
;;;; mounts the file TREE.LISP builds and DISPOSE-TREE tears both down.
;;;;
;;;; This file used to live in DEPLOYMENT.LISP beside the turn API and the
;;;; socket.  It is here because the profile's configuration and tree belong to
;;;; the profile: a co-resident host that drives turns needs them, and it needs
;;;; neither the socket nor the terminal.

(in-package #:eikonal.harness.boot.minimal)

(defparameter +bin-name+ "eikonal.harness.boot.minimal"
  "The diagnostic prefix every boot failure from the minimal profile carries.")

;;; ---------------------------------------------------------------------------
;;; The driver configuration
;;; ---------------------------------------------------------------------------

(defun %cwd-string ()
  "The working directory as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun %config-merge (base overrides)
  "BASE with each key of OVERRIDES replaced in place.

GETF reads a key's first occurrence, so a key stated twice would keep the base
value; replacing in place is what makes an override visible."
  (let ((result (copy-list base)))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf result key) value))
    result))

(defun %parse-context-window (text)
  "TEXT as a positive integer, or NIL when it states nothing.

The original reads `Number(process.env.DSH_CONTEXT_WINDOW ?? 1000000)', so a value
that is not a number is a misconfiguration rather than a variable to ignore; the
whole string has to be the number, which is what makes `1000000x' a refusal."
  (when (and text (plusp (length text)))
    (multiple-value-bind (value end) (parse-integer text :junk-allowed t)
      (unless (and value (= end (length text)) (plusp value))
        (error 'driver-config-error :name :context-window))
      value)))

(defun resolve-config (options)
  "The resolved driver configuration for the START options plist OPTIONS.

The workspace defaults to the working directory, the port to 0 (an ephemeral
port), the provider and model to this port's llm-deepseek defaults, the
credential reference to `DEEPSEEK_API_KEY', and the endpoint to whatever
`DEEPSEEK_BASE_URL' states (omitted when it states nothing, so llm-deepseek's own
default applies).  `:CONFIG-OVERRIDES' is merged over all of it, then validated.
An override may also state `:PROTOCOL' (`:messages' or `:chat-completions') and,
to point llm-deepseek at a local endpoint, a `:BASE-URL'."
  (let* ((config (list :workspace (or (getf options :workspace) (%cwd-string))
                       :port (or (getf options :port) 0)
                       :provider +default-provider+
                       :model +default-model+
                       :api-key-env +default-api-key-env+
                       :base-url (uiop:getenv +base-url-env+)
                       :system-prompt (uiop:getenv +system-prompt-env+)
                       :context-window (%parse-context-window
                                        (uiop:getenv +context-window-env+))))
         (config (%config-merge config (getf options :config-overrides))))
    (unless (and (stringp (getf config :workspace))
                 (plusp (length (getf config :workspace))))
      (error 'driver-config-error :name :workspace))
    (unless (and (integerp (getf config :port)) (<= 0 (getf config :port) 65535))
      (error 'driver-config-error :name :port))
    (dolist (name '(:provider :model :api-key-env))
      (unless (and (stringp (getf config name)) (plusp (length (getf config name))))
        (error 'driver-config-error :name name)))
    (when (getf config :base-url)
      (unless (stringp (getf config :base-url))
        (error 'driver-config-error :name :base-url)))
    ;; The persona may be absent (the row supplies the original's sentence), but a
    ;; stated one must be text: an empty string is a stated, empty persona.
    (when (getf config :system-prompt)
      (unless (stringp (getf config :system-prompt))
        (error 'driver-config-error :name :system-prompt)))
    (when (getf config :context-window)
      (unless (and (integerp (getf config :context-window))
                   (plusp (getf config :context-window)))
        (error 'driver-config-error :name :context-window)))
    (when (getf config :protocol)
      (unless (member (getf config :protocol) '(:messages :chat-completions))
        (error 'driver-config-error :name :protocol)))
    config))

;;; ---------------------------------------------------------------------------
;;; Booting and disposing the tree
;;; ---------------------------------------------------------------------------

(defun boot-tree (config &key extra-rows patches)
  "Mount the minimal tree for CONFIG and answer (VALUES CTX TREE-PATH).

EXTRA-ROWS is appended to the profile's rows (see WRITE-TREE-FILE), and PATCHES
is handed to APP-BOOT:BOOT as overlay patches.  Together they are the
composition seam a co-resident host uses to add a plugin or re-enable a row
without forking this profile.

A tree that fails to mount removes the file it was written to before signalling,
so a failed boot leaves no generated file behind."
  (let ((path (write-tree-file config :extra-rows extra-rows)))
    (values (handler-case
                (eikonal.harness.boot.app-boot:boot +bin-name+ path :patches patches)
              (error (condition)
                (ignore-errors (delete-file path))
                (error condition)))
            path)))

(defun dispose-tree (ctx path)
  "Dispose CTX, remove the tree file PATH, and answer T.

Disposal is idempotent and a failure in either step cannot strand the other, so a
teardown that is called twice, or on a half-built deployment, still answers T."
  (when ctx
    (handler-case (cordis:fiber-dispose (cordis:context-fiber ctx))
      (error () nil)))
  (when (and path (uiop:file-exists-p path))
    (ignore-errors (delete-file path)))
  t)
