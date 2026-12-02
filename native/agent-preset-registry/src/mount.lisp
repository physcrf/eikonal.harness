;;;; mount.lisp --- runtime plugin trees shared by Agents selecting one preset
;;;;
;;;; Port of the parts of packages/preset/agent-preset-registry/src/mount.ts this
;;;; port can own today: the row audit that turns a mounted subtree into
;;;; diagnostic lines, and the mount itself — one loader tree over a
;;;; registry-owned scope, whose entries are the preset's declared child plugins.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Profile admission is an injected seam
;;;;     Upstream runs `prepareProfileEntries' itself.  This port takes ADMISSION,
;;;;     a function of the rows answering `(values ROWS BLOCKED)', so the policy
;;;;     (and whatever reads a plugin manifest) belongs to the deploying
;;;;     composition; EIKONAL.HARNESS.BOOT.APP-BOOT's PREPARE-PROFILE-ENTRIES is what it
;;;;     supplies.  A mount without ADMISSION mounts the rows exactly as declared.
;;;;   Leak detection reads the reflected store directly
;;;;     `leakedServices' iterates Cordis's reflected implementation table, which
;;;;     this port exposes as REFLECT-STORE keyed by isolation label.  The
;;;;     original compares `rootIsolate[impl.name] === key'; here the root
;;;;     context's isolate table maps the name to that same label, so the
;;;;     comparison is `(eq (gethash name root-isolate) label)'.
;;;;   One condition detail
;;;;     `mountDetail' renders an Error, its AggregateError members, and its
;;;;     cause.  A Common Lisp condition has no such shape, so the detail is its
;;;;     report; a caller that aggregates failures formats them itself.
;;;;   The mount has a native host path
;;;;     A host scope mounts the rows with EIKONAL.HARNESS.NATIVE.HOST:MOUNT-TREE,
;;;;     and a Cordis scope keeps the compound entry tree.  The standard driver
;;;;     passes a host scope; the registry's own suite still builds Cordis ones.

(in-package #:eikonal.harness.native.agent-preset-registry)

(defclass preset-tree (cordis-loader:entry-tree)
  ()
  (:documentation
   "An in-memory entry tree for one preset's rows.

The upstream `PresetTree' extends `EntryTree' rather than `Loader': a preset is a
subtree of the declaring runtime, not a second runtime, so it owns no `loader'
service and cannot collide with the host tree's.  The port's imports are resolved
against the global plugin table, which is what makes a bare tree sufficient."))

(defmethod cordis-loader:entry-tree-import ((tree preset-tree) name &optional outer-stack)
  "Resolve NAME against the plugin table, as the host loader would.

No `cordis:<builtin>' spelling is supported: a preset names plugins the image
registers, and a builtin belongs to the host that shipped it."
  (declare (ignore tree))
  (multiple-value-bind (plugin matches) (cordis:find-plugin-by-name name)
    (cond
      ((zerop matches)
       (error "no plugin is registered under the name ~s~@[~%~{  ~a~}~]"
              name outer-stack))
      ((> matches 1)
       (error "more than one plugin is registered under the name ~s~@[~%~{  ~a~}~]"
              name outer-stack))
      (t plugin))))

(defmethod cordis-loader:entry-tree-persist ((tree preset-tree))
  "A preset tree is in-memory: its declaration is the registry's definition."
  (declare (ignore tree))
  nil)

(defun mount-detail (condition)
  "The reportable text of a mount failure."
  (if (stringp condition)
      condition
      (format nil "~a" condition)))

;;;; ROW-AUDIT and PRESET-MOUNT are the mount's own value shapes: a defstruct
;;;; accessor is a plain function, so a value crossing a scope boundary stays
;;;; readable through this package's readers.

(defstruct (row-audit (:constructor %make-row-audit (failed pending)))
  "Rows that did not reach a usable state, each rendered as one diagnostic line.

FAILED rows never started or their import or activation rejected; PENDING rows
are waiting for a service the composition does not supply, which a Host provider
still activating completes later."
  (failed '() :read-only t)
  (pending '() :read-only t))

(defun %host-audit-rows (tree)
  "Audit the rows of one mounted native host tree.

The native tree has no import phase: a row that never started is a failed entry
whose ERROR is the construction refusal.  PENDING rows are waiting for services
their `:inject' names, exactly as the native loader reports them."
  (let ((failed '())
        (pending '()))
    (dolist (failure (eikonal.harness.native.host:inactive-entries tree))
      (let* ((entry (eikonal.harness.native.host:inactive-entry-entry failure))
             (outcome (eikonal.harness.native.host:inactive-entry-outcome failure))
             (id (eikonal.harness.native.host:entry-id entry))
             (name (eikonal.harness.native.host:entry-name entry)))
        (case (eikonal.harness.native.host:startup-outcome-kind outcome)
          (:failed
           (push (format nil "~a (~a): ~a" id name
                         (eikonal.harness.native.host:failure-detail outcome))
                 failed))
          (:pending
           (push (format nil "~a (~a): waiting for ~{~a~^, ~}"
                         id name
                         (eikonal.harness.native.host:startup-outcome-missing
                          outcome))
                 pending)))))
    (%make-row-audit (nreverse failed) (nreverse pending))))

(defun audit-rows (tree)
  "Audit the rows of a mounted subtree.

Waits for a Cordis subtree (a no-op in this synchronous port), then reports
import failures, activation failures, and rows waiting for services the
composition does not supply.  A native host subtree has no import phase; its
FAILED and PENDING entries are the two outcomes the host diagnostics record.
Answers a ROW-AUDIT; both lists are empty when every enabled row is usable."
  (if (eikonal.harness.native.host:host-tree-p tree)
      (%host-audit-rows tree)
      (progn
        (cordis-loader:entry-tree-await tree)
        (let ((failed '())
              (pending '()))
          (dolist (entry (cordis-loader:entry-tree-entries tree))
            (let ((options (cordis-loader:entry-options entry)))
              (unless (cordis-loader:entry-disabled-of entry options)
                (let ((id (cordis-loader:entry-id entry))
                      (name (getf options :name))
                      (fiber (cordis-loader:entry-fiber entry)))
                  (cond
                    ((null fiber)
                     (push (format nil "~a (~a): never started" id name) failed))
                    ((cordis:fiber-error fiber)
                     (push (format nil "~a (~a): ~a" id name
                                   (mount-detail (cordis:fiber-error fiber)))
                           failed))
                    (t
                     (let ((missing
                             (let ((missing '()))
                               (maphash (lambda (service config)
                                          (declare (ignore config))
                                          (unless (cordis:context-get
                                                   (cordis:fiber-ctx fiber) service)
                                            (push service missing)))
                                        (cordis:fiber-inject fiber))
                               (nreverse missing))))
                       (when missing
                         (push (format nil "~a (~a): waiting for ~{~a~^, ~}"
                                       id name missing)
                               pending)))))))))
          (%make-row-audit (nreverse failed) (nreverse pending))))))

(defstruct (preset-mount (:constructor %make-preset-mount (preset-id tree key)))
  "One live revision shared by Agents and scoped readers.

PRESET-ID is the preset the subtree was composed from, TREE the loader whose
active rows form the standing composition, and KEY the standing scope key agents
are parented to."
  (preset-id nil :read-only t)
  (tree nil :read-only t)
  (key nil :read-only t))

(defun %within-fiber-p (fiber root)
  "Whether FIBER is ROOT itself or is mounted anywhere inside its subtree.

Membership is object identity, the same relation the original states: a uid is a
per-registry counter and collides across roots."
  (loop for current = fiber then (let ((parent (cordis:fiber-parent current)))
                                   (and parent (cordis:context-fiber parent)))
        while current
        do (when (eq current root) (return t))
           ;; A root fiber's parent context is its own, so the walk must stop when
           ;; the parent step does not move; otherwise it never terminates.
           (let ((next (let ((parent (cordis:fiber-parent current)))
                         (and parent (cordis:context-fiber parent)))))
             (when (eq next current) (return nil)))
        finally (return nil)))

(defun leaked-services (ctx mount-fiber &key except)
  "Service names the mounted subtree published into the root realm.

A provider without an `isolate' realm stores its implementation under the root's
label for that name, which is exactly the comparison below; a provider inside an
`isolate' realm stores under a realm-private label and is correctly absent here.
EXCEPT names the mount's own machinery — the loader the mount creates is a real
service in this port, where the original's entry tree is not a service at all, so
it is not a leak of the preset's composition.  Names are answered as lower-case
strings in lexical order."
  (let ((reflect (cordis:context-reflect ctx))
        (root-isolate (cordis:context-isolate-table (cordis:context-root ctx)))
        (leaked '()))
    (maphash
     (lambda (label impl)
       (let ((fiber (cordis:impl-fiber impl))
             (name (cordis:impl-name impl)))
         (when (and fiber
                    name
                    (not (member name except))
                    (%within-fiber-p fiber mount-fiber)
                    (eq (gethash name root-isolate) label))
           (push (string-downcase (symbol-name name)) leaked))))
     (cordis:reflect-store reflect))
    (sort leaked #'string<)))

(defun %admit-preset-rows (plugins admission warn)
  "PLUGINS as a list, with ADMISSION applied and every denial reported through WARN.

Compatibility policy decides admission first: a denied row mounts disabled, which
the audit then reads as intentionally inactive."
  (let ((rows (coerce plugins 'list)))
    (when admission
      (let ((report (lambda (row reason)
                      (when warn
                        (funcall warn (format nil "agent-preset: row ~s denied: ~a"
                                              (getf row :id) reason))))))
        (setf rows (nth-value 0 (funcall admission rows report)))))
    rows))

(defun %mount-preset-host (ctx id plugins admission warn)
  "Mount PLUGINS as a native host tree under CTX and answer the PRESET-MOUNT.

CTX is the scope context CREATE-SCOPE minted; the tree hangs below it, so
disposing the scope disposes every row.  A host group realm is opaque, so the
mount needs no isolate-realm check: provisions stay inside the preset's scope."
  (let* ((rows (%admit-preset-rows plugins admission warn))
         (tree (eikonal.harness.native.host:mount-tree ctx rows)))
    (let ((audit (audit-rows tree)))
      (when (row-audit-failed audit)
        (error (format nil "~{~a~^~%~}" (row-audit-failed audit)))))
    (%make-preset-mount id tree (scope-of ctx))))

(defun %mount-preset-cordis (ctx id plugins admission warn)
  "Mount PLUGINS as a Cordis entry tree under CTX and answer the PRESET-MOUNT.

This is the path a Cordis caller (the registry's own suite, a legacy host) still
takes: CTX is a scope context inheriting the declaring Loader's resolution base.
A bare ENTRY-TREE, not MAKE-LOADER: the upstream PresetTree extends EntryTree
because a preset is a subtree of the declaring runtime, not a second runtime.  A
LOADER would try to provide the `loader' service that the host tree already owns,
and the duplicate registration rejects the mount."
  (let* ((tree (make-instance 'preset-tree :ctx ctx))
         (root (cordis-loader:entry-tree-root tree)))
    (cordis:context-effect
     ctx (lambda () (lambda () (cordis-loader:entry-group-stop root)))
     "agent-preset.tree")
    (cordis-loader:entry-group-update
     root (%admit-preset-rows plugins admission warn))
    (let ((audit (audit-rows tree)))
      (when (row-audit-failed audit)
        (error (format nil "~{~a~^~%~}" (row-audit-failed audit))))
      (let ((leaked (leaked-services ctx (cordis:context-fiber ctx)
                                     :except (list 'loader))))
        (when leaked
          (error "Preset services require isolate realms: ~{~a~^, ~}" leaked))))
    (%make-preset-mount id tree (scope-of ctx))))

(defun mount-preset (ctx id plugins &key (admission nil) (warn nil))
  "Load one preset revision under its registry-owned scope.

CTX is a scope context the declaring registry owns; ID the preset identity;
PLUGINS the declared entry list.  ADMISSION, when given, is a function of the
rows answering `(values ROWS BLOCKED)' — the profile's compatibility policy,
applied before the subtree mounts so a denied row mounts disabled instead of
failing.  WARN hears one message per denied row.

A native host context and a Cordis context take the two paths: the host mounts a
native host tree below the scope, and a Cordis context keeps the entry tree the
legacy composition mounts.  Either way the answer is a PRESET-MOUNT whose tree is
stopped when CTX is disposed, and failed rows reject the mount."
  (unless (scope-of ctx)
    (error "agent-preset: mounting requires a scope"))
  (if (eikonal.harness.native.host:host-context-p ctx)
      (%mount-preset-host ctx id plugins admission warn)
      (%mount-preset-cordis ctx id plugins admission warn)))
