;;;; index.lisp --- the host-filesystem backend
;;;;
;;;; Port of @deepseek-ai/dsh-fs-local (src/index.ts).
;;;;
;;;; Realpath-derived target identity makes aliases share stale guards, and a
;;;; write through a symlink updates its target without replacing the link.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The configuration is a constructor argument
;;;;     The original keeps a resolved `config` property on the instance, filled
;;;;     by the plugin channel.  Here the row's configuration is the service's
;;;;     `:CONFIGURATION' constructor argument (`:CONFIG' is accepted too, so the
;;;;     tree's existing hosted rule needs only the class and package renamed):
;;;;     INITIALIZE-INSTANCE runs VALIDATE-CONFIG once, applies the schema's
;;;;     defaults, and stores the result in the service's own slot.  Every entry
;;;;     point reads that slot, so no body resolves a service or a configuration
;;;;     through `cordis:context-get'.
;;;;
;;;;   There is no per-target lock
;;;;     The original serializes mutating operations per target key with a
;;;;     promise chain, so the read-guard-write window cannot interleave and
;;;;     concurrent writes are deterministically ordered — one wins, the rest see
;;;;     the new version and are rejected as stale.  A synchronous write has
;;;;     already finished before the next call begins, so there is nothing to
;;;;     serialize and the lock map, its release bookkeeping, and the test that
;;;;     watched it are all gone.  What the lock bought — an atomic
;;;;     read-guard-write window — holds here without it.
;;;;
;;;;   A file URL is encoded here
;;;;     `pathToFileURL(path).href` is a platform function.  The encoding is
;;;;     reproduced exactly rather than approximated: see %FILE-URL-LITERAL-
;;;;     CHARACTERS for the set that survives and the reason each of the rest is
;;;;     percent-encoded.
;;;;
;;;;   Containment is a segment comparison
;;;;     The original computes `relative(parent, child)` and rejects a result
;;;;     that is `..`, starts with `../`, or is absolute.  Both paths are
;;;;     canonical and absolute by then, so comparing their segments answers the
;;;;     same question without building a relative spelling first.
;;;;
;;;;   The diff basis is gated by UTF-8 byte length
;;;;     `Buffer.byteLength(content, 'utf8')` counts bytes, not characters, so a
;;;;     short string of CJK characters can still be over the limit.  The port
;;;;     counts the encoded octets for the same reason.
;;;;
;;;;   The sandbox policy is accepted and ignored
;;;;     See EIKONAL.HARNESS.NATIVE.FS's FILE-SYSTEM-WRITE-TEXT: no backend in this batch
;;;;     confines anything, and the original's own local backend never reads the
;;;;     argument either.

(in-package #:eikonal.harness.native.fs-local)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defconstant +default-diff-basis-max-bytes+ (* 10 1024 1024)
  "Exclusive UTF-8 byte limit on each overwrite-diff side, before configuration.")

(defconstant +max-diff-basis-bytes+ (min array-dimension-limit (1- (expt 2 53)))
  "The largest diff-basis byte limit this backend accepts.

The original takes the runtime's own safe allocation and decode maximum, which
is `min(buffer.constants.MAX_LENGTH, buffer.constants.MAX_STRING_LENGTH)`.  This
port has no such pair: a Common Lisp array is bounded by ARRAY-DIMENSION-LIMIT,
which is far larger, so the JavaScript maximum exact integer is what remains as
the meaningful ceiling.  A limit above it could not survive a round trip through
the JavaScript reader that the original's configuration format implies.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :cwd (schemastery:schema-default
               (schemastery:schema-string)
               (%strip-trailing-slashes (namestring (uiop:getcwd))))
         :diff-basis-max-bytes (schemastery:schema-default
                                (schemastery:schema-number)
                                +default-diff-basis-max-bytes+)))
  "The plugin's configuration shape.

`:CWD` defaults to the working directory and is a resolution base only — a
containment boundary is a stricter backend's business, not this one's.

`:DIFF-BASIS-MAX-BYTES` is declared as a bare number on purpose: the original's
`z.number()` accepts anything, and the real check is the constructor's, so the
schema must not reject a value the constructor reports with a named message.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot.

A diff-basis limit that is not a positive safe integer no greater than
+MAX-DIFF-BASIS-BYTES+ is refused here, which is the check the original's
constructor runs."
  (let* ((validated (schemastery:schema-validate +config-schema+ config))
         (limit (getf validated :diff-basis-max-bytes)))
    (unless (and (%safe-integer-p limit)
                 (plusp limit)
                 (<= limit +max-diff-basis-bytes+))
      (error 'invalid-diff-basis-max-bytes-error
             :max-bytes +max-diff-basis-bytes+))
    validated))

(defun %safe-integer-p (value)
  "Whether VALUE is an integer a JavaScript reader represents exactly.

A Common Lisp integer is exact whatever its size, so this bound is about the
boundary rather than about arithmetic here; EIKONAL.HARNESS.LLM.LLM keeps the same predicate
for the same reason."
  (and (integerp value) (<= (abs value) (1- (expt 2 53)))))

;;; ---------------------------------------------------------------------------
;;; Projections
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +file-url-literal-characters+ "!$&'()*+,-./0123456789:;=@ABCDEFGHIJKLMNOPQRSTUVWXYZ_abcdefghijklmnopqrstuvwxyz"
  :test #'equalp
  :documentation "The characters a `file:` URI leaves as they are.

Every other character is percent-encoded, one octet at a time: the space and the
C0 controls, `\"`, `#`, `%`, `<`, `>`, `?`, `[`, the backslash, `]`, `^`, the
backtick, `{`, `|`, `}`, `~`, DEL, and every code point above U+007F.  The set is
the URL parser's path set plus the three characters `pathToFileURL` escapes by
hand (`%`, `\\`, and the whitespace controls), read off the platform function
rather than assumed: `~` is encoded, and `'` is not, which neither RFC 3986's
unreserved set nor its sub-delims set predicts.")

(defun %path-to-file-url (absolute-path)
  "The canonical `file:` URI for ABSOLUTE-PATH.

The counterpart of `pathToFileURL(path).href` for a path that is already
absolute and canonical, which every target key is."
  (with-output-to-string (out)
    (write-string "file://" out)
    (loop for character across absolute-path
          do (if (find character +file-url-literal-characters+ :test #'char=)
                 (write-char character out)
                 (loop for octet across (%utf8-encode (string character))
                       do (format out "%~2,'0X" octet))))))

(defun %path-contains-p (parent child)
  "Whether the canonical absolute CHILD is PARENT or below it."
  (let ((parent-segments (uiop:split-string parent :separator "/"))
        (child-segments (uiop:split-string child :separator "/")))
    (and (<= (length parent-segments) (length child-segments))
         (every #'string= parent-segments
                (subseq child-segments 0 (length parent-segments))))))

(defun %local-target (target)
  "TARGET as the mechanics layer's own local-target plist.

The two shapes carry the same two members, and the original copies them into a
fresh object for the same reason: a backend target is the seam's vocabulary and
a local target is this file's."
  (list :display-path (fs-target-display-path target)
        :target-key (fs-target-target-key target)))

(defun %version-after-write (info target-key)
  "The version the post-write probe INFO reports, or a sentinel when it is gone.

A target that vanished between the publication and the probe is a concurrent
unlink, and the sentinel keeps the outcome's shape intact rather than reporting
a version of nothing."
  (if info
      (path-info-version info)
      (format nil "missing:~a" target-key)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(defclass local-file-system (file-system)
  ((configuration :initarg :configuration
                  :initarg :config
                  :initform nil
                  :accessor local-file-system-configuration)
   (internals :initform (make-fsio-internals)
              :accessor local-file-system-internals))
  (:default-initargs :name :local-file-system :dependencies '())
  (:documentation
   "The host-filesystem backend as a native service.

The class subclasses the native seam's FILE-SYSTEM, so it inherits the seam's
defaults — FILE-SYSTEM-SANDBOX-MODE answers NIL and
FILE-SYSTEM-PROCESS-PATH-FROM-HOST-PATH has a base method — and the legacy-generic
specializations NATIVE.FS plants on that class, which is what lets a legacy
consumer call through the object with no second bridge here.  It is a plain CLOS
class rather than a DEFINE-SERVICE form because DEFINE-SERVICE defines a direct
SERVICE subclass and this provider's superclass is the seam; SETTINGS' file
provider uses the same shape.

Reads resolve relative paths from the configured cwd, which is a resolution
default and NOT a containment boundary; containment is enforced by a stricter
backend or a permission plugin.

CONFIGURATION is the row's own configuration plist, validated by
VALIDATE-CONFIG at construction so a bad `:DIFF-BASIS-MAX-BYTES' fails the
composition before the service is mounted; `:CONFIG' is accepted as the same
argument, which is the name the tree's hosted rules already spell.  The
configuration is a constructor argument, not a context lookup: no body resolves
a service through `cordis:context-get'.  INTERNALS carries the
atomic-publication test seams; see MAKE-FSIO-INTERNALS."))

(defun make-local-file-system (&rest initargs)
  "Construct the native local filesystem backend from INITARGS.

The counterpart of the constructor every other native service exports.  A
composition states the row's configuration in INITARGS (`:CONFIGURATION' or
`:CONFIG') and, when it needs a distinct key, an explicit `:NAME'."
  (apply #'make-instance 'local-file-system initargs))

(defmethod initialize-instance :after ((filesystem local-file-system)
                                       &key &allow-other-keys)
  "Validate the row's configuration once and store the resolved plist.

The original's plugin channel applied the schema defaults before the service
existed.  A native service has no channel, so construction is where the schema
runs: an unusable `:DIFF-BASIS-MAX-BYTES' signals before the object can be
mounted, and every entry point afterwards reads one resolved plist."
  (setf (local-file-system-configuration filesystem)
        (validate-config (or (local-file-system-configuration filesystem) '()))))

(defun %configured-cwd (filesystem)
  "The resolution base FILESYSTEM was constructed with, defaulted to the process cwd."
  (getf (local-file-system-configuration filesystem) :cwd))

(defun %configured-diff-basis-max-bytes (filesystem)
  "The diff-basis byte limit FILESYSTEM was constructed with."
  (getf (local-file-system-configuration filesystem) :diff-basis-max-bytes))

(defmethod file-system-resolve ((filesystem local-file-system) path
                                &key cwd signal)
  (%throw-if-aborted signal "resolve")
  (let ((local (resolve-local-target
                (or cwd (%configured-cwd filesystem))
                path)))
    (%throw-if-aborted signal "resolve")
    (list :target-key (local-target-target-key local)
          :display-path (local-target-display-path local))))


(defmethod file-system-process-path ((filesystem local-file-system) target)
  (declare (ignore filesystem))
  (fs-target-target-key target))

(defmethod file-system-process-path-from-host-path ((filesystem local-file-system)
                                                    host-path)
  "Map only an absolute host path, which is the same world this backend reads.

A relative path has no mapping: it names nothing until someone resolves it, and
guessing a base is what the original refuses to do."
  (declare (ignore filesystem))
  (when (eikonal.harness.util.home-paths:absolute-path-p host-path)
    (eikonal.harness.util.home-paths:normalize-path host-path)))

(defmethod file-system-file-url ((filesystem local-file-system) target)
  (declare (ignore filesystem))
  (%path-to-file-url (fs-target-target-key target)))

(defmethod file-system-contains ((filesystem local-file-system) parent child)
  (%path-contains-p (file-system-process-path filesystem parent)
                    (file-system-process-path filesystem child)))

(defmethod file-system-stat ((filesystem local-file-system) target &optional signal)
  (declare (ignore filesystem))
  (%throw-if-aborted signal "stat")
  (let ((info (probe (fs-target-target-key target))))
    (%throw-if-aborted signal "stat")
    (when info
      (list :version (path-info-version info)
            :type (path-info-type info)
            :size (path-info-size info)))))

(defmethod file-system-lstat ((filesystem local-file-system) path
                              &key cwd signal)
  (%throw-if-aborted signal "lstat")
  (when (zerop (length (string-trim '(#\Space #\Tab #\Newline #\Return) path)))
    (error (make-fs-error "file_path must be a non-empty string"
                          +fs-not-found-code+)))
  (let ((info (probe-no-follow
               (local-display-path
                (or cwd (%configured-cwd filesystem))
                path))))
    (%throw-if-aborted signal "lstat")
    (when info
      (list :version (path-info-version info)
            :type (path-info-type info)
            :size (path-info-size info)))))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defmethod file-system-read-text ((filesystem local-file-system) target
                                  &optional signal)
  (declare (ignore filesystem))
  (read-whole-text (%local-target target) signal))

(defmethod file-system-stream-text ((filesystem local-file-system) target
                                    &optional signal)
  (declare (ignore filesystem))
  (stream-whole-text (%local-target target) signal))

(defmethod file-system-read-bytes ((filesystem local-file-system) target
                                   max-bytes &optional signal)
  (read-whole-bytes (%local-target target) max-bytes signal
                    (local-file-system-internals filesystem)))

(defmethod file-system-read-byte-range ((filesystem local-file-system) target
                                        range &optional signal)
  (declare (ignore filesystem))
  (read-byte-window (%local-target target) range signal))

(defmethod file-system-list-dir ((filesystem local-file-system) target
                                 &optional signal)
  "List TARGET's children.

Each entry is already the seam's shape: a local directory entry carries :NAME,
:TYPE, :TARGET, :VERSION, and :SIZE under the same keys, and its :TARGET is the
same two-member plist a resolved target is.  The original rebuilds each entry
member by member; here the two shapes are one shape, so there is nothing to
rebuild."
  (declare (ignore filesystem))
  (list-directory (%local-target target) signal))

;;; ---------------------------------------------------------------------------
;;; Mutation
;;; ---------------------------------------------------------------------------

(defmethod file-system-write-text ((filesystem local-file-system) target content
                                   &optional expected signal sandbox-policy)
  "Atomically create or replace TARGET with CONTENT.

The guard runs before anything is staged, so a refused write leaves the target
untouched.  A contextual diff basis is captured only when the prior file is
diffable: both the new content and the prior file must be strictly below the
configured byte limit, because a small-to-huge rewrite's hunk is as large as the
new content and would make the consumer's contextual card useless."
  (declare (ignore sandbox-policy))
  (let* ((key (fs-target-target-key target))
         (display-path (fs-target-display-path target))
         (existing (probe key)))
    (when (and existing (not (eq (path-info-type existing) :file)))
      (error (make-fs-error
              (format nil "cannot write \"~a\": not a regular file" display-path)
              +fs-not-regular-file-code+)))
    (let ((kind (and expected (fs-write-intent-kind expected))))
      (cond
        ((eq kind :replace-if-version)
         ;; Stale guard: the file must still exist at the version the owner saw.
         (unless existing
           (error (make-fs-error
                   (format nil "cannot write \"~a\": file no longer exists" display-path)
                   +fs-stale-version-code+)))
         (unless (equal (fs-write-intent-version expected) (path-info-version existing))
           (error (make-fs-error
                   (format nil "cannot write \"~a\": file changed since it was read"
                           display-path)
                   +fs-stale-version-code+))))
        ((and (eq kind :create-if-absent) existing)
         ;; A blind overwrite: require a read first.
         (error (make-fs-error
                 (format nil "cannot overwrite existing \"~a\" without reading it first"
                         display-path)
                 +fs-not-observed-code+)))))
    (let* ((limit (%configured-diff-basis-max-bytes filesystem))
           (diffable (and existing (< (%utf8-byte-length content) limit)))
           (before (and diffable (read-text-for-diff key limit signal))))
      (write-file-atomic key content (and existing (path-info-mode existing)) signal
                         (local-file-system-internals filesystem)
                         (when (eq (and expected (fs-write-intent-kind expected))
                                   :create-if-absent)
                           (list :display-path display-path)))
      (list :operation (if existing :update :create)
            :version (%version-after-write (probe key) key)
            :before before
            ;; LF-normalized to share the diff basis with BEFORE, which is also
            ;; LF: a CRLF overwrite must not read as every line changed.
            :after (normalize-line-endings content)))))

(defmethod file-system-delete ((filesystem local-file-system) target
                               &optional expected signal sandbox-policy)
  "Remove TARGET, a regular file, after the intent's version guard agrees.

The guard runs before anything is removed, so a stale or missing decision leaves
the file untouched.  A bounded LF diff basis is captured when the file is
diffable, which is what lets a surface show what was deleted."
  (declare (ignore sandbox-policy))
  (let* ((key (fs-target-target-key target))
         (display-path (fs-target-display-path target))
         (existing (probe key)))
    (unless existing
      (error (make-fs-error
              (format nil "cannot delete \"~a\": file no longer exists" display-path)
              +fs-stale-version-code+)))
    (unless (eq (path-info-type existing) :file)
      (error (make-fs-error
              (format nil "cannot delete \"~a\": not a regular file" display-path)
              +fs-not-regular-file-code+)))
    (when (and expected (getf expected :version)
               (not (equal (getf expected :version) (path-info-version existing))))
      (error (make-fs-error
              (format nil "cannot delete \"~a\": file changed since it was read"
                      display-path)
              +fs-stale-version-code+)))
    (let* ((limit (%configured-diff-basis-max-bytes filesystem))
           (before (read-text-for-diff key limit signal)))
      (%throw-if-aborted signal "delete")
      (remove-file key display-path signal)
      (list :before before))))

(defmethod file-system-edit-text ((filesystem local-file-system) target edit
                                  &optional expected signal sandbox-policy)
  "Atomically apply a literal edit to TARGET.

The stale guard is checked before literal matching, so an edit based on an old
read reports FS_STALE_VERSION rather than a literal-match failure against newer
content; a missing target reports the same code on the guarded and the
unconditional path alike."
  (declare (ignore sandbox-policy))
  (let* ((key (fs-target-target-key target))
         (display-path (fs-target-display-path target))
         (existing (probe key)))
    (unless existing
      (error (make-fs-error
              (format nil "cannot edit \"~a\": file changed since it was read"
                      display-path)
              +fs-stale-version-code+)))
    (unless (eq (path-info-type existing) :file)
      (error (make-fs-error
              (format nil "cannot edit \"~a\": not a regular file" display-path)
              +fs-not-regular-file-code+)))
    (when (and expected
               (not (equal (getf expected :version) (path-info-version existing))))
      (error (make-fs-error
              (format nil "cannot edit \"~a\": file changed since it was read"
                      display-path)
              +fs-stale-version-code+)))
    (let* ((original (read-for-edit key display-path signal))
           (edited (apply-literal-edit (getf original :content)
                                       (fs-edit-request-old-string edit)
                                       (fs-edit-request-new-string edit)
                                       (fs-edit-request-replace-all edit)
                                       display-path))
           (content (restore-line-endings (getf edited :content)
                                          (getf original :line-endings))))
      (write-file-atomic key content (path-info-mode existing) signal
                         (local-file-system-internals filesystem))
      (list :version (%version-after-write (probe key) key)
            ;; The LF-normalized before/after pair is the applied-hunk diff
            ;; basis; the restored line endings are a storage detail the diff
            ;; ignores.
            :before (getf original :content)
            :after (getf edited :content)))))
