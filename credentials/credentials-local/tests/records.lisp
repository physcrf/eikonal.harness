;;;; records.lisp --- the record half: storage, mutation, and admission

(in-package #:eikonal.harness.credentials.credentials-local/tests)

(in-suite credentials-local-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun put (provider key record)
  "Store RECORD under KEY outright; the seam offers only the modify path."
  (credential-modify-record provider key (lambda (current)
                                           (declare (ignore current))
                                           record)))

(defun record-path (directory)
  (document-path directory))

;;; ---------------------------------------------------------------------------
;;; Storage
;;; ---------------------------------------------------------------------------

(test a-grant-payload-comes-back-exactly-as-its-owner-wrote-it
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (payload (list "type" "oauth" "access" "at" "expires" 1786000000000))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload payload))
    (is (same (list :kind :grant :payload payload)
              (credential-read-record provider "llm-pi-ai/openai-codex")))
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :kind :grant :payload payload)
                (credential-read-record provider "llm-pi-ai/openai-codex"))))))

(test an-api-key-record-with-neither-key-nor-environment-is-configured
  ;; The owner confirmed this route authenticates from its own ambient
  ;; discovery.  That is a stored decision, not a blank.
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/amazon-bedrock" (list :kind :api-key))
    (is (same (list :configured t :kind :api-key :writable t)
              (credential-describe-record provider "llm-pi-ai/amazon-bedrock")))
    (is (same (list :kind :api-key)
              (credential-read-record provider "llm-pi-ai/amazon-bedrock")))))

(test an-absent-record-is-unconfigured-but-writable
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (is (same (list :configured nil :writable t)
              (credential-describe-record provider "llm-pi-ai/openai-codex")))
    (is (null (credential-read-record provider "llm-pi-ai/openai-codex")))))

(test an-api-key-record-stores-environment-values-beside-a-key
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/amazon-bedrock"
         (list :kind :api-key :env (list "AWS_PROFILE" "prod")))
    (is (same (list :kind :api-key :env (list "AWS_PROFILE" "prod"))
              (credential-read-record provider "llm-pi-ai/amazon-bedrock")))))

(test references-and-records-share-one-document-without-disturbing-each-other
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (credential-set provider (credential-ref "DSH_RECORDS_KEY") "sk-live")
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "token" "t")))
    (is (string= (format nil "{\"version\":1,\"refs\":{\"DSH_RECORDS_KEY\":\"sk-live\"},~
\"records\":{\"llm-pi-ai/openai-codex\":{\"kind\":\"grant\",\"payload\":{\"token\":\"t\"}}}}")
                 (read-text path)))
    (is (same (list :value "sk-live" :source "file")
              (credential-resolve provider (credential-ref "DSH_RECORDS_KEY"))))))

(test every-record-shape-reads-back-off-disk
  ;; Written by hand rather than through the API: this is the parse path, and an
  ;; api-key record is legal with a key, with environment values, with both, or
  ;; with neither.
  (let* ((directory (make-scratch-dir))
         (path (record-path directory)))
    (write-document
     path
     (concatenate 'string
                  "{\"version\":1,\"records\":{"
                  "\"llm-pi-ai/openai-codex\":{\"kind\":\"grant\",\"payload\":{\"access\":\"at\"}},"
                  "\"llm-pi-ai/amazon-bedrock\":{\"kind\":\"api-key\",\"env\":{\"AWS_PROFILE\":\"prod\"}},"
                  "\"llm-pi-ai/azure\":{\"kind\":\"api-key\",\"key\":\"sk-azure\"},"
                  "\"llm-pi-ai/both\":{\"kind\":\"api-key\",\"key\":\"sk-both\",\"env\":{\"REGION\":\"eu\"}},"
                  "\"llm-pi-ai/ambient\":{\"kind\":\"api-key\"}}}"))
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (same (list :kind :grant :payload (list "access" "at"))
                (credential-read-record provider "llm-pi-ai/openai-codex")))
      (is (same (list :kind :api-key :env (list "AWS_PROFILE" "prod"))
                (credential-read-record provider "llm-pi-ai/amazon-bedrock")))
      (is (same (list :kind :api-key :key "sk-azure")
                (credential-read-record provider "llm-pi-ai/azure")))
      (is (same (list :kind :api-key :key "sk-both" :env (list "REGION" "eu"))
                (credential-read-record provider "llm-pi-ai/both")))
      (is (same (list :kind :api-key)
                (credential-read-record provider "llm-pi-ai/ambient"))))))

(test an-external-edit-that-reshaped-a-record-is-published-whichever-shape-it-took
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (vector "a")))
    (let ((seen (record-updates ctx)))
      ;; A sequence where a mapping stood, then a mapping that gained a field:
      ;; neither is caught by an identity check.
      (dolist (payload (list "[1]" "{\"a\":1}" "{\"a\":1,\"b\":2}"))
        (write-document
         path
         (format nil "{\"version\":1,\"records\":{\"llm-pi-ai/openai-codex\":~
{\"kind\":\"grant\",\"payload\":~a}}}" payload))
        ;; Any write folds the unobserved document in before committing its own.
        (put provider "llm-pi-ai/amazon-bedrock" (list :kind :api-key)))
      (is (same (list "llm-pi-ai/openai-codex" "llm-pi-ai/openai-codex" "llm-pi-ai/openai-codex")
                (remove "llm-pi-ai/amazon-bedrock" (funcall seen) :test #'equal)))
      (is (same (list :kind :grant :payload (list "a" 1 "b" 2))
                (credential-read-record provider "llm-pi-ai/openai-codex"))))))

(test two-owners-of-the-same-provider-id-stay-apart
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "owner" "pi-ai")))
    (put provider "llm-kimi/openai-codex" (list :kind :grant :payload (list "owner" "kimi")))
    (is (same (list :kind :grant :payload (list "owner" "pi-ai"))
              (credential-read-record provider "llm-pi-ai/openai-codex")))
    (is (same (list :kind :grant :payload (list "owner" "kimi"))
              (credential-read-record provider "llm-kimi/openai-codex")))))

(test an-api-key-record-whose-env-is-the-empty-object-is-storable
  "A caller re-storing a parsed record hands over the JSON model's `{}', which is a
keyword and not the empty list; the write normalizes it away rather than failing."
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/amazon-bedrock"
         (list :kind :api-key :key "sk-empty-env" :env eikonal.harness.util.json:+empty-object+))
    (is (same (list :kind :api-key :key "sk-empty-env")
              (credential-read-record provider "llm-pi-ai/amazon-bedrock")))
    ;; No env member is written, which is the shape the read path accepts.
    (is (null (search "\"env\":" (read-text path))))))

(test a-listener-that-writes-is-not-blocked-by-the-lock-its-notifier-holds
  "Announcements fan out only after the writer lock is released, so a listener may
itself write.  Were they fanned out under the lock, the listener's write would wait
out the lock bound and its refusal — contained by the seam — would silently lose
the write."
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials))
         (relayed nil))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (ref)
                         (when (and (equal ref "DSH_OUTER") (not relayed))
                           (setf relayed t)
                           (credential-set provider (credential-ref "DSH_INNER") "relayed"))))
    ;; A regression fails in a second rather than waiting out the production bound.
    (let ((eikonal.harness.credentials.credentials-local::+document-lock-wait-seconds+ 1))
      (credential-set provider (credential-ref "DSH_OUTER") "outer"))
    (is (eq t relayed))
    (is (same (list :value "outer" :source "file")
              (credential-resolve provider (credential-ref "DSH_OUTER"))))
    (is (same (list :value "relayed" :source "file")
              (credential-resolve provider (credential-ref "DSH_INNER"))))))

(test every-writer-waits-for-a-lock-a-record-mutation-holds
  "A mutation runs its caller's decision while holding the writer lock, so a
reference write and a record delete from another provider wait it out rather than
failing at the file-work default."
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (holder (boot (list :path path)))
         (waiter (boot (list :path path)))
         (entered (sb-thread:make-semaphore))
         (release (sb-thread:make-semaphore))
         (done nil))
    (let ((mutation
            (sb-thread:make-thread
             (lambda ()
               (credential-modify-record
                (cordis:context-get holder 'credentials) "llm-pi-ai/slow"
                (lambda (current)
                  (declare (ignore current))
                  (sb-thread:signal-semaphore entered)
                  (sb-thread:wait-on-semaphore release)
                  (list :kind :api-key :key "slow")))))))
      (sb-thread:wait-on-semaphore entered)
      (let ((writers
              (sb-thread:make-thread
               (lambda ()
                 (credential-set (cordis:context-get waiter 'credentials)
                                 (credential-ref "DSH_LOCK_WAIT") "waited")
                 (credential-delete-record (cordis:context-get waiter 'credentials)
                                           "llm-pi-ai/slow")
                 (setf done t)))))
        ;; While the mutation holds the lock, neither writer has landed.
        (sleep 0.3)
        (is (null done))
        (sb-thread:signal-semaphore release)
        (sb-thread:join-thread mutation)
        (sb-thread:join-thread writers)))
    (is (eq t done))
    (let* ((third (boot (list :path path)))
           (provider (cordis:context-get third 'credentials)))
      (is (same (list :value "waited" :source "file")
                (credential-resolve provider (credential-ref "DSH_LOCK_WAIT"))))
      (is (null (credential-read-record provider "llm-pi-ai/slow"))))))

;;; ---------------------------------------------------------------------------
;;; Mutation
;;; ---------------------------------------------------------------------------

(test a-mutation-sees-the-record-as-it-stands-and-commits-its-replacement
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "expires" 1)))
    (let ((seen '()))
      (let ((next (credential-modify-record
                   provider "llm-pi-ai/openai-codex"
                   (lambda (current)
                     (push current seen)
                     (list :kind :grant :payload (list "expires" 2))))))
        (is (same (list (list :kind :grant :payload (list "expires" 1))) seen))
        (is (same (list :kind :grant :payload (list "expires" 2)) next))))))

(test a-declining-mutation-leaves-the-entry-and-the-document-untouched
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "expires" 1)))
    (let ((before (read-text path))
          (seen (record-updates ctx)))
      (let ((result (credential-modify-record provider "llm-pi-ai/openai-codex"
                                              (lambda (current)
                                                (declare (ignore current))
                                                nil))))
        (is (same (list :kind :grant :payload (list "expires" 1)) result))
        (is (string= before (read-text path)))
        (is (null (funcall seen)))))))

(test a-committed-write-and-delete-are-announced-and-an-absent-delete-is-silent
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials))
         (seen (record-updates ctx)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload 1))
    (credential-delete-record provider "llm-pi-ai/openai-codex")
    (credential-delete-record provider "llm-pi-ai/openai-codex")
    (is (same (list "llm-pi-ai/openai-codex" "llm-pi-ai/openai-codex") (funcall seen)))
    (is (null (credential-read-record provider "llm-pi-ai/openai-codex")))))

(test a-write-folds-an-unobserved-external-record-edit-in
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "v" 1)))
    (write-document
     path
     (concatenate 'string
                  "{\"version\":1,\"records\":{"
                  "\"llm-pi-ai/openai-codex\":{\"kind\":\"grant\",\"payload\":{\"v\":1}},"
                  "\"llm-pi-ai/amazon-bedrock\":{\"kind\":\"api-key\",\"env\":{\"AWS_PROFILE\":\"prod\"}}}}"))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "v" 2)))
    (is (same (list :kind :api-key :env (list "AWS_PROFILE" "prod"))
              (credential-read-record provider "llm-pi-ai/amazon-bedrock")))
    (is (same (list :kind :grant :payload (list "v" 2))
              (credential-read-record provider "llm-pi-ai/openai-codex")))))

(test two-providers-writing-one-document-keep-both-records
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (first (boot (list :path path)))
         (second (boot (list :path path))))
    (dotimes (index 3)
      (put (cordis:context-get first 'credentials) "llm-pi-ai/openai-codex"
           (list :kind :grant :payload (list "v" (1+ index))))
      (put (cordis:context-get second 'credentials) "llm-pi-ai/amazon-bedrock"
           (list :kind :grant :payload (list "v" (1+ index)))))
    (let* ((third (boot (list :path path)))
           (provider (cordis:context-get third 'credentials)))
      (is (same (list :kind :grant :payload (list "v" 3))
                (credential-read-record provider "llm-pi-ai/openai-codex")))
      (is (same (list :kind :grant :payload (list "v" 3))
                (credential-read-record provider "llm-pi-ai/amazon-bedrock"))))))

(test records-are-enumerated-by-address-and-tag-never-by-value
  (let* ((directory (make-scratch-dir))
         (ctx (boot-at directory))
         (provider (cordis:context-get ctx 'credentials)))
    (put provider "llm-pi-ai/openai-codex" (list :kind :grant :payload (list "secret" "do-not-list")))
    (put provider "llm-pi-ai/amazon-bedrock" (list :kind :api-key :key "sk-listed"))
    (let ((listed (credential-list-records provider)))
      (is (same (vector (list :key "llm-pi-ai/openai-codex" :kind :grant)
                        (list :key "llm-pi-ai/amazon-bedrock" :kind :api-key))
                listed))
      (let ((text (eikonal.harness.util.json:json-stringify listed)))
        (is (not (search "do-not-list" text)))
        (is (not (search "sk-listed" text)))))))

;;; ---------------------------------------------------------------------------
;;; Admission
;;; ---------------------------------------------------------------------------

(test a-payload-this-document-could-not-read-back-is-refused
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (dolist (payload (list (list "ratio" 1/2)
                           (list "run" (lambda () nil))
                           (list "size" 'not-a-keyword)
                           (list "infinity" sb-ext:double-float-positive-infinity)))
      (is (search "record \"llm-pi-ai/openai-codex\" payload"
                  (error-text (lambda ()
                                (put provider "llm-pi-ai/openai-codex"
                                     (list :kind :grant :payload payload)))))))
    (is (null (credential-read-record provider "llm-pi-ai/openai-codex")))
    (is (null (probe-file path)))))

(test an-api-key-record-this-document-could-not-read-back-is-refused
  (let* ((directory (make-scratch-dir))
         (path (record-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials)))
    (is (search "empty key"
                (error-text (lambda ()
                              (put provider "llm-pi-ai/openai-codex"
                                   (list :kind :api-key :key ""))))))
    (is (search "must match"
                (error-text (lambda ()
                              (put provider "llm-pi-ai/openai-codex"
                                   (list :kind :api-key :env (list "not a name" "value")))))))
    (is (search "non-empty string"
                (error-text (lambda ()
                              (put provider "llm-pi-ai/openai-codex"
                                   (list :kind :api-key :env (list "AWS_REGION" "")))))))
    (is (search "unknown field"
                (error-text (lambda ()
                              (put provider "llm-pi-ai/openai-codex"
                                   (list :kind :api-key :extra 1))))))
    (is (search "unknown kind"
                (error-text (lambda ()
                              (put provider "llm-pi-ai/openai-codex"
                                   (list :kind :token))))))
    (is (null (credential-read-record provider "llm-pi-ai/openai-codex")))
    (is (null (probe-file path)))))
