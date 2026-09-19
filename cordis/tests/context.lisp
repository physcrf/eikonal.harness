;;;; context.lisp --- root and child context semantics

(in-package #:cordis/tests)

(in-suite cordis-suite)

(test root-context-shape
  (with-root (root)
    (is (context-p root))
    (is (eq root (context-root root)))
    (is (null (context-parent root)))
    ;; the root fiber's parent context is the root itself, which is what
    ;; terminates FIBER-NAME's ancestor walk
    (is (eq root (fiber-parent (context-fiber root))))
    (is (= 0 (fiber-uid (context-fiber root))))
    (is (eq :active (fiber-state (context-fiber root))))
    (is (not (context-p 42)))))

(test child-context-inherits-and-leaves-parent-alone
  (with-root (root)
    (context-provide root 'greeting "hello")
    (let ((child (context-extend root :receiver :child)))
      (is (eq root (context-parent child)))
      (is (eq root (context-root child)))
      ;; built-in services and provided services are visible from the child
      (is (eq (context-events root) (context-events child)))
      (is (eq (context-registry root) (context-registry child)))
      (is (equal "hello" (context-get child 'greeting)))
      ;; the parent is untouched
      (is (null (context-receiver root)))
      (is (eq :child (context-receiver child)))
      ;; the child owns its own (empty) metadata tables
      (is (zerop (hash-table-count (context-isolate-table child))))
      (is (zerop (hash-table-count (context-intercept-table child))))
      (is (= 1 (hash-table-count (context-isolate-table root)))))))

(test context-extend-rejects-unknown-overrides
  (with-root (root)
    (signals error (context-extend root :nonsense 1))))

(test isolate-gives-an-independent-scope
  (with-root (root)
    (context-provide root 'svc :root-impl)
    (let ((scoped (context-isolate root 'svc)))
      (is (context-p scoped))
      (is (not (equal (context-isolate-label root 'svc)
                      (context-isolate-label scoped 'svc))))
      ;; providing under the isolated scope shadows only that scope
      (context-provide scoped 'svc :scoped-impl)
      (is (eq :scoped-impl (context-get scoped 'svc)))
      (is (eq :root-impl (context-get root 'svc)))
      ;; the parent's label is still readable from the child for other names
      (is (equal (context-isolate-label root 'other)
                 (context-isolate-label scoped 'other))))))

(test isolate-joins-scopes-by-label
  (with-root (root)
    (let* ((label (gensym "JOINED"))
           (first (context-isolate root 'svc label))
           (second (context-isolate root 'svc label)))
      (is (eq label (context-isolate-label first 'svc)))
      (is (eq label (context-isolate-label second 'svc)))
      (context-provide first 'svc :shared)
      ;; joining the label means the second scope resolves the same provider
      (is (eq :shared (context-get second 'svc))))))

(test intercept-adds-a-child-layer
  (with-root (root)
    (let ((outer (context-intercept root 'svc '(:level 1)))
          (inner nil))
      (is (equal '(:level 1) (gethash 'svc (context-intercept-table outer))))
      ;; the root's own table stays empty, so intercepts only descend
      (is (zerop (hash-table-count (context-intercept-table root))))
      (setf inner (context-intercept outer 'svc '(:level 2)))
      (is (equal '(:level 2) (gethash 'svc (context-intercept-table inner))))
      (is (eq outer (context-parent inner))))))

(test built-in-properties-resolve-through-context-get
  (with-root (root)
    (is (eq (context-fiber root) (context-get root 'fiber)))
    (is (eq (context-events root) (context-get root 'events)))
    (is (eq (context-registry root) (context-get root 'registry)))
    (is (eq (context-reflect root) (context-get root 'reflect)))
    (is (eq (context-logger-service root) (context-get root 'logger)))))