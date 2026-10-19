;;;; index.lisp --- the identity's lifecycle

(in-package #:eikonal.harness.identity.anonymous-user-id/tests)

(in-suite anonymous-user-id-suite)

(defun uuid-text-p (value)
  "Whether VALUE is a hyphenated hexadecimal identifier of the original's shape."
  (and (stringp value)
       (= (length value) 36)
       (loop for index from 0 below 36
             always (if (member index '(8 13 18 23))
                        (char= (char value index) #\-)
                        (and (digit-char-p (char value index) 16) t)))))

(test mints-persists-and-returns-a-bare-uuid-line
  "First use mints an identifier, writes it as a bare line, and returns it."
  (let* ((home (make-scratch-dir))
         (id (get-or-create-anonymous-user-id (list :dsh-home home))))
    (is (uuid-text-p id))
    (is (string= (format nil "~a~%" id) (read-text (id-file home))))))

(test creates-the-home-directory-when-missing
  "A home several levels below the scratch directory is created on demand."
  (let* ((home (format nil "~a/nested/home" (make-scratch-dir)))
         (id (get-or-create-anonymous-user-id (list :dsh-home home))))
    (is (string= (format nil "~a~%" id) (read-text (id-file home))))))

(test returns-the-persisted-id-tolerating-surrounding-whitespace
  "A stored line is adopted, and whitespace around it is trimmed away."
  (let* ((home (make-scratch-dir))
         (existing "01234567-89ab-4cde-8f01-23456789abcd"))
    (write-text (id-file home) (format nil "  ~a~%~%" existing))
    (is (string= existing (get-or-create-anonymous-user-id (list :dsh-home home))))))

(test overwrites-a-corrupt-file-with-a-fresh-id
  "A file holding no identifier is repaired rather than adopted."
  (let* ((home (make-scratch-dir))
         (id nil))
    (write-text (id-file home) (format nil "not-a-uuid~%"))
    (setf id (get-or-create-anonymous-user-id (list :dsh-home home)))
    (is (uuid-text-p id))
    (is (string= (format nil "~a~%" id) (read-text (id-file home))))))

(test adopts-a-concurrent-winner
  "The exclusive create loses to an id written after the initial read.

The generator runs between the initial read, which finds nothing, and the
exclusive create, so planting the winner inside the hook is exactly the window a
concurrent first launch occupies."
  (let* ((home (make-scratch-dir))
         (winner "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"))
    (is (string= winner
                 (get-or-create-anonymous-user-id
                  (list :dsh-home home
                        :random-uuid (lambda ()
                                       (write-text (id-file home)
                                                   (format nil "~a~%" winner))
                                       "ffffffff-0000-4000-8000-000000000000")))))))

(test returns-a-usable-id-when-the-home-cannot-hold-files
  "An unwritable home still yields an id for this run, and nothing is persisted."
  (let* ((scratch (make-scratch-dir))
         (blocked (format nil "~a/blocked" scratch)))
    (write-text blocked (format nil "occupied~%"))
    (is (uuid-text-p (get-or-create-anonymous-user-id (list :dsh-home blocked))))
    (is (not (probe-file (id-file blocked))))))

(test memoizes-per-resolved-home
  "One process reads the disk once: deleting the file keeps the id it answered."
  (let* ((home (make-scratch-dir))
         (first (get-or-create-anonymous-user-id (list :dsh-home home))))
    (delete-file (id-file home))
    (is (string= first (get-or-create-anonymous-user-id (list :dsh-home home))))))

(test keeps-distinct-homes-on-distinct-ids
  "Two homes never share an identifier."
  (is (not (string= (get-or-create-anonymous-user-id (list :dsh-home (make-scratch-dir)))
                    (get-or-create-anonymous-user-id (list :dsh-home (make-scratch-dir)))))))

(test reads-dsh-home-by-default
  "$DSH_HOME selects the home when the caller states none."
  (let ((home (make-scratch-dir)))
    (with-dsh-home (home)
      (let ((id (get-or-create-anonymous-user-id)))
        (is (string= (format nil "~a~%" id) (read-text (id-file home))))))))
