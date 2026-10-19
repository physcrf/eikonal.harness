;;;; file-layer.lisp --- the settings document as a file layer
;;;;
;;;; The document half of `packages/settings/settings-file/src/index.lisp', moved here as
;;;; part of folding that package into the settings service: the seam's document is a
;;;; JSON object of namespace → section, and a section's keys are configuration keys,
;;;; which every ported schema declares as keywords.
;;;;
;;;; Differences from the original:
;;;;   These are the shapes, not the file
;;;;     Reading, watching, and writing files stay with the service that owns a path; what
;;;;     this file states is how a parsed document becomes the seam's document and how the
;;;;     seam's document is spelled back, which is what a merge into another store needs.
;;;;   The empty section is explicit
;;;;     An empty section is the empty plist, and the writer would spell that as `false';
;;;;     `DOCUMENT-TO-JSON' substitutes `+EMPTY-OBJECT+' so `{}' survives the round trip.

(in-package #:eikonal.harness.settings.settings)

(defun section-from-json (value)
  "VALUE with every object key interned as a keyword, recursively.

A section's keys are configuration keys, which every ported schema declares as
keywords.  The document's own keys are namespace names and are not passed through here,
so they stay the strings a namespace is.  Every atom survives the conversion: JSON null
is the symbol `NULL', false is NIL, and the empty object is `+EMPTY-OBJECT+'."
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
  (loop for (namespace section) on root by #'cddr
        append (list namespace (section-from-json section))))

(defun document-to-json (document)
  "DOCUMENT as the JSON writer spells it.

A section is an object by contract and the empty plist is NIL, so an empty section is
written as `{}' rather than as false."
  (let ((entries (loop for (namespace section) on document by #'cddr
                       append (list namespace (or section +empty-object+)))))
    (if entries entries +empty-object+)))

;;; ---------------------------------------------------------------------------
;;; Reconcile and render
;;; ---------------------------------------------------------------------------

(defun file-layer-reconcile-action (cached-text present disk-text)
  "What a reconcile of DISK-TEXT against CACHED-TEXT does.

Unchanged content — including this provider's own last write — is a no-op; absence
publishes the empty document; anything else is published.  A caller that cannot read or
parse the file signals before calling this, so the write path fails loud rather than
silently overwriting a user's manual edit."
  (cond
    ((and present (equal disk-text cached-text)) (list :action :noop))
    (present (list :action :publish :text disk-text))
    (t (list :action :publish :empty t))))

(defun %document-set (document namespace section)
  "DOCUMENT with NAMESPACE's SECTION in place, other namespaces preserved in order."
  (let ((copy (copy-list document))
        (present nil))
    (loop for (name nil) on copy by #'cddr
          when (equal name namespace) do (setf present t))
    (if present
        (loop for (name value) on copy by #'cddr
              append (list name (if (equal name namespace) section value)))
        (append copy (list namespace section)))))

(defun file-layer-rendered-document (document namespace section)
  "The document a write leaves behind: NS's SECTION replaced, everything else kept.

Preserving the rest is the point: a section belonging to a namespace this process does
not own must never be dropped by a write."
  (document-to-json (%document-set document namespace section)))

(defun create-exclusive-file (filename)
  "Create FILENAME owner-only and empty, answering NIL when it was already there.

OPEN with `:IF-EXISTS NIL' gives exclusivity but takes the umask's mode, and a CHMOD
afterwards is the race the permission decision exists to avoid, so the kernel call
carries the mode from the file's first moment."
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
