;;;; scoped.lisp --- scoped sections, variables, context, and tool providers
;;;;
;;;; Port of tests/scoped.spec.ts, thirteen cases.

(in-package #:eikonal.harness.native.system-prompt/tests)

(in-suite system-prompt-suite)

;;; ---------------------------------------------------------------------------
;;; Scoped sections
;;; ---------------------------------------------------------------------------

(test a-scoped-persona-shadows-the-deployment-prefix-for-that-scope-only
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "You are the deployment."))
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child")))
      (add-section (scope-ctx scope)
                   (list :name +persona-prefix-section+ :order 0 :text "You run tests."))
      (let ((scoped (render-prompt (assembled ctx (list :scope (scope-key-of scope)))))
            (global (render-prompt (assembled ctx))))
        (is (search "You run tests." scoped))
        (is (not (search "You are the deployment." scoped)))
        (is (search "You are the deployment." global))
        (is (not (search "You run tests." global)))))))

(test scoped-only-sections-join-that-scope-alone-and-disposal-removes-them
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child")))
      (add-section (scope-ctx scope)
                   (list :name "child:extra" :order 50 :text "Extra guidance."))
      (is (search "Extra guidance."
                  (render-prompt (assembled ctx (list :scope (scope-key-of scope))))))
      (is (not (search "Extra guidance." (render-prompt (assembled ctx)))))
      (scope-dispose scope)
      (is (not (search "Extra guidance."
                       (render-prompt (assembled ctx (list :scope (scope-key-of scope))))))))))

(test duplicate-names-throw-per-layer-naming-agent-ctx-for-the-global-case
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child")))
      (add-section ctx (list :name "x" :order 1 :text "a"))
      (is (signalled-with "agent.ctx"
                          (lambda () (add-section ctx (list :name "x" :order 1 :text "b")))))
      (add-section (scope-ctx scope) (list :name "y" :order 1 :text "a"))
      (is (signalled-with "already registered in this scope"
                          (lambda () (add-section (scope-ctx scope)
                                                  (list :name "y" :order 1 :text "b"))))))))

(test shadows-a-global-section-before-evaluating-either-text-provider
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let* ((scope (mint-scope ctx "child"))
           (global-calls (list 0))
           (scoped-calls (list 0)))
      (add-section ctx (list :name "shared" :order 1
                             :text (lambda (context)
                                     (declare (ignore context))
                                     (incf (car global-calls))
                                     "global text")))
      (add-section (scope-ctx scope) (list :name "shared" :order 1
                                           :text (lambda (context)
                                                   (declare (ignore context))
                                                   (incf (car scoped-calls))
                                                   "scoped text")))
      (let* ((assembly (assembled ctx (list :scope (scope-key-of scope))))
             (shared (find "shared" (section-records assembly)
                           :key (lambda (section) (getf section :name))
                           :test #'equal)))
        (is (string= "scoped text" (getf shared :text)))
        (is (eql 0 (car global-calls)))
        (is (eql 1 (car scoped-calls)))))))

;;; ---------------------------------------------------------------------------
;;; Scoped variables
;;; ---------------------------------------------------------------------------

(test a-scoped-variable-shadows-its-global-name-twin-for-that-scope
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "Mode: {{mode}}."))
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child")))
      (add-variable ctx "mode" (lambda (context) (declare (ignore context)) "normal"))
      (add-variable (scope-ctx scope) "mode" (lambda (context) (declare (ignore context)) "strict"))
      (is (search "Mode: strict."
                  (render-prompt (assembled ctx (list :scope (scope-key-of scope))))))
      (is (search "Mode: normal." (render-prompt (assembled ctx)))))))

(test same-layer-duplicates-throw-and-a-scoped-layer-cleans-up-on-dispose
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child")))
      (add-variable (scope-ctx scope) "v" (lambda (context) (declare (ignore context)) "1"))
      (is (signalled-with "already registered in this scope"
                          (lambda () (add-variable (scope-ctx scope) "v"
                                                   (lambda (context)
                                                     (declare (ignore context))
                                                     "2")))))
      (scope-dispose scope)
      ;; Minting another scope starts clean.
      (let ((again (mint-scope ctx "child2")))
        (add-variable (scope-ctx again) "v" (lambda (context) (declare (ignore context)) "3"))))))

(test defers-a-scoped-variable-that-replaces-the-last-provider-in-its-generation
  ;; The provider disposes itself and registers a replacement while it runs.  The
  ;; original's drained table is a new generation, so the live iterator never
  ;; reaches the replacement; this port's reader is a snapshot keyed by name, which
  ;; skips a name it already visited — the same answer for the same reason.
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "Mode: {{mode}}."))
    (declare (ignore registry))
    (let* ((scope (mint-scope ctx "child"))
           (key (scope-key-of scope))
           (calls '()))
      (add-section (scope-ctx scope) (list :name "scope:sibling" :order 1 :text "Scoped."))
      (let ((dispose nil))
        (setf dispose
              (add-variable (scope-ctx scope) "mode"
                            (lambda (context)
                              (declare (ignore context))
                              (push "first" calls)
                              (funcall dispose)
                              (add-variable (scope-ctx scope) "mode"
                                            (lambda (inner)
                                              (declare (ignore inner))
                                              (push "replacement" calls)
                                              "replacement"))
                              "first")))
        (is (search "Mode: first." (render-prompt (assembled ctx (list :scope key)))))
        (is (equal '("first") (reverse calls)))
        (is (search "Mode: replacement." (render-prompt (assembled ctx (list :scope key)))))
        (is (equal '("first" "replacement") (reverse calls)))))))

;;; ---------------------------------------------------------------------------
;;; Scoped runtime context
;;; ---------------------------------------------------------------------------

(test shadows-a-global-context-for-one-scope-and-cleans-up-with-that-scope
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child-context")))
      (add-context ctx (list :name "policy" :order 1 :text "global policy"))
      (add-context (scope-ctx scope) (list :name "policy" :order 1 :text "scoped policy"))
      (is (signalled-with "prompt context \"policy\" is already registered in this scope"
                          (lambda () (add-context (scope-ctx scope)
                                                  (list :name "policy" :order 2
                                                        :text "duplicate")))))
      (is (search "scoped policy"
                  (render-context-snapshot (assembled ctx (list :scope (scope-key-of scope))))))
      (is (search "global policy" (render-context-snapshot (assembled ctx))))
      (scope-dispose scope)
      (is (search "global policy"
                  (render-context-snapshot (assembled ctx (list :scope (scope-key-of scope)))))))))

(test suppresses-all-context-for-one-scope-and-restores-it-when-disposed
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let* ((scope (mint-scope ctx "suppressed-context"))
           (key (scope-key-of scope)))
      (add-context ctx (list :name "policy" :order 1 :text "global policy"))
      (let ((dispose (suppress-context (scope-ctx scope))))
        (is (null (context-records (assembled ctx (list :scope key)))))
        (is (search "global policy" (render-context-snapshot (assembled ctx))))
        (funcall dispose)
        (is (search "global policy"
                    (render-context-snapshot (assembled ctx (list :scope key)))))))))

;;; ---------------------------------------------------------------------------
;;; Scoped tool providers
;;; ---------------------------------------------------------------------------

(test scoped-providers-are-consulted-only-for-their-scope
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((scope (mint-scope ctx "child")))
      (add-tools ctx (tool-provider (schema "global_tool")))
      (add-tools (scope-ctx scope) (tool-provider (schema "scoped_tool")))
      (is (equal '("global_tool" "scoped_tool")
                 (tool-names (assembled ctx (list :scope (scope-key-of scope))))))
      (is (equal '("global_tool") (tool-names (assembled ctx)))))))

(test disposing-a-scoped-tool-provider-empties-its-layer-without-residue
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let* ((scope (mint-scope ctx "child"))
           (key (scope-key-of scope))
           (dispose (add-tools (scope-ctx scope) (tool-provider (schema "scoped_tool")))))
      (funcall dispose)
      (is (null (tool-names (assembled ctx (list :scope key)))))
      ;; Re-registering through the same scope starts a fresh layer.
      (add-tools (scope-ctx scope) (tool-provider (schema "again")))
      (is (equal '("again") (tool-names (assembled ctx (list :scope key))))))))

(test a-tool-order-entry-restricted-away-for-a-scope-is-a-normal-absence
  (multiple-value-bind (ctx registry) (mount (list :tool-order (vector "bash" +tool-order-rest+)))
    (declare (ignore registry))
    ;; A provider mimicking the registry's restriction split: bash exists
    ;; (known names) but is masked for this assembly (schemas).
    (add-tools ctx (lambda (context)
                     (declare (ignore context))
                     (list :schemas (vector (schema "read"))
                           :known-names (vector "read" "bash"))))
    (is (equal '("read") (tool-names (assembled ctx)))))
  (multiple-value-bind (ctx registry) (mount (list :tool-order (vector "basj" +tool-order-rest+)))
    (declare (ignore registry))
    (add-tools ctx (lambda (context)
                     (declare (ignore context))
                     (list :schemas (vector (schema "read"))
                           :known-names (vector "read" "bash"))))
    (is (signalled-with "toolOrder lists unregistered tool \"basj\"; known tools: bash, read"
                        (lambda () (assembled ctx))))))

;;; ---------------------------------------------------------------------------
;;; Scoped dispatch
;;; ---------------------------------------------------------------------------

(test an-agent-context-assemble-listener-shapes-only-its-own-scope-s-assemblies
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let* ((scope (mint-scope ctx "child"))
           (key (scope-key-of scope))
           (shaped '()))
      (context-on (scope-ctx scope) 'system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore assembly))
                    (push (getf context :scope) shaped)
                    (let ((result (funcall next)))
                      (vector-push-extend (list :name "listener:extra" :text "listener text")
                                          (getf result :sections))
                      result)))
      (let ((scoped (assembled ctx (list :scope key)))
            (global (assembled ctx)))
        (is (find "listener:extra" (section-records scoped)
                  :key (lambda (section) (getf section :name))
                  :test #'equal))
        (is (not (find "listener:extra" (section-records global)
                       :key (lambda (section) (getf section :name))
                       :test #'equal)))
        (is (= 1 (length shaped)))))))
