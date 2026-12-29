;;;; system-prompt.lisp --- the registry, its built-ins, and the renderers
;;;;
;;;; Port of tests/system-prompt.spec.ts.  The original is one `describe' block of
;;;; fifty-one cases (three of them parameterized); the same cases are here, in the
;;;; same order.

(in-package #:eikonal.harness.native.system-prompt/tests)

(in-suite system-prompt-suite)

;;; ---------------------------------------------------------------------------
;;; Placements
;;; ---------------------------------------------------------------------------

(test keeps-repository-section-placements-unique-integral-and-at-least-ten-apart
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore ctx))
    (let ((orders (mapcar (lambda (placement)
                            (system-prompt-get-section-order registry placement))
                          +section-order-names+)))
      (is (every #'integerp orders))
      (is (= (length orders) (length (remove-duplicates orders))))
      (let ((sorted (sort (copy-list orders) #'<)))
        (is (loop for (left right) on sorted
                  while right
                  always (>= (- right left) 10)))))))

(test keeps-reusable-instructions-identical-across-local-environments
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "Model {{model}}."
                                                   :persona-suffix "In {{cwd}} on {{platform}}."))
    (let ((environment (list :model "model-a" :cwd "/alice/project" :platform "darwin"
                             :source "/alice/dsh" :url "http://127.0.0.1:3080")))
      (add-variable ctx "model" (lambda (context)
                                  (declare (ignore context))
                                  (getf environment :model)))
      (add-variable ctx "cwd" (lambda (context)
                                (declare (ignore context))
                                (getf environment :cwd)))
      (add-variable ctx "platform" (lambda (context)
                                     (declare (ignore context))
                                     (getf environment :platform)))
      ;; Registered in reverse: the render order comes from the placements.
      (dolist (placement (reverse +reusable-section-orders+))
        (add-section ctx (list :name (order-name placement)
                               :order (system-prompt-get-section-order registry placement)
                               :text (order-name placement))))
      (add-section ctx (list :name "source"
                             :order (system-prompt-get-section-order registry :harness-source)
                             :text (lambda (context)
                                     (declare (ignore context))
                                     (getf environment :source))))
      (add-section ctx (list :name "web"
                             :order (system-prompt-get-section-order registry :web-surface)
                             :text (lambda (context)
                                     (declare (ignore context))
                                     (getf environment :url))))
      (let ((reusable (mapcar #'order-name +reusable-section-orders+)))
        (is (string= (apply #'joined
                            (append (list +identity+ "Model model-a.")
                                    reusable
                                    (list "/alice/dsh" "http://127.0.0.1:3080"
                                          "In /alice/project on darwin.")))
                     (render-prompt (assembled ctx))))
        (setf environment (list :model "model-a" :cwd "C:/bob/project" :platform "win32"
                                :source "C:/bob/dsh" :url "http://127.0.0.1:4080"))
        (let ((second (render-prompt (assembled ctx))))
          (is (string= (apply #'joined
                              (append (list +identity+ "Model model-a.")
                                      reusable
                                      (list "C:/bob/dsh" "http://127.0.0.1:4080"
                                            "In C:/bob/project on win32.")))
                       second))
          (setf (getf environment :model) "model-b")
          (is (string= (substitute-string second "Model model-a." "Model model-b.")
                       (render-prompt (assembled ctx)))))))))

(test keeps-repository-context-placements-unique-and-integral
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore ctx))
    (let ((orders (mapcar (lambda (placement)
                            (system-prompt-get-context-order registry placement))
                          +context-order-names+)))
      (is (every #'integerp orders))
      (is (= (length orders) (length (remove-duplicates orders)))))))

;;; ---------------------------------------------------------------------------
;;; Built-in sections
;;; ---------------------------------------------------------------------------

(test renders-the-environment-after-guidance-and-reports-its-strict-interpolation-errors
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "Model {{model}}."
                                                   :persona-suffix "Workspace {{cwd}}."))
    (declare (ignore registry))
    (add-variable ctx "model" (lambda (context) (declare (ignore context)) "m"))
    (add-section ctx (list :name "guidance" :order 100 :text "Use tools."))
    (let ((unresolved (assembled ctx)))
      (is (signalled-with
           "unknown prompt variable \"{{cwd}}\" in section \"deployment:persona-suffix\""
           (lambda () (render-prompt unresolved)))))
    (add-variable ctx "cwd" (lambda (context) (declare (ignore context)) "/work"))
    (is (string= (joined +identity+ "Model m." "Use tools." "Workspace /work.")
                 (render-prompt (assembled ctx))))))

(test registers-the-harness-identity-and-the-configured-deployment-persona
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "You are DeepSeek Harness."))
    (declare (ignore registry))
    (let ((assembly (assembled ctx)))
      (is (equal +built-in+ (section-names assembly)))
      (is (string= (joined +identity+ "You are DeepSeek Harness.")
                   (render-prompt assembly))))
    ;; The names are reserved by the plugin — one owner per section.
    (is (signalled-with
         "prompt section \"deployment:persona-prefix\" is already registered"
         (lambda () (add-section ctx (list :name +persona-prefix-section+
                                           :order 0 :text "imposter")))))))

(test renders-no-persona-section-for-a-persona-less-deployment
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (is (string= +identity+ (render-prompt (assembled ctx))))))

(test can-omit-the-harness-identity-for-a-deployment-that-owns-the-complete-persona
  (multiple-value-bind (ctx registry)
      (mount (list :include-harness-identity nil
                   :persona-prefix "You are a helpful software engineer assistant."))
    (declare (ignore registry))
    (let ((assembly (assembled ctx)))
      (is (equal (list +persona-prefix-section+ +persona-suffix-section+)
                 (section-names assembly)))
      (is (string= "You are a helpful software engineer assistant."
                   (render-prompt assembly))))))

(test can-suppress-runtime-context-without-evaluating-providers-or-accepting-waterfall-additions
  (multiple-value-bind (ctx registry) (mount (list :include-runtime-context nil))
    (declare (ignore registry))
    (let ((calls (list 0)))
      (add-context ctx (list :name "policy" :order 0
                             :text (lambda (context)
                                     (declare (ignore context))
                                     (format nil "policy ~d" (incf (car calls))))))
      (context-on ctx 'system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore context))
                    (vector-push-extend (list :name "late" :text "late context")
                                        (getf assembly :contexts))
                    (funcall next)))
      (let ((assembly (assembled ctx)))
        (is (null (context-records assembly)))
        (is (eql 0 (car calls)))))))

(test tolerates-a-direct-construction-with-an-empty-configuration
  ;; The tree's plugin channel validates the config first; a direct construction
  ;; is the path the constructor's own fallbacks serve.  The native instance is
  ;; activated in place because it provides itself only through the adapter.
  (let* ((ctx (make-context))
         (registry (make-system-prompt
                    :context ctx
                    :configuration (make-system-prompt-config '()))))
    (eikonal.harness.native.service:activate registry)
    (is (string= +identity+
                 (render-prompt (system-prompt-assemble registry ctx))))))

;;; ---------------------------------------------------------------------------
;;; Assembly
;;; ---------------------------------------------------------------------------

(test assembles-sections-in-order-with-context-resolved-text-and-collected-tools
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "You are DeepSeek Harness."))
    (declare (ignore registry))
    (add-section ctx (list :name "cwd" :order 20
                           :text (lambda (context) (declare (ignore context)) "cwd: /tmp")))
    (add-section ctx (list :name "rules" :order 10 :text "Be precise."))
    (add-context ctx (list :name "later" :order 20
                           :text (lambda (context) (declare (ignore context)) "context 2")))
    (add-context ctx (list :name "earlier" :order 10 :text "context 1"))
    (add-tools ctx (tool-provider (tool "echo" "echo back")))
    (let ((assembly (assembled ctx)))
      (is (equal (list "harness:identity" "deployment:persona-prefix" "rules" "cwd"
                       "deployment:persona-suffix")
                 (section-names assembly)))
      (is (equal (list +identity+ "You are DeepSeek Harness." "Be precise." "cwd: /tmp" "")
                 (section-texts assembly)))
      (is (same (list (list :name "earlier" :text "context 1")
                      (list :name "later" :text "context 2"))
                (context-records assembly)))
      (is (same (list (tool "echo" "echo back")) (tool-records assembly)))
      (is (null (getf assembly :variables)))
      (is (string= (joined +identity+ "You are DeepSeek Harness." "Be precise." "cwd: /tmp")
                   (render-prompt assembly)))
      (is (string= (concatenate 'string +snapshot-prefix+ "context 1" (string #\Newline)
                                (string #\Newline) "context 2")
                   (render-context-snapshot assembly))))))

(test breaks-equal-section-orders-by-code-unit-name-regardless-of-registration-order
  (dolist (names '(("äther" "zeta") ("zeta" "äther")))
    (multiple-value-bind (ctx registry) (mount)
      (declare (ignore registry))
      (dolist (name names)
        (add-section ctx (list :name name :order 10 :text name)))
      (is (equal '("zeta" "äther")
                 (mapcar (lambda (section) (getf section :name))
                         (contributed (assembled ctx))))))))

(test resolves-section-text-providers-against-the-assemble-context-at-each-assemble-call
  ;; The context is how per-agent sections work; this case stays agent-agnostic and
  ;; smuggles a marker through a plain field.
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((calls (list 0)))
      (add-section ctx (list :name "dynamic" :order 0
                             :text (lambda (context)
                                     (format nil "call ~d for ~a"
                                             (incf (car calls))
                                             (or (getf context :who) "nobody")))))
      (is (string= "call 1 for alice"
                   (getf (first (contributed (assembled ctx (list :who "alice")))) :text)))
      (is (string= "call 2 for nobody"
                   (getf (first (contributed (assembled ctx))) :text))))))

(test removes-contributions-when-the-contributing-fiber-is-disposed
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((fiber (context-inject
                  ctx (list +system-prompt-service-name+)
                  (lambda (inner config)
                    (declare (ignore config))
                    (add-section inner (list :name "scoped" :order 0 :text "scoped section"))
                    (add-context inner (list :name "scoped-context" :order 0
                                             :text "scoped context"))
                    (add-tools inner (tool-provider (tool "scoped-tool" "")))
                    (add-variable inner "scoped_var"
                                  (lambda (context) (declare (ignore context)) "v"))))))
      (let ((before (assembled ctx)))
        (is (= 1 (length (contributed before))))
        (is (= 1 (length (context-records before))))
        (is (equal '("scoped_var") (variable-names before))))
      (fiber-dispose fiber)
      (let ((assembly (assembled ctx)))
        (is (null (contributed assembly)))
        (is (null (context-records assembly)))
        ;; The built-ins belong to the service fiber, so they survive the
        ;; plugin's disposal.
        (is (equal +built-in+ (section-names assembly)))
        (is (null (tool-records assembly)))
        (is (null (getf assembly :variables)))))))

;;; ---------------------------------------------------------------------------
;;; Registration failures
;;; ---------------------------------------------------------------------------

(test rejects-a-duplicate-section-name
  ;; A double-loaded plugin must fail rather than double its text.
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "dup" :order 0 :text "first"))
    (is (signalled-with "prompt section \"dup\" is already registered"
                        (lambda () (add-section ctx (list :name "dup" :order 1 :text "second")))))
    ;; The failed registration leaked nothing; the original stays intact.
    (is (equal '("first")
               (mapcar (lambda (section) (getf section :text)) (contributed (assembled ctx)))))))

(test rejects-a-non-finite-section-order
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (is (signalled-with "order must be a finite number"
                        (lambda () (add-section ctx (list :name "bad-order"
                                                          :order +non-finite+ :text "x")))))
    (is (null (contributed (assembled ctx))))))

(test rejects-duplicate-and-non-finite-context-registrations-without-leaking
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-context ctx (list :name "policy" :order 1 :text "first"))
    (is (signalled-with "prompt context \"policy\" is already registered"
                        (lambda () (add-context ctx (list :name "policy" :order 2 :text "second")))))
    (is (signalled-with "prompt context \"bad\" order must be a finite number"
                        (lambda () (add-context ctx (list :name "bad"
                                                          :order +non-finite+ :text "x")))))
    (is (same (list (list :name "policy" :text "first"))
              (context-records (assembled ctx))))))

(test rolls-back-a-section-when-a-system-prompt-change-listener-throws
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    ;; Throw on the first emit only: the rollback path itself emits
    ;; `system-prompt/change', so a multi-shot guard would fire on rollback too.
    (let ((threw nil))
      (let ((off (context-on ctx 'system-prompt/change
                             (lambda ()
                               (unless threw
                                 (setf threw t)
                                 (error "boom change listener"))))))
        (is (signalled-with "boom change listener"
                            (lambda () (add-section ctx (list :name "p" :order 0
                                                              :text "persona")))))
        (is (null (contributed (assembled ctx))))
        (funcall off)
        (add-section ctx (list :name "p" :order 0 :text "persona"))
        (is (equal '("p")
                   (mapcar (lambda (section) (getf section :name))
                           (contributed (assembled ctx)))))))))

(test rolls-back-a-tool-provider-when-a-system-prompt-change-listener-throws
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((threw nil))
      (let ((off (context-on ctx 'system-prompt/change
                             (lambda ()
                               (unless threw
                                 (setf threw t)
                                 (error "boom change listener"))))))
        (is (signalled-with "boom change listener"
                            (lambda () (add-tools ctx (tool-provider (tool "t" ""))))))
        (is (null (tool-records (assembled ctx))))
        (funcall off)
        (add-tools ctx (tool-provider (tool "t" "")))
        (is (equal '("t") (tool-names (assembled ctx))))))))

(test snapshots-tool-provider-membership-before-evaluating-an-assembly
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((added nil))
      (add-tools ctx (lambda (context)
                       (declare (ignore context))
                       (unless added
                         (setf added t)
                         (add-tools ctx (tool-provider (tool "late" ""))))
                       (list :schemas (vector (tool "first" "")))))
      (is (equal '("first") (tool-names (assembled ctx))))
      (is (equal '("first" "late") (tool-names (assembled ctx)))))))

(test rolls-back-a-variable-when-a-system-prompt-change-listener-throws
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((threw nil))
      (let ((off (context-on ctx 'system-prompt/change
                             (lambda ()
                               (unless threw
                                 (setf threw t)
                                 (error "boom change listener"))))))
        (is (signalled-with "boom change listener"
                            (lambda () (add-variable ctx "v"
                                                     (lambda (context)
                                                       (declare (ignore context))
                                                       "x")))))
        (is (null (getf (assembled ctx) :variables)))
        (funcall off)
        (add-variable ctx "v" (lambda (context) (declare (ignore context)) "x"))
        (is (equal '("v") (variable-names (assembled ctx))))))))

;;; ---------------------------------------------------------------------------
;;; The assembly waterfall
;;; ---------------------------------------------------------------------------

(test composes-multiple-system-prompt-assemble-waterfall-listeners-in-order-with-the-context
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "base" :order 10 :text "base"))
    (let ((contexts '())
          (seen '()))
      ;; Listener A appends a section, then delegates.
      (context-on ctx 'system-prompt/assemble
                  (lambda (assembly context next)
                    (push context contexts)
                    (vector-push-extend (list :name "from-a" :text "a")
                                        (getf assembly :sections))
                    (funcall next)))
      ;; Listener B, registered later, runs after A and sees A's contribution.
      (context-on ctx 'system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore context))
                    (push (section-names assembly) seen)
                    (funcall next)))
      (let* ((passed (list :who "alice"))
             (assembly (assembled ctx passed)))
        (is (equal (list (list "harness:identity" "deployment:persona-prefix" "base"
                               "deployment:persona-suffix" "from-a"))
                   seen))
        (is (equal (first seen) (section-names assembly)))
        (is (eq passed (first contexts)))))))

(test lets-a-waterfall-listener-short-circuit-by-not-calling-next
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "real" :order 0 :text "real"))
    (context-on ctx 'system-prompt/assemble
                (lambda (assembly context next)
                  (declare (ignore assembly context next))
                  (list :sections (vector) :contexts (vector)
                        :tools (vector) :variables '())))
    (is (null (section-records (assembled ctx))))))

(test restores-one-complete-section-after-the-assembly-waterfall
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "complete" :order 10 :text "Exact prompt." :complete t))
    (add-section ctx (list :name "extra" :order 20 :text "extra"))
    (context-on ctx 'system-prompt/assemble
                (lambda (assembly context next)
                  (declare (ignore context))
                  (let ((complete (find "complete" (getf assembly :sections)
                                        :key (lambda (section) (getf section :name))
                                        :test #'equal)))
                    (unless complete (error "complete section missing before waterfall"))
                    (setf (getf complete :text) "mutated")
                    (vector-push-extend (list :name "late" :text "late")
                                        (getf assembly :sections))
                    (funcall next)))
                :prepend t)
    (is (same (list (list :name "complete" :text "Exact prompt."))
              (section-records (assembled ctx))))))

(test rejects-multiple-effective-complete-sections
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "first" :order 10 :text "first" :complete t))
    (add-section ctx (list :name "second" :order 20 :text "second" :complete t))
    (is (signalled-with "multiple complete prompt sections are active: \"first\", \"second\""
                        (lambda () (assembled ctx))))))

(test assembles-snapshots-so-one-step-mutations-do-not-leak-into-future-assemblies
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "base" :order 10 :text "base"))
    (add-tools ctx (tool-provider
                    (list :name "t" :description "tool"
                          :parameters (list :type :object :properties +empty-object+))))
    (let ((first (assembled ctx)))
      (setf (getf (first (section-records first)) :name) "mutated")
      (setf (getf (first (section-records first)) :text) "mutated")
      (vector-push-extend (list :name "mutated" :text "mutated") (getf first :contexts))
      (setf (getf (first (tool-records first)) :description) "mutated")
      (setf (getf (getf (first (tool-records first)) :parameters) :properties)
            (list :leak (list :type "string"))))
    (let ((second (assembled ctx)))
      (is (equal (list "harness:identity" "deployment:persona-prefix" "base"
                       "deployment:persona-suffix")
                 (section-names second)))
      (is (string= +identity+ (first (section-texts second))))
      (is (null (context-records second)))
      (is (same (list (list :name "t" :description "tool"
                            :parameters (list :type :object :properties +empty-object+)))
                (tool-records second))))))

;;; ---------------------------------------------------------------------------
;;; Rendering
;;; ---------------------------------------------------------------------------

(test filters-out-empty-section-text-from-render-prompt
  (is (string= "content"
               (render-prompt (list :sections (vector (list :name "empty" :text "")
                                                      (list :name "real" :text "content"))
                                    :contexts (vector) :tools (vector) :variables '())))))

(test filters-empty-context-interpolates-variables-and-returns-empty-without-active-context
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-context ctx (list :name "empty" :order 0 :text ""))
    (is (string= "" (render-context-snapshot (assembled ctx))))
    (add-variable ctx "mode" (lambda (context) (declare (ignore context)) "read-only"))
    (add-context ctx (list :name "policy" :order 1 :text "Mode: {{mode}}."))
    (is (string= (concatenate 'string +snapshot-prefix+ "Mode: read-only.")
                 (render-context-snapshot (assembled ctx))))))

(test attributes-context-interpolation-failures-to-the-contributing-context
  (is (signalled-with
       "unknown prompt variable \"{{missing}}\" in context \"policy\"; registered variables: (none)"
       (lambda ()
         (render-context-snapshot
          (list :sections (vector)
                :contexts (vector (list :name "policy" :text "Mode: {{missing}}."))
                :tools (vector) :variables '()))))))

;;; ---------------------------------------------------------------------------
;;; Change notification and disposal
;;; ---------------------------------------------------------------------------

(test emits-system-prompt-change-when-a-tool-provider-is-registered-and-disposed
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((changes 0))
      (context-on ctx 'system-prompt/change (lambda () (incf changes)))
      (let ((dispose (add-tools ctx (tool-provider))))
        (is (eql 1 changes))
        (funcall dispose)
        (is (eql 2 changes))))))

(test emits-system-prompt-change-when-a-context-is-registered-and-disposed
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((changes 0))
      (context-on ctx 'system-prompt/change (lambda () (incf changes)))
      (let ((dispose (add-context ctx (list :name "policy" :order 0 :text "current"))))
        (is (eql 1 changes))
        (funcall dispose)
        (is (eql 2 changes))))))

(test cleans-up-tool-providers-on-fiber-dispose
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((fiber (context-inject ctx (list +system-prompt-service-name+)
                                 (lambda (inner config)
                                   (declare (ignore config))
                                   (add-tools inner (tool-provider (tool "fiber-tool" "")))))))
      (is (= 1 (length (tool-records (assembled ctx)))))
      (fiber-dispose fiber)
      (is (null (tool-records (assembled ctx)))))))

(test removes-section-when-returned-disposer-is-called-directly
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((dispose (add-section ctx (list :name "direct" :order 0 :text "direct section"))))
      (is (= 1 (length (contributed (assembled ctx)))))
      (funcall dispose)
      (is (null (contributed (assembled ctx)))))))

(test removes-tool-provider-when-returned-disposer-is-called-directly
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((dispose (add-tools ctx (tool-provider (tool "direct-tool" "")))))
      (is (= 1 (length (tool-records (assembled ctx)))))
      (funcall dispose)
      (is (null (tool-records (assembled ctx)))))))

;;; ---------------------------------------------------------------------------
;;; Prompt variables
;;; ---------------------------------------------------------------------------

(test resolves-each-variable-against-the-assemble-context-and-emits-change-on-register-unregister
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((changes 0))
      (context-on ctx 'system-prompt/change (lambda () (incf changes)))
      (let ((dispose (add-variable ctx "who" (lambda (context) (getf context :who)))))
        (is (eql 1 changes))
        (is (string= "alice" (variable-value (assembled ctx (list :who "alice")) "who")))
        ;; A provider answering NIL records "registered but no value here", which
        ;; is the key's presence rather than its value.
        (is (member :who (getf (assembled ctx) :variables)))
        (is (null (variable-value (assembled ctx) "who")))
        (funcall dispose)
        (is (eql 2 changes))
        (is (null (getf (assembled ctx) :variables)))))))

(test live-iterates-variables-registered-by-an-earlier-provider
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (let ((added nil))
      (add-variable ctx "first" (lambda (context)
                                  (declare (ignore context))
                                  (unless added
                                    (setf added t)
                                    (add-variable ctx "late"
                                                  (lambda (inner)
                                                    (declare (ignore inner))
                                                    "second value")))
                                  "first value"))
      (let ((assembly (assembled ctx)))
        (is (equal '("first" "late") (variable-names assembly)))
        (is (string= "first value" (variable-value assembly "first")))
        (is (string= "second value" (variable-value assembly "late")))))))

(test rejects-a-duplicate-variable-name-and-an-unreferenceable-name
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-variable ctx "model" (lambda (context) (declare (ignore context)) "m1"))
    (is (signalled-with "prompt variable \"model\" is already registered"
                        (lambda () (add-variable ctx "model"
                                                 (lambda (context)
                                                   (declare (ignore context))
                                                   "m2")))))
    (is (signalled-with "invalid prompt variable name \"Not Valid\""
                        (lambda () (add-variable ctx "Not Valid"
                                                 (lambda (context)
                                                   (declare (ignore context))
                                                   "x")))))
    ;; Neither failed registration leaked.
    (let ((assembly (assembled ctx)))
      (is (equal '("model") (variable-names assembly)))
      (is (string= "m1" (variable-value assembly "model"))))))

(test interpolates-name-references-in-section-text-at-render-the-persona-included
  (multiple-value-bind (ctx registry) (mount (list :persona-prefix "You run on {{model}} in {{cwd}}."))
    (declare (ignore registry))
    (add-variable ctx "model" (lambda (context) (declare (ignore context)) "deepseek-v4"))
    (add-variable ctx "cwd" (lambda (context) (declare (ignore context)) "/work"))
    (is (string= (joined +identity+ "You run on deepseek-v4 in /work.")
                 (render-prompt (assembled ctx))))))

(test preserves-literal-section-text-with-every-complete-and-dynamic-combination
  (dolist (complete '(nil t))
    (dolist (dynamic '(nil t))
      (multiple-value-bind (ctx registry)
          (mount (list :include-harness-identity nil :persona-prefix "{{model}}"))
        (declare (ignore registry))
        (add-variable ctx "model" (lambda (context) (declare (ignore context)) "actual-model"))
        (let ((text "{{item}} {{model}} {{ model }} {{nested{{item}}}}"))
          (add-section ctx (list :name "literal" :order 1
                                 :text (if dynamic
                                           (lambda (context)
                                             (declare (ignore context))
                                             text)
                                           text)
                                 :interpolate nil
                                 :complete complete))
          (is (string= (if complete text (joined "actual-model" text))
                       (render-prompt (assembled ctx)))))))))

(test lets-a-waterfall-listener-add-or-override-variables-before-render
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "s" :order 0 :text "{{extra}}"))
    (context-on ctx 'system-prompt/assemble
                (lambda (assembly context next)
                  (declare (ignore context))
                  (setf (getf (getf assembly :variables) :extra) "from-waterfall")
                  (funcall next)))
    (is (string= (joined +identity+ "from-waterfall") (render-prompt (assembled ctx))))))

(test throws-on-a-reference-to-an-unregistered-variable-listing-what-exists
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "persona" :order 0 :text "on {{modle}}"))
    (add-variable ctx "model" (lambda (context) (declare (ignore context)) "m"))
    (is (signalled-with
         "unknown prompt variable \"{{modle}}\" in section \"persona\"; registered variables: model"
         (lambda () (render-prompt (assembled ctx)))))))

(test names-none-when-no-variables-are-registered-at-all
  (is (signalled-with
       "unknown prompt variable \"{{x}}\" in section \"s\"; registered variables: (none)"
       (lambda () (render-prompt (list :sections (vector (list :name "s" :text "{{x}}"))
                                       :contexts (vector) :tools (vector) :variables '()))))))

(test throws-when-a-referenced-variable-has-no-value-for-this-assembly
  (is (signalled-with
       "prompt variable \"{{cwd}}\" has no value for this assembly (section \"persona\")"
       (lambda () (render-prompt (list :sections (vector (list :name "persona" :text "in {{cwd}}"))
                                       :contexts (vector) :tools (vector)
                                       :variables (list :cwd nil)))))))

(test throws-on-a-malformed-complete-reference-e-g-inner-spaces
  (is (signalled-with
       "malformed prompt variable reference \"{{ model }}\" in section \"s\""
       (lambda () (render-prompt (list :sections (vector (list :name "s" :text "on {{ model }}"))
                                       :contexts (vector) :tools (vector)
                                       :variables (list :model "m")))))))

(test leaves-a-lone-open-brace-verbatim-only-when-no-close-follows-anywhere-after-it
  (is (string= "shell ${X:-{{fallback} stays"
               (render-prompt (list :sections (vector (list :name "s"
                                                            :text "shell ${X:-{{fallback} stays"))
                                    :contexts (vector) :tools (vector) :variables '())))))

(test throws-on-a-mangled-reference-with-a-close-still-following
  (dolist (text '("{{{model}}}" "x {{a{b}} y {{model}}"))
    (is (signalled-with
         "malformed prompt variable reference at"
         (lambda () (render-prompt (list :sections (vector (list :name "s" :text text))
                                         :contexts (vector) :tools (vector)
                                         :variables (list :model "m"))))))))

(test rejects-constructor-as-unknown
  ;; `in' would find `Object.prototype.constructor' upstream and splice function
  ;; source into the prompt; a plist has no prototype chain, so an unregistered
  ;; name is simply unknown — the same answer for a reason this port does not
  ;; have to defend against.
  (is (signalled-with
       "unknown prompt variable \"{{constructor}}\""
       (lambda () (render-prompt (list :sections (vector (list :name "s" :text "on {{constructor}}"))
                                       :contexts (vector) :tools (vector)
                                       :variables (list :model "m")))))))

(test a-variable-named-like-a-prototype-property-works-once-actually-registered
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-section ctx (list :name "s" :order 0 :text "{{constructor}}"))
    (add-variable ctx "constructor" (lambda (context) (declare (ignore context)) "own-value"))
    (is (string= (joined +identity+ "own-value") (render-prompt (assembled ctx))))))

(test never-re-scans-substituted-values
  (is (string= "v = literal {{sneaky}} inside!"
               (render-prompt (list :sections (vector (list :name "s" :text "v = {{model}}!"))
                                    :contexts (vector) :tools (vector)
                                    :variables (list :model "literal {{sneaky}} inside"))))))
