;;;; provider-file.lisp --- the merged file-backed provider

(in-package #:eikonal.harness.native.settings/tests)

(in-suite settings-suite)

(defun provider-scratch-dir (tag)
  "A fresh directory for TAG under the temporary directory."
  (let ((path (format nil "~a/dsh-settings-provider-~a-~6,'0x"
                      (string-right-trim "/" (namestring (uiop:temporary-directory)))
                      tag (random 1000000))))
    (ensure-directories-exist (uiop:ensure-directory-pathname path))
    path))

(defun provider-at (path)
  "A provider reading PATH."
  (make-instance 'settings-file-service :context (cordis:make-context) :configuration (list :path path)))

(test reads-a-provider-config-plist-into-an-object
  (let* ((plist (list :path "/tmp/explicit.json" :dsh-home "/tmp/home"))
         (config (make-provider-config plist)))
    (is (provider-config-p config))
    (is (equal "/tmp/explicit.json" (provider-config-path config)))
    (is (equal "/tmp/home" (provider-config-dsh-home config)))
    (is (eq config (make-provider-config config)))
    (is (equal (resolve-file-document plist)
               (resolve-file-document config))))
  (let* ((path "/tmp/provider-retains-config.json")
         (provider (make-instance 'settings-file-service :context (cordis:make-context)
                                                 :configuration (list :path path)))
         (config (settings-file-provider-config provider)))
    (is (provider-config-p config))
    (is (equal path (provider-config-path config)))))

(test the-merged-provider-defaults-under-the-harness-home
  (let ((directory (provider-scratch-dir "default")))
    (is (string= (format nil "~a/settings.json" (string-right-trim "/" directory))
                 (resolve-file-document (list :dsh-home directory))))
    ;; An explicit path wins.
    (is (string= "/tmp/explicit.json"
                 (resolve-file-document (list :path "/tmp/explicit.json"
                                              :dsh-home directory))))
    ;; A non-JSON document is refused rather than read as something it is not.
    (let ((caught nil))
      (handler-case (resolve-file-document (list :path "/tmp/settings.yaml"))
        (error () (setf caught t)))
      (is (not (null caught))))))

(test an-absent-document-loads-as-the-empty-object
  (let* ((directory (provider-scratch-dir "absent"))
         (provider (provider-at (format nil "~a/settings.json" directory))))
    (is (eq +empty-object+ (settings-provider-load provider)))
    (is (settings-provider-writable-p provider))
    (is (string= (format nil "~a/settings.json" directory)
                 (settings-provider-document-path provider)))))

(test preparing-a-document-creates-it-owner-only-and-empty
  (let* ((directory (provider-scratch-dir "prepare"))
         (path (format nil "~a/settings.json" directory))
         (provider (provider-at path)))
    (is (string= path (settings-provider-prepare-document provider)))
    (is (uiop:file-exists-p path))
    (is (= #o600 (logand #o777 (sb-posix:stat-mode (sb-posix:stat path)))))
    ;; It is the empty object, not a section.
    (is (eq +empty-object+ (settings-provider-load provider)))))

(test a-persisted-section-is-readable-back
  (let* ((directory (provider-scratch-dir "persist"))
         (path (format nil "~a/settings.json" directory))
         (provider (provider-at path)))
    (settings-provider-persist provider "tui" (list :theme "dark"))
    ;; A fresh provider reads the same section, spelled as the document spells it.
    (let* ((reader (provider-at path))
         (document (settings-provider-load reader)))
      (is (equal "dark" (getf (eikonal.harness.util.json:json-object-field document "tui") :THEME))))
    ;; A second namespace is appended without dropping the first.
    (settings-provider-persist provider "other" (list :x 1))
    (let* ((reader (provider-at path))
           (document (settings-provider-load reader)))
      (is (eikonal.harness.util.json:json-object-field document "tui"))
      (is (eikonal.harness.util.json:json-object-field document "other")))))

(test a-write-folds-in-a-hand-edit-it-has-not-seen
  (let* ((directory (provider-scratch-dir "reconcile"))
         (path (format nil "~a/settings.json" directory))
         (provider (provider-at path)))
    (settings-provider-persist provider "tui" (list :theme "dark"))
    ;; A hand edit adds another namespace behind this provider's back.
    (eikonal.harness.util.atomic-write:write-file-atomic
     path
     (eikonal.harness.util.json:json-stringify (list "hand" (list :Y 2)
                                         "tui" (list :THEME "dark"))))
    ;; The next write keeps the hand-edited namespace.
    (settings-provider-persist provider "tui" (list :theme "light"))
    (let* ((reader (provider-at path))
           (document (settings-provider-load reader)))
      (is (eikonal.harness.util.json:json-object-field document "hand"))
      (is (equal "light" (getf (eikonal.harness.util.json:json-object-field document "tui") :THEME))))))

;;; ---------------------------------------------------------------------------
;;; The one-time legacy import
;;;

(defun write-legacy-file (path text)
  (with-open-file (out path :direction :output :if-exists :supersede
                            :external-format :utf-8)
    (write-string text out))
  path)

(test a-legacy-json-document-becomes-the-providers-document-once
  (let* ((directory (provider-scratch-dir "legacy"))
         (legacy (write-legacy-file (format nil "~a/settings.json" directory)
                                    "{\"tui\":{\"theme\":\"dark\"}}"))
         (target (format nil "~a/target/settings.json" directory))
         (provider (provider-at target)))
    (is (equal '(:imported t) (import-legacy-document provider directory)))
    ;; The section is readable from the provider's own document.
    (let ((document (settings-provider-load provider)))
      (is (equal "dark" (getf (eikonal.harness.util.json:json-object-field document "tui") :THEME))))
    ;; The import created it owner-only.
    (is (= #o600 (logand #o777 (sb-posix:stat-mode (sb-posix:stat target)))))
    ;; A second import is a no-op: the target now exists.
    (is (equal '(:imported nil :reason :present)
               (import-legacy-document (provider-at target) directory)))))

(test a-missing-legacy-document-and-a-yaml-one-are-reported
  (let* ((directory (provider-scratch-dir "legacy-absent"))
         (provider (provider-at (format nil "~a/settings.json" directory))))
    (is (equal '(:imported nil :reason :absent)
               (import-legacy-document provider directory))))
  (let* ((directory (provider-scratch-dir "legacy-yaml")))
    (write-legacy-file (format nil "~a/settings.yaml" directory) "tui:")
    (let ((provider (provider-at (format nil "~a/target.json" directory))))
      (let ((outcome (import-legacy-document provider directory)))
        (is (null (getf outcome :imported)))
        (is (eq :unsupported (getf outcome :reason)))))))

(test a-malformed-legacy-document-leaves-no-target-behind
  (let* ((directory (provider-scratch-dir "legacy-bad"))
         (target (format nil "~a/target/settings.json" directory)))
    (write-legacy-file (format nil "~a/settings.json" directory) "{ not json")
    (let ((provider (provider-at target)))
      (let ((caught nil))
        (handler-case (import-legacy-document provider directory)
          (error () (setf caught t)))
        (is (not (null caught))))
      ;; Nothing was created.
      (is (not (uiop:file-exists-p target))))))
