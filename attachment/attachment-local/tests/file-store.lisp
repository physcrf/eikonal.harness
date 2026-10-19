;;;; file-store.lisp --- verbatim file storage

(in-package #:eikonal.harness.attachment.attachment-local/tests)

(in-suite attachment-local-suite)

;;; ---------------------------------------------------------------------------
;;; Display names
;;; ---------------------------------------------------------------------------

(test a-leaf-name-keeps-ordinary-names-and-strips-both-separator-styles
  (is (string= "notes.txt" (file-leaf-name "notes.txt")))
  (is (string= "notes.txt" (file-leaf-name "/home/me/notes.txt")))
  (is (string= "notes.txt" (file-leaf-name "C:\\Users\\me\\notes.txt")))
  ;; Mixing the two styles takes whichever separator comes last.
  (is (string= "notes.txt" (file-leaf-name "a/b\\c/notes.txt"))))

(test control-characters-windows-invalid-characters-and-lengths-are-rewritten
  (is (string= "ab" (file-leaf-name (format nil "a~a~ab" (code-char 0) (code-char 127)))))
  (is (string= "a_b_c_d_e_f" (file-leaf-name "a<b>c:d|e?f")))
  (is (string= "x___" (file-leaf-name "x***")))
  ;; A trailing run of dots and spaces is stripped.
  (is (string= "name" (file-leaf-name "name. . ")))
  ;; The bound counts UTF-8 bytes, not characters: two-byte characters are cut
  ;; where the byte budget ends rather than where a code-unit count would.
  (let ((long (make-string 200 :initial-element (code-char 233))))
    (is (= 254 (length (sb-ext:string-to-octets (file-leaf-name long)
                                                :external-format :utf-8))))))

(test reserved-device-names-and-degenerate-inputs-fall-back-stably
  (is (string= "_CON" (file-leaf-name "CON")))
  (is (string= "_lpt1.txt" (file-leaf-name "lpt1.txt")))
  (is (string= "file" (file-leaf-name nil)))
  (is (string= "file" (file-leaf-name "")))
  (is (string= "file" (file-leaf-name ".")))
  (is (string= "file" (file-leaf-name "..")))
  (is (string= "file" (file-leaf-name "/a/b/"))))

;;; ---------------------------------------------------------------------------
;;; Saving
;;; ---------------------------------------------------------------------------

(test file-bytes-are-stored-verbatim-at-a-digest-and-name-path
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "the exact bytes"))
         (ref (save-file-verbatim root (list :data data :name "notes.txt")))
         (sha256 (sha256-hex data)))
    (is (string= (format nil "sha256:~a" sha256) (file-attachment-ref-attachment-id ref)))
    (is (string= "notes.txt" (file-attachment-ref-name ref)))
    (is (= (length data) (file-attachment-ref-bytes ref)))
    (let ((path (stored-file-path root ref)))
      (is (string= (format nil "~a/files/~a/~a/notes.txt" root (subseq sha256 0 2) sha256) path))
      (is (same data (read-octets path)))
      (is (= #o400 (permission-bits path))))
    ;; The canonical object is the digest-named one every display name links to.
    (is (same data (read-octets (stored-file-object-path root sha256))))))

(test a-zero-byte-file-is-a-valid-object
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (empty (make-array 0 :element-type '(unsigned-byte 8)))
         (ref (save-file-verbatim root (list :data empty :name "empty.bin"))))
    (is (= 0 (file-attachment-ref-bytes ref)))
    (is (string= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
                (subseq (file-attachment-ref-attachment-id ref) 7)))
    (is (same empty (read-octets (stored-file-path root ref))))))

(test an-absent-name-and-a-hostile-name-are-both-stored-safely
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "named"))
         (bare (save-file-verbatim root (list :data data)))
         (hostile (save-file-verbatim root (list :data data :name "..\\..\\etc\\passwd"))))
    (is (string= "file" (file-attachment-ref-name bare)))
    (is (string= "passwd" (file-attachment-ref-name hostile)))
    (is (probe-file (stored-file-path root hostile)))))

(test equal-bytes-deduplicate-and-distinct-names-stay-beside-one-digest
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "shared bytes"))
         (first (save-file-verbatim root (list :data data :name "one.txt")))
         (second (save-file-verbatim root (list :data data :name "two.txt")))
         (sha256 (sha256-hex data)))
    (is (string= (file-attachment-ref-attachment-id first)
                 (file-attachment-ref-attachment-id second)))
    (is (same data (read-octets (stored-file-path root first))))
    (is (same data (read-octets (stored-file-path root second))))
    ;; One canonical object holds the bytes; both names are hard links to it.
    (is (= 2 (length (uiop:directory-files
                      (uiop:ensure-directory-pathname
                       (format nil "~a/files/~a/~a" root (subseq sha256 0 2) sha256))))))))

(test a-streamed-file-is-addressed-by-its-completed-digest
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (chunks (vector (octets "alpha") (octets "beta")))
         (whole (octets "alphabeta"))
         (ref (save-file-stream-verbatim root (list :data chunks :name "stream.bin"))))
    (is (string= (sha256-hex whole) (subseq (file-attachment-ref-attachment-id ref) 7)))
    (is (= 9 (file-attachment-ref-bytes ref)))
    (is (same whole (read-octets (stored-file-path root ref))))))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(test a-stored-file-reads-back-in-bounded-chunks-and-verifies-at-the-end
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (make-array (+ +read-chunk-bytes+ 10) :element-type '(unsigned-byte 8)
                                                      :initial-element 7))
         (ref (save-file-verbatim root (list :data data :name "big.bin")))
         (reader (file-stream-chunks root ref))
         (chunks (drain-chunks reader)))
    (is (= 2 (length chunks)))
    (is (= +read-chunk-bytes+ (length (first chunks))))
    (is (= 10 (length (second chunks))))
    (is (same data (apply #'concatenate '(vector (unsigned-byte 8)) chunks)))
    ;; The reader answers NIL once exhausted, and keeps doing so.
    (is (null (funcall reader)))))

(defun open-descriptor-count ()
  "How many descriptors this process holds, read from /proc/self/fd."
  (length (uiop:directory-files #p"/proc/self/fd/")))

(test a-reader-that-is-never-called-holds-no-descriptor
  "The original's generator opens nothing until its first `next()'; a reader that
is created and dropped must therefore hold no descriptor."
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (ref (save-file-verbatim root (list :data (octets "held") :name "held.bin")))
         (before (open-descriptor-count)))
    (let ((readers (loop repeat 20 collect (file-stream-chunks root ref))))
      (is (= before (open-descriptor-count)))
      (dolist (reader readers) (drain-chunks reader))
      (is (= before (open-descriptor-count))))))

(test a-file-reference-whose-byte-count-is-not-a-number-reads-as-corrupt
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "seven!!"))
         (ref (save-file-verbatim root (list :data data :name "seven.bin"))))
    (dolist (bytes (list nil "7"))
      (let ((malformed (list :attachment-id (file-attachment-ref-attachment-id ref)
                             :name (file-attachment-ref-name ref)
                             :bytes bytes)))
        (is (eq :attachment-corrupt
                (error-code (lambda () (drain-chunks (file-stream-chunks root malformed))))))))))

(test a-read-fails-closed-on-a-missing-object-an-invalid-reference-and-corrupt-bytes
  (let* ((directory (make-scratch-dir))
         (root (attachment-root directory))
         (data (octets "readable"))
         (ref (save-file-verbatim root (list :data data :name "file.bin"))))
    (is (eq :invalid-attachment-ref
            (error-code (lambda () (file-stream-chunks root (list :attachment-id "sha256:00"
                                                                   :name "file" :bytes 1))))))
    (is (eq :attachment-not-found
            (error-code (lambda ()
                          (file-stream-chunks
                           root (list :attachment-id (format nil "sha256:~a" (make-string 64 :initial-element #\a))
                                      :name "missing.bin" :bytes 1))))))
    ;; Changed bytes are caught after the chunks are answered.
    (let ((path (stored-file-path root ref)))
      (sb-posix:chmod path #o600)
      (with-open-file (stream path :direction :output :if-exists :supersede
                                   :element-type '(unsigned-byte 8))
        (write-sequence (octets "not the same") stream))
      (is (eq :attachment-corrupt
              (error-code (lambda () (drain-chunks (file-stream-chunks root ref)))))))
    ;; A recorded length that no longer matches is caught too.
    (let* ((other (save-file-verbatim root (list :data (octets "abc") :name "len.bin")))
           (wrong (list :attachment-id (file-attachment-ref-attachment-id other)
                        :name (file-attachment-ref-name other)
                        :bytes 99)))
      (is (eq :attachment-corrupt
              (error-code (lambda () (drain-chunks (file-stream-chunks root wrong)))))))))
