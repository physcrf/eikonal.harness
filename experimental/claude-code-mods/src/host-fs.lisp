;;;; host-fs.lisp --- the `fs.*' ops over the filesystem seam
;;;;
;;;; Port of the `fs.*' ops of `createHostOps' in
;;;; `packages/experimental/claude-code-mods/src/host-ops.ts'.  Every path resolves
;;;; through the filesystem seam, so a backend's own rules (a confined base, a
;;;; virtual root) decide what a mod can reach; the session's working directory is
;;;; only the base a relative path starts from.
;;;;
;;;; Differences from the original:
;;;;   The filesystem and the directory source are arguments
;;;;     `ctx.get('fs')'/'ctx.get('workingDirectory')' are resolved once by the
;;;;     caller; here they are the two arguments of HOST-FS-OPS.
;;;;   A link's target is not followed for `fs.stat'
;;;;     The original reports what a symlink points at (`resolve: true') and calls
;;;;     a dangling link `other'.  The port's lstat answers the link itself, and
;;;;     following it would need the target parent a backend may not expose, so a
;;;;     link reports `kind: "link"' with its own size.  FS-LIST reports links the
;;;;     same way.
;;;;   Sizes are measured in the encoding the write produces
;;;;     `Buffer.byteLength(text, "utf8")' is the length of this port's UTF-8
;;;;     encoding of TEXT.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun %fs-text-bytes (text)
  "The number of UTF-8 octets TEXT occupies."
  (length (eikonal.harness.util.crypto:string-to-octets text)))

(defun %fs-kind (type)
  "Claude Code's entry kind for a filesystem TYPE."
  (case type
    (:file "file")
    (:directory "dir")
    (:symlink "link")
    (t "other")))

(defun %fs-entry (entry)
  (list "name" (fs-dir-entry-name entry)
        "kind" (%fs-kind (fs-dir-entry-type entry))
        "size" (or (fs-dir-entry-size entry) 0)
        "isLink" (eq (fs-dir-entry-type entry) :symlink)))

(defun host-fs-ops (filesystem current-directory)
  "The `fs.*' handlers over FILESYSTEM, as a function of the op name.

CURRENT-DIRECTORY is a function of the calling agent answering its working
directory, or NIL when it has none yet."
  (flet ((resolve (path context &optional (op "fs.read"))
           (unless (and path (stringp path) (plusp (length path)))
             (error "$.~a path must be a non-empty string" op))
           (let ((agent (getf (getf context :binding) :agent)))
             (file-system-resolve filesystem path
                                  :cwd (and agent (funcall current-directory agent))
                                  :signal (getf context :signal)))))
    (lambda (op)
      (cond
        ((equal op "fs.read")
         (lambda (input context)
           (let* ((path (json-object-field input "path"))
                  (target (resolve path context "fs.read"))
                  (info (file-system-stat filesystem target (getf context :signal))))
             (let ((size (and info (fs-path-info-size info))))
               (when (and size (> size +fs-max-bytes+))
                 (error "$.fs.read: ~a is larger than ~a bytes" path +fs-max-bytes+)))
             (file-system-read-text filesystem target (getf context :signal)))))
        ((equal op "fs.write")
         (lambda (input context)
           (let ((path (json-object-field input "path"))
                 (text (json-object-field input "text")))
             (unless (stringp text)
               (error "$.fs.write text must be a string"))
             (when (> (%fs-text-bytes text) +fs-max-bytes+)
               (error "$.fs.write: content is larger than ~a bytes" +fs-max-bytes+))
             (file-system-write-text filesystem (resolve path context "fs.write") text
                                     nil (getf context :signal))
             nil)))
        ((equal op "fs.exists")
         (lambda (input context)
           (let ((target (resolve (json-object-field input "path") context "fs.exists")))
             (not (null (file-system-stat filesystem target (getf context :signal)))))))
        ((equal op "fs.list")
         (lambda (input context)
           (let ((target (resolve (json-object-field input "path") context "fs.list")))
             (let ((entries (file-system-list-dir filesystem target (getf context :signal))))
               (coerce (mapcar #'%fs-entry (coerce entries 'list)) 'vector)))))
        ((equal op "fs.stat")
         (lambda (input context)
           (let* ((path (json-object-field input "path"))
                  (agent (getf (getf context :binding) :agent))
                  (info (file-system-lstat filesystem path
                                           :cwd (and agent (funcall current-directory agent))
                                           :signal (getf context :signal))))
             (unless info
               (error "$.fs.stat: ~a does not exist" path))
             (list "kind" (%fs-kind (fs-path-info-type info))
                   "size" (or (fs-path-info-size info) 0)
                   "mtimeMs" 0
                   "isLink" (eq (fs-path-info-type info) :symlink)))))
        (t nil)))))
