;;;; fsio.lisp --- the Cordis-free mechanics
;;;;
;;;; Path resolution, metadata probes, whole-file and windowed reads, binary and
;;;; UTF-8 rejection, atomic-write temp safety, literal edit matching, and
;;;; line-ending handling.  Line WINDOWING is policy and lives elsewhere, so it
;;;; is not tested here.

(in-package #:eikonal.harness.native.fs-local/tests)

(in-suite fs-local-suite)

;;; ---------------------------------------------------------------------------
;;; Path resolution
;;; ---------------------------------------------------------------------------

(test resolves-a-relative-path-from-cwd-and-realpaths-it
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file "hi")
    (let ((target (resolve-local-target dir "a.txt")))
      (is (string= file (local-target-display-path target)))
      (is (string= (realpath file) (local-target-target-key target))))))

(test expands-a-leading-tilde-and-leaves-the-rest-literal
  ;; 0.2.1-rc.2 resolves the REQUESTED path through the host home directory: a
  ;; bare `~' and a `~/' prefix expand, while `~user', a later `~' segment, and a
  ;; directory entry spelled `~...' stay literal.
  (let ((home (eikonal.harness.util.home-paths:home-directory))
        (cwd "/tmp/fs-local-home-test"))
    (is (string= home (local-display-path cwd "~")))
    (is (string= (join home "notes.txt")
                 (local-display-path cwd "~/notes.txt")))
    (is (string= (join cwd "~other/notes.txt")
                 (local-display-path cwd "~other/notes.txt")))
    (is (string= (join cwd "a/~/b")
                 (local-display-path cwd "a/~/b")))))

(test uses-the-realpathed-parent-and-basename-when-the-file-does-not-exist
  (let ((dir (make-scratch-dir)))
    (is (string= (join (realpath dir) "missing.txt")
                 (local-target-target-key (resolve-local-target dir "missing.txt"))))))

(test two-paths-to-the-same-file-through-a-symlink-share-one-key
  (let* ((dir (make-scratch-dir))
         (real (join dir "real.txt"))
         (link (join dir "link.txt")))
    (write-file real "hi")
    (sb-posix:symlink real link)
    (let ((via-real (resolve-local-target dir "real.txt"))
          (via-link (resolve-local-target dir "link.txt")))
      (is (string= (local-target-target-key via-real)
                   (local-target-target-key via-link)))
      (is (string= link (local-target-display-path via-link))))))

(test realpaths-the-nearest-existing-ancestor-when-intermediate-dirs-are-missing
  (let ((dir (make-scratch-dir)))
    (is (string= (join (realpath dir) "no-such-dir/child.txt")
                 (local-target-target-key
                  (resolve-local-target dir "no-such-dir/child.txt"))))))

(test keeps-the-key-stable-across-create-when-an-ancestor-is-a-symlink
  ;; A symlinked workspace root with a not-yet-created subdirectory: the
  ;; pre-create key (through the symlink, missing parent) must equal the
  ;; post-create key (the file exists, realpathed), so observed state survives.
  (let* ((dir (make-scratch-dir))
         (real-root (join dir "real-root"))
         (link-root (join dir "link-root")))
    (sb-posix:mkdir real-root #o700)
    (sb-posix:symlink real-root link-root)
    (let ((before (resolve-local-target link-root "sub/file.txt")))
      (make-directory (join real-root "sub"))
      (write-file (join real-root "sub/file.txt") "hi")
      (let ((after (resolve-local-target link-root "sub/file.txt")))
        (is (string= (local-target-target-key before)
                     (local-target-target-key after)))))))

(test rejects-a-blank-path
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+ (resolve-local-target dir "   "))))

(test anchors-a-relative-cwd-before-retaining-parent-traversal-in-a-display-path
  (let* ((dir (make-scratch-dir))
         (cwd (relative-path (string-right-trim "/" (namestring (uiop:getcwd))) dir)))
    (make-directory (join dir "nested"))
    (let* ((target (resolve-local-target cwd "nested/../created.txt"))
           (display (local-target-display-path target))
           (key (local-target-target-key target)))
      (is (eikonal.harness.util.home-paths:absolute-path-p display))
      (is (string= (join (realpath dir) "created.txt") key))
      (is (string= key (local-target-target-key (resolve-local-target cwd display)))))))

(test rejects-parent-traversal-through-a-missing-directory-hierarchy
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+
                (resolve-local-target dir "missing/deeper/../created.txt"))))

(test resolves-parent-traversal-after-a-symlink
  (let* ((dir (make-scratch-dir))
         (physical (join dir "physical"))
         (lexical (join dir "lexical")))
    (make-directory (join physical "nested"))
    (sb-posix:mkdir lexical #o700)
    (sb-posix:symlink (join physical "nested") (join lexical "link"))
    (let ((before (resolve-local-target (format nil "~a/.." (join lexical "link"))
                                        "created.txt")))
      (is (string= (join (realpath physical) "created.txt")
                   (local-target-target-key before)))
      (write-file (join physical "created.txt") "physical")
      (is (string= (local-target-target-key before)
                   (local-target-target-key
                    (resolve-local-target dir "lexical/link/../created.txt"))))
      (is-fs-code +fs-not-found-code+
                  (resolve-local-target dir "missing/../created.txt")))))

(test rejects-a-path-whose-ancestor-is-a-file
  ;; "afile" is a regular file, so "afile/child.txt" hits ENOTDIR on realpath; the
  ;; kernel's own error must become the structured taxonomy so a tool result keeps
  ;; its { name, code } metadata.
  (let ((dir (make-scratch-dir)))
    (write-file (join dir "afile") "i am a file")
    (let ((condition (is-fs-code +fs-not-found-code+
                                 (resolve-local-target dir "afile/child.txt"))))
      (is (search "a parent path segment is not a directory"
                  (eikonal.harness.native.llm:harness.error.message condition))))))

;;; ---------------------------------------------------------------------------
;;; Metadata
;;; ---------------------------------------------------------------------------

(test probe-answers-nil-for-a-missing-path-and-metadata-for-a-file
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (is (null (probe (join dir "nope"))))
    (write-file file "hi")
    (let ((info (probe file)))
      (is (eq :file (path-info-type info)))
      (is (eql 2 (path-info-size info)))
      (is (stringp (path-info-version info))))))

(test probe-reports-a-directory
  (let* ((dir (make-scratch-dir))
         (sub (join dir "sub")))
    (sb-posix:mkdir sub #o700)
    (is (eq :directory (path-info-type (probe sub))))))

(test probe-reports-a-special-entry-as-other
  ;; The original makes a unix socket for this fixture; a fifo reaches the same
  ;; branch of the type test with one syscall and no socket library.
  (let* ((dir (make-scratch-dir))
         (fifo (join dir "pipe")))
    (sb-posix:mkfifo fifo #o600)
    (is (eq :other (path-info-type (probe fifo))))))

(test probe-answers-nil-when-an-ancestor-segment-is-a-file
  (let ((dir (make-scratch-dir)))
    (write-file (join dir "afile") "i am a file")
    (is (null (probe (join dir "afile/child.txt"))))))

(test probe-no-follow-reports-a-symlink-without-following-it
  (let* ((dir (make-scratch-dir))
         (real (join dir "real.txt"))
         (link (join dir "link.txt")))
    (write-file real "hi")
    (sb-posix:symlink real link)
    (is (eq :file (path-info-type (probe-no-follow real))))
    (let ((info (probe-no-follow link)))
      (is (eq :symlink (path-info-type info)))
      (is (stringp (path-info-version info)))
      (is (plusp (path-info-size info))))))

(test probe-no-follow-answers-nil-for-a-missing-path-or-a-file-ancestor
  (let ((dir (make-scratch-dir)))
    (is (null (probe-no-follow (join dir "missing"))))
    (write-file (join dir "afile") "i am a file")
    (is (null (probe-no-follow (join dir "afile/child.txt"))))))

;;; ---------------------------------------------------------------------------
;;; Listing
;;; ---------------------------------------------------------------------------

(defun listed (path &optional signal)
  "PATH's children as a list, the way a spec reads a listing."
  (coerce (list-directory (local-target path) signal) 'list))

(defun listed-entry (path name)
  "The entry NAME in PATH's listing, or NIL."
  (find name (listed path) :key #'local-dir-entry-name :test #'string=))

(test preserves-physical-parent-traversal-in-displayed-child-paths
  (let* ((dir (make-scratch-dir))
         (lexical (join dir "lexical"))
         (physical (join dir "physical")))
    (sb-posix:mkdir lexical #o700)
    (make-directory (join physical "nested"))
    (sb-posix:symlink (join physical "nested") (join lexical "link"))
    (write-file (join lexical "same.txt") "lexical file")
    (write-file (join physical "same.txt") "physical file")
    (let* ((parent (resolve-local-target dir "lexical/link/.."))
           (child (find "same.txt" (coerce (list-directory parent) 'list)
                        :key #'local-dir-entry-name :test #'string=))
           (child-target (local-dir-entry-target child))
           (child-display (local-target-display-path child-target)))
      (is (string= "physical file" (read-file child-display)))
      (is (string= (local-target-target-key child-target)
                   (local-target-target-key (resolve-local-target dir child-display)))))))

(test lists-direct-children-in-stable-order-without-reading-content
  (let* ((dir (make-scratch-dir))
         (root (join dir "skills")))
    (make-directory (join root "dir-skill"))
    (write-file (join root "zeta.md") "zeta")
    (write-file (join root "alpha.md") "alpha")
    (sb-posix:symlink (join root "missing-target") (join root "broken-link"))
    (is (equal '(("alpha.md" :file) ("broken-link" :other)
                 ("dir-skill" :directory) ("zeta.md" :file))
               (mapcar (lambda (entry)
                         (list (local-dir-entry-name entry)
                               (local-dir-entry-type entry)))
                       (listed root))))
    (let ((alpha (listed-entry root "alpha.md")))
      (is (eql 5 (local-dir-entry-size alpha)))
      (is (stringp (local-dir-entry-version alpha))))
    (is (null (local-dir-entry-version (listed-entry root "broken-link"))))
    (is (null (local-dir-entry-size (listed-entry root "dir-skill"))))))

(test derives-child-target-keys-from-the-listed-parent-identity
  (let* ((dir (make-scratch-dir))
         (real-one (join dir "real-one"))
         (real-two (join dir "real-two"))
         (link (join dir "link")))
    (sb-posix:mkdir real-one #o700)
    (sb-posix:mkdir real-two #o700)
    (write-file (join real-one "same.txt") "one")
    (write-file (join real-two "same.txt") "different two")
    (sb-posix:symlink real-one link)
    (let ((target (resolve-local-target dir "link")))
      (sb-posix:unlink link)
      (sb-posix:symlink real-two link)
      (let* ((entries (coerce (list-directory target) 'list))
             (child-target (local-dir-entry-target (first entries))))
        (is (= 1 (length entries)))
        (is (string= "same.txt" (local-dir-entry-name (first entries))))
        (is (string= (join link "same.txt")
                     (local-target-display-path child-target)))
        (is (string= (realpath (join real-one "same.txt"))
                     (local-target-target-key child-target)))
        (is (eql 3 (local-dir-entry-size (first entries))))))))

(test lists-a-symbolic-link-as-an-entry-of-its-own
  ;; This case has no upstream counterpart, and it is the one SBCL's DIRECTORY
  ;; cannot answer: with `:resolve-symlinks` a link is replaced by its target, so
  ;; `to-file` would collapse into `real.txt` and `to-dir` into `sub`; without it
  ;; the dangling link disappears.  The port's own listing needed its own pin.
  (let* ((dir (make-scratch-dir))
         (root (join dir "links")))
    (make-directory (join root "sub"))
    (write-file (join root "real.txt") "x")
    (sb-posix:symlink (join root "real.txt") (join root "to-file"))
    (sb-posix:symlink (join root "sub") (join root "to-dir"))
    (sb-posix:symlink (join root "missing") (join root "dangling"))
    (is (equal '("dangling" "real.txt" "sub" "to-dir" "to-file")
               (sort (directory-entry-names root) #'string<)))
    (is (equal '(("dangling" :other) ("real.txt" :file) ("sub" :directory)
                 ("to-dir" :directory) ("to-file" :file))
               (mapcar (lambda (entry)
                         (list (local-dir-entry-name entry)
                               (local-dir-entry-type entry)))
                       (listed root))))))

(test rejects-missing-non-directory-and-aborted-listing-requests
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+ (list-directory (local-target (join dir "missing"))))
    (write-file (join dir "a.txt") "hi")
    (is-fs-code +fs-not-directory-code+ (list-directory (local-target (join dir "a.txt"))))
    (is-fs-code +fs-aborted-code+ (list-directory (local-target dir) (abort-signal)))))

(test translates-directory-permission-failures-into-permission-denied
  (let* ((dir (make-scratch-dir))
         (root (join dir "restricted")))
    (sb-posix:mkdir root #o700)
    (sb-posix:chmod root #o000)
    (unwind-protect
         (let ((condition (signalled (lambda () (list-directory (local-target root))))))
           ;; A root-like environment may still list a mode-000 directory.
           (when condition
             (is (string= +fs-permission-denied-code+
                          (eikonal.harness.native.llm:harness.error.code condition)))))
      (sb-posix:chmod root #o700))))

(test translates-preflight-metadata-io-failures-into-io-error
  (let* ((dir (make-scratch-dir))
         (loop-path (join dir "loop")))
    (sb-posix:symlink loop-path loop-path)
    (is-fs-code +fs-io-error-code+ (list-directory (local-target loop-path)))))

(test translates-child-resolution-failures-into-structured-listing-errors
  (let* ((dir (make-scratch-dir))
         (root (join dir "listed"))
         (loop-path (join root "loop")))
    (sb-posix:mkdir root #o700)
    (sb-posix:symlink loop-path loop-path)
    (is-fs-code +fs-io-error-code+ (list-directory (local-target root)))))

(test translates-child-permission-failures-into-permission-denied
  (let* ((dir (make-scratch-dir))
         (root (join dir "listed"))
         (protected (join dir "protected"))
         (secret (join protected "secret")))
    (sb-posix:mkdir root #o700)
    (make-directory secret)
    (sb-posix:symlink secret (join root "secret-link"))
    (sb-posix:chmod protected #o000)
    (unwind-protect
         (let ((condition (signalled (lambda () (list-directory (local-target root))))))
           (when condition
             (is (string= +fs-permission-denied-code+
                          (eikonal.harness.native.llm:harness.error.code condition)))))
      (sb-posix:chmod protected #o700))))

;;; ---------------------------------------------------------------------------
;;; Whole-text reads
;;; ---------------------------------------------------------------------------

(test read-whole-text-reads-a-small-file
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file (format nil "one~%two~%three"))
    (is (string= (format nil "one~%two~%three") (read-whole-text (local-target file))))))

(test read-whole-text-rejects-a-missing-file-and-a-directory
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+ (read-whole-text (local-target (join dir "nope"))))
    (is-fs-code +fs-not-regular-file-code+ (read-whole-text (local-target dir)))))

(test read-whole-text-rejects-binary-and-invalid-utf-8
  (let ((dir (make-scratch-dir)))
    (write-file-bytes (join dir "bin") (bytes #x68 #x00 #x69))
    (is-fs-code +fs-not-text-code+ (read-whole-text (local-target (join dir "bin"))))
    (write-file-bytes (join dir "bad") (bytes #x68 #xff #x69))
    (is-fs-code +fs-not-text-code+ (read-whole-text (local-target (join dir "bad"))))))

(test read-whole-text-honors-a-pre-aborted-signal
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file "one")
    (is-fs-code +fs-aborted-code+
                (read-whole-text (local-target file) (abort-signal)))))

(test read-whole-text-passes-a-live-signal-through
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file (format nil "one~%two"))
    (is (string= (format nil "one~%two")
                 (read-whole-text (local-target file) (live-signal))))))

;;; ---------------------------------------------------------------------------
;;; Raw reads
;;; ---------------------------------------------------------------------------

(test read-whole-bytes-answers-raw-content-and-enforces-the-cap
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.bin"))
         (raw (bytes #x68 #x00 #x69 #xff)))
    (write-file-bytes file raw)
    (is (equalp raw (read-whole-bytes (local-target file) 4)))
    (is (equalp raw (read-whole-bytes (local-target file) 4 nil (make-fsio-internals))))
    (is-fs-code +fs-too-large-code+ (read-whole-bytes (local-target file) 3))))

(test read-whole-bytes-bounds-content-io-when-a-file-grows-after-the-stat
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.bin"))
         (internals (make-fsio-internals)))
    (write-file-bytes file (bytes 1 1 1 1))
    (setf (getf internals :inspect-read-bytes-after-stat)
          (lambda (target)
            (declare (ignore target))
            (write-file-bytes file (make-array (* 1024 1024) :element-type '(unsigned-byte 8)
                                                            :initial-element 2))))
    (is-fs-code +fs-too-large-code+
                (read-whole-bytes (local-target file) 4 nil internals))))

(test read-whole-bytes-rejects-a-missing-file-and-a-directory
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+
                (read-whole-bytes (local-target (join dir "nope")) 1024))
    (is-fs-code +fs-not-regular-file-code+ (read-whole-bytes (local-target dir) 1024))))

(test read-whole-bytes-honors-both-signal-states
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.bin")))
    (write-file file "data")
    (is (= 4 (length (read-whole-bytes (local-target file) 1024 (live-signal)))))
    (is-fs-code +fs-aborted-code+
                (read-whole-bytes (local-target file) 1024 (abort-signal)))))

(test a-byte-window-shortens-at-the-end-and-empties-past-it
  (let* ((dir (make-scratch-dir))
         (file (join dir "ramp.bin"))
         (ramp (make-array 256 :element-type '(unsigned-byte 8)
                               :initial-contents (loop for i from 0 below 256 collect i))))
    (write-file-bytes file ramp)
    (let ((target (local-target file)))
      (is (equalp (bytes 100 101 102 103)
                  (read-byte-window target (list :offset 100 :length 4))))
      (is (equalp (bytes 253 254 255)
                  (read-byte-window target (list :offset 253 :length 10))))
      (is (zerop (length (read-byte-window target (list :offset 256 :length 10)))))
      (is (zerop (length (read-byte-window target (list :offset 1000 :length 10)))))
      (is (zerop (length (read-byte-window target (list :offset 0 :length 0))))))))

(test a-byte-window-carries-nul-and-invalid-utf-8-untouched
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.bin"))
         (raw (bytes #x00 #xff #xfe #x41)))
    (write-file-bytes file raw)
    (is (equalp raw (read-byte-window (local-target file) (list :offset 0 :length 4))))))

(test a-byte-window-rejects-a-missing-file-a-directory-and-an-aborted-signal
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+
                (read-byte-window (local-target (join dir "nope")) (list :offset 0 :length 1)))
    (is-fs-code +fs-not-regular-file-code+
                (read-byte-window (local-target dir) (list :offset 0 :length 1)))
    (write-file (join dir "a.bin") "data")
    (is-fs-code +fs-aborted-code+
                (read-byte-window (local-target (join dir "a.bin"))
                                  (list :offset 0 :length 1) (abort-signal)))))

;;; ---------------------------------------------------------------------------
;;; The diff basis
;;; ---------------------------------------------------------------------------

(test the-diff-basis-is-normalized-and-requires-a-file-strictly-below-the-limit
  (let* ((dir (make-scratch-dir))
         (file (join dir "basis.txt")))
    (write-file file (format nil "a~c~%b" #\Return))
    (is (string= (format nil "a~%b") (read-text-for-diff file 5)))
    (is (null (read-text-for-diff file 4)))))

(test the-diff-basis-bounds-the-opened-file-rather-than-an-earlier-size
  (let* ((dir (make-scratch-dir))
         (file (join dir "replaced.txt")))
    (write-file file "tiny")
    (is (< (path-info-size (probe file)) 8))
    (write-file file "123456789")
    (is (null (read-text-for-diff file 8)))))

(test the-diff-basis-answers-nil-when-the-file-vanishes-before-it-opens
  (let ((dir (make-scratch-dir)))
    (is (null (read-text-for-diff (join dir "deleted-after-preflight.txt") 32)))))

(test the-diff-basis-answers-nil-for-binary-and-invalid-utf-8
  (let ((dir (make-scratch-dir)))
    (write-file-bytes (join dir "bin") (bytes #x68 #x00 #x69))
    (write-file-bytes (join dir "bad") (bytes #x68 #xff #x69))
    (is (null (read-text-for-diff (join dir "bin") 8)))
    (is (null (read-text-for-diff (join dir "bad") 8)))))

(test the-diff-basis-honors-a-pre-aborted-signal
  (let* ((dir (make-scratch-dir))
         (file (join dir "basis.txt")))
    (write-file file "text")
    (is-fs-code +fs-aborted-code+
                (read-text-for-diff file 8 (abort-signal)))))

;;; ---------------------------------------------------------------------------
;;; Streamed reads
;;; ---------------------------------------------------------------------------

(test streamed-text-reads-the-whole-file
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file (format nil "one~%two~%three"))
    (is (string= (format nil "one~%two~%three")
                 (joined-text (stream-whole-text (local-target file)))))))

(test streamed-text-reads-a-large-multi-chunk-file
  (let* ((dir (make-scratch-dir))
         (file (join dir "big.txt"))
         (content (join-lines
                   (loop for index from 0 below 50
                         collect (format nil "line ~d: ~a" index
                                         (make-string 3000 :initial-element #\x))))))
    (write-file file content)
    (is (string= content (joined-text (stream-whole-text (local-target file)))))))

(test streamed-text-rejects-a-missing-file-a-directory-binary-and-invalid-utf-8
  (let ((dir (make-scratch-dir)))
    (is-fs-code +fs-not-found-code+
                (stream-whole-text (local-target (join dir "nope"))))
    (is-fs-code +fs-not-regular-file-code+ (stream-whole-text (local-target dir)))
    (write-file-bytes (join dir "bin") (bytes #x68 #x00 #x69))
    (is-fs-code +fs-not-text-code+ (stream-whole-text (local-target (join dir "bin"))))
    (write-file-bytes (join dir "bad") (bytes #x68 #xff #x69))
    (is-fs-code +fs-not-text-code+ (stream-whole-text (local-target (join dir "bad"))))))

(test streamed-text-honors-both-signal-states
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file (format nil "one~%two"))
    (is (string= (format nil "one~%two")
                 (joined-text (stream-whole-text (local-target file) (live-signal)))))
    (is-fs-code +fs-aborted-code+
                (stream-whole-text (local-target file) (abort-signal)))))

;;; ---------------------------------------------------------------------------
;;; Atomic writes
;;; ---------------------------------------------------------------------------

(defun temporary-entries (directory)
  "The entries of DIRECTORY whose name names a staging artifact."
  (remove-if-not (lambda (name) (search ".tmp" name)) (entries directory)))

(test writes-through-a-private-staging-dir-and-an-owner-only-temp-file
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt"))
         (inspected nil)
         (internals (make-fsio-internals)))
    (write-file file "old")
    (sb-posix:chmod file #o640)
    (setf (getf internals :inspect-temp)
          (lambda (paths)
            (setf inspected t)
            (is (eq :directory (path-info-type (probe (getf paths :staging-dir)))))
            (is (eq :file (path-info-type (probe (getf paths :temp-path)))))
            (is (eql #o700 (permission-bits (getf paths :staging-dir))))
            (is (eql #o600 (permission-bits (getf paths :temp-path))))))
    (write-file-atomic file "hello" #o640 nil internals)
    (is (not (null inspected)))
    (is (string= "hello" (read-file file)))
    (is (eql #o640 (permission-bits file)))
    (is (null (temporary-entries dir)))))

(test maps-a-non-collision-guarded-create-publication-failure
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt"))
         (denied (make-condition 'sb-posix:syscall-error :errno sb-posix:eacces)))
    (let ((condition (signalled
                      (lambda ()
                        (write-file-atomic file "ours" nil nil
                                           (list :link-file
                                                 (lambda (temp target)
                                                   (declare (ignore temp target))
                                                   (error denied)))
                                           (list :display-path file))))))
      (is (typep condition 'fs-error))
      (is (string= +fs-io-error-code+ (eikonal.harness.native.llm:harness.error.code condition)))
      (is (eq denied (eikonal.harness.native.llm:harness.error.cause condition))))
    (is (not (exists-p file)))
    (is (null (temporary-entries dir)))))

(test maps-a-guarded-create-target-inspection-failure
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt"))
         (link-failure (make-condition 'sb-posix:syscall-error :errno 5))
         (inspection-failure (make-condition 'sb-posix:syscall-error :errno sb-posix:eacces)))
    (let ((condition (signalled
                      (lambda ()
                        (write-file-atomic file "ours" nil nil
                                           (list :link-file
                                                 (lambda (temp target)
                                                   (declare (ignore temp target))
                                                   (error link-failure))
                                                 :inspect-publication-target
                                                 (lambda (path)
                                                   (declare (ignore path))
                                                   (error inspection-failure)))
                                           (list :display-path file))))))
      (is (string= +fs-io-error-code+ (eikonal.harness.native.llm:harness.error.code condition)))
      (is (eq inspection-failure (eikonal.harness.native.llm:harness.error.cause condition))))
    (is (not (exists-p file)))
    (is (null (temporary-entries dir)))))

(test rejects-a-guarded-create-collision-that-vanishes-before-inspection
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt"))
         (collision (make-condition 'sb-posix:syscall-error :errno sb-posix:eexist)))
    (let ((condition (signalled
                      (lambda ()
                        (write-file-atomic file "ours" nil nil
                                           (list :link-file
                                                 (lambda (temp target)
                                                   (declare (ignore temp target))
                                                   (error collision)))
                                           (list :display-path file))))))
      (is (string= +fs-not-observed-code+ (eikonal.harness.native.llm:harness.error.code condition)))
      (is (string= (format nil "cannot overwrite existing \"~a\" without reading it first" file)
                   (eikonal.harness.native.llm:harness.error.message condition)))
      (is (eq collision (eikonal.harness.native.llm:harness.error.cause condition))))
    (is (not (exists-p file)))
    (is (null (temporary-entries dir)))))

(test uses-the-display-path-and-target-type-when-guarded-publication-finds-a-competitor
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt"))
         (display-path (join (join dir "linked-workspace") "a.txt")))
    (let ((condition (signalled
                      (lambda ()
                        (write-file-atomic file "ours" nil nil
                                           (list :inspect-temp
                                                 (lambda (paths)
                                                   (declare (ignore paths))
                                                   (write-file file "competitor")))
                                           (list :display-path display-path))))))
      (is (string= +fs-not-observed-code+ (eikonal.harness.native.llm:harness.error.code condition)))
      (is (string= (format nil "cannot overwrite existing \"~a\" without reading it first"
                           display-path)
                   (eikonal.harness.native.llm:harness.error.message condition))))
    (is (string= "competitor" (read-file file)))
    (sb-posix:unlink file)
    (let ((condition (signalled
                      (lambda ()
                        (write-file-atomic file "ours" nil nil
                                           (list :inspect-temp
                                                 (lambda (paths)
                                                   (declare (ignore paths))
                                                   (sb-posix:mkdir file #o700)))
                                           (list :display-path display-path))))))
      (is (string= +fs-not-regular-file-code+ (eikonal.harness.native.llm:harness.error.code condition)))
      (is (string= (format nil "cannot write \"~a\": not a regular file" display-path)
                   (eikonal.harness.native.llm:harness.error.message condition))))
    (is (eq :directory (path-info-type (probe file))))))

(test does-not-turn-a-post-commit-staging-cleanup-failure-into-a-failed-write
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (is (null (signalled
               (lambda ()
                 (write-file-atomic file "ours" nil nil
                                    (list :remove-staging-dir
                                          (lambda (path)
                                            (declare (ignore path))
                                            (error "staging cleanup failed")))
                                    (list :display-path file))))))
    (is (string= "ours" (read-file file)))))

(test creates-new-files-owner-only-by-default
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file-atomic file "hello" nil nil)
    (is (eql #o600 (permission-bits file)))))

(test opens-staging-paths-exclusively
  ;; A pre-existing staging path is never clobbered.
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt"))
         (temp-dir-name ".fixed-temp.tmpdir"))
    (sb-posix:mkdir (join dir temp-dir-name) #o700)
    (write-file (join (join dir temp-dir-name) "PRECIOUS") "keep")
    (is (eql sb-posix:eexist
             (errno-of (lambda ()
                         (write-file-atomic file "hello" nil nil
                                            (list :temp-dir-name
                                                  (lambda (path)
                                                    (declare (ignore path))
                                                    temp-dir-name)))))))
    (is (string= "keep" (read-file (join (join dir temp-dir-name) "PRECIOUS"))))
    (is (not (exists-p file)))))

(test creates-parent-directories-as-needed
  (let* ((dir (make-scratch-dir))
         (file (join (join (join dir "nested") "deep") "a.txt")))
    (write-file-atomic file "hi" nil nil)
    (is (string= "hi" (read-file file)))))

(test write-file-atomic-passes-a-live-signal-through
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file-atomic file "hi" nil (live-signal))
    (is (string= "hi" (read-file file)))))

(test write-file-atomic-aborts-before-writing-when-the-signal-already-fired
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (is-fs-code +fs-aborted-code+ (write-file-atomic file "hi" nil (abort-signal)))
    (is (not (exists-p file)))))

(test cleans-up-the-staging-artifacts-when-the-final-rename-fails
  (let* ((dir (make-scratch-dir))
         (occupied (join dir "occupied")))
    (sb-posix:mkdir occupied #o700)
    (is (typep (signalled (lambda () (write-file-atomic occupied "hi" nil nil))) 'error))
    (is (null (temporary-entries dir)))))

;;; ---------------------------------------------------------------------------
;;; Literal edits
;;; ---------------------------------------------------------------------------

(test apply-literal-edit-replaces-a-unique-match
  (let ((edited (apply-literal-edit "a b c" "b" "X" nil "f")))
    (is (string= "a X c" (getf edited :content)))
    (is (eql 1 (getf edited :replacements)))))

(test apply-literal-edit-rejects-zero-matches
  (is-fs-code +fs-edit-not-found-code+ (apply-literal-edit "a b c" "z" "X" nil "f")))

(test apply-literal-edit-rejects-an-empty-old-string
  (is-fs-code +fs-edit-not-found-code+ (apply-literal-edit "a b c" "" "X" nil "f")))

(test apply-literal-edit-rejects-multiple-matches-without-replace-all
  (is-fs-code +fs-ambiguous-edit-code+ (apply-literal-edit "a a a" "a" "X" nil "f")))

(test apply-literal-edit-replaces-all-matches-with-replace-all
  (let ((edited (apply-literal-edit "a a a" "a" "X" t "f")))
    (is (string= "X X X" (getf edited :content)))
    (is (eql 3 (getf edited :replacements)))))

(test apply-literal-edit-matches-across-normalized-line-endings
  (is (eql 1 (getf (apply-literal-edit (format nil "one~%two") (format nil "one~%two")
                                       "x" nil "f")
                   :replacements))))

(test apply-literal-edit-tolerates-a-wrong-indentation
  ;; The quote has one more leading space per line than the file.  Each line still
  ;; compares equal once its indentation is dropped, so the block the quote means
  ;; is the block that goes: the file's own lines, not the transcription.
  (let ((edited (apply-literal-edit (format nil "  (one)~%  (two)~%tail")
                                    (format nil "   (one)~%   (two)")
                                    "X" nil "f")))
    (is (string= (format nil "X~%tail") (getf edited :content)))
    (is (eql 1 (getf edited :replacements)))))

(test apply-literal-edit-tolerates-a-dedented-quote-too
  (let ((edited (apply-literal-edit (format nil "  (one)~%  (two)~%tail")
                                    (format nil "(one)~%(two)")
                                    "X" nil "f")))
    (is (string= (format nil "X~%tail") (getf edited :content)))))

(test apply-literal-edit-takes-the-quotes-trailing-newline-from-the-quote
  ;; OLD-STRING ends the block at the newline; the fallback must not swallow the
  ;; next line's indentation when it ends the span.
  (let ((edited (apply-literal-edit (format nil "  (one)~%  (two)~%  tail")
                                    (format nil "   (one)~%   (two)~%")
                                    "X" nil "f")))
    (is (string= (format nil "X  tail") (getf edited :content)))))

(test apply-literal-edit-still-refuses-an-indentation-variant-that-is-not-the-text
  ;; Only the indentation is forgiven: a line that differs in its text is no match,
  ;; and the blind edit is refused as before.
  (is-fs-code +fs-edit-not-found-code+
              (apply-literal-edit (format nil "  (one)~%  (two)")
                                  (format nil "   (one)~%   (three)")
                                  "X" nil "f")))

(test apply-literal-edit-refuses-a-repeated-indentation-insensitive-match
  (is-fs-code +fs-ambiguous-edit-code+
              (apply-literal-edit (format nil "  (a)~%mid~%  (a)")
                                  "   (a)" "X" nil "f")))

(test apply-literal-edit-tolerates-differing-internal-whitespace
  ;; The indentation level forgives leading whitespace only; this quote also spaces
  ;; its lines differently inside, so the whitespace-insensitive level takes it.
  (let ((edited (apply-literal-edit (format nil "  (one two)~%  (three  four)~%tail")
                                    (format nil "   (one   two)~%   (three four)")
                                    "X" nil "f")))
    (is (string= (format nil "X~%tail") (getf edited :content)))
    (is (eql 1 (getf edited :replacements)))))

(test apply-literal-edit-anchored-fuzzy-takes-an-interior-mistype
  ;; The first and last lines agree exactly, so the block is pinned; the interior
  ;; dropped a word.  The edit lands on the file's own lines, not the transcription.
  (let ((edited (apply-literal-edit
                 (format nil "head~%the middle has 等用户选选项 here~%tail~%after")
                 (format nil "head~%the middle has 选选项 here~%tail")
                 "X" nil "f")))
    (is (string= (format nil "X~%after") (getf edited :content)))
    (is (eql 1 (getf edited :replacements)))))

(test apply-literal-edit-anchored-fuzzy-refuses-a-changed-first-line
  ;; Half the quote is not enough when the boundary moved: nothing pins the block.
  (is-fs-code +fs-edit-not-found-code+
              (apply-literal-edit (format nil "head~%middle~%tail")
                                  (format nil "HEAD~%middle~%tail")
                                  "X" nil "f")))

(test apply-literal-edit-anchored-fuzzy-refuses-a-changed-last-line
  (is-fs-code +fs-edit-not-found-code+
              (apply-literal-edit (format nil "head~%middle~%tail")
                                  (format nil "head~%middle~%TAIL")
                                  "X" nil "f")))

(test apply-literal-edit-anchored-fuzzy-refuses-an-interior-too-far-off
  (is-fs-code +fs-edit-not-found-code+
              (apply-literal-edit (format nil "head~%0123456789~%tail")
                                  (format nil "head~%abcdefghij~%tail")
                                  "X" nil "f")))

(test apply-literal-edit-refuses-a-repeated-anchored-fuzzy-match
  (is-fs-code +fs-ambiguous-edit-code+
              (apply-literal-edit (format nil "head~%middleX~%tail~%sep~%head~%middleY~%tail")
                                  (format nil "head~%middleZ~%tail")
                                  "X" nil "f")))

(test apply-literal-edit-not-found-names-the-closest-region
  (let ((condition (is-fs-code +fs-edit-not-found-code+
                               (apply-literal-edit (format nil "alpha~%0123456789~%delta")
                                                   (format nil "alpha~%abcdefghij~%delta")
                                                   "X" nil "f"))))
    (is (search "closest text in the file is at lines 1-3"
                (eikonal.harness.native.llm:harness.error.message condition)))
    (is (search "the file has" (eikonal.harness.native.llm:harness.error.message condition)))
    (is (search "old_string has" (eikonal.harness.native.llm:harness.error.message condition)))))

(test apply-literal-edit-not-found-offers-no-hint-when-nothing-is-close
  (let ((condition (is-fs-code +fs-edit-not-found-code+
                               (apply-literal-edit (format nil "alpha~%bravo~%charlie")
                                                   (format nil "one~%two~%three")
                                                   "X" nil "f"))))
    (is (not (search "closest text" (eikonal.harness.native.llm:harness.error.message condition))))))

;;; ---------------------------------------------------------------------------
;;; Reading for an edit
;;; ---------------------------------------------------------------------------

(test read-for-edit-round-trips-crlf
  (let* ((dir (make-scratch-dir))
         (file (join dir "crlf.txt")))
    (write-file file (format nil "one~c~%two~c~%" #\Return #\Return))
    (let* ((original (read-for-edit file file))
           (edited (apply-literal-edit (getf original :content) "two" "TWO" nil file)))
      (is (eq :crlf (getf original :line-endings)))
      (is (string= (format nil "one~c~%TWO~c~%" #\Return #\Return)
                   (restore-line-endings (getf edited :content)
                                         (getf original :line-endings)))))))

(test read-for-edit-rejects-a-binary-file-and-invalid-utf-8
  (let ((dir (make-scratch-dir)))
    (write-file-bytes (join dir "bin") (bytes #x00 #x01))
    (is-fs-code +fs-not-text-code+ (read-for-edit (join dir "bin") (join dir "bin")))
    (write-file-bytes (join dir "bad") (bytes #x68 #xff #x69))
    (is-fs-code +fs-not-text-code+ (read-for-edit (join dir "bad") (join dir "bad")))))

(test read-for-edit-passes-a-live-signal-through
  (let* ((dir (make-scratch-dir))
         (file (join dir "a.txt")))
    (write-file file (format nil "one~%two"))
    (is (string= (format nil "one~%two")
                 (getf (read-for-edit file file (live-signal)) :content)))))
