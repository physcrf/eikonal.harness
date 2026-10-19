;;;; suite.lisp --- the market index validator

(in-package #:eikonal.harness.util.plugin-market-index/tests)

(def-suite market-index-suite :description "Plugin market index format 1.")

(in-suite market-index-suite)

(defparameter +index-url+ "https://market.example.com/index.json")

(defun version-plist (&key (version "1.0.0") (timestamp 1700000000)
                           (source (list "type" "npm")) (engines nil))
  (append (list "version" version "publishTimestamp" timestamp "source" source)
          (when engines (list "engines" engines))))

(defun plugin-plist (&key (name "dsh-hello") versions metadata icon repository)
  (append (list "name" name
                "versions" (or versions (vector (version-plist))))
          (when metadata (list "metadata" metadata))
          (when icon (list "icon" icon))
          (when repository (list "repository" repository))))

(defun index (&key (format 1) (title "Market") (plugins nil) metadata description)
  (append (list "format" format "title" title
                "plugins" (or plugins (vector (plugin-plist))))
          (when description (list "description" description))
          (when metadata (list "metadata" metadata))))

(defun refusal (thunk)
  "Run THUNK, answer the refusal's `(PATH . REASON)', or NIL when it does not signal."
  (handler-case (progn (funcall thunk) nil)
    (market-index-error (condition)
      (cons (market-index-error-path condition)
            (market-index-error-reason condition)))))

;;; ---------------------------------------------------------------------------
;;; SemVer
;;; ---------------------------------------------------------------------------

(test semver-parses-exact-versions
  (is (equal 1 (getf (parse-semver "1.2.3") :major)))
  (is (null (getf (parse-semver "1.2.3") :prerelease)))
  (is (equal "beta.1" (getf (parse-semver "1.2.3-beta.1") :prerelease)))
  ;; Build metadata is ignored for precedence, dashes and all.
  (is (null (getf (parse-semver "1.2.3+build.5-beta") :prerelease)))
  (dolist (bad '("1" "1.2" "01.2.3" "1.2.3.4" "v1.2.3" "1.2.3-"))
    (is (null (parse-semver bad)))))

(test semver-precedence-follows-the-standard
  (is (semver< "1.0.0" "2.0.0"))
  (is (semver< "1.0.0" "1.1.0"))
  (is (semver< "1.0.0" "1.0.1"))
  ;; A prerelease precedes its release.
  (is (semver< "1.0.0-alpha" "1.0.0"))
  (is (semver< "1.0.0-alpha" "1.0.0-beta"))
  (is (semver< "1.0.0-alpha.1" "1.0.0-alpha.2"))
  (is (semver< "1.0.0-alpha.2" "1.0.0-alpha.10"))
  (is (semver< "1.0.0-alpha" "1.0.0-alpha.1"))
  (is (semver< "1.0.0-1" "1.0.0-alpha"))
  (is (semver> "2.0.0" "1.99.99"))
  (is (= 0 (semver-rcompare "1.0.0+build" "1.0.0+other")))
  (is (= -1 (semver-rcompare "2.0.0" "1.0.0"))))

;;; ---------------------------------------------------------------------------
;;; Install targets
;;; ---------------------------------------------------------------------------

(test install-targets-name-the-exact-source
  (let ((target (market-install-target "dsh-hello"
                                       (list :version "1.0.0" :source (list :type "npm")))))
    (is (equal "dsh-hello@1.0.0" (getf target :spec)))
    (is (null (getf target :registry))))
  (let ((target (market-install-target "dsh-hello"
                                       (list :version "1.0.0"
                                             :source (list :type "npm" :registry "https://npm.example.com")))))
    (is (equal "https://npm.example.com" (getf target :registry))))
  (let ((target (market-install-target
                 "dsh-hello"
                 (list :version "2.0.0"
                       :source (list :type "git"
                                     :url "https://github.com/example/market"
                                     :commit "0123456789abcdef0123456789abcdef01234567"
                                     :path "plugins/hello")))))
    (is (equal "git+https://github.com/example/market.git#0123456789abcdef0123456789abcdef01234567&path:/plugins/hello"
               (getf target :spec))))
  ;; A URL that already ends in .git is not doubled.
  (is (search "b.git#"
              (getf (market-install-target
                     "x" (list :version "1.0.0"
                               :source (list :type "git" :url "https://example.com/a/b.git"
                                             :commit "0123456789abcdef0123456789abcdef01234567")))
                    :spec))))

;;; ---------------------------------------------------------------------------
;;; The index
;;; ---------------------------------------------------------------------------

(test a-minimal-index-validates
  (let ((parsed (parse-market-index (index) +index-url+)))
    (is (= 1 (getf parsed :format)))
    (is (equal "Market" (getf parsed :title)))
    (is (= 1 (length (getf parsed :plugins))))
    (let ((plugin (aref (getf parsed :plugins) 0)))
      (is (equal "dsh-hello" (getf plugin :name)))
      (is (= 1 (length (getf plugin :versions)))))
    ;; Absent metadata groups are empty tables, and absent optional members are dropped.
    (is (hash-table-p (getf (getf parsed :metadata) :categories)))
    (is (null (getf parsed :description)))))

(test the-index-shape-is-checked
  (is (equal '("$.format" . "must be 1")
             (refusal (lambda () (parse-market-index (index :format 2) +index-url+)))))
  (is (equal '("$.title" . "must be a string with a non-whitespace character")
             (refusal (lambda () (parse-market-index (index :title " ") +index-url+)))))
  ;; A non-absolute index URL is refused first.
  (is (equal '("$" . "index URL \"relative/index.json\" must be an absolute URL")
             (refusal (lambda () (parse-market-index (index) "relative/index.json"))))))

(test plugin-and-version-members-are-checked
  (is (equal '("$.plugins[0].name" . "must be a valid npm package name")
             (refusal (lambda () (parse-market-index (index :plugins (vector (plugin-plist :name "Bad Name")))
                                                     +index-url+)))))
  ;; A duplicate plugin name.
  (is (equal '("$.plugins[1].name" . "duplicates dsh-hello")
             (refusal (lambda () (parse-market-index
                                  (index :plugins (vector (plugin-plist) (plugin-plist)))
                                  +index-url+)))))
  ;; A duplicate version.
  (is (equal '("$.plugins[0].versions[1].version" . "duplicates 1.0.0")
             (refusal (lambda () (parse-market-index
                                  (index :plugins
                                         (vector (plugin-plist
                                                  :versions (vector (version-plist)
                                                                    (version-plist)))))
                                  +index-url+)))))
  ;; A version that is not exact.
  (is (equal '("$.plugins[0].versions[0].version" . "must be an exact SemVer version")
             (refusal (lambda () (parse-market-index
                                  (index :plugins (vector (plugin-plist
                                                           :versions (vector (version-plist :version "1.0")))))
                                  +index-url+)))))
  ;; A timestamp out of range.
  (is (equal '("$.plugins[0].versions[0].publishTimestamp"
               . "must be an integer number of Unix seconds in [0, 10^11)")
             (refusal (lambda () (parse-market-index
                                  (index :plugins (vector (plugin-plist
                                                           :versions (vector (version-plist :timestamp -1)))))
                                  +index-url+))))))

(test versions-sort-descending
  (let* ((parsed (parse-market-index
                  (index :plugins
                         (vector (plugin-plist
                                  :versions (vector (version-plist :version "1.0.0")
                                                    (version-plist :version "2.0.0-beta.1")
                                                    (version-plist :version "2.0.0")))))
                  +index-url+))
         (versions (getf (aref (getf parsed :plugins) 0) :versions)))
    (is (equal '("2.0.0" "2.0.0-beta.1" "1.0.0")
               (loop for version across versions collect (getf version :version))))))

(test sources-and-engines-are-checked
  ;; A git source needs a 40-hex commit.
  (is (search "must be a lowercase 40-hex-digit commit SHA"
              (cdr (refusal (lambda ()
                              (parse-market-index
                               (index :plugins
                                      (vector (plugin-plist
                                               :versions
                                               (vector (version-plist
                                                        :source (list "type" "git"
                                                                      "url" "https://example.com/a/b"
                                                                      "commit" "abc"))))))
                               +index-url+))))))
  ;; A workspace range is refused.
  (is (equal '("$.plugins[0].versions[0].engines.dsh" . "must not be a workspace: range")
             (refusal (lambda ()
                        (parse-market-index
                         (index :plugins
                                (vector (plugin-plist
                                         :versions
                                         (vector (version-plist :engines (list "dsh" "workspace:*"))))))
                         +index-url+)))))
  ;; A repository URL must be http(s) without credentials.
  (is (search "must not contain credentials"
              (cdr (refusal (lambda ()
                              (parse-market-index
                               (index :plugins
                                      (vector (plugin-plist
                                               :repository (list "url" "https://user:pass@example.com/a/b"))))
                               +index-url+)))))))

(test declared-ids-are-enforced
  (let ((metadata (list "categories" (list "shell" (list "title" "Shell")))))
    ;; A declared category passes.
    (is (not (null (parse-market-index
                    (index :metadata metadata
                           :plugins (vector (plugin-plist
                                             :metadata (list "category" "shell"))))
                    +index-url+))))
    ;; An undeclared one is refused with the JSON path.
    (is (equal '("$.plugins[0].metadata.category" . "references undeclared id \"tools\"")
               (refusal (lambda ()
                          (parse-market-index
                           (index :metadata metadata
                                  :plugins (vector (plugin-plist
                                                    :metadata (list "category" "tools"))))
                           +index-url+)))))))

(test icons-are-bounded-and-same-origin
  ;; A small inline PNG passes.
  (let ((icon "data:image/png;base64,iVBORw0KGgo="))
    (is (not (null (parse-market-index
                    (index :plugins (vector (plugin-plist :icon icon)))
                    +index-url+)))))
  ;; Too many decoded bytes is refused.
  (let ((icon (format nil "data:image/png;base64,~a"
                      (make-string (* 4 1024 11) :initial-element #\A))))
    (is (equal '("$.plugins[0].icon"
                 . "must be a base64 SVG, PNG, JPEG, or WebP data URL")
               (refusal (lambda ()
                          (parse-market-index
                           (index :plugins (vector (plugin-plist :icon icon)))
                           +index-url+))))))
  ;; An absolute https reference passes; a plain-http one is refused.
  (is (not (null (parse-market-index
                  (index :plugins (vector (plugin-plist :icon "https://example.com/i.png")))
                  +index-url+))))
  (is (equal '("$.plugins[0].icon" . "must resolve to https or the index origin")
             (refusal (lambda ()
                        (parse-market-index
                         (index :plugins (vector (plugin-plist :icon "http://example.com/i.png")))
                         +index-url+))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'market-index-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness plugin market index Common Lisp port~%"
            passed)
    (unless passed
      (error "The plugin market index test suite failed."))
    passed))
