;;;; document.lisp --- the Markdown a package offers as its detail document
;;;;
;;;; Port of `document.ts'.  A package names its document in the locale file for a
;;;; display language (`meta.detail'); when no language names one, its README is the
;;;; document.  Images are resolved relative to whichever document was chosen.

(in-package #:eikonal.harness.util.plugin-detail)

(defun language-chain (language)
  "LANGUAGE and each shorter prefix of it, then English: `zh-CN' → `zh-cn', `zh', `en'.

Signals when LANGUAGE is not a language id, which is the original's own refusal:
this is a caller's input, not a file, so a malformed one is a programming error
rather than a TOO-LARGE or NETWORK failure."
  (let* ((id (string-downcase language))
         (parts (uiop:split-string id :separator "-")))
    (unless (and (>= (length parts) 1)
                 (%language-part-p (first parts) t)
                 (every (lambda (part) (%language-part-p part nil)) (rest parts)))
      (error "Not a language id: ~a" language))
    (let ((chain (loop for index from 0 below (length parts)
                       collect (format nil "~{~a~^-~}" (subseq parts 0 (- (length parts) index))))))
      (remove-duplicates (append chain (list "en")) :test #'string= :from-end t))))

(defun %language-part-p (part primary-p)
  "Whether PART is one segment of a BCP 47 language id.

The primary subtag is 2-8 letters; every later one is 1-8 letters or digits, which is
the original's `^[a-z]{2,8}(?:-[a-z0-9]{1,8})*$'."
  (and (plusp (length part))
       (<= (length part) (if primary-p 8 8))
       (if primary-p
           (every #'alpha-char-p part)
           (every (lambda (character) (or (alpha-char-p character) (digit-char-p character))) part))
       (if primary-p (>= (length part) 2) t)))

(defun %strip-front-matter (text)
  "TEXT without a leading `---' … `---' block, or NIL when it has none.

The opening line must be exactly `---'; the closing one is the next line that is
exactly `---' (trailing spaces or tabs allowed), and everything through its newline
goes."
  (let ((opening (and (uiop:string-prefix-p "---" text)
                      (or (search (format nil "~%") text :start2 3 :end2 (min (length text) 5))
                          (search (format nil "~c~%" #\Return) text :start2 3 :end2 (min (length text) 6))))))
    (when (and opening (<= opening 5))
      (let ((body-start (1+ opening)))
        (loop with position = body-start
              for line-end = (or (position #\Newline text :start position) (length text))
              for line = (string-right-trim '(#\Return #\Space #\Tab)
                                            (subseq text position line-end))
              when (string= line "---")
                do (let ((after (if (< line-end (length text)) (1+ line-end) line-end)))
                     (return (subseq text (min after (length text)))))
              while (< line-end (length text))
              do (setf position (1+ line-end))
              finally (return nil))))))

(defun %dirname-of (path)
  "DOCUMENT's directory inside its files, with a trailing `/', or `\"\"' at the root."
  (let ((slash (position #\/ path :from-end t)))
    (if slash (subseq path 0 (1+ slash)) "")))

(defun %markdown-name-p (value)
  (let ((lower (string-downcase value)))
    (or (uiop:string-suffix-p lower ".md")
        (uiop:string-suffix-p lower ".markdown"))))

(defun %absolute-url-p (value)
  (and (> (length value) 1)
       (alpha-char-p (char value 0))
       (let ((colon (position #\: value)))
         (and colon
              (every (lambda (character)
                       (or (alpha-char-p character) (digit-char-p character)
                           (member character '(#\+ #\- #\.))))
                     (subseq value 1 colon))))))

(defun detail-path (value label)
  "A locale `meta.detail' VALUE as a validated root-relative Markdown path.

Answers NIL when VALUE is absent; signals INVALID for anything else, naming LABEL in
the message.  A path may not leave the package: no backslash, no scheme, and no
empty, `.` or `..` segment."
  (when (null value)
    (return-from detail-path nil))
  (flet ((invalid (rule)
           (error 'detail-failure :reason :invalid
                  :message (format nil "~a ~a" label rule))))
    (unless (and (stringp value) (plusp (length (string-trim '(#\Space #\Tab) value))))
      (invalid "must be a non-empty string"))
    (when (or (find #\\ value)
              (%absolute-url-p value)
              (some (lambda (segment) (member segment '("" "." "..") :test #'equal))
                    (uiop:split-string value :separator "/")))
      (invalid "must be a relative path inside the package"))
    (unless (%markdown-name-p value)
      (invalid "must name a Markdown file"))
    value))

(defun %locale-detail (files dir languages max-bytes signal)
  "`meta.detail' of the first `locale/<language>.json' along LANGUAGES that declares one."
  (dolist (language languages)
    (dolist (name (remove-duplicates
                   (list language
                         ;; Locale files are named by language id: lower case, and
                         ;; also with an upper-case two-letter region.
                         (let ((dash (position #\- language)))
                           (if (and dash (= 2 (- (length language) dash 1)))
                               (format nil "~a-~a" (subseq language 0 dash)
                                       (string-upcase (subseq language (1+ dash))))
                               language)))
                   :test #'equal))
      (let* ((path (join-path dir (format nil "locale/~a.json" name)))
             (bytes (detail-files-read files path max-bytes signal)))
        (when bytes
          (let ((parsed (handler-case (json-parse (%string-of-octets bytes))
                          (error (condition)
                            (error 'detail-failure :reason :invalid
                                   :message (format nil "~a: ~a" path condition))))))
            ;; JSON objects read as plists keyed by strings, and GETF compares by
            ;; identity, so a string key has to be looked up with EQUAL.
            (let* ((meta (and (listp parsed) (json-object-field parsed "meta")))
                   (detail (and (listp meta) (json-object-field meta "detail"))))
              (let ((validated (detail-path detail (format nil "~a: meta.detail" path))))
                (when validated (return-from %locale-detail validated)))))))))
  nil)

(defun markdown-of (bytes)
  "BYTES decoded as Markdown: UTF-8, no byte order mark, no leading YAML front matter.

The front matter is file metadata rather than description text, which is why the
original strips it here instead of asking every consumer to."
  (let ((text (%string-of-octets bytes)))
    (when (and (plusp (length text)) (char= (char text 0) #\U+FEFF))
      (setf text (subseq text 1)))
    (let ((stripped (%strip-front-matter text)))
      (or stripped text))))

(defstruct (package-document (:constructor make-package-document (origin path markdown)))
  "A package's detail document: ORIGIN (`:locale' or `:readme'), PATH, and MARKDOWN."
  (origin nil)
  (path nil)
  (markdown nil))

(defun read-package-document (files dir languages max-bytes signal)
  "Read the document DIR offers: the locale-named file, else the README.

Answers a PACKAGE-DOCUMENT, or NIL when the package has neither.  A document named
by `meta.detail' that does not exist is INVALID, because the package promised a file
it does not carry."
  (let ((detail (%locale-detail files dir languages max-bytes signal)))
    (if detail
        (let* ((path (join-path dir detail))
               (bytes (detail-files-read files path max-bytes signal)))
          (unless bytes
            (error 'detail-failure :reason :invalid
                   :message (format nil "~a, named by meta.detail, does not exist" path)))
          (make-package-document :locale path (markdown-of bytes)))
        (let ((readme (detail-files-readme files dir max-bytes signal)))
          (when readme
            (make-package-document :readme (getf readme :path)
                                   (markdown-of (getf readme :bytes))))))))

(defparameter +image-types+
  '(("png" . "image/png") ("jpg" . "image/jpeg") ("jpeg" . "image/jpeg")
    ("gif" . "image/gif") ("webp" . "image/webp") ("avif" . "image/avif")
    ("svg" . "image/svg+xml"))
  "Image file types served beside a document, by lower-case extension.")

(defstruct (detail-image (:constructor make-detail-image (path media-type)))
  "An image destination a document writes: its PATH inside the files, and its media type."
  (path nil)
  (media-type nil))

(defun %percent-decode (value)
  "VALUE with its percent escapes decoded, or NIL when an escape is malformed."
  (handler-case (quri:url-decode value :encoding :utf-8)
    (error () nil)))

(defun %normalize-relative (path)
  "PATH lexically normalized; `..' segments may still leave the root."
  (let ((segments '()))
    (dolist (segment (uiop:split-string path :separator "/"))
      (cond ((or (string= segment "") (string= segment ".")) nil)
            ((string= segment "..")
             (if segments (pop segments) (push ".." segments)))
            (t (push segment segments))))
    (format nil "~{~a~^/~}" (nreverse segments))))

(defun detail-image (document authored)
  "The image destination AUTHORED in DOCUMENT, or NIL for anything the route refuses.

AUTHORED is the destination as written: relative to the document, or to the root of
its files when it starts with `/`; a query or fragment is ignored.  Only PNG, JPEG,
GIF, WebP, AVIF, and SVG are images this port serves."
  (let* ((without-query (subseq authored 0 (or (position-if (lambda (c) (member c '(#\? #\#))) authored)
                                                (length authored))))
         (decoded (%percent-decode without-query)))
    (when (and decoded
               (not (find #\\ decoded))
               (not (find (code-char 0) decoded))
               (not (%absolute-url-p decoded)))
      (let* ((root-relative (if (and (plusp (length decoded)) (char= (char decoded 0) #\/))
                                (subseq decoded 1)
                                (concatenate 'string (%dirname-of document) decoded)))
             (path (%normalize-relative root-relative)))
        (when (and (plusp (length path))
                   (not (string= path ".."))
                   (not (uiop:string-prefix-p "../" path)))
          (let* ((dot (position #\. path :from-end t))
                 (type (and dot (assoc (string-downcase (subseq path (1+ dot)))
                                       +image-types+ :test #'equal))))
            (when type
              (make-detail-image path (cdr type)))))))))

