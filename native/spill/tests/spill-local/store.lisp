;;;; store.lisp --- the storage mechanics, exercised without cordis
;;;;
;;;; The original's specs import `encodeSegment`, `sessionDir`, `saveTextFile`,
;;;; `privateRoot`, and `isErrno` straight from the package and drive them
;;;; directly, because nothing in src/store.ts knows about the framework.

(in-package #:eikonal.harness.native.spill-local/tests)

(in-suite spill-local-suite)

;;; ---------------------------------------------------------------------------
;;; encode-segment
;;; ---------------------------------------------------------------------------

(test encode-segment-keeps-the-safe-set-literal
  "The characters the original keeps literal stay literal."
  (is (string= "web_fetch.txt" (encode-segment "web_fetch.txt")))
  (is (string= "a-B_9.z" (encode-segment "a-B_9.z"))))

(test encode-segment-escapes-separators-and-tilde
  "A separator and a tilde escape, while a dot inside a longer string stays
literal: `.` is in the safe set, so `..` is only a token when it is the whole
segment, and the traversal defense is that separators escape and the result is
therefore ONE segment."
  (is (string= "..~002Fetc~002Fpasswd" (encode-segment "../etc/passwd")))
  (is (string= "a~002Fb" (encode-segment "a/b")))
  (is (string= "~007E" (encode-segment "~"))))

(test encode-segment-escapes-the-whole-segment-dot-tokens
  "A segment that is exactly `.` or `..` would traverse, so both are escaped."
  (is (string= "~002E" (encode-segment ".")))
  (is (string= "~002E~002E" (encode-segment ".."))))

(test encode-segment-encodes-the-empty-string-to-a-non-empty-segment
  "An empty name must not become an empty path segment."
  (is (string= "~" (encode-segment ""))))

;;; ---------------------------------------------------------------------------
;;; session-dir
;;; ---------------------------------------------------------------------------

(test session-dir-is-a-stable-per-session-hash-under-the-root
  "One session id always maps to the same directory, the directory is one level
under the root, its leaf has the backend's shape, and two ids do not collide."
  (let ((directory (session-dir "/spill" "sess-1")))
    (is (string= directory (session-dir "/spill" "sess-1")))
    (is (string= "/spill" (parent directory)))
    (is (hex-leaf-p (leaf directory)))
    (is (not (string= directory (session-dir "/spill" "sess-2"))))))

;;; ---------------------------------------------------------------------------
;;; save-text-file
;;; ---------------------------------------------------------------------------

(test save-text-file-writes-the-content-under-the-session-dir-and-reports-bytes
  "The content lands verbatim in the session directory, the byte count is the
UTF-8 length rather than the character count, and the leaf is an unpredictable
prefix followed by the encoded suggested name."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (path bytes)
        (save-text-file root "sess-1" "r.txt" "héllo")
      (is (string= "héllo" (read-file path)))
      (is (= bytes (length (sb-ext:string-to-octets "héllo" :external-format :utf-8))))
      (is (= 6 bytes))
      (is (string= (session-dir root "sess-1") (parent path)))
      (is (hex-prefixed-p (leaf path) "r.txt")))))

(test save-text-file-sanitizes-a-traversal-shaped-suggested-name-into-one-segment
  "The separators in the suggested name escape, so the whole name is one leaf
under the session directory and nothing can climb out of it."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (path bytes)
        (save-text-file root "sess-1" "../../evil" "x")
      (declare (ignore bytes))
      (is (string= (session-dir root "sess-1") (parent path)))
      (is (not (search "/.." path))))))

(test save-text-file-creates-the-session-directory-and-file-with-owner-only-permissions
  "A spilled tool result must not be readable by another local user, so the
session directory is 0700 and the file 0600."
  (let ((root (make-scratch-dir)))
    (multiple-value-bind (path bytes)
        (save-text-file root "sess-1" "r.txt" "x")
      (declare (ignore bytes))
      (is (sb-posix:s-isdir (sb-posix:stat-mode (sb-posix:stat (parent path)))))
      (is (sb-posix:s-isreg (sb-posix:stat-mode (sb-posix:stat path))))
      (is (= #o700 (permission-bits (parent path))))
      (is (= #o600 (permission-bits path))))))

(test save-text-file-gives-distinct-paths-to-two-saves-of-the-same-name
  "Two saves of one suggested name must not collide, or the second would fail its
exclusive open or overwrite the first."
  (let* ((root (make-scratch-dir))
         (first (save-text-file root "sess-1" "r.txt" "a"))
         (second (save-text-file root "sess-1" "r.txt" "b")))
    (is (not (string= first second)))))

;;; ---------------------------------------------------------------------------
;;; private-root
;;; ---------------------------------------------------------------------------

(test private-root-is-a-stable-absolute-directory-under-the-temp-dir
  "The fallback root is absolute, owner-only, directly under the temporary
directory, and the same path on every call."
  (let ((first (private-root)))
    (is (char= #\/ (char first 0)))
    (is (string= first (private-root)))
    (is (uiop:directory-exists-p first))
    (is (string= (strip-slashes (namestring (uiop:temporary-directory)))
                 (parent first)))
    (is (= #o700 (permission-bits first)))))

;;; ---------------------------------------------------------------------------
;;; is-errno
;;; ---------------------------------------------------------------------------

(test is-errno-matches-a-system-error-by-code-and-rejects-non-matches
  "The predicate compares the errno of a real system call failure and answers
false for a different code, for a non-condition, and for a condition that carries
no errno at all."
  (let ((condition (handler-case (progn (sb-posix:unlink (join (make-scratch-dir) "absent"))
                                        nil)
                     (sb-posix:syscall-error (condition) condition))))
    (is (typep condition 'sb-posix:syscall-error))
    (is (is-errno condition sb-posix:enoent))
    (is (not (is-errno condition sb-posix:eperm)))
    (is (not (is-errno "not an error" sb-posix:enoent)))
    (is (not (is-errno (make-condition 'simple-error :format-control "no code")
                       sb-posix:enoent)))))
