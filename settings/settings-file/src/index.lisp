;;;; index.lisp --- the file-backed settings provider
;;;;
;;;; Port of `packages/settings/settings-file/src/index.ts`.
;;;;
;;;; One document under the user's harness home carries every namespace section.
;;;; Every write re-reads the document under a cross-process writer lock before
;;;; patching it, so a sibling section another process wrote — or a hand edit this
;;;; process has not observed yet — is never resurrected over, and the
;;;; replacement is atomic and owner-only.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   There is no watcher
;;;;     The original watches the document with `chokidar` and hot-publishes an
;;;;     external edit through the seam, with a write-settle window and a
;;;;     `ready`-time reconcile closing the gap between its own load and the
;;;;     watcher becoming active.  This port has no file watcher anywhere — the
;;;;     same boundary DSH.UTIL.HOME-PATHS records for
;;;;     CANONICALIZE-WATCH-PATH — so `watch` and `debounceMs` are not
;;;;     configuration keys here and an external edit is folded in when the next
;;;;     write reconciles from disk.  The reconcile itself is kept, because it is
;;;;     also what keeps a write from resurrecting a document it has not read.
;;;;
;;;;   There is no YAML
;;;;     The original reads and writes YAML with `yaml`'s comment-preserving
;;;;     Document, and patches one namespace as a leaf-level diff so comments
;;;;     inside the section survive edits to their siblings.  This port has no
;;;;     YAML library, so the document is JSON and a section is written by
;;;;     replacing it.  The extension check stays, so a `.yaml` path is refused
;;;;     rather than read as something it is not, and the default document is
;;;;     `settings.json`.
;;;;
;;;;   There is no pretty printer
;;;;     `JSON.stringify(root, null, 2)` indents; DSH.UTIL.JSON writes compact
;;;;     text, and a second writer here would be a second place for the escaping
;;;;     rules to drift.  The document is machine-managed either way, comments
;;;;     being unrepresentable without the YAML tree the port does not have.
;;;;
;;;;   There is no operation chain
;;;;     The original queues every write and watcher reload on one exclusive
;;;;     chain so a render cannot see text a concurrent reload is replacing.  A
;;;;     synchronous write has already finished before the next call begins, and
;;;;     the writer lock still excludes other processes, so there is nothing left
;;;;     for the chain to order.
;;;;
;;;;   A section's keys are keywords
;;;;     The original's document keys are JavaScript strings, and so are the keys
;;;;     inside a section.  Here a section's keys are the keywords every ported
;;;;     configuration schema declares, and the document's own keys are namespace
;;;;     names and stay strings.  The JSON reader interns a section key as a
;;;;     keyword of its upcased name, and the JSON writer spells a keyword key as
;;;;     its downcased name, so a lowercase hyphenated key round-trips exactly —
;;;;     which is the shape every ported configuration key has.
;;;;
;;;;   A missing file is decided by the filesystem, not by an errno
;;;;     The original tests `error.code === 'ENOENT'`.  Here the read is retried
;;;;     as absent only when the file is not there, so a permission refusal or a
;;;;     directory in the document's place still surfaces as the failure it is.

(in-package #:dsh.settings.settings-file)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +default-document-name+ "settings.json"
  "Document the provider reads when the configuration states no path.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string, and SBCL
compares a redefined constant by EQL while two equal strings never are.")

(defun resolve-spec (config)
  "Resolve the document path from plugin CONFIG and return it as an absolute string.

An explicit `:path` wins; otherwise the document lives at
`<harness home>/settings.json`, the home coming from `:dsh-home` or from
`$DSH_HOME` and `~/.dsh` in turn.

The original's ResolvedSpec carries the filename, the format derived from the
extension, and the watcher's switch and settle window.  This port has one format
and no watcher, so the spec is the filename and the extension is only judged."
  (let* ((path (or (getf config :path)
                   (join-path (resolve-dsh-home (getf config :dsh-home))
                              +default-document-name+)))
         (filename (normalize-path path))
         (extension (pathname-type filename)))
    (unless (and extension (string-equal extension "json"))
      (error "settings-file: extension ~s is not supported (this port reads .json only)"
             (if extension (format nil ".~a" extension) "")))
    filename))

(defparameter +config-schema+
  (schemastery:schema-object
   (list :path (schemastery:schema-string)
         :dsh-home (schemastery:schema-string)))
  "The plugin's configuration shape.

`:WATCH` and `:DEBOUNCE-MS` are absent on purpose: this port has no file watcher,
so a key that only configured one would be a key nothing reads.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The document model
;;; ---------------------------------------------------------------------------

(defun section-from-json (value)
  "VALUE with every object key interned as a keyword, recursively.

A section's keys are configuration keys, which every ported schema declares as
keywords.  The document's own keys are namespace names and are not passed through
here, so they stay the strings a namespace is.  JSON null is NIL and the empty
object is +EMPTY-OBJECT+, so both survive the conversion."
  (cond ((eq value +empty-object+) +empty-object+)
        ((consp value)
         (loop for (key item) on value by #'cddr
               append (list (if (stringp key)
                                (intern (string-upcase key) :keyword)
                                key)
                            (section-from-json item))))
        ((and (vectorp value) (eq (array-element-type value) t))
         (map 'vector #'section-from-json value))
        (t value)))

(defun document-from-json (root)
  "ROOT, a JSON object, as the seam's document."
  (loop for (ns section) on (object-entries root) by #'cddr
        append (list ns (section-from-json section))))

(defun document-to-json (document)
  "DOCUMENT as the JSON writer spells it.

A section is an object by contract and the empty plist is NIL, so an empty section
is written as `{}` rather than as null.  Everything else the writer already
spells: a keyword key is its downcased name, an array is a vector, and a keyword
value is the string its name spells."
  (let ((entries (loop for (ns section) on (object-entries document) by #'cddr
                       append (list ns (or section +empty-object+)))))
    (if entries entries +empty-object+)))

;;; ---------------------------------------------------------------------------
;;; Reading and writing the file
;;; ---------------------------------------------------------------------------

(defun path-exists-p (path)
  "Whether PATH names anything at all, a directory included.

UIOP's FILE-EXISTS-P deliberately answers NIL for a directory, and a directory
where the document should be is exactly the failure this probe has to tell apart
from absence."
  (not (null (uiop:probe-file* path))))

(defun read-document-text (provider)
  "Return (VALUES TEXT PRESENT-P) for PROVIDER's document file.

An absent file is not a failure: PRESENT-P is NIL and TEXT is NIL.  Anything else
the filesystem reports — a directory where the document should be, a permission
refusal — is re-signalled, because a caller's policy for absence and its policy
for failure are different ones."
  (let ((filename (file-settings-filename provider)))
    (handler-case
        (values (uiop:read-file-string filename :external-format :utf-8) t)
      (error (condition)
        (if (path-exists-p filename)
            (error condition)
            (values nil nil))))))

(defun parse-document (provider text)
  "Parse TEXT into the raw document, refusing a root that is not an object.

An empty file is the empty document, which is what a freshly materialized
document is."
  (let ((root (if (zerop (length (string-trim '(#\Space #\Tab #\Newline #\Return #\Page)
                                              text)))
                  +empty-object+
                  (json-parse text))))
    (unless (json-object-p root)
      (error "settings-file: ~a must be a map of namespace sections"
             (file-settings-filename provider)))
    (document-from-json root)))

(defun reconcile-from-disk (provider)
  "Compare the on-disk text against the cache and publish any difference.

Unchanged content — including this provider's own last write — is a no-op.
Absence publishes the empty document.  An unreadable or unparsable file signals,
so each caller picks its policy: the write path fails loud rather than silently
overwriting a user's manual edit."
  (multiple-value-bind (text present) (read-document-text provider)
    (when (and present (equal text (file-settings-text provider)))
      (return-from reconcile-from-disk nil))
    (if (not present)
        (progn
          (setf (file-settings-text provider) nil)
          (settings-publish provider +empty-object+))
        (let ((document (parse-document provider text)))
          (setf (file-settings-text provider) text)
          (settings-publish provider document))))
  (values))

(defun render-document (provider ns section)
  "The next document text with NS's SECTION in place.

The rest of the document is preserved, so a section belonging to a namespace this
process does not own is never dropped by a write."
  (let* ((text (file-settings-text provider))
         (root (if (null text)
                   +empty-object+
                   (parse-document provider text))))
    (json-stringify (document-to-json (object-set root ns section)))))

(defun create-exclusive (filename)
  "Create FILENAME owner-only and empty, answering NIL when it was already there.

OPEN with `:IF-EXISTS NIL` gives the exclusivity but takes the umask's mode, and
a CHMOD afterwards is the race the permission decision exists to avoid, so the
kernel call carries the mode from the file's first moment."
  (let ((descriptor (handler-case
                        (sb-posix:open filename
                                       (logior sb-posix:o-wronly
                                               sb-posix:o-creat
                                               sb-posix:o-excl)
                                       #o600)
                      (sb-posix:syscall-error (condition)
                        (if (= (sb-posix:syscall-errno condition) sb-posix:eexist)
                            nil
                            (error condition))))))
    (when descriptor
      (sb-posix:close descriptor)
      t)))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(cordis:defservice file-settings-provider (settings)
    ((filename :initform nil :accessor file-settings-filename)
     (text :initform nil :accessor file-settings-text))
  :config #'validate-config
  :documentation
  "File-backed settings provider, registered as the `settings` service.

The document is JSON at FILENAME, defaulting to `settings.json` under the harness
home.  TEXT caches the raw text of the last successfully parsed or persisted
document and is NIL while the file is absent; a reload whose content equals this
cache is a no-op, which is also the self-write suppression.")

(defmethod initialize-instance :before ((provider file-settings-provider)
                                        &key config &allow-other-keys)
  "Resolve the document path before the base class loads anything.

A :BEFORE method runs before the slots are bound from the initargs, so the
configuration is read from the keyword arguments; the slot it sets is not
overwritten afterwards, because SHARED-INITIALIZE leaves a bound slot alone."
  (setf (file-settings-filename provider) (resolve-spec config)))

(defmethod settings-provider-writable-p ((provider file-settings-provider))
  "The local document is always writable through SETTINGS-UPDATE."
  (declare (ignore provider))
  t)

(defmethod settings-provider-document-path ((provider file-settings-provider))
  "The resolved document path, exposed to local configuration surfaces."
  (file-settings-filename provider))

(defmethod settings-provider-prepare-document ((provider file-settings-provider))
  "Materialize an absent owner-only document, then answer its resolved path.

The exclusive create is the point: two surfaces opening the document at once
cannot both believe they made it, and a document that is already there keeps its
own content and its own permissions."
  (let ((filename (file-settings-filename provider)))
    (ensure-directories (uiop:pathname-directory-pathname filename) #o700)
    (with-file-lock (filename)
      (when (create-exclusive filename)
        (setf (file-settings-text provider) "")
        (settings-publish provider +empty-object+)))
    filename))

(defmethod settings-provider-load ((provider file-settings-provider))
  "Read the document, or answer the empty object while the file is absent."
  (multiple-value-bind (text present) (read-document-text provider)
    (if (not present)
        (progn
          (setf (file-settings-text provider) nil)
          +empty-object+)
        (let ((document (parse-document provider text)))
          (setf (file-settings-text provider) text)
          document))))

(defmethod settings-provider-persist ((provider file-settings-provider) ns section)
  "Store NS's SECTION, folding in whatever is on disk first.

The writer lock's exclusive create needs the parent to exist, and the harness home
holds user-private documents, so the tree is created 0700.  The replacement is
then atomic and 0600, and the cache is updated to what was committed so the next
reconcile recognises this provider's own write."
  (let ((filename (file-settings-filename provider)))
    (ensure-directories (uiop:pathname-directory-pathname filename) #o700)
    (with-file-lock (filename)
      (reconcile-from-disk provider)
      (let ((output (render-document provider ns section)))
        (write-file-atomic filename output :mode #o600 :dir-mode #o700)
        (setf (file-settings-text provider) output)))))
