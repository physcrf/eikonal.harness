;;;; deployment.lisp --- the driver's configuration and the tree's lifetime
;;;;
;;;; A driver owns a deployment.  RESOLVE-CONFIG is the one place this port turns
;;;; start options and the environment into the values the rows need, so a caller
;;;; that starts the driver and a test that mounts the tree cannot disagree about
;;;; them; BOOT-TREE mounts the file TREE.LISP builds into a native host and
;;;; DISPOSE-TREE tears both down.
;;;;
;;;; Differently from the original:
;;;;
;;;;   The configuration is one plist, and its defaults are stated here
;;;;     Upstream lets the loader's expression scope read `process.cwd()', the
;;;;     environment, and `dshHomePath()'.  Those reads happen once here, which is
;;;;     what a host states, and the rows carry the resolved strings.
;;;;   The permission mode is a keyword
;;;;     `DSH_PERMISSION_MODE' names one of the three modes as a string; the tree
;;;;     states it as the keyword the sandbox policy and the approval row validate
;;;;     against, so a typo fails at configuration resolution rather than at a row.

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

(defstruct (driver-config
             (:constructor make-driver-config
                 (&key workspace home (permission-mode :workspace-write)
                       provider model api-key-env base-url persona-prefix
                       extra-roots)))
  "One resolved driver configuration, read by the tree as an object.

The plist remains the composition boundary (`RESOLVE-CONFIG' answers it); this
view is what the rows read so a typo in a key fails at the accessor rather than
silently yielding NIL.

EXTRA-ROOTS is an addition to the original: absolute directories the sandbox
policy permits writes under besides the workspace root (see
EIKONAL.HARNESS.SANDBOX.SANDBOX-POLICY).  `eikonal' passes its checkout directory
so a session opened anywhere can still build the editor it is talking to."
  (workspace "")
  (home "")
  (permission-mode :workspace-write)
  (provider "deepseek-official")
  (model "deepseek-flash")
  (api-key-env "DEEPSEEK_API_KEY")
  (base-url nil)
  (persona-prefix nil)
  (extra-roots '()))

(defun driver-config-from-plist (plist)
  "Read the wire PLIST into a DRIVER-CONFIG."
  (make-driver-config
   :workspace (getf plist :workspace)
   :home (getf plist :home)
   :permission-mode (getf plist :permission-mode)
   :provider (getf plist :provider)
   :model (getf plist :model)
   :api-key-env (getf plist :api-key-env)
   :base-url (getf plist :base-url)
   :persona-prefix (getf plist :persona-prefix)
   :extra-roots (getf plist :extra-roots)))

(defun ensure-driver-config (config)
  "CONFIG as a DRIVER-CONFIG, reading a wire plist when one is handed in."
  (if (driver-config-p config) config (driver-config-from-plist config)))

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

(defun resolve-config (&optional options)
  "The resolved driver configuration for the OPTIONS plist.

The workspace defaults to the working directory, the home to `$DSH_HOME' (then
`~/.dsh'), the permission mode to `DSH_PERMISSION_MODE' (then `workspace-write'),
and the model route to this port's llm-deepseek defaults.  A `:CONFIG-OVERRIDES'
plist, when stated, replaces members of the result in place; `:PERSONA-PREFIX'
there replaces the standard preset's persona text."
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
    (let ((view (ensure-driver-config config)))
      (unless (and (stringp (driver-config-workspace view))
                   (plusp (length (driver-config-workspace view))))
        (error "standard-driver: :workspace must be a non-empty string"))
      (unless (and (stringp (driver-config-home view))
                   (plusp (length (driver-config-home view))))
        (error "standard-driver: :home must be a non-empty string"))
      (dolist (key '(:provider :model :api-key-env))
        (let ((value (ecase key
                       (:provider (driver-config-provider view))
                       (:model (driver-config-model view))
                       (:api-key-env (driver-config-api-key-env view)))))
          (unless (and (stringp value) (plusp (length value)))
            (error "standard-driver: ~s must be a non-empty string" key))))
      (when (driver-config-base-url view)
        (unless (stringp (driver-config-base-url view))
          (error "standard-driver: :base-url must be a string when it is stated")))
      (when (driver-config-persona-prefix view)
        (unless (stringp (driver-config-persona-prefix view))
          (error "standard-driver: :persona-prefix must be a string when it is stated")))
      (dolist (root (driver-config-extra-roots view))
        (unless (and (stringp root) (plusp (length root)) (char= #\/ (char root 0)))
          (error "standard-driver: :extra-roots members must be absolute paths; got ~s"
                 root))))
    config))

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
  "Mount the standard tree for CONFIG and answer (VALUES HOST TREE-PATH).

EXTRA-ROWS is appended to the profile's rows, PATCHES is handed to MOUNT-TREE as
overlay patches.  A co-resident host adds a plugin that way instead of editing
TREE-ROWS; the profile stays the default composition.

The tree is mounted into a fresh EIKONAL.HARNESS.NATIVE.HOST context, and the
same startup audit an application boot uses runs against it with the required
ids.  The preset's own host tree is audited too, because the agent face mounts
there rather than in the root tree.

A tree that fails to mount removes the file it was written to and disposes the
partial host before signalling, so a failed boot leaves neither a generated file
nor a half-started host behind."
  (let ((path (write-tree-file config :extra-rows extra-rows))
        (host nil))
    (handler-case
        (progn
          ;; A Cordis reload replaces the plain-function diversions; the generic
          ;; :AROUND methods survive, and this reinstalls the rest.
          (eikonal.harness.native.cordis-bridge:install-cordis-bridge)
          (setf host (eikonal.harness.native.host:make-host-context :name +bin-name+))
          (eikonal.harness.native.host:mount-tree
           host (read-tree-file path) :patches patches)
          (eikonal.harness.native.host:audit-startup-entries
           host +bin-name+
           :required eikonal.harness.native.host:+required-startup-entry-ids+)
          (dolist (tree (preset-mount-trees host))
            (eikonal.harness.native.host:audit-startup-entries
             tree +bin-name+
             :required eikonal.harness.native.host:+required-startup-entry-ids+))
          (values host path))
      (error (condition)
        (when host (ignore-errors (eikonal.harness.native.host:dispose-context host)))
        (ignore-errors (delete-file path))
        (error condition)))))

(defun dispose-tree (ctx path)
  "Dispose CTX, remove the tree file PATH, and answer T.

Disposal is idempotent and a failure in either step cannot strand the other, so a
teardown called twice, or on a half-built deployment, still answers T."
  (when ctx
    (handler-case (eikonal.harness.native.host:dispose-context ctx)
      (error () nil)))
  (when (and path (uiop:file-exists-p path))
    (ignore-errors (delete-file path)))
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
