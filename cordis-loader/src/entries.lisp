;;;; entries.lisp --- loader entries, their groups, and the tree that holds them
;;;;
;;;; Port of vendor/loader/src/config/{entry,group,tree}.ts.  The three are one
;;;; compile unit because they are mutually recursive: an entry belongs to a
;;;; group, a group belongs to a tree, and a tree resolves entries and groups by
;;;; the ids the entries carry.  Splitting them would need forward declarations
;;;; of functions that nothing outside this file calls.
;;;;
;;;; Four JavaScript constructs have no counterpart here:
;;;;
;;;;   Entry.key, EntryGroup.key
;;;;     Symbols used as object keys to brand a context with its entry and to mark
;;;;     a plugin as a group carrier.  A context here is branded by being an
;;;;     ENTRY-CONTEXT, and a group carrier is recognized by TYPE, so neither
;;;;     marker survives.  The constants that named them are gone with them.
;;;;
;;;;   EntryOptions as an object
;;;;     Entry options are a plist.  The original mutates the object to assign a
;;;;     generated id and to reorder its keys, then relies on the entry aliasing
;;;;     the very object its group holds.  A plist cannot be extended through a
;;;;     caller's value, so ids are assigned before an option list is stored and
;;;;     a group matches an entry's options by :ID.
;;;;
;;;;   async / Promise
;;;;     Every import, update and lifecycle transition is synchronous here.  The
;;;;     entry-init task flag therefore marks work in progress rather than
;;;;     standing in for a promise, and ENTRY-TREE-AWAIT has nothing to wait for.
;;;;
;;;;   Object.setPrototypeOf
;;;;     Re-pointing a context at its group is CONTEXT-REPARENT, which also
;;;;     refreshes what the context copied from its old parent.
;;;;
;;;; `import` and `write` are generic functions rather than methods on the tree,
;;;; because both need the loader: a tree cannot resolve a plugin name without
;;;; one.  ENTRY-TREE-IMPORT and ENTRY-TREE-PERSIST are what a loader implements,
;;;; and what a test implements to avoid one.

(in-package #:cordis-loader)

(defclass entry-carrier ()
  ()
  (:documentation
   "Mixin marking a plugin whose configuration is a list of entries.

A group plugin and an include both carry other rows' configurations, and the
expressions in those rows belong to the rows' own fibers, so the loader leaves
their lists literal; see the `internal/config` hook in loader.lisp.  The original
marks the same classes with `EntryGroup.key`, one symbol shared between them
because a JavaScript class has no other way to say it."))

(defparameter *entry-sep* ":"
  "Separator between a nested entry's id and the id of the entry owning it.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string, and
re-evaluating a DEFCONSTANT holding a fresh string signals a redefinition.")

;;; ---------------------------------------------------------------------------
;;; Entry options
;;; ---------------------------------------------------------------------------
;;; An entry option list is a plist with these keys:
;;;
;;;   :id        stable id inside the containing entry tree
;;;   :name      plugin name the tree resolves
;;;   :config    config passed to the plugin
;;;   :group     marks this entry as a nested group
;;;   :disabled  prevents this entry and its descendants from running
;;;   :inject    required services, or service intercept config
;;;
;;; The original spells the keys as strings and tests membership with `key in
;;; object`.  Keywords and an explicit presence test are the same two relations,
;;; and presence matters: a key whose value is NIL still counts as declared, which
;;; is what DISABLED reads.

(defun option-present-p (options key)
  "Return T when OPTIONS declares KEY, even with a NIL value."
  (loop for tail on options by #'cddr
        thereis (eq (car tail) key)))

(defun option-keys (options)
  "Keys of OPTIONS, in order."
  (loop for (key nil) on options by #'cddr collect key))

(defun option-remove (options key)
  "Return OPTIONS without KEY."
  (loop for (name value) on options by #'cddr
        unless (eq name key)
          append (list name value)))

(defun option-diff (new old)
  "Keys of the option plists NEW and OLD whose values differ.

Keys that only one side declares are included, so a key NEW dropped reads as a
change and so does a key NEW added.  This is the `Object.keys({...new, ...old})`
filter the original builds."
  (loop for key in (remove-duplicates (append (option-keys new) (option-keys old))
                                      :test #'eq)
        unless (cosmokit:deep-equal (cosmokit:plist-value new key)
                                    (cosmokit:plist-value old key))
          collect key))

(defun sort-entry-options (options &optional (prepend '(:id :name)) (append '(:config)))
  "Return OPTIONS with its keys reordered for a stable config file.

PREPEND's keys come first in the order given, APPEND's last, and the rest follow
in alphabetical order, which is what makes a written-back config diff cleanly.

The original reorders the object in place so that the entry keeps aliasing the
object its group holds.  A plist is rebuilt here, and nothing needs the alias
because a group finds an entry's options by :ID."
  (let ((values (make-hash-table :test 'eq))
        (seen '()))
    (loop for (key value) on options by #'cddr
          do (unless (gethash key values) (push key seen))
             (setf (gethash key values) value))
    (let ((ordered (append prepend
                           (sort (set-difference seen (append prepend append))
                                 #'string< :key (lambda (key) (string key)))
                           append))
          (pairs '()))
      (dolist (key ordered)
        (when (option-present-p options key)
          (push (cons key (gethash key values)) pairs)))
      (loop for (key . value) in (nreverse pairs) append (list key value)))))

(defun list-insert (list item &optional position)
  "Return LIST with ITEM at POSITION, or at the end when POSITION is NIL.

POSITION is zero-based, matching `splice`, and NIL stands for the original's
`Infinity`, which appends."
  (if (or (null position) (>= position (length list)))
      (append list (list item))
      (append (subseq list 0 position) (cons item (nthcdr position list)))))

;;; ---------------------------------------------------------------------------
;;; Entries and their contexts
;;; ---------------------------------------------------------------------------

(defclass entry-context (cordis:context)
  ((entry :initarg :entry :initform nil :accessor entry-context-entry))
  (:documentation
   "The context of one loader entry.

The original brands a context by assigning `Entry.key` on it and reads the entry
back with `fiber.parent[Entry.key]`.  A class carries the same association with
no key, and makes \"is this context an entry's?\" a question about type."))

(defun entry-of-context (ctx)
  "The entry CTX belongs to, or NIL when CTX is not an entry's context."
  (and (typep ctx 'entry-context) (entry-context-entry ctx)))

(defun fiber-entry (fiber)
  "The entry that owns FIBER, or NIL.

An entry owns every fiber started beneath its context, which is what the original's
`fiber.parent[Entry.key]' reads through the prototype chain: a context created from
an entry's context still inherits that entry, so the association is the nearest
entry context on FIBER's parent chain rather than its direct parent."
  (and fiber
       (loop for ctx = (cordis:fiber-parent fiber) then (cordis:context-parent ctx)
             while ctx
             thereis (entry-of-context ctx))))

(defclass entry ()
  ((parent :initarg :parent :initform nil :accessor entry-parent)
   (ctx :initform nil :accessor entry-ctx)
   (fiber :initform nil :accessor entry-fiber)
   (options :initform '() :accessor entry-options)
   (subgroup :initform nil :accessor entry-subgroup)
   (subtree :initform nil :accessor entry-subtree)
   (init-task :initform nil :accessor entry-init-task))
  (:documentation
   "One configured plugin node inside an ENTRY-TREE.

PARENT is the ENTRY-GROUP holding it, and may change when a tree moves the entry.
OPTIONS is the entry's option plist, which is also what the tree persists."))

(defmethod print-object ((entry entry) stream)
  "Print ENTRY as its own id and the plugin name it resolves.

The raw :ID is read rather than going through ENTRY-ID, which walks the owning
entries to qualify the id and would make printing depend on the tree around it
still being intact."
  (print-unreadable-object (entry stream :type t :identity t)
    (let ((options (entry-options entry)))
      (format stream "~@[~a~]~@[ ~a~]" (getf options :id) (getf options :name)))))

(defun entry-p (value)
  "Return T when VALUE is a loader entry."
  (typep value 'entry))

(defun entry-context (entry)
  "The context this entry's plugin is loaded from."
  (entry-ctx entry))

(defun make-entry (group)
  "Create an entry belonging to GROUP and announce it.

The announcement is `loader/entry-init`, which the isolation hook uses to install
its scope tables on the context before the entry resolves anything."
  (let ((entry (make-instance 'entry :parent group)))
    (setf (entry-ctx entry)
          (make-instance 'entry-context :parent (entry-group-ctx group)
                                        :entry entry))
    (cordis:context-emit (entry-ctx entry) 'loader/entry-init entry)
    entry))

(defun entry-id (entry)
  "ENTRY's id qualified by the entries that own it, or NIL when it has none.

A nested loader gives its entries ids the enclosing entry prefixes, so an id is
unique across a tree and not only inside one group."
  (let ((id (getf (entry-options entry) :id)))
    (and id
         (let ((owner (and (entry-parent entry) (entry-owner-entry entry))))
           (if owner
               (format nil "~a~a~a" (entry-id owner) *entry-sep* id)
               id)))))

(defun entry-owner-entry (entry)
  "The entry that owns ENTRY's tree, or NIL.

This is the original's `entry.parent.tree.ctx.fiber.entry`, which the id getter
asks to qualify an id with the entry a nested loader hangs off."
  (let* ((group (entry-parent entry))
         (tree (and group (ignore-errors (entry-group-tree group)))))
    (and tree (fiber-entry (cordis:context-fiber (entry-tree-ctx tree))))))

(defun entry-group-owner-entry (entry)
  "The entry that owns the group ENTRY sits in, or NIL.

This is the original's `entry.parent.ctx.fiber.entry`, the step it takes when
walking toward the root.  The group's own context belongs to the entry that
loaded it, where the tree's context belongs to whatever entry owns the whole
tree; the two agree under the root group and part company under a group plugin,
which is why the walk cannot use ENTRY-OWNER-ENTRY."
  (let ((group (entry-parent entry)))
    (and group (fiber-entry (cordis:context-fiber (entry-group-ctx group))))))

(defun entry-evaluate (entry form)
  "Evaluate FORM as a configuration expression against ENTRY's context."
  (evaluate (entry-ctx entry) form))

(defun entry-disabled-of (entry options)
  "Return T when the option plist OPTIONS switches ENTRY off.

A `(:expr FORM)` value is evaluated, so a disabled flag can be computed from the
environment.  The raw form stays in the options, which is what lets a written-back
config keep it.

The original evaluates against the entry it was called on even when checking an
ancestor's options, because `disabledOf` reads `this.evaluate` while stepping
through the chain.  That is reproduced here by separating the entry from the
options it inspects."
  (let ((value (cosmokit:plist-value options :disabled)))
    (if (expr-p value)
        (not (null (entry-evaluate entry (expr-form value))))
        (not (null value)))))

(defun entry-disabled (entry)
  "Return T when ENTRY, or any entry owning it, is switched off.

A group is always enabled: it is a container, so switching it off would be
indistinguishable from switching off every entry it holds."
  (unless (getf (entry-options entry) :group)
    (loop for current = entry
            then (entry-group-owner-entry current)
          while current
          when (entry-disabled-of entry (entry-options current))
            do (return-from entry-disabled t)))
  nil)

(defun entry-outer-stack (entry)
  "Describe ENTRY's position in its tree, innermost first.

The original renders `at <baseUrl>#<id>` and hands the lines to the module loader,
which splices them into the stack of an import that failed.  A Common Lisp
condition carries no comparable stack text, and there is no base URL to render
because plugins are resolved by name rather than by module specifier, so the ids
alone remain, which is what makes the list useful as a diagnostic."
  (loop for current = entry then (entry-group-owner-entry current)
        while current
        collect (format nil "    at #~a" (getf (entry-options current) :id))))

(defun %entry-patch-context (entry diff)
  "Re-attach ENTRY's context to its group and restart the plugin when needed.

The `loader/patch-context` waterfall runs around that work so the isolation hook
can install its scope tables first, and a listener that does not call `next`
declines the restart entirely."
  (cordis:context-waterfall
   (entry-ctx entry) 'loader/patch-context entry
   (lambda (target next)
     (declare (ignore target next))
     (cordis:context-reparent (entry-ctx entry) (entry-group-ctx (entry-parent entry)))
     (let ((fiber (entry-fiber entry)))
       (when (and fiber (cordis:fiber-uid fiber)
                  (or (member :config diff)
                      (getf (entry-options entry) :group)))
         (cordis:fiber-update fiber (getf (entry-options entry) :config) t))))))

(defun entry-update (entry options &optional create force)
  "Merge OPTIONS into ENTRY, restart it as needed, and return ENTRY.

CREATE replaces ENTRY's options outright, which is what creating an entry does.
Otherwise each key of OPTIONS is merged, and a NIL value removes the key, which is
how a caller clears an option.  FORCE restarts the plugin even when nothing about
it changed, which is what an explicit update from outside asks for."
  (let ((legacy (copy-list (entry-options entry))))
    (if create
        (setf (entry-options entry) (copy-list options))
        (dolist (key (option-keys options))
          (let ((value (cosmokit:plist-value options key)))
            (if (cosmokit:is-nullable value)
                (setf (entry-options entry) (option-remove (entry-options entry) key))
                (setf (getf (entry-options entry) key) value)))))
    (setf (entry-options entry) (sort-entry-options (entry-options entry)))
    (entry-share-options entry)

    (when (entry-disabled entry)
      (when (entry-fiber entry)
        (cordis:fiber-dispose (entry-fiber entry)))
      (return-from entry-update entry))

    (let ((fiber (entry-fiber entry)))
      (if (and fiber (cordis:fiber-uid fiber))
          (let ((diff (option-diff (entry-options entry) legacy)))
            (unless (and (null diff) (not force))
              (cordis:context-emit (entry-ctx entry) 'loader/partial-dispose
                                   entry legacy t)
              (%entry-patch-context entry diff)))
          (entry-init entry))))
  entry)

(defun entry-refresh (entry)
  "Start ENTRY's plugin unless one is already running or the entry is switched off."
  (unless (or (entry-fiber entry) (entry-disabled entry))
    (entry-init entry)))

(defun %entry-notify-loader (entry)
  "Re-evaluate everything waiting on `loader`, once ENTRY's tree has settled.

A plugin that reads `loader` with `:await` stays pending while entries are still
loading, so the notification is held back until nothing is in flight.  The check
is live even though this port is synchronous: an entry starting another entry is
in flight, and its own task flag is what the tree reports."
  (let ((tree (entry-group-tree (entry-parent entry))))
    (when (null (entry-tree-tasks tree))
      (cordis:reflect-notify (cordis:context-reflect (entry-ctx entry))
                             (entry-ctx entry) '(loader)))))

(defun entry-init (entry)
  "Resolve ENTRY's plugin name and start it, unless that already happened.

The name becomes a plugin object in ENTRY-TREE-IMPORT, which only a loader can
implement.  A failure there is reported through the entry's logger and leaves the
entry without a fiber, which is what the tree's task check reads to decide
whether anything is still loading."
  (when (entry-init-task entry)
    ;; The original awaits the in-flight import instead.  A reentrant call can
    ;; only arrive from inside that import, and the outer call owns its result, so
    ;; there is nothing here for the inner one to wait for.
    (return-from entry-init nil))
  (setf (entry-init-task entry) t)
  (let ((tree (entry-group-tree (entry-parent entry))))
    (unwind-protect
         (let ((plugin nil))
           (handler-case
               (setf plugin
                     (entry-tree-import tree
                                        (getf (entry-options entry) :name)
                                        (entry-outer-stack entry)))
             (error (condition)
               (cordis:context-log-error (entry-ctx entry) condition)
               (return-from entry-init nil)))
           ;; The flag stands for the import, and the original clears it in the same
           ;; place.  It has to be clear before the notification below reads the
           ;; tree's task list: otherwise this entry alone keeps that list looking
           ;; busy and the notification is never sent.
           (setf (entry-init-task entry) nil)
           (%entry-patch-context entry '())
           (entry-tree-show-log tree entry "apply")
           (setf (entry-fiber entry)
                 (cordis:context-plugin (entry-ctx entry) plugin
                                        (getf (entry-options entry) :config)))
           (%entry-notify-loader entry))
      (setf (entry-init-task entry) nil)))
  entry)

;;; ---------------------------------------------------------------------------
;;; Entry groups
;;; ---------------------------------------------------------------------------

(defclass entry-group ()
  ((ctx :initarg :ctx :accessor entry-group-ctx)
   (tree :initarg :tree :initform nil :accessor entry-group-tree)
   (data :initform '() :accessor entry-group-data)
   (assigned :initform (make-hash-table :test 'eq) :accessor entry-group-assigned))
  (:documentation
   "Runtime owner of a list of child loader entries.

DATA is the group's config: entry option plists in the order the tree persists
them.  It is both the input applied to the tree and the record of what is applied,
which is why an update reconciles it rather than replacing the entries outright.

ASSIGNED maps an option list a caller applied to the id the group minted for it,
which is what lets a second application of the same config reconcile its entries
instead of replacing them.  See ENTRY-GROUP-NORMALIZE."))

(defmethod print-object ((group entry-group) stream)
  "Print GROUP as the number of entries its config declares."
  (print-unreadable-object (group stream :type t :identity t)
    (let ((count (length (entry-group-data group))))
      (format stream "~d ~:[entries~;entry~]" count (= count 1)))))

(defun entry-group-p (value)
  "Return T when VALUE is an entry group."
  (typep value 'entry-group))

(defun entry-group-context (group)
  "The context GROUP's entries are loaded from."
  (entry-group-ctx group))

(defun make-entry-group (ctx tree)
  "Create an entry group belonging to TREE, loading through CTX."
  (make-instance 'entry-group :ctx ctx :tree tree))

(defmethod initialize-instance :after ((group entry-group) &key)
  "Record GROUP on the entry whose config declared it.

An entry learns about its own group this way, and a tree walks the relation from
the other side to find the ids a nested loader prefixes."
  (let ((entry (fiber-entry (cordis:context-fiber (entry-group-ctx group)))))
    (when entry
      (setf (entry-subgroup entry) group))))

(defun entry-group-normalize (group options)
  "Return a copy of OPTIONS carrying an :ID, assigning one when it has none.

The original assigns the id by mutating the option object the caller passed, so a
second application of the same config finds the ids it minted the first time and
updates those entries instead of restarting them.  A plist cannot take a new key
that way: the pair lands on a fresh cons the caller's own list does not point at.
The id is therefore remembered against the option list itself, which is the same
relation the original leans on when the caller hands back the same object.  A
caller that rebuilds its config still gets fresh ids, exactly as it does upstream
with a freshly parsed object."
  (let ((id (or (getf options :id)
                (gethash options (entry-group-assigned group))
                (setf (gethash options (entry-group-assigned group))
                      (entry-tree-fresh-id (entry-group-tree group)))))
        (copy (copy-list options)))
    (setf (getf copy :id) id)
    copy))

(defun entry-group-forget-dropped-ids (group config)
  "Forget the ids GROUP minted for option lists CONFIG no longer carries.

Without this the group would remember one entry per option list it was ever
applied, since a caller that rebuilds its config leaves the old list behind."
  (let ((kept (make-hash-table :test 'eq))
        (assigned (entry-group-assigned group)))
    (dolist (options config)
      (multiple-value-bind (id present) (gethash options assigned)
        (when present
          (setf (gethash options kept) id))))
    (setf (entry-group-assigned group) kept)))

(defun entry-share-options (entry)
  "Hand ENTRY's option list to the group that holds it.

The original keeps one option object shared by an entry and its group, so whatever
the tree persists sees every change the entry makes to it.  A plist write may build
a fresh list, so the group is given the new one instead."
  (let ((group (entry-parent entry)))
    (when group
      (entry-group-store-options group (getf (entry-options entry) :id)
                                 (entry-options entry))))
  (entry-options entry))

(defun entry-set-option (entry key value)
  "Set KEY to VALUE on ENTRY's options, keeping the group's copy in step.

Stands in for the original's direct writes into the option object the entry and its
group share; the `internal/plugin` listener uses it to switch an entry off."
  (setf (getf (entry-options entry) key) value)
  (entry-share-options entry))

(defun entry-group-create (group options)
  "Create or update the entry GROUP holds for OPTIONS, returning its id.

An entry already stored under the same id is reused, so applying the same config
twice updates rather than duplicates."
  (let* ((tree (entry-group-tree group))
         (id (entry-tree-ensure-id tree options))
         (entry (or (gethash id (entry-tree-store tree))
                    (setf (gethash id (entry-tree-store tree))
                          (make-entry group)))))
    (setf (entry-parent entry) group)
    (entry-update entry options t t)
    (entry-id entry)))

(defun entry-group-store-options (group id options)
  "Replace the option list GROUP holds under ID with OPTIONS.

The original hands an entry the very object its group holds, so the key order the
entry settles on is the key order the tree persists.  A plist cannot be reordered
in place, so the group takes the list the entry built in its place."
  (loop for tail on (entry-group-data group)
        when (equal id (getf (car tail) :id))
          do (setf (car tail) options)
             (return))
  nil)

(defun entry-group-unlink (group options)
  "Drop OPTIONS's element from GROUP's config list.

The original searches by identity.  A plist cannot be compared that way, since
every merge may build a fresh list, so the id does the matching."
  (let ((id (getf options :id)))
    (when id
      (setf (entry-group-data group)
            (remove id (entry-group-data group)
                    :key (lambda (entry-options) (getf entry-options :id))
                    :test #'equal)))
    nil))

(defun entry-group-remove (group id &optional is-dispose)
  "Stop the entry GROUP holds under ID and forget it.

IS-DISPOSE is set when the group is going away rather than the entry, in which
case the config list is left alone because the whole group is stopping.  The
`loader/partial-dispose` event reports the removal either way, with ACTIVE NIL
since the entry is not being replaced."
  (let* ((tree (entry-group-tree group))
         (entry (gethash id (entry-tree-store tree))))
    (when entry
      (when (entry-fiber entry)
        (cordis:fiber-dispose (entry-fiber entry)))
      (unless is-dispose
        (entry-group-unlink group (entry-options entry)))
      (remhash id (entry-tree-store tree))
      (cordis:context-emit (entry-group-ctx group) 'loader/partial-dispose
                           entry (entry-options entry) nil))
    nil))

(defun entry-group-update (group config)
  "Reconcile GROUP's entries with CONFIG, a list of entry option plists.

Ids present in CONFIG are created or updated, in the order the old config
declared them followed by the new ones, and ids that CONFIG dropped are removed.
A failure while creating one entry is logged and does not stop the rest, which is
what the original's per-entry `catch` does."
  (entry-group-forget-dropped-ids group config)
  (let* ((old (entry-group-data group))
         (new (mapcar (lambda (options) (entry-group-normalize group options))
                      config))
         (old-ids (mapcar (lambda (options) (getf options :id)) old))
         (new-ids (mapcar (lambda (options) (getf options :id)) new)))
    (setf (entry-group-data group) new)
    (dolist (id (append old-ids
                        (remove-if (lambda (id) (member id old-ids :test #'equal))
                                   new-ids)))
      (let ((options (find id new
                           :key (lambda (entry-options) (getf entry-options :id))
                           :test #'equal)))
        (if options
            (handler-case (entry-group-create group options)
              (error (condition)
                (cordis:context-log-error (entry-group-ctx group) condition)))
            (entry-group-remove group id)))))
  nil)

(defun entry-group-stop (group)
  "Stop every entry GROUP holds without rewriting its config.

This is what a group registers as its cleanup, so it runs when the fiber that
owns the group unloads."
  (dolist (options (entry-group-data group))
    (entry-group-remove group (getf options :id) t))
  nil)

;;; ---------------------------------------------------------------------------
;;; Entry trees
;;; ---------------------------------------------------------------------------

(defclass entry-tree ()
  ((ctx :initarg :ctx :accessor entry-tree-ctx)
   (enable-logs :initarg :enable-logs :initform nil :accessor entry-tree-enable-logs)
   (root :initform nil :accessor entry-tree-root)
   (store :initform (make-hash-table :test 'equal) :accessor entry-tree-store))
  (:documentation
   "Mutable tree of loader entries.  Persistence is supplied by subclasses.

The tree runs its own child context so that its root group has a scope of its own
below whatever context the loader was installed on.  The original also carries a
base URL on that context for resolving module specifiers; plugins are resolved by
name here, so there is nothing to carry."))

(defmethod print-object ((tree entry-tree) stream)
  "Print TREE as the number of entries it currently holds."
  (print-unreadable-object (tree stream :type t :identity t)
    (let ((count (hash-table-count (entry-tree-store tree))))
      (format stream "~d ~:[entries~;entry~]" count (= count 1)))))

(defmethod initialize-instance :after ((tree entry-tree) &key ctx)
  "Give TREE its own context, its root group, and the enclosing entry's reference.

A nested loader's tree hangs off the entry that declared it, which is how that
entry's subtree becomes reachable from the outer tree's iteration."
  (let ((scoped (cordis:context-extend ctx)))
    (setf (entry-tree-ctx tree) scoped)
    (setf (entry-tree-root tree) (make-entry-group scoped tree))
    (let ((entry (fiber-entry (cordis:context-fiber scoped))))
      (when entry
        (setf (entry-subtree entry) tree)))))

(defun entry-tree-p (value)
  "Return T when VALUE is an entry tree."
  (typep value 'entry-tree))

(defun entry-tree-context (tree)
  "The context TREE's entries are loaded from."
  (entry-tree-ctx tree))

(defun entry-tree-entries (tree)
  "Entries in TREE and in every nested subtree, as a fresh list.

A nested loader's entries are reached through the subtree its declaring entry
carries, which is why this is not just the store's values."
  (let ((result '()))
    (maphash (lambda (id entry)
               (declare (ignore id))
               (push entry result)
               (let ((subtree (entry-subtree entry)))
                 (when subtree
                   (dolist (nested (entry-tree-entries subtree))
                     (push nested result)))))
             (entry-tree-store tree))
    (nreverse result)))

(defun entry-tree-tasks (tree)
  "Work TREE still has in flight: entry imports and fiber transitions.

The original returns promises for the same two things.  It is normally empty
here, because an import finishes within the call that starts it and a fiber
transition finishes within FIBER-DRIVE; a task shows up only while a reentrant
call sits inside one of those."
  (loop for entry in (entry-tree-entries tree)
        for fiber = (entry-fiber entry)
        for task = (or (entry-init-task entry)
                       (and fiber (cordis:fiber-inertia fiber)))
        when task collect task))

(defun entry-tree-await (tree)
  "Return TREE once its pending work has settled.

The original spins until every pending import and transition settles.  Common
Lisp has no promise to wait on, and pending work can only be observed from inside
that very work, where waiting would deadlock.  Returning is therefore the only
thing left to do, and in every non-reentrant case the work is already finished."
  tree)

(defun entry-tree-fresh-id (tree)
  "An id not yet used by TREE.

The original draws eight random hex digits, which is what this does; the store
check makes the collision it guards against impossible rather than unlikely."
  (loop (let ((id (format nil "~8,'0x" (random #x100000000))))
          (unless (gethash id (entry-tree-store tree))
            (return id)))))

(defun entry-tree-ensure-id (tree options)
  "Return the :ID of OPTIONS, drawing one when it has none.

The original writes the generated id back into OPTIONS.  A plist cannot gain a
key through the caller's value, so callers that intend to store OPTIONS assign the
id themselves; see ENTRY-GROUP-NORMALIZE and ENTRY-TREE-CREATE."
  (or (getf options :id) (entry-tree-fresh-id tree)))

(defun entry-tree-resolve (tree id)
  "Resolve ID to an entry, following nested ids separated by *ENTRY-SEP*.

The leading parts name entries whose subtrees hold the entry being resolved, which
is how a nested loader addresses its own entries from outside."
  (let* ((parts (uiop:split-string id :separator *entry-sep*))
         (final (car (last parts)))
         (current tree))
    (dolist (part (butlast parts))
      (let* ((entry (gethash part (entry-tree-store current)))
             (subtree (and entry (entry-subtree entry))))
        (unless subtree
          (error 'entry-resolve-error :id id))
        (setf current subtree)))
    (or (gethash final (entry-tree-store current))
        (error 'entry-resolve-error :id id))))

(defun entry-tree-resolve-group (tree id)
  "The group ID names, or TREE's root group when ID is NIL."
  (if (null id)
      (entry-tree-root tree)
      (let ((entry (entry-tree-resolve tree id)))
        (or (entry-subgroup entry)
            (error 'not-a-group-error :id id)))))

(defun entry-tree-create (tree options &optional parent position)
  "Create an entry in PARENT's group, or in the root group when PARENT is NIL.

POSITION places it, NIL appending.  The returned id is the entry's qualified id,
which is what a caller holds on to.

The id is assigned before the option list is stored.  The original assigns it
afterwards by mutating the object, which a plist cannot do through the value its
caller passed."
  (let* ((group (entry-tree-resolve-group tree parent))
         (id (entry-tree-ensure-id tree options)))
    (setf (getf options :id) id)
    (setf (entry-group-data group)
          (list-insert (entry-group-data group) options position))
    (prog1 (entry-group-create group options)
      ;; The original writes on the next tick, so its write sees the options the
      ;; entry settled on; a write here is synchronous, so it comes after them.
      (entry-tree-persist (entry-group-tree group)))))

(defun entry-tree-remove (tree id)
  "Stop and remove the entry named ID from its parent group.

ID reaches the group unchanged, and a group looks its entries up by the local id
it stores them under, so only an unnested id resolves here: a nested one is found
by RESOLVE and then not found again by the group.  The original has the same shape,
and its callers pass unnested ids."
  (let ((entry (entry-tree-resolve tree id)))
    (entry-group-remove (entry-parent entry) id)
    (entry-tree-persist (entry-group-tree (entry-parent entry))))
  nil)

(defun entry-tree-update (tree id options &key (parent nil parent-supplied-p) position)
  "Update the entry named ID, optionally moving it to another group.

PARENT names the destination group, or is NIL for the root group; omitting PARENT
leaves the entry where it is, which a plain NIL cannot say because the root group
is itself a destination.  The update is forced, so the plugin restarts even when
OPTIONS changed nothing."
  (let* ((entry (entry-tree-resolve tree id))
         (source (entry-parent entry))
         (target (when parent-supplied-p (entry-tree-resolve-group tree parent))))
    (when target
      (entry-group-unlink source (entry-options entry))
      (setf (entry-group-data target)
            (list-insert (entry-group-data target) (entry-options entry) position))
      (setf (entry-parent entry) target))
    (prog1 (entry-update entry options nil t)
      ;; Both writes come after the update for the same reason the one in
      ;; ENTRY-TREE-CREATE does: the original defers them past the merge.
      (when target
        (entry-tree-persist (entry-group-tree target)))
      (entry-tree-persist (entry-group-tree source)))))

(defgeneric entry-tree-import (tree name &optional outer-stack)
  (:documentation
   "Resolve NAME to a plugin object for TREE.

A method belongs on the loader, which is the only thing that knows where plugins
come from; OUTER-STACK is ENTRY-OUTER-STACK's list, for diagnostics."))

(defgeneric entry-tree-persist (tree)
  (:documentation
   "Write TREE's current state out.

An in-memory tree implements this as a no-op; a file-backed one rewrites its
config.  Called whenever the tree changes, so it must be cheap when nothing did."))

(defgeneric entry-tree-show-log (tree entry type)
  (:documentation
   "Report ENTRY's lifecycle TYPE through TREE.

The original calls this on the loader, which an entry holds a reference to.  An
entry here reaches its tree through its group instead, and a tree with no loader
behind it reports nothing, which is what the default method does.  TYPE is the
original's label: apply, reload, or unload.")
  (:method ((tree entry-tree) entry type)
    (declare (ignore entry type))
    nil))

;;; ---------------------------------------------------------------------------
;;; Groups as plugins
;;; ---------------------------------------------------------------------------

(defclass group (entry-group entry-carrier)
  ((config :initarg :config :initform '() :accessor group-config))
  (:documentation
   "A nested entry group, loadable as a plugin.

Its config is a list of entry option plists, which it applies to the group it
mounts in the enclosing entry's tree.  Applying it again reconciles the entries
rather than restarting them, so a config edit updates what it touched.

The original makes this an EntryGroup with the Service init protocol bolted on.
The group here is not a service: nothing reads it back by name, and its only
lifecycle need is to stop its entries when the fiber owning it unloads, which an
effect does."))

(defun group-p (value)
  "Return T when VALUE is a group plugin."
  (typep value 'group))

(defun make-group (ctx config)
  "Create a group plugin loading through CTX with CONFIG."
  (make-instance 'group :ctx ctx :config config))

(defmethod initialize-instance :after ((group group) &key)
  "Mount GROUP in the enclosing entry's tree, then apply its config.

ENTRY-GROUP's own :after has already recorded GROUP on its entry: :after methods
run least specific first, which is why the tree is resolved here rather than
there."
  (let* ((ctx (entry-group-ctx group))
         (entry (fiber-entry (cordis:context-fiber ctx))))
    (unless entry
      (error 'group-without-entry-error))
    (setf (entry-group-tree group) (entry-group-tree (entry-parent entry)))
    ;; The entries stop with the fiber that owns the group, so the config the
    ;; group holds never outlives the group.
    (cordis:context-effect ctx
      (lambda ()
        (lambda () (entry-group-stop group)))
      "group")
    ;; A group's own config is the entry list, so an update applies it rather than
    ;; restarting the plugin; a listener that does not call `next` is what declines
    ;; the ordinary restart.
    (cordis:context-on ctx 'internal/update
                       (lambda (config no-save next)
                         (declare (ignore no-save next))
                         (entry-group-update group config)))
    (entry-group-update group (group-config group)))
  group)

(cordis:register-plugin 'group
                        (cordis:make-plugin-spec
                         :name "group"
                         :callback (find-class 'group)
                         :invoke (lambda (ctx config) (make-group ctx config))))
