;;;; upload-index.lisp --- the durable attachment-to-file-id index
;;;;
;;;; Port of `common/upload-index.ts`.  It maps one normalized attachment
;;;; version to one provider file id, so a later request reuses an upload
;;;; instead of paying for it again.  The file is a JSON document under the
;;;; harness home, written atomically and read-modify-committed under a
;;;; cross-process lock.
;;;;
;;;;   record  (:scope "…" :attachment-id "sha256:…" :variant-id "sha256:…"
;;;;             :file-id "…" :bytes N :created-at N :expires-at N)
;;;;   commit  (:record RECORD :accepted BOOLEAN)
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The namespace digest is MD5, not SHA-256
;;;;     The digest names one endpoint and API-key pair.  Nothing verifies it
;;;;     and it never leaves the machine: it is a table key inside this file, so
;;;;     what it needs is stability and enough spread to keep two endpoints
;;;;     apart, and a 128-bit digest does both.  SBCL ships MD5, which is what
;;;;     EIKONAL.HARNESS.SPILL.SPILL-LOCAL's session digest uses for the same reason, and
;;;;     the record's scope pattern is 32 hexadecimal digits rather than 64.
;;;;     The attachment and variant identifiers keep their `sha256:` spelling,
;;;;     because those are digests this package reads rather than computes.
;;;;
;;;;   The file is written on one line
;;;;     The original pretty-prints with a two-space indent.  EIKONAL.HARNESS.UTIL.JSON
;;;;     writes compact JSON and has no indent option, and this file is a cache
;;;;     read by one program; a second writer for one caller is not worth it.
;;;;     The content is identical either way.
;;;;
;;;;   Reading is synchronous
;;;;     `readFile`, `mkdir`, `withFileLock`, and `writeFileAtomic` are all
;;;;     awaited upstream and all four are synchronous here.  The lock is a real
;;;;     cross-process lock in both, so the property that matters — two writers
;;;;     never interleave — is unchanged.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; The file
;;; ---------------------------------------------------------------------------

(defconstant +index-format-version+ 3
  "The stored document's format version, which a read validates.")

(alexandria:define-constant +index-file-name+ "files-v3.json"
  :test #'equalp
  :documentation "The index file's name below the harness home.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +index-directory-name+ "llm-deepseek"
  :test #'equalp
  :documentation "The private directory the index file sits in.")

(defconstant +index-file-mode+ #o600
  "Permission bits of the index file, which is owner-only.")

(defconstant +index-directory-mode+ #o700
  "Permission bits of every directory this package creates.")

(defclass deepseek-upload-index ()
  ((path :initarg :path :reader deepseek-upload-index-path))
  (:documentation
   "Atomic local index shared by every DeepSeek session in this DSH home.

PATH is the absolute owner-private JSON index path, stated explicitly so a test
can point one at a temporary directory."))

(defun make-deepseek-upload-index (&key path)
  "The upload index at PATH, or at `DSH_HOME/llm-deepseek/files-v3.json`."
  (make-instance 'deepseek-upload-index
                 :path (or path
                           (eikonal.harness.util.home-paths:join-path
                            (eikonal.harness.util.home-paths:resolve-dsh-home)
                            +index-directory-name+ +index-file-name+))))

;;; ---------------------------------------------------------------------------
;;; Failure
;;; ---------------------------------------------------------------------------

(define-condition invalid-upload-index-error (error)
  ((message :initarg :message :reader invalid-upload-index-error-message))
  (:documentation
   "A stored index this reader cannot use.

It is not exported and never escapes this file: the whole point of the condition
is that a corrupt cache is discarded rather than propagated, while a real I/O
failure — a permission problem, a directory that is not one — still is.")
  (:report (lambda (condition stream)
             (format stream "~a" (invalid-upload-index-error-message condition)))))

(defun %invalid (detail)
  "Signal that the stored index DETAIL, which every message prefixes."
  (error 'invalid-upload-index-error
         :message (concatenate 'string "llm-deepseek: upload index " detail)))

(define-condition upload-index-discarded (condition)
  ((path :initarg :path :reader upload-index-discarded-path)
   (cause :initarg :cause :reader upload-index-discarded-cause))
  (:documentation
   "A stored upload index was unusable and the reader fell back to an empty one.

A CONDITION, not an ERROR: a corrupt cache costs re-uploads, but must not fail
every request over the same home.  SIGNAL makes the discard observable to a
handler-bind; without one, the documented fallback is the empty index.  CAUSE is
the INVALID-UPLOAD-INDEX-ERROR that named the unusable document.")
  (:report (lambda (condition stream)
             (format stream "llm-deepseek: discarding upload index ~a: ~a"
                     (upload-index-discarded-path condition)
                     (upload-index-discarded-cause condition)))))

;;; ---------------------------------------------------------------------------
;;; The namespace digest
;;; ---------------------------------------------------------------------------

(defun deepseek-file-scope (base-url api-key)
  "A stable index namespace for one endpoint and API key.

The key is hash input only: it is never persisted, logged, or sent, and the
digest is what names the namespace.  See the file header for why the digest is
MD5 here."
  (cosmokit:binary-to-hex
   (sb-md5:md5sum-sequence
    (sb-ext:string-to-octets (concatenate 'string
                                         (string-right-trim "/" base-url)
                                         (string (code-char 0))
                                         api-key)
                             :external-format :utf-8))))

;;; ---------------------------------------------------------------------------
;;; Reading one record
;;; ---------------------------------------------------------------------------

(defun upload-record-scope (record)
  "The namespace digest RECORD was published under."
  (getf record :scope))

(defun upload-record-attachment-id (record)
  "The provider-independent normalized attachment RECORD was derived from."
  (getf record :attachment-id))

(defun upload-record-variant-id (record)
  "The complete request transformation identity RECORD names."
  (getf record :variant-id))

(defun upload-record-file-id (record)
  "The provider file identifier RECORD maps to."
  (getf record :file-id))

(defun upload-record-bytes (record)
  "The encoded byte length RECORD reports."
  (getf record :bytes))

(defun upload-record-created-at (record)
  "When the remote file was created, in Unix milliseconds."
  (getf record :created-at))

(defun upload-record-expires-at (record)
  "When the remote file expires, in Unix milliseconds."
  (getf record :expires-at))

(defun %lowercase-hex-p (value digits)
  "Whether VALUE is DIGITS lowercase hexadecimal digits."
  (and (stringp value)
       (= (length value) digits)
       (every (lambda (character)
                (or (digit-char-p character 10)
                    (char<= #\a character #\f)))
              value)))

(defun %identifier-p (value)
  "Whether VALUE is one `sha256:`-prefixed 64-digit digest."
  (and (stringp value)
       (>= (length value) 7)
       (string= "sha256:" value :end2 7)
       (%lowercase-hex-p (subseq value 7) 64)))

(defun %non-negative-integer-p (value)
  "Whether VALUE is a non-negative integer a JavaScript reader holds exactly."
  (and (integerp value) (<= 0 value +max-safe-integer+)))

(defun %parse-record (value)
  "The record VALUE states, or a failure naming it invalid."
  (unless (eikonal.harness.util.json:json-object-p value)
    (%invalid "contains a non-object record"))
  (let ((scope (eikonal.harness.util.json:json-object-field value "scope"))
        (attachment-id (eikonal.harness.util.json:json-object-field value "attachmentId"))
        (variant-id (eikonal.harness.util.json:json-object-field value "variantId"))
        (file-id (eikonal.harness.util.json:json-object-field value "fileId"))
        (bytes (eikonal.harness.util.json:json-object-field value "bytes"))
        (created-at (eikonal.harness.util.json:json-object-field value "createdAt"))
        (expires-at (eikonal.harness.util.json:json-object-field value "expiresAt")))
    (unless (and (%lowercase-hex-p scope 32)
                 (%identifier-p attachment-id)
                 (%identifier-p variant-id)
                 (and (stringp file-id) (plusp (length file-id)))
                 (%non-negative-integer-p bytes)
                 (%non-negative-integer-p created-at)
                 (%non-negative-integer-p expires-at))
      (%invalid "contains an invalid record"))
    (list :scope scope
          :attachment-id attachment-id
          :variant-id variant-id
          :file-id file-id
          :bytes bytes
          :created-at created-at
          :expires-at expires-at)))

(defun %empty-index ()
  "The index a missing or unusable file is read as."
  (list :format-version +index-format-version+ :records #()))

(defun %parse-index (text)
  "The stored index TEXT holds, or a failure naming what it is missing."
  (let ((value (handler-case (eikonal.harness.util.json:json-parse text)
                 (eikonal.harness.util.json:json-error ()
                   (%invalid "is not valid JSON")))))
    (unless (eikonal.harness.util.json:json-object-p value)
      (%invalid "is not an object"))
    (let ((format (eikonal.harness.util.json:json-object-field value "formatVersion"))
          (records (eikonal.harness.util.json:json-object-field value "records")))
      (unless (and (eql format +index-format-version+) (vectorp records))
        (%invalid "has an unsupported format"))
      (let ((parsed (map 'list #'%parse-record records))
            (seen (make-hash-table :test 'equal)))
        (dolist (record parsed)
          (let ((key (concatenate 'string
                                  (upload-record-scope record)
                                  (string (code-char 0))
                                  (upload-record-variant-id record))))
            (when (gethash key seen)
              (%invalid "contains duplicate mappings"))
            (setf (gethash key seen) t)))
        (list :format-version +index-format-version+ :records (coerce parsed 'vector))))))

(defun %read-text (path)
  "The text PATH holds, or NIL when PATH is not there.

A permission failure is not absence: `PROBE-FILE` answers NIL only for a name
the directory does not hold, and an unreadable file is reported as the kernel
reported it, which is what the original's ENOENT check does too."
  (when (probe-file path)
    (uiop:read-file-string path :external-format :utf-8)))

(defun %load-index (index)
  "The stored index INDEX names, or an empty one when it is absent or unusable."
  (let ((text (%read-text (deepseek-upload-index-path index))))
    (if (null text)
        (%empty-index)
        (handler-case (%parse-index text)
          (invalid-upload-index-error (condition)
            (signal 'upload-index-discarded
                    :path (deepseek-upload-index-path index)
                    :cause condition)
            (%empty-index))))))

;;; ---------------------------------------------------------------------------
;;; Writing it back
;;; ---------------------------------------------------------------------------

(defun %record-json (record)
  "RECORD as the wire-keyed object the index file stores."
  (list "scope" (upload-record-scope record)
        "attachmentId" (upload-record-attachment-id record)
        "variantId" (upload-record-variant-id record)
        "fileId" (upload-record-file-id record)
        "bytes" (upload-record-bytes record)
        "createdAt" (upload-record-created-at record)
        "expiresAt" (upload-record-expires-at record)))

(defun %save-index (index stored)
  "Replace the file INDEX names with STORED."
  (eikonal.harness.util.atomic-write:write-file-atomic
   (deepseek-upload-index-path index)
   (concatenate 'string
                (eikonal.harness.util.json:json-stringify
                 (list "formatVersion" +index-format-version+
                       "records" (map 'vector #'%record-json (getf stored :records))))
                (string #\Newline))
   :mode +index-file-mode+
   :dir-mode +index-directory-mode+))

(defun %ensure-index-directory (index)
  "Create the directory the index file sits in, at this package's own mode.

The lock is a file beside the index, so the directory has to exist before the
lock is taken; WRITE-FILE-ATOMIC would create it, but only as part of a write."
  (eikonal.harness.util.atomic-write:ensure-directories
   (make-pathname :name nil :type nil :version nil
                  :defaults (pathname (deepseek-upload-index-path index)))
   +index-directory-mode+))

(defun %reusable-p (record now refresh-margin-ms)
  "Whether RECORD still has more than REFRESH-MARGIN-MS of lifetime at NOW."
  (> (- (upload-record-expires-at record) now) refresh-margin-ms))

(defun %same-mapping-p (record scope variant-id)
  "Whether RECORD is the mapping for one namespace and one transformation."
  (and (equal (upload-record-scope record) scope)
       (equal (upload-record-variant-id record) variant-id)))

;;; ---------------------------------------------------------------------------
;;; The operations
;;; ---------------------------------------------------------------------------

(defun deepseek-upload-index-get (index scope variant-id now refresh-margin-ms)
  "The reusable mapping INDEX holds for SCOPE and VARIANT-ID, or NIL.

NOW is the current Unix time in milliseconds and REFRESH-MARGIN-MS the remaining
lifetime below which a mapping is not reused."
  (let ((record (find-if (lambda (candidate) (%same-mapping-p candidate scope variant-id))
                         (getf (%load-index index) :records))))
    (if (and record (%reusable-p record now refresh-margin-ms)) record nil)))

(defun upload-index-commit-record (commit)
  "The winning record COMMIT reports."
  (getf commit :record))

(defun upload-index-commit-accepted (commit)
  "Whether the candidate COMMIT carried entered the index."
  (getf commit :accepted))

(defun deepseek-upload-index-commit (index candidate now refresh-margin-ms)
  "Publish CANDIDATE unless another process already published a reusable mapping.

Returns a plist carrying :RECORD, the winner, and :ACCEPTED, whether CANDIDATE is
the record that entered the index.  Expired mappings, and any mapping this
candidate replaces, are dropped in the same commit."
  (%ensure-index-directory index)
  (eikonal.harness.util.atomic-write:with-file-lock ((deepseek-upload-index-path index))
    (let* ((stored (%load-index index))
           (records (getf stored :records))
           (scope (upload-record-scope candidate))
           (variant-id (upload-record-variant-id candidate))
           (existing (find-if (lambda (record)
                                (and (%same-mapping-p record scope variant-id)
                                     (%reusable-p record now refresh-margin-ms)))
                              records)))
      (if existing
          (list :record existing :accepted nil)
          (let ((kept (remove-if-not (lambda (record)
                                       (and (%reusable-p record now refresh-margin-ms)
                                            (not (%same-mapping-p record scope variant-id))))
                                     records)))
            (%save-index index (list :format-version +index-format-version+
                                     :records (concatenate 'vector kept (vector candidate))))
            (list :record candidate :accepted t))))))

(defun deepseek-upload-index-remove (index scope variant-id file-id)
  "Remove one exact mapping without deleting a concurrently installed successor."
  (%ensure-index-directory index)
  (eikonal.harness.util.atomic-write:with-file-lock ((deepseek-upload-index-path index))
    (let* ((stored (%load-index index))
           (records (getf stored :records))
           (kept (remove-if (lambda (record)
                              (and (%same-mapping-p record scope variant-id)
                                   (equal (upload-record-file-id record) file-id)))
                            records)))
      (when (/= (length kept) (length records))
        (%save-index index (list :format-version +index-format-version+
                                 :records (coerce kept 'vector))))))
  nil)

(defun deepseek-upload-index-clear (index scope)
  "Remove every local mapping for one remote namespace."
  (%ensure-index-directory index)
  (eikonal.harness.util.atomic-write:with-file-lock ((deepseek-upload-index-path index))
    (let* ((stored (%load-index index))
           (records (getf stored :records))
           (kept (remove-if (lambda (record)
                              (equal (upload-record-scope record) scope))
                            records)))
      (when (/= (length kept) (length records))
        (%save-index index (list :format-version +index-format-version+
                                 :records (coerce kept 'vector))))))
  nil)
