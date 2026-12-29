;;;; registry.lisp --- merging, layering, caching, refusal, and cancellation
;;;;
;;;; Ports the `SkillRegistry registry' and `SkillRegistry scoped layers' blocks
;;;; of the original's `skill.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The async race cases are re-entrancy cases
;;;;     The original gates a pending promise and settles a controller while the
;;;;     registry is awaiting.  A synchronous provider runs to completion inside
;;;;     the `list' or `get' it was given, so the same arms are reached from
;;;;     inside those calls: a provider fires the caller's signal itself, or
;;;;     invalidates or disposes its own registration before returning.
;;;;   Two arms from the original have no counterpart here
;;;;     'contains synchronous and asynchronous catalog observer failures' also
;;;;     proves an asynchronous rejection is contained; the port is synchronous,
;;;;     so only the throwing listener is exercised.  The mocked-`ctx.effect'
;;;;     arm of the first case spies on a framework method the port does not
;;;;     expose; its durable outcome — the factory's failure as the lifetime's
;;;;     reason — is asserted directly instead.
;;;;   A provider that answers NIL is read as "no discovery", not as a refusal
;;;;     The original distinguishes `undefined' (skip) from `null' (refuse), a
;;;;     distinction Common Lisp does not carry.  NIL is read the way
;;;;     `undefined' is read, so a provider that answers nothing contributes
;;;;     nothing rather than raising the malformed-output refusal.
;;;;   Neither non-boolean invocation arm is reachable
;;;;     The original reaches `non-boolean invocation.modelInvocable' and
;;;;     `invocation.userInvocable' through its untyped object literals.  A
;;;;     policy is a structure whose two members are booleans by construction,
;;;;     so those two cases are folded into the object-shaped arm.
;;;;   A hostile failure is a condition whose own report throws
;;;;     The original rejects with an object literal whose `toString' throws.
;;;;     A provider here fails by signalling, so the subject is a condition
;;;;     whose `:report' throws — the same unrenderable value, reached the way
;;;;     this port can reach one.

(in-package #:eikonal.harness.native.skill/tests)

(in-suite skill-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures the cases below share
;;; ---------------------------------------------------------------------------

(defvar *in-flight-calls* 0
  "How many discoveries the in-flight fixture has served in this test.")

(defun mismatched-provider-candidate ()
  "One candidate whose own provider name disagrees with its registration."
  (make-skill-candidate
   :name "wrong-provider" :description "Wrong provider"
   :invocation (make-skill-invocation-policy)
   :provider "different" :source "memory" :rank 1 :locator nil))

(defun malformed-candidate (name provider overrides)
  "A well-formed candidate with OVERRIDES applied.

The original builds its malformed values by spreading a partial object over a
literal; a skill record's members are read-only here, so the override is a plist
laid in FRONT of the well-formed one for the constructor to read first."
  (apply #'make-skill-candidate
         (append overrides
                 (list :name name
                       :description "Candidate"
                       :when-to-use "Use this candidate."
                       :invocation (make-skill-invocation-policy)
                       :provider provider
                       :source "test"
                       :rank 1
                       :locator "candidate"
                       :path "/skills/candidate/SKILL.md"))))

(defun malformed-definition (name provider overrides)
  "A well-formed definition with OVERRIDES applied, the same way."
  (apply #'make-skill-definition
         (append overrides
                 (list :name name
                       :description "Definition"
                       :when-to-use "Use this definition."
                       :invocation (make-skill-invocation-policy)
                       :provider provider
                       :source "test"
                       :content "Definition body."
                       :path "/skills/definition/SKILL.md"))))

(defclass %self-invalidating-provider (skill-provider)
  ((invalidate :initarg :invalidate :accessor %self-invalidating-provider-invalidate))
  (:documentation
   "A provider that invalidates the catalog on every discovery it serves.

Every read therefore races a revision this provider moved itself, which is how
the retry bound is reached and how the uncached result is observed."))

(defmethod skill-provider-list ((provider %self-invalidating-provider) options)
  (declare (ignore options))
  (incf *in-flight-calls*)
  (let ((attempt *in-flight-calls*))
    (funcall (skill-provider-control-invalidate
              (%self-invalidating-provider-invalidate provider)))
    (vector (make-skill-candidate
             :name "bounded-skill" :description (format nil "Attempt ~d" attempt)
             :invocation (make-skill-invocation-policy)
             :provider "self-invalidating" :source "memory" :rank 10 :locator nil))))

(defmethod skill-provider-get ((provider %self-invalidating-provider) candidate options)
  (declare (ignore provider candidate options))
  nil)

;;; ---------------------------------------------------------------------------
;;; Registration and merging
;;; ---------------------------------------------------------------------------

(test registers-providers-resolves-duplicates-first-wins-and-disposes-providers
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((provider (make-instance 'memory-provider
                                    :name "memory"
                                    :candidates (vector (memory-skill "z-skill" "Z skill" 20)
                                                        (memory-skill "a-skill" "A skill" 10)
                                                        (memory-skill "shadowed" "Lower priority" 20))))
           (dispose-memory (register-provider registry ctx provider))
           (override (static-provider
                      "override"
                      (vector (make-skill-candidate
                               :name "shadowed"
                               :description "Higher priority"
                               :invocation (make-skill-invocation-policy)
                               :provider "override"
                               :source "override"
                               :rank 5
                               :locator (list :content "Override body."))))))
      (register-provider registry ctx override)
      (is (equal '(("a-skill" "A skill" "memory")
                   ("shadowed" "Higher priority" "override")
                   ("z-skill" "Z skill" "memory"))
                 (listed-by registry
                            (lambda (skill)
                              (list (skill-summary-name skill)
                                    (skill-summary-description skill)
                                    (skill-summary-provider skill))))))
      (is (equal "Override body." (content-of registry "shadowed")))

      ;; A provider whose rank ties the winner's is resolved by registration
      ;; order, which is what the provider order is for.
      (register-provider registry ctx
                         (static-provider
                          "same-rank"
                          (vector (make-skill-candidate
                                   :name "same-rank-skill"
                                   :description "Same rank"
                                   :invocation (make-skill-invocation-policy)
                                   :provider "same-rank"
                                   :source "same-rank"
                                   :rank 10
                                   :locator (list :content "Same rank body.")))))
      (is (equal "same-rank"
                 (skill-summary-provider
                  (find "same-rank-skill" (skill-registry-list registry)
                        :key #'skill-summary-name :test #'equal))))

      ;; A second provider under one name in one layer is refused.
      (is (signalled-with
           "already registered"
           (lambda ()
             (register-provider registry ctx
                                (make-instance 'memory-provider
                                               :name "memory" :candidates (vector))))))

      ;; The runtime provider name is reserved, and the refusal aborts the
      ;; lifetime the factory was handed.
      (let ((rejected-signal nil))
        (is (signalled-with
             "reserved"
             (lambda ()
               (skill-registry-register-provider
                registry ctx
                (lambda (control)
                  (setf rejected-signal (skill-provider-control-signal control))
                  (static-provider "runtime" (vector)))))))
        (is (abort-signal-aborted-p rejected-signal)))

      ;; A factory that throws propagates, and its failure becomes the reason.
      (let* ((failure (make-condition 'skill-registration-error :message "factory failed"))
             (failed-signal nil)
             (seen (signals-condition
                    (lambda ()
                      (skill-registry-register-provider
                       registry ctx
                       (lambda (control)
                         (setf failed-signal (skill-provider-control-signal control))
                         (error failure)))))))
        (is (eq failure seen))
        (is (eq failure (abort-signal-reason failed-signal))))

      (funcall dispose-memory)
      (is (equal '("same-rank-skill" "shadowed") (listed-names registry))))))

(test a-failed-provider-registration-leaves-nothing-behind
  (multiple-value-bind (ctx registry) (mounted)
    (is (signalled-with
         "factory failed"
         (lambda ()
           (skill-registry-register-provider
            registry ctx
            (lambda (control)
              (declare (ignore control))
              (error (make-condition 'skill-registration-error
                                     :message "factory failed")))))))
    ;; The failed attempt installed no provider and claimed no name, so the
    ;; registry is still empty and the name it tried is still free.
    (is (zerop (length (skill-registry-list registry))))
    (register-provider registry ctx
                       (make-instance 'memory-provider
                                      :name "memory"
                                      :candidates (vector (memory-skill "after-skill" "After" 10))))
    (is (equal '("after-skill") (listed-names registry)))))

;;; ---------------------------------------------------------------------------
;;; The invocation policy
;;; ---------------------------------------------------------------------------

(test returns-an-invocation-neutral-catalog-and-resolves-model-and-user-policy-independently
  (multiple-value-bind (ctx registry) (mounted)
    (skill-registry-register registry ctx
                             (list :name "both" :description "both" :source "runtime"
                                   :content "both body."))
    (skill-registry-register registry ctx
                             (list :name "model-only" :description "model-only" :source "runtime"
                                   :invocation (make-skill-invocation-policy :user-invocable nil)
                                   :content "model-only body."))
    (skill-registry-register registry ctx
                             (list :name "user-only" :description "user-only" :source "runtime"
                                   :invocation (make-skill-invocation-policy :model-invocable nil)
                                   :content "user-only body."))
    (skill-registry-register registry ctx
                             (list :name "trusted-only" :description "trusted-only" :source "runtime"
                                   :invocation (make-skill-invocation-policy
                                                :model-invocable nil :user-invocable nil)
                                   :content "trusted-only body."))

    (is (equal '("both" "model-only" "trusted-only" "user-only") (listed-names registry)))
    (flet ((names-where (predicate)
             (loop for skill across (skill-registry-list registry)
                   when (funcall predicate skill)
                     collect (skill-summary-name skill))))
      (is (equal '("both" "model-only") (names-where #'skill-model-invocable-p)))
      (is (equal '("both" "user-only") (names-where #'skill-user-invocable-p))))
    (is (equal "trusted-only body." (content-of registry "trusted-only")))
    (is (skill-invocation-policy-model-invocable
         (skill-summary-invocation (skill-registry-get registry "both"))))
    (is (skill-invocation-policy-user-invocable
         (skill-summary-invocation (skill-registry-get registry "both"))))))

;;; ---------------------------------------------------------------------------
;;; Candidate and provider-output refusal
;;; ---------------------------------------------------------------------------

(test validates-parsed-candidate-fields
  (multiple-value-bind (ctx registry) (mounted)
    (register-provider registry ctx
                       (static-provider
                        "bad-candidate"
                        (vector (make-skill-candidate
                                 :name "bad-candidate"
                                 :description (list :value "object-description")
                                 :invocation (make-skill-invocation-policy)
                                 :provider "bad-candidate"
                                 :source "memory"
                                 :rank 1
                                 :locator nil))))
    (is (signalled-with "non-string description"
                        (lambda () (skill-registry-list registry)))))

  ;; The invocation policy's object-shaped arm, which is the one reachable here.
  (multiple-value-bind (ctx registry) (mounted)
    (register-provider registry ctx
                       (static-provider
                        "bad-invocation"
                        (vector (make-skill-candidate
                                 :name "bad-invocation"
                                 :description "Bad invocation"
                                 :invocation (list :model-invocable nil)
                                 :provider "bad-invocation"
                                 :source "memory"
                                 :rank 1
                                 :locator nil))))
    (is (signalled-with "non-object invocation policy"
                        (lambda () (skill-registry-list registry))))))

(test rejects-malformed-provider-results-and-every-malformed-candidate-scalar
  (dolist (output (list 1
                        (list :candidates (vector) :complete "yes")
                        "not an observation"))
    (multiple-value-bind (ctx registry) (mounted)
      (register-provider registry ctx
                         (static-provider "malformed-list" (vector)
                                          :list (lambda (provider options)
                                                  (declare (ignore provider options))
                                                  output)))
      (is (signalled-with "list() must return an array or { candidates, complete } observation"
                          (lambda () (skill-registry-list registry))))))

  (loop for (overrides . expected) in
        (list (cons (list :name (list :value "candidate")) "non-string skill name")
              (cons (list :when-to-use 1) "non-string whenToUse")
              (cons (list :source (list :value "source")) "non-string source")
              (cons (list :rank "1") "invalid rank")
              (cons (list :provider (list :value "provider")) "non-string provider")
              (cons (list :path 1) "non-string path"))
        for index from 0
        do (multiple-value-bind (ctx registry) (mounted)
             (let* ((provider-name (format nil "candidate-provider-~d" index))
                    (candidate (malformed-candidate (format nil "candidate-~d" index)
                                                    provider-name
                                                    overrides)))
               (register-provider registry ctx (static-provider provider-name (vector candidate)))
               (is (signalled-with expected
                                   (lambda () (skill-registry-list registry))))))))

(test validates-provider-candidates-and-invalid-registry-caps
  ;; An empty registry lists nothing.
  (multiple-value-bind (ctx registry) (mounted)
    (declare (ignore ctx))
    (is (zerop (length (skill-registry-list registry)))))

  (multiple-value-bind (ctx registry) (mounted)
    (register-provider registry ctx
                       (static-provider "bad" (vector (memory-skill "Bad_Name" "bad" 1))))
    (is (signalled-with "invalid skill name" (lambda () (skill-registry-list registry)))))

  (dolist (candidate (list (make-skill-candidate
                            :name "empty-description" :description ""
                            :invocation (make-skill-invocation-policy)
                            :provider "empty-description" :source "memory" :rank 1 :locator nil)
                           (make-skill-candidate
                            :name "bad-rank" :description "Bad rank"
                            :invocation (make-skill-invocation-policy)
                            :provider "bad-rank" :source "memory" :rank "1" :locator nil)
                           (mismatched-provider-candidate)))
    (multiple-value-bind (ctx registry) (mounted)
      (register-provider registry ctx
                         (static-provider (skill-summary-name candidate) (vector candidate)))
      (is (signalled-with "skill provider" (lambda () (skill-registry-list registry))))))

  ;; A cap that is not a whole number is refused on both construction paths: a
  ;; mount through the testkit, and a direct native construction.
  (is (signalled-with
       "collectCacheMaxEntries"
       (lambda () (mount-skill-registry
                   (make-context) (list :collect-cache-max-entries 1.5)))))
  (is (signalled-with
       "collectCacheMaxEntries"
       (lambda () (make-skill-registry
                   :context (make-context)
                   :configuration
                   (make-skill-registry-config
                    (list :collect-cache-max-entries 1.5))))))
  (is (= 128 (eikonal.harness.native.skill::%collect-cache-max-entries (nth-value 1 (mounted))))))

;;; ---------------------------------------------------------------------------
;;; Lookup options and loading
;;; ---------------------------------------------------------------------------

(test borrows-the-exact-lookup-options-through-discovery-and-loading
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((options (list :cwd "/workspace/a"))
           (candidate (make-skill-candidate
                       :name "skill-a" :description "Skill A"
                       :invocation (make-skill-invocation-policy)
                       :provider "contextual" :source "test" :rank 1 :locator "skill-a"))
           (listed-with nil)
           (loaded-with nil)
           (received nil)
           (provider (static-provider
                      "contextual" (vector candidate)
                      :list (lambda (provider options)
                              (declare (ignore provider))
                              (setf listed-with options)
                              (vector candidate))
                      :get (lambda (provider candidate options)
                             (declare (ignore provider))
                             (setf received candidate
                                   loaded-with options)
                             (%candidate-with-content candidate "Skill A body.")))))
      (register-provider registry ctx provider)
      (is (equal '("skill-a") (listed-names registry options)))
      (is (equal "Skill A body." (content-of registry "skill-a" options)))
      (is (eq options listed-with))
      (is (eq options loaded-with))
      (is (eq candidate received)))))

(test borrows-cached-candidates-and-loaded-definitions-from-the-provider
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((locator (list :id "provider-owned"))
           (invocation (make-skill-invocation-policy))
           (resource-base (make-skill-opaque-base "candidate resources"))
           (candidate (make-skill-candidate
                       :name "stable-skill" :description "Stable description"
                       :when-to-use "When stability matters."
                       :invocation invocation :provider "detached" :source "test"
                       :resource-base resource-base :rank 1 :locator locator
                       :path "/skills/stable/SKILL.md" :metadata (list :owner "candidate")))
           (definition (make-skill-definition
                        :name "stable-skill" :description "Stable description"
                        :when-to-use "When stability matters."
                        :invocation invocation :provider "detached" :source "test"
                        :resource-base (make-skill-opaque-base "definition resources")
                        :path "/skills/stable/SKILL.md" :metadata (list :owner "definition")
                        :content "Stable body."))
           (list-calls 0)
           (received nil)
           (provider (static-provider
                      "detached" (vector candidate)
                      :list (lambda (provider options)
                              (declare (ignore provider options))
                              (incf list-calls)
                              (vector candidate))
                      :get (lambda (provider loaded options)
                             (declare (ignore provider options))
                             (setf received loaded)
                             definition))))
      (register-provider registry ctx provider)
      (let ((listed (nth-listed registry 0)))
        (is (equal "stable-skill" (skill-summary-name listed)))
        (is (equal "Stable description" (skill-summary-description listed)))
        (is (eq resource-base (skill-summary-resource-base listed)))
        (is (eq invocation (skill-summary-invocation listed)))
        (is (equal "/skills/stable/SKILL.md" (skill-summary-path listed)))
        (is (= 1 list-calls)))
      (is (eq definition (skill-registry-get registry "stable-skill")))
      (is (eq candidate received))
      (is (eq locator (skill-candidate-locator received))))))

(test preserves-readonly-runtime-resource-identities-while-adding-the-default-provider
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((resource-base (make-skill-opaque-base "runtime resources"))
           (metadata (list :owner "runtime"))
           (invocation (make-skill-invocation-policy)))
      (skill-registry-register registry ctx
                               (list :name "runtime-skill" :description "Runtime"
                                     :when-to-use "When runtime data is needed."
                                     :invocation invocation :source "runtime"
                                     :resource-base resource-base :metadata metadata
                                     :content "Runtime body."))
      (skill-registry-register registry ctx
                               (list :name "z-runtime" :description "Second runtime skill"
                                     :source "runtime" :content "Second runtime body."))
      (is (equal '("runtime-skill" "z-runtime") (listed-names registry)))
      (let ((listed (nth-listed registry 0))
            (loaded (skill-registry-get registry "runtime-skill")))
        (is (eq resource-base (skill-summary-resource-base listed)))
        (is (eq invocation (skill-summary-invocation listed)))
        (is (eq resource-base (skill-summary-resource-base loaded)))
        (is (eq metadata (skill-definition-metadata loaded)))
        (is (equal "runtime" (skill-summary-provider loaded)))))))

;;; ---------------------------------------------------------------------------
;;; Definition refusal
;;; ---------------------------------------------------------------------------

(test rejects-every-malformed-scalar-in-provider-loaded-definitions
  (loop for (overrides . expected) in
        (list (cons (list :name (list :value "loaded")) "loaded skill name must be a string")
              (cons (list :name "Bad_Name") "loaded skill has invalid name")
              (cons (list :description (list :value "description")) "description must be a string")
              (cons (list :description "") "requires a description")
              ;; The original reaches the two `invocation.<member>' arms through
              ;; untyped literals; a policy's members are booleans here, so the
              ;; object-shaped arm below is the one that covers all three.
              (cons (list :invocation 1) "non-object invocation policy")
              (cons (list :when-to-use 1) "whenToUse must be a string")
              (cons (list :source (list :value "source")) "source must be a string")
              (cons (list :provider (list :value "provider")) "provider must be a string")
              (cons (list :content (list :value "content")) "content must be a string")
              (cons (list :path 1) "path must be a string"))
        for index from 0
        do (multiple-value-bind (ctx registry) (mounted)
             (let* ((provider-name (format nil "definition-provider-~d" index))
                    (skill-name (format nil "definition-~d" index))
                    (candidate (make-skill-candidate
                                :name skill-name :description "Candidate"
                                :invocation (make-skill-invocation-policy)
                                :provider provider-name :source "test" :rank 1
                                :locator "definition")))
               (register-provider registry ctx
                                  (static-provider
                                   provider-name (vector candidate)
                                   :get (lambda (provider loaded options)
                                          (declare (ignore provider loaded options))
                                          (malformed-definition skill-name provider-name
                                                                overrides))))
               (is (signalled-with expected
                                   (lambda () (skill-registry-get registry skill-name))))))))

(test returns-nil-when-a-discovered-candidate-disappears-before-loading
  (multiple-value-bind (ctx registry) (mounted)
    (register-provider registry ctx
                       (static-provider
                        "vanished-body"
                        (vector (make-skill-candidate
                                 :name "vanished-skill" :description "Vanished"
                                 :invocation (make-skill-invocation-policy)
                                 :provider "vanished-body" :source "memory" :rank 10
                                 :locator (list :content "Vanished body.")))
                        :get (lambda (provider candidate options)
                               (declare (ignore provider candidate options))
                               nil)))
    (is (null (skill-registry-get registry "vanished-skill")))))

(test propagates-a-load-failure
  (multiple-value-bind (ctx registry) (mounted)
    (let ((failure (make-condition 'skill-registration-error :message "load failed")))
      (register-provider registry ctx
                         (static-provider
                          "failing-loader"
                          (vector (make-skill-candidate
                                   :name "failing-skill" :description "Failing"
                                   :invocation (make-skill-invocation-policy)
                                   :provider "failing-loader" :source "test" :rank 10
                                   :locator "failing"))
                          :get (lambda (provider candidate options)
                                 (declare (ignore provider candidate options))
                                 (error failure))))
      (is (eq failure
              (signals-condition (lambda () (skill-registry-get registry "failing-skill"))))))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(test rechecks-cancellation-after-cached-discovery-before-provider-loading
  (multiple-value-bind (ctx registry) (mounted)
    (let ((get-calls 0))
      (register-provider registry ctx
                         (static-provider
                          "cached"
                          (vector (make-skill-candidate
                                   :name "cached-skill" :description "Cached skill"
                                   :invocation (make-skill-invocation-policy)
                                   :provider "cached" :source "test" :rank 1
                                   :locator "cached"))
                          :get (lambda (provider candidate options)
                                 (declare (ignore provider options))
                                 (incf get-calls)
                                 (%candidate-with-content candidate "Cached body."))))
      (skill-registry-list registry (list :cwd "/workspace/cache"))
      (let* ((signal (make-abort-signal))
             (reason (make-condition 'skill-registration-error
                                     :message "cancelled after cached discovery")))
        (abort-signal-abort signal reason)
        (is (eq reason
                (signals-condition
                 (lambda ()
                   (skill-registry-get registry "cached-skill"
                                       (list :cwd "/workspace/cache" :signal signal))))))
        (is (zerop get-calls))))))

(test stops-loading-when-a-hostile-abort-reason-fires
  (multiple-value-bind (ctx registry) (mounted)
    (let ((signal (make-abort-signal)))
      (register-provider registry ctx
                         (static-provider
                          "held"
                          (vector (make-skill-candidate
                                   :name "held-skill" :description "Held skill"
                                   :invocation (make-skill-invocation-policy)
                                   :provider "held" :source "test" :rank 1
                                   :locator "held"))
                          :list (lambda (provider options)
                                  (declare (ignore provider options))
                                  (vector (make-skill-candidate
                                           :name "held-skill" :description "Held skill"
                                           :invocation (make-skill-invocation-policy)
                                           :provider "held" :source "test" :rank 1
                                           :locator "held")))
                          :get (lambda (provider candidate options)
                                 (declare (ignore provider candidate options))
                                 (abort-signal-abort signal (make-hostile-reason))
                                 "never reached")))
      (skill-registry-list registry (list :cwd "/workspace/cache"))
      (let ((condition (signals-condition
                        (lambda ()
                          (skill-registry-get registry "held-skill"
                                              (list :cwd "/workspace/cache"
                                                    :signal signal))))))
        (is (typep condition 'skill-thrown-error))
        (is (equal "[unrenderable thrown value]"
                   (skill-thrown-error-message condition)))))))

(test stops-waiting-for-discovery-when-its-lookup-signal-aborts
  (multiple-value-bind (ctx registry) (mounted)
    (let ((signal (make-abort-signal))
          (seen-signal nil))
      (register-provider registry ctx
                         (static-provider
                          "uncooperative" (vector)
                          :list (lambda (provider options)
                                  (declare (ignore provider))
                                  (setf seen-signal (getf options :signal))
                                  (abort-signal-abort signal "discovery cancelled")
                                  (vector))))
      (let ((condition (signals-condition
                        (lambda () (skill-registry-list registry (list :signal signal))))))
        (is (typep condition 'skill-thrown-error))
        (is (equal "discovery cancelled" (skill-thrown-error-message condition)))
        (is (eq signal seen-signal))))))

;;; ---------------------------------------------------------------------------
;;; Caching
;;; ---------------------------------------------------------------------------

(test caches-provider-discovery-skips-failing-providers-and-invalidates-on-runtime-skills
  (multiple-value-bind (ctx registry) (mounted (list :collect-cache-max-entries 1))
    (let ((provider (make-instance 'memory-provider
                                   :name "memory"
                                   :candidates (vector (memory-skill "first-skill" "First" 10)))))
      (register-provider registry ctx provider)
      (is (equal '("first-skill") (listed-names registry)))
      (memory-provider-replace provider (vector (memory-skill "second-skill" "Second" 10)))
      (is (equal '("first-skill") (listed-names registry)))

      (let ((dispose-runtime
              (skill-registry-register
               registry ctx
               (list :name "runtime-skill" :description "Runtime" :source "runtime"
                     :resource-base (make-skill-opaque-base "runtime memory")
                     :path "memory://runtime-skill" :metadata (list :owner "tests")
                     :content "Runtime body."))))
        (is (equal '("runtime-skill" "second-skill") (listed-names registry)))
        (let ((loaded (skill-registry-get registry "runtime-skill")))
          (is (equal "Runtime body." (skill-definition-content loaded)))
          (is (equal "memory://runtime-skill" (skill-summary-path loaded)))
          (is (equal (list :owner "tests") (skill-definition-metadata loaded))))
        (funcall dispose-runtime))

      ;; Two more keys than the bound admits, so the oldest catalog is evicted.
      (skill-registry-list registry (list :cwd "/tmp/first-cache-key"))
      (skill-registry-list registry (list :cwd "/tmp/second-cache-key"))

      (let* ((fail t)
             (flaky-calls 0)
             (flaky (static-provider
                    "flaky" (vector)
                    :list (lambda (provider options)
                            (declare (ignore provider options))
                            (incf flaky-calls)
                            (when fail
                              (error (make-condition 'skill-registration-error
                                                     :message "transient discovery failure")))
                            (vector (make-skill-candidate
                                     :name "flaky-skill" :description "Flaky"
                                     :invocation (make-skill-invocation-policy)
                                     :provider "flaky" :source "memory" :rank 10
                                     :locator (list :content "flaky-skill body.")))))))
        (register-provider registry ctx flaky)
        (multiple-value-bind (names complete) (snapshot-of registry)
          (is (equal '("second-skill") names))
          (is (null complete))
          (is (= 1 flaky-calls)))
        ;; An incomplete catalog is never cached, so the next read retries.
        (is (equal '("second-skill") (listed-names registry)))
        (is (= 2 flaky-calls))
        (setf fail nil)
        (is (equal '("flaky-skill" "second-skill") (listed-names registry)))
        (is (= 3 flaky-calls))
        ;; This one completed, so it is cached and the provider is not asked again.
        (is (equal '("flaky-skill" "second-skill") (listed-names registry)))
        (is (= 3 flaky-calls))))))

(test keeps-candidates-from-incomplete-observations-loadable-without-caching-them
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((list-calls 0)
           (candidate (make-skill-candidate
                       :name "available-skill" :description "Available"
                       :invocation (make-skill-invocation-policy)
                       :provider "incomplete-candidates" :source "memory" :rank 10
                       :locator (list :content "available-skill body.")))
           (provider (static-provider
                      "incomplete-candidates" (vector candidate)
                      :list (lambda (provider options)
                              (declare (ignore provider options))
                              (incf list-calls)
                              (make-skill-provider-observation (vector candidate) nil)))))
      (register-provider registry ctx provider)
      (multiple-value-bind (names complete) (snapshot-of registry)
        (is (equal '("available-skill") names))
        (is (null complete)))
      (is (equal "available-skill body." (content-of registry "available-skill")))
      (is (equal '("available-skill") (listed-names registry)))
      (is (= 3 list-calls)))))

(test invalidates-only-the-exact-registered-provider-and-ignores-its-late-callbacks
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((provider (make-instance 'memory-provider
                                    :name "memory"
                                    :candidates (vector (memory-skill "first-skill" "First" 10))))
           (invalidate nil)
           (signal nil)
           (dispose (skill-registry-register-provider
                     registry ctx
                     (lambda (control)
                       (setf invalidate (skill-provider-control-invalidate control)
                             signal (skill-provider-control-signal control))
                       provider))))
      (is (skill-catalog-snapshot-complete (skill-registry-snapshot registry)))
      (memory-provider-replace provider (vector (memory-skill "second-skill" "Second" 10)))
      (is (equal '("first-skill") (listed-names registry)))

      (funcall invalidate)
      (is (equal '("second-skill") (listed-names registry)))
      (funcall dispose)
      (is (abort-signal-aborted-p signal))

      (let ((replacement (make-instance 'memory-provider
                                        :name "memory"
                                        :candidates (vector (memory-skill "replacement-skill"
                                                                          "Replacement" 10)))))
        (register-provider registry ctx replacement)
        (is (equal '("replacement-skill") (listed-names registry)))
        ;; The disposed registration's control is inert: it cannot invalidate a
        ;; catalog the registry no longer owns on its behalf.
        (funcall invalidate)
        (is (equal '("replacement-skill") (listed-names registry)))
        (is (= 1 (memory-provider-list-calls replacement)))))))

(test emits-catalog-invalidations-for-live-provider-and-runtime-mutations
  (multiple-value-bind (ctx registry) (mounted)
    (let* ((provider (make-instance 'memory-provider
                                    :name "memory"
                                    :candidates (vector (memory-skill "provider-skill" "Provider" 10))))
           (changes 0)
           (invalidate nil))
      (context-on ctx 'skills/change (lambda () (incf changes)))
      (let ((dispose-provider (skill-registry-register-provider
                               registry ctx
                               (lambda (control)
                                 (setf invalidate (skill-provider-control-invalidate control))
                                 provider))))
        (is (= 1 changes))
        (funcall invalidate)
        (is (= 2 changes))
        (let ((dispose-runtime (skill-registry-register
                                registry ctx
                                (list :name "runtime-skill" :description "Runtime"
                                      :source "runtime" :content "Runtime body."))))
          (is (= 3 changes))
          (funcall dispose-runtime)
          (is (= 4 changes)))
        (funcall dispose-provider)
        (is (= 5 changes))
        (funcall invalidate)
        (is (= 5 changes))))))

(test contains-a-throwing-catalog-observer-failure
  (multiple-value-bind (ctx registry) (mounted)
    (capture-logger-warnings ctx)
    (let* ((throwing (context-on ctx 'skills/change
                                 (lambda ()
                                   (error (make-condition 'skill-registration-error
                                                          :message "observer threw")))))
           (observed 0)
           (observer (context-on ctx 'skills/change (lambda () (incf observed)))))
      (register-provider registry ctx
                         (make-instance 'memory-provider :name "memory" :candidates (vector)))
      (is (= 1 observed))
      (is (equal '("skills/change listener threw: observer threw") (recorded-warnings)))
      (funcall throwing)
      (funcall observer))))

(test retries-a-catalog-the-provider-invalidated-while-it-discovered
  (multiple-value-bind (ctx registry) (mounted)
    (let ((invalidate nil)
          (calls 0))
      (skill-registry-register-provider
       registry ctx
       (lambda (control)
         (setf invalidate (skill-provider-control-invalidate control))
         (static-provider
          "memory" (vector)
          :list (lambda (provider options)
                  (declare (ignore provider options))
                  (incf calls)
                  (if (= calls 1)
                      ;; The catalog moves while discovery is running, so the
                      ;; registry has to read it again rather than answer stale.
                      (progn
                        (funcall invalidate)
                        (vector (memory-skill "stale-skill" "Stale" 10)))
                      (vector (memory-skill "fresh-skill" "Fresh" 10)))))))
      (is (equal '("fresh-skill") (listed-names registry)))
      (is (= 2 calls)))))

(test bounds-repeated-in-flight-invalidation-and-leaves-the-result-uncached
  (multiple-value-bind (ctx registry) (mounted)
    (let ((*in-flight-calls* 0))
      (skill-registry-register-provider
       registry ctx
       (lambda (control)
         (make-instance '%self-invalidating-provider :name "self-invalidating"
                                                     :invalidate control)))
      (multiple-value-bind (names complete description) (snapshot-of registry)
        (is (equal '("bounded-skill") names))
        (is (null complete))
        (is (equal "Attempt 2" description)))
      (is (= 2 *in-flight-calls*))
      ;; The bound is spent again on the next read, because nothing that raced
      ;; left a catalog behind to answer it.
      (is (equal "Attempt 4" (first-description registry)))
      (is (= 4 *in-flight-calls*))
      (is (equal "Attempt 6" (first-description registry)))
      (is (= 6 *in-flight-calls*)))))

(test invalidates-a-provider-whose-loaded-definition-changed-identity
  (multiple-value-bind (ctx registry) (mounted)
    (let ((list-calls 0))
      (register-provider registry ctx
                         (static-provider
                          "renamed" (vector)
                          :list (lambda (provider options)
                                  (declare (ignore provider options))
                                  (incf list-calls)
                                  (vector (make-skill-candidate
                                           :name "old-name" :description "Old name"
                                           :invocation (make-skill-invocation-policy)
                                           :provider "renamed" :source "test" :rank 1
                                           :locator "old-name")))
                          :get (lambda (provider candidate options)
                                 (declare (ignore provider candidate options))
                                 (make-skill-definition
                                  :name "new-name" :description "Old name"
                                  :invocation (make-skill-invocation-policy)
                                  :provider "renamed" :source "test"
                                  :content "Fresh body."))))
      (is (null (skill-registry-get registry "old-name")))
      ;; The stale entry was invalidated, so the catalog is read again.
      (skill-registry-list registry)
      (is (= 2 list-calls)))))

(test contains-a-provider-failure-whose-string-coercion-throws
  (multiple-value-bind (ctx registry) (mounted)
    (capture-logger-warnings ctx)
    (register-provider registry ctx
                       (static-provider
                        "hostile-failure" (vector)
                        :list (lambda (provider options)
                                (declare (ignore provider options))
                                (error (make-condition 'unrenderable-failure)))))
    (is (zerop (length (skill-registry-list registry))))
    (is (equal '("skill provider \"hostile-failure\" skipped: [unrenderable thrown value]")
               (recorded-warnings)))))

(test abandons-a-catalog-whose-provider-registration-changed-while-it-discovered
  (multiple-value-bind (ctx registry) (mounted)
    (let ((dispose nil))
      (setf dispose
            (register-provider
             registry ctx
             (static-provider
              "delayed" (vector)
              :list (lambda (provider options)
                      (declare (ignore provider options))
                      (funcall dispose)
                      (vector (make-skill-candidate
                               :name "stale-skill" :description "Stale"
                               :invocation (make-skill-invocation-policy)
                               :provider "delayed" :source "memory" :rank 10
                               :locator (list :content "Stale body.")))))))
      ;; The registration left while discovery was running, so the retry sees
      ;; the registry it now is — one with no providers.
      (is (zerop (length (skill-registry-list registry)))))))

;;; ---------------------------------------------------------------------------
;;; Runtime registration refusal
;;; ---------------------------------------------------------------------------

(test rejects-invalid-runtime-skill-registrations-and-ignores-duplicates
  (multiple-value-bind (ctx registry) (mounted)
    (is (signalled-with "invalid skill name"
                        (lambda () (skill-registry-register
                                    registry ctx
                                    (list :name "Bad_Name" :description "Bad"
                                          :source "runtime" :content "bad")))))
    ;; A trailing newline is outside the grammar.  CL-PPCRE's `$' also matches
    ;; before one, so the check must use the modeless `\A'/`\z' anchors the
    ;; original's RegExp has by default.
    (is (signalled-with "invalid skill name"
                        (lambda () (skill-registry-register
                                    registry ctx
                                    (list :name (format nil "demo~%") :description "Bad"
                                          :source "runtime" :content "bad")))))
    (is (signalled-with "requires a description"
                        (lambda () (skill-registry-register
                                    registry ctx
                                    (list :name "no-description" :description ""
                                          :source "runtime" :content "bad")))))
    (is (signalled-with "non-object invocation policy"
                        (lambda () (skill-registry-register
                                    registry ctx
                                    (list :name "bad-invocation" :description "Bad invocation"
                                          :source "runtime" :invocation (vector)
                                          :content "bad")))))
    (is (null (skill-registry-get registry "missing-skill")))
    (is (null (skill-registry-get registry "Bad_Name")))

    (let* ((dispose-first (skill-registry-register
                           registry ctx
                           (list :name "same-skill" :description "First"
                                 :source "runtime" :content "first")))
           (dispose-second (skill-registry-register
                            registry ctx
                            (list :name "same-skill" :description "Second"
                                  :source "runtime" :content "second"))))
      ;; The duplicate's disposer is a no-op, so it cannot remove the winner.
      (funcall dispose-second)
      (is (equal "First"
                 (skill-summary-description (skill-registry-get registry "same-skill"))))
      (funcall dispose-first)
      (is (null (skill-registry-get registry "same-skill"))))))

(test warns-about-a-duplicate-runtime-skill-in-one-layer
  (multiple-value-bind (ctx registry) (mounted)
    (capture-logger-warnings ctx)
    (skill-registry-register registry ctx
                             (list :name "told-twice" :description "First"
                                   :source "runtime" :content "First body."))
    (skill-registry-register registry ctx
                             (list :name "told-twice" :description "Second"
                                   :source "runtime" :content "Second body."))
    (is (equal '("runtime skill \"told-twice\" ignored because it is already registered")
               (recorded-warnings)))
    (is (equal "First body." (content-of registry "told-twice")))))

;;; ---------------------------------------------------------------------------
;;; Ordering
;;; ---------------------------------------------------------------------------

(test sorts-summaries-by-name-code-point
  (multiple-value-bind (ctx registry) (mounted)
    (register-provider registry ctx
                       (make-instance 'memory-provider
                                      :name "memory"
                                      :candidates (vector (memory-skill "z-skill" "Z skill" 10)
                                                          (memory-skill "a-skill" "A skill" 10))))
    (is (equal '("a-skill" "z-skill") (listed-names registry)))
    ;; The comparator is a strict two-valued code-point order: equal names are
    ;; not less than each other in either direction.
    (let ((first-summary (nth-listed registry 0))
          (second-summary (nth-listed registry 1)))
      (is (null (eikonal.harness.native.skill::%compare-skill-summaries first-summary first-summary)))
      (is (eikonal.harness.native.skill::%compare-skill-summaries first-summary second-summary))
      (is (null (eikonal.harness.native.skill::%compare-skill-summaries second-summary first-summary))))))
