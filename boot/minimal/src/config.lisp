;;;; config.lisp --- the minimal profile's configuration and tree lifetime
;;;;
;;;; RESOLVE-CONFIG is the one place this port turns start options and the
;;;; environment into the values the rows need, so a host that boots the tree
;;;; itself and a test that mounts it cannot disagree about them.  BOOT-TREE
;;;; mounts the file TREE.LISP builds into a native host context and DISPOSE-TREE
;;;; tears both down.
;;;;
;;;; The profile's configuration and tree belong to the profile: a co-resident
;;;; host that drives turns needs them and nothing else.

(in-package #:eikonal.harness.boot.minimal)

(alexandria:define-constant +bin-name+ "eikonal.harness.boot.minimal"
  :test #'equalp
  :documentation "The diagnostic prefix every boot failure from the minimal profile carries.")

;;; ---------------------------------------------------------------------------
;;; The driver configuration
;;; ---------------------------------------------------------------------------

(defun %non-empty-string-p (value)
  "Whether VALUE is a string with at least one character."
  (and (stringp value) (plusp (length value))))

(deftype non-empty-string ()
  '(and string (satisfies %non-empty-string-p)))

(defun %optional-string-p (value)
  "Whether VALUE is a string or states nothing."
  (or (null value) (stringp value)))

(deftype optional-string ()
  '(satisfies %optional-string-p))

(defun %optional-positive-integer-p (value)
  "Whether VALUE is a positive integer or states nothing."
  (or (null value) (and (integerp value) (plusp value))))

(deftype optional-positive-integer ()
  '(satisfies %optional-positive-integer-p))

(defun %optional-protocol-p (value)
  "Whether VALUE is a supported protocol or states nothing."
  (or (null value) (member value '(:messages :chat-completions))))

(deftype optional-protocol ()
  '(satisfies %optional-protocol-p))

(deftype port-number ()
  '(integer 0 65535))

(defconfig minimal-config
  ((workspace :type non-empty-string :default ""
              :documentation "The workspace root the deployment resolves against.")
   (port :type port-number :default 0
         :documentation "The ephemeral port the profile asks for, 0 when unstated.")
   (provider :type non-empty-string :default ""
             :documentation "The model provider route.")
   (model :type non-empty-string :default ""
          :documentation "The model route's model id.")
   (api-key-env :type non-empty-string :default ""
                :documentation "The credential reference the provider resolves.")
   (base-url :type optional-string :default nil
             :documentation "An explicit endpoint, or NIL for the provider default.")
   (system-prompt :type optional-string :default nil
                  :documentation "The deployment persona, or NIL for the profile default.")
   (context-window :type optional-positive-integer :default nil
                   :documentation "The context capacity override.")
   (protocol :type optional-protocol :default nil
             :documentation "The provider protocol, or NIL for the adapter default.")
   (disable-tools :type :boolean :default nil
                  :documentation "Whether the tool rows are omitted for this run.")
   (composition :type :list :default nil :schema :none
                :documentation "Undeclared composition options, as a plist in input order.")))

(defun %split-config-plist (plist schema)
  "Split PLIST into SCHEMA's declared fields and its composition entries.

Answers (VALUES DECLARED COMPOSITION).  DECLARED is a plist of the schema's
fields other than COMPOSITION; COMPOSITION holds every other key, in input
order."
  (let ((declared '())
        (composition '()))
    (loop for (key value) on plist by #'cddr
          for field = (find key (config-schema-fields schema)
                            :key #'config-field-name
                            :test (lambda (left right)
                                    (string-equal (string left) (string right))))
          do (if (and field
                      (not (string-equal (symbol-name (config-field-name field))
                                         "COMPOSITION")))
                 (setf declared (append declared (list key value)))
                 (setf composition (append composition (list key value)))))
    (values declared composition)))

(defun minimal-config-from-plist (plist)
  "Read the wire PLIST into a validated MINIMAL-CONFIG.

Declared fields form the typed view; every other key is kept in the instance's
COMPOSITION slot so composition metadata travels with the public object without
becoming a view field."
  (multiple-value-bind (declared composition)
      (%split-config-plist plist minimal-config-schema)
    (make-minimal-config (append declared (list :composition composition)))))

(defun ensure-minimal-config (config)
  "CONFIG as a MINIMAL-CONFIG, reading a wire plist when one is handed in."
  (if (typep config 'minimal-config) config (minimal-config-from-plist config)))

(defmethod config-option ((config minimal-config) key)
  "Read KEY from CONFIG's validated fields or its composition plist."
  (case key
    (:workspace (minimal-config-workspace config))
    (:port (minimal-config-port config))
    (:provider (minimal-config-provider config))
    (:model (minimal-config-model config))
    (:api-key-env (minimal-config-api-key-env config))
    (:base-url (minimal-config-base-url config))
    (:system-prompt (minimal-config-system-prompt config))
    (:context-window (minimal-config-context-window config))
    (:protocol (minimal-config-protocol config))
    (:disable-tools (minimal-config-disable-tools config))
    (otherwise (getf (minimal-config-composition config) key))))

(defmethod print-object ((config minimal-config) stream)
  "Print CONFIG as its resolved fields and composition plist."
  (print-unreadable-object (config stream :type t)
    (format stream "~s"
            (list :workspace (minimal-config-workspace config)
                  :port (minimal-config-port config)
                  :provider (minimal-config-provider config)
                  :model (minimal-config-model config)
                  :api-key-env (minimal-config-api-key-env config)
                  :base-url (minimal-config-base-url config)
                  :system-prompt (minimal-config-system-prompt config)
                  :context-window (minimal-config-context-window config)
                  :protocol (minimal-config-protocol config)
                  :disable-tools (minimal-config-disable-tools config)
                  :composition (minimal-config-composition config)))))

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

(defun %log-options (config)
  "Validate and answer the host logger options CONFIG's composition states."
  (let ((sink (config-option config :log-sink))
        (threshold (config-option config :log-threshold))
        (buffer-size (config-option config :log-buffer-size)))
    (when (and sink
               (not (or (functionp sink)
                        (and (symbolp sink)
                             (fboundp sink)
                             (null (macro-function sink))))))
      (error 'config-type-error :field :log-sink :value sink
               :expected "a function designator or NIL"))
    (when (and threshold
               (not (member threshold
                            (list +log-error+ +log-info+ +log-warn+ +log-debug+))))
      (error 'config-type-error :field :log-threshold :value threshold
               :expected "one of the host logger levels"))
    (when (and buffer-size
               (not (and (integerp buffer-size) (plusp buffer-size))))
      (error 'config-type-error :field :log-buffer-size :value buffer-size
               :expected "a positive integer or NIL"))
    (list :log-sink sink
          :log-threshold threshold
          :log-buffer-size buffer-size)))

(defun %metrics-sink (config)
  "Validate and answer the metrics sink CONFIG's composition states."
  (let ((sink (config-option config :metrics-sink)))
    (when (and sink
               (not (or (functionp sink)
                        (and (symbolp sink)
                             (fboundp sink)
                             (null (macro-function sink))))))
      (error 'config-type-error :field :metrics-sink :value sink
               :expected "a function designator or NIL"))
    sink))

(defun resolve-config (options)
  "The resolved driver configuration for OPTIONS, as a MINIMAL-CONFIG object.

The workspace defaults to the working directory, the port to 0 (an ephemeral
port), the provider and model to this port's llm-deepseek defaults, the
credential reference to `DEEPSEEK_API_KEY', and the endpoint to whatever
`DEEPSEEK_BASE_URL' states (omitted when it states nothing, so llm-deepseek's own
default applies).  `:CONFIG-OVERRIDES' is merged over all of it, then validated.
An override may also state `:PROTOCOL' (`:messages' or `:chat-completions') and,
to point llm-deepseek at a local endpoint, a `:BASE-URL'.  Declared fields are
validated by DEFCONFIG; undeclared options travel in the instance's COMPOSITION
slot and are read with CONFIG-OPTION."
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
    ;; The DEFCONFIG-generated view validates the declared fields; undeclared
    ;; composition options stay in the instance's COMPOSITION slot.
    (let ((resolved (ensure-minimal-config config)))
      (%log-options resolved)
      (%metrics-sink resolved)
      resolved)))

;;; ---------------------------------------------------------------------------
;;; Booting and disposing the tree
;;; ---------------------------------------------------------------------------

(defun read-tree-file (path)
  "Read PATH, the row list WRITE-TREE-FILE wrote, as configuration data.

The file is read, never loaded: `*read-eval*' is off and the reading package is
this module's, so a symbol the writer printed with a package prefix is the same
symbol here.  A file holding more than one form is refused rather than truncated,
which is the same rule APP-BOOT's reader applies to its layers."
  (with-open-file (in path :direction :input :external-format :utf-8)
    (let ((*read-eval* nil)
          (*package* (find-package '#:eikonal.harness.boot.minimal)))
      (let ((form (read in nil :eof)))
        (when (eq form :eof)
          (error "minimal tree file ~a holds no rows" path))
        (unless (eq (read in nil :eof) :eof)
          (error "minimal tree file ~a holds more than one form" path))
        form))))

(defun boot-tree (config &key extra-rows patches)
  "Mount the minimal tree for CONFIG and answer (VALUES HOST NIL).

EXTRA-ROWS is appended to the profile's rows (see WRITE-TREE-FILE), and PATCHES
is handed to MOUNT-TREE as overlay patches.  Together they are the composition
seam a co-resident host uses to add a plugin or re-enable a row without forking
this profile.

RH3.1: the composition root mounts the in-memory row list straight into
MOUNT-TREE.  The old path wrote TREE-ROWS to a temporary Lisp file and read it
back before mounting; that round trip existed only to hand the data through a
file, so there is no generated tree file any more and the second value is NIL.
WRITE-TREE-FILE and READ-TREE-FILE remain for a caller that wants the deployment
manifest on disk (diff, preset swap, debugging).

The tree is mounted into a fresh EIKONAL.HARNESS.NATIVE.HOST context, and the
same startup audit an application boot uses runs against it with the profile's
required ids.  A tree that fails to mount disposes the partial host before
signalling, so a failed boot leaves no half-started host behind."
  ;; The dev image's `:debug` policy is wired before the first mount so a boot
  ;; failure itself reaches the debugger; a production boot (`DSH_DEBUG` unset)
  ;; installs the same hook but it delegates to the previous one.
  (install-debug-policy)
  (let* ((rows (append (tree-rows config) (copy-list extra-rows)))
         (log-options (%log-options config))
         (metrics-sink (%metrics-sink config))
         (host nil))
    (handler-case
        (progn
          (setf host (make-host-context
                      :name +bin-name+
                      :log-sink (getf log-options :log-sink)
                      :log-threshold (or (getf log-options :log-threshold)
                                         +log-debug+)
                      :log-buffer-size (or (getf log-options :log-buffer-size)
                                           1000)))
          (when metrics-sink
            (attach-session-metrics host metrics-sink))
          (mount-tree host rows :patches patches)
          (audit-startup-entries host +bin-name+
                                 :required +required-startup-entry-ids+)
          (values host nil))
      (error (condition)
        (when host (handler-case (progn (dispose-context host)) (error (condition) (declare (ignore condition)) nil)))
        (error condition)))))

(defun dispose-tree (ctx path)
  "Dispose CTX, remove the tree file PATH, and answer T.

Disposal is idempotent and a failure in either step cannot strand the other, so a
teardown that is called twice, or on a half-built deployment, still answers T."
  (when ctx
    (handler-case (dispose-context ctx)
      (error () nil)))
  (when (and path (uiop:file-exists-p path))
    (handler-case (progn (delete-file path)) (error (condition) (declare (ignore condition)) nil)))
  t)
