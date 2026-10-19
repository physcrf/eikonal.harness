;;;; compatibility.lisp --- a plugin manifest's dsh requirements
;;;;
;;;; Port of `plugin-compatibility.ts': read a plugin's `package.json` fields,
;;;; decide whether the running dsh version meets them, and word the warning.
;;;;
;;;; Differences from the original:
;;;;   The manifest is a wire object
;;;;     `JSON-PARSE' keeps a manifest's members as string-keyed plist entries,
;;;;     which is the shape the readers take.
;;;;   The runtime version is an argument without a default
;;;;     `getDshRuntimeVersion' reads app-boot's own package.json; a Lisp image has
;;;;     no such manifest, so every caller states the version it runs.

(in-package #:eikonal.harness.boot.plugin-compatibility)

(defstruct (plugin-compatibility
            (:constructor make-plugin-compatibility
                (&key name version runtime-version requirements exempted)))
  "Unmet dsh requirements and the exact plugin/runtime exemption decision."
  (name "" :read-only t)
  (version "" :read-only t)
  (runtime-version "" :read-only t)
  (requirements '() :read-only t)
  (exempted nil :read-only t))

(defun %manifest-object (value field)
  (unless (json-object-p value)
    (error "~a must be an object" field))
  value)

(defun %runtime-version-of (value)
  (unless (and (stringp value) (parse-version value))
    (error "Invalid dsh runtime version: ~s; expected a semantic version" value))
  value)

(defun %identity-field (manifest field)
  (let ((value (json-object-field manifest field)))
    (unless (and (stringp value) (plusp (length (string-trim '(#\Space #\Tab) value))))
      (error "Plugin manifest ~a must be a non-empty string when dsh requirements are unmet" field))
    value))

(defun %workspace-range-p (range)
  (member range '("workspace:^" "workspace:~" "workspace:*") :test #'equal))

(defun %unmet-requirements (manifest runtime-version)
  "Only the requirements RUNTIME-VERSION does not satisfy."
  (let ((engines (json-object-field manifest "engines")))
    (when engines
      (setf engines (%manifest-object engines "Plugin manifest engines")))
    (let ((range (and engines (json-object-field engines "dsh"))))
      (when range
        (unless (stringp range)
          (error "Plugin manifest engines.dsh must be a string"))
        (return-from %unmet-requirements
          (if (satisfies-range runtime-version range)
              '()
              (list (cons "engines.dsh" range))))))
    (let ((peers (json-object-field manifest "peerDependencies")))
      (if (null peers)
          '()
          (progn
            (setf peers (%manifest-object peers "Plugin manifest peerDependencies"))
            (let ((unmet '()))
              (loop for (name range) on peers by #'cddr
                    do (unless (stringp range)
                         (error "Plugin manifest peerDependencies[~s] must be a string" name))
                       (when (or (equal name "@deepseek-ai/dsh")
                                 (and (>= (length name) (length "@deepseek-ai/dsh-"))
                                      (equal (subseq name 0 (length "@deepseek-ai/dsh-"))
                                             "@deepseek-ai/dsh-")))
                         (let ((requirement (if (%workspace-range-p range)
                                                runtime-version
                                                range)))
                           (unless (satisfies-range runtime-version requirement)
                             (setf unmet (append unmet (list (cons name range))))))))
              unmet))))))

(defun evaluate-plugin-compatibility (manifest &key exemptions (runtime-version nil))
  "Check MANIFEST's dsh requirements against RUNTIME-VERSION.

An own `engines.dsh' range decides alone and peer dependencies are ignored;
otherwise every `@deepseek-ai/dsh' or `@deepseek-ai/dsh-*' peer must match.
EXEMPTIONS is an alist of `\"name@version\"' keys answering the exact runtime
versions that exempt it.

Answers a PLUGIN-COMPATIBILITY when a requirement is unmet, or NIL when every one
is met."
  (%runtime-version-of runtime-version)
  (let* ((fields (%manifest-object manifest "Plugin manifest"))
         (requirements (%unmet-requirements fields runtime-version)))
    (when (null requirements)
      (return-from evaluate-plugin-compatibility nil))
    (let* ((name (%identity-field fields "name"))
           (version (%identity-field fields "version"))
           (key (format nil "~a@~a" name version))
           (exempted-versions (cdr (assoc key exemptions :test #'equal))))
      (make-plugin-compatibility
       :name name :version version :runtime-version runtime-version
       :requirements requirements
       :exempted (and (listp exempted-versions)
                      (member runtime-version exempted-versions :test #'equal)
                      t)))))

(defun plugin-compatibility-warning (issue)
  "An English diagnostic for one incompatibility, including its exemption state."
  (let ((key (format nil "~a@~a" (plugin-compatibility-name issue)
                     (plugin-compatibility-version issue))))
    (format nil (concatenate 'string
                 "Plugin ~a is incompatible with dsh ~a: requirements ~s. "
                 "Running it may cause crashes or data loss. "
                 "Update the plugin or install a plugin version compatible with this dsh runtime. "
                 "To accept this risk explicitly, grant the exact-version exemption for ~a on dsh ~a "
                 "with `dsh plugin allow-version` or the plugin manager, then retry the installation or restart eikonal.harness. "
                 "Exact-version exemption: ~a.")
            key
            (plugin-compatibility-runtime-version issue)
            (plugin-compatibility-requirements issue)
            key
            (plugin-compatibility-runtime-version issue)
            (if (plugin-compatibility-exempted issue) "active" "not active"))))
