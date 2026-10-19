;;;; local.lisp --- the reference half: layering, validation, and writes

(in-package #:eikonal.harness.credentials.credentials-local/tests)

(in-suite credentials-local-suite)

;;; ---------------------------------------------------------------------------
;;; Resolving the document path
;;; ---------------------------------------------------------------------------

(test the-document-defaults-to-the-harness-home
  "The name says JSON because that is the format this port reads."
  (is (string= "/custom/home/.credentials.json"
               (resolve-spec (list :dsh-home "/custom/home")))))

(test an-explicit-path-wins-and-a-yaml-path-is-refused
  (is (string= "/etc/dsh/creds.json"
               (resolve-spec (list :path "/etc/dsh/creds.json" :dsh-home "/ignored"))))
  ;; A refused extension is better than reading a document as a format it is not.
  (is (search "extension \".yaml\" is not supported"
              (error-text (lambda () (resolve-spec (list :path "/etc/dsh/creds.yaml")))))))

;;; ---------------------------------------------------------------------------
;;; Reads
;;; ---------------------------------------------------------------------------

(test an-absent-document-is-an-empty-writable-store
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (is (null (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
    (is (same (list :configured nil :writable t)
              (credential-describe provider (credential-ref "DSH_CRED_TEST"))))))

(test a-blank-or-empty-document-is-an-empty-store
  (dolist (text (list "" (format nil "   ~%")))
    (let* ((directory (make-scratch-dir))
           (path (document-path directory)))
      (write-document path text)
      (let* ((ctx (boot (list :path path)))
             (provider (cordis:context-get ctx 'credentials)))
        (is (null (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))))))

(test the-document-serves-its-reference-entries
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path
                    "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"plain\",\"DSH_CRED_OTHER\":\"with space\"}}")
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "plain" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
      (is (same (list :value "with space" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_OTHER"))))
      (is (same (list :configured t :source "file" :writable t)
                (credential-describe provider (credential-ref "DSH_CRED_TEST")))))))

;;; ---------------------------------------------------------------------------
;;; The layer ladder
;;; ---------------------------------------------------------------------------

(test the-inherited-environment-wins-read-only-over-the-document
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"from-file\"}}")
    (let* ((ctx (boot (list :path path)
                      (environment :process '(("DSH_CRED_TEST" . "from-env")))))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "from-env" :source "env")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
      (is (same (list :configured t :source "env" :writable nil)
                (credential-describe provider (credential-ref "DSH_CRED_TEST"))))
      (is (search "launching environment"
                  (error-text (lambda ()
                                (credential-set provider (credential-ref "DSH_CRED_TEST") "next")))))
      (is (search "shadowed"
                  (error-text (lambda ()
                                (credential-unset provider (credential-ref "DSH_CRED_TEST")))))))))

(test an-empty-environment-value-is-absent-and-falls-through
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"stored\"}}")
    (let* ((ctx (boot (list :path path)
                      (environment :process '(("DSH_CRED_TEST" . "")))))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "stored" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST")))))))

(test the-stored-value-beats-the-user-dotenv
  "A key a configuration surface writes takes effect immediately."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"stored\"}}")
    (let* ((ctx (boot (list :path path)
                      (environment :user '(("DSH_CRED_TEST" . "older-user-env")))))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "stored" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
      (is (same (list :configured t :source "file" :writable t)
                (credential-describe provider (credential-ref "DSH_CRED_TEST"))))
      (credential-set provider (credential-ref "DSH_CRED_TEST") "rotated")
      (is (same (list :value "rotated" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST")))))))

(test the-user-dotenv-is-served-only-when-nothing-is-stored
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory (environment :user '(("DSH_CRED_TEST" . "from-user-env")))))
         (provider (cordis:context-get ctx 'credentials)))
    (is (same (list :value "from-user-env" :source "user-env")
              (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
    ;; Writable: storing a key replaces it as the effective one.
    (is (same (list :configured t :source "user-env" :writable t)
              (credential-describe provider (credential-ref "DSH_CRED_TEST"))))))

(test the-project-dotenv-outranks-the-user-one-but-never-the-store
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (layers (environment :project '(("DSH_CRED_TEST" . "from-project"))
                              :user '(("DSH_CRED_TEST" . "from-user")))))
    (let* ((ctx (boot (list :path path) layers))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "from-project" :source "project-env")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
      (is (same (list :configured t :source "project-env" :writable t)
                (credential-describe provider (credential-ref "DSH_CRED_TEST")))))
    (write-document path "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"stored\"}}")
    (let* ((ctx (boot (list :path path) layers))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "stored" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST")))))))

;;; ---------------------------------------------------------------------------
;;; Refusals at boot
;;; ---------------------------------------------------------------------------

(test a-document-other-users-can-read-is-refused-before-it-is-read
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"leaked\"}}")
    (sb-posix:chmod path #o644)
    (is (search "readable beyond its owner (mode 644)"
                (error-text (lambda () (boot (list :path path))))))))

(test a-parent-component-that-is-a-file-is-not-absence
  ;; The kernel raises ENOTDIR before any \"does it exist\" answer could be given,
  ;; so a misconfigured path surfaces rather than reading as an empty store.
  (let* ((directory (make-scratch-dir))
         (occupied (format nil "~a/occupied" directory)))
    (write-text occupied "a regular file\n")
    (let ((condition (boot-error (list :path (format nil "~a/.credentials.json" occupied)))))
      (is (typep condition 'sb-posix:syscall-error))
      (is (= sb-posix:enotdir (sb-posix:syscall-errno condition))))))

(test a-directory-where-the-document-should-be-fails-the-launch
  ;; 0700 so the owner-only check passes and the *read* is what fails — the
  ;; failure the original's EISDIR case pins.  A directory at the umask's mode
  ;; would fail at the mode check instead, and the test would pass for a reason
  ;; that has nothing to do with reading.
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (ensure-directories-exist (format nil "~a/" path))
    (sb-posix:chmod path #o700)
    (let ((condition (boot-error (list :path path))))
      (is (not (null condition)))
      (is (not (typep condition 'document-mode-error)))
      (is (search "directory" (princ-to-string condition))))))

(test a-numeric-version-spelled-as-a-float-is-the-same-version
  "`{\"version\":1.0}' is the version this build reads: the original compares with
`!==' against the number 1, and `1.0 === 1' in JavaScript."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{\"version\":1.0,\"refs\":{\"DSH_CRED_TEST\":\"stored\"}}")
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value "stored" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST")))))))

(test every-document-validation-refusal-is-a-boot-failure
  ;; An ignored entry would read as \"the secret I stored has no effect\", so
  ;; everything below rejects the launch rather than being skipped.
  (dolist (case (list
                 (list "\"just a string\"" "must be a mapping")
                 (list "[\"DSH_CRED_TEST\"]" "must be a mapping")
                 (list "{\"DSH_CRED_TEST\":[\"nope\"]}" "nest the existing 1 entry under")
                 (list "{\"DSH_CRED_TEST\":\"a\",\"DSH_CRED_OTHER\":[\"b\"]}"
                       "nest the existing 2 entries under")
                 (list "{\"DSH_CRED_TEST\":\"\"}" "pre-release flat layout")
                 (list "{\"not-a-ref\":\"value\"}" "pre-release flat layout")
                 (list "{\"version\":2,\"refs\":{}}" "declares version 2; this build reads version 1")
                 (list "{\"version\":2.0,\"refs\":{}}" "declares version 2.0; this build reads version 1")
                 (list "{\"version\":1,\"secrets\":{}}" "unknown top-level key \"secrets\"")
                 (list "{\"version\":1,\"refs\":\"nope\"}" "\"refs\" in")
                 (list "{\"version\":1,\"refs\":{\"not-a-ref\":\"value\"}}" "credential ref")
                 (list "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":123}}" "must be a string")
                 (list "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"\"}}" "is empty")
                 (list "{\"version\":1,\"records\":{\"codex\":{\"kind\":\"grant\",\"payload\":1}}}"
                       "must be \"<scope>/<id>\"")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/codex\":\"token\"}}"
                       "must be a mapping")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/codex\":{\"payload\":1}}}"
                       "has no kind")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/codex\":{\"kind\":\"token\"}}}"
                       "unknown kind \"token\"")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/codex\":{\"kind\":\"grant\",\"payload\":1,\"extra\":2}}}"
                       "unknown field \"extra\"")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/codex\":{\"kind\":\"grant\"}}}"
                       "has no payload")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/acme\":{\"kind\":\"api-key\",\"key\":\"\"}}}"
                       "non-string or empty key")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/acme\":{\"kind\":\"api-key\",\"env\":\"nope\"}}}"
                       "non-mapping env")
                 (list "{\"version\":1,\"records\":{\"llm-pi-ai/acme\":{\"kind\":\"api-key\",\"env\":{\"AWS_PROFILE\":\"\"}}}}"
                       "env \"AWS_PROFILE\" in")
                 (list "{\"DSH_CRED_TEST\": \"unterminated" "invalid document")))
    (destructuring-bind (text needle) case
      (let* ((directory (make-scratch-dir))
             (path (document-path directory)))
        (write-document path text)
        (let ((message (error-text (lambda () (boot (list :path path))))))
          (is (search needle message)
              (format nil "~s should name ~s but said ~s" text needle message)))))))

(test a-parse-failure-never-quotes-the-offending-line
  ;; The secret sits on the offending line: the JSON reader reports a message and
  ;; a character, never the source text, so a diagnostic cannot leak it.
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (secret "sk-live-DO-NOT-LOG-abcdef123456"))
    (write-document path (format nil "{\"DSH_CRED_TEST\": \"~a" secret))
    (let ((message (error-text (lambda () (boot (list :path path))))))
      (is (search "invalid document" message))
      (is (not (search secret message))))))

;;; ---------------------------------------------------------------------------
;;; Writes
;;; ---------------------------------------------------------------------------

(test set-adds-a-key-to-a-fresh-owner-only-document-and-emits-the-commit
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials))
         (seen (reference-updates ctx)))
    (credential-set provider (credential-ref "DSH_CRED_TEST") "sk-fresh")
    (is (string= "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"sk-fresh\"}}"
                 (read-text path)))
    (is (= #o600 (permission-bits path)))
    (is (same (list :value "sk-fresh" :source "file")
              (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
    (is (same (list "DSH_CRED_TEST") (funcall seen)))))

(test set-patches-one-entry-and-leaves-every-untouched-entry-alone
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path
                    "{\"version\":1,\"refs\":{\"DSH_CRED_OTHER\":\"keep\",\"DSH_CRED_TEST\":\"old\"}}")
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (credential-set provider (credential-ref "DSH_CRED_TEST") "new value!")
      (is (same (list :value "keep" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_OTHER"))))
      (is (string= "{\"version\":1,\"refs\":{\"DSH_CRED_OTHER\":\"keep\",\"DSH_CRED_TEST\":\"new value!\"}}"
                   (read-text path))))))

(test values-no-dotenv-line-could-represent-survive-a-reboot
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (multi-line (format nil "line one~%line two"))
         (mixed-quotes "both ' and \"")
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (credential-set provider (credential-ref "DSH_CRED_TEST") multi-line)
    (credential-set provider (credential-ref "DSH_CRED_OTHER") mixed-quotes)
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :value multi-line :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
      (is (same (list :value mixed-quotes :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_OTHER"))))
      (is (same (list :configured t :source "file" :writable t)
                (credential-describe provider (credential-ref "DSH_CRED_TEST")))))))

(test unset-removes-only-its-own-entry-and-an-absent-unset-is-silent
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path
                    "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"gone\",\"DSH_CRED_OTHER\":\"stays\"}}")
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials))
           (seen (reference-updates ctx)))
      (credential-unset provider (credential-ref "DSH_CRED_TEST"))
      (is (string= "{\"version\":1,\"refs\":{\"DSH_CRED_OTHER\":\"stays\"}}"
                   (read-text path)))
      (credential-unset provider (credential-ref "DSH_CRED_TEST"))
      (is (same (list "DSH_CRED_TEST") (funcall seen))))))

(test unsetting-the-only-entry-leaves-an-empty-mapping
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"only\"}}")
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (credential-unset provider (credential-ref "DSH_CRED_TEST"))
      ;; An emptied section is `{}', not the empty plist the writer spells false.
      (is (string= "{\"version\":1,\"refs\":{}}" (read-text path)))
      (let* ((ctx (boot (list :path path)))
             (provider (cordis:context-get ctx 'credentials)))
        (is (null (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))))))

(test an-empty-value-is-refused
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (is (search "empty value"
                (error-text (lambda ()
                              (credential-set provider (credential-ref "DSH_CRED_TEST") "")))))))

(test a-write-fails-loud-when-the-document-became-invalid
  ;; An external editor left the document unparsable: the read-modify-write must
  ;; refuse rather than overwrite content it cannot understand.
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (write-document path "{\"DSH_CRED_TEST\": \"unterminated")
    (is (search "invalid document"
                (error-text (lambda ()
                              (credential-set provider (credential-ref "DSH_CRED_TEST") "lands")))))
    (is (search "invalid document"
                (error-text (lambda ()
                              (credential-unset provider (credential-ref "DSH_CRED_TEST"))))))))

(test a-write-folds-an-unobserved-external-edit-instead-of-overwriting-it
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials))
         (seen (reference-updates ctx)))
    (credential-set provider (credential-ref "DSH_REVIEW_ALPHA") "one")
    ;; The external edit landed on disk with no watcher to report it.
    (write-document path
                    "{\"version\":1,\"refs\":{\"DSH_REVIEW_ALPHA\":\"one\",\"DSH_REVIEW_BETA\":\"external\"}}")
    (credential-set provider (credential-ref "DSH_REVIEW_ALPHA") "two")
    (let ((text (read-text path)))
      (is (search "DSH_REVIEW_BETA" text))
      (is (search "\"two\"" text)))
    ;; The fold published the unobserved entry before the write's own commit.
    (is (same (list "DSH_REVIEW_ALPHA" "DSH_REVIEW_BETA" "DSH_REVIEW_ALPHA")
              (funcall seen)))
    (is (same (list :value "external" :source "file")
              (credential-resolve provider (credential-ref "DSH_REVIEW_BETA"))))))

(test two-providers-writing-one-document-keep-both-entries
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (first (boot (list :path path)))
         (second (boot (list :path path))))
    (dotimes (index 3)
      (credential-set (cordis:context-get first 'credentials)
                      (credential-ref "DSH_REVIEW_ALPHA")
                      (princ-to-string (1+ index)))
      (credential-set (cordis:context-get second 'credentials)
                      (credential-ref "DSH_REVIEW_BETA")
                      (princ-to-string (1+ index))))
    (let* ((third (boot (list :path path)))
           (provider (cordis:context-get third 'credentials)))
      (is (same (list :value "3" :source "file")
                (credential-resolve provider (credential-ref "DSH_REVIEW_ALPHA"))))
      (is (same (list :value "3" :source "file")
                (credential-resolve provider (credential-ref "DSH_REVIEW_BETA")))))))

(test the-document-directory-is-created-owner-only
  (let* ((directory (make-scratch-dir))
         (home (format nil "~a/home" directory))
         (ctx (boot (list :path (document-path home))))
         (provider (cordis:context-get ctx 'credentials)))
    (credential-set provider (credential-ref "DSH_REVIEW_ALPHA") "one")
    (is (= #o700 (permission-bits home)))))
