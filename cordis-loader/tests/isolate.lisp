;;;; isolate.lisp --- per-entry service isolation and intercept config

(in-package #:cordis-loader/tests)

(in-suite loader-suite)

;;; The plugins below exist so that a test can observe what a scope resolves.  A
;;; plain plugin function is enough: CONTEXT-PROVIDE registers its own disposer on
;;; the fiber, so the implementation goes away with the plugin.

(cordis:defplugin isolate-provider () (ctx config)
  (declare (ignore config))
  (cordis:context-provide ctx 'isolate-svc (list :from ctx)))

(cordis:defplugin isolate-consumer (:inject '(isolate-svc)) (ctx config)
  (declare (ignore config))
  ;; a dependent reads a service it declared, which is what puts the
  ;; implementation in its fiber's store for CONTEXT-GET to find
  (push (list :consumer (cordis:context-get ctx 'isolate-svc)) *started*))

(defmacro with-isolated-tree ((variable) &body body)
  "Bind VARIABLE to a fresh tree with the isolation hooks installed.

The hooks have to be in place before any entry exists, because an entry applies
its scope when it is created."
  `(with-tree (,variable)
     (loader-isolate (entry-tree-ctx ,variable) ,variable)
     ,@body))

(defun scope-of (tree entry-name)
  "The label TREE's entry named ENTRY-NAME resolves NAME in."
  (cordis:context-isolate-label (entry-ctx (entry-tree-resolve tree entry-name))
                                'isolate-svc))

;;; ---------------------------------------------------------------------------
;;; Scopes
;;; ---------------------------------------------------------------------------

(test an-unscoped-option-leaves-the-name-alone
  (with-isolated-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo))))
        ;; nothing was declared, so the entry's own table stays empty and the name
        ;; resolves above it
        (is (zerop (hash-table-count
                    (cordis:context-isolate-table
                     (entry-ctx (entry-tree-resolve tree id))))))))))

(test a-local-scope-is-recorded-on-the-entry-context
  (with-isolated-tree (tree)
    (with-fresh-log
      (let* ((id (entry-tree-create tree '(:name :demo
                                           :isolate ((isolate-svc . t)))))
             (entry (entry-tree-resolve tree id))
             (label (scope-of tree id)))
        (is (not (null label)))
        (is (eq label (gethash 'isolate-svc
                               (cordis:context-isolate-table (entry-ctx entry)))))
        ;; T names the entry's own realm, so its label names that entry
        (is (search (getf (entry-options entry) :id) (symbol-name label)))))))

(test each-entries-own-realm-is-separate
  (with-isolated-tree (tree)
    (with-fresh-log
      (let ((first (entry-tree-create tree '(:name :demo
                                             :isolate ((isolate-svc . t)))))
            (second (entry-tree-create tree '(:name :other
                                              :isolate ((isolate-svc . t))))))
        ;; both scope the name, and neither shares the other's scope
        (is (not (equal (scope-of tree first) (scope-of tree second))))))))

(test one-label-is-one-scope
  (with-isolated-tree (tree)
    (with-fresh-log
      (let ((first (entry-tree-create tree '(:name :demo
                                             :isolate ((isolate-svc . "shared")))))
            (second (entry-tree-create tree '(:name :other
                                              :isolate ((isolate-svc . "shared"))))))
        (is (equal (scope-of tree first) (scope-of tree second)))
        ;; a different label is a different scope
        (let ((third (entry-tree-create tree '(:name :third
                                               :isolate ((isolate-svc . "other"))))))
          (is (not (equal (scope-of tree first) (scope-of tree third)))))))))

(test an-intercept-option-reaches-the-entry-context
  (with-isolated-tree (tree)
    (with-fresh-log
      (let ((id (entry-tree-create tree '(:name :demo
                                           :intercept ((isolate-svc . (:level 3)))))))
        (is (equal '(:level 3)
                   (gethash 'isolate-svc
                            (cordis:context-intercept-table
                             (entry-ctx (entry-tree-resolve tree id))))))))))

;;; ---------------------------------------------------------------------------
;;; The shipped pattern: a scope declared on a group entry
;;; ---------------------------------------------------------------------------
;;; This is what the presets do, and what the upstream boot test pins: a provider
;;; and its consumer declare nothing themselves and are made to share one scope by
;;; the group they both live in, while the root realm cannot reach the service.

(test a-group-scope-is-shared-by-the-rows-inside-it-and-hidden-from-the-root
  (with-isolated-tree (tree)
    (with-fresh-log
      (let* ((group (entry-tree-create
                     tree
                     (list :name 'group
                           :isolate '((isolate-svc . t))
                           :config (list (list :id "provider" :name 'isolate-provider)
                                         (list :id "consumer" :name 'isolate-consumer)))))
             (provider-ctx (entry-ctx (entry-tree-resolve tree "provider")))
             (consumer (find :consumer *started* :key #'car)))
        ;; the rows are inside the group, so neither declares a scope itself
        (is (zerop (hash-table-count (cordis:context-isolate-table provider-ctx))))
        (is (not (null (scope-of tree group))))
        ;; the consumer resolved the provider's service through the group's scope
        (is (not (null consumer)))
        (is (not (null (second consumer))))
        ;; and the group's scope is not the root's, which is the point: a second
        ;; composition mounting the same rows cannot collide with this one
        (is (null (cordis:context-get (entry-tree-ctx tree) 'isolate-svc)))
        (is (null (cordis:reflect-get-impl (cordis:context-reflect (entry-tree-ctx tree))
                                           (entry-tree-ctx tree) 'isolate-svc)))))))

;;; ---------------------------------------------------------------------------
;;; A scope that changes under a running plugin
;;; ---------------------------------------------------------------------------

(test a-scope-added-to-a-running-entry-carries-its-implementation-over
  ;; The plugin's own config did not change, so it does not restart and never
  ;; re-provides under the new label.  The implementation has to follow the scope,
  ;; which is what the move after the reload is for.
  (with-isolated-tree (tree)
    (with-fresh-log
      (let* ((id (entry-tree-create tree '(:name isolate-provider)))
             (entry (entry-tree-resolve tree id))
             (reflect (cordis:context-reflect (entry-ctx entry)))
             (before (cordis:context-isolate-label (entry-ctx entry) 'isolate-svc)))
        ;; provided unscoped, so the label is the one the root realm minted
        (is (not (null (gethash before (cordis:reflect-store reflect)))))
        (entry-tree-update tree id '(:isolate ((isolate-svc . t))))
        (let ((after (cordis:context-isolate-label (entry-ctx entry) 'isolate-svc)))
          (is (not (equal before after)))
          ;; the implementation now answers under the entry's own scope, and no
          ;; longer under the one it was provided with
          (is (null (gethash before (cordis:reflect-store reflect))))
          (is (not (null (gethash after (cordis:reflect-store reflect)))))
          (is (not (null (cordis:reflect-get-impl reflect (entry-ctx entry)
                                                  'isolate-svc)))))))))

(test an-implementation-from-elsewhere-is-not-carried-off
  ;; The move is guarded by asking whether the implementation was provided from
  ;; inside this entry.  Without that guard, an entry that scopes a name another
  ;; entry provides could carry that implementation off into its own realm.
  (with-isolated-tree (tree)
    (with-fresh-log
      (let* ((outside (entry-tree-create tree '(:name isolate-provider)))
             (inside (entry-tree-create tree '(:name :demo)))
             (entry (entry-tree-resolve tree inside))
             (reflect (cordis:context-reflect (entry-ctx entry)))
             (before (cordis:context-isolate-label (entry-ctx entry) 'isolate-svc)))
        (declare (ignore outside))
        (is (not (null (gethash before (cordis:reflect-store reflect)))))
        ;; this entry scopes a name whose implementation belongs to the other one
        (entry-tree-update tree inside '(:isolate ((isolate-svc . t))))
        (is (not (equal before (cordis:context-isolate-label (entry-ctx entry)
                                                             'isolate-svc))))
        (is (not (null (gethash before (cordis:reflect-store reflect)))))))))

(test a-dependent-outside-the-entry-is-woken-when-the-implementation-moves
  ;; The implementation left the scope this consumer resolves, so the record it
  ;; cached is stale and the plugin has to unload.  The notification is filtered,
  ;; and the filter has to reach the side the implementation left: the dependents
  ;; inside the entry keep the very record that moved with them and have nothing
  ;; to re-resolve.
  (with-isolated-tree (tree)
    (with-fresh-log
      (let* ((provider (entry-tree-create tree '(:name isolate-provider)))
             (consumer (entry-tree-create tree '(:name isolate-consumer)))
             (cfiber (entry-fiber (entry-tree-resolve tree consumer))))
        ;; both are in the root scope, so the consumer resolved the service
        (is (eq :active (cordis:fiber-state cfiber)))
        ;; scoping the name to the provider carries the implementation out of the
        ;; scope the consumer resolves
        (entry-tree-update tree provider '(:isolate ((isolate-svc . t))))
        (is (eq :pending (cordis:fiber-state cfiber)))))))

;;; ---------------------------------------------------------------------------
;;; Releasing a named realm
;;; ---------------------------------------------------------------------------

(test a-named-realm-is-released-once-no-entry-names-it
  ;; The release is observable through what happens next: a realm's labels are
  ;; forgotten with it, so an entry that names the same label afterwards gets a
  ;; fresh scope rather than joining a realm that was dropped.
  (with-isolated-tree (tree)
    (with-fresh-log
      (let* ((first (entry-tree-create tree '(:name :demo
                                              :isolate ((isolate-svc . "shared")))))
             (label (scope-of tree first)))
        (is (not (null label)))
        (entry-tree-remove tree first)
        (let ((second (entry-tree-create tree '(:name :other
                                                :isolate ((isolate-svc . "shared"))))))
          (is (not (equal label (scope-of tree second)))))))))
