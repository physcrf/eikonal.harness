;;;; model-selection.lisp --- child route resolution and the durable policy cases
;;;;
;;;; Port of `model-selection.spec.ts' and `model-selection-state.spec.ts'.  The
;;;; subject is pure resolution over plists plus one projection fold, so the cases
;;;; call those functions directly; the only fixture they need is the stubbed LLM
;;;; resolver the preflight reaches through.

(in-package #:eikonal.harness.native.tool-subagent/tests)

(in-suite model-selection-suite)

;;; ---------------------------------------------------------------------------
;;; Route vocabulary
;;; ---------------------------------------------------------------------------

(test route-validation-refuses-malformed-and-repeated-routes
  ;; A route list that is not an array cannot be trusted at a durable boundary;
  ;; the port's arrays are vectors.
  (signals error (assert-allowed-model-routes (list (make-allowed-model-route "a" "b"))))
  (signals error (assert-allowed-model-routes (vector (list :provider "a"))))
  (signals error (assert-allowed-model-routes (vector (make-allowed-model-route "" "b"))))
  (signals error (assert-allowed-model-routes (vector (make-allowed-model-route "a" ""))))
  (signals error (assert-allowed-model-routes (vector (make-allowed-model-route "a" "b")
                                                      (make-allowed-model-route "a" "b"))))
  (let ((routes (vector (make-allowed-model-route "a" "b/c")
                        (make-allowed-model-route "a/b" "c"))))
    (is (eq routes (assert-allowed-model-routes routes)))
    ;; The separator is a NUL, so a provider and model pair cannot collide with
    ;; another pair by concatenation.
    (is (not (equal (model-route-key (aref routes 0))
                    (model-route-key (aref routes 1)))))))

(test the-delegation-request-asks-presence-not-truth
  (is (not (has-delegation-model-request '())))
  (is (not (has-delegation-model-request '(:max-tokens 7))))
  (is (has-delegation-model-request '(:provider "p")))
  (is (has-delegation-model-request (list :model nil)))
  (is (has-delegation-model-request '(:reasoning-effort "high"))))

;;; ---------------------------------------------------------------------------
;;; Merging the model's selection over the configured defaults
;;; ---------------------------------------------------------------------------

(test requested-options-answer-the-configured-defaults-when-nothing-is-asked
  (is (null (requested-agent-options '() nil '() nil)))
  (is (equal '(:model "m") (requested-agent-options '() '(:model "m") '() nil))))

(test requested-options-refuse-selection-when-the-definition-disables-it
  (signals error (requested-agent-options '() nil (list :provider "p") nil)))

(test requested-options-require-provider-and-model-together
  (signals error (requested-agent-options '() nil (list :provider "p") t))
  (signals error (requested-agent-options '() nil (list :model "m") t))
  ;; An empty value is stated and therefore refused, while the pair check reads
  ;; presence.
  (signals error (requested-agent-options '() nil (list :provider "" :model "m") t))
  (signals error (requested-agent-options '() nil (list :reasoning-effort "") t)))

(test requested-options-merge-the-route-and-clear-a-stale-effort
  ;; A route that moved without a stated effort must not keep an effort chosen
  ;; for the model it left.
  (is (equal '(:max-tokens 7 :provider "other" :model "other-model")
             (requested-agent-options '(:provider "parent" :model "parent-model")
                                      '(:max-tokens 7 :reasoning-effort "low")
                                      (list :provider "other" :model "other-model")
                                      t)))
  ;; An unchanged route keeps the configured effort, and a stated one wins.
  (is (equal '(:reasoning-effort "low" :provider "parent" :model "parent-model")
             (requested-agent-options '(:provider "parent" :model "parent-model")
                                      '(:reasoning-effort "low")
                                      (list :provider "parent" :model "parent-model")
                                      t)))
  (is (equal '(:reasoning-effort "high" :provider "parent" :model "parent-model")
             (requested-agent-options '(:provider "parent" :model "parent-model")
                                      '(:reasoning-effort "low")
                                      (list :provider "parent" :model "parent-model"
                                            :reasoning-effort "high")
                                      t)))
  ;; An effort-only request resolves against the inherited route.
  (is (equal '(:model "m" :reasoning-effort "high")
             (requested-agent-options '() '(:model "m") (list :reasoning-effort "high") t)))
  ;; The parent route is only the baseline for "did the route change"; nothing
  ;; configured means nothing to merge, so the parent's model is not carried.
  (is (equal '(:provider "other" :model "other-model")
             (requested-agent-options '(:model "parent-model") nil
                                      (list :provider "other" :model "other-model") t))))

(test configured-selection-is-what-needs-a-live-route
  (is (not (has-configured-llm-selection nil)))
  (is (not (has-configured-llm-selection '(:max-tokens 7))))
  (is (has-configured-llm-selection '(:provider "p")))
  (is (has-configured-llm-selection '(:model "m")))
  (is (has-configured-llm-selection '(:reasoning-effort "high"))))

;;; ---------------------------------------------------------------------------
;;; The Session's authority
;;; ---------------------------------------------------------------------------

(test the-session-authority-refuses-an-unauthorized-route
  (let ((policy (list :routes (vector (make-allowed-model-route "p" "m")))))
    ;; Inheritance is outside the policy: no model-facing choice occurred.
    (is (null (assert-allowed-model-selection policy '(:provider "p" :model "m") nil '())))
    ;; An explicit route the policy carries passes, and an effort-only request
    ;; resolves through the effective route.
    (is (null (assert-allowed-model-selection
               policy '() (list :provider "p" :model "m")
               (list :provider "p" :model "m"))))
    (is (null (assert-allowed-model-selection policy '(:provider "p" :model "m") nil
                                             (list :reasoning-effort "high"))))
    ;; Anything else is refused at the operation that creates the child.
    (signals error (assert-allowed-model-selection
                    policy '() (list :provider "p" :model "other")
                    (list :provider "p" :model "other")))
    (signals error (assert-allowed-model-selection
                    policy '() (list :provider "other" :model "m")
                    (list :provider "other" :model "m"))))
  ;; No policy is the fixed-route definition, where selection never reaches here.
  (is (null (assert-allowed-model-selection nil '() nil (list :provider "x" :model "y")))))

;;; ---------------------------------------------------------------------------
;;; The preflight
;;; ---------------------------------------------------------------------------

(test the-preflight-resolves-the-effective-route-through-its-adapter
  (with-tool-fixture (fixture)
    (let ((signal (make-abort-signal)))
      (preflight-child-llm-route (tool-fixture-ctx fixture)
                                 '(:provider "parent" :model "parent-model"
                                   :reasoning-effort "low")
                                 nil signal)
      (let ((call (first (tool-fixture-preflights fixture))))
        (is (equal '(:provider "parent" :model "parent-model" :reasoning-effort "low")
                   (first call)))
        (is (eq signal (second call))))
      ;; A changed route does not inherit the parent's effort...
      (preflight-child-llm-route (tool-fixture-ctx fixture)
                                 '(:provider "parent" :model "parent-model"
                                   :reasoning-effort "low")
                                 (list :provider "other" :model "other-model") nil)
      (is (equal '(:provider "other" :model "other-model")
                 (first (first (tool-fixture-preflights fixture)))))
      ;; ...unless the caller allows it, and an omitted parent effort is simply
      ;; absent.
      (preflight-child-llm-route (tool-fixture-ctx fixture)
                                 '(:provider "parent" :model "parent-model")
                                 nil nil)
      (is (equal '(:provider "parent" :model "parent-model")
                 (first (first (tool-fixture-preflights fixture)))))
      ;; A route that is not effective anywhere is refused before any adapter runs.
      (let ((before (length (tool-fixture-preflights fixture))))
        (signals error (preflight-child-llm-route (tool-fixture-ctx fixture) '() nil nil))
        (is (= before (length (tool-fixture-preflights fixture))))))))

;;; ---------------------------------------------------------------------------
;;; The durable policy
;;; ---------------------------------------------------------------------------

(defun policy-event (allowed-models)
  "One `subagent/model-selection-policy' event carrying ALLOWED-MODELS."
  (decode-event
   (list :type :subagent/model-selection-policy
         :data (list :allowed-models allowed-models))))

(test the-policy-fold-takes-the-first-authority-and-keeps-it
  (let* ((definition subagent-model-selection-projection-definition)
         (apply (projection-definition-apply definition))
         (init (funcall (projection-definition-init definition) '() 0))
         (routes (vector (make-allowed-model-route "p" "m"))))
    ;; An empty log means the fixed-route definition.
    (is (eq 'cl:null init))
    (let ((folded (funcall apply init (policy-event routes))))
      (is (eq routes folded))
      ;; A later event cannot widen or replace the authority a Session was built
      ;; under, and an unrelated event leaves the state alone.
      (is (eq folded (funcall apply folded
                              (policy-event (vector (make-allowed-model-route "other" "other"))))))
      (is (eq folded (funcall apply folded
                              (decode-event
                               (list :type :agent/inbox/spliced :data '()))))))))

(test the-policy-fold-refuses-a-policy-it-cannot-honour
  (let* ((definition subagent-model-selection-projection-definition)
         (apply (projection-definition-apply definition))
         (init (funcall (projection-definition-init definition) '() 0)))
    ;; A stated empty array means to authorize something, so reading it as the
    ;; fixed-route definition would silently drop the authority it was given.
    (signals error (funcall apply init (policy-event (vector))))
    (signals error (funcall apply init (policy-event (vector (make-allowed-model-route "a" "b")
                                                             (make-allowed-model-route "a" "b")))))
    (signals error (funcall apply init (policy-event (vector (make-allowed-model-route "" "b")))))
    (signals error (funcall apply init (policy-event (list (make-allowed-model-route "a" "b")))))))

(test the-recorded-policy-round-trips-through-the-session-log
  (with-tool-fixture (fixture)
    (let* ((ctx (tool-fixture-ctx fixture))
           (projections (host:context-get ctx +session-projections-service-name+))
           (session (session-create "policy-session"))
           (routes (vector (make-allowed-model-route "p" "m"))))
      (session-projection-registry-register projections ctx
                                            subagent-model-selection-projection-definition)
      (is (null (subagent-model-selection-policy projections session)))
      (record-subagent-model-selection projections session routes)
      (let ((read (subagent-model-selection-policy projections session)))
        (is (= 1 (length read)))
        (is (string= "p" (allowed-model-route-provider (aref read 0))))
        (is (string= "m" (allowed-model-route-model (aref read 0))))
        ;; The answer is detached: a caller cannot reach the projection's state.
        (setf (aref read 0) (make-allowed-model-route "mutated" "mutated"))
        (is (string= "p" (allowed-model-route-provider
                          (aref (subagent-model-selection-policy projections session) 0)))))
      ;; The first write is the authority; a later one appends nothing.
      (record-subagent-model-selection projections session
                                       (vector (make-allowed-model-route "other" "other")))
      (is (= 1 (length (subagent-model-selection-policy projections session))))
      (let ((event (aref (session-events session 0 nil :decode nil) (1- (length (session-events session 0 nil :decode nil))))))
        (is (eq :subagent/model-selection-policy (event-type event)))
        (is (= 1 (length (getf (event-data event) :allowed-models))))))))
