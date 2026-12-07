;;;; catalog.lisp --- the durable session skill catalog
;;;;
;;;; Port of the catalog half of `packages/skill/tool-skill/src/index.ts': the
;;;; entry list one publication records, the model-facing prose it renders, the
;;;; digest that decides whether a republication is needed, and the backwards
;;;; walk over the log that finds the catalog this session already carries.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The digest is MD5, not SHA-256
;;;;     Node's `node:crypto' offers SHA-256; this port has no SHA-256 and
;;;;     digests with SBCL's MD5 instead, the same substitution
;;;;     EIKONAL.HARNESS.SESSION.SESSION-FORMAT-V2-TO-V3 records.  The digest is an identity
;;;;     device for one catalog's entries and nothing verifies it, so the
;;;;     substitution changes no outcome.
;;;;   Length counts characters, not UTF-16 units
;;;;     The original truncates at `normalized.length', which counts UTF-16 code
;;;;     units, so a description ending in an astral character could be cut
;;;;     between its surrogate halves there.  A Common Lisp string counts
;;;;     characters, so the same bound names the same number of characters and
;;;;     never splits one; the rendered prefix can therefore differ by up to one
;;;;     character from the original's for a description carrying astral text.
;;;;   Whitespace is collapsed over the ASCII set
;;;;     The original's `/\s+/' also covers the Unicode spaces; cl-ppcre's `\s'
;;;;     without UTF mode covers the ASCII ones, so a description separated by a
;;;;     non-breaking space keeps that character here.
;;;;   The source and its entries are read in this port's own spelling
;;;;     The original reads `source.entries[i].name' structurally, so any writer
;;;;     that spelled the keys the same way is understood.  The port reads the
;;;;     keyword keys it mints; a record spelled otherwise is treated exactly as
;;;;     a malformed one is — as not this plugin's catalog.  The posture and the
;;;;     test that reaches it are the same; only the vocabulary is narrower.

(in-package #:eikonal.harness.native.tool-skill)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-catalog-description-max-length+ 500
  :test #'equalp
  :documentation "How long a normalized description may be before the catalog truncates it.")

(alexandria:define-constant +whitespace+ (list #\Space #\Tab #\Newline #\Return #\Page (code-char 11))
  :test #'equalp
  :documentation "Every character `string-trim' strips from a normalized description.")

(alexandria:define-constant +skill-gesture+ "(?:^|\\s)/([a-z0-9]+(?:-[a-z0-9]+)*)(?=\\s|$)"
  :test #'equalp
  :documentation "A whitespace-bounded `/name' token anywhere in the text, its name in group 1.

The same word-boundary shape the transcript chip decoration uses, so a gesture
reads as one wherever it sits in the sentence.  A second `/' or any
non-boundary character breaks the match, which keeps file paths (`/usr/bin') and
fractions (`5/8') out.")

;;; ---------------------------------------------------------------------------
;;; Entries and the prose rendered from them
;;; ---------------------------------------------------------------------------

(defun catalog-description (value max-length)
  "VALUE normalized to one line and truncated to MAX-LENGTH characters.

The published entry and the rendered line both come from this, so what a
non-model consumer records is exactly what the model was shown."
  (let ((normalized (string-trim +whitespace+
                                 (cl-ppcre:regex-replace-all "\\s+" value " "))))
    (if (<= (length normalized) max-length)
        normalized
        (concatenate 'string (subseq normalized 0 (- max-length 3)) "..."))))

(defun catalog-source-entries (skills max-length)
  "SKILLS projected to the entry list one publication records.

One plist per skill, in catalog order, carrying the name and the normalized
description — the durable half of the message, which a consumer reads instead of
re-parsing the model-facing block."
  (map 'vector
       (lambda (skill)
         (list :name (skill-summary-name skill)
               :description (catalog-description (skill-summary-description skill)
                                                 max-length)))
       skills))

(defun render-catalog-entries (entries)
  "ENTRIES as the model-facing catalog lines, in order.

The pseudo-XML escaping belongs to this frame, not to the published fact, so it
is applied here and never stored.  Names are grammar-validated and carry no
escapable character."
  (loop for entry across entries
        collect (format nil "- `~a`: ~a"
                        (getf entry :name)
                        (escape-text (getf entry :description)))))

(defun %catalog-message (text entries &key update)
  "One catalog message carrying TEXT and recording ENTRIES as its source."
  (create-user-message
   (vector (list :type :text :text text))
   (append (list :kind :skill-catalog :form :catalog)
           (when update (list :update t))
           (list :entries entries))))

(defun render-catalog-message (entries)
  "The session's first catalog message for ENTRIES."
  (%catalog-message
   (format nil "~{~a~^~%~}"
           (append (list "<system-reminder>"
                         "A skill is a reusable set of task-specific instructions. The following skills are available in this session:"
                         ""
                         "<available_skills>")
                   (render-catalog-entries entries)
                   (list "</available_skills>"
                         ""
                         "If the user names a skill, or the task clearly matches a skill's description, call the `skill` tool with the exact skill name before taking task actions. Load all applicable skills, then follow their full instructions. This catalog contains summaries only; do not infer or follow a skill's instructions until it has been loaded."
                         "A user may also invoke a skill directly; its <skill_content> block then appears in this conversation. Follow it, and do not call the `skill` tool again for that skill."
                         "</system-reminder>")))
   entries))

(defun render-catalog-update (entries)
  "The replacement catalog message for ENTRIES.

The closing paragraph is chosen by whether anything is left: a replacement that
empties the catalog has to say so, because a model holding an earlier list would
otherwise keep reaching for names the session no longer answers."
  (%catalog-message
   (format nil "~{~a~^~%~}"
           (append (list "<system-reminder>"
                         "The available skill catalog changed. This complete catalog replaces every earlier available-skills list in this session:"
                         ""
                         "<available_skills>")
                   (render-catalog-entries entries)
                   (list "</available_skills>"
                         ""
                         (if (zerop (length entries))
                             "No skills are currently available through the `skill` tool. Do not use names from earlier skill catalogs."
                             "Use only names in this replacement catalog. If the user names a listed skill, or the task clearly matches its description, call the `skill` tool with the exact name before acting.")
                         ;; The empty catalog states its own second sentence: there is
                         ;; no replacement catalog to point at, so the original asks the
                         ;; model not to invoke the skill at all rather than not to
                         ;; invoke it "again" from this list.
                         (if (zerop (length entries))
                             "A user may still invoke a skill directly; its <skill_content> block then appears in this conversation. Follow it, and do not call the `skill` tool for it."
                             "A user may also invoke a skill directly; its <skill_content> block then appears in this conversation. Follow it, and do not call the `skill` tool again for that skill.")
                         "</system-reminder>")))
   entries
   :update t))

;;; ---------------------------------------------------------------------------
;;; Catalog identity
;;; ---------------------------------------------------------------------------

(defun digest-catalog-entries (entries)
  "ENTRIES' identity, as a hexadecimal digest.

Taken over the durable entry list rather than the rendered prose: the entries
are what changes, and the surrounding `<system-reminder>' framing is written for
the model and must not decide whether a republish is needed.  Each entry is
written as a JSON pair rather than joined by a separator, because every
separator is itself a legal description character and only quoting makes the
boundary exact."
  (let ((canonical (format nil "~{~a~^~%~}"
                           (loop for entry across entries
                                 collect (json-stringify
                                          (vector (getf entry :name)
                                                  (getf entry :description)))))))
    (let ((digest (sb-md5:md5sum-sequence
                   (sb-ext:string-to-octets canonical :external-format :utf-8))))
      (with-output-to-string (out)
        (loop for byte across digest do (format out "~2,'0x" byte))))))

;;; ---------------------------------------------------------------------------
;;; Reading a record back
;;; ---------------------------------------------------------------------------

(defun read-catalog-entries (source)
  "SOURCE's entries, or NIL when the record is not a usable catalog.

A session's history may carry a resumed, forked, or externally written seed, and
seed validation only guarantees a source object with a non-empty kind; no
per-kind field is checked there.  An unreadable record is therefore treated as
`not this plugin's catalog' rather than raising inside the step listener, which
would fail every subsequent turn of that session."
  (let ((entries (getf source :entries)))
    (when (and (vectorp entries) (not (stringp entries)))
      (let ((readable '()))
        (loop for entry across entries
              do (let ((name (and (consp entry) (getf entry :name)))
                       (description (and (consp entry) (getf entry :description))))
                   (unless (and (stringp name)
                                (plusp (length name))
                                (stringp description))
                     (return-from read-catalog-entries nil))
                   (push (list :name name :description description) readable)))
        (coerce (nreverse readable) 'vector)))))

(defun %catalog-message-in (messages)
  "The first claimed message carrying a readable catalog, or NIL.

Answers (VALUES MESSAGE ENTRIES); the message travels with its entries because
the caller both compares those entries and addresses the message by identity."
  (loop for index from 0 below (length messages)
        do (let ((message (aref messages index)))
             (when (eq (message-source-kind (message-source message)) :skill-catalog)
               (let ((entries (read-catalog-entries (message-source message))))
                 (when entries
                   (return (values message entries))))))))

;;; ---------------------------------------------------------------------------
;;; The catalog this session already carries
;;; ---------------------------------------------------------------------------

(defun %catalog-history (agent)
  "What AGENT's session already published, as (:VISIBLE-DIGEST :PUBLISHED).

The walk goes backwards over the log so the newest visible catalog wins; a
catalog that is present but no longer on the surface is reported only as
`published', which is what makes the next publication an update rather than a
first announcement."
  (let* ((session (agent-session agent))
         (visible (make-hash-table :test 'eql))
         (published nil)
         (visible-digest nil))
    (loop for seq across (surface-manager-nodes (session-surface session))
          do (setf (gethash seq visible) t))
    (loop for index from (1- (session-next-seq session)) downto 0
          while (null visible-digest)
          do (let ((event (session-at session (session-seq index) :decode t)))
               (unless event
                 (error 'catalog-seq-error :seq index))
               ;; An event of another type, or a catalog record this build cannot
               ;; read, is passed over rather than treated as the end of the
               ;; walk: the publication may be further back still.
               (when (eq (event-type event) :user/message)
                 (let* ((source (message-source (event-message event)))
                        (entries (and (eq (getf source :kind) :skill-catalog)
                                      (read-catalog-entries source))))
                   (when entries
                     (setf published t)
                     (when (gethash (event-seq event) visible)
                       (setf visible-digest (digest-catalog-entries entries))))))))
    (list :visible-digest visible-digest :published published)))

;;; ---------------------------------------------------------------------------
;;; The `/name' invocation gesture
;;; ---------------------------------------------------------------------------

(defun invoked-skill-names (messages)
  "The `/name' gesture tokens claimed by MESSAGES, deduplicated in first-seen order.

Only direct user input is scanned — external text cannot forge the gesture — and
every text block of such a message counts.  The names are unvalidated against
the registry: the grammar the gesture matches is the public one, and whether a
name addresses anything is the registry's answer to give."
  (let ((names '()))
    (loop for index from 0 below (length messages)
          do (let ((message (aref messages index)))
               (when (eq (message-source-kind (message-source message)) :user)
                 (loop for block across (message-content message)
                       do (when (eq (getf block :type) :text)
                            (cl-ppcre:do-register-groups (name)
                                (+skill-gesture+ (getf block :text))
                              (unless (member name names :test #'equal)
                                (setf names (append names (list name))))))))))
    names))
