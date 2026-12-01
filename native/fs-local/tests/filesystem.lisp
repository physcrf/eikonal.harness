;;;; filesystem.lisp --- the local backend through the `fs` seam
;;;;
;;;; Stat, whole-file and streamed text reads, atomic guarded writes, version-
;;;; guarded literal edits, symlink identity, and disposal.  Read WINDOWING is
;;;; policy and lives elsewhere, so it is not exercised here.  The concurrency
;;;; specs have no counterpart: a synchronous backend cannot interleave two
;;;; operations, so there is no lock to release and no race to settle.

(in-package #:eikonal.harness.native.fs-local/tests)

(in-suite fs-local-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun config-for (dir &optional limit)
  "The service configuration a mount passes."
  (list* :cwd dir
         (when limit (list :diff-basis-max-bytes limit))))

(defun mount-backend (ctx configuration)
  "Construct the native backend from CONFIGURATION and mount it over CTX.

Answers (VALUES FS FIBER).  FS is read back through HOST-SERVICE under
+FS-SERVICE-NAME+, the same read a production consumer performs; FIBER is the
compat mount whose disposal stops the native context and withdraws the provided
key.  The service is constructed with an explicit :NAME, which is the name the
adapter's `:PROVIDE' alist maps onto the consumer key."
  (multiple-value-bind (instance fiber)
      (eikonal.harness.test-support.fs-testkit:mount-native-fs
       ctx
       (make-local-file-system :name :fs-local-test
                               :configuration configuration))
    (declare (ignore instance))
    (values (eikonal.harness.native.compat:host-service ctx +fs-service-name+)
            fiber)))

(defun backend (&optional limit)
  "Mount the backend over a fresh scratch directory.

Answers (VALUES DIR CTX FS FIBER), which is what a spec destructures."
  (let* ((dir (make-scratch-dir))
         (ctx (cordis:make-context)))
    (multiple-value-bind (fs fiber) (mount-backend ctx (config-for dir limit))
      (values dir ctx fs fiber))))

(defun version-of (fs target)
  "The version FS currently reports for TARGET."
  (let ((info (file-system-stat fs target)))
    (unless info
      (error "expected the target to exist"))
    (fs-info-version info)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test mounts-under-the-fs-service-key-with-a-default-cwd-and-limit
  "The instance is the `fs' key's value, and its defaults resolve from the process cwd.

The source asserted the framework's stored config slot.  The native service has
no framework channel, so the same contract is read behaviorally instead: the key
HOST-SERVICE resolves is the backend, a relative path with no cwd resolves from
the process working directory, and the service's resolved configuration carries
the schema defaults."
  (let ((ctx (cordis:make-context)))
    (multiple-value-bind (fs fiber) (mount-backend ctx nil)
      (unwind-protect
           (let* ((default-cwd (string-right-trim "/" (namestring (uiop:getcwd))))
                  (target (file-system-resolve fs "dsh-fs-local-default-cwd.txt")))
             (is (typep fs 'local-file-system))
             (is (string= (format nil "~a/dsh-fs-local-default-cwd.txt" default-cwd)
                          (fs-target-display-path target)))
             (is (string= (format nil "~a/dsh-fs-local-default-cwd.txt" default-cwd)
                          (fs-target-target-key target)))
             (is (eql +default-diff-basis-max-bytes+
                      (getf (local-file-system-configuration fs)
                            :diff-basis-max-bytes))))
        (cordis:fiber-dispose fiber)))))

(test maps-only-absolute-host-paths-into-its-process-path-namespace
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "image.png")))
      (is (string= path (file-system-process-path-from-host-path fs path)))
      (is (null (file-system-process-path-from-host-path fs "image.png"))))))

(test accepts-the-maximum-diff-basis-limit-and-rejects-unusable-ones
  ;; The constructor runs the schema's validator, so an unusable limit fails the
  ;; composition before a mount can succeed.  The source fixture observed the
  ;; failure through the plugin fiber's error slot; the native fixture observes
  ;; the same named refusal from the constructor.
  (let ((ctx (cordis:make-context)))
    (multiple-value-bind (fs fiber)
        (mount-backend ctx (list :diff-basis-max-bytes +max-diff-basis-bytes+))
      (unwind-protect
           (is (eql +max-diff-basis-bytes+
                    (getf (local-file-system-configuration fs)
                          :diff-basis-max-bytes)))
        (cordis:fiber-dispose fiber))))
  (dolist (limit (list 0 -1 3/2 (1+ +max-diff-basis-bytes+) (1+ (expt 2 53))))
    (let ((condition
            (signalled
             (lambda ()
               (make-local-file-system
                :name :fs-local-invalid
                :configuration (list :diff-basis-max-bytes limit))))))
      (is (typep condition 'error))
      (is (search (format nil "fs-local: diff-basis-max-bytes must be a positive safe integer no greater than ~d"
                          +max-diff-basis-bytes+)
                  (princ-to-string condition))))))

(test a-legacy-consumer-reaches-the-native-backend-through-the-legacy-generic
  ;; The tree row is not swapped yet, so a legacy consumer (the boot working-
  ;; directory plugin, the observation gate) may still call the
  ;; EIKONAL.HARNESS.FS.FS spelling on the instance the adapter provided.  The
  ;; NATIVE.FS bridge specializes those generics on the seam class this backend
  ;; subclasses, so the legacy call reaches the same method with no second bridge
  ;; here.
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "legacy")
    (let ((target (eikonal.harness.fs.fs:file-system-resolve fs "a.txt")))
      (is (string= "legacy"
                   (eikonal.harness.fs.fs:file-system-read-text fs target))))
    (is (null (eikonal.harness.fs.fs:file-system-sandbox-mode fs)))))

(test accepts-the-tree-rows-config-spelling
  ;; The hosted rule passes the local backend's resolved configuration as
  ;; `:CONFIG', the name the source plugin channel used.  The class accepts it as
  ;; the same constructor argument, so switching the rule needs only the class and
  ;; package renamed.
  (let* ((dir (make-scratch-dir))
         (fs (make-local-file-system
              :name :fs-local-config-spelling
              :config (validate-config (list :cwd dir)))))
    (is (string= dir (getf (local-file-system-configuration fs) :cwd)))))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(test resolves-a-relative-path-against-the-call-cwd-not-the-configured-one
  ;; The configured cwd is DIR; a call supplying a DIFFERENT cwd bases the
  ;; relative path there, which is the per-session workspace mapping.
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (let ((other (make-scratch-dir)))
      (write-file (join other "x.txt") "in other")
      (let ((via-other (file-system-resolve fs "x.txt" :cwd other)))
        (is (string= "in other" (file-system-read-text fs via-other)))
        ;; the same relative path with no cwd falls back to DIR, where x.txt is absent
        (is-fs-code +fs-not-found-code+
                    (file-system-read-text fs (file-system-resolve fs "x.txt")))))))

(test ignores-the-call-cwd-for-an-absolute-path
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "abs.txt") "absolute")
    (is (string= "absolute"
                 (file-system-read-text
                  fs (file-system-resolve fs (join dir "abs.txt")
                                             :cwd "/nonexistent-base"))))))

(test resolve-honors-a-pre-aborted-signal
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-aborted-code+
                (file-system-resolve fs "a.txt" :signal (abort-signal)))))

(test projects-process-paths-file-urls-and-canonical-containment
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (make-directory (join dir "nested"))
    (write-file (join (join dir "nested") "file.txt") "text")
    (let* ((root (file-system-resolve fs "."))
           (child (file-system-resolve fs "nested/file.txt"))
           (outside (file-system-resolve fs ".."))
           (real (realpath (join (join dir "nested") "file.txt"))))
      (is (string= real (file-system-process-path fs child)))
      (is (string= (format nil "file://~a" real) (file-system-file-url fs child)))
      (is (file-system-contains fs root root))
      (is (file-system-contains fs root child))
      (is (not (file-system-contains fs root outside))))))

;;; ---------------------------------------------------------------------------
;;; Metadata
;;; ---------------------------------------------------------------------------

(test stat-answers-file-metadata-a-directory-type-and-nil-when-absent
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "hello")
    (let ((info (file-system-stat fs (file-system-resolve fs "a.txt"))))
      (is (eq :file (fs-info-type info)))
      (is (eql 5 (fs-info-size info)))
      (is (stringp (fs-info-version info))))
    (is (eq :directory (fs-info-type (file-system-stat fs (file-system-resolve fs ".")))))
    (is (null (file-system-stat fs (file-system-resolve fs "missing.txt"))))))

(test the-version-changes-after-a-same-size-rewrite-even-with-the-mtime-restored
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "same-size.txt")))
      (write-file path "first")
      (let* ((target (file-system-resolve fs path))
             (before-stats (sb-posix:stat path))
             (before-version (version-of fs target)))
        (file-system-write-text fs target "other")
        (sb-posix:utimes path (sb-posix:stat-mtime before-stats)
                              (sb-posix:stat-mtime before-stats))
        (is (eql (sb-posix:stat-size before-stats) (sb-posix:stat-size (sb-posix:stat path))))
        ;; The replacement is a new inode, so the identity part of the token
        ;; differs whatever the timestamps say; see the version-token note in
        ;; FSIO.LISP for what a second-resolution token cannot see.
        (is (not (string= before-version (version-of fs target))))))))

(test stat-honors-a-pre-aborted-signal
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-aborted-code+
                (file-system-stat fs (file-system-resolve fs "a.txt")
                                     (abort-signal)))))

(test lstat-reports-path-metadata-without-following-the-final-symlink
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "real.txt") "hello")
    (sb-posix:symlink (join dir "real.txt") (join dir "link.txt"))
    (is (eq :file (fs-path-info-type (file-system-lstat fs "real.txt"))))
    (is (eq :symlink (fs-path-info-type (file-system-lstat fs "link.txt"))))
    (is (null (file-system-lstat fs "missing.txt")))))

(test lstat-resolves-relative-paths-against-the-call-cwd
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (let ((other (make-scratch-dir)))
      (write-file (join other "x.txt") "in other")
      (is (eq :file (fs-path-info-type (file-system-lstat fs "x.txt" :cwd other))))
      (is-fs-code +fs-aborted-code+
                  (file-system-lstat fs "x.txt" :cwd other :signal (abort-signal)))
      (is-fs-code +fs-not-found-code+ (file-system-lstat fs "   ")))))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(test read-text-reads-whole-file-text
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") (format nil "one~%two~%three"))
    (is (string= (format nil "one~%two~%three")
                 (file-system-read-text fs (file-system-resolve fs "a.txt"))))))

(test stream-text-answers-the-same-text
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") (format nil "one~%two~%three"))
    (is (string= (format nil "one~%two~%three")
                 (joined-text (file-system-stream-text
                               fs (file-system-resolve fs "a.txt")))))))

(test read-text-rejects-a-missing-file-a-directory-binary-and-invalid-utf-8
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (is-fs-code +fs-not-found-code+
                (file-system-read-text fs (file-system-resolve fs "nope")))
    (is-fs-code +fs-not-regular-file-code+
                (file-system-read-text fs (file-system-resolve fs ".")))
    (write-file-bytes (join dir "bin") (bytes #x68 #x00 #x69))
    (is-fs-code +fs-not-text-code+
                (file-system-read-text fs (file-system-resolve fs "bin")))
    (write-file-bytes (join dir "bad") (bytes #x68 #xff #x69))
    (is-fs-code +fs-not-text-code+
                (file-system-read-text fs (file-system-resolve fs "bad")))))

(test read-bytes-answers-raw-content-without-decoding-or-nul-rejection
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((raw (bytes #x68 #x00 #x69 #xff)))
      (write-file-bytes (join dir "a.bin") raw)
      (is (equalp raw (file-system-read-bytes
                       fs (file-system-resolve fs "a.bin") 4))))))

(test read-bytes-accepts-a-file-exactly-at-the-cap-and-rejects-one-past-it
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file-bytes (join dir "a.bin") (bytes 1 1 1 1))
    (let ((target (file-system-resolve fs "a.bin")))
      (is (= 4 (length (file-system-read-bytes fs target 4))))
      (is-fs-code +fs-too-large-code+ (file-system-read-bytes fs target 3)))))

(test read-bytes-bounds-content-io-when-a-file-grows-after-the-stat-preflight
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "a.bin"))
          (target nil))
      (write-file-bytes path (bytes 1 1 1 1))
      (setf target (file-system-resolve fs "a.bin"))
      (setf (getf (local-file-system-internals fs) :inspect-read-bytes-after-stat)
            (lambda (ignored)
              (declare (ignore ignored))
              (write-file-bytes path (make-array (* 1024 1024)
                                                 :element-type '(unsigned-byte 8)
                                                 :initial-element 2))))
      (is-fs-code +fs-too-large-code+ (file-system-read-bytes fs target 4)))))

(test read-bytes-rejects-a-missing-file-and-a-directory
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-not-found-code+
                (file-system-read-bytes fs (file-system-resolve fs "nope") 1024))
    (is-fs-code +fs-not-regular-file-code+
                (file-system-read-bytes fs (file-system-resolve fs ".") 1024))))

(test read-bytes-reads-under-a-live-signal-and-rejects-an-aborted-one
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.bin") "data")
    (let ((target (file-system-resolve fs "a.bin")))
      (is (= 4 (length (file-system-read-bytes fs target 1024 (live-signal)))))
      (is-fs-code +fs-aborted-code+
                  (file-system-read-bytes fs target 1024 (abort-signal))))))

(defparameter +ramp+
  (make-array 256 :element-type '(unsigned-byte 8)
                  :initial-contents (loop for i from 0 below 256 collect i))
  "256 bytes, each equal to its offset.")

(test read-byte-range-reads-a-window-from-the-middle-of-a-larger-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file-bytes (join dir "ramp.bin") +ramp+)
    (is (equalp (bytes 100 101 102 103)
                (file-system-read-byte-range
                 fs (file-system-resolve fs "ramp.bin")
                 (list :offset 100 :length 4) (live-signal))))))

(test read-byte-range-shortens-a-window-the-file-ends-inside-and-empties-one-past-it
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file-bytes (join dir "ramp.bin") +ramp+)
    (let ((target (file-system-resolve fs "ramp.bin")))
      (is (equalp (bytes 253 254 255)
                  (file-system-read-byte-range fs target (list :offset 253 :length 10))))
      (is (zerop (length (file-system-read-byte-range fs target (list :offset 256 :length 10)))))
      (is (zerop (length (file-system-read-byte-range fs target (list :offset 1000 :length 10))))))))

(test read-byte-range-answers-an-empty-window-for-zero-length-without-touching-content
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file-bytes (join dir "ramp.bin") +ramp+)
    (is (zerop (length (file-system-read-byte-range
                        fs (file-system-resolve fs "ramp.bin")
                        (list :offset 0 :length 0)))))))

(test read-byte-range-carries-nul-and-invalid-utf-8-untouched
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((raw (bytes #x00 #xff #xfe #x41)))
      (write-file-bytes (join dir "a.bin") raw)
      (is (equalp raw (file-system-read-byte-range
                       fs (file-system-resolve fs "a.bin")
                       (list :offset 0 :length 4)))))))

(test read-byte-range-rejects-a-missing-file-a-directory-and-an-aborted-signal
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (is-fs-code +fs-not-found-code+
                (file-system-read-byte-range fs (file-system-resolve fs "nope")
                                                (list :offset 0 :length 1)))
    (is-fs-code +fs-not-regular-file-code+
                (file-system-read-byte-range fs (file-system-resolve fs ".")
                                                (list :offset 0 :length 1)))
    (write-file (join dir "a.bin") "data")
    (is-fs-code +fs-aborted-code+
                (file-system-read-byte-range fs (file-system-resolve fs "a.bin")
                                                (list :offset 0 :length 1)
                                                (abort-signal)))))

;;; ---------------------------------------------------------------------------
;;; Listing
;;; ---------------------------------------------------------------------------

(test list-dir-lists-children-in-stable-order-with-resolved-child-targets
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (make-directory (join (join dir "skills") "dir-skill"))
    (write-file (join (join dir "skills") "zeta.md") "zeta")
    (write-file (join (join dir "skills") "alpha.md") "alpha")
    (sb-posix:symlink (join (join dir "skills") "missing-target")
                      (join (join dir "skills") "broken-link"))
    (let* ((entries (coerce (file-system-list-dir fs (file-system-resolve fs "skills"))
                            'list))
           (entry (lambda (name)
                    (find name entries :key #'fs-dir-entry-name :test #'string=))))
      (is (equal '(("alpha.md" :file) ("broken-link" :other)
                   ("dir-skill" :directory) ("zeta.md" :file))
                 (mapcar (lambda (item) (list (fs-dir-entry-name item)
                                              (fs-dir-entry-type item)))
                         entries)))
      (is (equal (mapcar (lambda (name) (join (join dir "skills") name))
                         '("alpha.md" "broken-link" "dir-skill" "zeta.md"))
                 (mapcar (lambda (item)
                           (fs-target-display-path (fs-dir-entry-target item)))
                         entries)))
      ;; every child that still exists is identified by its own realpath
      (dolist (item entries)
        (when (fs-dir-entry-version item)
          (is (string= (realpath (fs-target-display-path (fs-dir-entry-target item)))
                       (fs-target-target-key (fs-dir-entry-target item))))))
      (is (eql 5 (fs-dir-entry-size (funcall entry "alpha.md"))))
      (is (stringp (fs-dir-entry-version (funcall entry "alpha.md"))))
      (is (null (fs-dir-entry-version (funcall entry "broken-link"))))
      (is (null (fs-dir-entry-size (funcall entry "dir-skill")))))))

(test list-dir-reports-a-missing-directory-as-not-found
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-not-found-code+
                (file-system-list-dir fs (file-system-resolve fs "missing")))))

(test list-dir-reports-a-file-target-as-not-a-directory
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "text")
    (is-fs-code +fs-not-directory-code+
                (file-system-list-dir fs (file-system-resolve fs "a.txt")))))

(test list-dir-honors-a-pre-aborted-signal
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (make-directory (join dir "skills"))
    (is-fs-code +fs-aborted-code+
                (file-system-list-dir fs (file-system-resolve fs "skills")
                                         (abort-signal)))))

;;; ---------------------------------------------------------------------------
;;; Writes
;;; ---------------------------------------------------------------------------

(test create-if-absent-creates-a-new-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let* ((target (file-system-resolve fs "new.txt"))
           (outcome (file-system-write-text fs target "fresh"
                                            (list :kind :create-if-absent))))
      (is (eq :create (fs-write-outcome-operation outcome)))
      (is (string= "fresh" (read-file (join dir "new.txt")))))))

(test create-if-absent-rejects-an-existing-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "old")
    (let ((target (file-system-resolve fs "a.txt")))
      (is-fs-code +fs-not-observed-code+
                  (file-system-write-text fs target "new" (list :kind :create-if-absent))))
    (is (string= "old" (read-file (join dir "a.txt"))))))

(test create-if-absent-preserves-a-competitor-created-after-the-initial-probe
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "a.txt"))
          (target (file-system-resolve fs "a.txt")))
      (setf (getf (local-file-system-internals fs) :inspect-temp)
            (lambda (paths)
              (declare (ignore paths))
              (write-file path "competitor")))
      (is-fs-code +fs-not-observed-code+
                  (file-system-write-text fs target "ours" (list :kind :create-if-absent)))
      (is (string= "competitor" (read-file path))))))

(test create-if-absent-reports-a-race-with-the-unresolved-display-path
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((real-directory (join dir "real-workspace"))
          (linked-directory (join dir "linked-workspace")))
      (sb-posix:mkdir real-directory #o700)
      (sb-posix:symlink real-directory linked-directory)
      (let ((target (file-system-resolve fs "linked-workspace/a.txt")))
        (setf (getf (local-file-system-internals fs) :inspect-temp)
              (lambda (paths)
                (declare (ignore paths))
                (write-file (join real-directory "a.txt") "competitor")))
        (let ((condition (is-fs-code +fs-not-observed-code+
                                     (file-system-write-text
                                      fs target "ours" (list :kind :create-if-absent)))))
          (is (string= (format nil "cannot overwrite existing \"~a\" without reading it first"
                               (join linked-directory "a.txt"))
                       (eikonal.harness.native.llm:harness.error.message condition))))
        (is (string= "competitor" (read-file (join real-directory "a.txt"))))))))

(test create-if-absent-rejects-a-competing-directory-as-not-a-regular-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "a.txt"))
          (target (file-system-resolve fs "a.txt")))
      (setf (getf (local-file-system-internals fs) :inspect-temp)
            (lambda (paths)
              (declare (ignore paths))
              (sb-posix:mkdir path #o700)))
      (is-fs-code +fs-not-regular-file-code+
                  (file-system-write-text fs target "ours" (list :kind :create-if-absent)))
      (is (eq :directory (path-info-type (probe path)))))))

(test create-if-absent-rejects-and-preserves-a-dangling-symbolic-link
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "dangling")))
      (sb-posix:symlink (join dir "missing-target") path)
      (let ((target (file-system-resolve fs "dangling")))
        (is-fs-code +fs-not-regular-file-code+
                    (file-system-write-text fs target "ours"
                                               (list :kind :create-if-absent))))
      (is (null (probe path)))
      (is (eq :symlink (path-info-type (probe-no-follow path)))))))

(test replace-if-version-replaces-when-the-version-matches
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "old")
    (let* ((target (file-system-resolve fs "a.txt"))
           (outcome (file-system-write-text
                     fs target "new"
                     (list :kind :replace-if-version :version (version-of fs target)))))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (string= "new" (read-file (join dir "a.txt")))))))

(test replace-if-version-rejects-a-stale-version
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "v1")
    (let* ((target (file-system-resolve fs "a.txt"))
           (stale (version-of fs target)))
      (write-file (join dir "a.txt") "changed-externally")
      (is-fs-code +fs-stale-version-code+
                  (file-system-write-text fs target "v2"
                                             (list :kind :replace-if-version
                                                   :version stale))))))

(test replace-if-version-rejects-a-deleted-target-as-stale-without-recreating-it
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "a.txt")))
      (write-file path "v1")
      (let* ((target (file-system-resolve fs "a.txt"))
             (version (version-of fs target)))
        (sb-posix:unlink path)
        (is-fs-code +fs-stale-version-code+
                    (file-system-write-text fs target "v2"
                                               (list :kind :replace-if-version
                                                     :version version)))
        (is (not (exists-p path)))))))

(test rejects-writing-onto-a-directory
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (let ((target (file-system-resolve fs ".")))
      (is-fs-code +fs-not-regular-file-code+
                  (file-system-write-text fs target "x" (list :kind :create-if-absent)))
      (is-fs-code +fs-not-regular-file-code+ (file-system-write-text fs target "x")))))

(test an-unconditional-write-creates-then-overwrites
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((created (file-system-write-text fs (file-system-resolve fs "new.txt") "fresh")))
      (is (eq :create (fs-write-outcome-operation created))))
    (is (string= "fresh" (read-file (join dir "new.txt"))))
    (write-file (join dir "a.txt") "old")
    (let ((updated (file-system-write-text fs (file-system-resolve fs "a.txt") "clobbered")))
      (is (eq :update (fs-write-outcome-operation updated))))
    (is (string= "clobbered" (read-file (join dir "a.txt"))))))

(test a-create-reports-no-before-basis-and-the-written-content
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "new.txt") "fresh")))
      (is (null (fs-write-outcome-before outcome)))
      (is (string= "fresh" (fs-write-outcome-after outcome))))))

(test an-overwrite-reports-the-old-content-as-its-basis
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "old body")
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "a.txt") "new body")))
      (is (string= "old body" (fs-write-outcome-before outcome)))
      (is (string= "new body" (fs-write-outcome-after outcome))))))

(test an-overwrite-returns-an-lf-normalized-basis-on-both-sides
  ;; The applied-hunk diff bases on BEFORE and AFTER; if AFTER kept CRLF while
  ;; BEFORE were LF, a CRLF rewrite would read as every line changed.
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((crlf (format nil "a~c~%b~c~%c~c~%" #\Return #\Return #\Return)))
      (write-file (join dir "a.txt") crlf)
      (let ((outcome (file-system-write-text
                      fs (file-system-resolve fs "a.txt")
                      (format nil "a~c~%B~c~%c~c~%" #\Return #\Return #\Return))))
        (is (string= (format nil "a~%b~%c~%") (fs-write-outcome-before outcome)))
        (is (string= (format nil "a~%B~%c~%") (fs-write-outcome-after outcome)))))))

(test an-overwrite-of-a-binary-prior-file-reports-no-basis-and-still-succeeds
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file-bytes (join dir "a.bin") (bytes #x00 #x01 #x02))
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "a.bin") "now text")))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (null (fs-write-outcome-before outcome)))
      (is (string= "now text" (fs-write-outcome-after outcome))))))

(test an-overwrite-of-an-invalid-utf-8-prior-file-reports-no-basis
  ;; 0xff is never valid UTF-8 but is not a NUL, so this exercises the decoder's
  ;; rejection rather than the binary sample's short circuit.
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file-bytes (join dir "a.bin") (bytes #x68 #xff #x69))
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "a.bin") "now valid")))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (null (fs-write-outcome-before outcome)))
      (is (string= "now valid" (fs-write-outcome-after outcome))))))

(test a-prior-file-at-the-whole-file-bound-reports-no-basis
  ;; The configured bound keeps the fixture small: eight bytes at a bound of
  ;; eight pins the exclusive edge.
  (multiple-value-bind (dir ctx fs fiber) (backend 8)
    (declare (ignore ctx fiber))
    (write-file (join dir "big.txt") "12345678")
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "big.txt") "tiny")))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (null (fs-write-outcome-before outcome)))
      (is (string= "tiny" (fs-write-outcome-after outcome))))))

(test new-content-at-the-whole-file-bound-reports-no-basis
  ;; The bound gates BOTH sides: a small-to-huge rewrite's hunk is as large as
  ;; the new content, so a consumer must fall back to a whole-file diff.
  (multiple-value-bind (dir ctx fs fiber) (backend 8)
    (declare (ignore ctx fiber))
    (write-file (join dir "grow.txt") "tiny")
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "grow.txt")
                                              "12345678")))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (null (fs-write-outcome-before outcome)))
      (is (string= "12345678" (fs-write-outcome-after outcome))))))

(test the-new-content-is-gated-by-utf-8-byte-length-not-character-count
  ;; Three CJK characters are nine UTF-8 bytes: below an eight-byte bound by
  ;; characters but at or above it by bytes, so the basis must be declined.
  (multiple-value-bind (dir ctx fs fiber) (backend 8)
    (declare (ignore ctx fiber))
    (write-file (join dir "cjk.txt") "tiny")
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "cjk.txt")
                                              "你好吗")))
      (is (eq :update (fs-write-outcome-operation outcome)))
      (is (null (fs-write-outcome-before outcome)))
      (is (string= "你好吗" (fs-write-outcome-after outcome))))))

(test an-overwrite-below-the-bound-keeps-its-contextual-basis
  (multiple-value-bind (dir ctx fs fiber) (backend 8)
    (declare (ignore ctx fiber))
    (write-file (join dir "small.txt") "1234567")
    (let ((outcome (file-system-write-text fs (file-system-resolve fs "small.txt") "new")))
      (is (string= "1234567" (fs-write-outcome-before outcome)))
      (is (string= "new" (fs-write-outcome-after outcome))))))

(test replace-if-version-answers-the-post-write-version
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "v1")
    (let* ((target (file-system-resolve fs "a.txt"))
           (before (version-of fs target))
           (outcome (file-system-write-text
                     fs target "a much longer replacement body"
                     (list :kind :replace-if-version :version before))))
      (is (not (string= before (fs-write-outcome-version outcome))))
      (is (string= (fs-write-outcome-version outcome) (version-of fs target))))))

(test write-text-honors-a-pre-aborted-signal-without-creating-the-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((target (file-system-resolve fs "aborted.txt")))
      (is-fs-code +fs-aborted-code+
                  (file-system-write-text fs target "x" nil (abort-signal)))
      (is (not (exists-p (join dir "aborted.txt")))))))


;;; ---------------------------------------------------------------------------
;;; Deletes
;;; ---------------------------------------------------------------------------

(test delete-removes-a-file-at-the-matching-version
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "gone.txt") "bye")
    (let* ((target (file-system-resolve fs "gone.txt"))
           (outcome (file-system-delete fs target
                                        (list :version (version-of fs target)))))
      (is (string= "bye" (getf outcome :before)))
      (is (not (exists-p (join dir "gone.txt")))))))

(test delete-without-a-guard-removes-the-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "v1")
    (is (getf (file-system-delete fs (file-system-resolve fs "a.txt")) :before))
    (is (not (exists-p (join dir "a.txt"))))))

(test delete-reports-an-lf-normalized-before
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt")
                (format nil "a~c~%b~c~%" #\Return #\Return))
    (let ((outcome (file-system-delete fs (file-system-resolve fs "a.txt"))))
      (is (string= (format nil "a~%b~%") (getf outcome :before))))))

(test delete-rejects-a-stale-version-and-keeps-the-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "v1")
    (let* ((target (file-system-resolve fs "a.txt"))
           (stale (version-of fs target))
           (path (join dir "a.txt")))
      (write-file path "changed-externally")
      (is-fs-code +fs-stale-version-code+
                  (file-system-delete fs target (list :version stale)))
      (is (exists-p path)))))

(test delete-rejects-a-missing-target-as-stale
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "v1")
    (let* ((target (file-system-resolve fs "a.txt"))
           (version (version-of fs target)))
      (sb-posix:unlink (join dir "a.txt"))
      (is-fs-code +fs-stale-version-code+
                  (file-system-delete fs target (list :version version))))))

(test delete-rejects-a-directory
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-not-regular-file-code+
                (file-system-delete fs (file-system-resolve fs ".")))))

(test delete-honors-a-pre-aborted-signal
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "v1")
    (let ((target (file-system-resolve fs "a.txt")))
      (is-fs-code +fs-aborted-code+
                  (file-system-delete fs target nil (abort-signal)))
      (is (exists-p (join dir "a.txt"))))))

;;; ---------------------------------------------------------------------------
;;; Edits
;;; ---------------------------------------------------------------------------

(test edit-text-applies-a-literal-edit-at-the-matching-version
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "hello world")
    (let* ((target (file-system-resolve fs "a.txt"))
           (outcome (file-system-edit-text
                     fs target
                     (list :old-string "world" :new-string "there" :replace-all nil)
                     (list :version (version-of fs target)))))
      (is (string= "hello there" (fs-edit-outcome-after outcome)))
      (is (string= "hello there" (read-file (join dir "a.txt")))))))

(test edit-text-reports-an-lf-normalized-before-and-after-basis
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt")
                (format nil "a~c~%OLD~c~%b~c~%" #\Return #\Return #\Return))
    (let ((outcome (file-system-edit-text
                    fs (file-system-resolve fs "a.txt")
                    (list :old-string "OLD" :new-string "NEW" :replace-all nil))))
      (is (string= (format nil "a~%OLD~%b~%") (fs-edit-outcome-before outcome)))
      (is (string= (format nil "a~%NEW~%b~%") (fs-edit-outcome-after outcome)))
      ;; the written file keeps its CRLF endings: the basis is the LF-normalized
      ;; diff text, not the on-disk bytes
      (is (string= (format nil "a~c~%NEW~c~%b~c~%" #\Return #\Return #\Return)
                   (read-file (join dir "a.txt")))))))

(test edit-text-checks-the-stale-version-before-literal-matching
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "hello world")
    (let* ((target (file-system-resolve fs "a.txt"))
           (stale (version-of fs target)))
      ;; "world" is gone, so a stale edit must report staleness, not absence
      (write-file (join dir "a.txt") "goodbye")
      (is-fs-code +fs-stale-version-code+
                  (file-system-edit-text
                   fs target
                   (list :old-string "world" :new-string "there" :replace-all nil)
                   (list :version stale))))))

(test edit-text-edits-unconditionally-with-no-expectation
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "hello world")
    (let ((outcome (file-system-edit-text
                    fs (file-system-resolve fs "a.txt")
                    (list :old-string "world" :new-string "there" :replace-all nil))))
      (is (string= "hello there" (fs-edit-outcome-after outcome)))
      (is (string= "hello there" (read-file (join dir "a.txt")))))))

(test edit-text-reports-a-missing-target-as-stale-even-with-no-expectation
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-stale-version-code+
                (file-system-edit-text
                 fs (file-system-resolve fs "missing.txt")
                 (list :old-string "a" :new-string "b" :replace-all nil)))))

(test edit-text-still-reports-literal-match-codes-with-no-expectation
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "hello world")
    (is-fs-code +fs-edit-not-found-code+
                (file-system-edit-text
                 fs (file-system-resolve fs "a.txt")
                 (list :old-string "absent" :new-string "x" :replace-all nil)))))

(test edit-text-rejects-a-deleted-target-as-stale
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "hello")
    (let* ((target (file-system-resolve fs "a.txt"))
           (version (version-of fs target)))
      (sb-posix:unlink (join dir "a.txt"))
      (is-fs-code +fs-stale-version-code+
                  (file-system-edit-text
                   fs target
                   (list :old-string "hello" :new-string "bye" :replace-all nil)
                   (list :version version))))))

(test edit-text-rejects-a-non-regular-target
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber dir))
    (is-fs-code +fs-not-regular-file-code+
                (file-system-edit-text
                 fs (file-system-resolve fs ".")
                 (list :old-string "a" :new-string "b" :replace-all nil)
                 (list :version "v")))))

(test edit-text-rejects-zero-matches-and-ambiguous-matches-at-the-right-version
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "a a a")
    (let* ((target (file-system-resolve fs "a.txt"))
           (version (version-of fs target)))
      (is-fs-code +fs-edit-not-found-code+
                  (file-system-edit-text fs target
                                            (list :old-string "z" :new-string "X"
                                                  :replace-all nil)
                                            (list :version version)))
      (is-fs-code +fs-ambiguous-edit-code+
                  (file-system-edit-text fs target
                                            (list :old-string "a" :new-string "X"
                                                  :replace-all nil)
                                            (list :version version))))))

(test edit-text-replaces-all-matches-with-replace-all
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "a a a")
    (let* ((target (file-system-resolve fs "a.txt"))
           (outcome (file-system-edit-text
                     fs target
                     (list :old-string "a" :new-string "b" :replace-all t)
                     (list :version (version-of fs target)))))
      (is (string= "b b b" (fs-edit-outcome-after outcome)))
      (is (string= "b b b" (read-file (join dir "a.txt")))))))

(test edit-text-rejects-invalid-utf-8-without-rewriting-the-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (let ((path (join dir "bad.txt"))
          (raw (bytes #x68 #xff #x69)))
      (write-file-bytes path raw)
      (let* ((target (file-system-resolve fs "bad.txt"))
             (version (version-of fs target)))
        (is-fs-code +fs-not-text-code+
                    (file-system-edit-text fs target
                                              (list :old-string "h" :new-string "H"
                                                    :replace-all nil)
                                              (list :version version))))
      (is (equalp raw (read-file-bytes path))))))

(test edit-text-honors-a-pre-aborted-signal-without-rewriting-the-file
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "keep")
    (is-fs-code +fs-aborted-code+
                (file-system-edit-text
                 fs (file-system-resolve fs "a.txt")
                 (list :old-string "keep" :new-string "x" :replace-all nil)
                 nil (abort-signal)))
    (is (string= "keep" (read-file (join dir "a.txt"))))))

(test a-successful-edit-refreshes-the-version-so-a-follow-up-edit-proceeds
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "a.txt") "one two")
    (let* ((target (file-system-resolve fs "a.txt"))
           (first (file-system-edit-text
                   fs target
                   (list :old-string "one" :new-string "ONE" :replace-all nil)
                   (list :version (version-of fs target))))
           (second (file-system-edit-text
                    fs target
                    (list :old-string "two" :new-string "TWO" :replace-all nil)
                    (list :version (fs-edit-outcome-version first)))))
      (is (string= "ONE TWO" (fs-edit-outcome-after second)))
      (is (string= "ONE TWO" (read-file (join dir "a.txt")))))))

;;; ---------------------------------------------------------------------------
;;; Symlink identity
;;; ---------------------------------------------------------------------------

(test two-paths-through-a-symlink-share-one-version-and-write-the-real-target
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "real.txt") "hello")
    (sb-posix:symlink (join dir "real.txt") (join dir "link.txt"))
    (let ((via-real (file-system-resolve fs "real.txt"))
          (via-link (file-system-resolve fs "link.txt")))
      (is (string= (fs-target-target-key via-real) (fs-target-target-key via-link)))
      (file-system-edit-text fs via-link
                                (list :old-string "hello" :new-string "bye"
                                      :replace-all nil)
                                (list :version (version-of fs via-real))))
    (is (string= "bye" (read-file (join dir "real.txt"))))
    ;; the link itself is still a link, not a replaced file
    (is (eq :symlink (path-info-type (probe-no-follow (join dir "link.txt")))))))

(test a-stale-change-is-detected-across-both-paths
  (multiple-value-bind (dir ctx fs fiber) (backend)
    (declare (ignore ctx fiber))
    (write-file (join dir "real.txt") "hello")
    (sb-posix:symlink (join dir "real.txt") (join dir "link.txt"))
    (let ((stale (version-of fs (file-system-resolve fs "real.txt"))))
      (write-file (join dir "real.txt") "changed")
      (is-fs-code +fs-stale-version-code+
                  (file-system-edit-text
                   fs (file-system-resolve fs "link.txt")
                   (list :old-string "hello" :new-string "bye" :replace-all nil)
                   (list :version stale))))))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(test disposing-the-fiber-withdraws-the-service
  (let* ((dir (make-scratch-dir))
         (ctx (cordis:make-context)))
    (multiple-value-bind (fs fiber) (mount-backend ctx (config-for dir))
      (declare (ignore fs))
      (is (typep (cordis:context-get ctx +fs-service-name+) 'local-file-system))
      (cordis:fiber-dispose fiber)
      (is (null (cordis:context-get ctx +fs-service-name+))))))
