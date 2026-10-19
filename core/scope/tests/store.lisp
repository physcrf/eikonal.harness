;;;; store.lisp --- entry tables and scoped layer ownership

(in-package #:eikonal.harness.core.scope/tests)

(in-suite scope-suite)

;;; ---------------------------------------------------------------------------
;;; The aggregate layer these tests store
;;; ---------------------------------------------------------------------------

(defstruct (test-layer (:constructor %make-test-layer ()))
  (scope nil)
  (named nil)
  (anonymous (make-anonymous-entries)))

(defun make-test-layer (scope)
  "An aggregate layer for SCOPE, or the context-global one when SCOPE is NIL.

The duplicate diagnostic names which of the two a caller collided in, which is
how the original's factory does it."
  (let ((layer (%make-test-layer)))
    (setf (test-layer-scope layer) scope
          (test-layer-named layer)
          (make-named-entries
           (lambda (name)
             (make-condition 'simple-error
                             :format-control "~a duplicate: ~a"
                             :format-arguments (list (if scope "global" "scoped")
                                                     name)))))
    layer))

(defmethod layer-empty-p ((layer test-layer))
  (and (named-entries-empty-p (test-layer-named layer))
       (anonymous-entries-empty-p (test-layer-anonymous layer))))

(defun duplicate-error (name)
  "A condition reporting NAME as a duplicate."
  (make-condition 'simple-error
                  :format-control "duplicate: ~a"
                  :format-arguments (list name)))

;;; ---------------------------------------------------------------------------
;;; NamedEntries
;;; ---------------------------------------------------------------------------

(test named-entries-own-duplicate-diagnostics-lookup-order-and-exact-undo
  (let* ((asked nil)
         (entries (make-named-entries
                   (lambda (name)
                     (setf asked name)
                     (make-condition 'simple-error
                                     :format-control "caller duplicate"))))
         (undo-a (named-entries-insert entries "a" 1))
         (reader (named-entries-values entries))
         (undo-b (named-entries-insert entries "b" 2)))

    ;; The reader is a snapshot, so it still shows the table as it stood when it
    ;; was taken; the original's live iterator would have picked "b" up here.
    (is (equal '(1) reader))
    (is (equal '("a" "b") (named-entries-keys entries)))
    (is (equal '(("a" . 1) ("b" . 2)) (named-entries-entries entries)))
    (is (eql 1 (named-entries-get entries "a")))
    (is (null (named-entries-get entries "missing")))
    (is (named-entries-has entries "b"))
    (is (not (named-entries-has entries "missing")))
    (is (not (named-entries-empty-p entries)))
    (signals error (named-entries-insert entries "a" 3))
    (is (equal "a" asked))

    (funcall undo-a)
    (named-entries-insert entries "a" 3)
    ;; The first undo is spent, so the re-insertion survives it.
    (funcall undo-a)
    (is (eql 3 (named-entries-get entries "a")))
    (funcall undo-b)
    (is (equal '(("a" . 3)) (named-entries-entries entries)))))

(test a-named-reader-taken-before-a-drain-is-detached
  (let* ((entries (make-named-entries #'duplicate-error))
         (undo (named-entries-insert entries "first" 1))
         (reader (named-entries-values entries)))
    (is (equal '(1) reader))
    (funcall undo)
    (named-entries-insert entries "replacement" 2)
    (is (equal '(1) reader))
    (is (equal '(2) (named-entries-values entries)))))

;;; ---------------------------------------------------------------------------
;;; AnonymousEntries
;;; ---------------------------------------------------------------------------

(test anonymous-entries-own-equal-values-independently
  (let* ((entries (make-anonymous-entries))
         (value (list :value))
         (undo-first (anonymous-entries-append entries value))
         (reader (anonymous-entries-values entries))
         (undo-second (anonymous-entries-append entries value)))
    (is (equal (list value) reader))
    (is (equal (list value value) (anonymous-entries-values entries)))
    (funcall undo-first)
    (funcall undo-first)
    (is (equal (list value) (anonymous-entries-values entries)))
    (funcall undo-second)
    (is (anonymous-entries-empty-p entries))))

(test an-anonymous-reader-taken-before-a-drain-is-detached
  (let* ((entries (make-anonymous-entries))
         (undo (anonymous-entries-append entries 1))
         (reader (anonymous-entries-values entries)))
    (is (equal '(1) reader))
    (funcall undo)
    (anonymous-entries-append entries 2)
    (is (equal '(1) reader))
    (is (equal '(2) (anonymous-entries-values entries)))))

;;; ---------------------------------------------------------------------------
;;; ScopedLayers
;;; ---------------------------------------------------------------------------

(test the-global-layer-is-built-eagerly-and-reads-create-nothing
  (let* ((created '())
         (notified 0)
         (layers (make-scoped-layers (lambda (scope)
                                       (push scope created)
                                       (make-test-layer scope))
                                     (lambda () (incf notified))))
         (key (fresh-key :name "unused")))
    (named-entries-insert (test-layer-named (scoped-layers-global layers)) "a" 1)
    (named-entries-insert (test-layer-named (scoped-layers-global layers)) "shared" 2)

    (is (equal (list nil) (reverse created)))
    (is (null (scoped-layers-peek layers nil)))
    (is (null (scoped-layers-peek layers key)))
    (is (equal '(("a" . 1) ("shared" . 2))
               (scoped-layers-merge layers key #'test-layer-named)))
    (is (equal (list nil) (reverse created)))
    (is (= 0 notified))))

(test a-lazy-layer-is-owned-by-the-context-that-registered-it
  (let* ((ctx (make-context))
         (key (fresh-key :name "scoped"))
         (scope (mint-scope ctx key))
         (changed 0)
         (created '())
         (layers (make-scoped-layers (lambda (selected)
                                       (push selected created)
                                       (make-test-layer selected))
                                     (lambda () (incf changed)))))
    (named-entries-insert (test-layer-named (scoped-layers-global layers)) "a" 1)
    (named-entries-insert (test-layer-named (scoped-layers-global layers)) "shared" 1)

    (let ((remove-named (scoped-layers-effect
                         layers (scope-ctx scope)
                         (lambda (layer)
                           (named-entries-insert (test-layer-named layer) "shared" 2))
                         :label "test.named" :notify nil))
          (remove-tail (scoped-layers-effect
                        layers (scope-ctx scope)
                        (lambda (layer)
                          (named-entries-insert (test-layer-named layer) "c" 3))
                        :label "test.tail" :notify nil))
          (remove-anonymous (scoped-layers-effect
                             layers (scope-ctx scope)
                             (lambda (layer)
                               (anonymous-entries-append (test-layer-anonymous layer) "kept"))
                             :label "test.anonymous" :notify nil)))

      (is (equal (list nil key) (reverse created)))
      (is (equal '(("a" . 1) ("shared" . 2) ("c" . 3))
                 (scoped-layers-merge layers key #'test-layer-named)))
      (is (= 0 changed))

      ;; Only a completely empty aggregate layer is reclaimed, so the anonymous
      ;; entry holds the layer past both named removals.
      (funcall remove-named)
      (is (scoped-layers-peek layers key))
      (is (equal '(("a" . 1) ("shared" . 1) ("c" . 3))
                 (scoped-layers-merge layers key #'test-layer-named)))
      (funcall remove-tail)
      (is (scoped-layers-peek layers key))
      (funcall remove-anonymous)
      (is (null (scoped-layers-peek layers key))))

    (scope-dispose scope)))

(test action-notification-undo-and-disposal-notification-run-in-order
  (let* ((ctx (make-context))
         (events '())
         (layers (make-scoped-layers #'make-test-layer
                                     (lambda () (push :notify events))))
         (dispose (scoped-layers-effect
                   layers ctx
                   (lambda (layer)
                     (push :action events)
                     (let ((undo (named-entries-insert (test-layer-named layer) "x" 1)))
                       (lambda ()
                         (push :undo events)
                         (funcall undo))))
                   :label "store.order"))
         (fiber (context-fiber ctx)))
    (is (equal '(:action :notify) (reverse events)))
    (is (member "store.order"
                (mapcar #'effect-meta-label (fiber-get-effects fiber))
                :test #'string=))

    (funcall dispose)
    (funcall dispose)
    (is (equal '(:action :notify :undo :notify) (reverse events)))
    (is (layer-empty-p (scoped-layers-global layers)))))

(test the-answer-is-the-exact-context-effect-disposer
  (let* ((ctx (make-context))
         (layers (make-scoped-layers #'make-test-layer (lambda () nil)))
         (fiber (context-fiber ctx))
         (returned (scoped-layers-effect
                    layers ctx
                    (lambda (layer)
                      (named-entries-insert (test-layer-named layer) "x" 1))
                    :label "store.identity" :notify nil)))
    ;; The original hands back whatever `ctx.effect()' returned, unwrapped.  Its
    ;; mock-context assertion has no counterpart here, because a Common Lisp
    ;; context cannot be faked; identity with the fiber's own effect stands in.
    (is (member returned (dl-values (fiber-disposables fiber)) :test #'eq))
    (is (member "store.identity"
                (mapcar #'effect-meta-label (fiber-get-effects fiber))
                :test #'string=))
    (funcall returned)
    (is (not (member "store.identity"
                     (mapcar #'effect-meta-label (fiber-get-effects fiber))
                     :test #'string=)))))

(test a-failed-factory-and-an-empty-failed-action-leave-no-layer-behind
  (let* ((ctx (make-context))
         (key (fresh-key :name "failing"))
         (scope (mint-scope ctx key))
         (fail-factory t)
         (layers (make-scoped-layers (lambda (selected)
                                       (when (and selected fail-factory)
                                         (error "factory failed"))
                                       (make-test-layer selected))
                                     (lambda () nil))))
    (signals error
      (scoped-layers-effect layers (scope-ctx scope)
                            (lambda (layer)
                              (named-entries-insert (test-layer-named layer) "never" 1))
                            :label "store.factory" :notify nil))
    (is (null (scoped-layers-peek layers key)))

    (setf fail-factory nil)
    (signals error
      (scoped-layers-effect layers (scope-ctx scope)
                            (lambda (layer)
                              (declare (ignore layer))
                              (error "action failed"))
                            :label "store.action" :notify nil))
    (is (null (scoped-layers-peek layers key)))

    ;; An action that fails over an existing layer must not discard it.
    (let ((dispose (scoped-layers-effect
                    layers (scope-ctx scope)
                    (lambda (layer)
                      (named-entries-insert (test-layer-named layer) "kept" 1))
                    :label "store.kept" :notify nil)))
      (signals error
        (scoped-layers-effect layers (scope-ctx scope)
                              (lambda (layer)
                                (declare (ignore layer))
                                (error "second action failed"))
                              :label "store.existing-action" :notify nil))
      (is (eql 1 (named-entries-get (test-layer-named (scoped-layers-peek layers key))
                                    "kept")))
      (funcall dispose))

    (scope-dispose scope)))

(test a-scoped-insertion-rolls-back-when-notification-throws
  (let* ((ctx (make-context))
         (key (fresh-key :name "rollback"))
         (scope (mint-scope ctx key))
         (events '())
         (notifications 0)
         (layers (make-scoped-layers #'make-test-layer
                                     (lambda ()
                                       (push :notify events)
                                       (when (= 1 (incf notifications))
                                         (error "change failed"))))))
    (signals error
      (scoped-layers-effect
       layers (scope-ctx scope)
       (lambda (layer)
         (let ((undo (named-entries-insert (test-layer-named layer) "rollback" 1)))
           (lambda ()
             (push :undo events)
             (funcall undo))))
       :label "store.rollback"))

    (is (equal '(:notify :undo :notify) (reverse events)))
    (is (null (scoped-layers-peek layers key)))
    (scope-dispose scope)))
