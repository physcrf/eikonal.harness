;;;; entries.lisp --- entries, their groups, and the tree

(in-package #:cordis-loader/tests)

(in-suite loader-suite)

(defmacro with-fresh-log (&body body)
  `(let ((*started* '()))
     (declare (special *started*))
     ,@body))

(test creating-an-entry-loads-its-plugin
  (with-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo :config (:level 1)))))
        (is (stringp id))
        ;; the plugin ran with the config the entry carried
        (is (equal '(:demo (:level 1)) (plugin-start :demo)))
        ;; and the entry reports the state the fiber reached
        (let ((entry (entry-tree-resolve tree id)))
          (is (eq :active (cordis:fiber-state (entry-fiber entry))))
          (is (equal id (entry-id entry)))
          (is (eq :demo (getf (entry-options entry) :name))))))))

(test the-generated-id-is-recorded-in-the-entry-options
  ;; A plist cannot take a new key through the value its caller passed, so the
  ;; tree assigns the id to the option list it stores.  The caller's list is left
  ;; alone, which is why the returned id is what a caller keeps.
  (with-tree (tree)
    (let* ((supplied '(:name :demo))
           (id (entry-tree-create tree supplied)))
      (is (stringp id))
      (is (equal id (getf (entry-options (entry-tree-resolve tree id)) :id)))
      (is (null (getf supplied :id))))))

(test entry-options-are-ordered-for-a-stable-config
  ;; The stored order is what makes a written-back config diff cleanly, so it is
  ;; asserted through the entry rather than on the helper that produces it.  The
  ;; group holds the same list, and that one is what a tree persists.
  (with-tree (tree)
    (with-fresh-log
      (let* ((id (entry-tree-create tree '(:config (:v 1) :group t :name :demo)))
             (keys (lambda (options)
                     (loop for (key nil) on options by #'cddr collect key))))
        (is (equal '(:id :name :group :config)
                   (funcall keys (entry-options (entry-tree-resolve tree id)))))
        (is (equal '(:id :name :group :config)
                   (funcall keys (first (entry-group-data (entry-tree-root tree))))))))))

(test a-disabled-entry-never-loads
  (with-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo :disabled t))))
        (is (null *started*))
        ;; a disabled entry never resolves its plugin, so it has no fiber at all
        (is (null (entry-fiber (entry-tree-resolve tree id))))
        ;; the option is still on the entry, so writing the config back keeps it
        (is (not (null (getf (entry-options (entry-tree-resolve tree id)) :disabled))))))))

(test a-computed-disabled-flag-is-evaluated
  (with-tree (tree)
    (with-fresh-log
      ;; a set variable switches the entry off, an unset one leaves it running
      (setf (uiop:getenv "CORDIS_ENTRY_OFF") "yes")
      (let* ((form (list :expr (read-expr "(env \"CORDIS_ENTRY_OFF\")")))
             (off (entry-tree-create tree (list :name :demo :disabled form)))
             (on (entry-tree-create tree (list :name :other
                                               :disabled (list :expr
                                                               (read-expr "(env \"CORDIS_ENTRY_NOPE\")"))))))
        (is (null (plugin-start :demo)))
        (is (not (null (plugin-start :other))))
        ;; the raw form survives on the entry, so a written-back config keeps it
        (is (expr-p (getf (entry-options (entry-tree-resolve tree off)) :disabled)))
        (is (null (entry-fiber (entry-tree-resolve tree off))))
        (is (not (null (entry-fiber (entry-tree-resolve tree on)))))))))

(test a-disabled-group-entry-disables-the-rows-it-mounts
  ;; A group is always enabled itself, because switching it off would be
  ;; indistinguishable from switching off every entry it holds.  Its rows are not:
  ;; each walks up to the entry that loaded the group, and that walk runs through
  ;; the group's own context rather than the tree's.
  (with-tree (tree)
    (with-fresh-log
      (let* ((outer (entry-tree-create tree (list :name 'group
                                                  :group t
                                                  :disabled t
                                                  :config (list (list :id "row" :name :demo)))))
             (entry (entry-tree-resolve tree outer)))
        (is (null (entry-disabled entry)))
        ;; the group mounted its rows, which is what makes the walk reachable
        (is (not (null (entry-subgroup entry))))
        (let ((row (entry-tree-resolve tree "row")))
          (is (entry-disabled row))
          ;; a disabled entry never resolves its plugin, so it has no fiber
          (is (null (entry-fiber row)))
          (is (null *started*)))))))

(test updating-one-entry-leaves-the-others-running
  (with-tree (tree)
    (with-fresh-log
      (let ((first (entry-tree-create tree '(:name :demo :config (:v 1))))
            (second (entry-tree-create tree '(:name :other))))
        (setf *started* '())
        (entry-tree-update tree first '(:config (:v 2)))
        ;; only the updated entry restarted, and it came back with the new config
        (is (equal '(:demo (:v 2)) (plugin-start :demo)))
        (is (null (plugin-start :other)))
        (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve tree second)))))))))

(test an-update-with-unchanged-options-does-not-restart
  ;; Forcing an update runs the patch path, but the restart there is driven by the
  ;; config having changed: with nothing to apply, the running plugin is left
  ;; alone.  An unforced update with no change returns even earlier.
  (with-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo :config (:v 1)))))
        (is (equal '(:demo (:v 1)) (plugin-start :demo)))
        (setf *started* '())
        (entry-tree-update tree id '(:config (:v 1)))
        (is (null (plugin-start :demo)))
        (entry-update (entry-tree-resolve tree id) '(:config (:v 1)))
        (is (null (plugin-start :demo)))
        ;; and it is still the same running fiber
        (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve tree id)))))))))

(test removing-an-entry-stops-its-plugin-and-forgets-it
  (with-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo))))
        (is (not (null (gethash id (entry-tree-store tree)))))
        (entry-tree-remove tree id)
        (is (null (gethash id (entry-tree-store tree))))
        (is (null (entry-group-data (entry-tree-root tree))))
        ;; resolving it now fails, which is what a stale id should do
        (signals error (entry-tree-resolve tree id))))))

(test the-tree-persists-whenever-its-config-changes
  (with-tree (tree)
    (with-fresh-log
      (let ((before (test-tree-writes tree)))
        (entry-tree-create tree '(:name :demo))
        (is (= (1+ before) (test-tree-writes tree)))))))

(test the-import-failure-is-logged-and-leaves-the-entry-unloaded
  (with-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :missing))))
        ;; the entry exists but never reached a plugin
        (is (null (entry-fiber (entry-tree-resolve tree id))))
        (is (null *started*))))))

(test a-settled-tree-reports-no-pending-work
  (with-tree (tree)
    (with-fresh-log
      (entry-tree-create tree '(:name :demo))
      (is (null (entry-tree-tasks tree)))
      (is (eq tree (entry-tree-await tree))))))

(test the-loader-is-notified-once-the-entry-has-settled
  ;; A plugin that reads `loader` with `:await` stays pending while entries are
  ;; loading, so the notification is held back until the tree has no work in
  ;; flight.  The entry doing the notifying has to be out of that count by then, or
  ;; its own task flag keeps the tree looking busy and the notification never goes
  ;; out at all.
  (with-tree (tree)
    (with-fresh-log
      (let ((notified '()))
        (cordis:context-on (entry-tree-ctx tree) 'internal/service
                           (lambda (name value)
                             (declare (ignore value))
                             (when (eq name 'loader)
                               (push name notified))))
        (entry-tree-create tree '(:name :demo))
        (is (equal '(loader) notified))
        (is (null (entry-tree-tasks tree)))))))

(test outer-stack-describes-the-id-chain
  (with-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo))))
        (is (equal (list (format nil "    at #~a" id))
                   (entry-outer-stack (entry-tree-resolve tree id))))))))

;;; ---------------------------------------------------------------------------
;;; Nested groups
;;; ---------------------------------------------------------------------------

(test a-group-mounts-its-entries-in-the-enclosing-tree
  ;; A group reuses the tree of the entry that declared it, so its entries are
  ;; plain entries of that same tree: they are neither prefixed nor reached
  ;; through a subtree.  Only a nested loader that builds its own tree does that,
  ;; which the test below covers.
  (with-tree (tree)
    (with-fresh-log
      (let* ((outer (entry-tree-create
                     tree
                     (list :name 'group
                           :config (list (list :id "inner" :name :demo))))))
        (is (not (null (entry-subgroup (entry-tree-resolve tree outer)))))
        (is (not (null (plugin-start :demo))))
        ;; the group entry and the entry inside it
        (is (= 2 (length (entry-tree-entries tree))))
        (is (equal "inner" (entry-id (entry-tree-resolve tree "inner"))))))))

(test a-nested-tree-prefixes-its-entries-and-is-walked-through-its-subtree
  ;; This is the shape a nested loader has: it builds its own tree under a
  ;; context belonging to an entry, which is what makes that entry's SUBTREE
  ;; reachable and prefixes the ids of everything inside.
  (with-tree (tree)
    (with-fresh-log
      (let* ((owner (entry-tree-create tree '(:name :demo)))
             (entry (entry-tree-resolve tree owner))
             (nested (make-instance 'test-tree
                                    :ctx (cordis:fiber-ctx (entry-fiber entry))))
             (qualified nil))
        (is (eq nested (entry-subtree entry)))
        (setf qualified (entry-tree-create nested '(:id "n1" :name :demo)))
        (is (equal (format nil "~a~an1" owner *entry-sep*) qualified))
        ;; the nested tree resolves by the local id, the outer one by the chain
        (is (eq (entry-tree-resolve nested "n1")
                (entry-tree-resolve tree qualified)))
        ;; and the outer tree's iteration descends into the subtree
        (is (= 2 (length (entry-tree-entries tree))))))))

(test a-group-must-be-loaded-from-an-entry
  ;; The group mounts itself in the tree of the entry that declared it, so there
  ;; is nothing it could do without one.  A plugin body that fails is recorded on
  ;; the fiber rather than thrown out of CONTEXT-PLUGIN, which is why the error is
  ;; read back through FIBER-AWAIT.
  (let ((root (cordis:make-context)))
    (signals error
      (cordis:fiber-await
       (cordis:context-plugin root 'group (list (list :id "a" :name :demo)))))))

(test an-entry-can-be-moved-between-groups
  ;; Omitting PARENT leaves the entry where it is, which a plain NIL cannot say
  ;; because the root group is itself a destination.
  (with-tree (tree)
    (with-fresh-log
      (let* ((outer (entry-tree-create
                     tree (list :name 'group
                                :config (list (list :id "inner" :name :demo)))))
             (group (entry-subgroup (entry-tree-resolve tree outer)))
             (entry (entry-tree-resolve tree "inner")))
        (is (eq group (entry-parent entry)))
        ;; moving it to the group it already belongs to keeps it there
        (entry-tree-update tree "inner" '() :parent outer)
        (is (eq group (entry-parent (entry-tree-resolve tree "inner"))))
        ;; and the root group is a destination in its own right
        (entry-tree-update tree "inner" '() :parent nil)
        (is (eq (entry-tree-root tree) (entry-parent (entry-tree-resolve tree "inner"))))
        (is (null (entry-group-data group)))))))

(test stopping-a-group-stops-every-entry-it-holds
  ;; The group's entries live in the same tree as the entry that declared it, so
  ;; stopping the group removes them from that one store.
  (with-tree (tree)
    (with-fresh-log
      (let* ((outer (entry-tree-create
                     tree (list :name 'group
                                :config (list (list :id "a" :name :demo)
                                              (list :id "b" :name :other))))))
        ;; the group entry and the two entries inside it
        (is (= 3 (length (entry-tree-entries tree))))
        (let ((group (entry-subgroup (entry-tree-resolve tree outer))))
          (entry-group-stop group)
          (is (= 1 (length (entry-tree-entries tree))))
          (is (null (gethash "a" (entry-tree-store tree))))
          ;; the config is kept, so the group could be applied again
          (is (= 2 (length (entry-group-data group)))))))))

(test group-update-reconciles-instead-of-restarting
  (with-tree (tree)
    (with-fresh-log
      (let* ((outer (entry-tree-create tree (list :name 'group
                                                  :config (list (list :id "a" :name :demo)))))
             (group (entry-subgroup (entry-tree-resolve tree outer))))
        (is (= 1 (length (entry-group-data group))))
        (entry-group-update group (list (list :id "a" :name :demo)
                                        (list :id "b" :name :other)))
        (is (= 2 (length (entry-group-data group))))
        ;; dropping one removes exactly that one
        (entry-group-update group (list (list :id "b" :name :other)))
        (is (= 1 (length (entry-group-data group))))
        (is (equal "b" (getf (first (entry-group-data group)) :id)))))))

(test a-group-config-without-ids-still-reconciles
  ;; The original writes the id it mints into the option object the caller passed,
  ;; so applying the same config again finds that id and updates those entries.  A
  ;; plist cannot take the key that way, so the group remembers the id against the
  ;; option list itself.  Without that the second application would mint fresh ids
  ;; and stop and restart every row instead of reconciling them.
  (with-tree (tree)
    (with-fresh-log
      (let* ((config (list (list :name :demo)))
             (outer (entry-tree-create tree (list :name 'group :config config)))
             (group (entry-subgroup (entry-tree-resolve tree outer)))
             (id (getf (first (entry-group-data group)) :id)))
        (is (stringp id))
        (setf *started* '())
        (entry-group-update group config)
        (is (equal id (getf (first (entry-group-data group)) :id)))
        ;; the same entry, still running its original fiber
        (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve tree id)))))
        (is (null (plugin-start :demo)))))))
