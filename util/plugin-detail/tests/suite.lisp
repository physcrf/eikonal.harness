;;;; suite.lisp --- the detail document reader's cases
;;;;
;;;; Port of `document.spec.ts' and `files.spec.ts'.

(in-package #:eikonal.harness.util.plugin-detail/tests)

(def-suite plugin-detail-suite
  :description "Plugin detail documents, their images, and their file sources.")

(in-suite plugin-detail-suite)

(defun octets (text)
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun signals-detail-failure-p (thunk)
  "Whether THUNK signals a DETAIL-FAILURE."
  (handler-case (progn (funcall thunk) nil)
    (detail-failure () t)
    (error () nil)))

(defun signals-error-p (thunk)
  "Whether THUNK signals any error."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

;;; ---------------------------------------------------------------------------
;;; An in-memory source
;;; ---------------------------------------------------------------------------

(defclass memory-files ()
  ((entries :initarg :entries :reader %entries)
   (key :initarg :key :initform "memory" :reader %key)))

(defmethod detail-files-key ((files memory-files)) (%key files))

(defmethod detail-files-read ((files memory-files) path max-bytes signal)
  (declare (ignore signal))
  (let ((entry (assoc path (%entries files) :test #'equal)))
    (when entry
      (when (> (length (cdr entry)) max-bytes)
        (error 'detail-failure :reason :too-large
               :message (format nil "~a exceeds ~a bytes" path max-bytes)))
      (cdr entry))))

(defmethod detail-files-readme ((files memory-files) dir max-bytes signal)
  (loop for name in +readme-names+
        for path = (join-path dir name)
        when (assoc path (%entries files) :test #'equal)
          do (return (list :path path :bytes (detail-files-read files path max-bytes signal)))))

(defun memory-files (&rest entries)
  "A source over ENTRIES, each `(path . octets)'."
  (make-instance 'memory-files :entries (copy-list entries)))

(defun doc-bytes (text) (octets text))

;;; ---------------------------------------------------------------------------
;;; Language chains and detail paths
;;; ---------------------------------------------------------------------------

(test a-language-chain-goes-from-most-specific-to-english
  (is (equal '("zh-cn" "zh" "en") (language-chain "zh-CN")))
  (is (equal '("en") (language-chain "en")))
  (is (equal '("de-at" "de" "en") (language-chain "de-AT")))
  (is (signals-error-p (lambda () (language-chain "not a language")))))

(test a-detail-path-must-stay-inside-the-package
  (is (equal "docs/detail.md" (detail-path "docs/detail.md" "locale/en.json: meta.detail")))
  (is (null (detail-path nil "label")))
  (dolist (bad '("" "  " "/abs.md" "a/../b.md" "./a.md" "a//b.md" "a\\b.md"
                 "https://x.test/a.md" "detail.txt"))
    (is (signals-detail-failure-p (lambda () (detail-path bad "label"))) bad)))

;;; ---------------------------------------------------------------------------
;;; Markdown decoding
;;; ---------------------------------------------------------------------------

(test markdown-drops-a-byte-order-mark-and-yaml-front-matter
  (is (string= "# Title" (markdown-of (octets (format nil "~c# Title" #\U+FEFF)))))
  (is (string= (format nil "# Body~%")
               (markdown-of (octets (format nil "---~%title: x~%---~%# Body~%")))))
  (is (string= "plain" (markdown-of (octets "plain"))))
  ;; A document that merely starts with dashes is not front matter.
  (is (string= "--- not front matter" (markdown-of (octets "--- not front matter")))))

;;; ---------------------------------------------------------------------------
;;; Document selection
;;; ---------------------------------------------------------------------------

(test a-declared-locale-detail-wins-over-the-readme
  (let ((files (memory-files (cons "README.md" (doc-bytes "# readme"))
                             (cons "locale/en.json" (doc-bytes "{\"meta\":{\"detail\":\"docs/detail.md\"}}"))
                             (cons "docs/detail.md" (doc-bytes "# detail")))))
    (let ((document (read-package-document files "" (language-chain "en") 65536 nil)))
      (is (eq :locale (package-document-origin document)))
      (is (string= "docs/detail.md" (package-document-path document)))
      (is (string= "# detail" (package-document-markdown document))))))

(test the-first-language-of-the-chain-that-declares-one-wins
  (let ((files (memory-files (cons "locale/en.json" (doc-bytes "{\"meta\":{\"detail\":\"en.md\"}}"))
                             (cons "locale/zh.json" (doc-bytes "{\"meta\":{\"detail\":\"zh.md\"}}"))
                             (cons "zh.md" (doc-bytes "# zh"))
                             (cons "en.md" (doc-bytes "# en")))))
    (is (string= "# zh" (package-document-markdown
                         (read-package-document files "" (language-chain "zh-CN") 65536 nil))))))

(test a-package-without-a-declared-detail-falls-back-to-its-readme
  (let ((files (memory-files (cons "README.md" (doc-bytes "# readme")))))
    (let ((document (read-package-document files "" (language-chain "en") 65536 nil)))
      (is (eq :readme (package-document-origin document)))
      (is (string= "README.md" (package-document-path document)))))
  (is (null (read-package-document (memory-files) "" (language-chain "en") 65536 nil))))

(test a-named-document-that-does-not-exist-is-invalid
  (let ((files (memory-files (cons "locale/en.json" (doc-bytes "{\"meta\":{\"detail\":\"missing.md\"}}")))))
    (handler-case
        (progn (read-package-document files "" (language-chain "en") 65536 nil)
               (fail "expected an invalid detail failure"))
      (detail-failure (condition)
        (is (eq :invalid (detail-failure-reason condition)))
        (is (search "does not exist" (detail-failure-message condition)))))))

(test a-malformed-locale-file-is-invalid
  (let ((files (memory-files (cons "locale/en.json" (doc-bytes "{not json")))))
    (handler-case
        (progn (read-package-document files "" (language-chain "en") 65536 nil)
               (fail "expected an invalid detail failure"))
      (detail-failure (condition)
        (is (eq :invalid (detail-failure-reason condition)))))))

;;; ---------------------------------------------------------------------------
;;; Images beside a document
;;; ---------------------------------------------------------------------------

(test an-image-destination-resolves-against-its-document
  (let ((image (detail-image "docs/detail.md" "art/logo.png")))
    (is (string= "docs/art/logo.png" (detail-image-path image)))
    (is (string= "image/png" (detail-image-media-type image))))
  (let ((image (detail-image "docs/detail.md" "/shared/icon.svg?x=1#frag")))
    (is (string= "shared/icon.svg" (detail-image-path image)))
    (is (string= "image/svg+xml" (detail-image-media-type image))))
  ;; `docs/../outside.png' normalizes to a path inside the root, which the original
  ;; accepts; only a destination that leaves the root is refused.
  (is (string= "outside.png" (detail-image-path (detail-image "docs/detail.md" "../outside.png"))))
  (is (null (detail-image "detail.md" "../outside.png")))
  (is (null (detail-image "docs/detail.md" "art/logo.txt")))
  (is (null (detail-image "docs/detail.md" "art/%ZZ.png")))
  (is (null (detail-image "docs/detail.md" "C:\\art\\logo.png"))))

;;; ---------------------------------------------------------------------------
;;; The file protocol's helpers
;;; ---------------------------------------------------------------------------

(test joins-root-relative-paths
  (is (string= "a.md" (join-path "" "a.md")))
  (is (string= "docs/a.md" (join-path "docs" "a.md"))))

(test picks-a-readme-by-the-documented-order
  (is (string= "README.md" (readme-name '("index.js" "README.md" "readme.markdown"))))
  ;; Readme.md is the documented third name, so it beats README.markdown's fourth.
  (is (string= "Readme.md" (readme-name '("README.markdown" "Readme.md"))))
  (is (string= "readme.md" (readme-name '("other.txt" "readme.md"))))
  (is (null (readme-name '("index.js")))))

(test reads-the-first-readme-that-exists
  (let ((read (lambda (path max-bytes signal)
                (declare (ignore max-bytes signal))
                (when (string= path "docs/README.md") (octets "hi")))))
    (let ((found (readme-by-name read "docs" 1024 nil)))
      (is (string= "docs/README.md" (getf found :path))))))

;;; ---------------------------------------------------------------------------
;;; Local package files
;;; ---------------------------------------------------------------------------

(defun make-scratch (prefix)
  (loop with base = (string-right-trim "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a~6,'0x" base prefix (random #x1000000))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (return path)))

(defun write-file (path text)
  (ensure-directories-exist path)
  (with-open-file (stream path :direction :output :external-format :utf-8
                               :if-exists :supersede)
    (write-string text stream)))

(defun read-text (octets) (sb-ext:octets-to-string octets :external-format :utf-8))

(test local-files-read-a-file-and-refuse-one-that-leaves-the-root
  (let* ((root (make-scratch "dsh-detail-"))
         (outside (make-scratch "dsh-detail-outside-")))
    (unwind-protect
         (progn
           (write-file (format nil "~a/README.md" root) "# inside")
           (write-file (format nil "~a/secret.md" outside) "# outside")
           (sb-posix:symlink (format nil "~a/secret.md" outside)
                             (format nil "~a/escape.md" root))
           (let ((files (local-files root "1.0.0")))
             (is (string= "# inside" (read-text (detail-files-read files "README.md" 1024 nil))))
             ;; A symbolic link out of the package reads as absent.
             (is (null (detail-files-read files "escape.md" 1024 nil)))
             (is (null (detail-files-read files "nope.md" 1024 nil)))))
      (ignore-errors (uiop:delete-directory-tree root :validate t))
      (ignore-errors (uiop:delete-directory-tree outside :validate t)))))

(test local-files-refuse-a-file-over-the-bound
  (let* ((root (make-scratch "dsh-detail-large-")))
    (unwind-protect
         (progn
           (write-file (format nil "~a/README.md" root) (make-string 64 :initial-element #\x))
           (let ((files (local-files root "1.0.0")))
             (handler-case
                 (progn (detail-files-read files "README.md" 8 nil)
                        (fail "expected a too-large failure"))
               (detail-failure (condition)
                 (is (eq :too-large (detail-failure-reason condition)))))))
      (ignore-errors (uiop:delete-directory-tree root :validate t)))))

(test local-files-find-the-readme-of-a-subdirectory
  (let* ((root (make-scratch "dsh-detail-sub-")))
    (unwind-protect
         (progn
           (write-file (format nil "~a/docs/README.md" root) "# docs")
           (let* ((files (local-files root "1.0.0"))
                  (readme (detail-files-readme files "docs" 1024 nil)))
             (is (string= "docs/README.md" (getf readme :path)))
             (is (null (detail-files-readme files "missing" 1024 nil)))))
      (ignore-errors (uiop:delete-directory-tree root :validate t)))))

(test a-local-source-keys-on-its-root-and-revision
  (is (string= "local:/tmp/p@1.0.0" (detail-files-key (local-files "/tmp/p" "1.0.0")))))

;;; ---------------------------------------------------------------------------
;;; npm file sources
;;; ---------------------------------------------------------------------------

(test orders-the-configured-cdns-by-preference
  (is (equal '("unpkg" "jsdelivr" "npmmirror")
             (npm-file-source-order '("jsdelivr" "unpkg" "npmmirror") '("unpkg"))))
  ;; A preferred CDN that is not configured is not asked.
  (is (equal '("jsdelivr" "npmmirror")
             (npm-file-source-order '("jsdelivr" "npmmirror") '("unpkg"))))
  (is (equal '("jsdelivr" "unpkg") (npm-file-source-order '("jsdelivr" "unpkg")))))

(test encodes-each-path-segment
  (is (string= "docs/a%20b.md" (encode-path "docs/a b.md")))
  (is (string= "a/b" (encode-path "a/b"))))

(test an-npm-source-keys-on-name-and-version
  (is (string= "npm:pkg@1.2.3" (detail-files-key (npm-files "pkg" "1.2.3" +npm-file-sources+)))))

;;; ---------------------------------------------------------------------------
;;; Image responses
;;; ---------------------------------------------------------------------------

(test an-image-answer-is-cacheable-and-sandboxed
  (let ((answer (detail-image-response (make-image-body (octets "png") "image/png") "public, max-age=60")))
    (is (= 200 (getf answer :status)))
    (is (equal "image/png" (cdr (assoc "Content-Type" (getf answer :headers) :test #'equal))))
    (is (equal "public, max-age=60" (cdr (assoc "Cache-Control" (getf answer :headers) :test #'equal))))
    (is (equal "nosniff" (cdr (assoc "X-Content-Type-Options" (getf answer :headers) :test #'equal))))))

(test a-missing-image-answers-not-found-and-a-failure-answers-its-status
  (let ((missing (detail-image-response nil "public")))
    (is (= 404 (getf missing :status)))
    ;; Nothing but an image is cacheable, so the not-found answer says so.
    (is (equal "no-store"
               (cdr (assoc "Cache-Control" (getf missing :headers) :test #'equal)))))
  (is (= 413 (getf (detail-image-response :too-large "public") :status)))
  (is (= 400 (getf (detail-image-response :invalid "public") :status)))
  (is (= 403 (getf (detail-image-response :denied "public") :status))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests plugin-detail-suite "Harness plugin detail port")
