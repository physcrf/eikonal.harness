;;;; service.lisp --- the seam contract
;;;;
;;;; The provider primitives and policy live in EIKONAL.HARNESS.NATIVE.FS-LOCAL and
;;;; EIKONAL.HARNESS.NATIVE.FS-OBSERVATION; this seam owns only the abstract service
;;;; contract, so a minimal in-memory fake backend exercises it.

(in-package #:eikonal.harness.native.fs/tests)

(in-suite fs-suite)

;;; ---------------------------------------------------------------------------
;;; A minimal in-memory backend
;;; ---------------------------------------------------------------------------

(defclass fake-file-system (file-system)
  ((files :initform (make-hash-table :test 'equal) :accessor fake-files))
  (:documentation
   "A minimal in-memory fake implementing the provider primitives.

Every method the seam declares is implemented, so this is also the shortest
demonstration of what a backend owes: identity, containment, metadata, the three
read shapes, a listing, and the two mutations.  FILE-SYSTEM-SANDBOX-MODE and
FILE-SYSTEM-PROCESS-PATH-FROM-HOST-PATH keep the base class's defaults, which is
what the registration test pins.

The class is a native service through its FILE-SYSTEM parent, so a fixture
constructs it with :NAME and mounts it through the compat adapter's testkit; the
source's `cordis:defservice' is what that adapter replaces."))

(defun %fake-content (fs key)
  "The content FS holds for KEY, or NIL when it holds none.

The presence flag is read rather than the value, because an empty file is a file
the fake holds and NIL is not."
  (multiple-value-bind (content present) (gethash key (fake-files fs))
    (and present content)))

(defun %replace-all (string old new)
  "STRING with every occurrence of OLD replaced by NEW.

The fake's edit is the original's `content.split(oldString).join(newString)`,
which is a replace-all and nothing else; the real matching rules live in the
local backend."
  (let ((start 0)
        (pieces '()))
    (loop for position = (search old string :start2 start)
          while position
          do (push (subseq string start position) pieces)
             (push new pieces)
             (setf start (+ position (length old))))
    (push (subseq string start) pieces)
    (apply #'concatenate 'string (nreverse pieces))))

(defmethod file-system-resolve ((fs fake-file-system) path &key cwd signal)
  (declare (ignore fs cwd signal))
  (list :target-key path :display-path path))

(defmethod file-system-process-path ((fs fake-file-system) target)
  (declare (ignore fs))
  (fs-target-target-key target))

(defmethod file-system-file-url ((fs fake-file-system) target)
  (declare (ignore fs))
  (format nil "file:///~a" (fs-target-target-key target)))

(defmethod file-system-contains ((fs fake-file-system) parent child)
  (declare (ignore fs))
  (let ((parent-key (fs-target-target-key parent))
        (child-key (fs-target-target-key child)))
    (or (string= child-key parent-key)
        (and (> (length child-key) (length parent-key))
             (string= parent-key child-key :end2 (length parent-key))
             (char= (char child-key (length parent-key)) #\/)))))

(defmethod file-system-stat ((fs fake-file-system) target &optional signal)
  (declare (ignore signal))
  (let ((content (%fake-content fs (fs-target-target-key target))))
    (when content
      (list :version "v1" :type :file :size (length content)))))

(defmethod file-system-lstat ((fs fake-file-system) path &key cwd signal)
  (declare (ignore cwd signal))
  (let ((content (%fake-content fs path)))
    (when content
      (list :version "v1" :type :file :size (length content)))))

(defmethod file-system-read-text ((fs fake-file-system) target &optional signal)
  (declare (ignore signal))
  (let ((content (%fake-content fs (fs-target-target-key target))))
    (if content
        content
        (error (make-fs-error
                (format nil "not found: ~a" (fs-target-display-path target))
                +fs-not-found-code+)))))

(defmethod file-system-stream-text ((fs fake-file-system) target &optional signal)
  (vector (file-system-read-text fs target signal)))

(defmethod file-system-read-bytes ((fs fake-file-system) target max-bytes
                                   &optional signal)
  (let ((octets (octets (file-system-read-text fs target signal))))
    (when (> (length octets) max-bytes)
      (error (make-fs-error
              (format nil "too large: ~a" (fs-target-display-path target))
              +fs-too-large-code+)))
    octets))

(defmethod file-system-read-byte-range ((fs fake-file-system) target range
                                        &optional signal)
  (let* ((octets (octets (file-system-read-text fs target signal)))
         (size (length octets))
         (offset (getf range :offset))
         (start (min offset size)))
    ;; both ends clamp to the sequence, the way the original's `subarray` does,
    ;; so a window at or past the end is empty rather than an error
    (subseq octets start (min size (max start (+ offset (getf range :length)))))))

(defmethod file-system-list-dir ((fs fake-file-system) target &optional signal)
  (declare (ignore signal))
  (unless (string= "skills" (fs-target-target-key target))
    (error (make-fs-error
            (format nil "not a directory: ~a" (fs-target-display-path target))
            +fs-not-directory-code+)))
  (vector (list :name "alpha.md"
                :type :file
                :target (list :target-key "skills/alpha.md"
                              :display-path "skills/alpha.md")
                :size 2
                :version "v1")))

(defmethod file-system-write-text ((fs fake-file-system) target content
                                   &optional expected signal sandbox-policy)
  (declare (ignore expected signal sandbox-policy))
  (let ((key (fs-target-target-key target))
        (before (%fake-content fs (fs-target-target-key target))))
    (setf (gethash key (fake-files fs)) content)
    (list :operation (if before :update :create)
          :version "v2" :before before :after content)))

(defmethod file-system-edit-text ((fs fake-file-system) target edit
                                  &optional expected signal sandbox-policy)
  (declare (ignore expected signal sandbox-policy))
  (let* ((key (fs-target-target-key target))
         (content (or (%fake-content fs key) ""))
         (after (%replace-all content
                              (fs-edit-request-old-string edit)
                              (fs-edit-request-new-string edit))))
    (setf (gethash key (fake-files fs)) after)
    (list :version "v3" :before content :after after)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test the-fake-registers-as-the-fs-service-and-serves-the-primitives
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let ((fs (fake-of ctx)))
      (is (typep fs 'fake-file-system))
      ;; the two base-class defaults, which a non-confining backend keeps
      (is (null (file-system-sandbox-mode fs)))
      (is (null (file-system-process-path-from-host-path fs "/host/file")))
      (setf (gethash "a.txt" (fake-files fs)) "hi")
      (let ((target (file-system-resolve fs "a.txt")))
        (is (eq :file (fs-info-type (file-system-stat fs target))))
        (is (string= "hi" (file-system-read-text fs target)))))))

(test a-second-implementation-is-refused
  ;; One implementation per tree key.  Each native-context-plugin starts its own
  ;; native context, so the native side could hold two fakes; what refuses the
  ;; second is the adapter's provide of +FS-SERVICE-NAME+, which is the same
  ;; one-implementation-per-context rule the source got from Cordis' own guard.
  (let* ((ctx (cordis:make-context))
         (first (make-instance 'fake-file-system :name :fake-file-system)))
    (multiple-value-bind (service fiber)
        (eikonal.harness.test-support.fs-testkit:mount-native-fs ctx first)
      (declare (ignore service))
      (is (eq :active (cordis:fiber-state fiber))))
    (let ((second (nth-value
                   1
                   (eikonal.harness.test-support.fs-testkit:mount-native-fs
                    ctx (make-instance 'fake-file-system :name :fake-file-system)))))
      (is (eq :failed (cordis:fiber-state second)))
      (is (typep (cordis:fiber-error second) 'cordis:duplicate-service-error)))
    ;; the first implementation is still the one registered
    (is (typep (fake-of ctx) 'fake-file-system))))

(test disposal-releases-the-service
  (multiple-value-bind (ctx fiber) (mount-fake)
    (is (typep (fake-of ctx) 'fake-file-system))
    (cordis:fiber-dispose fiber)
    (is (null (fake-of ctx)))))

;;; ---------------------------------------------------------------------------
;;; The primitives
;;; ---------------------------------------------------------------------------

(test streamed-text-equals-the-whole-read
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let* ((fs (fake-of ctx))
           (target (progn (setf (gethash "a.txt" (fake-files fs))
                                (format nil "one~%two"))
                          (file-system-resolve fs "a.txt"))))
      (is (string= (joined-text (file-system-stream-text fs target))
                   (file-system-read-text fs target))))))

(test a-byte-window-is-shorter-at-the-end-and-empty-past-it
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let* ((fs (fake-of ctx))
           (target (progn (setf (gethash "a.bin" (fake-files fs)) "hello")
                          (file-system-resolve fs "a.bin"))))
      (is (equalp (octets "ell")
                  (file-system-read-byte-range fs target (list :offset 1 :length 3))))
      (is (equalp (octets "lo")
                  (file-system-read-byte-range fs target (list :offset 3 :length 10))))
      (is (zerop (length (file-system-read-byte-range
                          fs target (list :offset 9 :length 2))))))))

(test raw-reads-carry-the-content-and-enforce-the-byte-cap
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let* ((fs (fake-of ctx))
           (target (progn (setf (gethash "a.bin" (fake-files fs)) "hi")
                          (file-system-resolve fs "a.bin"))))
      (is (equalp (octets "hi") (file-system-read-bytes fs target 2)))
      (let ((condition (handler-case
                           (progn (file-system-read-bytes fs target 1) nil)
                         (fs-error (caught) caught))))
        (is (typep condition 'fs-error))
        (is (string= +fs-too-large-code+ (eikonal.harness.native.llm:harness.error.code condition)))))))

(test listing-answers-child-targets-without-reading-content
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let* ((fs (fake-of ctx))
           (entries (file-system-list-dir
                     fs (file-system-resolve fs "skills"))))
      (is (= 1 (length entries)))
      (let ((entry (aref entries 0)))
        (is (string= "alpha.md" (fs-dir-entry-name entry)))
        (is (eq :file (fs-dir-entry-type entry)))
        (is (string= "skills/alpha.md"
                     (fs-target-target-key (fs-dir-entry-target entry))))
        (is (eql 2 (fs-dir-entry-size entry)))
        (is (string= "v1" (fs-dir-entry-version entry)))))))

(test stat-answers-nil-for-an-absent-target
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let ((fs (fake-of ctx)))
      (is (null (file-system-stat fs (file-system-resolve fs "missing.txt")))))))

(test lstat-answers-path-metadata-before-a-target-is-resolved
  (multiple-value-bind (ctx fiber) (mount-fake)
    (declare (ignore fiber))
    (let ((fs (fake-of ctx)))
      (setf (gethash "a.txt" (fake-files fs)) "hi")
      (let ((info (file-system-lstat fs "a.txt")))
        (is (string= "v1" (fs-path-info-version info)))
        (is (eq :file (fs-path-info-type info)))
        (is (eql 2 (fs-path-info-size info))))
      (is (null (file-system-lstat fs "missing.txt"))))))

;;; ---------------------------------------------------------------------------
;;; The typed error
;;; ---------------------------------------------------------------------------

(test the-typed-error-carries-a-stable-code
  (let ((condition (make-fs-error "nope" +fs-not-found-code+)))
    (is (typep condition 'fs-error))
    (is (typep condition 'error))
    (is (typep condition 'eikonal.harness.native.llm:harness.error))
    (is (string= "FS_NOT_FOUND" (eikonal.harness.native.llm:harness.error.code condition)))))

(test the-typed-error-chains-an-underlying-cause
  (let* ((root (make-condition 'simple-error :format-control "EACCES"))
         (condition (make-fs-error "cannot read" +fs-aborted-code+ :cause root)))
    (is (eq root (eikonal.harness.native.llm:harness.error.cause condition)))
    (is (string= "FS_ABORTED" (eikonal.harness.native.llm:harness.error.code condition)))))

(test a-code-outside-the-closed-set-is-a-programming-error
  ;; The original's `FsErrorCode` union is a compile-time constraint with no
  ;; runtime check; the port enforces the same set at the constructor, so a
  ;; caller cannot route on a code no backend raises.
  (signals error (make-fs-error "nope" "FS_NOT_A_REAL_CODE"))
  (signals error (make-fs-error "" +fs-not-found-code+)))
