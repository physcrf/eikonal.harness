;;;; index.lisp --- plugin market index format 1 validation and install targets
;;;;
;;;; Port of `packages/util/plugin-market-index/src/index.ts': the validator every
;;;; reader and generator of the format shares, the relative-icon rule, the
;;;; descending version order, and the install arguments one exact version needs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The SemVer range GRAMMAR is not checked yet
;;;;     `engines.dsh' is a range, and this port has no range library.  A
;;;;     `workspace:' range is still refused and the member must be a non-empty
;;;;     string; the grammar itself is recorded as open in log.md.
;;;;   Exact versions and their precedence are written out
;;;;     `semver' is a dependency upstream; the exact-version grammar and the
;;;;     precedence comparator follow SemVer 2.0.0 section 11.
;;;;   URLs are parsed by hand
;;;;     `URL' has no portable counterpart; the checks cover scheme, credentials,
;;;;     query/fragment, and the two-segment repository rule.
;;;;   The validated index is a plist of hash tables
;;;;     Declarations and metadata groups are string-keyed hash tables, versions and
;;;;     plugins are vectors, and a member the format does not define is dropped.

(in-package #:eikonal.harness.util.plugin-market-index)

(define-condition market-index-error (error)
  ((path :initarg :path :reader market-index-error-path)
   (reason :initarg :reason :reader market-index-error-reason))
  (:report (lambda (condition stream)
             (format stream "~a ~a"
                     (market-index-error-path condition)
                     (market-index-error-reason condition))))
  (:documentation
   "An index that violates format 1; PATH is the JSON path of the offending value."))

(defparameter +max-inline-icon-bytes+ (* 32 1024)
  "Largest decoded payload of an inline `data:' icon, in bytes.")

(defparameter +max-publish-timestamp+ 100000000000
  "The exclusive upper bound of a publish timestamp, in Unix seconds.")

(defparameter +package-name-max-length+ 214)

(defun fail (path reason)
  (error 'market-index-error :path path :reason reason))

;;; ---------------------------------------------------------------------------
;;; Value readers
;;; ---------------------------------------------------------------------------

(defun %object-at (value path)
  (unless (json-object-p value)
    (fail path "must be an object"))
  value)

(defun %string-at (value path)
  (unless (and (stringp value) (plusp (length (string-trim '(#\Space #\Tab) value))))
    (fail path "must be a string with a non-whitespace character"))
  value)

(defun %field (object name)
  (nth-value 0 (json-object-field object name)))

(defun %present-p (object name)
  (nth-value 1 (json-object-field object name)))

(defun %optional (object name path reader)
  (when (%present-p object name)
    (funcall reader (%field object name) (format nil "~a.~a" path name))))

(defun %array-at (value path)
  (unless (vectorp value)
    (fail path "must be an array"))
  value)

(defun %closed-pair (key value)
  (list key value))

;;; ---------------------------------------------------------------------------
;;; SemVer
;;; ---------------------------------------------------------------------------

(defparameter +semver-scanner+
  (let ((numeric "(?:0|[1-9]\\d*)")
        (prerelease "(?:0|[1-9]\\d*|\\d*[a-zA-Z-][0-9a-zA-Z-]*)"))
    (ppcre:create-scanner
     (format nil "^~a\\.~a\\.~a(?:-~a(?:\\.~a)*)?(?:\\+[0-9a-zA-Z-]+(?:\\.[0-9a-zA-Z-]+)*)?$"
             numeric numeric numeric prerelease prerelease)))
  "The compiled SemVer 2.0.0 exact-version grammar.")

(defun parse-semver (text)
  "TEXT parsed into `(:MAJOR N :MINOR N :PATCH N [:PRERELEASE \"…\"])', or NIL.

An exact SemVer 2.0.0 version; build metadata is ignored for precedence."
  (when (and (stringp text) (ppcre:scan +semver-scanner+ text))
    (let* ((plus (position #\+ text))
           (without-build (if plus (subseq text 0 plus) text))
           (dash (position #\- without-build))
           (core (if dash (subseq without-build 0 dash) without-build))
           (prerelease (when dash (subseq without-build (1+ dash))))
           (parts (uiop:split-string core :separator ".")))
      (list :major (parse-integer (first parts))
            :minor (parse-integer (second parts))
            :patch (parse-integer (third parts))
            :prerelease prerelease))))

(defun %numeric-identifier-p (text)
  (and (plusp (length text)) (every #'digit-char-p text)))

(defun %compare-prerelease (left right)
  "SemVer 2.0.0 precedence between two prerelease strings: -1, 0, or 1."
  (cond
    ((and (null left) (null right)) 0)
    ((null left) 1)
    ((null right) -1)
    (t (let ((left-parts (uiop:split-string left :separator "."))
             (right-parts (uiop:split-string right :separator ".")))
         (loop for left-part in left-parts
               for right-part in right-parts
               do (let ((comparison
                          (cond
                            ((and (%numeric-identifier-p left-part)
                                  (%numeric-identifier-p right-part))
                             (let ((left-number (parse-integer left-part))
                                   (right-number (parse-integer right-part)))
                               (cond ((< left-number right-number) -1)
                                     ((> left-number right-number) 1)
                                     (t 0))))
                            ((%numeric-identifier-p left-part) -1)
                            ((%numeric-identifier-p right-part) 1)
                            ((string< left-part right-part) -1)
                            ((string> left-part right-part) 1)
                            (t 0))))
                    (unless (zerop comparison)
                      (return-from %compare-prerelease comparison)))
               finally (return (cond ((< (length left-parts) (length right-parts)) -1)
                                     ((> (length left-parts) (length right-parts)) 1)
                                     (t 0))))))))

(defun semver< (left right)
  "Whether version text LEFT precedes RIGHT in SemVer 2.0.0 precedence."
  (let ((left-parsed (parse-semver left))
        (right-parsed (parse-semver right)))
    (dolist (key '(:major :minor :patch))
      (cond ((< (getf left-parsed key) (getf right-parsed key)) (return-from semver< t))
            ((> (getf left-parsed key) (getf right-parsed key)) (return-from semver< nil))))
    (minusp (%compare-prerelease (getf left-parsed :prerelease)
                                 (getf right-parsed :prerelease)))))

(defun semver> (left right)
  "Whether version text LEFT follows RIGHT in SemVer 2.0.0 precedence."
  (semver< right left))

(defun semver-rcompare (left right)
  "The comparator that sorts version texts in descending precedence."
  (cond ((semver> left right) -1)
        ((semver< left right) 1)
        (t 0)))

;;; ---------------------------------------------------------------------------
;;; URLs and paths
;;; ---------------------------------------------------------------------------

(defun %scheme-end (text)
  (search "://" text))

(defun %http-url (value path protocols)
  "VALUE as an absolute URL with one of PROTOCOLS, without credentials or a query."
  (let* ((text (%string-at value path))
         (scheme-end (%scheme-end text)))
    (unless (and scheme-end
                 (member (subseq text 0 scheme-end) protocols :test #'equal))
      (fail path (format nil "must use ~{~a~^ or ~}" protocols)))
    (let ((rest (subseq text (+ scheme-end 3))))
      (when (find #\@ rest)
        (fail path "must not contain credentials"))
      (when (or (find #\? rest) (find #\# rest))
        (fail path "must not contain a query or fragment")))
    text))

(defun %homepage-url (value path)
  (let* ((text (%string-at value path))
         (scheme-end (%scheme-end text)))
    (unless (and scheme-end (member (subseq text 0 scheme-end) '("https" "http") :test #'equal))
      (fail path "must use https: or http:"))
    text))

(defun %git-url (value path)
  (let* ((url (%http-url value path '("https")))
         (scheme-end (%scheme-end url))
         (initial (position #\/ url :start (+ scheme-end 3)))
         (path-part (and initial (subseq url initial)))
         (segments (and path-part
                        (remove "" (uiop:split-string path-part :separator "/")
                                :test #'equal))))
    (unless (and segments (>= (length segments) 2))
      (fail path "must name a repository with at least two path segments"))
    (when (ppcre:scan "\\.(?:tgz|tar\\.gz)$" (string-downcase path-part))
      (fail path "must name a repository, not a tarball"))
    url))

(defun %package-path (value path)
  (let ((text (%string-at value path)))
    (dolist (segment (uiop:split-string text :separator "/"))
      (when (or (equal segment ".") (equal segment "..") (equal segment "")
                (not (ppcre:scan "^[A-Za-z0-9._@+-]+$" segment)))
        (fail path "must be a relative directory of letters, digits, and ._@+- segments without . or ..")))
    text))

;;; ---------------------------------------------------------------------------
;;; The version and plugin shapes
;;; ---------------------------------------------------------------------------

(defun %repository (value path)
  (let ((object (%object-at value path)))
    (append (list :url (%http-url (%field object "url") (format nil "~a.url" path)
                                  '("https" "http")))
            (let ((directory (%optional object "directory" path #'%package-path)))
              (when directory (list :directory directory))))))

(defun %source (value path)
  (let* ((object (%object-at value path))
         (type (%field object "type")))
    (cond
      ((equal type "npm")
       (append (list :type "npm")
               (let ((registry (%optional object "registry" path
                                          (lambda (member at)
                                            (%http-url member at '("https" "http"))))))
                 (when registry (list :registry registry)))))
      ((equal type "git")
       (let ((commit (%string-at (%field object "commit") (format nil "~a.commit" path))))
         (unless (ppcre:scan "^[0-9a-f]{40}$" commit)
           (fail (format nil "~a.commit" path) "must be a lowercase 40-hex-digit commit SHA"))
         (append (list :type "git"
                       :url (%git-url (%field object "url") (format nil "~a.url" path))
                       :commit commit)
                 (let ((package-dir (%optional object "path" path #'%package-path)))
                   (when package-dir (list :path package-dir))))))
      (t (fail (format nil "~a.type" path) "must be \"npm\" or \"git\"")))))

(defun %engines (value path)
  "ENGINES at PATH.

The `dsh' member is a SemVer range; the range grammar is not checked yet (no range
library in this port), but a `workspace:' range and a non-string are refused."
  (let* ((object (%object-at value path))
         (range (%optional object "dsh" path
                           (lambda (member at)
                             (let ((text (%string-at member at)))
                               (when (eql 0 (search "workspace:" text))
                                 (fail at "must not be a workspace: range"))
                               text)))))
    (when range (list :dsh range))))

(defun %version (value path)
  (let* ((object (%object-at value path))
         (version (%string-at (%field object "version") (format nil "~a.version" path))))
    (unless (ppcre:scan +semver-scanner+ version)
      (fail (format nil "~a.version" path) "must be an exact SemVer version"))
    (let ((timestamp (%field object "publishTimestamp")))
      (unless (and (integerp timestamp) (<= 0 timestamp) (< timestamp +max-publish-timestamp+))
        (fail (format nil "~a.publishTimestamp" path)
              "must be an integer number of Unix seconds in [0, 10^11)")))
    (list :version version
          :publish-timestamp (%field object "publishTimestamp")
          :source (%source (%field object "source") (format nil "~a.source" path))
          :engines (or (%optional object "engines" path #'%engines) '()))))

(defun %versions (value path)
  (let ((members (%array-at value path)))
    (when (zerop (length members))
      (fail path "must be a non-empty array"))
    (let ((seen (make-hash-table :test #'equal))
          (parsed '()))
      (loop for index from 0 below (length members)
            for at = (format nil "~a[~a]" path index)
            do (let ((entry (%version (aref members index) at)))
                 (when (gethash (getf entry :version) seen)
                   (fail (format nil "~a.version" at)
                         (format nil "duplicates ~a" (getf entry :version))))
                 (setf (gethash (getf entry :version) seen) t)
                 (push entry parsed)))
      (coerce (stable-sort parsed
                           (lambda (left right)
                             (semver> (getf left :version) (getf right :version))))
              'vector))))

(defun %localized-text (value path)
  "VALUE as localized text: a string, or an object keyed by lowercase language id with `en'."
  (if (stringp value)
      (%string-at value path)
      (let ((object (%object-at value path))
            (text (make-hash-table :test #'equal)))
        (loop for (language member) on object by #'cddr
              do (unless (ppcre:scan "^[a-z]{2,8}(?:-[a-z0-9]{1,8})*$" language)
                   (fail (format nil "~a.~a" path language)
                         "must be keyed by a lowercase language id"))
                 (setf (gethash language text)
                       (%string-at member (format nil "~a.~a" path language))))
        (unless (gethash "en" text)
          (fail path "must contain en"))
        text)))

(defun %declarations (value path reader)
  "DECLARATIONS at PATH: a string-keyed table of ids, each read by READER."
  (let ((object (%object-at value path))
        (result (make-hash-table :test #'equal)))
    (loop for (id member) on object by #'cddr
          do (when (equal id "")
               (fail path "must not declare an empty id"))
             (setf (gethash id result)
                   (funcall reader (%object-at member (format nil "~a.~a" path id))
                            (format nil "~a.~a" path id))))
    result))

(defun %declarations-or-empty (object name path reader)
  (if (%present-p object name)
      (funcall reader (%field object name) (format nil "~a.~a" path name))
      (make-hash-table :test #'equal)))

(defun %index-metadata (value path)
  (let* ((object (if (or (null value) (eq value :false))
                     +empty-object+
                     (%object-at value path)))
         (declaration (lambda (member at)
                        (list :title (%localized-text (%field member "title")
                                                      (format nil "~a.title" at))))))
    (list :categories (%declarations-or-empty object "categories" path
                                              (lambda (member at) (%declarations member at declaration)))
          :labels (%declarations-or-empty object "labels" path
                                          (lambda (member at) (%declarations member at declaration)))
          :sort-keys (%declarations-or-empty object "sortKeys" path
                                             (lambda (member at)
                                               (%declarations
                                                member at
                                                (lambda (entry entry-path)
                                                  (let ((order (%field entry "order")))
                                                    (unless (member order '("asc" "desc") :test #'equal)
                                                      (fail (format nil "~a.order" entry-path)
                                                            "must be \"asc\" or \"desc\""))
                                                    (list :title (%localized-text (%field entry "title")
                                                                                  (format nil "~a.title" entry-path))
                                                          :order order)))))))))

(defun %declared-id (value path declared)
  (let ((id (%string-at value path)))
    (unless (gethash id declared)
      (fail path (format nil "references undeclared id ~a" (json-stringify id))))
    id))

(defun %plugin-metadata (value path metadata)
  (let* ((object (if (or (null value) (eq value :false))
                     +empty-object+
                     (%object-at value path)))
         (category (%optional object "category" path
                              (lambda (member at)
                                (%declared-id member at (getf metadata :categories)))))
         (keywords (%optional object "keywords" path
                              (lambda (member at)
                                (let ((members (%array-at member at)))
                                  (loop for index from 0 below (length members)
                                        do (unless (stringp (aref members index))
                                             (fail (format nil "~a[~a]" at index) "must be a string")))
                                  members))))
         (labels-metadata (%optional object "labels" path
                                     (lambda (member at)
                                       (let* ((members (%array-at member at))
                                              (ids (loop for index from 0 below (length members)
                                                         collect (%declared-id
                                                                  (aref members index)
                                                                  (format nil "~a[~a]" at index)
                                                                  (getf metadata :labels)))))
                                         (unless (= (length ids) (length (remove-duplicates ids :test #'equal)))
                                           (fail at "must not repeat a label"))
                                         (coerce ids 'vector)))))
         (sort-keys (%optional object "sortKeys" path
                               (lambda (member at)
                                 (let ((entries (%object-at member at))
                                       (values (make-hash-table :test #'equal)))
                                   (loop for (id sort-value) on entries by #'cddr
                                         do (%declared-id id (format nil "~a.~a" at id)
                                                          (getf metadata :sort-keys))
                                            (unless (and (realp sort-value) (not (or (float-infinity-p sort-value)
                                                                                     (float-nan-p sort-value))))
                                              (fail (format nil "~a.~a" at id) "must be a finite number"))
                                            (setf (gethash id values) sort-value))
                                   values)))))
    (append (when category (list :category category))
            (list :keywords (or keywords #())
                  :labels (or labels-metadata #())
                  :sort-keys (or sort-keys (make-hash-table :test #'equal))))))

(defun %icon (value path index-url)
  "ICON at PATH: an inline `data:' URL within the byte ceiling, or a URL reference."
  (let ((text (%string-at value path)))
    (if (eql 0 (search "data:" text))
        (let ((match (nth-value 1 (ppcre:scan-to-strings
                                   "^data:(?:image/svg\\+xml|image/png|image/jpeg|image/webp);base64,([A-Za-z0-9+/]*={0,2})$"
                                   text))))
          (unless match
            (fail path "must be a base64 SVG, PNG, JPEG, or WebP data URL"))
          (let* ((payload (aref match 0))
                 (padding (cond ((and (>= (length payload) 2)
                                      (equal "==" (subseq payload (- (length payload) 2)))) 2)
                                ((and (plusp (length payload))
                                      (equal "=" (subseq payload (1- (length payload))))) 1)
                                (t 0)))
                 (bytes (- (* (/ (length payload) 4) 3) padding)))
            (when (or (zerop (length payload))
                      (not (ppcre:scan "^[A-Za-z0-9+/]*={0,2}$" payload))
                      (> bytes +max-inline-icon-bytes+))
              (fail path "must be a base64 SVG, PNG, JPEG, or WebP data URL"))
            text))
        (let ((scheme-end (%scheme-end text)))
          (cond
            (scheme-end
             (unless (member (subseq text 0 scheme-end) '("https" "http") :test #'equal)
               (fail path "must resolve to https or the index origin")))
            ;; A relative reference resolves against the index URL, which is https.
            ((eql 0 (search "//" text))
             (fail path "must resolve to https or the index origin")))
          ;; Absolute https or same-origin relative references only.
          (unless (or (eql 0 (search "https://" text))
                      (and (not scheme-end) (not (eql 0 (search "//" text)))))
            (fail path "must resolve to https or the index origin"))
          text))))

(defun %plugin (value path metadata index-url)
  (let* ((object (%object-at value path))
         (name (%string-at (%field object "name") (format nil "~a.name" path))))
    (unless (and (<= (length name) +package-name-max-length+)
                 (ppcre:scan "^(?:@[a-z0-9][a-z0-9._~-]*/)?[a-z0-9][a-z0-9._~-]*$" name))
      (fail (format nil "~a.name" path) "must be a valid npm package name"))
    (let ((title (%optional object "title" path #'%localized-text))
          (description (%optional object "description" path #'%localized-text))
          (icon (%optional object "icon" path (lambda (member at) (%icon member at index-url))))
          (author (%optional object "author" path #'%string-at))
          (homepage (%optional object "homepage" path #'%homepage-url))
          (repo (%optional object "repository" path #'%repository)))
      (append (list :name name)
              (when title (list :title title))
              (when description (list :description description))
              (when icon (list :icon icon))
              (when author (list :author author))
              (when homepage (list :homepage homepage))
              (when repo (list :repository repo))
              (list :metadata (%plugin-metadata (%field object "metadata")
                                                (format nil "~a.metadata" path) metadata)
                    :versions (%versions (%field object "versions")
                                         (format nil "~a.versions" path)))))))

(defun parse-market-index (value index-url)
  "Validate a parsed format-1 index.

VALUE is the parsed document and INDEX-URL the absolute URL it was read from, which
relative icon references resolve against.  Answers the validated index; members the
format does not define are dropped and each plugin's versions are in descending
SemVer precedence."
  (unless (and (stringp index-url) (plusp (length index-url))
               (member (subseq index-url 0 (min 5 (length index-url))) '("https" "http") :test #'equal))
    (fail "$" (format nil "index URL ~a must be an absolute URL" (json-stringify index-url))))
  (let ((object (%object-at value "$")))
    (unless (eql (%field object "format") 1)
      (fail "$.format" "must be 1"))
    (let ((metadata (%index-metadata (%field object "metadata") "$.metadata"))
          (plugins (%array-at (%field object "plugins") "$.plugins"))
          (names (make-hash-table :test #'equal))
          (parsed '()))
      (loop for index from 0 below (length plugins)
            for at = (format nil "$.plugins[~a]" index)
            do (let ((plugin (%plugin (aref plugins index) at metadata index-url)))
                 (when (gethash (getf plugin :name) names)
                   (fail (format nil "~a.name" at)
                         (format nil "duplicates ~a" (getf plugin :name))))
                 (setf (gethash (getf plugin :name) names) t)
                 (push plugin parsed)))
      (append (list :format 1
                    :title (%localized-text (%field object "title") "$.title"))
              (let ((description (%optional object "description" "$" #'%localized-text)))
                (when description (list :description description)))
              (list :metadata metadata
                    :plugins (coerce (nreverse parsed) 'vector))))))

(defun market-install-target (name version)
  "Build the arguments that install one exact version.

An npm version answers `name@version' and the registry to ask first; a Git version
answers a `git+https' URL pinned to the commit, with pnpm's `path:' parameter for a
package directory."
  (let ((source (getf version :source)))
    (if (equal (getf source :type) "npm")
        (append (list :spec (format nil "~a@~a" name (getf version :version)))
                (when (getf source :registry)
                  (list :registry (getf source :registry))))
        (let* ((url (getf source :url))
               (repository (if (ppcre:scan "\\.git$" url)
                               url
                               (concatenate 'string url ".git"))))
          (list :spec (format nil "git+~a#~a~a" repository (getf source :commit)
                              (if (getf source :path)
                                  (format nil "&path:/~a" (getf source :path))
                                  "")))))))
