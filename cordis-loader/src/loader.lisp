;;;; loader.lisp --- the loader service
;;;;
;;;; Port of vendor/loader/src/index.ts.  The Loader is an ENTRY-TREE that also
;;;; registers itself as the `loader` service, so entries reach the tree they
;;;; belong to through the context and plugins reach it by name.
;;;;
;;;; Five parts of the original have no counterpart here:
;;;;
;;;;   ModuleLoader (`internal`)
;;;;     Probes Node's own ESM loader to support hot module replacement, and the
;;;;     `import` branch that used it is gone with it.  Plugins are resolved by
;;;;     name against the plugin table; see ENTRY-TREE-IMPORT.
;;;;
;;;;   baseUrl
;;;;     Resolves relative module specifiers, which this port does not have, so
;;;;     the option is accepted and carried but nothing reads it.
;;;;
;;;;   Service.tracker
;;;;     Tags the service object so the framework can trace which context reached
;;;;     it.  Reading a service here already takes the reading context explicitly,
;;;;     so there is nothing to tag.
;;;;
;;;;   `unwrapExports`
;;;;     Normalizes an ESM or CJS module namespace, which this port never
;;;;     produces.  The function stays as the identity so the seam is where the
;;;;     original has it.
;;;;
;;;;   `Config.simplify`
;;;;     The original asks the plugin's own config object to simplify a new config
;;;;     before writing it back, because that object is a Schemastery schema.  A
;;;;     validator here is a plain function with no such method, so the resolved
;;;;     config is stored as it stands, which is the original's own fallback.
;;;;
;;;; The three `internal/config` and `internal/update` listeners and the
;;;; `internal/plugin` observer are registered globally, which is what makes them
;;;; apply to every fiber of every tree this loader owns.

(in-package #:cordis-loader)

;;; ---------------------------------------------------------------------------
;;; The loader service
;;; ---------------------------------------------------------------------------

(defun %default-env-data ()
  "The data a loader exposes when its host supplied none.

The original reads CORDIS_SHARED, a JSON document a parent process leaves for its
children, and falls back to a start time.  This port has no JSON reader, so a set
variable is reported rather than silently dropped."
  (let ((shared (uiop:getenv "CORDIS_SHARED")))
    (when shared
      (error "CORDIS_SHARED is set, and this port has no JSON reader to parse it; ~
              pass the data with the loader's :ENV-DATA initarg instead"))
    (list :start-time (get-universal-time))))

(cordis:defservice loader (entry-tree cordis:service)
    ((builtins :initform (make-hash-table :test 'equal) :accessor loader-builtins)
     (env-data :initarg :env-data :initform (%default-env-data)
               :accessor loader-env-data))
  :documentation
  "The entry tree a context loads its plugins from, registered as `loader`.

A loader is also a SERVICE, which is what gives it a name, its own configuration,
and the availability check its dependents consult; the original provides the loader
by hand with `Service.check` for those same three things.  The service's config is
the loader's own, and its only key is the original's :base-url.

BUILTINS maps a name to a plugin object a host shipped in the image, which a
configuration reaches by writing the name as `cordis:<name>`.  ENV-DATA is what a
host exposes to plugins in place of the original's shared environment.")

(defun loader-p (value)
  "Return T when VALUE is a loader."
  (typep value 'loader))

(defun loader-config (loader)
  "LOADER's own configuration, whose only key is the original's :base-url."
  (cordis:service-config loader))

(defun make-loader (ctx &optional config)
  "Create a loader over CTX with CONFIG as its own configuration.

CTX is the context the loader itself runs in.  The tree it owns is a child of it,
while the service is registered on CTX itself, which is what the original does and
what makes the loader reachable from outside its own tree."
  (make-instance 'loader :ctx ctx :config config))

(defun register-builtin (loader name plugin)
  "Register PLUGIN under NAME as a builtin of LOADER.

NAME is normalized the way a plugin name is, so a configuration may spell it as a
string or a symbol.  Returns PLUGIN."
  (setf (gethash (cordis:hyphenate name) (loader-builtins loader)) plugin))

;;; ---------------------------------------------------------------------------
;;; The observers that keep entries and plugins in step
;;; ---------------------------------------------------------------------------

(defun %fiber-under-entry-p (fiber entry)
  "Return T when FIBER was started from inside ENTRY rather than by it.

The original asks this with `this.parent.fiber?.entry === this.entry`.  An entry's
own root fiber was started from the entry's context, whose fiber belongs to
whatever owns the group; a plugin the entry's plugin body loads has its parent
fiber owned by the entry itself."
  (let* ((parent (cordis:fiber-parent fiber))
         (parent-fiber (and parent (cordis:context-fiber parent))))
    (and parent-fiber (eq (fiber-entry parent-fiber) entry))))

(defun %tree-carrier-p (runtime)
  "Return T when RUNTIME's plugin carries other entries' configurations.

A group plugin and an include are both loaded with the entry list they mount, and
the expressions in those rows belong to the rows' own fibers, so the list is left
literal.  The original brands the two classes with `EntryGroup.key`; a class that
is an ENTRY-CARRIER here says the same thing."
  (let ((callback (and runtime (cordis:plugin-runtime-callback runtime))))
    (and (typep callback 'class)
         (subtypep callback 'entry-carrier))))

(defun %loader-resolve-inject (entry fiber)
  "Add ENTRY's own inject declaration to FIBER's dependencies.

The original calls `Inject.resolve` with the fiber's inject map as the target, so
this merges rather than replaces: the plugin's own declaration was already
resolved when the fiber was created.  The dependency check that follows the
creation event is what picks the added names up."
  (let ((declared (cordis:inject-resolve (getf (entry-options entry) :inject))))
    (maphash (lambda (name config)
               (setf (gethash name (cordis:fiber-inject fiber)) config))
             declared))
  nil)

(defun %loader-observe-config (ctx)
  "Install the `internal/config` hook that interpolates an entry's configuration.

Only a fiber that belongs to an entry is interpolated, and only when it is the
entry's own fiber: a plugin the entry's plugin body loaded was configured by that
body, not by a configuration file.  The inner configuration is resolved first,
which is what the original's `next()` call before interpolating does."
  (cordis:context-on
   ctx 'internal/config
   (lambda (config next)
     ;; the resolved config replaces the incoming one, which is what the
     ;; original's `const config = next()` does
     (declare (ignore config))
     (let* ((config (funcall next))
            (fiber (cordis:updating-fiber))
            (entry (and fiber (fiber-entry fiber))))
       (if (or (null entry)
               (%fiber-under-entry-p fiber entry)
               (%tree-carrier-p (cordis:fiber-runtime fiber)))
           config
           (interpolate (cordis:fiber-ctx fiber) config))))
   :global t))

(defun %loader-observe-update (loader ctx)
  "Install the two `internal/update` hooks.

The first writes a plugin's new configuration back into its entry and persists the
tree, which is what keeps a configuration file in step with a plugin reconfigured
at runtime.  It is registered prepended, so it runs before the built-in listener
that restarts the fiber.  The second only reports the reload."
  (cordis:context-on
   ctx 'internal/update
   (lambda (config no-save next)
     (let* ((fiber (cordis:updating-fiber))
            (entry (and fiber (fiber-entry fiber))))
       (if (or (null entry) no-save (%fiber-under-entry-p fiber entry))
           (funcall next)
           (progn
             (entry-set-option entry :config config)
             (entry-tree-persist (entry-group-tree (entry-parent entry)))
             (funcall next)))))
   :global t :prepend t)
  (cordis:context-on
   ctx 'internal/update
   (lambda (config no-save next)
     (declare (ignore config no-save))
     (let* ((fiber (cordis:updating-fiber))
            (entry (and fiber (fiber-entry fiber))))
       (when (and entry (not (%fiber-under-entry-p fiber entry)))
         (loader-show-log loader entry "reload"))
       (funcall next)))
   :global t))

(defun %loader-observe-plugin (loader fiber)
  "Track FIBER on behalf of the entry that owns it.

The original sets `fiber.entry` here and resolves the entry's own inject
declaration into the fiber.  The same event reports a disposed fiber, which is how
the loader notices a plugin that disposed itself and switches its entry off.  A
fiber without a uid is that disposal half; the cases below are the original's."
  (let ((ctx (entry-tree-ctx loader))
        (entry (fiber-entry fiber)))
    ;; step 1: an entry's own root fiber takes the entry's inject declaration
    (when (and entry (cordis:fiber-uid fiber))
      (%loader-resolve-inject entry fiber))
    ;; case 1: the fiber was just created, so nothing is being disposed
    (when (cordis:fiber-uid fiber)
      (return-from %loader-observe-plugin nil))
    ;; case 2: the fiber does not belong to an entry
    (unless entry
      (return-from %loader-observe-plugin nil))
    ;; case 3: a plugin the entry's plugin body loaded, not the entry's own fiber
    (when (%fiber-under-entry-p fiber entry)
      (return-from %loader-observe-plugin nil))
    ;; case 4: the plugin was deleted, so its fiber went with it rather than
    ;; disposing itself
    (let ((runtime (cordis:fiber-runtime fiber)))
      (unless (and runtime
                   (cordis:registry-has (cordis:context-registry ctx)
                                        (cordis:plugin-runtime-callback runtime)))
        (return-from %loader-observe-plugin nil)))
    ;; case 5: the tree itself is being torn down
    (let ((owner (cordis:context-fiber
                  (entry-tree-ctx (entry-group-tree (entry-parent entry))))))
      (unless (and owner
                   (cordis:fiber-uid owner)
                   (not (eq (cordis:fiber-inertia owner) :unloading)))
        (return-from %loader-observe-plugin nil)))
    (loader-show-log loader entry "unload")
    ;; case 6: what is left is a fiber the loader switched off, such as one the
    ;; inject checker parked or an ancestor group disabled, and the configuration
    ;; file is told so it stays off
    (unless (entry-disabled entry)
      (entry-set-option entry :disabled t)
      (entry-tree-persist (entry-group-tree (entry-parent entry)))))
  nil)

(defmethod initialize-instance :after ((loader loader) &key ctx)
  "Install the hooks that keep entries and plugins in step.

CTX is the context the loader runs in.  The service's own initializer has already
registered the loader there, and ENTRY-TREE's has already created the tree's
context and root group, so both are ready to be read.  The hooks live on CTX rather
than on the tree's context, which is where the original registers them."
  (%loader-observe-config ctx)
  (%loader-observe-update loader ctx)
  (cordis:context-on ctx 'internal/plugin
                     (lambda (fiber) (%loader-observe-plugin loader fiber)))
  ;; The isolate hook reads live entries from the tree it is installed on, which is
  ;; the one this loader owns.
  (loader-isolate ctx loader))

;;; ---------------------------------------------------------------------------
;;; Resolving and persisting
;;; ---------------------------------------------------------------------------

(defun %loader-import-failure (name detail outer-stack)
  "Signal that NAME could not be resolved.

DETAIL says what was wrong with it, and OUTER-STACK is the importing entry's id
chain, which is what the original splices into the stack of the error it composes
around a failed import."
  (error "cannot resolve plugin ~s~@[ (~a)~]~@[~%~{~a~%~}~]"
         name detail outer-stack))

(defmethod entry-tree-import ((tree loader) name &optional outer-stack)
  "Resolve NAME to a plugin object for TREE.

A name written `cordis:<name>` names a builtin the host registered, which is how a
shipped configuration reaches a plugin that does not come from the plugin table.
Every other name is looked up in the plugin table by its hyphenated spelling, which
is this port's stand-in for importing a module.  A name that matches nothing, or
matches more than one registration, is reported with OUTER-STACK attached."
  (let* ((text (cordis:hyphenate name))
         (builtin (and (> (length text) 7)
                       (string-equal (subseq text 0 7) "cordis:")
                       (subseq text 7))))
    (if builtin
        (or (gethash builtin (loader-builtins tree))
            (%loader-import-failure name "no builtin is registered under that name"
                                    outer-stack))
        (multiple-value-bind (plugin matches) (cordis:find-plugin-by-name text)
          (cond ((zerop matches)
                 (%loader-import-failure name "no plugin is registered under that name"
                                         outer-stack))
                ((> matches 1)
                 (%loader-import-failure name "more than one plugin is registered"
                                         outer-stack))
                (t (loader-unwrap-exports tree plugin)))))))

(defun loader-persist (loader)
  "Write LOADER's tree out.

The root loader is in-memory, so this is a no-op, which is what the original's
`write()` does.  A host with a file-backed tree implements ENTRY-TREE-PERSIST for
its own tree class instead."
  (declare (ignore loader))
  nil)

(defmethod entry-tree-persist ((tree loader))
  (loader-persist tree))

;;; ---------------------------------------------------------------------------
;;; The service's own behaviour
;;; ---------------------------------------------------------------------------

(defun loader-check (loader ctx)
  "Return T when LOADER may satisfy a dependent reading from CTX.

A dependent that declares `:await` keeps the loader unavailable while the tree
still has work in flight, which is what parks it until loading settles.  The
intercept config is read from CTX, so it is the dependent's own declaration that
decides, and the notification that wakes such a dependent is sent once the tree
has no tasks left."
  (let ((config (cordis:service-resolve-config loader ctx)))
    (if (and (getf config :await) (entry-tree-tasks loader))
        nil
        t)))

(defmethod cordis:service-available-p ((loader loader) ctx)
  (loader-check loader ctx))

(defun loader-show-log (loader entry type)
  "Report ENTRY's lifecycle TYPE through the root logger.

TYPE is the original's label: apply, reload, or unload.  A group entry reports
nothing, because its rows report for themselves, and neither does a tree that does
not enable logs."
  (let ((tree (entry-group-tree (entry-parent entry))))
    (unless (or (getf (entry-options entry) :group)
                (not (entry-tree-enable-logs tree)))
      (let* ((root (cordis:context-root (entry-tree-ctx loader)))
             (logger (and (cordis:context-logger-service root)
                          (cordis:context-logger root "loader"))))
        (when logger
          (cordis:logger-info logger "%s plugin %C" type
                              (getf (entry-options entry) :name)))))))

(defmethod entry-tree-show-log ((tree loader) entry type)
  (loader-show-log tree entry type))

(defun loader-locate (loader &optional (fiber (cordis:context-fiber (entry-tree-ctx loader))))
  "Return the id of the entry that owns FIBER, or NIL.

The walk follows each fiber's parent fiber, which is the chain a plugin was loaded
through.  FIBER defaults to the loader's own fiber, and a fiber no entry owns, the
root fiber among them, yields NIL."
  (loop
    (let ((entry (fiber-entry fiber)))
      (when entry
        (return (entry-id entry))))
    (let* ((parent (cordis:fiber-parent fiber))
           (next (and parent (cordis:context-fiber parent))))
      (when (eq fiber next)
        (return nil))
      (setf fiber next))))

(defun loader-exit (loader)
  "Ask the host to restart the process on a full reload.

The original leaves this empty and lets a host replace it; this port keeps the hook
for the same reason."
  (declare (ignore loader))
  nil)

(defun loader-unwrap-exports (loader value)
  "Return the plugin object VALUE carries.

The original normalizes an ESM or CJS module namespace here: it prefers a `default`
export and unwraps one marked `__esModule`.  Plugins are resolved by name to
in-image objects here, so there is no namespace object to unwrap and VALUE stands
as it is.  The seam is kept because a host that resolves modules applies it at the
same point, inside ENTRY-TREE-IMPORT."
  (declare (ignore loader))
  value)
