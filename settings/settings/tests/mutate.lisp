;;;; mutate.lisp --- path-addressed writes, write-input validation, and revisions

(in-package #:eikonal.harness.settings.settings/tests)

(in-suite settings-suite)

(defun keyed-provider (&optional (section '()))
  "A provider whose document holds one `keyed` section."
  (let ((ctx (booted (list :doc (if section (keyed-doc section) '())))))
    (settings-register (cordis:context-get ctx 'settings) ctx "keyed" +keyed-schema+)
    (cordis:context-get ctx 'settings)))

(defun descriptor-for (provider ns)
  "The descriptor PROVIDER reports for NS."
  (find ns (settings-describe provider) :key #'settings-descriptor-ns :test #'equal))

(defun op (kind path &optional value)
  "One path op, spelled the way SETTINGS-MUTATE takes it."
  (if value
      (list :op kind :path path :value value)
      (list :op kind :path path)))

;;; ---------------------------------------------------------------------------
;;; Path-addressed edits
;;; ---------------------------------------------------------------------------

(test a-mutate-removes-one-field-without-touching-a-secret-the-caller-never-saw
  "The data-loss shape this exists to prevent: a redacted editor names one field."
  (let* ((provider (keyed-provider (list :api-key "sk-stored"
                                         :base-url "https://user"
                                         :reasoning "high"))))
    (let ((stripped (find "keyed" (settings-describe provider (list :redact-secrets t))
                          :key #'settings-descriptor-ns :test #'equal)))
      (is (same (list :base-url "https://user" :reasoning "high")
                (settings-descriptor-user stripped))))
    (settings-mutate provider "keyed" (vector (op :unset #(:base-url))))
    (is (same (list :api-key "sk-stored" :reasoning "high")
              (settings-descriptor-user (descriptor-for provider "keyed"))))))

(test a-mutate-applies-set-and-unset-in-one-write-in-order
  "Later ops observe earlier ones."
  (let ((provider (keyed-provider (list :api-key "sk-stored" :base-url "https://old"))))
    (settings-mutate provider "keyed"
                     (vector (op :set #(:base-url) "https://new")
                             (op :set #(:reasoning) "low")
                             (op :unset #(:reasoning))))
    (is (same (list :api-key "sk-stored" :base-url "https://new")
              (settings-descriptor-user (descriptor-for provider "keyed"))))))

(test a-mutate-derives-from-the-section-an-earlier-write-committed
  "It reads the section as it stands, not the one the caller last saw."
  (let ((provider (keyed-provider (list :api-key "sk-stored"))))
    (settings-update provider "keyed" (list :base-url "https://first" :reasoning "high"))
    (settings-mutate provider "keyed" (vector (op :unset #(:reasoning))))
    (is (same (list :api-key "sk-stored" :base-url "https://first")
              (settings-descriptor-user (descriptor-for provider "keyed"))))))

(test a-mutate-creates-intermediate-objects-and-leaves-an-absent-unset-alone
  "Setting through a missing path builds it; unsetting through one is a no-op."
  (let ((ctx (booted))
        (provider nil))
    (setf provider (cordis:context-get ctx 'settings))
    (settings-register provider ctx "workspace" +nested-schema+)
    (settings-mutate provider "workspace" (vector (op :set #(:retry :attempts) 5)))
    (is (same (list :retry (list :attempts 5))
              (settings-descriptor-user (descriptor-for provider "workspace"))))
    (settings-mutate provider "workspace" (vector (op :unset #(:missing :deep))))
    (is (same (list :retry (list :attempts 5))
              (settings-descriptor-user (descriptor-for provider "workspace"))))))

(test a-mutate-edits-one-leaf-without-replacing-its-siblings
  "A nested object is patched, not restated."
  (let ((ctx (booted (list :doc (list "workspace"
                                      (list :retry (list :attempts 5 :delay-ms 250)))))))
    (settings-register (cordis:context-get ctx 'settings) ctx "workspace" +nested-schema+)
    (settings-mutate (cordis:context-get ctx 'settings) "workspace"
                     (vector (op :set #(:retry :delay-ms) 900)))
    (is (same (list :retry (list :attempts 5 :delay-ms 900))
              (settings-descriptor-user
               (descriptor-for (cordis:context-get ctx 'settings) "workspace"))))))

(test the-empty-path-addresses-the-section-itself
  "It replaces the whole section, and unsetting it leaves the empty object."
  (let ((provider (keyed-provider (list :api-key "sk-stored" :base-url "https://user"))))
    (settings-mutate provider "keyed" (vector (op :set #() (list :reasoning "low"))))
    (is (same (list :reasoning "low")
              (settings-descriptor-user (descriptor-for provider "keyed"))))
    (settings-mutate provider "keyed" (vector (op :unset #())))
    (let ((descriptor (descriptor-for provider "keyed")))
      (is (member :user descriptor))
      (is (eq +empty-object+ (settings-descriptor-user descriptor))))))

(test a-non-object-at-the-section-root-is-refused-and-changes-nothing
  "Only an object can be a section."
  (let ((provider (keyed-provider (list :api-key "sk-stored"))))
    (is (search "setting the section root requires a plain object"
                (error-text (lambda () (settings-mutate provider "keyed"
                                                        (vector (op :set #() "a whole section")))))))
    (is (same (list :api-key "sk-stored")
              (settings-descriptor-user (descriptor-for provider "keyed"))))))

(test malformed-ops-are-refused-before-anything-is-written
  "The op list, each op, and each path are all judged up front."
  (let ((provider (keyed-provider (list :api-key "sk-stored"))))
    (is (search "must be an array of path ops"
                (error-text (lambda () (settings-mutate provider "keyed"
                                                        (list :op :unset :path #(:api-key)))))))
    (is (search "must be {:op :set|:unset, :path}"
                (error-text (lambda () (settings-mutate provider "keyed"
                                                        (vector (list :op :delete)))))))
    (is (search "op paths must be arrays of property keys"
                (error-text (lambda () (settings-mutate provider "keyed"
                                                        (vector (op :unset #("a" 1))))))))
    (is (same (list :api-key "sk-stored")
              (settings-descriptor-user (descriptor-for provider "keyed"))))))

(test a-value-lossless-json-cannot-represent-is-refused-with-its-path
  "A ratio, a function, a hash table, and a cycle all name where they are."
  (let ((provider (keyed-provider (list :api-key "sk-stored"))))
    (flet ((refuse (value)
             (error-text (lambda () (settings-update provider "keyed"
                                                     (list :base-url value))))))
      (is (search "found a ratio at $.base-url" (refuse 1/2)))
      (is (search "found a function at $.base-url" (refuse (lambda () 1))))
      (is (search "found a hash table at $.base-url" (refuse (make-hash-table))))
      (is (search "found a non-finite number at $.base-url"
                  (refuse sb-ext:double-float-positive-infinity))))
    (is (search "must contain only JSON-compatible data"
                (error-text (lambda ()
                              (settings-mutate provider "keyed"
                                               (vector (op :set #(:base-url) 1/2)))))))
    (let ((cyclic (list :self nil)))
      (setf (getf cyclic :self) cyclic)
      (is (search "found a circular reference at $.base-url.self"
                  (error-text (lambda () (settings-update provider "keyed"
                                                          (list :base-url cyclic)))))))
    (is (same (list :api-key "sk-stored")
              (settings-descriptor-user (descriptor-for provider "keyed"))))))

;;; ---------------------------------------------------------------------------
;;; Revision and conflict detection
;;; ---------------------------------------------------------------------------

(test a-write-whose-expected-revision-is-stale-is-refused
  "Two editors hold revision 0; the first to land wins and the second is told."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings)))
    (settings-register provider ctx "rev" +revision-schema+)
    (let ((opened (settings-descriptor-revision (descriptor-for provider "rev"))))
      (is (= 0 opened))
      (settings-update provider "rev" (list :b "from-tab-b") opened)
      (let ((condition (caught (lambda () (settings-update provider "rev"
                                                           (list :a "from-tab-a") opened)))))
        (is (typep condition 'settings-conflict-error))
        (is (string= +settings-conflict-code+ (settings-conflict-error-code condition)))
        (is (= 0 (settings-conflict-error-expected condition)))
        (is (= 1 (settings-conflict-error-actual condition)))
        (is (search "changed since it was read (expected revision 0, now 1)"
                    (princ-to-string condition))))
      (is (same (list :b "from-tab-b")
                (settings-descriptor-user (descriptor-for provider "rev")))))))

(test a-write-with-no-expectation-is-accepted
  "Nothing is compared when the caller states no revision."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings)))
    (settings-register provider ctx "rev" +revision-schema+)
    (settings-update provider "rev" (list :b "one"))
    (settings-update provider "rev" (list :b "two"))
    (is (= 2 (settings-descriptor-revision (descriptor-for provider "rev"))))))

(test a-raw-change-with-an-unchanged-resolved-value-is-still-announced
  "Storing an override equal to the default changes what the document says."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (documents '())
         (resolved '()))
    (settings-register provider ctx "rev" +revision-schema+)
    (cordis:context-on ctx 'settings/document-updated
                       (lambda (ns revision) (push (list ns revision) documents)))
    (cordis:context-on ctx 'settings/updated
                       (lambda (ns next prev source)
                         (declare (ignore next prev source))
                         (push ns resolved)))
    (settings-update provider "rev" (list :a "base-a"))
    (is (same (list (list "rev" 1)) (nreverse documents)))
    (is (null resolved))
    (is (same (list :a "base-a")
              (settings-descriptor-user (descriptor-for provider "rev"))))))

(test an-identical-section-does-not-move-the-revision
  "Writing back what is already stored is not a change."
  (let* ((ctx (booted (list :doc (list "rev" (list :b "same")))))
         (provider (cordis:context-get ctx 'settings))
         (documents '()))
    (settings-register provider ctx "rev" +revision-schema+)
    (cordis:context-on ctx 'settings/document-updated
                       (lambda (ns revision)
                         (declare (ignore revision))
                         (push ns documents)))
    (settings-update provider "rev" (list :b "same"))
    (is (null documents))
    (is (= 0 (settings-descriptor-revision (descriptor-for provider "rev"))))))

(test an-external-edit-moves-the-revision-and-refuses-a-stale-editor
  "A document change the provider publishes counts exactly like a write."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (documents '()))
    (settings-register provider ctx "rev" +revision-schema+)
    (cordis:context-on ctx 'settings/document-updated
                       (lambda (ns revision) (push (list ns revision) documents)))
    (push-external provider (list "rev" (list :b "edited on disk")))
    (is (same (list (list "rev" 1)) (nreverse documents)))
    (is (typep (caught (lambda () (settings-update provider "rev" (list :b "stale") 0)))
               'settings-conflict-error))))

(test the-revision-moves-past-a-stored-section-that-was-not-an-object
  "A hand-edited scalar keeps the last good value, and the repair still announces."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (documents '()))
    (settings-register provider ctx "rev" +revision-schema+)
    (capture-logger-warnings ctx)
    (settings-publish provider (list "rev" "not a section"))
    (cordis:context-on ctx 'settings/document-updated
                       (lambda (ns revision) (push (list ns revision) documents)))
    (settings-publish provider (list "rev" (list :b "repaired by hand")))
    (is (same (list (list "rev" 1)) (nreverse documents)))
    (is (warned-about-p "keeping last good \"rev\""))))

(test a-throwing-document-listener-is-contained-and-the-rest-run
  "The raw listener list is walked, so the one behind the throw still runs."
  (let* ((ctx (booted))
         (provider (cordis:context-get ctx 'settings))
         (seen '()))
    (settings-register provider ctx "rev" +revision-schema+)
    (capture-logger-warnings ctx)
    (cordis:context-on ctx 'settings/document-updated
                       (lambda (ns revision)
                         (declare (ignore ns revision))
                         (error "document listener boom")))
    (cordis:context-on ctx 'settings/document-updated
                       (lambda (ns revision)
                         (declare (ignore ns))
                         (push revision seen)))
    (settings-update provider "rev" (list :b "one"))
    (settings-update provider "rev" (list :b "two"))
    (is (same (list 1 2) (nreverse seen)))
    (is (warned-about-p "document listener boom"))))
