;;;; loader.lisp --- tree mount, groups, inject/provide, patches, inactive-report

(in-package #:eikonal.harness.native.host/tests)

(in-suite host-suite)

;;; ---------------------------------------------------------------------------
;;; Fixture services and their hosted rules
;;; ---------------------------------------------------------------------------

(defvar *loader-log* '()
  "Activation and deactivation events from the loader fixtures.")

(defun loader-record (operation service)
  (push (cons operation (service-name service)) *loader-log*))

(define-service provider ()
  ((value :initarg :value :reader provider-value)))

(define-service consumer (:dependencies :provider)
  ((provider :initarg :provider :reader consumer-provider)))

(define-service group-member ()
  ((label :initarg :label :reader group-member-label)))

(define-service exploding () ())

(defmethod activate ((service provider)) (loader-record :activate service))
(defmethod deactivate ((service provider)) (loader-record :deactivate service))
(defmethod activate ((service consumer)) (loader-record :activate service))
(defmethod deactivate ((service consumer)) (loader-record :deactivate service))
(defmethod activate ((service group-member)) (loader-record :activate service))
(defmethod deactivate ((service group-member)) (loader-record :deactivate service))

(define-hosted-service provider (host config)
  :value (getf config :value))

(define-hosted-service consumer (host config)
  :provider (injected :provider))

(define-hosted-service group-member (host config)
  :label (getf config :label))

(defun consumer-node (host config)
  "A bundle node whose service states the dependency itself."
  (declare (ignore config))
  (make-consumer :provider (host-service host :provider)))

(defmethod instantiate-hosted-service ((name (eql :exploding)) host config)
  (declare (ignore name host config))
  (error "the exploding service refuses to be constructed"))

(defun find-entry (tree id)
  (find id (tree-entries tree) :key #'entry-id :test #'equal))

(defun entry-state-of (tree id)
  (entry-state (find-entry tree id)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(test rows-mount-out-of-order-and-inject-their-dependencies
  (let* ((host (make-host-context :name "loader-test"))
         (tree (mount-tree
                host
                (list (list :id "consumer" :name :consumer
                            :inject (list :provider)
                            :config (list :mode :strict))
                      (list :id "provider" :name :provider
                            :config (list :value 42)))))
         (provider-service (context-service host :provider))
         (consumer-entry (find-entry tree "consumer"))
         (consumer-service (entry-service consumer-entry)))
    (is (equal '(:active :active)
               (list (entry-state-of tree "consumer")
                     (entry-state-of tree "provider"))))
    (is (eq provider-service (consumer-provider consumer-service)))
    (is (= 42 (provider-value provider-service)))
    (is (eq provider-service
            (cdr (assoc :provider (entry-injections consumer-entry)
                        :test #'equal))))
    (is (null (inactive-entries tree)))))

(test a-bundle-row-schedules-on-the-service-dependency-not-an-inject-list
  (let* ((host (make-host-context :name "loader-service-dependency"))
         (tree (mount-tree
                host
                (list (list :id "consumer" :name "native-context-plugin"
                            :config (list :services (vector 'consumer-node)))
                      (list :id "provider" :name :provider
                            :config (list :value 7)))))
         (provider-service (context-service host :provider))
         (consumer-service (context-service host :consumer)))
    (is (equal '(:active :active)
               (list (entry-state-of tree "consumer")
                     (entry-state-of tree "provider"))))
    (is (eq provider-service (consumer-provider consumer-service)))
    (is (null (inactive-entries tree)))))

(test a-bundle-row-can-carry-its-constructor
  ;; RH3.1: the composition root constructs the object and the row only names
  ;; the function.  The service's own :NAME is the publish key, so no :PROVIDE
  ;; mapping is needed.
  (let* ((host (make-host-context :name "loader-constructor"))
         (tree (mount-tree
                host
                (list (list :id "constructed" :name "native-context-plugin"
                            :config
                            (list :services
                                  (vector (lambda (host config)
                                            (declare (ignore host))
                                            (make-instance 'provider
                                                           :name :constructed
                                                           :value (getf config :value))))
                                  :config (list :value 7)))))))
    (is (null (inactive-entries tree)))
    (let ((service (context-service host :constructed)))
      (is (typep service 'provider))
      (is (= 7 (provider-value service))))))

(test a-constructor-that-answers-nil-fails-the-row
  (let* ((host (make-host-context :name "loader-constructor-nil"))
         (tree (mount-tree
                host
                (list (list :id "empty" :name "native-context-plugin"
                            :config (list :services
                                          (vector (lambda (host config)
                                                    (declare (ignore host config))
                                                    nil))))))))
    (is (not (null (inactive-entries tree))))
    (is (eq :failed (entry-state-of tree "empty")))))

(test a-row-publishes-its-service-name-by-default
  (let* ((host (make-host-context))
         (tree (mount-tree host (list (list :id "provider" :name :provider
                                            :config (list :value 1)))))
         (service (entry-service (find-entry tree "provider"))))
    (is (eq service (context-service host :provider)))
    (is (eq service (context-get host :provider)))))

(test a-row-can-publish-several-keys
  (let* ((host (make-host-context))
         (tree (mount-tree
                host
                (list (list :id "provider" :name :provider
                            :config (list :value 3)
                            :provide (list :provider :renamed))))))
    (let ((service (entry-service (find-entry tree "provider"))))
      (is (eq service (context-service host :provider)))
      (is (eq service (context-service host :renamed))))))

(test a-provide-nil-row-publishes-nothing
  (let* ((host (make-host-context))
         (tree (mount-tree host (list (list :id "provider" :name :provider
                                            :config (list :value 1)
                                            :provide nil)))))
    (is (null (context-get host :provider :strict nil)))
    (is (null (inactive-entries tree)))))

(test the-adapter-bundle-row-mounts-natively
  (let* ((host (make-host-context))
         (tree (mount-tree
                host
                (list (list :id "bundle" :name "native-context-plugin"
                            :config (list :services (vector :provider)
                                          :provide (list (cons :provider :bundled))
                                          :config (list :value 7)))))))
    (is (null (inactive-entries tree)))
    (is (= 7 (provider-value (context-service host :bundled))))
    ;; The bundle maps the service onto its stated key, not its own name.
    (is (null (context-get host :provider :strict nil)))))

;;; ---------------------------------------------------------------------------
;;; Groups
;;; ---------------------------------------------------------------------------

(test a-group-is-an-isolation-realm
  (let* ((host (make-host-context))
         (tree (mount-tree
                host
                (list (list :id "realm" :group t
                            :config (list (list :id "member" :name :group-member
                                                :config (list :label "inside")))))))
         (group (find-entry tree "realm"))
         (member (find-entry tree "member")))
    (is (eq :active (entry-state group)))
    (is (eq :active (entry-state member)))
    (is (string= "inside" (group-member-label (entry-service member))))
    (is (eq (entry-service member)
            (context-service (entry-scope group) :group-member)))
    ;; A group realm is opaque: its provisions do not leak to the host.
    (is (null (context-get host :group-member :strict nil)))))

(test disposing-a-group-disposes-its-members
  (let* ((host (make-host-context))
         (tree (mount-tree
                host
                (list (list :id "realm" :group t
                            :config (list (list :id "member" :name :group-member
                                                :config (list :label "inside")))))))
         (group (find-entry tree "realm"))
         (member (find-entry tree "member")))
    (setf *loader-log* '())
    (dispose-context (entry-scope group))
    (is (not (service-active-p (entry-service member))))
    (is (equal '((:deactivate . :group-member)) *loader-log*))
    (is (eq :disposed (fiber-state (entry-fiber member))))))

(test a-disabled-group-disables-its-members
  (let* ((host (make-host-context))
         (tree (mount-tree
                host
                (list (list :id "realm" :group t :disabled t
                            :config (list (list :id "member" :name :group-member
                                                :config (list :label "inside"))))))))
    (is (eq :disabled (entry-state-of tree "realm")))
    (is (eq :disabled (entry-state-of tree "member")))
    (is (null (inactive-entries tree)))))

;;; ---------------------------------------------------------------------------
;;; Patches
;;; ---------------------------------------------------------------------------

(test a-patch-overrides-a-row-before-it-mounts
  (let* ((host (make-host-context))
         (rows (list (list :id "provider" :name :provider
                           :config (list :value 1))))
         (patches (list (list :id "provider" :name :provider
                              :config (list :value 2))))
         (tree (mount-tree host rows :patches patches)))
    (is (= 2 (provider-value (entry-service (find-entry tree "provider")))))))

(test a-patch-inserts-rows-into-a-group
  (let* ((host (make-host-context))
         (rows (list (list :id "realm" :group t :config '())))
         (patches (list (list :id "realm"
                              :insert (list (list :id "member" :name :group-member
                                                  :config (list :label "inserted"))))))
         (tree (mount-tree host rows :patches patches))
         (member (find-entry tree "member")))
    (is (eq :active (entry-state member)))
    (is (string= "inserted" (group-member-label (entry-service member))))))

(test a-patch-that-matches-nothing-is-reported
  (let ((warnings '()))
    (apply-entry-patches (list (list :id "provider" :name :provider))
                         (list (list :id "absent" :config '(:value 1)))
                         (lambda (control &rest arguments)
                           (push (apply #'format nil control arguments) warnings)))
    (is (= 1 (length warnings)))
    (is (search "absent" (first warnings)))))

;;; ---------------------------------------------------------------------------
;;; Inactive reporting
;;; ---------------------------------------------------------------------------

(defun an-inactive-tree ()
  (let ((host (make-host-context :name "inactive-test")))
    (values host
            (mount-tree
             host
             (list (list :id "provider" :name :provider :config (list :value 1))
                   (list :id "exploding" :name :exploding)
                   (list :id "waiting" :name :consumer
                         :inject (list :never-provided))
                   (list :id "off" :name :provider :disabled t))))))

(test inactive-entries-name-the-reason
  (multiple-value-bind (host tree) (an-inactive-tree)
    (declare (ignore host))
    (let ((failures (inactive-entries tree)))
      (is (= 2 (length failures)))
      (let* ((by-id (lambda (id)
                      (find id failures
                            :key (lambda (failure)
                                   (entry-id (inactive-entry-entry failure)))
                            :test #'equal)))
             (exploding (funcall by-id "exploding"))
             (waiting (funcall by-id "waiting")))
        (is (eq :failed (startup-outcome-kind
                         (inactive-entry-outcome exploding))))
        (is (search "refuses to be constructed"
                    (princ-to-string
                     (startup-outcome-error (inactive-entry-outcome exploding)))))
        (is (eq :pending (startup-outcome-kind
                          (inactive-entry-outcome waiting))))
        (is (equal '(:never-provided)
                   (startup-outcome-missing (inactive-entry-outcome waiting))))
        (is (search "exploding" (inactive-diagnostic exploding)))
        (is (search "pending" (inactive-diagnostic waiting)))
        (is (search "NEVER-PROVIDED" (inactive-diagnostic waiting)))))))

(test a-disabled-entry-is-not-inactive
  (multiple-value-bind (host tree) (an-inactive-tree)
    (declare (ignore host))
    (is (eq :disabled (entry-state-of tree "off")))
    (is (null (find "off" (inactive-entries tree)
                    :key (lambda (failure)
                           (entry-id (inactive-entry-entry failure)))
                    :test #'equal)))))

(test an-optional-inactive-entry-warns-without-failing
  (multiple-value-bind (host tree) (an-inactive-tree)
    (declare (ignore host))
    (let ((warnings '()))
      (let ((failures (audit-startup-entries
                       tree "host-test"
                       :warn (lambda (text) (push text warnings)))))
        (is (= 2 (length failures)))
        (is (= 1 (length warnings)))
        (is (search "did not activate" (first warnings)))
        (is (search "exploding" (first warnings)))))))

(test a-required-inactive-entry-fails-the-start
  (multiple-value-bind (host tree) (an-inactive-tree)
    (declare (ignore host))
    (signals startup-error
      (audit-startup-entries tree "host-test" :required (list "exploding")))
    (let ((condition (handler-case
                         (progn (audit-startup-entries
                                 tree "host-test" :required (list "exploding"))
                                nil)
                       (startup-error (caught) caught))))
      (is (search "startup failed" (princ-to-string condition)))
      (is (search "exploding" (princ-to-string condition)))
      (is (= 2 (length (startup-error-entries condition))))
      (let ((diagnostic (find "exploding" (startup-error-entries condition)
                              :key #'startup-entry-diagnostic-id
                              :test #'equal)))
        (is (not (null diagnostic)))
        (is (startup-entry-diagnostic-required diagnostic))
        (is (eq :failed (startup-outcome-kind
                         (startup-entry-diagnostic-outcome diagnostic))))))))

(test a-malformed-hosted-service-is-an-expansion-error
  (signals error
    (macroexpand-1 '(define-hosted-service 42 (host config) :value 1)))
  (signals error
    (macroexpand-1 '(define-hosted-service weird (host config) :value)))
  (signals error
    (macroexpand-1 '(define-hosted-service weird (host config) "value" 1))))

;;; ---------------------------------------------------------------------------
;;; DEFHARNESS
;;; ---------------------------------------------------------------------------

(defun defharness-provider-node (host config)
  (declare (ignore host))
  (make-provider :value (getf config :value)))

(defharness defharness-test-harness (config)
  "A harness composition built by DEFHARNESS."
  (:bind ((value (getf config :value))))
  (:row "consumer" consumer-node)
  (:row "provider" defharness-provider-node
        :service-config (list :value value)))

(test defharness-builds-a-mountable-composition
  (let* ((host (make-host-context :name "defharness-test"))
         (rows (defharness-test-harness (list :value 42)))
         (tree (mount-tree host rows)))
    (unwind-protect
         (progn
           (is (= 2 (length rows)))
           (is (equal '("consumer" "provider")
                      (mapcar (lambda (row) (getf row :id)) rows)))
           (is (eq :active (entry-state-of tree "consumer")))
           (is (eq :active (entry-state-of tree "provider")))
           (is (= 42 (provider-value (context-service host :provider))))
           (is (eq (context-service host :provider)
                   (consumer-provider (context-service host :consumer)))))
      (dispose-tree tree))))

(test a-malformed-defharness-is-an-expansion-error
  (signals error
    (macroexpand-1 '(defharness 42 (config) (:row "x" y))))
  (signals error
    (macroexpand-1 '(defharness ok config (:row "x" y))))
  (signals error
    (macroexpand-1 '(defharness ok (config))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" y) (:row "x" z))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row 42 y))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" 42))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" nil))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" ()))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" (y 42)))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" y :bogus 1))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" y :provide))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:bind ((a))) (:row "x" y))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:bind ((a 1))) (:bind ((b 2)))
                     (:row "x" y))))
  (signals error
    (macroexpand-1 '(defharness ok (config) (:row "x" y) (:nope)))))

(defharness defharness-group-harness (config)
  "A harness composition with a group."
  (:group "inner"
          (:isolate (list (cons :provider t)))
          (:row "provider" defharness-provider-node
                :service-config (list :value (getf config :value)))
          (:row "consumer" consumer-node)))

(test defharness-builds-a-group-row
  (let* ((rows (defharness-group-harness (list :value 9)))
         (group (first rows))
         (children (getf group :config)))
    (is (= 1 (length rows)))
    (is (equal "inner" (getf group :id)))
    (is (equal "group" (getf group :name)))
    (is (eq t (getf group :group)))
    (is (equal '((:provider . t)) (getf group :isolate)))
    (is (equal '("provider" "consumer")
               (mapcar (lambda (row) (getf row :id)) children)))))

(test a-malformed-harness-group-is-an-expansion-error
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g")
                     (:row "r" y))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group 42 (:row "r" y)))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g" (:isolate))
                     (:row "r" y))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g" (:isolate t) (:isolate nil)
                             (:row "r" y)))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g" (:row "a" y) (:row "a" z)))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g" (:row "g" y)))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g" (:nope))
                     (:row "r" y))))
  (signals error
    (macroexpand-1 '(defharness ok (config)
                     (:group "g" (:row "a" y) (:row "b" z))
                     (:row "a" w)))))

(defharness defharness-multi-service-harness (config)
  "A harness composition with one multi-service row."
  (:row "pair" (defharness-provider-node consumer-node) :provide nil))

(test defharness-builds-a-multi-service-row
  (let* ((row (first (defharness-multi-service-harness nil)))
         (bundle (getf row :config))
         (services (getf bundle :services)))
    (is (vectorp services))
    (is (equal '(defharness-provider-node consumer-node)
               (coerce services 'list)))
    (is (loop for (key) on bundle by #'cddr thereis (eq key :provide)))
    (is (null (getf bundle :provide)))))
