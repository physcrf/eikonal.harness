;;;; loader.lisp --- mounting a Lisp-data entry tree
;;;;
;;;; A row is an entry option plist the driver writes:
;;;; `(:id ... :name ... :config ... :inject ...)`:
;;;
;;;;   (:id "timer" :name :timer-service :config (:tick 100) :inject (:clock))
;;;;   (:id "planning" :group t :config ((:id "plan-mode" ...) ...))
;;;;
;;;; A row names one of three things:
;;;
;;;;   * a hosted service rule (DEFINE-HOSTED-SERVICE), which constructs the
;;;;     native service from the row's config and the surrounding host;
;;;;   * `native-context-plugin', the service-bundle row: each `:services' item
;;;;     is a service instance, a constructor function called with the host and
;;;;     the row's `:config', or a hosted-rule keyword; `:provide' maps the keys
;;;;     onto the surrounding realm and defaults to each service's own name;
;;;;   * a group (`:group t'), whose `:config' is a list of child rows and whose
;;;;     child scope is an isolation realm.
;;;
;;;; Rows mount in a fixpoint, not in file order: a row whose `:inject' names are
;;;; not yet available waits while its siblings mount, and is retried until
;;;; nothing more can run.  A row may omit `:inject' and let its services' own
;;;; dependency metadata order it: a service whose dependency is not mounted yet
;;;; makes the row pending, and the loader retries the row after the dependency
;;;; appears.  What is left is reported by DIAGNOSTICS as pending (with the
;;;; missing names) or failed (with the condition).
;;;
;;;; A patch layer is applied before any row is built; see APPLY-ENTRY-PATCHES.

(in-package #:eikonal.harness.native.host)

;;; ---------------------------------------------------------------------------
;;; The hosted-service rule table
;;; ---------------------------------------------------------------------------

(defgeneric instantiate-hosted-service (name host config)
  (:documentation
   "Construct the native service(s) NAME denotes against HOST from CONFIG.

NAME is the row's `:name' normalized to a keyword; CONFIG is the row's own
configuration plist.  An implementation is stated once, next to the composition
that mounts it, because the host cannot know how a service wants its
dependencies wired:

    (define-hosted-service timer-service (host config)
      :context host)

Answers one service instance or a list of them.")
  (:method ((name t) host config)
    (declare (ignore host config))
    (error 'service-entry-error :name name)))

(defun %service-rule-key (class)
  "The keyword a DEFINE-HOSTED-SERVICE rule for CLASS registers."
  (intern (symbol-name class) :keyword))

(defmacro define-hosted-service (class (host config) &body initargs)
  "State how CLASS is constructed against HOST from a row's CONFIG.

The rule is written with the class symbol because MAKE-INSTANCE needs it; the row
names the class by its keyword, because a configuration file has no package of
its own.

    (define-hosted-service timer-service (host config)
      :context host
      :configuration config)"
  (unless (symbolp class)
    (error "DEFINE-HOSTED-SERVICE: CLASS must be a symbol; got ~s" class))
  (unless (and (listp (list host config))
               (= 2 (length (list host config)))
               (every #'symbolp (list host config)))
    (error "DEFINE-HOSTED-SERVICE ~s: expected (HOST CONFIG); got ~s"
           class (list host config)))
  (unless (evenp (length initargs))
    (error "DEFINE-HOSTED-SERVICE ~s: initargs must be keyword/value pairs; got ~s"
           class initargs))
  (loop for (key value) on initargs by #'cddr
        unless (keywordp key)
          do (error "DEFINE-HOSTED-SERVICE ~s: initarg name must be a keyword; got ~s"
                    class key))
  `(defmethod instantiate-hosted-service ((name (eql ,(%service-rule-key class)))
                                          ,host ,config)
     (declare (ignore name) (ignorable ,host ,config))
     (make-instance ',class ,@initargs)))

(defun host-service (host name &key (errorp nil))
  "The service NAME as HOST sees it, or NIL when nothing provides it.

The constructor of a hosted service uses this for a dependency argument; an
optional member reads NIL, and a caller that requires the name passes
`:ERRORP T' to receive UNKNOWN-SERVICE instead.  The lookup walks the host's
parent chain, so a service mounted in a group reaches the realm above it."
  (context-service host name :errorp errorp))

;;; ---------------------------------------------------------------------------
;;; Tree and entry records
;;; ---------------------------------------------------------------------------

(defstruct (host-tree (:constructor %make-host-tree) (:conc-name tree-))
  "One mounted entry tree."
  (host nil :read-only t)
  (rows '())
  (patches '())
  (entries '())
  (roots '())
  (ids (make-hash-table :test 'equal) :read-only t))

(defstruct (host-entry (:constructor %make-host-entry) (:conc-name entry-))
  "One row of a mounted entry tree."
  (id nil)
  (name nil)
  (options '())
  (parent nil)
  (group-p nil)
  (enabled-p t)
  (tree nil)
  (scope nil)
  (fiber nil)
  (services '())
  (service nil)
  (children '())
  (inject '())
  (injections '())
  (missing '())
  (error nil)
  (phase nil)
  (state :pending)
  (provide-spec :default)
  (bundle-p nil))

(defun injected (name &key (errorp t))
  "The value NAME had in the loader entry currently being constructed.

This is the loader's own injection channel: by the time a hosted rule runs, the
entry's `:inject' names have been resolved and stored, so a rule may take
`:tools (injected :tools)' rather than repeating the lookup.  It is only valid
inside a hosted rule; outside one it signals."
  (let ((cell (and *current-entry*
                   (assoc name (entry-injections *current-entry*) :test #'equal))))
    (cond
      (cell (cdr cell))
      (errorp (error 'unknown-service :name name))
      (t nil))))

(defun %row-p (row)
  (and (consp row) (keywordp (car row))))

(defun %keyword-name (name)
  "NAME as the keyword a hosted-service rule is registered under."
  (cond
    ((keywordp name) name)
    ((stringp name) (intern (string-upcase name) :keyword))
    ((symbolp name) (intern (symbol-name name) :keyword))
    (t (error 'service-entry-error :name name))))

(defun %bundle-name-p (name)
  (or (and (stringp name) (string-equal name "native-context-plugin"))
      (eq name :native-context-plugin)))

(defun %row-disabled-p (row)
  "Whether ROW is switched off.

`:DISABLED' counts when the key is declared, even with a NIL value, because a
written configuration uses the bare key to mean true; a NIL value is still a
deliberate statement."
  (let ((tail (member :disabled row)))
    (and tail (not (null (getf row :disabled))))))

(defun %option-present-p (options key)
  (loop for tail on options by #'cddr
        thereis (eq (car tail) key)))

(defun %fresh-id (tree)
  (loop for counter from (1+ (hash-table-count (tree-ids tree)))
        for id = (format nil "entry-~d" counter)
        unless (gethash id (tree-ids tree))
          return id))

(defun %build-entries (tree parent rows)
  "Build and register the entry records for ROWS under PARENT."
  (let ((entries '()))
    (dolist (row rows)
      (unless (%row-p row)
        (error 'host-error
               :message (format nil "loader entry is not a plist: ~s" row)))
      (let* ((id (or (getf row :id) (%fresh-id tree)))
             (name (getf row :name))
             (bundle (%bundle-name-p name))
             (group (not (null (getf row :group))))
             (entry (%make-host-entry
                     :id id
                     :name name
                     :options row
                     :parent parent
                     :group-p group
                     :enabled-p (not (%row-disabled-p row))
                     :tree tree
                     :bundle-p bundle
                     :inject (%inject-names (getf row :inject))
                     :provide-spec
                     (cond
                       (bundle
                        (let ((config (getf row :config)))
                          (if (and (listp config)
                                   (%option-present-p config :provide))
                              (getf config :provide)
                              :default)))
                       ((%option-present-p row :provide)
                        (getf row :provide))
                       (t :default)))))
        (when (gethash id (tree-ids tree))
          (error 'host-error
                 :message (format nil "duplicate loader entry id ~s" id)))
        (setf (gethash id (tree-ids tree)) entry)
        (push entry (tree-entries tree))
        (push entry entries)
        (when group
          (let ((config (getf row :config)))
            (unless (listp config)
              (error 'host-error
                     :message (format nil "group entry ~s has no row list" id)))
            (setf (entry-children entry)
                  (%build-entries tree entry config))))))
    (nreverse entries)))

;;; ---------------------------------------------------------------------------
;;; Patch layers
;;; ---------------------------------------------------------------------------

(defun %patch-warn (warn control &rest arguments)
  (when warn
    (apply warn control arguments)))

(defun %index-entries (rows table)
  (dolist (row rows)
    (let ((id (getf row :id)))
      (when id
        (setf (gethash id table) row))
      (when (getf row :group)
        (let ((config (getf row :config)))
          (when (listp config)
            (%index-entries config table))))))
  table)

(defun %patch-fields (patch)
  (loop for (key value) on patch by #'cddr
        unless (member key '(:id :name :insert))
          append (list key value)))

(defun %set-field (row key value)
  (if (member key row :test #'equal)
      (setf (getf row key) value)
      (setf (cdr (last row)) (list key value)))
  row)

(defun %insert-patch (data patch table warn)
  (let ((insert (getf patch :insert))
        (id (getf patch :id)))
    (if (null id)
        (setf data (nconc data insert))
        (let ((target (gethash id table)))
          (cond
            ((null target)
             (%patch-warn warn "patch insert: entry ~s not found" id))
            ((not (getf target :group))
             (%patch-warn warn "patch insert: entry ~s is not a group" id))
            (t
             (setf (getf target :config)
                   (nconc (getf target :config) insert))))))
    (%index-entries insert table)
    data))

(defun %override-patch (patch table warn)
  (let ((id (getf patch :id))
        (name (getf patch :name)))
    (when (null id)
      (%patch-warn warn "patch: an id is required for an override")
      (return-from %override-patch nil))
    (let ((target (gethash id table)))
      (cond
        ((null target)
         (%patch-warn warn "patch: entry ~s not found" id))
        ((and name (not (equal name (getf target :name))))
         (%patch-warn warn "patch: name mismatch for ~s (expected ~s, got ~s)"
                      id (getf target :name) (if (stringp name) name (prin1-to-string name))))
        (t
         (loop for (key value) on (%patch-fields patch) by #'cddr
               do (%set-field target key value)))))
    nil))

(defun apply-entry-patches (data patches &optional warn)
  "Return a detached copy of DATA with every applicable PATCH applied.

DATA is a list of entry option plists; a patch either overrides the fields of
the row it names by `:id' (optionally checking `:name'), or inserts rows at the
top level (`:insert' with no `:id') or into a group row named by `:id'.  A patch
that matches nothing is reported through WARN and skipped.  DATA is never
mutated."
  (if (null patches)
      (copy-tree data)
      (let ((result (copy-tree data))
            (table (make-hash-table :test 'equal)))
        (%index-entries result table)
        (dolist (patch patches)
          (if (getf patch :insert)
              (setf result (%insert-patch result patch table warn))
              (%override-patch patch table warn)))
        result)))

;;; ---------------------------------------------------------------------------
;;; Mounting entries
;;; ---------------------------------------------------------------------------

(defun %entry-realm (entry)
  "The context an entry is mounted into: its parent's scope, or the host."
  (let ((parent (entry-parent entry)))
    (if parent
        (entry-scope parent)
        (tree-host (entry-tree entry)))))

(defun %entry-missing-injections (entry)
  "The names of ENTRY's `:INJECT' dependencies that do not resolve yet.

As a side effect, records the resolved names and values on the entry, which is
what INJECTED reads during construction."
  (let ((realm (%entry-realm entry))
        (missing '())
        (resolved '()))
    (dolist (name (entry-inject entry))
      (multiple-value-bind (value present) (%lookup-service realm name)
        (if (and present
                 (or (not (service-p value))
                     (service-active-p value)))
            (push (cons name value) resolved)
            (push name missing))))
    (setf (entry-injections entry) (nreverse resolved))
    (nreverse missing)))

(defun %instantiate-entry-services (entry host config)
  "Construct ENTRY's service instances against HOST from CONFIG.

Signals rather than mounting an entry with no service: a rule that answers NIL
is a composition mistake, and an entry that silently publishes nothing is the
kind of quiet failure the inactive report exists to prevent."
  (let ((*current-entry* entry)
        (services nil))
    (setf services
          (cond
            ((service-p (entry-name entry))
             (list (entry-name entry)))
            ((entry-bundle-p entry)
             (%instantiate-bundle entry host config))
            (t
             (let ((result (instantiate-hosted-service
                            (%keyword-name (entry-name entry)) host config)))
               (if (service-p result) (list result) (copy-list result))))))
    (unless (and services (every #'service-p services))
      (error 'service-entry-error :name (entry-name entry)))
    services))

(defun %instantiate-bundle (entry host config)
  "Construct the `:services' of a `native-context-plugin' row.

An item is one of three things, tried in this order:

  * a service instance, mounted as it is;
  * a constructor function (or the non-keyword symbol naming one), called with
    HOST and the row's `:config' payload.  This is the RH3.1 object-graph form:
    the composition root decides what to build with MAKE-INSTANCE and the loader
    only mounts it, so no keyword rule and no `:provide' indirection is needed.
    A symbol keeps the deployment manifest printable and readable;
  * the keyword of a DEFINE-HOSTED-SERVICE rule, the tree-data form the older
    profiles still use.

The rule for each service receives the bundle's own `:config', the payload a
row has always carried."
  (let ((services (getf config :services))
        (rule-config (getf config :config)))
    (unless (and (typep services 'sequence) (plusp (length services)))
      (error 'host-error
             :message (format nil "entry ~s needs a non-empty :services sequence"
                              (entry-id entry))))
    (flet ((as-service (result)
             (if (service-p result) result (first result))))
      (map 'list (lambda (item)
                   (cond
                     ((service-p item) item)
                     ((functionp item)
                      (as-service (funcall item host rule-config)))
                     ((and (symbolp item) (not (keywordp item)))
                      (as-service (funcall (symbol-function item)
                                           host rule-config)))
                     (t
                      (as-service
                       (instantiate-hosted-service
                        (%keyword-name item) host rule-config)))))
           services))))

(defun %provide-entry-services (entry realm)
  "Register ENTRY's services under the keys its row asks for.

REALM is the context siblings read from.  The disposers are owned by the entry's
own fiber, so disposing the entry withdraws the keys without touching the realm."
  (let ((services (entry-services entry))
        (spec (entry-provide-spec entry))
        (owner (entry-fiber entry))
        (realm realm))
    (when (null services)
      (return-from %provide-entry-services nil))
    (flet ((publish (key service)
             (%provide realm key service :owner owner :frame nil)))
      (cond
        ((eq spec :default)
         (dolist (service services)
           (publish (service-name service) service)))
        ((eq spec :all)
         (dolist (service services)
           (publish (service-name service) service)))
        ((null spec) nil)
        ((or (keywordp spec) (symbolp spec) (stringp spec))
         (publish spec (first services)))
        ((listp spec)
         (dolist (item spec)
           (if (consp item)
               (let* ((native (car item))
                      (key (cdr item))
                      (service (or (find native services
                                         :key #'service-name :test #'equal)
                                   (context-service realm native :errorp nil))))
                 (unless service
                   (error 'unknown-service :name native))
                 (publish key service))
               (let ((service (or (find item services
                                        :key #'service-name :test #'equal)
                                  (and (= 1 (length services))
                                       (first services)))))
                 (unless service
                   (error 'unknown-service :name item))
                 (publish item service)))))
        (t
         (error 'host-error
                :message (format nil "entry ~s has an invalid :provide spec ~s"
                                 (entry-id entry) spec)))))
    nil))

(defun %disable-entry (entry)
  "Mark ENTRY and everything below it :DISABLED."
  (setf (entry-state entry) :disabled)
  (dolist (child (entry-children entry))
    (%disable-entry child))
  nil)

(defun %mount-service-entry (entry)
  "Construct, mount, and publish the services of ENTRY.

Answers :ACTIVE, :PENDING (a dependency is not available yet; the loader may
retry), :FAILED, or :SKIPPED.

A failure other than a missing dependency signals ENTRY-MOUNT-FAILED — carrying
the typed SERVICE-ACTIVATION-FAILED value — while RETRY-SERVICE, SKIP-SERVICE, and
ABORT-START are available from the same dynamic extent.  Without a handler the
signal returns and the entry is recorded :FAILED: that is this boundary's
documented isolation, because one broken subsystem must not stop its siblings from
mounting.  A handler may instead retry this entry (the failed scope has been
disposed, so the retry starts clean), disable it, or abort the whole mount by
re-signalling the failure."
  (let ((realm (%entry-realm entry))
        (config (getf (entry-options entry) :config))
        (failure nil))
    (labels ((attempt ()
               (let ((scope (context-extend realm :name (entry-id entry) :share t)))
                 (setf (entry-scope entry) scope
                       (entry-fiber entry) (context-fiber scope)
                       (fiber-state (context-fiber scope)) :loading)
                 (handler-case
                     (let ((services (%instantiate-entry-services entry scope config)))
                       (setf (entry-services entry) services
                             (entry-service entry) (first services))
                       (context-mount-services scope services)
                       (%provide-entry-services entry realm)
                       (setf (fiber-state (context-fiber scope)) :active
                             (entry-state entry) :active
                             (entry-missing entry) '())
                       :active)
                   (missing-dependency (condition)
                     ;; A dependency that has not mounted yet is a scheduling
                     ;; state, not a failure: the fixpoint retries the entry.
                     (cleanup-ignoring-errors (dispose-context scope))
                     (setf (entry-state entry) :pending
                           (entry-error entry) nil
                           (entry-missing entry)
                           (list (missing-dependency-dependency condition)))
                     :pending)
                   (error (condition)
                     ;; Withdraw everything the failed attempt registered,
                     ;; including the services' own provisions and listeners.
                     (cleanup-ignoring-errors (dispose-context scope))
                     ;; MOUNT-SERVICES already reports an activation failure as
                     ;; SERVICE-ACTIVATION-FAILED; re-wrapping it would put two
                     ;; identical frames on one cause chain, so a typed cause is
                     ;; re-homed rather than wrapped again.
                     (setf failure
                           (if (typep condition 'service-activation-failed)
                               condition
                               (make-condition 'service-activation-failed
                                               :service (entry-name entry)
                                               :cause condition)))
                     ;; A handler may transfer control here; with none the
                     ;; signal returns and the isolation fallback below runs.
                     (signal 'entry-mount-failed
                             :name (entry-name entry)
                             :failure failure)
                     (setf (entry-state entry) :failed
                           (entry-error entry) failure
                           (entry-missing entry) '())
                     :failed)))))
      (restart-case (attempt)
        (retry-service ()
          :report "Retry mounting this loader entry."
          (setf (entry-scope entry) nil
                (entry-fiber entry) nil)
          (attempt))
        (skip-service ()
          :report "Leave this entry disabled and continue mounting its siblings."
          (%disable-entry entry)
          :skipped)
        (abort-start ()
          :report "Abort the mount, re-signalling this entry's activation failure."
          (error failure))))))

(defun %mount-group-entry (entry)
  "Create the isolation realm ENTRY's children mount into."
  (let ((realm (%entry-realm entry)))
    (handler-case
        (let ((scope (context-extend realm :name (entry-id entry) :share nil)))
          (setf (entry-scope entry) scope
                (entry-fiber entry) (context-fiber scope)
                (entry-state entry) :active)
          t)
      (error (condition)
        (setf (entry-state entry) :failed
              (entry-error entry) condition)
        nil))))

(defun %fail-entry (entry condition phase)
  "Mark ENTRY and everything below it :FAILED for CONDITION."
  (setf (entry-state entry) :failed
        (entry-error entry) condition
        (entry-phase entry) phase)
  (dolist (child (entry-children entry))
    (%fail-entry child condition phase))
  nil)

(defun %mount-entries (tree)
  "Mount TREE's entries in dependency order by repeated passes."
  (let ((queue (copy-list (tree-roots tree))))
    (loop
      (let ((next '())
            (progress nil))
        (dolist (entry queue)
          (when (eq (entry-state entry) :pending)
            (cond
              ((not (entry-enabled-p entry))
               (%disable-entry entry)
               (setf progress t))
              (t
               (let ((missing (%entry-missing-injections entry)))
                 (cond
                   (missing
                    (setf (entry-missing entry) missing)
                    (setf next (nconc next (list entry))))
                   ((entry-group-p entry)
                    (if (%mount-group-entry entry)
                        (progn
                          (setf progress t)
                          (dolist (child (entry-children entry))
                            (setf next (nconc next (list child)))))
                        ;; The group's realm could not be created, so its rows
                        ;; can never be mounted; report them with the same cause.
                        (progn
                          (setf progress t)
                          (dolist (child (entry-children entry))
                            (%fail-entry child (entry-error entry) "group failed")))))
                   (t
                    (case (%mount-service-entry entry)
                      (:active (setf progress t))
                      (:pending
                       (setf next (nconc next (list entry))))
                      (otherwise (setf progress t))))))))))
        (setf queue next)
        (unless progress
          (return)))))
  ;; Entries whose parent never activated are pending with no dependency of
  ;; their own to name; say why instead of leaving the reason empty.
  (dolist (entry (tree-entries tree))
    (when (and (eq (entry-state entry) :pending)
               (null (entry-missing entry))
               (entry-parent entry)
               (not (eq (entry-state (entry-parent entry)) :active)))
      (setf (entry-phase entry) "parent group is not active")))
  tree)

(defmethod print-object ((tree host-tree) stream)
  "Print TREE without walking its cyclic entry graph."
  (print-unreadable-object (tree stream :type t :identity t)
    (format stream "~d entr~:@p under ~a"
            (length (tree-entries tree))
            (let ((host (tree-host tree)))
              (if (host-context-p host) (context-name host) host)))))

(defmethod print-object ((entry host-entry) stream)
  "Print ENTRY by its row identity, never by its tree."
  (print-unreadable-object (entry stream :type t :identity t)
    (format stream "~a ~a ~a"
            (entry-id entry)
            (if (stringp (entry-name entry))
                (entry-name entry)
                (prin1-to-string (entry-name entry)))
            (entry-state entry))))

(defun mount-tree (host rows &key patches)
  "Mount ROWS, a Lisp-data entry tree, into HOST.

Answers the HOST-TREE.  Every entry is instantiated, mounted in dependency
order, and published under the keys its row states; inactive entries are left on
the tree for INACTIVE-ENTRIES to explain."
  (unless (host-context-p host)
    (error 'host-error
           :message (format nil "~s is not a host context" host)))
  (let* ((data (apply-entry-patches rows patches))
         (tree (%make-host-tree :host host :rows rows :patches patches)))
    (setf (tree-roots tree) (%build-entries tree nil data))
    (setf (context-tree host) tree)
    (%mount-entries tree)
    tree))

(defun mount-host (&key rows patches (name "host") log-sink
                     (log-threshold +log-debug+))
  "Create a host, mount ROWS into it, and answer the host.

A convenience for tests and for a launcher that owns one tree; a caller that
needs the tree object calls MAKE-HOST-CONTEXT and MOUNT-TREE directly."
  (let ((host (make-host-context :name name
                                 :log-sink log-sink
                                 :log-threshold log-threshold)))
    (mount-tree host rows :patches patches)
    host))

(defun dispose-tree (tree)
  "Dispose the host a tree was mounted into."
  (dispose-context (tree-host tree))
  tree)
