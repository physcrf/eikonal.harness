;;;; presentation.lisp --- the row that picks an agent's tool presentation
;;;;
;;;; One test per upstream `it' in `agent-tool-presentation.spec.ts'.  What the
;;;; row owes its caller: the choice reaches THIS agent and no other, it unwinds
;;;; with the row, and a code mode composed against a deployment with no PTC
;;;; runtime stops at mount — where a preset's activation audit can name it —
;;;; rather than at the first prompt assembly.

(in-package #:eikonal.harness.core.agent-tool-presentation/tests)

(in-suite presentation-suite)

(test declares-the-services-it-uses-without-holding-a-ptc-runtime-hostage
  ;; A `native' row must mount where no runtime is composed, so the wait is a
  ;; conditional inside the body rather than static metadata.
  (is (equal (list +tool-runtime-service-name+)
             (plugin-spec-inject (lookup-plugin 'tool-presentation)))))

(test gives-its-own-agent-ptc-mode-and-leaves-the-rest-native
  (let* ((ctx (host))
         (coded (mount-row ctx (list :mode :ptc) "coded"))
         (plain (mount-row ctx (list :mode :native) "plain"))
         (coded-agent (getf coded :agent))
         (plain-agent (getf plain :agent)))
    (is (equal (list +run-code-name+) (assembly-tool-names ctx coded-agent)))
    (is (contains "echo" (section-text ctx "tools:sdk" coded-agent)))
    (is (equal (list "echo") (assembly-tool-names ctx plain-agent)))))

(test refuses-the-retired-mixed-mode
  ;; 0.2.1 removed `both': a presentation is native or collapsed, so the row's
  ;; schema refuses the intermediate value at mount instead of rendering it.
  (let ((ctx (host)))
    (handler-case
        (progn (mount-row ctx (list :mode :both))
               (fail "the retired mode should have been refused"))
      (error (condition)
        (is (search "expected NATIVE | PTC" (princ-to-string condition)))))))

(test restores-the-deployment-default-when-the-agent-unloads
  (let* ((ctx (host))
         (mounted (mount-row ctx (list :mode :ptc)))
         (agent (getf mounted :agent)))
    (fiber-dispose (getf mounted :row))
    ;; HMR safety: the preset subtree is torn down with its agent, and the
    ;; presentation must go with it rather than outliving the composition.
    (is (equal (list "echo") (assembly-tool-names ctx agent)))
    (is (null (section-text ctx "tools:sdk" agent)))))

(test waits-for-a-ptc-runtime-the-deployment-does-not-compose
  (let* ((ctx (host :runtime nil))
         (mounted (mount-row ctx (list :mode :ptc) "pending")))
    ;; Pending, not applied: a preset rejects a mount holding a row that never
    ;; reached a usable state, naming this id — so the preset fails where the
    ;; operator can act, instead of at the first request.
    (is (null (provided-service (getf mounted :row) +ptc-runtime-service-name+)))
    (is (equal (list "echo") (assembly-tool-names ctx (getf mounted :agent))))))

(test applies-once-the-runtime-arrives
  (let* ((ctx (host :runtime nil))
         (mounted (mount-row ctx (list :mode :ptc))))
    (load-plugin ctx 'stub-presentation-runtime)
    (is (equal (list +run-code-name+)
               (assembly-tool-names ctx (getf mounted :agent))))))

(test requires-a-mode-rather-than-defaulting-one
  ;; An omitted value would mean the row was composed for nothing: a preset
  ;; without this row already gets the deployment default.  The schema reports
  ;; the missing field, and a mount that carries it is refused.
  (multiple-value-bind (output issues) (schemastery:schema-validate +config-schema+ '())
    (is (null output))
    (is (equal '("$.mode missing required value") (mapcar #'first issues))))
  (let ((ctx (host)))
    (is (signals-p (lambda () (load-plugin ctx 'tool-presentation '()))))))
