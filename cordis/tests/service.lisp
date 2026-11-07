;;;; service.lisp --- service base class, intercept config, extension

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defservice service-topic (service) ())

(defservice service-member-service (service) ((payload :initform :payload-value)))

(defvar *gated-available* nil
  "Drives SERVICE-GATED's availability predicate.")

(defservice service-gated (service) ())

(defmethod service-available-p ((instance service-gated) ctx)
  (declare (ignore instance ctx))
  *gated-available*)

(defplugin service-gated-consumer (:inject '(service-gated)) (ctx config)
  (declare (ignore ctx config))
  nil)

(defvar *service-consumer-config* nil
  "Intercept config SERVICE-CONFIG-CONSUMER resolved for its injected service.")

(defplugin service-config-consumer
    (:inject '((service-topic . (:level 3))))
    (ctx config)
  (declare (ignore config))
  (setf *service-consumer-config*
        (service-resolve-config (context-get ctx 'service-topic) ctx)))

(test service-registers-itself-on-construction
  (with-root (root)
    (let ((fiber (context-plugin root 'service-topic)))
      (is (eq :active (fiber-state fiber)))
      (let ((instance (context-get root 'service-topic)))
        (is (typep instance 'service-topic))
        (is (typep instance 'service))
        (is (eq 'service-topic (service-name instance)))
        ;; the service belongs to the plugin's own context, not the root's
        (is (eq (fiber-ctx fiber) (service-ctx instance)))
        (is (null (service-config instance)))))))

(test service-is-unregistered-with-its-fiber
  (with-root (root)
    (let ((fiber (context-plugin root 'service-topic)))
      (is (not (null (context-get root 'service-topic))))
      (fiber-dispose fiber)
      (is (null (context-get root 'service-topic))))))

(test service-name-defaults-from-the-registered-metadata
  ;; DEFSERVICE derives the service name from the plugin class name
  (is (equal "service-topic"
             (plugin-spec-name (lookup-plugin 'service-topic))))
  (is (eq 'service-topic
          (plugin-spec-provide (lookup-plugin 'service-topic)))))

(test service-resolve-config-merges-intercepts-root-most-first
  (with-root (root)
    (let* ((outer (context-intercept root 'service-topic '(:from :outer :shared :outer)))
           (inner (context-intercept outer 'service-topic '(:from :inner)))
           (fiber (context-plugin inner 'service-topic))
           (instance (context-get root 'service-topic)))
      (is (eq :active (fiber-state fiber)))
      ;; resolving from the plugin's own context walks its intercept ancestors
      (let ((merged (service-resolve-config instance (fiber-ctx fiber))))
        ;; the nearer entry wins over the root-most one
        (is (eq :inner (getf merged :from)))
        ;; a key only the root-most entry declares is preserved
        (is (eq :outer (getf merged :shared)))))))

(test service-resolve-config-places-base-and-head
  (with-root (root)
    (let* ((scoped (context-intercept root 'service-topic '(:from :scoped)))
           (fiber (context-plugin scoped 'service-topic))
           (instance (context-get root 'service-topic))
           (merged (service-resolve-config instance (fiber-ctx fiber)
                                           '(:base 1) '(:head 2))))
      (is (= 1 (getf merged :base)))
      (is (= 2 (getf merged :head)))
      (is (eq :scoped (getf merged :from))))))

(test injected-intercept-config-reaches-the-service
  (with-root (root)
    (context-plugin root 'service-topic)
    (setf *service-consumer-config* nil)
    (let ((fiber (context-plugin root 'service-config-consumer)))
      (is (eq :active (fiber-state fiber)))
      ;; the consumer declared `:level 3` for its injected service
      (is (= 3 (getf *service-consumer-config* :level))))))

(test resolver-sees-no-intercept-when-none-was-declared
  (with-root (root)
    (context-plugin root 'service-topic)
    (let ((instance (context-get root 'service-topic)))
      (is (null (service-resolve-config instance root))))))

(test custom-availability-predicate-gates-dependents
  (with-root (root)
    (setf *gated-available* nil)
    (context-plugin root 'service-gated)
    (let ((fiber (context-plugin root 'service-gated-consumer)))
      (is (eq :pending (fiber-state fiber)))
      (setf *gated-available* t)
      (reflect-notify (context-reflect root) root '(service-gated))
      (is (eq :active (fiber-state fiber))))))

(test service-filter-compares-isolation-scopes
  (with-root (root)
    (context-plugin root 'service-topic)
    (let ((instance (context-get root 'service-topic)))
      (is (service-filter instance root))
      (is (not (service-filter instance (context-isolate root 'service-topic)))))))

(test service-extend-copies-the-instance-without-registering-it
  (with-root (root)
    (context-plugin root 'service-topic)
    (let* ((original (context-get root 'service-topic))
           (copy (service-extend original 'config '(:copied 1))))
      (is (not (eq original copy)))
      (is (typep copy 'service-topic))
      (is (equal '(:copied 1) (service-config copy)))
      (is (eq (service-name original) (service-name copy)))
      ;; the copy did not take over the original's registration
      (is (eq original (context-get root 'service-topic))))))

(test service-member-reads-named-slots
  (with-root (root)
    (context-plugin root 'service-member-service)
    (let ((instance (context-get root 'service-member-service)))
      (is (eq :payload-value (service-member instance 'payload)))
      (signals cannot-get-error (service-member instance 'no-such-member)))))

(test service-member-reads-hash-tables
  (let ((table (make-hash-table :test 'equal)))
    (setf (gethash 'key table) :value)
    (is (eq :value (service-member table 'key)))
    (signals cannot-get-error (service-member table 'absent))
    (signals cannot-get-error (service-member 42 'anything))))

;;; A subclass is expanded in its own package, and CLOS merges slots by EQ on
;;; the slot name, so an author slot spelled CTX is a *second* slot rather than
;;; the inherited one.  Before the framework's slots were marked, that left the
;;; author's slot holding its :initform while the framework answered from its
;;; own, with no error.  These three names are the natural ones to reach for, so
;;; the collision is worth pinning.

(defservice service-shadowing-subclass (service)
    ((ctx :initform :author-ctx)
     (config :initform :author-config)
     (name :initform :author-name)))

(test a-subclass-may-declare-slots-named-like-the-frameworks
  (with-root (root)
    (let ((fiber (context-plugin root 'service-shadowing-subclass '(:payload 1))))
      (let ((instance (context-get root 'service-shadowing-subclass)))
        ;; the framework's own view is intact
        (is (eq (fiber-ctx fiber) (service-ctx instance)))
        (is (equal '(:payload 1) (service-config instance)))
        (is (eq 'service-shadowing-subclass (service-name instance)))
        ;; and the author's slots kept their own initforms
        (is (eq :author-ctx (slot-value instance 'ctx)))
        (is (eq :author-config (slot-value instance 'config)))
        (is (eq :author-name (slot-value instance 'name)))))))

(test framework-slots-stay-reachable-by-bare-name
  ;; SERVICE-EXTEND and SERVICE-MEMBER resolve a name the caller did not import
  ;; against the marked slots, so a bare CONFIG still means the framework's.
  (with-root (root)
    (let ((fiber (context-plugin root 'service-topic)))
      (let ((instance (context-get root 'service-topic)))
        (is (null (service-member instance 'config)))
        (is (eq (fiber-ctx fiber) (service-member instance 'ctx)))
        (is (eq 'service-topic (service-member instance 'name)))))))
