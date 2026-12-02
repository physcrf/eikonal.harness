;;;; fsio.lisp --- framework-free local filesystem mechanics
;;;;
;;;; Port of @deepseek-ai/dsh-fs-local (src/fsio.ts).
;;;;
;;;; This provider layer returns validated UTF-8 text, streams large files, and
;;;; rejects binary data; line windows belong to the tool layer.  Writes stage an
;;;; exclusive owner-only file in a private sibling directory and atomically
;;;; publish it.
;;;;
;;;; Eleven differences from the original:
;;;;
;;;;   Windows is not ported
;;;;     `win32.ts` copies a destination's DACL onto the staged temp file and
;;;;     publishes through `ReplaceFileW`; that is koffi FFI against Win32, and
;;;;     this port reads POSIX only, as it does everywhere else.  The staging and
;;;;     publication machinery below is therefore the POSIX branch alone: a
;;;;     private 0700 staging directory, a 0600 temp file, and a rename — or, for
;;;;     a guarded create, a hard link, which is the no-replace publication the
;;;;     original uses on every platform.
;;;;
;;;;   A version token is second-resolution
;;;;     The original derives `dev:ino:size:mtimeNs:ctimeNs` from `BigIntStats`,
;;;;     whose nanosecond fields are what make two same-size rewrites inside one
;;;;     second distinguishable.  SBCL's POSIX layer reports whole seconds — the
;;;;     `sb-posix` and `sb-unix` stat structures both stop there, and no
;;;;     nanosecond accessor exists in this build — so the token is
;;;;     `dev:ino:size:mtime:ctime` in seconds.  A same-inode, same-size rewrite
;;;;     inside one second therefore keeps its version; every write this backend
;;;;     makes replaces the inode, so only an external writer can reach that
;;;;     window, and the stale guard is weaker by exactly that much.
;;;;
;;;;   A directory listing is READDIR, and its end is a NULL POINTER
;;;;     The original calls `readdir`, and so does this.  SB-POSIX:READDIR was
;;;;     recorded as unusable in this SBCL — it answers a dangling alien value at
;;;;     the end of a directory rather than NIL — but that value is a NULL POINTER
;;;;     and `NULL` simply cannot detect one, an alien value never being NIL.  The
;;;;     sap is compared instead, which is what %READDIR-END-P does.  SBCL's
;;;;     DIRECTORY cannot stand in for `readdir` in either mode: with
;;;;     `:resolve-symlinks` a symbolic link is replaced by its target, so a link
;;;;     to a sibling collapses into that sibling's name and a link pointing
;;;;     elsewhere reports a path outside the directory being listed; without it,
;;;;     every entry SBCL cannot stat — exactly a dangling link — is dropped.  A
;;;;     listing that misses a broken link, or reports a name that is not in the
;;;;     directory, is not the answer the original gives.
;;;;
;;;;   Ordering is by code point
;;;;     The original sorts with `localeCompare`, whose answer depends on the
;;;;     process locale.  STRING< is code-point order: deterministic, and
;;;;     identical to `localeCompare` for the ASCII names a listing usually holds.
;;;;
;;;;   UTF-8 validation is explicit
;;;;     `new TextDecoder('utf-8', {fatal: true})` rejects overlong forms,
;;;;     surrogate code points, and anything above U+10FFFF.  SBCL's own decoder
;;;;     answers a different error for each, and `sb-ext:octets-to-string` would
;;;;     otherwise be reached only after the failure had already been classified,
;;;;     so %VALID-UTF8-P decides exactly what the original's decoder decides and
;;;;     the decode then cannot fail.
;;;;
;;;;   Reading is bounded by explicit octet counts
;;;;     `createReadStream(path, {end: maxBytes})` reads at most `maxBytes + 1`
;;;;     bytes, which is how a file that grew after the stat preflight is caught
;;;;     rather than buffered.  The same bound is spelled here as a bounded
;;;;     READ-SEQUENCE, so a growing file is still caught after exactly one byte
;;;;     of overshoot.
;;;;
;;;;   There is no asynchrony, and with it no abort translation
;;;;     Every function that answered a promise answers its value, and a chunk
;;;;     stream is a general vector.  The original translates a mid-operation
;;;;     `AbortError` into FS_ABORTED because Node rejects a pending I/O with a
;;;;     bare `AbortError`; nothing can be aborted mid-call here, so only the
;;;;     explicit pre-operation checks remain, and every one of them is kept.
;;;;
;;;;   An FsIoInternals hook is a plist key
;;;;     The original's test seam is an object of optional callbacks.  Here it is
;;;;     a plist built by MAKE-FSIO-INTERNALS, and the hooks that exist only for
;;;;     Windows — `platform`, `copyFileDacl`, `replaceFile` — are gone with it.
;;;;
;;;;   A missing parent directory is created with UIOP
;;;;     `mkdir(directory, {recursive: true})` becomes
;;;;     EIKONAL.HARNESS.UTIL.ATOMIC-WRITE:ENSURE-DIRECTORIES, which creates missing
;;;;     ancestors at a stated mode.  A second copy of that walk would be a second
;;;;     place for the missing-ancestor and existing-component cases to drift.
;;;;
;;;;   A literal edit tolerates a wrong indentation
;;;;     The original's `replaceAll(oldString, newString)' is exact, so an
;;;;     `old_string' a model transcribed with an off-by-one leading space matches
;;;;     nothing even though a human reads the two as the same block.  When the
;;;;     exact search finds nothing, a run of whole lines matching every line of
;;;;     the quote once leading whitespace is ignored is taken instead (the span
;;;;     covers the file's own lines, so the file's real text is what the
;;;;     replacement swaps out).  A quote that matches neither way still refuses
;;;;     with FS_EDIT_NOT_FOUND, so the blind edit is stopped as before.
;;;;
;;;;   A refused literal edit is retried against near matches
;;;;     Two further levels sit behind the indentation fallback.  Whole lines whose
;;;;     internal spacing also differs match once every run of spaces and tabs is
;;;;     collapsed.  And a quote whose first and last lines agree exactly (spacing
;;;;     aside) while its interior differs by no more than a fifth is accepted as an
;;;;     anchored near match: the boundaries pin the location, so a dropped or
;;;;     mistyped word inside an otherwise exact block cannot move the edit
;;;;     elsewhere.  A quote whose boundaries are not in the file is still refused,
;;;;     and that refusal now names the file's closest region so the next quote can
;;;;     be copied from it.

(in-package #:eikonal.harness.native.fs-local)

;;; ---------------------------------------------------------------------------
;;; Constants
;;; ---------------------------------------------------------------------------

(defconstant +binary-sample-bytes+ 8192
  "How many leading bytes a binary check scans for a NUL.

The original samples a prefix rather than the whole file, so a large text file
with a NUL far inside is not classified as binary.")
(defconstant +diff-basis-read-chunk-bytes+ (* 64 1024)
  "The largest descriptor read the diff-basis reader issues at once.")
(defconstant +line-ending-sample-chars+ 4096
  "How many leading characters decide the dominant line-ending style.")
(defconstant +staging-dir-mode+ #o700
  "Permission bits of a private staging directory, before the umask.")
(defconstant +staging-file-mode+ #o600
  "Permission bits of a staged temp file, before the umask.")
(defconstant +dirent-name-bytes+ 256
  "Bytes in the `d_name` field of the platform's directory entry struct.")
(defconstant +fuzzy-similarity-floor+ 4/5
  "How alike an anchored quote's interior must be to pass as the same block.

`1 - (edit distance / the longer length)': a quote that dropped or misspelled up to
a fifth of the interior still lands (see %ANCHORED-FUZZY-SPANS).")
(defconstant +closest-block-equality-floor+ 1/2
  "How much of a candidate window must match before the not-found hint is offered.

Lines equal after whitespace is collapsed, as a fraction of the quote's line count,
so a quote with nothing like it in the file draws the bare refusal rather than a
misleading excerpt.")
(defconstant +fuzzy-max-quote-lines+ 200
  "The largest quote the anchored fuzzy level will scan.")
(defconstant +fuzzy-max-candidates+ 32
  "How many boundary-matching windows the anchored fuzzy level will score.

A file with thousands of candidate boundaries would otherwise turn one failed edit
into a long Levenshtein sweep; past the cap the level declines rather than stalls.")
(defconstant +fuzzy-max-quote-chars+ 8000
  "The largest quote the anchored fuzzy level and the not-found hint will scan.")
(defconstant +fuzzy-max-distance-cells+ 2000000
  "The largest Levenshtein table %EDIT-DISTANCE will build.

Past it the fuzzy level declines rather than turning one failed edit into a
quadratic stall.")
(defconstant +closest-hint-max-quote-lines+ 40
  "The largest quote the not-found hint will scan for a closest window.")
(defconstant +closest-hint-max-lines+ 30
  "How many window lines the not-found hint lists before it narrows to the difference.")
(defconstant +closest-hint-line-width+ 300
  "How many characters of a file line the not-found hint shows.")
(defconstant +closest-hint-before+ 40
  "How many characters before the first difference the not-found hint shows.")
(defconstant +closest-hint-after+ 60
  "How many characters after the first difference the not-found hint shows.")

;;; ---------------------------------------------------------------------------
;;; Kernel failures
;;; ---------------------------------------------------------------------------

(defun %errno (condition)
  "The errno CONDITION reports, or NIL when it is not a kernel failure."
  (and (typep condition 'sb-posix:syscall-error)
       (sb-posix:syscall-errno condition)))

(defun %absent-errno-p (errno)
  "Whether ERRNO means the target, or a parent segment of it, is not there.

ENOENT is a missing component and ENOTDIR is a component that is a regular file,
which is how a path like `afile/child.txt` is reported.  Both mean the target
cannot exist, so both are \"absent\" rather than a real failure."
  (or (eql errno sb-posix:enoent)
      (eql errno sb-posix:enotdir)))

(defun %permission-errno-p (errno)
  "Whether ERRNO is a permission refusal."
  (or (eql errno sb-posix:eacces)
      (eql errno sb-posix:eperm)))

(defun %throw-if-aborted (signal verb)
  "Signal FS_ABORTED when SIGNAL has already fired.

The original also translates a mid-operation `AbortError`; nothing here can be
aborted mid-operation, so the pre-operation check is the whole mechanism."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (error (make-fs-error (format nil "~a aborted" verb) +fs-aborted-code+))))

;;; ---------------------------------------------------------------------------
;;; Paths
;;; ---------------------------------------------------------------------------

(defun %strip-trailing-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %basename (path)
  "PATH's last segment, ignoring trailing slashes.

The counterpart of `path.basename`, including its answer for the root."
  (let* ((trimmed (%strip-trailing-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (if slash (subseq trimmed (1+ slash)) trimmed)))

(defun %dirname (path)
  "PATH without its last segment, or the root when there is nothing left.

The counterpart of `path.dirname`; a relative single segment answers `.` there,
which cannot arise here because every path this file sees is absolute."
  (let* ((trimmed (%strip-trailing-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (cond ((null slash) ".")
          ((zerop slash) "/")
          (t (%strip-trailing-slashes (subseq trimmed 0 slash))))))

(defun %parent-component-p (path)
  "Whether PATH holds a `..` component.

The original tests `/(?:^|[\\\\/])\\.\\.(?:[\\\\/]|$)/u` for exactly this, because a
path carrying `..` must keep its physical spelling: the kernel resolves `..`
after any symlink it follows, and a lexical resolution would name a different
file."
  (some (lambda (component) (string= component ".."))
        (uiop:split-string path :separator "/")))

(defun %join (base &rest segments)
  "BASE with SEGMENTS appended."
  (apply #'eikonal.harness.util.home-paths:join-path base segments))

(defun local-display-path (cwd path)
  "The absolute display spelling of PATH resolved against CWD.

PATH's leading tilde is expanded first, exactly once and only at its start: a
requested `~` or `~/...` begins at the host user's home directory, while `~user`,
a later `~` segment, and a directory entry named `~...` stay literal.  This is the
0.2.1-rc.2 behavior — the original resolves the requested path through
`os.homedir()` before joining it — and it is why an expansion failure to happen
here would silently address a file called `~` inside the workspace.

A relative CWD is anchored to the working directory first.  A PATH carrying a
`..` component keeps the physical spelling built from its two halves, so the
kernel — not a lexical fold — decides what the traversal reaches; everything
else is normalized, which is what `path.resolve` does.  The result is a display
path only: the stable identity comes from RESOLVE-LOCAL-TARGET's realpath."
  (setf path (eikonal.harness.util.home-paths:expand-home-path path))
  (let* ((absolute-cwd (if (eikonal.harness.util.home-paths:absolute-path-p cwd)
                           cwd
                           (%join (namestring (uiop:getcwd)) cwd)))
         (raw (if (eikonal.harness.util.home-paths:absolute-path-p path)
                  path
                  (format nil "~a/~a" absolute-cwd path))))
    (if (%parent-component-p raw)
        raw
        (eikonal.harness.util.home-paths:normalize-path
         (if (eikonal.harness.util.home-paths:absolute-path-p path)
             path
             (%join cwd path))))))

(defun resolve-local-target (cwd path)
  "Resolve PATH against CWD into a local target plist.

Answers the absolute display path plus the realpath-derived stable key.  For a
target that does not exist yet, the nearest existing ancestor is realpathed and
the missing suffix appended, so the key is the same before and after the file —
or an intermediate directory — is created.

A blank PATH signals FS_NOT_FOUND, a path whose parent segment is a regular file
signals FS_NOT_FOUND rather than letting a raw ENOTDIR escape, and a `..` that
crosses a directory which does not exist signals FS_NOT_FOUND, because the kernel
cannot decide where that traversal lands.

Any other realpath failure is classified here — FS_PERMISSION_DENIED for a
refusal, FS_IO_ERROR otherwise — rather than left raw for the caller to classify.
The original lets it escape and has LIST-DIRECTORY translate it, which reaches the
same code; the difference is that the message names resolution rather than the
listing that triggered it."
  (when (zerop (length (string-trim '(#\Space #\Tab #\Newline #\Return) path)))
    (error (make-fs-error "file_path must be a non-empty string"
                          +fs-not-found-code+)))
  (let ((display-path (local-display-path cwd path)))
    (multiple-value-bind (realpath errno) (sb-unix:unix-realpath display-path)
      (cond
        (realpath (list :display-path display-path :target-key realpath))
        ((eql errno sb-posix:enotdir)
         (error (make-fs-error
                 (format nil "cannot resolve \"~a\": a parent path segment is not a directory"
                         display-path)
                 +fs-not-found-code+)))
        ((not (eql errno sb-posix:enoent))
         (error (%resolution-io-error display-path errno)))
        (t
         ;; The file is absent: realpath the nearest existing ancestor and
         ;; re-append the missing suffix, so the key survives creation of those
         ;; directories.
         (let ((missing (list (%basename display-path)))
               (ancestor (%dirname display-path)))
           (loop
             (multiple-value-bind (real-ancestor ancestor-errno)
                 (sb-unix:unix-realpath ancestor)
               (cond
                 (real-ancestor
                  (when (member ".." missing :test #'string=)
                    (error (make-fs-error
                            (format nil "cannot resolve \"~a\": parent traversal crosses a missing directory"
                                    display-path)
                            +fs-not-found-code+)))
                  (return (list :display-path display-path
                                :target-key (apply #'%join real-ancestor missing))))
                 ((not (eql ancestor-errno sb-posix:enoent))
                  (error (%resolution-io-error display-path ancestor-errno)))
                 (t
                  (let ((parent (%dirname ancestor)))
                    (when (string= parent ancestor)
                      (return (list :display-path display-path
                                    :target-key display-path)))
                    (push (%basename ancestor) missing)
                    (setf ancestor parent))))))))))))

(defun %resolution-io-error (display-path errno)
  "The structured failure a realpath ERRNO becomes, naming DISPLAY-PATH."
  (if (%permission-errno-p errno)
      (make-fs-error
       (format nil "cannot resolve \"~a\": permission denied" display-path)
       +fs-permission-denied-code+)
      (make-fs-error
       (format nil "cannot resolve \"~a\": realpath failed with errno ~d"
               display-path errno)
       +fs-io-error-code+)))

(defun local-target-display-path (target)
  "The absolute display spelling TARGET carries."
  (getf target :display-path))

(defun local-target-target-key (target)
  "The realpath identity TARGET carries, which is also its I/O path."
  (getf target :target-key))

;;; ---------------------------------------------------------------------------
;;; Metadata
;;; ---------------------------------------------------------------------------

(defun %version-of (stats)
  "The opaque version token STATS describes.

`dev:ino:size:mtime:ctime`, with the two time fields in whole seconds; see the
file header for why the nanosecond fields the original reads are not available."
  (format nil "~d:~d:~d:~d:~d"
          (sb-posix:stat-dev stats)
          (sb-posix:stat-ino stats)
          (sb-posix:stat-size stats)
          (sb-posix:stat-mtime stats)
          (sb-posix:stat-ctime stats)))

(defun %path-type (stats)
  "Whether STATS describes a regular file, a directory, or something else."
  (let ((mode (sb-posix:stat-mode stats)))
    (cond ((sb-posix:s-isreg mode) :file)
          ((sb-posix:s-isdir mode) :directory)
          (t :other))))

(defun %path-link-type (stats)
  "Whether STATS describes a symlink, or failing that %PATH-TYPE's answer."
  (if (sb-posix:s-islnk (sb-posix:stat-mode stats))
      :symlink
      (%path-type stats)))

(defun %probe-stats (absolute-path read-stats)
  "Call READ-STATS on ABSOLUTE-PATH, answering NIL when it is absent.

ENOENT and ENOTDIR both mean absent; any other metadata failure is a real
permission or I/O fault and is resigned."
  (handler-case
      (funcall read-stats absolute-path)
    (sb-posix:syscall-error (condition)
      (if (%absent-errno-p (%errno condition))
          nil
          (error condition)))))

(defun probe (absolute-path)
  "Probe ABSOLUTE-PATH for its version, mode, type, and size, or NIL when absent.

The final symlink component is followed, so this describes the file a read or
write would reach."
  (let ((stats (%probe-stats absolute-path #'sb-posix:stat)))
    (when stats
      (list :version (%version-of stats)
            :mode (logand (sb-posix:stat-mode stats) #o777)
            :type (%path-type stats)
            :size (sb-posix:stat-size stats)))))

(defun probe-no-follow (absolute-path)
  "Probe ABSOLUTE-PATH without following a final symlink, or NIL when absent."
  (let ((stats (%probe-stats absolute-path #'sb-posix:lstat)))
    (when stats
      (list :version (%version-of stats)
            :mode (logand (sb-posix:stat-mode stats) #o777)
            :type (%path-link-type stats)
            :size (sb-posix:stat-size stats)))))

(defun path-info-version (info)
  "The opaque freshness token INFO reports."
  (getf info :version))

(defun path-info-mode (info)
  "INFO's permission bits, without the file-type bits."
  (getf info :mode))

(defun path-info-type (info)
  "One of :FILE, :DIRECTORY, :SYMLINK, or :OTHER."
  (getf info :type))

(defun path-info-size (info)
  "The byte size INFO reports."
  (getf info :size))

;;; ---------------------------------------------------------------------------
;;; Listing
;;; ---------------------------------------------------------------------------

(defun %listing-io-error (display-path condition)
  "The structured failure one listing fault becomes.

A resolver failure that is already structured is passed through; a missing
directory is FS_NOT_FOUND, a permission refusal FS_PERMISSION_DENIED, and
anything else FS_IO_ERROR carrying the kernel's own text."
  (if (typep condition 'fs-error)
      condition
      (let ((errno (%errno condition)))
        (cond
          ((%absent-errno-p errno)
           (make-fs-error (format nil "cannot list \"~a\": not found" display-path)
                          +fs-not-found-code+ :cause condition))
          ((%permission-errno-p errno)
           (make-fs-error (format nil "cannot list \"~a\": permission denied" display-path)
                          +fs-permission-denied-code+ :cause condition))
          (t
           (make-fs-error (format nil "cannot list \"~a\": ~a" display-path condition)
                          +fs-io-error-code+ :cause condition))))))

(defun %readdir-end-p (entry)
  "Whether ENTRY is the end-of-directory answer READDIR gave.

SB-POSIX:READDIR answers a NULL ALIEN POINTER there, and `NULL` cannot detect it
because an alien value is never NIL — which is what made this function look
unusable.  The sap is compared instead, and only then is the entry dereferenced."
  (sb-sys:sap= (sb-alien:alien-sap entry) (sb-sys:int-sap 0)))

(defun %dirent-name (entry)
  "The file name ENTRY carries, decoded as UTF-8.

The name is read through the struct's own field, so the offsets are the ones this
implementation computed for the platform; the array is decoded as UTF-8 rather
than through a `c-string`, which would answer the bytes as latin-1 and mangle
every non-ASCII name."
  (let* ((field (sb-alien:slot (sb-alien:deref entry) 'sb-posix::name))
         (octets (make-array +dirent-name-bytes+
                             :element-type '(unsigned-byte 8))))
    (dotimes (index +dirent-name-bytes+)
      (setf (aref octets index) (ldb (byte 8 0) (sb-alien:deref field index))))
    (sb-ext:octets-to-string
     (subseq octets 0 (or (position 0 octets) +dirent-name-bytes+))
     :external-format :utf-8)))

(defun directory-entry-names (absolute-path)
  "The bare names of the entries in the directory ABSOLUTE-PATH names.

Exactly what `readdir` answers, minus `.` and `..`, in the order the kernel
listed them; a dangling symbolic link is an entry like any other.

The original calls `readdir`, and so does this.  SBCL's DIRECTORY cannot stand in
for it in either mode: with `:resolve-symlinks` a symbolic link is replaced by its
target, so a link to a sibling collapses into that sibling's name and a link
pointing elsewhere reports a path outside the directory being listed; without it,
every entry SBCL cannot stat is dropped, which is exactly a dangling link."
  (let ((directory (sb-posix:opendir absolute-path))
        (names '()))
    (unwind-protect
         (loop
           (let ((entry (sb-posix:readdir directory)))
             (when (%readdir-end-p entry)
               (return (nreverse names)))
             (let ((name (%dirent-name entry)))
               (unless (or (string= name ".") (string= name ".."))
                 (push name names)))))
      (sb-posix:closedir directory))))

(defun %resolve-listed-child-target (parent name)
  "The resolved target of the child NAME inside the listed directory PARENT.

The child's identity comes from the listed directory's own key, so a directory
that was replaced through a symlink after it was resolved still lists the
children of the directory it names."
  (let ((identity (resolve-local-target (local-target-target-key parent) name)))
    (list :display-path (local-display-path (local-target-display-path parent) name)
          :target-key (local-target-target-key identity))))

(defun list-directory (target &optional signal)
  "List the direct children of the directory TARGET names, in name order.

Each entry carries a resolved child target plus the metadata that was still
available when it was probed; file contents are never read.  SIGNAL aborts the
listing, checked between children."
  (let ((display-path (local-target-display-path target)))
    (%throw-if-aborted signal "list")
    (let ((info (handler-case (probe (local-target-target-key target))
                  (error (condition)
                    (error (%listing-io-error display-path condition))))))
      (unless info
        (error (make-fs-error (format nil "cannot list \"~a\": not found" display-path)
                              +fs-not-found-code+)))
      (unless (eq (path-info-type info) :directory)
        (error (make-fs-error (format nil "cannot list \"~a\": not a directory" display-path)
                              +fs-not-directory-code+)))
      (let ((names (handler-case (directory-entry-names (local-target-target-key target))
                     (error (condition)
                       (error (%listing-io-error display-path condition)))))
            (entries '()))
        (%throw-if-aborted signal "list")
        (dolist (name (sort names #'string<))
          (%throw-if-aborted signal "list")
          (handler-case
              (let* ((child-target (%resolve-listed-child-target target name))
                     (child-info (probe (local-target-target-key child-target)))
                     (entry (list :name name
                                  :type (if child-info (path-info-type child-info) :other)
                                  :target child-target)))
                (when child-info
                  (setf entry (append entry (list :version (path-info-version child-info)))))
                (when (and child-info (eq (path-info-type child-info) :file))
                  (setf entry (append entry (list :size (path-info-size child-info)))))
                (push entry entries))
            (error (condition)
              (error (%listing-io-error
                      (local-display-path display-path name) condition))))
          (%throw-if-aborted signal "list"))
        (coerce (nreverse entries) 'vector)))))

(defun local-dir-entry-name (entry)
  "The basename ENTRY carries inside the directory it was listed from."
  (getf entry :name))

(defun local-dir-entry-type (entry)
  "One of :FILE, :DIRECTORY, or :OTHER."
  (getf entry :type))

(defun local-dir-entry-target (entry)
  "The resolved child target ENTRY carries."
  (getf entry :target))

(defun local-dir-entry-version (entry)
  "The opaque version ENTRY carries, or NIL when the child was absent."
  (getf entry :version))

(defun local-dir-entry-size (entry)
  "The byte size ENTRY carries for a regular file, or NIL otherwise."
  (getf entry :size))

;;; ---------------------------------------------------------------------------
;;; UTF-8
;;; ---------------------------------------------------------------------------

(defun %continuation-byte-p (octets index)
  "Whether the octet at INDEX is a UTF-8 continuation byte."
  (let ((byte (aref octets index)))
    (<= #x80 byte #xBF)))

(defun %valid-utf8-p (octets)
  "Whether OCTETS is a well-formed UTF-8 sequence.

The original's `TextDecoder('utf-8', {fatal: true})` rejects a truncated
sequence, a stray continuation byte, an overlong encoding, a surrogate code
point, and anything above U+10FFFF; this decides the same set, so the decode that
follows cannot fail."
  (let ((index 0)
        (size (length octets)))
    (loop while (< index size)
          do (let ((byte (aref octets index)))
               (cond
                 ((< byte #x80) (incf index))
                 ((<= #xC2 byte #xDF)
                  (unless (and (< (1+ index) size) (%continuation-byte-p octets (1+ index)))
                    (return nil))
                  (incf index 2))
                 ((<= #xE0 byte #xEF)
                  (unless (and (< (+ index 2) size)
                               (%continuation-byte-p octets (1+ index))
                               (%continuation-byte-p octets (+ index 2)))
                    (return nil))
                  (let ((code-point (logior (ash (logand byte #x0F) 12)
                                            (ash (logand (aref octets (1+ index)) #x3F) 6)
                                            (logand (aref octets (+ index 2)) #x3F))))
                    ;; the lower bound rejects an overlong form and the range
                    ;; rejects the surrogate block, which UTF-8 never encodes
                    (when (or (< code-point #x800)
                              (<= #xD800 code-point #xDFFF))
                      (return nil)))
                  (incf index 3))
                 ((<= #xF0 byte #xF4)
                  (unless (and (< (+ index 3) size)
                               (%continuation-byte-p octets (1+ index))
                               (%continuation-byte-p octets (+ index 2))
                               (%continuation-byte-p octets (+ index 3)))
                    (return nil))
                  (let ((code-point (logior (ash (logand byte #x07) 18)
                                            (ash (logand (aref octets (1+ index)) #x3F) 12)
                                            (ash (logand (aref octets (+ index 2)) #x3F) 6)
                                            (logand (aref octets (+ index 3)) #x3F))))
                    (when (or (< code-point #x10000) (> code-point #x10FFFF))
                      (return nil)))
                  (incf index 4))
                 (t (return nil))))
          finally (return t))))

(defun %decode-utf8 (octets verb display-path)
  "Decode OCTETS as strict UTF-8, or signal FS_NOT_TEXT naming VERB and DISPLAY-PATH."
  (unless (%valid-utf8-p octets)
    (error (make-fs-error
            (format nil "cannot ~a \"~a\": invalid UTF-8 text" verb display-path)
            +fs-not-text-code+)))
  (sb-ext:octets-to-string octets :external-format :utf-8))

(defun %utf8-encode (text)
  "TEXT as UTF-8 octets."
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun %utf8-byte-length (text)
  "How many UTF-8 bytes TEXT occupies.

The original gates the diff basis by `Buffer.byteLength(content, 'utf8')`, so a
string of three CJK characters is nine bytes and not three."
  (length (%utf8-encode text)))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defun %stat-regular-file (target verb signal)
  "Stat TARGET, refusing anything that is not a regular file.

Answers the metadata.  A missing target signals FS_NOT_FOUND and a directory or
special file FS_NOT_REGULAR_FILE, both naming VERB and the display path.  SIGNAL
aborts before the stat."
  (%throw-if-aborted signal verb)
  (let ((stats (handler-case (sb-posix:stat (local-target-target-key target))
                 (sb-posix:syscall-error (condition)
                   (if (%absent-errno-p (%errno condition))
                       (error (make-fs-error
                               (format nil "cannot ~a \"~a\": not found"
                                       verb (local-target-display-path target))
                               +fs-not-found-code+))
                       (error condition))))))
    (unless (sb-posix:s-isreg (sb-posix:stat-mode stats))
      (error (make-fs-error
              (format nil "cannot ~a \"~a\": not a regular file"
                      verb (local-target-display-path target))
              +fs-not-regular-file-code+)))
    stats))

(defun %read-octets (absolute-path start count)
  "The octets of ABSOLUTE-PATH at [START, START + COUNT), shorter at the end.

One bounded READ-SEQUENCE is the whole mechanism: a file that grew since it was
stat'd cannot make this read more than COUNT bytes, and a window that starts at
or past the end answers nothing rather than failing."
  (with-open-file (stream absolute-path :direction :input
                                       :element-type '(unsigned-byte 8))
    (when (plusp start) (file-position stream start))
    (let ((buffer (make-array count :element-type '(unsigned-byte 8))))
      (subseq buffer 0 (read-sequence buffer stream)))))

(defun %read-whole-octets (absolute-path)
  "Every octet of ABSOLUTE-PATH."
  (with-open-file (stream absolute-path :direction :input
                                       :element-type '(unsigned-byte 8))
    (let ((buffer (make-array (file-length stream)
                              :element-type '(unsigned-byte 8))))
      (subseq buffer 0 (read-sequence buffer stream)))))

(defun %binary-sample-p (octets)
  "Whether OCTETS' leading sample holds a NUL byte.

A NUL is valid UTF-8 and is what a binary file almost always contains, so the
original scans for one before decoding."
  (let ((sample (subseq octets 0 (min (length octets) +binary-sample-bytes+))))
    (find 0 sample)))

(defun read-whole-text (target &optional signal)
  "Read TARGET as one decoded UTF-8 string.

Refuses a non-regular file, a binary sample, and invalid UTF-8.  The text is
byte-for-byte what the file holds: no line-ending normalization."
  (%stat-regular-file target "read" signal)
  (let ((octets (%read-whole-octets (local-target-target-key target))))
    (%throw-if-aborted signal "read")
    (when (%binary-sample-p octets)
      (error (make-fs-error
              (format nil "cannot read \"~a\": binary file"
                      (local-target-display-path target))
              +fs-not-text-code+)))
    (%decode-utf8 octets "read" (local-target-display-path target))))

(defun read-whole-bytes (target max-bytes &optional signal internals)
  "Read TARGET as raw octets, at most MAX-BYTES long.

MAX-BYTES bounds the complete content: the stat size short-circuits an oversized
file before any content is read, and the bounded read takes at most one byte
beyond the cap, so a file that grew after the stat is still refused rather than
buffered.  Both refusals are FS_TOO_LARGE."
  (let* ((display-path (local-target-display-path target))
         (info (%stat-regular-file target "read" signal))
         (size (sb-posix:stat-size info)))
    (when (> size max-bytes)
      (error (make-fs-error
              (format nil "cannot read \"~a\": ~d bytes exceeds the ~d-byte limit"
                      display-path size max-bytes)
              +fs-too-large-code+)))
    (when (getf internals :inspect-read-bytes-after-stat)
      (funcall (getf internals :inspect-read-bytes-after-stat) target))
    (let ((octets (%read-octets (local-target-target-key target) 0 (1+ max-bytes))))
      (when (> (length octets) max-bytes)
        (error (make-fs-error
                (format nil "cannot read \"~a\": content exceeds the ~d-byte limit"
                        display-path max-bytes)
                +fs-too-large-code+)))
      octets)))

(defun read-byte-window (target range &optional signal)
  "Read the octets of TARGET at [OFFSET, OFFSET + LENGTH), raw and undecoded.

RANGE is a plist of :OFFSET and :LENGTH.  The window is the bound, so no more
than LENGTH bytes are ever held whatever the file's size."
  (%stat-regular-file target "read" signal)
  (let ((offset (getf range :offset))
        (length (getf range :length)))
    (if (zerop length)
        (make-array 0 :element-type '(unsigned-byte 8))
        (%read-octets (local-target-target-key target) offset length))))

(defun stream-whole-text (target &optional signal)
  "Read TARGET as a vector of decoded text chunks.

The same text semantics as READ-WHOLE-TEXT.  Chunk boundaries carry no meaning,
and this port has no laziness: the whole text is read before the one chunk that
carries it is answered."
  (vector (read-whole-text target signal)))

;;; ---------------------------------------------------------------------------
;;; Writing
;;; ---------------------------------------------------------------------------

(defun make-fsio-internals ()
  "A fresh set of the atomic-publication test seams, every one of them absent.

The seams exist so a spec can pin the staging names, observe the staged temp file
before publication, and force a publication or cleanup failure — the failures
that a real filesystem fault would have to race to produce.  The original's
Windows-only seams are gone with the platform; see the file header."
  (list :temp-dir-name nil
        :temp-name nil
        :inspect-temp nil
        :inspect-publication-target nil
        :link-file nil
        :remove-staging-dir nil
        :inspect-read-bytes-after-stat nil))

(defun %open-exclusive (absolute-path mode)
  "An output stream on a freshly created ABSOLUTE-PATH, or NIL when it is there.

O_EXCL is what makes the create exclusive, so a symlink planted at the path is
refused rather than followed, and the fresh inode carries MODE from its first
moment rather than being chmodded into it afterwards."
  (handler-case
      (let ((fd (sb-posix:open absolute-path
                               (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl)
                               mode)))
        (sb-sys:make-fd-stream fd :output t :element-type '(unsigned-byte 8)
                                  :name absolute-path))
    (sb-posix:syscall-error (condition)
      (if (eql (%errno condition) sb-posix:eexist)
          nil
          (error condition)))))

(defun %remove-staging-dir (staging-dir)
  "Remove STAGING-DIR and the temp file it holds, tolerating its absence."
  (uiop:delete-directory-tree (uiop:ensure-directory-pathname staging-dir)
                              :validate t :if-does-not-exist :ignore))

(defun %remove-staging-dir-or-throw (staging-dir failure remove)
  "Remove STAGING-DIR after FAILURE, then resignal FAILURE.

A cleanup that itself fails reports both texts as one FS_NOT_FOUND, which is the
code the original uses for this double fault."
  (handler-case (funcall remove staging-dir)
    (error (cleanup-error)
      (error (make-fs-error
              (format nil "write failed (~a) and temp cleanup failed (~a)"
                      failure cleanup-error)
              +fs-not-found-code+ :cause failure))))
  (error failure))

(defun %throw-guarded-create-failure (condition absolute-path display-path inspect)
  "Report a failed no-replace publication of ABSOLUTE-PATH.

The errno a hard link reports for a collision varies by platform and filesystem,
so the target entry is inspected after the failure instead: an entry that is
there is a competitor — FS_NOT_OBSERVED when it is a regular file and
FS_NOT_REGULAR_FILE otherwise, which is what a dangling symlink at the target
answers — and EEXIST without an entry is still a competitor that vanished.  Every
other failure is FS_IO_ERROR."
  (let ((existing (handler-case (funcall inspect absolute-path)
                    (sb-posix:syscall-error (metadata-error)
                      (unless (%absent-errno-p (%errno metadata-error))
                        (error (make-fs-error
                                (format nil "cannot write \"~a\": ~a"
                                        display-path metadata-error)
                                +fs-io-error-code+ :cause metadata-error)))
                      nil))))
    (cond
      ((and existing (not (sb-posix:s-isreg (sb-posix:stat-mode existing))))
       (error (make-fs-error
               (format nil "cannot write \"~a\": not a regular file" display-path)
               +fs-not-regular-file-code+ :cause condition)))
      ((or existing (eql (%errno condition) sb-posix:eexist))
       (error (make-fs-error
               (format nil "cannot overwrite existing \"~a\" without reading it first"
                       display-path)
               +fs-not-observed-code+ :cause condition)))
      (t
       (error (make-fs-error
               (format nil "cannot write \"~a\": ~a" display-path condition)
               +fs-io-error-code+ :cause condition))))))

(defun %publish-staged-file (temp-path absolute-path create-if-absent internals)
  "Publish TEMP-PATH at ABSOLUTE-PATH, replacing or refusing to replace.

A guarded create publishes with a hard link, which is the no-replace primitive:
a competitor's file survives and this write is rejected.  Every other write
renames, which replaces the target atomically — including a symlinked target,
which the rename replaces rather than writing through."
  (if create-if-absent
      (let ((link-file (or (getf internals :link-file) #'sb-posix:link)))
        (handler-case (funcall link-file temp-path absolute-path)
          (error (condition)
            (%throw-guarded-create-failure
             condition absolute-path (getf create-if-absent :display-path)
             (or (getf internals :inspect-publication-target) #'sb-posix:lstat)))))
      (sb-posix:rename temp-path absolute-path))
  (values))

(defun remove-file (absolute-path display-path &optional signal)
  "Remove ABSOLUTE-PATH, mapping a filesystem refusal to an FS-ERROR.

A target that vanished between the caller's probe and the unlink reports
FS_STALE_VERSION, because the caller's decision was made about a file that no
longer exists; a permission refusal keeps its own code; anything else is an I/O
failure naming DISPLAY-PATH and the errno.

SIGNAL is checked before the unlink, which is the last point a cancellation can
leave the file in place."
  (%throw-if-aborted signal "delete")
  (handler-case (sb-posix:unlink absolute-path)
    (sb-posix:syscall-error (condition)
      (let ((errno (%errno condition)))
        (cond
          ((%absent-errno-p errno)
           (error (make-fs-error
                   (format nil "cannot delete \"~a\": file no longer exists"
                           display-path)
                   +fs-stale-version-code+)))
          ((%permission-errno-p errno)
           (error (make-fs-error
                   (format nil "cannot delete \"~a\": permission denied"
                           display-path)
                   +fs-permission-denied-code+)))
          (t
           (error (make-fs-error
                   (format nil "cannot delete \"~a\": unlink failed with errno ~d"
                           display-path errno)
                   +fs-io-error-code+)))))))
  (values))

(defun write-file-atomic (absolute-path content mode signal
                          &optional internals create-if-absent)
  "Replace ABSOLUTE-PATH with CONTENT atomically, creating missing parents.

CONTENT is written as UTF-8 to an exclusively created owner-only temp file inside
a private staging directory beside the target, synced, and then published in one
step, so a reader observes either the old or the new complete content.  MODE is
the permission bits to give the replacement, or NIL to leave what the create
gives; a caller replacing an existing file passes its current mode so the
replacement does not silently widen or narrow it.

SIGNAL aborts before the staging begins and again before publication takes
effect.  INTERNALS carries the test seams MAKE-FSIO-INTERNALS builds.

CREATE-IF-ABSENT, when given, is a plist carrying :DISPLAY-PATH, and makes the
publication a no-replace hard link: a competitor created while this write was
staged is preserved and this write is refused with FS_NOT_OBSERVED."
  (%throw-if-aborted signal "write")
  (let* ((directory (%dirname absolute-path))
         (staging-dir (%join directory
                             (or (and (getf internals :temp-dir-name)
                                      (funcall (getf internals :temp-dir-name)
                                               absolute-path))
                                 (format nil ".~a.~a.~a.tmpdir"
                                         (%basename absolute-path)
                                         (sb-posix:getpid)
                                         (eikonal.harness.util.crypto:random-uuid)))))
         (temp-path (%join staging-dir
                           (or (and (getf internals :temp-name)
                                    (funcall (getf internals :temp-name) absolute-path))
                               (format nil "~a.tmp" (%basename absolute-path)))))
         (remove (or (getf internals :remove-staging-dir) #'%remove-staging-dir))
         (stream nil)
         (staging-created nil))
    (eikonal.harness.util.atomic-write:ensure-directories
     (uiop:ensure-directory-pathname directory) #o777)
    (%throw-if-aborted signal "write")
    (handler-case
        (progn
          (sb-posix:mkdir staging-dir +staging-dir-mode+)
          (setf staging-created t)
          ;; the modes are stated twice on purpose: mkdir and open both mask
          ;; their mode with the umask, and a caller running under a restrictive
          ;; one must still get a private staging directory and temp file
          (sb-posix:chmod staging-dir +staging-dir-mode+)
          (setf stream (%open-exclusive temp-path +staging-file-mode+))
          (unless stream
            (error (make-fs-error
                    (format nil "the temporary file ~a already exists" temp-path)
                    +fs-io-error-code+)))
          (sb-posix:chmod temp-path +staging-file-mode+)
          (write-sequence (%utf8-encode content) stream)
          (sb-posix:fsync (sb-sys:fd-stream-fd stream))
          (when (getf internals :inspect-temp)
            (funcall (getf internals :inspect-temp)
                     (list :staging-dir staging-dir :temp-path temp-path)))
          (when mode (sb-posix:chmod temp-path mode))
          (close stream)
          (setf stream nil)
          (%throw-if-aborted signal "write")
          (%publish-staged-file temp-path absolute-path create-if-absent internals)
          ;; The target is committed; owner-only staging residue cannot turn
          ;; that write into a failure.
          (ignore-errors (funcall remove staging-dir))
          (values))
      (error (condition)
        (let ((failure condition))
          (when stream
            (handler-case (close stream)
              (error (close-error)
                (setf failure
                      (make-fs-error
                       (format nil "write failed (~a) and temp close failed (~a)"
                               condition close-error)
                       +fs-not-found-code+ :cause condition)))))
          (unless staging-created
            (error failure))
          (%remove-staging-dir-or-throw staging-dir failure remove))))))

;;; ---------------------------------------------------------------------------
;;; Editing
;;; ---------------------------------------------------------------------------

(defun normalize-line-endings (content)
  "CONTENT with every CRLF collapsed to LF.

The canonical in-memory form every edit and diff basis uses.  A lone CR is left
alone, which is what `replaceAll('\\r\\n', '\\n')` does."
  (let ((crlf (format nil "~c~c" #\Return #\Newline)))
    (if (search crlf content)
        (with-output-to-string (out)
          (loop with start = 0
                for position = (search crlf content :start2 start)
                while position
                do (write-string content out :start start :end position)
                   (write-char #\Newline out)
                   (setf start (+ position 2))
                finally (write-string content out :start start)))
        content)))

(defun %detect-line-endings (raw)
  "Whether RAW's leading sample is dominated by CRLF or by lone LF.

Answers :CRLF or :LF.  A tie answers :LF, because the original's comparison is
strictly greater for CRLF."
  (let* ((sample (subseq raw 0 (min (length raw) +line-ending-sample-chars+)))
         (crlf-count (loop with start = 0
                           for position = (search (format nil "~c~c" #\Return #\Newline)
                                                  sample :start2 start)
                           while position
                           do (setf start (+ position 2))
                           count 1))
         (lf-count (- (count #\Newline sample) crlf-count)))
    (if (> crlf-count lf-count) :crlf :lf)))

(defun restore-line-endings (content line-endings)
  "CONTENT in the line-ending style LINE-ENDINGS names, for write-back.

:CRLF re-normalizes first, so an already-CRLF sequence is never doubled into
`\\r\\r\\n`."
  (if (eq line-endings :lf)
      content
      (let ((normalized (normalize-line-endings content)))
        (with-output-to-string (out)
          (loop for character across normalized
                do (if (char= character #\Newline)
                       (write-string (format nil "~c~c" #\Return #\Newline) out)
                       (write-char character out)))))))

(defun %exact-spans (content needle)
  "Every non-overlapping occurrence of NEEDLE in CONTENT, as (START . END) pairs."
  (let ((spans '())
        (start 0))
    (loop for position = (search needle content :start2 start)
          while position
          do (push (cons position (+ position (length needle))) spans)
             (setf start (+ position (length needle))))
    (nreverse spans)))

(defun %ends-with-newline-p (text)
  "Whether TEXT's last character is a newline."
  (and (plusp (length text))
       (char= (char text (1- (length text))) #\Newline)))

(defun %strip-line-indent (line)
  "LINE without its leading spaces and tabs, and without one trailing newline.

The unit the two sides of the indentation-tolerant fallback are compared in."
  (let* ((length (length line))
         (start (loop for index from 0 below length
                      while (member (char line index) '(#\Space #\Tab))
                      finally (return index)))
         (end (if (%ends-with-newline-p line) (1- length) length)))
    (subseq line start end)))

(defun %collapse-line-whitespace (line)
  "LINE without a trailing newline, every run of spaces and tabs collapsed to one.

The unit the whitespace-insensitive fallback compares in: a quote whose lines use
different spacing inside them still lines up with the file's lines."
  (let* ((length (length line))
         (end (if (%ends-with-newline-p line) (1- length) length))
         (words '())
         (start nil))
    (loop for index from 0 below end
          do (if (member (char line index) '(#\Space #\Tab))
                 (when start
                   (push (subseq line start index) words)
                   (setf start nil))
                 (unless start (setf start index))))
    (when start (push (subseq line start end) words))
    (format nil "~{~a~^ ~}" (nreverse words))))

(defun %split-into-lines (text)
  "TEXT's lines as a vector, each keeping its trailing newline.

A TEXT that ends with a newline does not yield a trailing empty line, so a quote
ending in one lines up with the file's lines rather than asking for one more.  A
vector because the matchers walk every line of the whole file."
  (let ((lines (make-array 8 :adjustable t :fill-pointer 0))
        (start 0)
        (length (length text)))
    (loop for position = (position #\Newline text :start start)
          while position
          do (vector-push-extend (subseq text start (1+ position)) lines)
             (setf start (1+ position)))
    (when (< start length)
      (vector-push-extend (subseq text start length) lines))
    lines))

(defun %line-starts (lines)
  "A vector of where each line in the LINES vector begins, plus one past the last."
  (let* ((count (length lines))
         (starts (make-array (1+ count))))
    (loop with start = 0
          for index from 0 below count
          do (setf (aref starts index) start)
             (incf start (length (aref lines index)))
          finally (setf (aref starts count) start))
    starts))

(defun %block-span (starts content-lines index count old-string)
  "The (START . END) span of the COUNT lines at INDEX, ending where OLD-STRING says.

The span covers the file's own lines; the final newline belongs to the block only
when OLD-STRING itself ended with one, so a quote that stops mid-file does not
swallow the next line."
  (cons (aref starts index)
        (- (aref starts (+ index count))
           (if (and (not (%ends-with-newline-p old-string))
                    (%ends-with-newline-p
                     (aref content-lines (+ index (1- count)))))
               1
               0))))

(defun %whole-line-spans (content old-string normalize-line)
  "Every run of whole CONTENT lines NORMALIZE-LINE-equal to OLD-STRING, as spans.

The shared body of the indentation- and the whitespace-insensitive fallbacks: both
compare whole lines through their own NORMALIZE-LINE, and the span answers the
file's *own* lines — including their real text — so the replacement swaps out what
the file holds, not the model's transcription.  A run that is not the whole of
OLD-STRING's lines, or that repeats, is no match."
  (let* ((content-lines (%split-into-lines content))
         (old-lines (%split-into-lines old-string))
         (count (length old-lines))
         (line-count (length content-lines)))
    (if (or (zerop count) (> count line-count))
        '()
        (let* ((needle (map 'vector normalize-line old-lines))
               (normalized (map 'vector normalize-line content-lines))
               (starts (%line-starts content-lines))
               (spans '()))
          (loop for index from 0 to (- line-count count)
                when (loop for offset from 0 below count
                           always (string= (aref needle offset)
                                           (aref normalized (+ index offset))))
                  do (push (%block-span starts content-lines index count old-string)
                           spans))
          (nreverse spans)))))

(defun %indent-insensitive-spans (content old-string)
  "Every run of whole CONTENT lines matching OLD-STRING once leading whitespace is
ignored, as (START . END) pairs in CONTENT.

The fallback APPLY-LITERAL-EDIT takes when the exact search found nothing: a model
that quoted a block with the wrong indentation still lands, because every line
compares equal once its leading spaces and tabs are dropped.

A run that is not the whole of OLD-STRING's lines, or that repeats, is no match:
the exact refusal stands, which is what a blind edit deserves."
  (%whole-line-spans content old-string #'%strip-line-indent))

(defun %whitespace-insensitive-spans (content old-string)
  "Every run of whole CONTENT lines matching OLD-STRING once whitespace is collapsed.

The second fallback: a quote whose lines differ from the file's only in their
spacing — more than the leading indentation the previous level forgives — still
lands, because each line is compared with every run of spaces and tabs read as one
space.  Repeated runs and non-matching lines behave exactly as the level before."
  (%whole-line-spans content old-string #'%collapse-line-whitespace))

(defun %edit-distance (a b)
  "The Levenshtein distance between A and B, or NIL past the work bound.

The bound keeps a multi-kilobyte interior from turning one failed edit into a
quadratic stall; past it the fuzzy level declines rather than guesses."
  (let ((length-a (length a))
        (length-b (length b)))
    (when (> (* (1+ length-a) (1+ length-b)) +fuzzy-max-distance-cells+)
      (return-from %edit-distance nil))
    (let ((previous (make-array (1+ length-b) :element-type 'fixnum))
          (current (make-array (1+ length-b) :element-type 'fixnum)))
      (dotimes (index (1+ length-b)) (setf (aref previous index) index))
      (loop for i from 1 to length-a do
        (setf (aref current 0) i)
        (loop for j from 1 to length-b do
          (setf (aref current j)
                (if (char= (char a (1- i)) (char b (1- j)))
                    (aref previous (1- j))
                    (1+ (min (aref previous j)
                             (aref current (1- j))
                             (aref previous (1- j)))))))
        (rotatef previous current))
      (aref previous length-b))))

(defun %similarity (a b)
  "How alike A and B are: `1 - (edit distance / the longer length)'.

An empty or equal pair is 1; a pair whose distance is past the work bound is 0, so
the fuzzy level declines rather than guesses."
  (let ((longest (max (length a) (length b))))
    (if (zerop longest)
        1
        (let ((distance (%edit-distance a b)))
          (if distance (- 1 (/ distance longest)) 0)))))

(defun %fuzzy-interior-similar-p (needle normalized index count)
  "Whether the interior of the COUNT-line window at INDEX is close to the quote's.

The interior lines are joined into one run of text on each side, so a character
dropped or misspelled anywhere in the middle spends one shared budget instead of a
per-line one."
  (if (< count 3)
      nil
      (let ((quote (format nil "~{~a~^~%~}"
                           (loop for offset from 1 below (1- count)
                                 collect (aref needle offset))))
            (window (format nil "~{~a~^~%~}"
                            (loop for offset from 1 below (1- count)
                                  collect (aref normalized (+ index offset))))))
        (>= (%similarity quote window) +fuzzy-similarity-floor+))))

(defun %anchored-fuzzy-spans (content old-string)
  "Every run of whole CONTENT lines anchored fuzzy matching accepts, as spans.

The fallback APPLY-LITERAL-EDIT takes when the quote is neither exact nor
whitespace-insensitively equal: the first and last lines must still agree with the
quote's (whitespace aside) — that is what pins the location — while the interior
only has to be close (%FUZZY-SIMILARITY-FLOOR).  A quote that dropped or mistyped a
few characters inside an otherwise exact block therefore lands; a quote whose
boundaries are not in the file is refused, because nothing pins it to a place.

At least three lines are required: a two-line quote has no interior, so the fuzzy
level adds nothing over the exact and whitespace levels."
  (let* ((content-lines (%split-into-lines content))
         (old-lines (%split-into-lines old-string))
         (count (length old-lines))
         (line-count (length content-lines)))
    (if (or (< count 3)
            (> count +fuzzy-max-quote-lines+)
            (> (length old-string) +fuzzy-max-quote-chars+)
            (> count line-count))
        '()
        (let* ((needle (map 'vector #'%collapse-line-whitespace old-lines))
               (normalized (map 'vector #'%collapse-line-whitespace content-lines))
               (starts (%line-starts content-lines))
               (examined 0)
               (spans '()))
          (loop for index from 0 to (- line-count count)
                when (and (string= (aref needle 0) (aref normalized index))
                          (string= (aref needle (1- count))
                                   (aref normalized (+ index (1- count)))))
                  do (when (>= examined +fuzzy-max-candidates+)
                       (return))
                     (incf examined)
                     (when (%fuzzy-interior-similar-p needle normalized index count)
                       (push (%block-span starts content-lines index count old-string)
                             spans)))
          (nreverse spans)))))

(defun %first-difference-index (a b)
  "Where A and B first differ, or the shorter length when one is a prefix of the other."
  (let ((limit (min (length a) (length b))))
    (loop for index from 0 below limit
          when (char/= (char a index) (char b index))
            do (return index)
          finally (return limit))))

(defun %clip-around (text index before after)
  "TEXT around INDEX, at most BEFORE characters before and AFTER after it.

An ellipsis marks each side that was cut."
  (let* ((start (max 0 (- index before)))
         (end (min (length text) (+ index after))))
    (concatenate 'string
                 (if (plusp start) "…" "")
                 (subseq text start end)
                 (if (< end (length text)) "…" ""))))

(defun %format-closest-block (content-lines old-lines needle normalized best count)
  "The numbered excerpt and first-difference note for the window at BEST."
  (let* ((difference (loop for offset from 0 below count
                           when (string/= (aref needle offset)
                                          (aref normalized (+ best offset)))
                             return offset))
         (first (or difference 0))
         (first-shown (if (<= count +closest-hint-max-lines+)
                          0
                          (max 0 (- first 2))))
         (last-shown (if (<= count +closest-hint-max-lines+)
                         (1- count)
                         (min (1- count) (+ first 3)))))
    (with-output-to-string (out)
      (format out "the closest text in the file is at lines ~d-~d:~%"
              (+ best first-shown 1) (+ best last-shown 1))
      (loop for offset from first-shown to last-shown
            do (format out "~6d: ~a~%"
                       (+ best offset 1)
                       (%clip-around
                        (%strip-line-indent (aref content-lines (+ best offset)))
                        0 0 +closest-hint-line-width+)))
      (when difference
        (let* ((file-body (%strip-line-indent
                           (aref content-lines (+ best difference))))
               (old-body (%strip-line-indent (aref old-lines difference)))
               (at (%first-difference-index file-body old-body)))
          (format out "the first difference is at line ~d:~%"
                  (+ best difference 1))
          (format out "  the file has   ~a~%"
                  (%clip-around file-body at +closest-hint-before+
                                +closest-hint-after+))
          (format out "  old_string has ~a~%"
                  (%clip-around old-body at +closest-hint-before+
                                +closest-hint-after+)))))))

(defun %closest-block-hint (content old-string)
  "A model-facing note naming the region of CONTENT closest to OLD-STRING, or NIL.

Offered only when a window of the same line count has at least
+CLOSEST-BLOCK-EQUALITY-FLOOR+ of its lines equal to the quote's after whitespace is
collapsed — a quote with nothing like it in the file gets the bare refusal, not a
misleading excerpt.  The excerpt is the file's own lines, numbered, and the first
line whose text differs is quoted from both sides around the first difference."
  (let* ((content-lines (%split-into-lines content))
         (old-lines (%split-into-lines old-string))
         (count (length old-lines))
         (line-count (length content-lines)))
    (when (and (plusp count)
               (<= count line-count)
               (<= count +closest-hint-max-quote-lines+)
               (<= (length old-string) +fuzzy-max-quote-chars+))
      (let* ((needle (map 'vector #'%collapse-line-whitespace old-lines))
             (normalized (map 'vector #'%collapse-line-whitespace content-lines))
             (best nil)
             (best-equal -1))
        (loop for index from 0 to (- line-count count) do
          (let ((equal 0))
            (loop for offset from 0 below count
                  when (string= (aref needle offset)
                                (aref normalized (+ index offset)))
                    do (incf equal))
            (when (> equal best-equal)
              (setf best-equal equal best index))))
        (when (and best
                   (>= (/ best-equal count) +closest-block-equality-floor+))
          (%format-closest-block content-lines old-lines needle normalized
                                 best count))))))

(defun read-for-edit (absolute-path display-path &optional signal)
  "Read and decode ABSOLUTE-PATH for editing.

Refuses a binary sample and invalid UTF-8.  Answers the LF-normalized content
plus the line-ending style detected at read time, so the write-back can restore
what the file had."
  (%throw-if-aborted signal "edit")
  (let ((octets (%read-whole-octets absolute-path)))
    (%throw-if-aborted signal "edit")
    (when (find 0 octets)
      (error (make-fs-error
              (format nil "cannot edit \"~a\": binary file" display-path)
              +fs-not-text-code+)))
    (let ((raw (%decode-utf8 octets "edit" display-path)))
      (list :content (normalize-line-endings raw)
            :line-endings (%detect-line-endings raw)))))

(defun read-text-for-diff (absolute-path max-bytes &optional signal)
  "The LF-normalized text of ABSOLUTE-PATH as a best-effort diff basis, or NIL.

NIL is the answer for a file that is absent, unreadable, not a regular file, at
or above MAX-BYTES, binary, not valid UTF-8, or a different size than the
descriptor reported — every one of which costs only the optional basis, because a
committed write must not fail for a presentation-only pre-read.  Cancellation is
the caller's intent and still propagates.

The bound is enforced on the opened descriptor rather than a prior path stat, so
a file replaced or resized since the caller's preflight cannot make this read
more than MAX-BYTES."
  (%throw-if-aborted signal "read")
  (handler-case
      (let ((stream (open absolute-path :direction :input
                                        :element-type '(unsigned-byte 8)
                                        :if-does-not-exist nil)))
        (unless stream (return-from read-text-for-diff nil))
        (unwind-protect
             (let ((opened-size nil))
               (%throw-if-aborted signal "read")
               (let ((stats (sb-posix:fstat (sb-sys:fd-stream-fd stream))))
                 (%throw-if-aborted signal "read")
                 (unless (sb-posix:s-isreg (sb-posix:stat-mode stats))
                   (return-from read-text-for-diff nil))
                 (when (>= (sb-posix:stat-size stats) max-bytes)
                   (return-from read-text-for-diff nil))
                 (setf opened-size (sb-posix:stat-size stats)))
               ;; One byte past the reported size detects growth without
               ;; retaining a per-read backing buffer.
               (let* ((buffer (make-array (1+ opened-size)
                                          :element-type '(unsigned-byte 8)))
                      (total 0))
                 (loop while (< total (length buffer))
                       do (%throw-if-aborted signal "read")
                          (let ((count (read-sequence
                                        buffer stream
                                        :start total
                                        :end (min (length buffer)
                                                  (+ total +diff-basis-read-chunk-bytes+)))))
                            (when (= count total) (return))
                            (setf total count)))
                 (%throw-if-aborted signal "read")
                 (when (/= total opened-size) (return-from read-text-for-diff nil))
                 (let ((basis (subseq buffer 0 total)))
                   (when (find 0 basis) (return-from read-text-for-diff nil))
                   (when (%valid-utf8-p basis)
                     (normalize-line-endings
                      (sb-ext:octets-to-string basis :external-format :utf-8))))))
          (close stream)))
    ;; A descriptor-phase errno — deleted or made unreadable after the caller's
    ;; preflight, or a faulted read — costs only the optional basis.
    (sb-posix:syscall-error () nil)
    (file-error () nil)))

(defun %replace-spans (content spans new)
  "CONTENT with each (START . END) in SPANS replaced by NEW."
  (if (null spans)
      content
      (with-output-to-string (out)
        (let ((cursor 0))
          (dolist (span spans)
            (write-string content out :start cursor :end (car span))
            (write-string new out)
            (setf cursor (cdr span)))
          (write-string content out :start cursor)))))

(defun apply-literal-edit (content old-string new-string replace-all display-path)
  "Replace literal text in CONTENT, answering the new content and the count.

An exact occurrence of OLD-STRING is taken first.  When the exact search finds none,
three progressively looser levels are tried: whole lines matching once each line's
leading whitespace is ignored (see %INDENT-INSENSITIVE-SPANS), whole lines matching
once every run of whitespace is collapsed (%WHITESPACE-INSENSITIVE-SPANS), and an
anchored near match whose first and last lines agree while its interior is close
(%ANCHORED-FUZZY-SPANS).  Every level replaces the file's *own* text, so the edit
lands where the file says, not where the transcription says.  An edit that matches
no level is refused — with the closest region named, so the next quote can be copied
from it — as is a quote that matches more than once without REPLACE-ALL.

An empty or missing OLD-STRING signals FS_EDIT_NOT_FOUND, and an unresolved
multiple match signals FS_AMBIGUOUS_EDIT.  Both OLD-STRING and NEW-STRING are
LF-normalized first, so an edit written with CRLF still matches the LF-normalized
content it was read from."
  (let ((old-norm (normalize-line-endings old-string)))
    (when (zerop (length old-norm))
      (error (make-fs-error "old_string must be a non-empty string"
                            +fs-edit-not-found-code+)))
    (let* ((new-norm (normalize-line-endings new-string))
           (spans (or (%exact-spans content old-norm)
                      (%indent-insensitive-spans content old-norm)
                      (%whitespace-insensitive-spans content old-norm)
                      (%anchored-fuzzy-spans content old-norm)))
           (replacements (length spans)))
      (when (zerop replacements)
        (error (make-fs-error
                (format nil "old_string was not found in \"~a\"~@[~%~a~]"
                        display-path
                        (%closest-block-hint content old-norm))
                +fs-edit-not-found-code+)))
      (when (and (not replace-all) (> replacements 1))
        (error (make-fs-error
                (format nil "old_string matched ~d times in \"~a\"; provide a more specific old_string or set replace_all to true"
                        replacements display-path)
                +fs-ambiguous-edit-code+)))
      (list :content (%replace-spans content spans new-norm)
            :replacements replacements))))
