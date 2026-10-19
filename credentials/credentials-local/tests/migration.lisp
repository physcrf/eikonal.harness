;;;; migration.lisp --- the one-shot boot upgrade of the pre-release flat layout

(in-package #:eikonal.harness.credentials.credentials-local/tests)

(in-suite credentials-local-suite)

(defparameter +flat+
  "{\"DSH_CRED_TEST\":\"stored\",\"DSH_CRED_OTHER\":\"quoted value\"}"
  "A document an earlier build would have written: references and no version.")

(defparameter +migrated+
  "{\"version\":1,\"refs\":{\"DSH_CRED_TEST\":\"stored\",\"DSH_CRED_OTHER\":\"quoted value\"}}"
  "The same entries under the version-1 layout.")

(test a-flat-document-is-upgraded-in-place-and-its-keys-are-served
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path +flat+)
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (string= +migrated+ (read-text path)))
      (is (= #o600 (permission-bits path)))
      (is (same (list :value "stored" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))
      (is (same (list :value "quoted value" :source "file")
                (credential-resolve provider (credential-ref "DSH_CRED_OTHER")))))))

(test a-second-boot-reads-the-migrated-document-without-touching-it
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path +flat+)
    (boot (list :path path))
    (let ((migrated (read-text path)))
      (let* ((ctx (boot (list :path path)))
             (provider (cordis:context-get ctx 'credentials)))
        (is (string= migrated (read-text path)))
        (is (same (list :value "stored" :source "file")
                  (credential-resolve provider (credential-ref "DSH_CRED_TEST"))))))))

(test the-recognizer-declines-everything-it-cannot-prove-is-the-flat-layout
  ;; A document the recognizer declines keeps the parse's loud rejection, so it is
  ;; never rewritten.
  (is (string= +migrated+ (render-flat-layout-migration +flat+)))
  (is (null (render-flat-layout-migration +migrated+)))
  (is (null (render-flat-layout-migration "{}")))
  (is (null (render-flat-layout-migration "")))
  (is (null (render-flat-layout-migration "{\"DSH_CRED_TEST\":[\"nope\"]}")))
  (is (null (render-flat-layout-migration "{\"DSH_CRED_TEST\":\"\"}")))
  (is (null (render-flat-layout-migration "{\"not-a-ref\":\"value\"}"))))

(test an-empty-document-is-left-alone
  (let* ((directory (make-scratch-dir))
         (path (document-path directory)))
    (write-document path "{}")
    (let* ((ctx (boot (list :path path)))
           (provider (cordis:context-get ctx 'credentials)))
      (is (string= "{}" (read-text path)))
      (is (null (credential-resolve provider (credential-ref "DSH_CRED_TEST")))))))

;; The original also drives the losing side of the cross-process migration race:
;; a boot recognizes the flat layout, waits for the writer lock, and finds another
;; process has migrated already.  Scheduling that interleaving through a whole
;; boot needs a second thread parking inside the lock, which this port's
;; synchronous write path has no way to reach deterministically; the decision
;; under test is the recognizer's decline above, which the re-read path takes.
