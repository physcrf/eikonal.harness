;;;; fanout.lisp --- committed-change containment and teardown

(in-package #:eikonal.harness.credentials.credentials-local/tests)

(in-suite credentials-local-suite)

(test a-throwing-reference-listener-cannot-fail-a-committed-set
  "Every listener runs, and a broken observer never makes a durable change look
failed."
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials))
         (second-run nil))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (ref)
                         (declare (ignore ref))
                         (error "observer boom")))
    (cordis:context-on ctx 'credentials/reference-updated
                       (lambda (ref) (setf second-run ref)))
    (credential-set provider (credential-ref "DSH_REVIEW_ALPHA") "one")
    (is (equal "DSH_REVIEW_ALPHA" second-run))
    (is (same (list :value "one" :source "file")
              (credential-resolve provider (credential-ref "DSH_REVIEW_ALPHA"))))
    (is (search "DSH_REVIEW_ALPHA" (read-text path)))))

(test a-throwing-record-listener-cannot-fail-a-committed-write
  (let* ((directory (make-scratch-dir))
         (path (document-path directory))
         (ctx (boot (list :path path)))
         (provider (cordis:context-get ctx 'credentials))
         (second-run nil))
    (cordis:context-on ctx 'credentials/record-updated
                       (lambda (key)
                         (declare (ignore key))
                         (error "observer boom")))
    (cordis:context-on ctx 'credentials/record-updated
                       (lambda (key) (setf second-run key)))
    (credential-modify-record provider "llm-pi-ai/openai-codex"
                              (lambda (current)
                                (declare (ignore current))
                                (list :kind :grant :payload 1)))
    (is (equal "llm-pi-ai/openai-codex" second-run))
    (is (same (list :kind :grant :payload 1)
              (credential-read-record provider "llm-pi-ai/openai-codex")))))

(test every-write-through-a-captured-handle-fails-after-disposal
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (multiple-value-bind (ctx fiber) (boot-fiber (list :path path))
      (let ((provider (cordis:context-get ctx 'credentials)))
        (cordis:fiber-dispose fiber)
        (is (search "disposed"
                    (error-text (lambda ()
                                  (credential-set provider (credential-ref "DSH_REVIEW_ALPHA") "late")))))
        (is (search "disposed"
                    (error-text (lambda ()
                                  (credential-unset provider (credential-ref "DSH_REVIEW_ALPHA"))))))
        (is (search "disposed"
                    (error-text (lambda ()
                                  (credential-modify-record
                                   provider "llm-pi-ai/openai-codex"
                                   (lambda (current)
                                     (declare (ignore current))
                                     (list :kind :grant :payload 1)))))))
        (is (search "disposed"
                    (error-text (lambda ()
                                  (credential-delete-record provider "llm-pi-ai/openai-codex")))))
        (is (null (probe-file path)))))))
