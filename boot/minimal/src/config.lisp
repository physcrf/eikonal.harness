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

(alexandria:define-constant +bin-name+ "eikonal.harness.boot.minimal"
  :test #'equalp
  :documentation "The diagnostic prefix every boot failure from the minimal profile carries.")

;;; ---------------------------------------------------------------------------
;;; The driver configuration
;;; ---------------------------------------------------------------------------

(defstruct (minimal-config
             (:constructor make-minimal-config
                 (&key workspace (port 0) provider model api-key-env base-url
                       system-prompt context-window protocol disable-tools)))
  "One resolved minimal-profile configuration, read as an object by its tree."
  (workspace "")
  (port 0)
  (provider "")
  (model "")
  (api-key-env "")
  (base-url nil)
  (system-prompt nil)
  (context-window nil)
  (protocol nil)
  (disable-tools nil))

(defun minimal-config-from-plist (plist)
  "Read the wire PLIST into a MINIMAL-CONFIG."
  (make-minimal-config
   :workspace (getf plist :workspace)
   :port (getf plist :port)
   :provider (getf plist :provider)
   :model (getf plist :model)
   :api-key-env (getf plist :api-key-env)
   :base-url (getf plist :base-url)
   :system-prompt (getf plist :system-prompt)
   :context-window (getf plist :context-window)
   :protocol (getf plist :protocol)
   :disable-tools (getf plist :disable-tools)))

(defun ensure-minimal-config (config)
  "CONFIG as a MINIMAL-CONFIG, reading a wire plist when one is handed in."
  (if (minimal-config-p config) config (minimal-config-from-plist config)))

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
    (let ((view (ensure-minimal-config config)))
      (unless (and (stringp (minimal-config-workspace view))
                   (plusp (length (minimal-config-workspace view))))
        (error 'driver-config-error :name :workspace))
      (unless (and (integerp (minimal-config-port view))
                   (<= 0 (minimal-config-port view) 65535))
        (error 'driver-config-error :name :port))
      (dolist (name '(:provider :model :api-key-env))
        (let ((value (ecase name
                       (:provider (minimal-config-provider view))
                       (:model (minimal-config-model view))
                       (:api-key-env (minimal-config-api-key-env view)))))
          (unless (and (stringp value) (plusp (length value)))
            (error 'driver-config-error :name name))))
      (when (minimal-config-base-url view)
        (unless (stringp (minimal-config-base-url view))
          (error 'driver-config-error :name :base-url)))
      ;; The persona may be absent (the row supplies the original's sentence), but a
      ;; stated one must be text: an empty string is a stated, empty persona.
      (when (minimal-config-system-prompt view)
        (unless (stringp (minimal-config-system-prompt view))
          (error 'driver-config-error :name :system-prompt)))
      (when (minimal-config-context-window view)
        (unless (and (integerp (minimal-config-context-window view))
                     (plusp (minimal-config-context-window view)))
          (error 'driver-config-error :name :context-window)))
      (when (minimal-config-protocol view)
        (unless (member (minimal-config-protocol view) '(:messages :chat-completions))
          (error 'driver-config-error :name :protocol))))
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
