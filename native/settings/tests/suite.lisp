;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.settings/tests)

(def-suite settings-suite
  :description "The user-settings seam: registration, resolution, writes, and events.")

(in-suite settings-suite)

;;; ---------------------------------------------------------------------------
;;; Loading
;;; ---------------------------------------------------------------------------

(defun boot (&optional options)
  "Mount the in-memory provider with OPTIONS and answer (VALUES CTX PROVIDER FIBER).

OPTIONS is a plist whose `:doc' is the raw document and `:writable' the write
policy.  The native service is mounted through the adapter, provided under the
consumer-visible `settings' key, so every `context-get' below reaches the object
the tree gives production code."
  (let ((ctx (host:make-context)))
    (multiple-value-bind (provider fiber)
        (eikonal.harness.test-support.settings-testkit:mount-native-settings
         ctx
         :document (getf options :doc)
         :writable (if (member :writable options) (getf options :writable) t))
      (values ctx provider fiber))))

(defun booted (&optional options)
  "Mount the in-memory provider and answer CTX, requiring the service.

A mount that failed signals here rather than answering NIL."
  (multiple-value-bind (ctx provider fiber) (boot options)
    (declare (ignore fiber))
    (unless provider
      (error "the memory settings provider did not mount"))
    ctx))

;;; ---------------------------------------------------------------------------
;;; Observation
;;; ---------------------------------------------------------------------------

(defvar *updates* '()
  "Every `settings/updated` emission the current test's listener recorded, newest first.")

(defun record-updates (ctx)
  "Record every `settings/updated` emission into *UPDATES*."
  (setf *updates* '())
  (host:context-on ctx 'settings/updated
                     (lambda (ns next prev source)
                       (push (list :ns ns :next next :prev prev :source source) *updates*)))
  (values))

(defun recorded-updates ()
  "The recorded emissions, oldest first."
  (nreverse *updates*))

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (host:message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into the observation list.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(test the-setting-write-modes-are-closed
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.util.closed-set:define-closed-dispatch %probe-mode
          (mode) eikonal.harness.native.settings::+setting-write-modes+
        (:merge nil)))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests settings-suite "Harness user-settings seam native port")

;;; ---------------------------------------------------------------------------
;;; The legacy import plan
;;;

(test legacy-sections-keep-their-name-unless-they-were-renamed
  (is (equal "ui-settings" (legacy-section-entry "ui-developer-tools" :unix)))
  (is (equal "ui-settings-general" (legacy-section-entry "ui-onboarding" :unix)))
  (is (equal "tui" (legacy-section-entry "tui" :unix))))

(test the-shell-section-follows-the-platform
  (is (equal "bash-sandbox" (legacy-section-entry "shell" :unix)))
  (is (equal "pwsh-sandbox" (legacy-section-entry "shell" :windows))))

(test a-plan-keeps-the-document-order
  (let ((plan (legacy-import-plan '(("ui-developer-tools" . (("a" . 1)))
                                    ("shell" . (("b" . 2)))
                                    ("tui" . ()))
                                  :platform :unix)))
    (is (equal '("ui-settings" "bash-sandbox" "tui")
               (mapcar (lambda (row) (getf row :entry)) plan)))
    ;; The values travel unchanged, and an empty section is still planned.
    (is (equal '(("a" . 1)) (getf (first plan) :values)))
    (is (null (getf (third plan) :values)))))

(test the-import-renames-the-document-before-reading-it
  (is (legacy-import-kept-p "/home/u/settings.yaml" (lambda (path) (declare (ignore path)) t)))
  (is (not (legacy-import-kept-p "/home/u/settings.yaml" (lambda (path) (declare (ignore path)) nil))))
  (is (equal "/home/u/settings.yaml.imported"
             (legacy-imported-path "/home/u/settings.yaml"))))

;;; ---------------------------------------------------------------------------
;;; The file layer's document shapes
;;;

(test a-section-interns-its-keys-and-keeps-every-atom
  (is (equal '(:THRESHOLD 5 :LABEL "x")
             (section-from-json (list "threshold" 5 "label" "x"))))
  ;; Nested objects and arrays convert too.
  (let ((converted (section-from-json (list "nested" (list "inner" 1)
                                           "list" (vector (list "a" 1))))))
    (is (equal '(:NESTED (:INNER 1)) (list (first converted) (second converted))))
    (is (equalp (vector '(:A 1)) (getf converted :list))))
  ;; The empty object and JSON null survive.
  (is (eq +empty-object+ (section-from-json +empty-object+)))
  (is (eq 'null (section-from-json 'null))))

(test a-document-keeps-namespace-strings
  (let ((document (document-from-json (list "tui" (list "theme" "dark")))))
    ;; The namespace stays the string a namespace is; the section's key is a keyword.
    (is (equal "tui" (first document)))
    (is (equal '(:THEME "dark") (second document)))))

(test the-document-round-trips-through-the-writer
  (let* ((document (list "tui" (list :theme "dark")))
         (json (document-to-json document)))
    (is (equal "tui" (first json)))
    (is (equal :THEME (first (second json))))
    ;; An empty section is `{}', never false.
    (is (eq +empty-object+ (second (document-to-json (list "empty" '())))))
    ;; An empty document is the empty object.
    (is (eq +empty-object+ (document-to-json '())))))

;;; ---------------------------------------------------------------------------
;;; Reconcile and render
;;;

(test a-reconcile-is-a-noop-when-the-text-is-unchanged
  ;; This provider's own last write is unchanged content.
  (is (eq :noop (getf (file-layer-reconcile-action "{}" t "{}") :action)))
  ;; A changed file is published.
  (let ((action (file-layer-reconcile-action "{}" t "{\"tui\":{}}")))
    (is (eq :publish (getf action :action)))
    (is (equal "{\"tui\":{}}" (getf action :text))))
  ;; An absent file publishes the empty document.
  (let ((action (file-layer-reconcile-action "{\"tui\":{}}" nil nil)))
    (is (eq :publish (getf action :action)))
    (is (getf action :empty))))

(test a-write-preserves-the-namespaces-it-does-not-own
  (let ((document (list "tui" (list :theme "dark")
                        "other" (list :x 1))))
    (let ((rendered (file-layer-rendered-document document "tui" (list :theme "light"))))
      (is (equal "tui" (first rendered)))
      (is (equal '(:THEME "light") (second rendered)))
      ;; The other namespace survives in place.
      (is (equal "other" (third rendered)))
      (is (equal '(:X 1) (fourth rendered))))
    ;; A new namespace is appended.
    (let ((rendered (file-layer-rendered-document (list "tui" (list :theme "dark"))
                                                  "new" (list :y 2))))
      (is (equal '("tui" "new") (list (first rendered) (third rendered)))))))

(test an-exclusive-create-is-owner-only-and-idempotent
  (let* ((directory (format nil "/tmp/dsh-settings-file-~a/" (random 1000000)))
         (filename (format nil "~asettings.json" directory)))
    (ensure-directories-exist directory)
    (unwind-protect
         (progn
           ;; The first create answers true and leaves an owner-only file.
           (is (create-exclusive-file filename))
           (is (= #o600 (logand #o777 (sb-posix:stat-mode (sb-posix:stat filename)))))
           ;; A second create answers NIL: the file is already there.
           (is (null (create-exclusive-file filename))))
      (ignore-errors (delete-file filename))
      (ignore-errors (uiop:delete-empty-directory directory)))))

;;; ---------------------------------------------------------------------------
;;; The legacy import's outcome
;;;

(test the-providers-own-document-wins
  (is (equal '(:imported nil :reason :present)
             (legacy-import-outcome t '("settings.json")))))

(test no-legacy-document-is-absent
  (is (equal '(:imported nil :reason :absent)
             (legacy-import-outcome nil '()))))

(test a-legacy-json-document-is-imported
  (is (equal '(:imported t :name "/home/u/settings.json")
             (legacy-import-outcome nil '("/home/u/settings.json")))))

(test a-legacy-yaml-document-is-unsupported-not-misread
  (let ((outcome (legacy-import-outcome nil '("/home/u/settings.yaml"))))
    (is (null (getf outcome :imported)))
    (is (eq :unsupported (getf outcome :reason)))
    (is (equal "/home/u/settings.yaml" (getf outcome :name))))
  ;; The first name present decides, so a JSON document before a YAML one is imported.
  (is (getf (legacy-import-outcome nil '("/home/u/settings.json" "/home/u/settings.yaml"))
            :imported)))
