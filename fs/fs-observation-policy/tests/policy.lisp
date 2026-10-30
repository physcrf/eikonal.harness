;;;; policy.lisp --- the event-level contract
;;;;
;;;; No filesystem provider is needed: the plugin performs no I/O.

(in-package #:eikonal.harness.fs.fs-observation-policy/tests)

(in-suite policy-suite)

;;; ---------------------------------------------------------------------------
;;; Registration and disposal
;;; ---------------------------------------------------------------------------

(test registers-no-service-api
  ;; It is a plugin, not a `ctx.fsPolicy`.
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (is (null (cordis:context-get ctx "fsPolicy")))))

(test mounts-with-no-inject
  ;; It mounts immediately even with nothing else in the context, and its
  ;; listener is live: an unobserved write decides createIfAbsent.
  (let ((ctx (cordis:make-context)))
    (cordis:context-plugin ctx 'fs-observation-policy)
    (is (equal (list :kind :create-if-absent)
               (write-intent ctx (target "a.txt") nil)))))

;;; ---------------------------------------------------------------------------
;;; The write intent
;;; ---------------------------------------------------------------------------

(test an-unobserved-target-decides-create-if-absent
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (is (equal (list :kind :create-if-absent)
               (write-intent ctx (target "a.txt") (owner-exec (list :owner)))))))

(test a-no-owner-actor-decides-create-if-absent
  ;; The original also covers an empty `{}` actor; in this port an empty plist is
  ;; NIL, so that case and the absent-actor case are one value.
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (is (equal (list :kind :create-if-absent)
               (write-intent ctx (target "a.txt") nil)))))

(test an-actor-with-an-agent-but-no-session-has-no-owner
  ;; The middle rung of the original's optional chain: an agent is present and
  ;; its session is not, so no owner can be derived and a write can only be a
  ;; blind create.
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (is (equal (list :kind :create-if-absent)
               (write-intent ctx (target "a.txt")
                             (list :agent (list :session nil)))))))

(test an-observed-target-decides-replace-if-version-at-the-observed-version
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (present "v7") exec)
      (is (equal (list :kind :replace-if-version :version "v7")
                 (write-intent ctx (target "a.txt") exec))))))

(test a-target-observed-absent-decides-create-if-absent
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (absent) exec)
      (is (equal (list :kind :create-if-absent)
                 (write-intent ctx (target "a.txt") exec))))))

;;; ---------------------------------------------------------------------------
;;; The edit intent
;;; ---------------------------------------------------------------------------

(test an-unread-edit-is-rejected
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((condition (is-fs-code +fs-not-observed-code+
                                 (edit-intent ctx (target "a.txt")
                                                  (owner-exec (list :owner))))))
      (is (string= "edit requires reading \"a.txt\" first"
                   (eikonal.harness.llm.llm:harness.error.message condition))))))

(test an-edit-with-no-owner-cannot-prove-a-prior-observation
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (is-fs-code +fs-not-observed-code+ (edit-intent ctx (target "a.txt") nil))))

(test an-edit-whose-actor-has-an-agent-but-no-session-has-no-owner
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (is-fs-code +fs-not-observed-code+
                (edit-intent ctx (target "a.txt")
                                 (list :agent (list :session nil))))))

(test the-observed-version-becomes-the-compare-and-swap-basis
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (present "v3") exec)
      (is (equal (list :version "v3") (edit-intent ctx (target "a.txt") exec))))))

(test a-delete-with-no-prior-observation-is-rejected
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((condition (handler-case
                         (progn (delete-intent ctx (target "a.txt")
                                               (owner-exec (list :owner)))
                                nil)
                       (error (condition) condition))))
      (is-fs-code +fs-not-observed-code+
                  (delete-intent ctx (target "a.txt") (owner-exec (list :owner))))
      (is (string= "delete requires reading \"a.txt\" first"
                   (eikonal.harness.llm.llm:harness.error.message condition))))))

(test the-observed-version-becomes-the-delete-basis
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (present "v3") exec)
      (is (equal (list :version "v3") (delete-intent ctx (target "a.txt") exec))))))

(test deleting-a-target-observed-absent-is-rejected-as-not-found
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (absent) exec)
      (is-fs-code +fs-not-found-code+ (delete-intent ctx (target "a.txt") exec)))))

(test editing-a-target-observed-absent-is-rejected-as-not-found
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (absent) exec)
      (is-fs-code +fs-not-found-code+ (edit-intent ctx (target "a.txt") exec)))))

;;; ---------------------------------------------------------------------------
;;; The recorded state is the prior-observation record
;;; ---------------------------------------------------------------------------

(test a-read-observation-authorizes-an-in-place-write-at-that-version
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (present "v0") exec) ; a read
      (is (equal (list :kind :replace-if-version :version "v0")
                 (write-intent ctx (target "a.txt") exec))))))

(test a-write-or-edit-observation-refreshes-the-basis
  ;; A create records v1, so the follow-up edit guards against v1 with no read;
  ;; the edit records v2, so a second edit guards against v2.
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner))))
      (observed ctx (target "a.txt") (present "v1") exec)
      (is (equal (list :version "v1") (edit-intent ctx (target "a.txt") exec)))
      (observed ctx (target "a.txt") (present "v2") exec)
      (is (equal (list :version "v2") (edit-intent ctx (target "a.txt") exec))))))

(test a-no-owner-observation-records-nothing
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (observed ctx (target "a.txt") (present "v0") nil)
    (is-fs-code +fs-not-observed-code+
                (edit-intent ctx (target "a.txt") (owner-exec (list :owner))))))

(test present-absent-present-transitions-for-one-owner
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((exec (owner-exec (list :owner)))
          (a (target "a.txt")))
      (observed ctx a (present "v1") exec)
      (is (equal (list :kind :replace-if-version :version "v1")
                 (write-intent ctx a exec)))

      (observed ctx a (absent) exec)
      (is (equal (list :kind :create-if-absent) (write-intent ctx a exec)))
      (is-fs-code +fs-not-found-code+ (edit-intent ctx a exec))

      (observed ctx a (present "v2") exec)
      (is (equal (list :version "v2") (edit-intent ctx a exec))))))

;;; ---------------------------------------------------------------------------
;;; Owner isolation
;;; ---------------------------------------------------------------------------

(test one-owner-observing-does-not-grant-another-edit-authority
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((a (list :owner-a))
          (b (list :owner-b)))
      (observed ctx (target "a.txt") (present "v0") (owner-exec a))
      (is-fs-code +fs-not-observed-code+
                  (edit-intent ctx (target "a.txt") (owner-exec b)))
      (is (equal (list :version "v0")
                 (edit-intent ctx (target "a.txt") (owner-exec a)))))))

(test each-owner-records-its-own-observed-version
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((a (list :owner-a))
          (b (list :owner-b)))
      (observed ctx (target "a.txt") (present "v0") (owner-exec a))
      ;; B never observed, so its write can only be a create; A still holds v0
      (is (equal (list :kind :create-if-absent)
                 (write-intent ctx (target "a.txt") (owner-exec b))))
      (is (equal (list :kind :replace-if-version :version "v0")
                 (write-intent ctx (target "a.txt") (owner-exec a)))))))

;;; ---------------------------------------------------------------------------
;;; One decision slot, first wins
;;; ---------------------------------------------------------------------------

(test the-slot-is-fully-decided-without-calling-the-continuation
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((default-ran nil))
      (let ((intent (cordis:context-waterfall
                     ctx 'fs/write-intent (target "a.txt") (owner-exec (list :owner))
                     (lambda (target actor next)
                       (declare (ignore target actor next))
                       (setf default-ran t)
                       nil))))
        (is (equal (list :kind :create-if-absent) intent))
        (is (null default-ran))))))

(test a-second-edit-decider-registered-after-is-not-reached
  ;; First-wins is by convention: the policy listener does not call the
  ;; continuation, so a decider registered after it never runs.  One registered
  ;; before it — or with PREPEND — would instead win.
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((second-ran nil)
          (exec (owner-exec (list :owner))))
      (cordis:context-on ctx 'fs/edit-intent
                         (lambda (target actor next)
                           (declare (ignore target actor next))
                           (setf second-ran t)
                           nil))
      (observed ctx (target "a.txt") (present "v0") exec)
      (is (equal (list :version "v0") (edit-intent ctx (target "a.txt") exec)))
      (is (null second-ran)))))

(test a-second-write-decider-registered-after-is-not-reached
  (multiple-value-bind (ctx fiber) (setup)
    (declare (ignore fiber))
    (let ((second-ran nil))
      (cordis:context-on ctx 'fs/write-intent
                         (lambda (target actor next)
                           (declare (ignore target actor next))
                           (setf second-ran t)
                           nil))
      (write-intent ctx (target "a.txt") (owner-exec (list :owner)))
      (is (null second-ran)))))

;;; ---------------------------------------------------------------------------
;;; Disposal releases the recorded state
;;; ---------------------------------------------------------------------------

(test a-fresh-plugin-after-disposal-starts-with-no-inherited-state
  (let* ((ctx (cordis:make-context))
         (exec (owner-exec (list :owner)))
         (fiber (cordis:context-plugin ctx 'fs-observation-policy)))
    (observed ctx (target "a.txt") (present "v0") exec)
    (is (equal (list :version "v0") (edit-intent ctx (target "a.txt") exec)))
    (cordis:fiber-dispose fiber)

    (cordis:context-plugin ctx 'fs-observation-policy)
    ;; the same owner object, but the state was released on disposal
    (is-fs-code +fs-not-observed-code+ (edit-intent ctx (target "a.txt") exec))))

(test no-listeners-remain-after-disposal
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'fs-observation-policy)))
    (cordis:fiber-dispose fiber)
    ;; with no listener the waterfall falls through to the bare default
    (is (null (write-intent ctx (target "a.txt") (owner-exec (list :owner)))))))
