;;;; deployment.lisp --- the driver's configuration and the tree's lifetime
;;;;
;;;; A driver owns a deployment.  RESOLVE-CONFIG is the one place this port turns
;;;; start options and the environment into the values the rows need, so a caller
;;;; that starts the driver and a test that mounts the tree cannot disagree about
;;;; them; BOOT-TREE mounts the file TREE.LISP builds into a native host and
;;;; DISPOSE-TREE tears both down.
;;;;
;;;; Divergences: docs/PORT-DIFF.md §2 boot.standard-driver (why, not how).

(in-package #:eikonal.harness.boot.standard-driver)

(alexandria:define-constant +bin-name+ "eikonal.harness.boot.standard-driver"
  :test #'equalp
  :documentation "The diagnostic prefix every boot failure from this driver carries.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +permission-modes+ '(("read-only" . :read-only)
    ("workspace-write" . :workspace-write)
    ("danger-full-access" . :danger-full-access))
  :test #'equalp
  :documentation "The three permission modes, as `DSH_PERMISSION_MODE' spells them.

The keyword is what the sandbox policy and the approval row take, so an
unrecognized value is refused where it is read rather than at the row that
validates it.")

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

(defun %absolute-root-list-p (value)
  "Whether VALUE is a list or vector of non-empty absolute path strings."
  (and (or (listp value) (vectorp value))
       (every (lambda (root)
                (and (stringp root)
                     (plusp (length root))
                     (char= #\/ (char root 0))))
              value)))

(deftype absolute-root-list ()
  '(satisfies %absolute-root-list-p))

(deftype permission-mode ()
  '(member :read-only :workspace-write :danger-full-access))

(defconfig driver-config
  ((workspace :type non-empty-string :default ""
              :documentation "The workspace root the deployment resolves against.")
   (home :type non-empty-string :default ""
         :documentation "The `$DSH_HOME' the deployment resolves against.")
   (permission-mode :type permission-mode :default :workspace-write
                    :documentation "The deployment's permission mode.")
   (provider :type non-empty-string :default "deepseek-official"
             :documentation "The model provider route.")
   (model :type non-empty-string :default "deepseek-flash"
          :documentation "The model route's model id.")
   (api-key-env :type non-empty-string :default "DEEPSEEK_API_KEY"
                :documentation "The credential reference the provider resolves.")
   (base-url :type optional-string :default nil
             :documentation "An explicit endpoint, or NIL for the provider default.")
   (persona-prefix :type optional-string :default nil
                   :documentation "The persona prefix, or NIL for the driver default.")
   (extra-roots :type absolute-root-list :default nil
                :documentation "Extra absolute roots the sandbox policy permits.")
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

(defun driver-config-from-plist (plist)
  "Read the wire PLIST into a validated DRIVER-CONFIG.

Declared fields form the typed view; every other key is kept in the instance's
COMPOSITION slot so composition metadata travels with the public object without
becoming a view field."
  (multiple-value-bind (declared composition)
      (%split-config-plist plist driver-config-schema)
    (make-driver-config (append declared (list :composition composition)))))

(defun ensure-driver-config (config)
  "CONFIG as a DRIVER-CONFIG, reading a wire plist when one is handed in."
  (if (typep config 'driver-config) config (driver-config-from-plist config)))

(defmethod config-option ((config driver-config) key)
  "Read KEY from CONFIG's validated fields or its composition plist."
  (case key
    (:workspace (driver-config-workspace config))
    (:home (driver-config-home config))
    (:permission-mode (driver-config-permission-mode config))
    (:provider (driver-config-provider config))
    (:model (driver-config-model config))
    (:api-key-env (driver-config-api-key-env config))
    (:base-url (driver-config-base-url config))
    (:persona-prefix (driver-config-persona-prefix config))
    (:extra-roots (driver-config-extra-roots config))
    (otherwise (getf (driver-config-composition config) key))))

(defmethod print-object ((config driver-config) stream)
  "Print CONFIG as its resolved fields and composition plist."
  (print-unreadable-object (config stream :type t)
    (format stream "~s"
            (list :workspace (driver-config-workspace config)
                  :home (driver-config-home config)
                  :permission-mode (driver-config-permission-mode config)
                  :provider (driver-config-provider config)
                  :model (driver-config-model config)
                  :api-key-env (driver-config-api-key-env config)
                  :base-url (driver-config-base-url config)
                  :persona-prefix (driver-config-persona-prefix config)
                  :extra-roots (driver-config-extra-roots config)
                  :composition (driver-config-composition config)))))

(defun %cwd-string ()
  "The working directory as a string without a trailing separator."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1) (string-right-trim "/" name) name)))

(defun %permission-mode (options)
  "The permission mode OPTIONS or the environment selects.

An explicit `:PERMISSION-MODE' wins; otherwise `DSH_PERMISSION_MODE' is read, and
an unset or blank variable takes upstream's `workspace-write' default."
  (let* ((stated (getf options :permission-mode))
         (from-env (uiop:getenv "DSH_PERMISSION_MODE"))
         (name (cond ((null stated) (if (or (null from-env) (string= "" from-env))
                                        "workspace-write"
                                        from-env))
                     ((stringp stated) stated)
                     (t (return-from %permission-mode stated)))))
    (or (cdr (assoc name +permission-modes+ :test #'string=))
        (error "standard-driver: permission mode ~s is not one of ~{~a~^, ~}"
               name (mapcar #'car +permission-modes+)))))

(defun %log-options (config)
  "Validate and answer the host logger options CONFIG's composition states.

`:LOG-SINK` is a function designator or NIL, `:LOG-THRESHOLD` is one of the
host logger levels or NIL, and `:LOG-BUFFER-SIZE` is a positive integer or
NIL.  Reading the keys through CONFIG-OPTION keeps them as composition
options; the returned list is what BOOT-TREE hands to MAKE-HOST-CONTEXT."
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
  "Validate and answer the metrics sink CONFIG's composition states.

`:METRICS-SINK` is a function designator or NIL.  Reading it through CONFIG-OPTION
keeps it a composition option; BOOT-TREE passes the answer to
ATTACH-SESSION-METRICS."
  (let ((sink (config-option config :metrics-sink)))
    (when (and sink
               (not (or (functionp sink)
                        (and (symbolp sink)
                             (fboundp sink)
                             (null (macro-function sink))))))
      (error 'config-type-error :field :metrics-sink :value sink
               :expected "a function designator or NIL"))
    sink))

(defun resolve-config (&optional options)
  "The resolved driver configuration for OPTIONS, as a DRIVER-CONFIG object.

The workspace defaults to the working directory, the home to `$DSH_HOME' (then
`~/.dsh'), the permission mode to `DSH_PERMISSION_MODE' (then `workspace-write'),
and the model route to this port's llm-deepseek defaults.  A `:CONFIG-OVERRIDES'
plist, when stated, replaces members of the result in place; `:PERSONA-PREFIX'
there replaces the standard preset's persona text.  Declared fields are
validated by DEFCONFIG; undeclared options travel in the instance's COMPOSITION
slot and are read with CONFIG-OPTION."
  (let* ((config (list :workspace (or (getf options :workspace) (%cwd-string))
                       :home (or (getf options :home) (resolve-dsh-home))
                       :permission-mode (%permission-mode options)
                       :extra-roots (getf options :extra-roots)
                       :provider (or (getf options :provider) "deepseek-official")
                       :model (or (getf options :model) "deepseek-flash")
                       :api-key-env (or (getf options :api-key-env) "DEEPSEEK_API_KEY")
                       :base-url (or (getf options :base-url)
                                     (let ((value (uiop:getenv "DEEPSEEK_BASE_URL")))
                                       (and value (plusp (length value)) value))))))
    (let ((overrides (getf options :config-overrides)))
      (loop for (key value) on overrides by #'cddr
            do (setf (getf config key) value)))
    ;; The DEFCONFIG-generated view validates the declared fields; undeclared
    ;; composition options stay in the instance's COMPOSITION slot.
    (let ((resolved (ensure-driver-config config)))
      (%log-options resolved)
      (%metrics-sink resolved)
      resolved)))

;;; ---------------------------------------------------------------------------
;;; Booting and disposing the tree
;;; ---------------------------------------------------------------------------

(defun tree-rows (config)
  "The whole standard tree for CONFIG: the host face, then the preset row.

The preset row follows the host face because its rows inject the registries and
the tool runtime the host mounts.  It owns the agent face as its child plugins, so
the face is mounted in the preset's scope rather than at the root; the main Agent
joins that scope through `agent-loop-create :setup' (see log §7.307)."
  (append (host-rows config) (preset-rows config)))

(defun tree-row-count (config)
  "How many entries TREE-ROWS declares for CONFIG, group children included.

A group is an entry in the loader's tree as well as its children, so the count is
the whole declaration; MAIN reports it, and the suite pins the loader's created
set to it."
  (length (flatten-rows (tree-rows config))))

(defun write-tree-file (config &key extra-rows)
  "Write TREE-ROWS for CONFIG to a fresh file and answer its namestring.

EXTRA-ROWS is appended after the profile's own rows; see the minimal profile's
WRITE-TREE-FILE for why this is the composition seam rather than editing the
profile.

The file is written with `*print-readably*' bound, so a workspace path holding
reader syntax round-trips, and it is read back by READ-TREE-FILE with
`*read-eval*' off."
  (let ((path (merge-pathnames
               (format nil "dsh-standard-driver-~a.lisp"
                       (eikonal.harness.util.crypto:random-uuid))
               (uiop:temporary-directory))))
    (with-open-file (out path :direction :output
                              :if-exists :supersede
                              :if-does-not-exist :create
                              :external-format :utf-8)
      (let ((*print-readably* t))
        (prin1 (append (tree-rows config) (copy-list extra-rows)) out)
        (terpri out)))
    (namestring path)))

(defun read-tree-file (path)
  "Read PATH, the row list WRITE-TREE-FILE wrote, as configuration data.

The file is read, never loaded: `*read-eval*' is off and the reading package is
this module's, so a symbol the writer printed with a package prefix is the same
symbol here.  A file holding more than one form is refused rather than truncated."
  (with-open-file (in path :direction :input :external-format :utf-8)
    (let ((*read-eval* nil)
          (*package* (find-package '#:eikonal.harness.boot.standard-driver)))
      (let ((form (read in nil :eof)))
        (when (eq form :eof)
          (error "standard tree file ~a holds no rows" path))
        (unless (eq (read in nil :eof) :eof)
          (error "standard tree file ~a holds more than one form" path))
        form))))

(defun preset-mount-trees (host)
  "The native host trees of the presets HOST currently holds a live revision for.

The `preset-standard' row registers the agent face with the agent-preset
registry, which mounts that face as its own native host tree under a scope of the
preset row.  The root tree does not contain those entries, so the audit walks
both; a broken definition has no revision and therefore no tree."
  (let ((presets (eikonal.harness.native.host:context-get
                  host
                  eikonal.harness.native.agent-preset-registry:+agent-presets-service-name+
                  :strict nil)))
    (when presets
      (loop for definition in
              (eikonal.harness.native.agent-preset-registry:agent-preset-definition-list
               presets)
            for generation =
              (eikonal.harness.native.agent-preset-registry:agent-preset-definition-generation
               definition)
            for mount = (and generation
                             (eikonal.harness.native.agent-preset-registry:generation-mount
                              generation))
            for tree = (and mount
                            (eikonal.harness.native.agent-preset-registry:preset-mount-tree
                             mount))
            when (and tree (eikonal.harness.native.host:host-tree-p tree))
              collect tree))))

(defun boot-tree (config &key extra-rows patches)
  "Mount the standard tree for CONFIG and answer (VALUES HOST NIL).

EXTRA-ROWS is appended to the profile's rows, PATCHES is handed to MOUNT-TREE as
overlay patches.  A co-resident host adds a plugin that way instead of editing
TREE-ROWS; the profile stays the default composition.

RH3.1: the root mounts the in-memory row list directly.  The old path wrote
TREE-ROWS to a temporary Lisp file and read it back first; that round trip
existed only to hand the data through a file, so there is no generated tree file
any more and the second value is NIL.  WRITE-TREE-FILE and READ-TREE-FILE remain
for callers that want the deployment manifest on disk (diff, preset swap,
debugging).

The tree is mounted into a fresh EIKONAL.HARNESS.NATIVE.HOST context, and the
same startup audit an application boot uses runs against it with the required
ids.  The preset's own host tree is audited too, because the agent face mounts
there rather than in the root tree.

A tree that fails to mount disposes the partial host before signalling, so a
failed boot leaves no half-started host behind."
  (let* ((rows (append (tree-rows config) (copy-list extra-rows)))
         (log-options (%log-options config))
         (metrics-sink (%metrics-sink config))
         (host nil))
    (handler-case
        (progn
          (setf host (eikonal.harness.native.host:make-host-context
                      :name +bin-name+
                      :log-sink (getf log-options :log-sink)
                      :log-threshold (or (getf log-options :log-threshold)
                                         +log-debug+)
                      :log-buffer-size (or (getf log-options :log-buffer-size)
                                           1000)))
          (when metrics-sink
            (attach-session-metrics host metrics-sink))
          (eikonal.harness.native.host:mount-tree
           host rows :patches patches)
          (eikonal.harness.native.host:audit-startup-entries
           host +bin-name+
           :required eikonal.harness.native.host:+required-startup-entry-ids+)
          (dolist (tree (preset-mount-trees host))
            (eikonal.harness.native.host:audit-startup-entries
             tree +bin-name+
             :required eikonal.harness.native.host:+required-startup-entry-ids+))
          (values host nil))
      (error (condition)
        (when host (handler-case (progn (eikonal.harness.native.host:dispose-context host)) (error (condition) (declare (ignore condition)) nil)))
        (error condition)))))

(defun dispose-tree (ctx path)
  "Dispose CTX, remove the tree file PATH, and answer T.

Disposal is idempotent and a failure in either step cannot strand the other, so a
teardown called twice, or on a half-built deployment, still answers T."
  (when ctx
    (handler-case (eikonal.harness.native.host:dispose-context ctx)
      (error () nil)))
  (when (and path (uiop:file-exists-p path))
    (handler-case (progn (delete-file path)) (error (condition) (declare (ignore condition)) nil)))
  t)

(defun audit-tree (ctx)
  "The entries of CTX and its preset trees that did not activate, each with its outcome.

This is the goal's own criterion made checkable: a standard tree whose audit is
empty mounted every row it declares, the agent face included."
  (let ((failures (eikonal.harness.native.host:inactive-entries ctx)))
    (dolist (tree (preset-mount-trees ctx) (nreverse failures))
      (setf failures
            (nconc (eikonal.harness.native.host:inactive-entries tree)
                   failures)))))
