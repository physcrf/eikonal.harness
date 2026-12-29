;;;; settings.lisp --- the `agent-loop' settings section layered over the
;;;; composition entry
;;;;
;;;; One test per upstream `it' in `settings.spec.ts'.  The subject is the section
;;;; the plugin installs: the composition entry is the base layer, a stored section
;;;; is read live, and losing the provider falls back to the entry.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The provider is the suite's own MEMORY-SETTINGS
;;;;     The original writes an equivalent class inline.  This port's provider
;;;;     already exists in the plugin suite's fixtures, seeded from its own
;;;;     `:DOC' config, which loads empty here exactly as the original's `{}' does.
;;;;
;;;;   A namespace row is matched with STRING-EQUAL
;;;;     The original renders the row's namespace with `String(row.ns)' before
;;;;     comparing it to a literal.  A namespace is a string in this port, so the
;;;;     comparison is a string comparison directly; STRING-EQUAL keeps it total
;;;;     even if a future reader hands the row its key spelled as a symbol.
;;;;
;;;;   The trailing `ctx.fiber.dispose()' drains nothing
;;;;     It is kept so each case ends where the original's does, but a synchronous
;;;;     port has no pending work for it to await.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun boot (&optional (max-parallel-tool-calls 4))
  "The shared in-memory settings provider and the plugin over the six deployments.

Answers `(VALUES CTX SETTINGS-FIBER LOOP-FIBER)' so a case that detaches one of
the two fibers can do so.  The provider is mounted before the plugin, which is the
order the section needs: `settings' is the optional service the plugin injects, and
an injection resolves the moment its provider exists."
  (let ((ctx (make-context)))
    (multiple-value-bind (provider settings-fiber)
        (eikonal.harness.test-support.settings-testkit:mount-native-settings ctx)
      (declare (ignore provider))
      (mount-deployments ctx)
      (let ((loop-fiber (mount-native-agent-loop
                         ctx :configuration
                         (list :max-parallel-tool-calls max-parallel-tool-calls
                               :agents #()))))
        (values ctx settings-fiber loop-fiber)))))

(defun %settings-of (ctx)
  "CTX's settings provider."
  (context-get ctx 'settings))

(defun %describe-row (ctx ns)
  "The descriptor CTX's settings service holds for NS, or NIL."
  (find ns (settings-describe (%settings-of ctx))
        :key (lambda (row) (getf row :ns)) :test #'string-equal))

(defun %registered-namespace-p (ctx ns)
  "Whether CTX's settings service currently holds a registration for NS."
  (and (%describe-row ctx ns) t))

(defun %cap-of (ctx)
  "The parallelism cap the loop currently reports."
  (getf (agent-loop-config (loop-service ctx)) :max-parallel-tool-calls))

(defun %value-keys (row)
  "The keys ROW's resolved value states, in order."
  (loop for (key) on (getf row :value) by #'cddr collect key))

;;; ---------------------------------------------------------------------------
;;; Layering
;;; ---------------------------------------------------------------------------

(test layers-the-stored-parallel-cap-over-the-composition-entry
  (multiple-value-bind (ctx) (boot)
    (is (eql 4 (%cap-of ctx)))
    (settings-update (%settings-of ctx) +agent-loop-settings-namespace+
                     (list :max-parallel-tool-calls 1))
    (is (eql 1 (%cap-of ctx)))
    (fiber-dispose (context-fiber ctx))))

(test refuses-a-non-positive-cap-at-the-write
  (multiple-value-bind (ctx) (boot)
    (is (signals-p (lambda ()
                     (settings-update (%settings-of ctx)
                                      +agent-loop-settings-namespace+
                                      (list :max-parallel-tool-calls 0)))))
    ;; Nothing was stored, so the running scheduler keeps the entry it started on.
    (is (eql 4 (%cap-of ctx)))
    (fiber-dispose (context-fiber ctx))))

(test never-offers-the-composed-agents-array-to-the-settings-document
  (multiple-value-bind (ctx) (boot)
    ;; The schema is a strict subset of the plugin configuration: the agents array
    ;; is boot-time only, so the resolved value holds the settings fields and
    ;; nothing else (the cap and the dispatch timeout).
    (is (same '(:max-parallel-tool-calls :dispatch-timeout-seconds)
              (%value-keys (%describe-row ctx +agent-loop-settings-namespace+))))
    (fiber-dispose (context-fiber ctx))))

(test keeps-serving-the-composed-agents-array-to-its-own-consumers
  (multiple-value-bind (ctx) (boot)
    (settings-update (%settings-of ctx) +agent-loop-settings-namespace+
                     (list :max-parallel-tool-calls 2))
    ;; Reading the section live must not drop what the section never owned.
    (is (same #() (getf (agent-loop-config (loop-service ctx)) :agents)))
    (fiber-dispose (context-fiber ctx))))

;;; ---------------------------------------------------------------------------
;;; Losing the provider, and unloading the consumer
;;; ---------------------------------------------------------------------------

(test falls-back-to-the-composition-entry-when-the-settings-provider-detaches
  (multiple-value-bind (ctx settings-fiber) (boot)
    (settings-update (%settings-of ctx) +agent-loop-settings-namespace+
                     (list :max-parallel-tool-calls 1))
    (is (eql 1 (%cap-of ctx)))
    (fiber-dispose settings-fiber)
    ;; A consumer without a provider still runs on the entry it composed with.
    (is (eql 4 (%cap-of ctx)))
    (fiber-dispose (context-fiber ctx))))

(test releases-the-namespace-when-the-service-unloads
  (multiple-value-bind (ctx settings-fiber loop-fiber) (boot)
    (declare (ignore settings-fiber))
    (is (%registered-namespace-p ctx +agent-loop-settings-namespace+))
    (fiber-dispose loop-fiber)
    (is (not (%registered-namespace-p ctx +agent-loop-settings-namespace+)))
    (fiber-dispose (context-fiber ctx))))
(test reads-an-agent-loop-settings-object
  (let ((settings (make-agent-loop-settings
                   (list :max-parallel-tool-calls 3
                         :dispatch-timeout-seconds 1.5
                         :agents (vector (list :id "a"))))))
    (is (typep settings 'agent-loop-settings))
    (is (= 3 (agent-loop-settings-max-parallel-tool-calls settings)))
    (is (= 1.5 (agent-loop-settings-dispatch-timeout-seconds settings)))
    (is (= 1 (length (agent-loop-settings-agents settings))))
    ;; The defaults are the shipped cap, timeout, and empty agent list.
    (let ((default (make-agent-loop-settings '())))
      (is (= +default-max-parallel-tool-calls+
             (agent-loop-settings-max-parallel-tool-calls default)))
      (is (= 620 (agent-loop-settings-dispatch-timeout-seconds default)))
      (is (zerop (length (agent-loop-settings-agents default)))))))
