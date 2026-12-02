;;;; scoped.lisp --- per-scope registration, restriction, guards, and dispatch
;;;;
;;;; One test per upstream `it' in `scoped.spec.ts' that has a counterpart here.
;;;; Three families of that spec do not survive the port:
;;;;
;;;;   The accessor probes.
;;;;     Four cases build a TypeScript object literal with a counting or throwing
;;;;     getter to prove the registry reads each field exactly once.  A plist has
;;;;     no getter: reading a field cannot run code, so there is nothing to count
;;;;     and nothing to trap.  The property they were pinning — one input
;;;;     snapshot per call, shared by every phase — is covered here by the token
;;;;     and argument-sharing case.
;;;;
;;;;   The cloneability probes.
;;;;     `new Map(...)' and a class instance as arguments describe `structuredClone'.
;;;;     The closest shape a plist model has is a value with no JSON spelling at
;;;;     all, which TOOLS.LISP already covers; the cloneable-but-not-JSON pair is
;;;;     named where it stood.
;;;;
;;;;   The freezing and promise assertions.
;;;;     `Object.isFrozen' and a `Promise.reject' observer describe JavaScript.
;;;;     What survives of the observer case is the containment half, which is
;;;;     asserted here through the warning sink.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; Scoped registration
;;; ---------------------------------------------------------------------------

(test files-a-scoped-tool-in-its-layer-visible-and-executable-for-that-scope-only
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (other (agent-key "other")))
    (registered ctx (string-tool "shared"))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "mine"))
    (is (equal '("mine" "shared") (scope-names ctx key)))
    (is (equal '("shared") (scope-names ctx)))
    (is (equal '("shared") (scope-names ctx other)))
    (is (equal "ran:mine" (ran ctx "mine" :agent key)))
    ;; Out-of-view execution is indistinguishable from a nonexistent tool.
    (is (equal "Error: unknown tool \"mine\"" (ran ctx "mine" :agent other)))
    (is (equal "Error: unknown tool \"mine\"" (ran ctx "mine")))))

(test all-schemas-span-the-global-and-scoped-layers
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (registered ctx (string-tool "shared"))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "mine"))
    (let ((names (map 'list (lambda (schema) (getf schema :name))
                      (tool-runtime-all-schemas (registry-of ctx)))))
      (is (member "shared" names :test #'equal))
      (is (member "mine" names :test #'equal)))))

(test a-scoped-tool-shadows-a-global-of-the-same-name-in-either-order
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    ;; Scoped then global.
    (tool-runtime-register (registry-of ctx) (scope-ctx scope)
                           (string-tool "bash" :reply "restricted-bash"))
    (registered ctx (string-tool "bash" :reply "global-bash"))
    (is (equal "restricted-bash" (ran ctx "bash" :agent key)))
    (is (equal "global-bash" (ran ctx "bash")))
    ;; Exactly one `bash' in the scope's view — the shadow, not a double.
    (is (= 1 (count "bash" (tool-runtime-schemas (registry-of ctx) key)
                    :key (lambda (schema) (getf schema :name)) :test #'equal)))))

(test rejects-a-duplicate-name-within-one-layer-naming-agent-ctx-for-the-global-case
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (registered ctx (string-tool "x"))
    (is (signalled-with "agent.ctx"
                        (lambda () (tool-runtime-register (registry-of ctx) ctx (string-tool "x")))))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "y"))
    (is (signalled-with "already registered in this scope"
                        (lambda ()
                          (tool-runtime-register (registry-of ctx) (scope-ctx scope)
                                                 (string-tool "y")))))))

(test disposing-the-scope-unwinds-its-registrations-and-leaves-no-residue
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "mine"))
    (is (not (null (tool-runtime-get (registry-of ctx) "mine" key))))
    (scope-dispose scope)
    (is (null (tool-runtime-get (registry-of ctx) "mine" key)))
    (is (zerop (length (tool-runtime-schemas (registry-of ctx) key))))))

;;; ---------------------------------------------------------------------------
;;; restrict()
;;; ---------------------------------------------------------------------------

(test masks-global-tools-merges-scope-local-ones-afterward-and-keeps-assembly-with-execution
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (registered ctx (string-tool "read") (string-tool "bash"))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "capture"))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx scope) (list :allow (list "read")))
    ;; The scope-local registration survives the allow-list; the unlisted global
    ;; is gone.
    (is (equal '("capture" "read") (scope-names ctx key)))
    (is (equal "Error: unknown tool \"bash\"" (ran ctx "bash" :agent key)))
    (is (equal "ran:read" (ran ctx "read" :agent key)))
    (is (equal "ran:capture" (ran ctx "capture" :agent key)))
    ;; Other scopes and the global view are untouched.
    (is (equal '("bash" "read") (scope-names ctx)))))

(test applies-snapshotted-filters-to-the-live-global-registry-before-later-scope-locals
  (let* ((ctx (mounted))
         (denied-key (agent-key "denied"))
         (allowed-key (agent-key "allowed"))
         (denied (mint-scope ctx denied-key))
         (allowed (mint-scope ctx allowed-key)))
    (registered ctx (string-tool "read") (string-tool "bash"))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx denied) (list :deny (list "bash")))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx allowed) (list :allow (list "read")))
    ;; Registered AFTER both filters, so the snapshots must keep applying.
    (registered ctx (string-tool "web"))
    (tool-runtime-register (registry-of ctx) (scope-ctx denied) (string-tool "denied-local"))
    (tool-runtime-register (registry-of ctx) (scope-ctx allowed) (string-tool "allowed-local"))
    (is (equal '("denied-local" "read" "web") (scope-names ctx denied-key)))
    (is (equal '("allowed-local" "read") (scope-names ctx allowed-key)))
    (is (equal "ran:web" (ran ctx "web" :agent denied-key)))
    (is (equal "Error: unknown tool \"web\"" (ran ctx "web" :agent allowed-key)))
    (is (equal "ran:denied-local" (ran ctx "denied-local" :agent denied-key)))
    (is (equal "ran:allowed-local" (ran ctx "allowed-local" :agent allowed-key)))))

(test composes-multiple-restrictions-by-intersection-and-lifts-each-independently
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key)))
    (registered ctx (string-tool "a") (string-tool "b") (string-tool "c"))
    (let ((lift-allow (tool-runtime-restrict (registry-of ctx) (scope-ctx scope)
                                             (list :allow (list "a" "b")))))
      (tool-runtime-restrict (registry-of ctx) (scope-ctx scope) (list :deny (list "b")))
      (is (equal '("a") (scope-names ctx key)))
      (funcall lift-allow)
      ;; The deny remains after the allow-list is lifted.
      (is (equal '("a" "c") (scope-names ctx key))))))

(test compiles-the-readonly-filter-values-at-registration
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (filter (list :deny (list "a"))))
    (registered ctx (string-tool "a") (string-tool "b"))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx scope) filter)
    ;; A caller that mutates its own sequence afterwards cannot change the filter:
    ;; the values were compiled when the restriction was registered.
    (nconc (getf filter :deny) (list "b"))
    (is (equal '("b") (scope-names ctx key)))))

(test fails-loud-on-an-unscoped-call-an-empty-filter-and-names-it-does-not-inherit
  (let* ((ctx (mounted))
         (scope (mint-scope ctx (agent-key "a"))))
    (registered ctx (string-tool "real"))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "local"))
    (is (signalled-with "requires a scoped context"
                        (lambda () (tool-runtime-restrict (registry-of ctx) ctx
                                                          (list :deny (list "real"))))))
    (is (signalled-with "no-op"
                        (lambda () (tool-runtime-restrict (registry-of ctx) (scope-ctx scope)
                                                          '()))))
    ;; A scope's own registration is exempt from its own filter, so naming it is a
    ;; caller error rather than a silent no-op.
    (is (signalled-with "unknown global tool \"local\""
                        (lambda () (tool-runtime-restrict (registry-of ctx) (scope-ctx scope)
                                                          (list :allow (list "local"))))))
    (is (signalled-with "known global tools: real"
                        (lambda () (tool-runtime-restrict (registry-of ctx) (scope-ctx scope)
                                                          (list :allow (list "reall"))))))
    (is (signalled-with "unknown global tools \"ghost\", \"wraith\""
                        (lambda () (tool-runtime-restrict (registry-of ctx) (scope-ctx scope)
                                                          (list :deny (list "ghost" "wraith"))))))
    (let* ((empty (mounted))
           (empty-scope (mint-scope empty (agent-key "empty"))))
      (is (signalled-with "known global tools: (none)"
                          (lambda () (tool-runtime-restrict (registry-of empty)
                                                            (scope-ctx empty-scope)
                                                            (list :deny (list "ghost")))))))))

;;; ---------------------------------------------------------------------------
;;; restrict() over an inherited scope layer
;;; ---------------------------------------------------------------------------

(test filters-tools-the-child-inherits-from-an-ancestor-scope-not-only-global-ones
  ;; The shape every preset deployment has: no model-facing row in the global
  ;; layer, all of them contributed by an ancestor scope the child joined.
  (let* ((ctx (mounted))
         (parent-key (agent-key "parent"))
         (parent (mint-scope ctx parent-key))
         (child-key (agent-key "child"))
         (child (mint-child-scope ctx child-key parent-key)))
    (tool-runtime-register (registry-of ctx) (scope-ctx parent) (string-tool "bash"))
    (tool-runtime-register (registry-of ctx) (scope-ctx parent) (string-tool "read"))
    (is (equal '("bash" "read") (scope-names ctx child-key)))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx child) (list :deny (list "bash")))
    (is (equal '("read") (scope-names ctx child-key)))
    (is (equal "Error: unknown tool \"bash\"" (ran ctx "bash" :agent child-key)))
    ;; The ancestor keeps its whole surface: a child's filter is its own.
    (is (equal '("bash" "read") (scope-names ctx parent-key)))))

(test keeps-the-childs-own-registrations-outside-its-own-filter
  ;; The delegation runtime registers a child's reporting and structured-output
  ;; tools into the child's own layer; an `allow' naming only the capabilities the
  ;; child may use must not strip them.
  (let* ((ctx (mounted))
         (parent-key (agent-key "parent"))
         (parent (mint-scope ctx parent-key))
         (child-key (agent-key "child"))
         (child (mint-child-scope ctx child-key parent-key)))
    (tool-runtime-register (registry-of ctx) (scope-ctx parent) (string-tool "bash"))
    (tool-runtime-register (registry-of ctx) (scope-ctx parent) (string-tool "read"))
    (tool-runtime-register (registry-of ctx) (scope-ctx child) (string-tool "report"))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx child) (list :allow (list "read")))
    (is (equal '("read" "report") (scope-names ctx child-key)))
    (is (equal "ran:report" (ran ctx "report" :agent child-key)))))

(test lets-an-ancestors-restriction-reach-every-scope-nested-inside-it
  (let* ((ctx (mounted))
         (parent-key (agent-key "parent"))
         (parent (mint-scope ctx parent-key))
         (child-key (agent-key "child")))
    (mint-child-scope ctx child-key parent-key)
    (registered ctx (string-tool "web"))
    (tool-runtime-register (registry-of ctx) (scope-ctx parent) (string-tool "bash"))
    (tool-runtime-restrict (registry-of ctx) (scope-ctx parent) (list :deny (list "web")))
    (is (equal '("bash") (scope-names ctx child-key)))
    (is (equal '("bash") (scope-names ctx parent-key)))))

;;; ---------------------------------------------------------------------------
;;; Scoped dispatch
;;; ---------------------------------------------------------------------------

(test a-scoped-pre-execute-listener-gates-only-its-own-agent
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (other (agent-key "other"))
         (seen '()))
    (registered ctx (string-tool "t"))
    (context-on (scope-ctx scope) 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore next))
                  (push (agent-id (execution-agent exec)) seen)
                  (list :kind :deny :reason "scoped veto")))
    (is (equal "Error: scoped veto" (ran ctx "t" :agent key)))
    ;; A subject-less call is never routed to an agent-scoped listener.
    (is (equal "ran:t" (ran ctx "t" :agent other)))
    (is (equal "ran:t" (ran ctx "t")))
    (is (equal '("a") (reverse seen)))))

(test applies-scoped-guards-after-pre-execute-and-unwinds-each-registration
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (other (agent-key "other"))
         (body-calls 0))
    (registered ctx
                (string-tool "t"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran:t")))
    (let ((lift-first (tool-runtime-guard (registry-of ctx) (scope-ctx scope)
                                          (lambda (execution)
                                            (declare (ignore execution))
                                            "terminal policy"))))
      (tool-runtime-guard (registry-of ctx) (scope-ctx scope)
                          (lambda (execution)
                            (declare (ignore execution))
                            "terminal policy"))
      ;; Registered later and prepended outside every existing waterfall listener:
      ;; it can force the extensible pre decision to allow, but cannot bypass the
      ;; owner-level monotonic guard that runs after the waterfall.
      (context-on (scope-ctx scope) 'tools/pre-execute
                  (lambda (exec next)
                    (declare (ignore exec next))
                    (list :kind :allow))
                  :prepend t)
      (is (equal "Error: terminal policy" (ran ctx "t" :agent key)))
      (is (equal "ran:t" (ran ctx "t" :agent other)))
      (is (= 1 body-calls))
      (funcall lift-first)
      (is (equal "Error: terminal policy" (ran ctx "t" :agent key)))
      (scope-dispose scope)
      (is (equal "ran:t" (ran ctx "t" :agent key)))
      (is (= 2 body-calls)))))

(test composes-global-guards-monotonically-when-one-abstains-and-a-later-one-denies
  (let ((ctx (mounted))
        (body-calls 0))
    (registered ctx
                (string-tool "t"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran:t")))
    (tool-runtime-guard (registry-of ctx) ctx (lambda (execution) (declare (ignore execution)) nil))
    (tool-runtime-guard (registry-of ctx) ctx (lambda (execution) (declare (ignore execution)) "global denial"))
    (is (equal "Error: global denial" (ran ctx "t")))
    (is (= 0 body-calls))))

(test live-iterates-a-guard-registered-by-an-earlier-guard
  (let ((ctx (mounted))
        (calls '())
        (added nil))
    (registered ctx (string-tool "t"))
    (tool-runtime-guard
     (registry-of ctx) ctx
     (lambda (execution)
       (declare (ignore execution))
       (push "first" calls)
       (unless added
         (setf added t)
         (tool-runtime-guard (registry-of ctx) ctx
                             (lambda (execution)
                               (declare (ignore execution))
                               (push "late" calls)
                               "late denial")))
       nil))
    (is (equal "Error: late denial" (ran ctx "t")))
    (is (equal '("first" "late") (reverse calls)))))

(test defers-a-scoped-guard-that-replaces-the-last-guard-in-its-generation
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (calls '())
         (lift nil))
    (registered ctx (string-tool "t"))
    (tool-runtime-register (registry-of ctx) (scope-ctx scope) (string-tool "scope_sibling"))
    (setf lift
          (tool-runtime-guard
           (registry-of ctx) (scope-ctx scope)
           (lambda (execution)
             (declare (ignore execution))
             (push "first" calls)
             ;; The replacement lands while the reader is walking this very
             ;; generation, so it is reached from the NEXT call on.
             (funcall lift)
             (tool-runtime-guard (registry-of ctx) (scope-ctx scope)
                                 (lambda (execution)
                                   (declare (ignore execution))
                                   (push "replacement" calls)
                                   "replacement denial"))
             nil)))
    (is (equal "ran:t" (ran ctx "t" :agent key)))
    (is (equal '("first") (reverse calls)))
    (is (equal "Error: replacement denial" (ran ctx "t" :agent key)))
    (is (equal '("first" "replacement") (reverse calls)))))

(test shares-one-token-and-one-materialized-argument-value-across-the-pipeline
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (safe-calls 0)
         (danger-calls 0)
         (scoped-results 0)
         (tokens '())
         (safe-arguments nil))
    (registered ctx
                (string-tool "safe"
                             :execute (lambda (args exec)
                                        (declare (ignore exec))
                                        (incf safe-calls)
                                        (setf safe-arguments args)
                                        "safe"))
                (string-tool "danger"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf danger-calls)
                                        "danger")))
    (tool-runtime-guard (registry-of ctx) (scope-ctx scope)
                        (lambda (execution)
                          (if (equal "danger" (execution-name execution)) "danger denied" nil)))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (push (execution-token exec) tokens)
                  (funcall next)))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (push (execution-token exec) tokens)
                  (funcall next)))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (push (execution-token exec) tokens)
                  (funcall next)))
    (context-on (scope-ctx scope) 'tools/result
                (lambda (exec result)
                  (declare (ignore exec result))
                  (incf scoped-results)))
    (is (equal "Error: danger denied" (ran ctx "danger" :agent key)))
    (let* ((caller-arguments (list "source" t))
           (safe (tool-runtime-execute (registry-of ctx)
                                       (list :call-id "safe-call" :name "safe"
                                             :arguments caller-arguments :signal (tool-signal)
                                             :agent key))))
      (is (equal "safe" (text-of safe)))
      ;; The registry materializes its own copy: the caller's value is neither
      ;; handed on nor changed.
      (is (not (eq caller-arguments safe-arguments)))
      (is (equal (list "source" t) caller-arguments))
      (is (equal (list "source" t) safe-arguments))
      (is (equal '(1 0 2) (list safe-calls danger-calls scoped-results)))
      ;; One token for danger and one shared by every phase of safe.
      (is (= 2 (length (remove-duplicates tokens :test #'eq)))))))

(test normalizes-non-lossless-arguments-and-still-publishes-one-scoped-outcome
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (policy-calls 0)
         (body-calls 0)
         (scoped-observed 0)
         (global-observed 0))
    (registered ctx
                (string-tool "t"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran:t")))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec))
                  (incf policy-calls)
                  (funcall next)))
    (context-on (scope-ctx scope) 'tools/result
                (lambda (exec result)
                  (declare (ignore exec))
                  (incf scoped-observed)
                  (is (getf result :is-error))))
    (context-on ctx 'tools/result
                (lambda (exec result)
                  (declare (ignore exec result))
                  (incf global-observed)))
    (let ((result (call ctx "t" :arguments (list "invalid" (lambda () nil)) :agent key)))
      (is (getf result :is-error))
      (is (contains "losslessly JSON-serializable" (text-of result))))
    ;; Neither the policy stage nor the body ran, and every observer heard exactly
    ;; one outcome — the scoped one included.
    (is (equal '(0 0 1 1) (list policy-calls body-calls scoped-observed global-observed)))))

(test contains-a-tools-result-observer-failure-without-failing-the-call
  (let* ((ctx (mounted))
         (key (agent-key "a"))
         (scope (mint-scope ctx key))
         (seen '()))
    (registered ctx (string-tool "t"))
    (context-on ctx 'tools/result
                (lambda (exec result)
                  (declare (ignore exec))
                  (push (getf result :is-error) seen)))
    (context-on (scope-ctx scope) 'tools/result
                (lambda (exec result)
                  (declare (ignore exec))
                  (push (getf result :is-error) seen)))
    (context-on ctx 'tools/result
                (lambda (exec result)
                  (declare (ignore exec result))
                  (error "observer exploded")))
    (let ((result (call ctx "t" :agent key)))
      ;; The call's outcome is untouched by the failing observer, and every other
      ;; observer still heard it.
      (is (not (getf result :is-error)))
      (is (equal '(nil nil) (reverse seen))))))
