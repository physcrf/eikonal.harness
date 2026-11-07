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

(test reparenting-refreshes-inherited-state-and-keeps-own-tables
  ;; CONTEXT-REPARENT stands in for re-pointing a JavaScript context's prototype,
  ;; which the loader uses to attach an entry to its group.  A context copies what
  ;; it inherits, so the copies have to be refreshed, and the tables it owns have
  ;; to survive so a reparented context never writes to its new parent's scope.
  (with-root (root)
    (let* ((first-parent (context-extend root :receiver :first))
           (second-parent (context-extend root :receiver :second))
           ;; CTX takes no RECEIVER of its own, so it inherits one
           (ctx (context-extend first-parent)))
      (is (eq first-parent (context-parent ctx)))
      (is (eq :first (context-receiver ctx)))
      (setf (gethash 'svc (context-intercept-table ctx)) '(:from :ctx))
      (context-reparent ctx second-parent)
      (is (eq second-parent (context-parent ctx)))
      ;; the inherited slot now reads through the new parent
      (is (eq :second (context-receiver ctx)))
      ;; the table CTX owns is untouched, and the new parent's stays empty
      (is (equal '(:from :ctx) (gethash 'svc (context-intercept-table ctx))))
      (is (zerop (hash-table-count (context-intercept-table second-parent)))))))

(test built-in-properties-resolve-through-context-get
  (with-root (root)
    (is (eq (context-fiber root) (context-get root 'fiber)))
    (is (eq (context-events root) (context-get root 'events)))
    (is (eq (context-registry root) (context-get root 'registry)))
    (is (eq (context-reflect root) (context-get root 'reflect)))
    (is (eq (context-logger-service root) (context-get root 'logger)))))

(test a-read-through-an-unloaded-fiber-falls-back-to-the-reflection-store
  ;; A plugin's context outlives the fiber that carried it.  The original's proxy
  ;; trap stops enforcing the inject requirement once that fiber has no
  ;; resolved-dependency table and reads the reflection store instead, so a stale
  ;; holder still reaches a dependency another fiber keeps providing.  A name
  ;; nothing provides is still refused.
  (with-root (root)
    (context-plugin root 'integration-counter)
    (let* ((consumer (context-plugin root 'integration-consumer))
           (ctx (fiber-ctx consumer)))
      (is (eq :active (fiber-state consumer)))
      (fiber-dispose consumer)
      (is (null (fiber-store consumer)))
      (is (typep (context-get ctx 'integration-counter) 'integration-counter))
      (is (eq 'cannot-get-error
              (type-of (catch-cordis-error
                        (lambda () (context-get ctx 'unprovided-service)))))))))

;;; PRINT-OBJECT has to succeed on anything it is handed, including objects that
;;; are only half constructed.  MAKE-CONTEXT assigns ROOT and FIBER after the
;;; instance exists, so a context printed mid-construction must not read those
;;; unbound slots.  Nothing in the suite would notice a method that threw, so the
;;; invariant is worth asserting directly.

(defun print-of (object)
  "Render OBJECT the way the REPL would, as a string."
  (with-output-to-string (stream) (prin1 object stream)))

(test printing-a-context-always-succeeds
  (with-root (root)
    (let ((child (context-extend root)))
      ;; a fully built root and a derived child
      (is (search "CONTEXT" (print-of root)))
      (is (search "root" (print-of root)))
      (is (search "child" (print-of child)))
      ;; the state where ROOT and FIBER are still unbound
      (let ((bare (allocate-instance (find-class 'context))))
        (is (search "CONTEXT" (print-of bare)))))))

(test printing-a-fiber-covers-every-state
  (with-root (root)
    (let ((fiber (context-plugin root 'integration-counter)))
      (is (search "active" (print-of fiber)))
      (is (search "integration-counter" (print-of fiber)))
      (is (search (format nil "#~a" (fiber-uid fiber)) (print-of fiber)))
      ;; the root fiber comes from MAKE-CONTEXT and reports itself as root
      (is (search "root" (print-of (context-fiber root))))
      (fiber-dispose fiber)
      (is (search "disposed" (print-of fiber))))))

(test printing-a-service-names-its-class-and-owner
  (with-root (root)
    (let ((fiber (context-plugin root 'integration-counter)))
      (let ((instance (context-get root 'integration-counter))
            (rendered nil))
        (setf rendered (print-of instance))
        ;; the class name identifies it, and the registered name matches so it is
        ;; not repeated
        (is (search "INTEGRATION-COUNTER" rendered))
        (is (search (format nil "#~a" (fiber-uid fiber)) rendered))))))

;;; The inherited-slot list is derived from the class rather than written out, so
;;; this test pins the derivation: every shared accessor slot is covered, and the
;;; three local ones are not.  A missing entry would silently stop inheriting,
;;; which is exactly the drift the derivation is there to prevent.
;;;
;;; The slot names are spelled with the CORDIS package prefix because a slot is
;;; matched by symbol identity, and an unqualified ROOT here would intern
;;; CORDIS/TESTS::ROOT, which is a different symbol from the slot's name.

(test inherited-slots-cover-the-shared-context-state
  (let ((inherited (cordis::context-inherited-slots)))
    (dolist (slot '(cordis::root cordis::fiber cordis::shadow cordis::filter
                    cordis::receiver cordis::events cordis::logger-service
                    cordis::reflect cordis::registry))
      (is (member slot inherited :test #'eq)))
    ;; PARENT is the child's own upward link and the two tables are per-context,
    ;; so none of them may be copied from a parent
    (dolist (slot '(cordis::parent cordis::isolate-table
                    cordis::intercept-table))
      (is (not (member slot inherited :test #'eq))))))

(test every-inherited-slot-accessor-is-actually-shared
  (with-root (root)
    (context-provide root 'shared-thing :value)
    (let ((child (context-extend root)))
      ;; reading through the accessors is what proves the copy happened, rather
      ;; than just that the names were listed
      (is (eq (context-root root) (context-root child)))
      (is (eq (context-fiber root) (context-fiber child)))
      (is (eq (context-events root) (context-events child)))
      (is (eq (context-registry root) (context-registry child)))
      (is (eq (context-reflect root) (context-reflect child)))
      (is (eq (context-logger-service root) (context-logger-service child)))
      ;; the local tables are the child's own, not the parent's
      (is (not (eq (context-isolate-table root) (context-isolate-table child))))
      (is (not (eq (context-intercept-table root)
                   (context-intercept-table child)))))))

(test context-and-fiber-describe-themselves
  ;; The REPL view: a context names its role and tables, a fiber names its
  ;; lifecycle, uid, plugin, and last error.
  (with-root (root)
    (let ((description (with-output-to-string (out) (describe root out))))
      (is (search "role: root" description))
      (is (search "intercepts:" description)))
    (let ((fiber (context-fiber root)))
      (is (search "ROOT" (write-to-string fiber)))
      (let ((description (with-output-to-string (out) (describe fiber out))))
        (is (search "state: active" description))
        (is (search "plugin: root" description))))))
