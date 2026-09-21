;;;; file.lisp --- the file-backed provider

(in-package #:dsh.settings.settings-file/tests)

(in-suite settings-file-suite)

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a section holding an array
would never match what the provider wrote.  Strings it already compares character
by character.

A section read back from the document is compared in its on-disk spelling: its
keys are the strings the JSON reader produced, not the keywords the seam resolved
with, so a test states them as strings and pins the spelling a user sees."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

;;; ---------------------------------------------------------------------------
;;; The resolved spec
;;; ---------------------------------------------------------------------------

(test the-spec-defaults-the-document-under-the-configured-harness-home
  "An explicit path wins; otherwise the document is `settings.json` in the home."
  (let ((directory (make-scratch-dir)))
    (is (string= (document-path directory)
                 (resolve-spec (list :dsh-home directory))))
    (is (string= (format nil "~a/settings.json" (strip-slashes directory))
                 (resolve-spec (list :dsh-home (format nil "~a/" directory)))))
    (is (string= (document-path directory "explicit.json")
                 (resolve-spec (list :path (document-path directory "explicit.json")
                                     :dsh-home "/tmp/ignored"))))
    ;; A relative path resolves against the working directory, as `path.resolve` does.
    (is (string= (format nil "~a/relative.json"
                         (strip-slashes (namestring (uiop:getcwd))))
                 (resolve-spec (list :path "relative.json"))))))

(test an-unsupported-extension-is-refused
  "This port reads JSON only, and says so rather than reading YAML as something else."
  (let ((directory (make-scratch-dir)))
    (dolist (name '("settings.yaml" "settings.yml" "settings.toml" "settings"))
      (is (search "not supported"
                  (error-text (lambda () (resolve-spec
                                          (list :path (document-path directory name))))))))))

;;; ---------------------------------------------------------------------------
;;; Mount and reads
;;; ---------------------------------------------------------------------------

(test an-absent-document-mounts-as-no-sections
  "The file is not required, and the provider reports itself writable."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" (theme-schema)
                                   (list :base (list :font-size 16)))))
    (is (same (list :theme "dark" :font-size 16) (settings-scope-get scope)))
    (is (eq t (settings-provider-writable-p provider)))
    (is (string= path (settings-provider-document-path provider)))))

(test a-json-document-is-read-as-sections
  "A section's keys are the port's hyphenated configuration keys."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-text path "{\"ui-theme\":{\"font-size\":18}}")
    (let* ((ctx (boot (list :path path)))
           (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                     "ui-theme" (theme-schema))))
      (is (same (list :theme "dark" :font-size 18) (settings-scope-get scope))))))

(test an-empty-document-reads-as-no-sections
  "A freshly materialized document holds nothing, which is not a parse failure."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-text path "")
    (let* ((ctx (boot (list :path path)))
           (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                     "ui-theme" (theme-schema))))
      (is (same (list :theme "dark" :font-size 14) (settings-scope-get scope))))))

(test a-mount-fails-loud-on-an-unreadable-document
  "An existing document that cannot be read must not be silently ignored."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-text path "{}")
    (sb-posix:chmod path #o000)
    (unwind-protect
         (is (not (null (boot-error (list :path path)))))
      (sb-posix:chmod path #o600))))

(test a-mount-fails-loud-when-the-document-path-names-a-directory
  "A directory where the document should be is a failure, not absence."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (ensure-directories-exist (uiop:ensure-directory-pathname path))
    (is (not (null (boot-error (list :path path)))))))

(test a-mount-fails-loud-on-unparsable-json
  "A document that exists and cannot be parsed fails the mount."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-text path "{\"ui-theme\": [unclosed")
    (is (not (null (boot-error (list :path path)))))))

(test a-mount-fails-loud-when-the-root-is-not-a-map-of-sections
  "A JSON array or scalar root is refused with the reason."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (dolist (text '("[1, 2]" "\"a string\"" "null"))
      (write-text path text)
      (let ((error (boot-error (list :path path))))
        (is (not (null error)))
        (is (search "map of namespace sections" (princ-to-string error)))))))

;;; ---------------------------------------------------------------------------
;;; prepareDocument
;;; ---------------------------------------------------------------------------

(test prepare-materializes-an-absent-owner-only-document
  "The directory is 0700, the file 0600 and empty, and the value is unchanged."
  (let* ((directory (make-scratch-dir))
         (path (format nil "~a/nested/settings.json" directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'settings))
         (scope (settings-register provider ctx "ui-theme" (theme-schema))))
    (is (string= path (settings-provider-prepare-document provider)))
    (is (string= "" (read-text path)))
    (is (= #o600 (permission-bits path)))
    (is (= #o700 (permission-bits (format nil "~a/nested" directory))))
    (is (same (list :theme "dark" :font-size 14) (settings-scope-get scope)))))

(test prepare-leaves-an-existing-document-alone
  "A document that is already there keeps its own content."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (contents "{\"ui-theme\":{\"theme\":\"light\"}}"))
    (write-text path contents)
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'settings)))
      (is (string= path (settings-provider-prepare-document provider)))
      (is (string= contents (read-text path))))))

;;; ---------------------------------------------------------------------------
;;; Persist
;;; ---------------------------------------------------------------------------

(test a-write-creates-the-document-owner-only-and-leaves-no-temp-artifact
  "The replacement is atomic, so the directory holds the document and nothing else."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                   "ui-theme" (theme-schema))))
    (settings-scope-update scope (list :theme "light"))
    (is (same (list "theme" "light") (theme-section path)))
    (is (= #o600 (permission-bits path)))
    (is (same (list "settings.json")
              (mapcar #'file-namestring (uiop:directory-files (uiop:ensure-directory-pathname
                                                               directory)))))))

(test a-write-replaces-a-symlink-at-the-document-path-rather-than-following-it
  "A name this process does not control cannot redirect the write.

The victim holds a well-formed document, because the write reconciles from disk
before it renders: a symlink at the document path is read first and then replaced
by the atomic commit, so the file it pointed at keeps its content."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (victim (format nil "~a/victim.json" directory))
         (precious "{\"elsewhere\":{\"keep\":1}}"))
    (write-text victim precious)
    (sb-posix:symlink victim path)
    (let* ((ctx (boot (list :path path)))
           (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                     "ui-theme" (theme-schema))))
      (settings-scope-update scope (list :theme "light"))
      (is (string= precious (read-text victim)))
      (is (not (symlink-p path)))
      (is (same (list "theme" "light") (theme-section path)))
      (is (same (list "keep" 1) (theme-section path "elsewhere"))))))

(test two-namespaces-share-one-document-without-losing-each-other
  "Every write renders the whole document, so a sibling section survives."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'settings))
         (alpha (settings-register provider ctx "alpha" (theme-schema)))
         (beta (settings-register provider ctx "beta" (theme-schema))))
    (settings-scope-update alpha (list :theme "light"))
    (settings-scope-update beta (list :font-size 20))
    (is (same (list "theme" "light") (theme-section path "alpha")))
    (is (same (list "font-size" 20) (theme-section path "beta")))
    (is (same (list :theme "light" :font-size 14) (settings-scope-get alpha)))
    (is (same (list :theme "dark" :font-size 20) (settings-scope-get beta)))))

(test a-document-round-trips-including-a-section-nobody-owns
  "A section belonging to an unloaded plugin is preserved, not dropped."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-text path "{\"other\":{\"keep\":true}}")
    (let* ((ctx (boot (list :path path)))
           (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                     "ui-theme" (theme-schema))))
      (settings-scope-update scope (list :theme "light"))
      (is (same (list "theme" "light") (theme-section path)))
      (is (same (list "keep" t) (theme-section path "other"))))))

(test a-write-folds-in-an-on-disk-edit-this-process-has-not-observed
  "The read-modify-write cannot resurrect a document it never read."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                   "ui-theme" (theme-schema))))
    (settings-scope-update scope (list :theme "light"))
    ;; Another writer adds a section behind this process's back.
    (write-text path "{\"ui-theme\":{\"theme\":\"light\"},\"elsewhere\":{\"keep\":1}}")
    (settings-scope-update scope (list :font-size 18))
    (is (same (list "keep" 1) (theme-section path "elsewhere")))
    (is (same (list "theme" "light" "font-size" 18) (theme-section path)))))

(test a-write-fails-loud-on-an-unparsable-document-rather-than-overwriting-it
  "A hand edit that does not parse is never silently replaced."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                   "ui-theme" (theme-schema)))
         (broken "{\"ui-theme\": [unclosed"))
    (settings-scope-update scope (list :theme "light"))
    (write-text path broken)
    (is (not (null (error-text (lambda () (settings-scope-update scope
                                                                 (list :font-size 18)))))))
    (is (string= broken (read-text path)))))

(test a-failed-persist-does-not-poison-later-writes
  "The document path becoming a directory fails one write, not the provider."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (backup (format nil "~a/committed.json" directory))
         (ctx (boot (list :path path)))
         (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                   "ui-theme" (theme-schema))))
    (settings-scope-update scope (list :theme "light"))
    (sb-posix:rename path backup)
    (ensure-directories-exist (uiop:ensure-directory-pathname path))
    (is (not (null (error-text (lambda () (settings-scope-update scope
                                                                 (list :theme "dark")))))))
    (sb-posix:rmdir path)
    (sb-posix:rename backup path)
    (is (same (list "theme" "light") (theme-section path)))
    (settings-scope-update scope (list :theme "dark"))
    (is (same (list "theme" "dark") (theme-section path)))))

(test a-comment-free-document-is-the-empty-object
  "An empty file and a `{}` file both read as no sections."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-text path "{}")
    (let* ((ctx (boot (list :path path)))
           (scope (settings-register (cordis:context-get ctx 'settings) ctx
                                     "ui-theme" (theme-schema))))
      (settings-scope-update scope (list :theme "light"))
      (is (same (list "theme" "light") (theme-section path))))))
