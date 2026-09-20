;;;; loader.lisp --- the loader service

(in-package #:cordis-loader/tests)

(in-suite loader-suite)

;;; A plugin the loader can resolve by name, recording what it was started with.

(defvar *loader-seen* '()
  "What the loader's plugins have been started with, most recent first.")

(cordis:defplugin loader-probe () (ctx config)
  (push (list ctx config) *loader-seen*))

(defmacro with-loader ((variable &rest initargs) &body body)
  "Bind VARIABLE to a fresh loader over a fresh root context."
  `(let ((,variable (make-instance 'loader :ctx (cordis:make-context) ,@initargs)))
     (setf *loader-seen* '())
     ,@body))

(defclass counting-loader (loader)
  ((writes :initform 0 :accessor counting-loader-writes))
  (:documentation
   "A loader that counts its writes, so a test can see that one happened."))

(defmethod entry-tree-persist ((tree counting-loader))
  (incf (counting-loader-writes tree)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(test a-loader-registers-itself-as-the-loader-service
  (with-loader (loader)
    (let ((id (entry-tree-create loader '(:name "loader-probe"))))
      ;; the context the loader was installed on reads it back
      (is (eq loader (cordis:context-get (entry-tree-ctx loader) 'loader)))
      ;; and so does an entry, which is how a plugin reaches the tree it belongs to
      (is (eq loader (cordis:context-get (entry-ctx (entry-tree-resolve loader id))
                                         'loader))))))

(test the-loader-locates-the-entry-that-owns-a-fiber
  (with-loader (loader)
    (let* ((id (entry-tree-create loader '(:name "loader-probe")))
           (entry (entry-tree-resolve loader id)))
      (is (equal id (loader-locate loader (entry-fiber entry))))
      ;; the default is the loader's own fiber, which no entry owns
      (is (null (loader-locate loader))))))

;;; ---------------------------------------------------------------------------
;;; Resolving a name
;;; ---------------------------------------------------------------------------

(test an-entry-loads-a-plugin-registered-under-a-name
  (with-loader (loader)
    (let ((id (entry-tree-create loader (list :name "loader-probe"
                                              :config '(:level 1)))))
      (is (stringp id))
      (is (= 1 (length *loader-seen*)))
      ;; the plugin ran with the config the entry carried
      (is (equal '(:level 1) (second (first *loader-seen*))))
      (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve loader id))))))))

(test an-entry-loads-a-builtin-by-its-cordis-name
  (with-loader (loader)
    ;; a builtin is a plugin object the host ships in the image, reached by a name
    ;; the plugin table would not answer to
    (register-builtin loader 'probe 'loader-probe)
    (entry-tree-create loader '(:name "cordis:probe"))
    (is (= 1 (length *loader-seen*)))))

(test an-unknown-name-is-reported-with-the-entry-stack
  (with-loader (loader)
    ;; the failure carries the importing entry's id chain, which is what points at
    ;; the row in a configuration file that named it
    (let ((condition (handler-case
                         (entry-tree-import loader "no-such-plugin" '("    at #abc"))
                       (error (condition) condition))))
      (is (not (null condition)))
      (is (search "no-such-plugin" (princ-to-string condition)))
      (is (search "at #abc" (princ-to-string condition))))
    ;; and an entry that names it is left without a plugin
    (let ((id (entry-tree-create loader '(:name "no-such-plugin"))))
      (is (null (entry-fiber (entry-tree-resolve loader id))))
      (is (null *loader-seen*)))))

;;; ---------------------------------------------------------------------------
;;; The entry a fiber belongs to
;;; ---------------------------------------------------------------------------

(test an-entry-declares-the-services-its-plugin-needs
  ;; The entry's own inject declaration is merged into the fiber that runs its
  ;; plugin, which is how a configuration states a dependency the plugin itself does
  ;; not declare.
  (with-loader (loader)
    (setf *loader-seen* '())
    (let* ((consumer (entry-tree-create loader '(:name "loader-probe"
                                                 :inject ((isolate-svc . nil)))))
           (fiber (entry-fiber (entry-tree-resolve loader consumer))))
      ;; nothing provides the service yet, so the entry's plugin is parked
      (is (eq :pending (cordis:fiber-state fiber)))
      (is (null *loader-seen*))
      ;; the provider starts and the parked entry is woken
      (entry-tree-create loader '(:name "isolate-provider"))
      (is (eq :active (cordis:fiber-state fiber)))
      (is (= 1 (length *loader-seen*))))))

(test a-fiber-disposed-by-the-loader-switches-its-entry-off
  ;; A fiber that goes away without its plugin being deleted and without the tree
  ;; being torn down is one the loader switched off, such as a parked dependent, and
  ;; the entry records it so a written-back config keeps it off.
  (let* ((root (cordis:make-context))
         (loader (make-instance 'counting-loader :ctx root))
         (id (entry-tree-create loader '(:name "loader-probe")))
         (entry (entry-tree-resolve loader id))
         (before (counting-loader-writes loader)))
    (is (null (getf (entry-options entry) :disabled)))
    (cordis:fiber-dispose (entry-fiber entry))
    (is (eq t (getf (entry-options entry) :disabled)))
    (is (entry-disabled entry))
    (is (> (counting-loader-writes loader) before))))

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(test a-groups-entry-list-keeps-the-expressions-its-rows-own
  ;; A group carries other rows' configurations, and the expressions in them belong
  ;; to those rows' own fibers: the row evaluates its own, and the list the group
  ;; holds keeps the form, which is what a written-back config has to preserve.
  (with-loader (loader)
    (setf (uiop:getenv "CORDIS_LOADER_PROBE") "probe")
    (let* ((outer (entry-tree-create
                   loader
                   (list :name "group"
                         :config (list (list :id "row"
                                             :name "loader-probe"
                                             :config (list
                                                      :value
                                                      (list :expr
                                                            (read-expr
                                                             "(env \"CORDIS_LOADER_PROBE\")"))))))))
           (group (entry-subgroup (entry-tree-resolve loader outer))))
      ;; the row's own fiber evaluated the expression
      (is (equal '(:value "probe") (second (first *loader-seen*))))
      ;; and the group still holds the form, so a written-back config keeps it
      (is (expr-p (getf (getf (first (entry-group-data group)) :config) :value))))))

(test an-entries-configuration-is-interpolated
  ;; The configuration is evaluated against the entry's own context, which is what
  ;; lets a file compute a value from the environment.
  (with-loader (loader)
    (setf (uiop:getenv "CORDIS_LOADER_PROBE") "probe")
    (entry-tree-create
     loader
     (list :name "loader-probe"
           :config (list :value (list :expr
                                      (read-expr "(env \"CORDIS_LOADER_PROBE\")")))))
    (is (equal '(:value "probe") (second (first *loader-seen*))))))

(test a-plugin-reconfigured-at-runtime-is-written-back-to-its-entry
  ;; A plugin that updates its own config has its entry and the tree rewritten,
  ;; which is what keeps a configuration file in step with a running plugin.
  (let* ((root (cordis:make-context))
         (loader (make-instance 'counting-loader :ctx root)))
    (setf *loader-seen* '())
    (let* ((id (entry-tree-create loader '(:name "loader-probe" :config (:level 1))))
           (entry (entry-tree-resolve loader id))
           (before (counting-loader-writes loader)))
      (cordis:fiber-update (entry-fiber entry) '(:level 2))
      (is (equal '(:level 2) (getf (entry-options entry) :config)))
      (is (> (counting-loader-writes loader) before)))))

;;; ---------------------------------------------------------------------------
;;; The service's own behaviour
;;; ---------------------------------------------------------------------------

(test a-dependent-that-asks-to-await-is-parked-while-the-tree-has-tasks
  ;; The `:await` intercept is read from the dependent's own context, so it is the
  ;; dependent's declaration that decides the answer, and work in flight in the
  ;; tree is what makes that answer no.
  (with-loader (loader)
    (let* ((id (entry-tree-create loader '(:name "loader-probe")))
           (entry (entry-tree-resolve loader id))
           (awaiting (cordis:context-intercept (entry-ctx entry) 'loader '(:await t))))
      (is (loader-check loader (entry-ctx entry)))
      (is (loader-check loader awaiting))
      (setf (entry-init-task entry) t)
      (is (loader-check loader (entry-ctx entry)))
      (is (null (loader-check loader awaiting)))
      (setf (entry-init-task entry) nil)
      (is (loader-check loader awaiting)))))

(test the-lifecycle-log-reports-a-plugin-being-applied
  ;; Logging is off unless the tree asks for it.
  (let* ((root (cordis:make-context))
         (loader (make-instance 'loader :ctx root :enable-logs t))
         (quiet-root (cordis:make-context))
         (quiet (make-instance 'loader :ctx quiet-root)))
    (entry-tree-create loader '(:name "loader-probe"))
    (entry-tree-create quiet '(:name "loader-probe"))
    (is (some (lambda (message)
                (and (equal "loader" (cordis:message-name message))
                     (equal "apply" (second (cordis:message-args message)))))
              (cordis:logger-service-buffer (cordis:context-logger-service root))))
    (is (null (cordis:logger-service-buffer
               (cordis:context-logger-service quiet-root))))))
