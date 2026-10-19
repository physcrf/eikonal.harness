;;;; profile-compatibility.lisp --- the exact-version exemption file
;;;;
;;;; Port of `packages/boot/app-boot/src/profile-compatibility.ts': one profile's
;;;; independent `compatibility.json', its exact `package@version' keys, and the
;;;; grant/revoke decision an operator states.
;;;;
;;;; Differences from the original:
;;;;   The file is not written here
;;;;     `set-profile-version-exemption' validates the identity and consent, then answers
;;;;     the next exemption map; the caller writes `<profile>/compatibility.json'
;;;;     atomically, which is the same split the port's document writers use.
;;;;   A broken file does not fail a read
;;;;     An unreadable or unparsable file authorizes nothing and is reported in
;;;;     `:warnings' with `:rewritable NIL', exactly as the original keeps a bad file from
;;;;     making the profile unusable.

(in-package #:eikonal.harness.boot.app-boot)

(defparameter +profile-compatibility-filename+ "compatibility.json"
  "The compatibility file's name inside a profile directory.")

(defparameter +package-name-scanner+
  (ppcre:create-scanner "^(?:@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$")
  "Published and scoped npm package names, as npm accepts them as dependency keys.")

(defparameter +exact-version-scanner+
  (ppcre:create-scanner
   "^\\d+\\.\\d+\\.\\d+(?:-[0-9A-Za-z.-]+)?(?:\\+[0-9A-Za-z.-]+)?$")
  "A version with no range syntax: `1.2.3', `1.2.3-rc.1', or `1.2.3+build'.")

(defun exact-plugin-version-p (value)
  "Whether VALUE names an exact version rather than a range."
  (and (stringp value) (ppcre:scan +exact-version-scanner+ value)))

(defun validate-plugin-version-exemption (package-version runtime-version)
  "Refuse an exemption identity that is not an exact `name@version' and DSH version."
  (let* ((separator (and (stringp package-version) (position #\@ package-version :from-end t)))
         (name (and separator (plusp separator) (subseq package-version 0 separator)))
         (version (and separator (subseq package-version (1+ separator)))))
    (unless (and name
                 (ppcre:scan +package-name-scanner+ name)
                 (exact-plugin-version-p version)
                 (exact-plugin-version-p runtime-version))
      (error "Version exemptions require an exact npm package-name@version and an exact DSH runtime version"))
    (values name version)))

(defun %compatibility-unreadable (filename reason)
  (list :exemptions '()
        :warnings (list (format nil "~a ~a; treating the profile as having no exemptions"
                                filename reason))
        :rewritable nil))

(defun read-profile-compatibility (profile-directory)
  "PROFILE-DIRECTORY's compatibility file read into `(:exemptions :warnings :rewritable)'.

EXEMPTIONS is an alist of `package@version' to a list of DSH versions."
  (let* ((filename (format nil "~a/~a" (string-right-trim "/" profile-directory)
                           +profile-compatibility-filename+))
         (text (handler-case (uiop:read-file-string filename :external-format :utf-8)
                 (error (condition)
                   (declare (ignore condition))
                   (if (uiop:file-exists-p filename)
                       (return-from read-profile-compatibility
                         (%compatibility-unreadable filename "cannot be read"))
                       nil)))))
    (when (null text)
      (return-from read-profile-compatibility
        (list :exemptions '() :warnings '() :rewritable t)))
    (let ((value (handler-case (eikonal.harness.util.json:json-parse text)
                   (error () (return-from read-profile-compatibility
                               (%compatibility-unreadable filename "is not valid JSON"))))))
      (unless (and (consp value) (eikonal.harness.util.json:json-object-p value))
        (return-from read-profile-compatibility
          (%compatibility-unreadable filename "must map exact package@version keys to DSH version lists")))
      (let ((exemptions '())
            (warnings '()))
        (loop for (key versions) on value by #'cddr
              do (let ((separator (and (stringp key) (position #\@ key :from-end t))))
                   (if (and separator
                            (plusp separator)
                            (ppcre:scan +package-name-scanner+ (subseq key 0 separator))
                            (exact-plugin-version-p (subseq key (1+ separator)))
                            (vectorp versions)
                            (every (lambda (version) (exact-plugin-version-p version))
                                   (coerce versions 'list)))
                       (setf exemptions
                             (append exemptions
                                     (list (cons key (coerce versions 'list)))))
                       (push (format nil "~a has a rejected record for key ~s" filename key)
                             warnings))))
        (list :exemptions exemptions
              :warnings (nreverse warnings)
              :rewritable (null warnings))))))

(defun set-profile-version-exemption (exemptions package-version runtime-version enabled
                                      &key (accept-risk nil) (current-runtime nil))
  "The next exemption map after granting or revoking one exact exemption.

GRANT needs `:ACCEPT-RISK' true and, when CURRENT-RUNTIME is supplied, a
RUNTIME-VERSION that matches it; a revocation may name a historical runtime."
  (validate-plugin-version-exemption package-version runtime-version)
  (when (and enabled (not accept-risk))
    (error "Incompatible plugins may cause crashes or data loss. To grant this exact-version exemption, explicitly acknowledge the risk with --accept-risk (acceptRisk: true)."))
  (when (and enabled current-runtime (not (equal runtime-version current-runtime)))
    (error (format nil "Cannot approve DSH ~a: this application runs DSH ~a. Use --dsh-version ~a."
                   runtime-version current-runtime current-runtime)))
  (let ((existing (cdr (assoc package-version exemptions :test #'equal))))
    (if enabled
        (let ((copy (remove package-version exemptions :key #'car :test #'equal)))
          (append copy (list (cons package-version
                                    (remove-duplicates (append existing (list runtime-version))
                                                       :test #'equal)))))
        (let ((retained (remove runtime-version existing :test #'equal)))
          (remove package-version exemptions :key #'car :test #'equal)
          (if retained
              (append (remove package-version exemptions :key #'car :test #'equal)
                      (list (cons package-version retained)))
              (remove package-version exemptions :key #'car :test #'equal))))))
