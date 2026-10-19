;;;; profile-compatibility.lisp --- the exact-version exemption file

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun refused-p (thunk)
  "Whether THUNK signals an error."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun scratch-profile ()
  "A fresh directory for one compatibility file."
  (let ((dir (format nil "~a/dsh-compat-~6,'0x"
                     (string-right-trim "/" (namestring (uiop:temporary-directory)))
                     (random 1000000))))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    dir))

(test an-exemption-needs-exact-identities
  (is (equal "@deepseek-ai/dsh-bundle-web-app" 
             (multiple-value-bind (name version)
                 (validate-plugin-version-exemption "@deepseek-ai/dsh-bundle-web-app@1.2.3" "1.2.3")
               (declare (ignore version))
               name)))
  ;; A range, a missing version, and a non-exact runtime version are refused.
  (dolist (pair '(("@deepseek-ai/dsh-bundle-web-app@^1.2.3" "1.2.3")
                  ("@deepseek-ai/dsh-bundle-web-app" "1.2.3")
                  ("bad name@1.2.3" "1.2.3")
                  ("@deepseek-ai/dsh-bundle-web-app@1.2.3" "^1.2.3")))
    (is (refused-p (lambda () (apply #'validate-plugin-version-exemption pair))))))

(test a-missing-compatibility-file-authorizes-nothing
  (let ((compat (read-profile-compatibility (scratch-profile))))
    (is (null (getf compat :exemptions)))
    (is (null (getf compat :warnings)))
    (is (getf compat :rewritable))))

(test a-valid-file-maps-exact-keys-to-dsh-versions
  (let* ((directory (scratch-profile))
         (file (format nil "~a/compatibility.json" directory)))
    (with-open-file (out file :direction :output :if-exists :supersede)
      (write-string "{\"@deepseek-ai/dsh-bundle-web-app@1.2.3\":[\"1.2.3\"]}" out))
    (let ((compat (read-profile-compatibility directory)))
      (is (= 1 (length (getf compat :exemptions))))
      (is (equal "@deepseek-ai/dsh-bundle-web-app@1.2.3"
                 (car (first (getf compat :exemptions)))))
      (is (equal '("1.2.3") (cdr (first (getf compat :exemptions)))))
      (is (getf compat :rewritable)))))

(test a-broken-file-is-reported-not-fatal
  (let* ((directory (scratch-profile))
         (file (format nil "~a/compatibility.json" directory)))
    ;; Invalid JSON.
    (with-open-file (out file :direction :output :if-exists :supersede)
      (write-string "{not json" out))
    (let ((compat (read-profile-compatibility directory)))
      (is (null (getf compat :exemptions)))
      (is (getf compat :warnings))
      (is (null (getf compat :rewritable))))
    ;; A record with a rejected key is skipped while the valid one applies.
    (with-open-file (out file :direction :output :if-exists :supersede)
      (write-string (eikonal.harness.util.json:json-stringify
                     (list "@deepseek-ai/dsh-bundle-web-app@1.2.3" (vector "1.2.3")
                           "not-a-key" (vector "1.2.3"))) out))
    (let ((compat (read-profile-compatibility directory)))
      (is (= 1 (length (getf compat :exemptions))))
      (is (getf compat :warnings))
      (is (null (getf compat :rewritable))))))

(test granting-and-revoking-one-exemption
  (let ((exemptions '()))
    ;; A grant needs the risk acknowledgement.
    (is (refused-p (lambda ()
                     (set-profile-version-exemption exemptions "a@1.2.3" "1.2.3" t))))
    (setf exemptions (set-profile-version-exemption exemptions "a@1.2.3" "1.2.3" t
                                                     :accept-risk t))
    (is (equal '(("a@1.2.3" "1.2.3")) exemptions))
    ;; Granting the same pair again does not duplicate it.
    (setf exemptions (set-profile-version-exemption exemptions "a@1.2.3" "1.2.3" t
                                                     :accept-risk t))
    (is (equal '(("a@1.2.3" "1.2.3")) exemptions))
    ;; A grant must name the running runtime when one is supplied.
    (is (refused-p (lambda ()
                     (set-profile-version-exemption exemptions "a@1.2.3" "1.2.2" t
                                                   :accept-risk t :current-runtime "1.2.3"))))
    ;; Revoking the only version removes the key entirely.
    (setf exemptions (set-profile-version-exemption exemptions "a@1.2.3" "1.2.3" nil))
    (is (null exemptions))))
