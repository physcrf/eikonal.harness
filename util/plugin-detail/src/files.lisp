;;;; files.lisp --- read-only file sources for detail documents
;;;;
;;;; Port of `files.ts'.  Two sources answer the same protocol: a local package
;;;; directory, and one published npm version read from public file CDNs.  A source
;;;; keeps no state between calls, because a Host route instantiates one per request.

(in-package #:eikonal.harness.util.plugin-detail)

;;; ---------------------------------------------------------------------------
;;; The protocol
;;; ---------------------------------------------------------------------------

(defgeneric detail-files-key (files)
  (:documentation
   "Identity of FILES' content: two sources with the same key read the same bytes."))

(defgeneric detail-files-read (files path max-bytes signal)
  (:documentation
   "Read one regular file below FILES' root, at PATH.

Answers a UTF-8 octet vector, or NIL when the file does not exist.  Signals a
DETAIL-FAILURE when the source fails or the file exceeds MAX-BYTES."))

(defgeneric detail-files-readme (files dir max-bytes signal)
  (:documentation
   "Read the README of DIR inside FILES.

Answers `(:path … :bytes …)', or NIL when the directory has none."))

;;; ---------------------------------------------------------------------------
;;; Paths and README names
;;; ---------------------------------------------------------------------------

(defun join-path (dir name)
  "DIR and NAME joined into a root-relative `/'-separated path.

DIR is `\"\"' for the root, which is why this is not PATHNAME concatenation: the
protocol's paths always use `/', whatever the host's separator is."
  (if (string= dir "")
      name
      (format nil "~a/~a" dir name)))

(defparameter +readme-names+ '("README.md" "readme.md" "Readme.md" "README.markdown" "README")
  "README names tried in order where a source cannot list a directory.")

(defun %readme-name-p (name)
  "Whether NAME spells a README, in any letter case."
  (let ((lower (string-downcase name)))
    (or (string= lower "readme")
        (string= lower "readme.md")
        (string= lower "readme.markdown"))))

(defun readme-name (names)
  "NAMES' README entry, by the order of +README-NAMES+ and then by name."
  (let ((candidates (remove-if-not #'%readme-name-p names)))
    (when candidates
      (let ((ranked (sort (copy-list candidates)
                          (lambda (left right)
                            (let ((left-rank (or (position left +readme-names+ :test #'string=)
                                                 (length +readme-names+)))
                                  (right-rank (or (position right +readme-names+ :test #'string=)
                                                  (length +readme-names+))))
                              (if (= left-rank right-rank)
                                  (string< left right)
                                  (< left-rank right-rank)))))))
        (first ranked)))))

(defun readme-by-name (reader dir max-bytes signal &optional (names +readme-names+))
  "Read the first of NAMES that exists in DIR, for a source that cannot list one.

READER is `(lambda (path max-bytes signal) …)'."
  (loop for name in names
        for path = (join-path dir name)
        for bytes = (funcall reader path max-bytes signal)
        when bytes
          do (return (list :path path :bytes bytes))
        finally (return nil)))

;;; ---------------------------------------------------------------------------
;;; Local packages
;;; ---------------------------------------------------------------------------

(defun %check-aborted (signal)
  "Signal the caller's own cancellation, which is not a source failure."
  (when (and signal (abort-signal-aborted-p signal))
    (error 'detail-failure :reason :network :message "read aborted")))

(defun %octets-of-string (text)
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun %string-of-octets (octets)
  (sb-ext:octets-to-string octets :external-format :utf-8))

(defun %absolute-inside-p (root file)
  "Whether FILE's real path is ROOT or below it."
  (let ((prefix (if (char= (char root (1- (length root))) #\/) root (concatenate 'string root "/"))))
    (and (> (length file) (length prefix))
         (string= prefix file :end2 (length prefix)))))

(defun %local-read (root root-real path max-bytes)
  "Read PATH under ROOT, answering octets, NIL when absent, or a too-large failure."
  (let ((requested (format nil "~a/~a" root path)))
    (unless (probe-file requested)
      (return-from %local-read nil))
    (multiple-value-bind (real errno) (sb-unix:unix-realpath requested)
      (declare (ignore errno))
      (unless (and real (%absolute-inside-p root-real real))
        ;; A path whose real location leaves the package reads as a file the package
        ;; does not provide, which is the original's containment rule.
        (return-from %local-read nil))
      (let ((size (with-open-file (stream real :element-type '(unsigned-byte 8))
                    (file-length stream))))
        (when (> size max-bytes)
          (error 'detail-failure :reason :too-large
                 :message (format nil "~a exceeds ~a bytes" path max-bytes)))
        (with-open-file (stream real :element-type '(unsigned-byte 8))
          (let ((octets (make-array size :element-type '(unsigned-byte 8))))
            (read-sequence octets stream)
            octets))))))

(defun local-files (root revision)
  "Files of the local package directory ROOT at installed version REVISION.

A path whose real location leaves ROOT reads as absent; a file over the requested
size is a TOO-LARGE failure, which is a refusal a caller must report rather than a
file the package does not provide."
  (let ((root-real (or (sb-unix:unix-realpath root) root)))
    (flet ((read-file (path max-bytes signal)
             (%check-aborted signal)
             (handler-case (%local-read root root-real path max-bytes)
               (detail-failure (condition) (error condition))
               (sb-posix:syscall-error () nil)
               (file-error () nil))))
      (let ((files (make-instance 'local-detail-files :root root :revision revision)))
        (setf (local-detail-files-reader files) #'read-file)
        files))))

(defclass local-detail-files ()
  ((root :initarg :root :reader %root)
   (revision :initarg :revision :reader %revision)
   (reader :initform nil :accessor local-detail-files-reader))
  (:documentation
   "The DETAIL-FILES source over one local package directory."))

(defmethod detail-files-key ((files local-detail-files))
  (format nil "local:~a@~a" (%root files) (%revision files)))

(defmethod detail-files-read ((files local-detail-files) path max-bytes signal)
  (funcall (local-detail-files-reader files) path max-bytes signal))

(defmethod detail-files-readme ((files local-detail-files) dir max-bytes signal)
  "Read DIR's README by listing it, which a local directory can do."
  (let* ((directory (if (string= dir "") (%root files)
                        (format nil "~a/~a" (%root files) dir)))
         (names '()))
    (handler-case
        (let ((listing (uiop:directory-files (uiop:ensure-directory-pathname directory))))
          (dolist (entry listing)
            (let ((name (file-namestring entry)))
              (when (and (plusp (length name))
                         (not (char= (char name 0) #\.)))
                (push name names)))))
      (file-error () (return-from detail-files-readme nil))
      (sb-posix:syscall-error () (return-from detail-files-readme nil)))
    (let ((name (readme-name names)))
      (when name
        (let ((path (join-path dir name)))
          (let ((bytes (detail-files-read files path max-bytes signal)))
            (when bytes (list :path path :bytes bytes))))))))

;;; ---------------------------------------------------------------------------
;;; Published npm versions
;;; ---------------------------------------------------------------------------

(defstruct (fetched-body (:constructor make-fetched-body (ok-p bytes status)))
  "One HTTP answer: the body of a 2xx response, or the status of any other."
  (ok-p nil)
  (bytes nil)
  (status nil))

(defparameter +max-redirects+ 3
  "Redirects followed within one origin, such as a renamed repository's raw files.")

(defun %url-origin (url)
  "URL's origin, `scheme://host[:port]', or NIL when it has none."
  (let ((scheme-end (and (stringp url) (search "://" url))))
    (when scheme-end
      (let* ((start (+ scheme-end 3))
             (end (or (position #\/ url :start start) (length url))))
        (subseq url 0 end)))))

(defun %absolute-url-p (url)
  (and (stringp url) (search "://" url)))

(defun %header-value (headers name)
  "NAME's value in a response's header alist, case-insensitively."
  (loop for (key . value) in headers
        when (string-equal (string key) name)
          return value))

(defun fetch-body (url max-bytes signal timeout-seconds)
  "GET URL, following redirects within its origin, and read at most MAX-BYTES.

Answers a FETCHED-BODY: the octets of a 2xx answer, or the status of anything else
including a redirect that left the origin.  Signals TOO-LARGE over the bound and
NETWORK when no answer arrives; a caller's own cancellation keeps its reason."
  (let ((target url)
        (origin (%url-origin url))
        (response nil))
    (loop for hop from 0 to +max-redirects+
          do (progn
               (%check-aborted signal)
               (setf response (handler-case
                                  (http-request (list :url target
                                                      :method :get
                                                      :max-bytes max-bytes
                                                      :timeout-seconds timeout-seconds))
                                (error (condition)
                                  (%check-aborted signal)
                                  (error 'detail-failure :reason :network
                                         :message (format nil "Could not fetch ~a: ~a"
                                                          target condition)))))
               (let ((location (and (>= (getf response :status) 300)
                                    (< (getf response :status) 400)
                                    (%header-value (getf response :headers) "location"))))
                 (when (or (null location) (not (%absolute-url-p location))
                           (not (equal (%url-origin location) origin)))
                   (return))
                 (setf target location))))
    (if (not (= 200 (getf response :status)))
        (if (and (>= (getf response :status) 200) (< (getf response :status) 300))
            (make-fetched-body t (%octets-of-string (or (getf response :body) "")) 200)
            (make-fetched-body nil nil (getf response :status)))
        (let ((body (or (getf response :body) "")))
          (when (> (length (%octets-of-string body)) max-bytes)
            (error 'detail-failure :reason :too-large
                   :message (format nil "~a exceeds ~a bytes" url max-bytes)))
          (make-fetched-body t (%octets-of-string body) 200)))))

(defparameter +npm-file-sources+ '("jsdelivr" "unpkg" "npmmirror")
  "Every npm file CDN, in the default order.")

(defun npm-file-source-order (configured &optional (preferred '()))
  "CONFIGURED CDNs ordered by PREFERRED, then the remaining configured ones."
  (let* ((first (remove-if-not (lambda (source) (member source preferred :test #'equal)) configured))
         (ordered (stable-sort (copy-list first)
                               (lambda (left right)
                                 (< (or (position left preferred :test #'equal) most-positive-fixnum)
                                    (or (position right preferred :test #'equal) most-positive-fixnum))))))
    (append ordered (remove-if (lambda (source) (member source ordered :test #'equal)) configured))))

(defun encode-path (path)
  "PATH with each `/'-separated segment percent-encoded for a URL."
  (format nil "~{~a~^/~}"
          (loop for segment in (uiop:split-string path :separator "/")
                collect (or (ignore-errors (quri:url-encode segment :encoding :utf-8))
                            segment))))

(defun %npm-file-url (source name version path)
  "SOURCE's URL for PATH of NAME at VERSION."
  (let ((encoded (encode-path path)))
    (cond ((string= source "jsdelivr")
           (format nil "https://cdn.jsdelivr.net/npm/~a@~a/~a" name version encoded))
          ((string= source "unpkg")
           (format nil "https://unpkg.com/~a@~a/~a" name version encoded))
          ((string= source "npmmirror")
           (format nil "https://registry.npmmirror.com/~a/~a/files/~a" name version encoded))
          (t (error "Unknown npm file source: ~a" source)))))

(defclass npm-detail-files ()
  ((name :initarg :name :reader %name)
   (version :initarg :version :reader %version)
   (sources :initarg :sources :reader %sources)
   (timeout-seconds :initarg :timeout-seconds :initform 30 :reader %timeout-seconds))
  (:documentation
   "The DETAIL-FILES source over one published npm package version."))

(defmethod detail-files-key ((files npm-detail-files))
  (format nil "npm:~a@~a" (%name files) (%version files)))

(defmethod detail-files-read ((files npm-detail-files) path max-bytes signal)
  "A 404 from a CDN means the file is absent; another failure asks the next CDN."
  (let ((failures '()))
    (dolist (source (%sources files))
      (let ((url (%npm-file-url source (%name files) (%version files) path)))
        (handler-case
            (let ((body (fetch-body url max-bytes signal (%timeout-seconds files))))
              (cond ((fetched-body-ok-p body) (return-from detail-files-read (fetched-body-bytes body)))
                    ((= 404 (fetched-body-status body)) (return-from detail-files-read nil))
                    (t (push (format nil "~a: HTTP ~a" url (fetched-body-status body)) failures))))
          (detail-failure (condition)
            (if (eq :network (detail-failure-reason condition))
                (push (detail-failure-message condition) failures)
                (error condition))))))
    (error 'detail-failure :reason :network
           :message (format nil "~{~a~^; ~}" (nreverse failures)))))

(defmethod detail-files-readme ((files npm-detail-files) dir max-bytes signal)
  (readme-by-name (lambda (path max read-signal)
                    (detail-files-read files path max read-signal))
                  dir max-bytes signal))

(defun npm-files (name version sources &key (timeout-seconds 30))
  "Files of NAME at exact VERSION, read from SOURCES in order."
  (make-instance 'npm-detail-files :name name :version version
                                   :sources sources
                                   :timeout-seconds timeout-seconds))
