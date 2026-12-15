;;;; format.lisp --- on-disk format helpers for the JSONL backend
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/format.ts.
;;;;
;;;; Path sanitization (a session id is an unvalidated branded string, so it MUST
;;;; be encoded before use in a path), the per-project/per-session directory
;;;; layout, header-line (de)serialization, event-line serialization, and the
;;;; incremental log scanner that yields the preserved event prefix and the byte
;;;; offset safe to append at.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The physical encoding is selected by a compression token
;;;;     `logSuffix', `generationLogFilename', and the directory builders stay
;;;;     parameterized by the compression token exactly as upstream spells them —
;;;;     `:zstd' yields `.jsonl.zstd', `:none' yields `.jsonl'.  The Zstandard
;;;;     frame machinery itself lives in `zstd.lisp'; this file only decides
;;;;     whether the configured token is runnable here, in
;;;;     ASSERT-SUPPORTED-JSONL-COMPRESSION, and knows the shape of an
;;;;     independently decodable header frame, in %ASSERT-ZSTD-HEADER-FRAME.
;;;;   A log buffer is an octet vector, and offsets are true byte offsets
;;;;     `format.ts' works on Node `Buffer's and measures `committedBytes' in
;;;;     bytes; `scanLog' and the scanner take `(simple-array (unsigned-byte 8))'
;;;;     and measure in bytes too, so a torn multi-byte UTF-8 sequence at a
;;;;     chunk boundary is retained rather than decoded.  Only complete records
;;;;     are decoded to text.
;;;;   A parsed row is interned into this port's keyword vocabulary
;;;;     `JSON.parse' answers string-keyed objects and TypeScript reads them by
;;;;     string; this port's codecs read member names with `getf' as keywords and
;;;;     switch on discriminant values with `EQ'.  The one place a durable log is
;;;;     mapped from JSON to plists is the persistence plugin, so the scanner
;;;;     interns every parsed object member name as a keyword and, for the member
;;;;     names in +DISCRIMINANT-KEYS+, the string value too (an event type, a
;;;;     block type, a `kind', and so on).  This is the identity the writer emits
;;;;     back, since `json-stringify' spells a keyword as the downcased symbol
;;;;     name; the port never reads a released camelCase log, only ones this build
;;;;     wrote.
;;;;   `-0' cannot be a separate refusal
;;;;     `Object.is(value, -0)' exists because `JSON.stringify(-0)' writes `0'.
;;;;     A Common Lisp reader has no `-0' integer literal (`-0' reads as `0'), so
;;;;     the case cannot arise; `json-parse' reads the text `-0' as the float
;;;;     `-0.0d0', which `INTEGERP' already refuses.
;;;;   A bare Error is a condition
;;;;     The untagged throws become the classes of `errors.lisp'; the seam's
;;;;     SESSION-FORMAT-UNSUPPORTED-ERROR is reused where upstream throws it, and
;;;;     a `Number.isSafeInteger' refusal stays SESSION-FORMAT-COUNT's own
;;;;     SESSION-FORMAT-ERROR.
;;;;   `String(id)' renders an absent id as the original renders `undefined'
;;;;     See REFUSE-FOREIGN-FORMAT-VERSION.
;;;;   `absolute-path-p' replaces `node:path.isAbsolute'
;;;;     The same leading-separator test EIKONAL.HARNESS.SESSION.SESSION-FORMAT-V1-TO-V2 uses.

(in-package #:eikonal.harness.native.session-persistence-jsonl)

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer a JavaScript reader represents exactly.")

(defconstant +newline-byte+ 10
  "The one byte that terminates a JSONL record.")

;;; ---------------------------------------------------------------------------
;;; Small private helpers
;;; ---------------------------------------------------------------------------

(defun %strip-trailing-slashes (path)
  "PATH without trailing slashes, except that a root keeps its one slash."
  (eikonal.harness.util.workspace-path:strip-trailing-slashes path))

(defun %join-path (directory name)
  "NAME appended to DIRECTORY as one path segment."
  (concatenate 'string (%strip-trailing-slashes directory) "/" name))

(defun %member-present-p (record key)
  "Whether RECORD, a plist, carries KEY at all, whether or not its value is NIL.

NIL is JSON false here, so an indexed read cannot tell a present-and-false member
from an absent one; this is the walk the whole module relies on."
  (loop for tail on record by #'cddr
        thereis (eq (car tail) key)))

(defun %array-p (value)
  "Whether VALUE is a JSON array here, which is a general vector."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %safe-non-negative-integer-p (value)
  "Whether VALUE is an integer in `[0, 2^53-1]'."
  (and (integerp value) (<= 0 value +max-safe-integer+)))

(defun %condition-text (condition)
  "CONDITION rendered as the detail a refusal carries.

A condition's report is its message; the render is guarded because a report can
itself signal and must not replace the failure it describes."
  (handler-case (princ-to-string condition)
    (error () (format nil "~s" condition))))

(defun %utf8 (octets)
  "OCTETS decoded as UTF-8 text."
  (sb-ext:octets-to-string octets :external-format :utf-8))

(alexandria:define-constant +discriminant-keys+ '(:type :kind :mode :operation :phase :rating :block-type :role
    :surface-op :form :origin :op :reason :state :delivery :status :target)
  :test #'equalp
  :documentation "The member names whose string values this reader interns as keywords.

Upstream every discriminant is a string and TypeScript switches on it; this port
spells a closed vocabulary with keywords, and `EIKONAL.HARNESS.CORE.SESSION' and `EIKONAL.HARNESS.LLM.LLM'
read these members' values with `EQ' (an event type, a content-block type, a
stream-chunk type, a `kind', a `mode', an `operation', a `phase', a `rating', a
`role', a `surface-op', a `form', a `reason', a `state', a `delivery', a
`status', an inbox splice `target', and a replacement's `op'), so the durable reader
must intern them.  A
non-string value under one of these members is left alone — a `:status' may be a
provider's HTTP code — and a member this set does not name stays the string the
log spells, which is where a plugin name, a provider, a model, an id, and a text
belong.")

(defun %member-key (key)
  "KEY as this port's plist key: a keyword."
  (if (symbolp key) key (intern (string-upcase key) :keyword)))

(defun %intern-json (value)
  "VALUE with member names interned as keywords, recursively.

An object is a plist keyed by strings here (EIKONAL.HARNESS.UTIL.JSON's reader) and an array a
general vector; a string is a vector too and is left alone.  A member named by
+DISCRIMINANT-KEYS+ gets its string value interned too, so a value the vocabulary
switches on is a keyword like its key."
  (cond ((eq value +empty-object+) +empty-object+)
        ((consp value)
         (loop for (raw-key item) on value by #'cddr
               for key = (%member-key raw-key)
               collect key
               collect (let ((walked (%intern-json item)))
                         (if (and (stringp walked)
                                  (member key +discriminant-keys+ :test #'eq))
                             (intern (string-upcase walked) :keyword)
                             walked))))
        ((%array-p value)
         (let ((out (make-array (length value))))
           (dotimes (index (length value) out)
             (setf (aref out index) (%intern-json (aref value index))))))
        (t value)))

(defun %concat-octets (pieces)
  "The octet vectors PIECES concatenated into one fresh vector."
  (let* ((total (loop for piece in pieces sum (length piece)))
         (out (make-array total :element-type '(unsigned-byte 8)))
         (position 0))
    (dolist (piece pieces out)
      (replace out piece :start1 position)
      (incf position (length piece)))))

(defun %slice-vector (vector start length)
  "LENGTH elements of VECTOR from START, or fewer at the end."
  (let* ((size (length vector))
         (begin (min start size))
         (end (min (+ begin length) size)))
    (subseq vector begin end)))

;;; ---------------------------------------------------------------------------
;;; Filenames and the physical encoding
;;; ---------------------------------------------------------------------------

(defun %compression-suffix (compression)
  "The artifact suffix one physical encoding adds, `.zstd' or empty."
  (if (eq compression :zstd) ".zstd" ""))

(defun log-suffix (compression)
  "The artifact suffix for one physical encoding.

`.jsonl.zstd' for Zstandard, `.jsonl' for plaintext."
  (concatenate 'string ".jsonl" (%compression-suffix compression)))

(defun generation-log-filename (version compression)
  "The canonical filename for one immutable Session format generation.

Version zero retains the original suffix-only name; every later generation
carries a lowercase numeric `vN' component."
  (concatenate 'string
               (session-format-log-filename version)
               (%compression-suffix compression)))

(defun parse-generation-log-filename (filename compression)
  "Parse one canonical generation filename for the selected physical encoding.

Noncanonical, temporary, uppercase, leading-zero, and version-zero-tagged names
do not identify committed generations.  Answers the version, or NIL."
  (let ((suffix (%compression-suffix compression))
        (length (length filename)))
    (unless (and (>= length (length suffix))
                 (string= suffix filename :start2 (- length (length suffix))))
      (return-from parse-generation-log-filename nil))
    (parse-session-format-log-filename (subseq filename 0 (- length (length suffix))))))

(defun assert-supported-jsonl-compression (compression)
  "Refuse a physical encoding this build cannot run here.

`:none' is always accepted.  `:zstd' is implemented over an in-process libzstd
binding (`zstd.lisp'), so it is accepted when that library loaded and refused with
code `:zstd-unsupported' — carrying the recorded load failure — when it did not.
Any other token names no physical encoding at all and is refused without a reason.
The plugin calls this at load, so a deployment that cannot run its configured
encoding fails loudly rather than silently writing a format nothing can read back."
  (cond
    ((eq compression :none) compression)
    ((eq compression :zstd)
     (unless (zstd-available-p)
       (error 'zstd-unsupported-error :value :zstd :reason *zstd-load-error*))
     compression)
    (t (error 'zstd-unsupported-error :value compression))))

;;; ---------------------------------------------------------------------------
;;; The physical header line
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +header-required-keys+ '(:type :version :id :created-at :is-seeded :delegation-depth)
  :test #'equalp
  :documentation "The physical header members a stored log must state.")

(alexandria:define-constant +header-optional-keys+ '(:cwd :parent-session :origin :agent-preset)
  :test #'equalp
  :documentation "The physical header members a stored log may state.")

(defun %retired-policy-field-p (key)
  "Whether KEY names one retired policy baseline field.

Both spellings are matched — this port's downcased kebab key and the released
log's camelCase — because the original checks the exact member names
`sandboxMode' and `approvalPolicy' and this port spells a wire key as the
downcased symbol name."
  (when (symbolp key)
    (let ((name (string-downcase (remove #\- (symbol-name key)))))
      (or (string= name "sandboxmode") (string= name "approvalpolicy")))))

(defun assert-no-retired-header-fields (value)
  "Refuse policy fields that never belong to a released Session header.

A non-object is left alone, which is what the original's
`typeof value !== \"object\"' guard does."
  (when (or (consp value) (eq value +empty-object+))
    (loop for (key) on value by #'cddr
          when (%retired-policy-field-p key)
            do (error 'retired-header-field-error)))
  (values))

(defun to-header-line (header &optional (inherited-event-count nil inherited-event-count-p))
  "Build the header line object from a logical HEADER.

INHERITED-EVENT-COUNT is the exact inherited prefix length; required for a seeded
header and omitted only for an unseeded header.  The answer is the
`type: session'-tagged physical line object, absent optional fields omitted."
  (let ((seeded (eq (getf header :is-seeded) t)))
    (when (and seeded (not inherited-event-count-p))
      (error 'header-line-cut-error :seeded t))
    (let ((cut (session-log-offset (if inherited-event-count-p
                                       (or inherited-event-count 0)
                                       0))))
      (when (and (not seeded) (not (eql cut 0)))
        (error 'header-line-cut-error :seeded nil :cut cut))
      (let ((full (copy-list header)))
        (unless (%member-present-p full :delegation-depth)
          (setf (getf full :delegation-depth) 0))
        ;; Redact at the encoding seam, not on the logical header or the
        ;; in-memory event: a persisted line loses a credential while the
        ;; caller's event stays exactly as it was appended.  The identity
        ;; fields are skipped so redacting a header cannot change the session
        ;; it names; a credential belongs in an event's content, not its id.
        (redact-json-value
         (session-format-catalog-encode-current-header
          +session-format-catalog+ full cut)
         :skip-keys '(:type :version :id :created-at :is-seeded
                      :delegation-depth :parent-session))))))

(defun %from-header-line (line)
  "Translate one current physical header into logical metadata and its cut."
  (let ((meta (list :version +session-format-version+
                    :id (getf line :id)
                    :created-at (getf line :created-at))))
    (when (%member-present-p line :cwd)
      (setf (getf meta :cwd) (getf line :cwd)))
    (when (%member-present-p line :parent-session)
      (setf (getf meta :parent-session) (getf line :parent-session)))
    (setf (getf meta :is-seeded) (getf line :is-seeded))
    (when (%member-present-p line :origin)
      (setf (getf meta :origin) (getf line :origin)))
    (setf (getf meta :delegation-depth) (getf line :delegation-depth))
    (when (%member-present-p line :agent-preset)
      (setf (getf meta :agent-preset) (getf line :agent-preset)))
    (list :meta meta :inherited-event-count 0)))

(defun %header-boolean-p (value)
  "Whether VALUE is a stated JSON boolean, T or NIL."
  (or (eq value t) (null value)))

(defun %is-header-line (value)
  "Whether VALUE is a well-formed physical session header."
  (and (consp value)
       (loop for key in +header-required-keys+
             always (%member-present-p value key))
       (loop for (key) on value by #'cddr
             always (or (member key +header-required-keys+ :test #'eq)
                        (member key +header-optional-keys+ :test #'eq)))
       (eq (getf value :type) :session)
       (integerp (getf value :version))
       (stringp (getf value :id))
       (%safe-non-negative-integer-p (getf value :created-at))
       (%safe-non-negative-integer-p (getf value :delegation-depth))
       (and (%member-present-p value :is-seeded)
            (%header-boolean-p (getf value :is-seeded)))
       (let ((cwd (getf value :cwd)))
         (or (not (%member-present-p value :cwd))
             (and (stringp cwd) (absolute-path-p cwd))))
       (or (not (%member-present-p value :parent-session))
           (stringp (getf value :parent-session)))
       (or (not (%member-present-p value :origin))
           (eq (getf value :origin) :subagent))
       (or (not (%member-present-p value :agent-preset))
           (stringp (getf value :agent-preset)))))

(defun %assert-zstd-header-frame (plaintext)
  "Require an independently decoded first frame to hold exactly one header line.

PLAINTEXT is one structurally complete frame's plaintext octets.  The container
keeps the header in its own frame so a header-only reader decompresses just that
one; a frame that is empty, or whose first newline is not its last byte, holds
more (or less) than one header record and is refused with ZSTD-HEADER-FRAME-ERROR.
Answers PLAINTEXT unchanged, which is the header record including its newline."
  (let ((length (length plaintext)))
    (when (or (zerop length)
              (/= (aref plaintext (1- length)) +newline-byte+)
              (not (eql (position +newline-byte+ plaintext) (1- length))))
      (error 'zstd-header-frame-error)))
  plaintext)

;;; ---------------------------------------------------------------------------
;;; Path encoding and the directory layout
;;; ---------------------------------------------------------------------------

(defun %safe-path-character-p (character)
  "Whether CHARACTER may stand literally in one path segment."
  (and (not (char= character #\~))
       (or (char<= #\a character #\z)
           (char<= #\A character #\Z)
           (char<= #\0 character #\9)
           (member character '(#\. #\_ #\-) :test #'char=))))

(defun %escape-character (character)
  "CHARACTER as its `~XXXX' escape, uppercase, at least four hex digits."
  (format nil "~~~4,'0X" (char-code character)))

(defun encode-segment (raw)
  "Encode RAW as a single safe path segment, injectively over its characters.

A session id is an unvalidated string, so this neutralizes `../', absolute paths,
NUL, and separators before any filesystem use.  Safe code points remain literal;
every other, including `~', becomes `~XXXX'.  `.` and `..' are special-cased to
prevent traversal by an otherwise safe whole segment.

One difference from the original: escaping operates on this port's characters
(SBCL's wide characters, effectively code points) rather than on UTF-16 code
units, so an astral character becomes one escape rather than a surrogate pair's
two.  A lone surrogate still escapes distinctly."
  (when (zerop (length raw))
    (error 'empty-path-error :subject "path segment"))
  (cond ((string= raw ".") "~002E")
        ((string= raw "..") "~002E~002E")
        (t (with-output-to-string (out)
             (loop for character across raw
                   do (if (%safe-path-character-p character)
                          (write-char character out)
                          (write-string (%escape-character character) out)))))))

(defun project-key (cwd)
  "Build the readable directory key for a project path.

Filesystem separators and drive separators become `-'; unsafe code points use the
same `~XXXX' escape as session ids.  Separator replacement and truncation are
intentionally lossy, following the common human-navigable convention."
  (when (zerop (length cwd))
    (error 'empty-path-error :subject "project path"))
  (let ((readable (with-output-to-string (out)
                    (let ((separator-run nil))
                      (loop for character across cwd
                            do (cond ((member character '(#\/ #\\ #\:) :test #'char=)
                                      (unless separator-run (write-char #\- out))
                                      (setf separator-run t))
                                     ((%safe-path-character-p character)
                                      (write-char character out)
                                      (setf separator-run nil))
                                     (t (write-string (%escape-character character) out)
                                        (setf separator-run nil))))))))
    (let* ((slug (%strip-leading-dashes readable))
           (bounded (if (zerop (length slug)) "root" slug)))
      (format nil "--~a--" (subseq bounded 0 (min 251 (length bounded)))))))

(defun %strip-leading-dashes (text)
  "TEXT without its leading run of dashes."
  (let ((start 0))
    (loop while (and (< start (length text)) (char= (char text start) #\-)) do (incf start))
    (subseq text start)))

(defun project-dir (root cwd)
  "The configured root's human-navigable project directory.

CWD is the session's project directory; NIL selects `_no-cwd'."
  (if (null cwd)
      (%join-path root "_no-cwd")
      (%join-path root (project-key cwd))))

(defun session-dir (root cwd id)
  "The directory owned by one session beneath its project directory."
  (%join-path (project-dir root cwd) (encode-segment id)))

(defun generation-log-path (root cwd id version compression)
  "Build one immutable Session format generation path."
  (%join-path (session-dir root cwd id) (generation-log-filename version compression)))

(defun log-path (root cwd id compression)
  "Build the current generation's append target path for a Session."
  (generation-log-path root cwd id +session-format-version+ compression))

;;; ---------------------------------------------------------------------------
;;; Event lines
;;; ---------------------------------------------------------------------------
;;; The wire contract is a string per event, and the input is the session
;;; module's EVENT domain type (a typed SESSION-EVENT or the wire plist), which
;;; is why the package imports it.  EVENT-LINES keeps one row per VECTOR element,
;;; so its batch type is a VECTOR, not any sequence.

(declaim
 (ftype (function (event) string) event-line)
 (ftype (function (vector) string) event-lines))

(defun event-line (event)
  "Serialize one current event as one JSONL record without its trailing newline.

Credential-shaped strings and secret environment values are redacted after the
event is encoded and before it is serialized, so the persisted record never
carries them while EVENT, which is encoded into a fresh value, is not mutated.
The pass happens at this one writer seam so no other module needs its own copy
of the credential rules."
  (json-stringify
   (redact-json-value
    (session-format-catalog-encode-current-event +session-format-catalog+ event))))

(defun event-lines (events)
  "Serialize a current event batch as JSONL lines, with no trailing newline.

Every event occupies one row; compact Assistant streams are nested event data."
  (with-output-to-string (out)
    (loop for index from 0 below (length events)
          do (when (plusp index) (write-char #\Newline out))
             (write-string (event-line (aref events index)) out))))

;;; ---------------------------------------------------------------------------
;;; The header record
;;; ---------------------------------------------------------------------------

(defun %header-id-text (id)
  "ID rendered the way the original's `String(id)' renders it.

A string is itself; an absent id is `undefined' upstream and a JSON null is
`null', so both are named rather than printed as the Lisp `NIL'."
  (cond ((stringp id) id)
        ((null id) "undefined")
        ((json-null-p id) "null")
        (t (format nil "~a" id))))

(defun %refuse-foreign-format-version (parsed)
  "Refuse a header carrying a format version this build does not read.

Refused BEFORE the current header shape is validated or any row decoded: a future
format need not satisfy this build's structural checks at all, and its user must
see \"upgrade the harness\", never \"corrupt session log\"."
  (let ((version (getf parsed :version)))
    (unless (or (not (integerp version)) (eql version +session-format-version+))
      (error 'session-format-unsupported-error
             :message (session-format-version-refusal (%header-id-text (getf parsed :id))
                                                      version))))
  (values))

(defun %parse-header-record (record)
  "Parse one complete header record, answering the logical meta and the restore.

The record must be exactly one newline-terminated JSON object."
  (let ((length (length record)))
    (when (or (zerop length)
              (/= (aref record (1- length)) +newline-byte+)
              (/= (position +newline-byte+ record) (1- length)))
      (error 'header-less-log-error))
    (let ((parsed :failed))
      (handler-case
          (setf parsed (%intern-json
                        (json-parse (%utf8 (subseq record 0 (1- length))))))
        (error (condition)
          (error 'session-log-corruption-error
                 :message "corrupt session log: header line is not valid JSON"
                 :cause condition)))
      (unless (json-object-p parsed)
        (error 'session-log-corruption-error
               :message "corrupt session log: first line is not a JSON object"))
      (%refuse-foreign-format-version parsed)
      (assert-no-retired-header-fields parsed)
      (unless (%is-header-line parsed)
        (error 'session-log-corruption-error
               :message "corrupt session log: first line is not a session header"))
      (let ((restore (handler-case
                         (session-format-catalog-create-restore
                          +session-format-catalog+ parsed
                          (list :recovery :strict :validation :transformed))
                       (error (condition)
                         (error 'session-log-corruption-error
                                :message "corrupt session log: first line is not a session header"
                                :cause condition)))))
        (values (getf (%from-header-line parsed) :meta) restore)))))

;;; ---------------------------------------------------------------------------
;;; The scanned log
;;; ---------------------------------------------------------------------------

(defstruct (session-log-scan (:constructor %make-session-log-scan
                              (meta inherited-event-count events committed-bytes issue)))
  "One scanned session log: its header, preserved prefix, and safe append offset.

ISSUE is the first COMMITTED-EVENT-ERROR the scan met, or NIL when the prefix ends
only because the final bytes are torn.  A caller uses it to tell a crash tail
(no complete record was lost) from corruption in the middle of the log (every
complete record after the bad line is being discarded)."
  (meta nil :read-only t)
  (inherited-event-count 0 :read-only t)
  (events #() :read-only t)
  (committed-bytes 0 :read-only t)
  (issue nil :read-only t))

;;; ---------------------------------------------------------------------------
;;; The incremental scanner
;;; ---------------------------------------------------------------------------

(defclass session-log-scanner ()
  ((meta :initarg :meta :reader session-log-scanner-meta)
   ;; The stored generation's version selects the row admission: a v4 record is
   ;; admitted by the native V4 rules, an older one by the frozen v3 rules.
   (version :initarg :version :initform 3 :reader %scanner-version)
   (restore :initarg :restore :reader %scanner-restore)
   (recovery :initarg :recovery :reader %scanner-recovery)
   (event-count :initform 0 :accessor %scanner-event-count)
   (fragments :initform '() :accessor %scanner-fragments)
   (fragment-bytes :initform 0 :accessor %scanner-fragment-bytes)
   (input-bytes :initarg :input-bytes :accessor %scanner-input-bytes)
   (committed-bytes :initarg :committed-bytes :accessor %scanner-committed-bytes)
   (event-line :initform 0 :accessor %scanner-event-line)
   (issue :initform nil :accessor %scanner-issue)
   (finished :initform nil :accessor %scanner-finished-p))
  (:documentation
   "An incremental scanner over the complete JSONL event records after one
independently supplied header record.

Newline search and byte offsets stay on raw octets; only complete records are
decoded to UTF-8.  A fragment crossing writes is copied because a caller may
reuse its chunk's storage afterwards."))

(defmethod print-object ((scanner session-log-scanner) stream)
  (print-unreadable-object (scanner stream :type t)
    (format stream "~a event(s)~@[ (finished)~]"
            (%scanner-event-count scanner)
            (%scanner-finished-p scanner))))

(defun make-session-log-scanner (header-record &optional (recovery :recoverable))
  "Create an event scanner from exactly one newline-terminated header record.

HEADER-RECORD is the complete first JSONL record, including its newline, as an
octet vector."
  (multiple-value-bind (meta restore) (%parse-header-record header-record)
    (make-instance 'session-log-scanner
                   :meta meta
                   :version (getf meta :version)
                   :restore restore
                   :recovery recovery
                   :input-bytes (length header-record)
                   :committed-bytes (length header-record))))

(defun session-log-scanner-checkpoint (scanner)
  "Snapshot progress before appending a recoverable torn-frame prefix.

Answers `(:input-bytes N :committed-bytes N :event-count N)'."
  (list :input-bytes (%scanner-input-bytes scanner)
        :committed-bytes (%scanner-committed-bytes scanner)
        :event-count (session-log-offset (%scanner-event-count scanner))))

(defun session-log-scanner-finish (scanner)
  "Finish scanning, ignoring a final record without a newline as a torn tail.

Answers a SESSION-LOG-SCAN: the header, the contiguous event prefix, and the byte
offset safe to append at."
  (setf (%scanner-finished-p scanner) t)
  ;; The restore's own finish failure is a structural invariant (an end-seed
  ;; marker that disagrees with the header, an unsupported transformation), not a
  ;; recoverable committed-row issue: it is already typed by the format catalog
  ;; and must stay loud here rather than degrade into an empty scan.
  (let ((artifact (session-format-restore-finish (%scanner-restore scanner))))
    (%make-session-log-scan
     (session-log-scanner-meta scanner)
     (session-log-offset (getf artifact :inherited-event-count))
     (getf artifact :events)
     (%scanner-committed-bytes scanner)
     (%scanner-issue scanner))))

(defun %scanner-error (scanner message &optional cause)
  "Retain MESSAGE as the scanner's first/loudest issue, or signal it when strict.

CAUSE is the JSON or admission condition behind MESSAGE, kept on the typed issue
rather than flattened away."
  (let ((issue (make-condition 'committed-event-error :message message :cause cause)))
    (if (eq (%scanner-recovery scanner) :strict)
        (error issue)
        issue)))

(defun %consume-event-line (scanner line end-byte)
  "Decode one complete event row and update the contiguous prefix."
  (incf (%scanner-event-line scanner))
  (let ((decoded :failed)
        (parse-cause nil))
    (handler-case
        (setf decoded (%intern-json (json-parse (%utf8 line))))
      (error (condition) (setf parse-cause condition)))
    (when (eq decoded :failed)
      (let ((issue (%scanner-error
                    scanner
                    (format nil "corrupt session log: unparsable committed event at line ~d"
                            (%scanner-event-line scanner))
                    parse-cause)))
        (unless (eq (%scanner-recovery scanner) :strict)
          (unless (%scanner-issue scanner)
            (setf (%scanner-issue scanner) issue))))
      (return-from %consume-event-line nil))
    ;; Owned structural refusal must precede the recoverable-tail suppression.
    (handler-case
        (if (>= (%scanner-version scanner) 4)
            (assert-v4-row-admission decoded)
            (assert-v3-row-admission decoded))
      (session-format-unsupported-migration-error (condition)
        (error 'session-format-unsupported-error
               :message (session-format-error-message condition))))
    (when (%scanner-issue scanner)
      (when (and (consp decoded) (eq (getf decoded :type) :turn/end))
        (error (%scanner-issue scanner)))
      (return-from %consume-event-line nil))
    (handler-case
        (session-format-restore-decode-row (%scanner-restore scanner) decoded)
      (error (condition)
        (let ((issue (make-condition
                      'committed-event-error
                      :message (format nil "corrupt session log: invalid committed event at line ~d: ~a"
                                       (%scanner-event-line scanner)
                                       (%condition-text condition))
                      :cause condition)))
          (if (eq (%scanner-recovery scanner) :strict)
              (error issue)
              (progn
                (setf (%scanner-issue scanner) issue)
                (when (and (consp decoded) (eq (getf decoded :type) :turn/end))
                  (error issue))
                (return-from %consume-event-line nil))))))
    (incf (%scanner-event-count scanner))
    (setf (%scanner-committed-bytes scanner) end-byte)
    nil))

(defun session-log-scanner-write (scanner chunk)
  "Consume the next raw plaintext chunk, retaining only an incomplete final record.

CHUNK is an octet vector immediately following all previously supplied bytes."
  (when (%scanner-finished-p scanner)
    (error 'scanner-finished-error))
  (let ((chunk-start (%scanner-input-bytes scanner))
        (length (length chunk))
        (line-start 0))
    (incf (%scanner-input-bytes scanner) length)
    (loop for newline = (position +newline-byte+ chunk :start line-start)
          while newline
          do (let ((fragment (subseq chunk line-start newline)))
               (let ((line fragment))
                 (when (%scanner-fragments scanner)
                   (when (plusp (length fragment))
                     (push fragment (%scanner-fragments scanner)))
                   (setf line (%concat-octets (reverse (%scanner-fragments scanner)))
                         (%scanner-fragments scanner) '()
                         (%scanner-fragment-bytes scanner) 0))
                 (%consume-event-line scanner line (1+ (+ chunk-start newline)))))
             (setf line-start (1+ newline)))
    (when (< line-start length)
      (let ((fragment (subseq chunk line-start length)))
        (push fragment (%scanner-fragments scanner))
        (incf (%scanner-fragment-bytes scanner) (length fragment)))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The one-shot wrapper
;;; ---------------------------------------------------------------------------

(defun scan-log (buffer)
  "Parse a complete or torn JSONL buffer into its preserved event prefix.

BUFFER is the raw bytes of the log file, header line first."
  (let ((header-end (position +newline-byte+ buffer)))
    (when (null header-end)
      (error 'header-less-log-error))
    (let ((scanner (make-session-log-scanner (subseq buffer 0 (1+ header-end)))))
      (session-log-scanner-write scanner (subseq buffer (1+ header-end)))
      (session-log-scanner-finish scanner))))

;;; ---------------------------------------------------------------------------
;;; Recovering a torn final Zstandard frame (P4)
;;; ---------------------------------------------------------------------------

(defun recover-torn-zstd-prefix (bytes offset)
  "Decompress the flushed prefix of the torn frame starting at OFFSET.

Answers `(VALUES PLAINTEXT CONDITION)'.  PLAINTEXT is the decoder's prefix, or an
empty octet vector when the frame's header itself was cut.  CONDITION is NIL on a
clean recovery, or a ZSTD-TORN-PREFIX-DEGRADED notification when the decoder
refused: it is SIGNALLED before the empty answer is returned, so a handler-bind
observes the degradation and the caller can record the typed condition beside the
empty prefix.  The read path keeps serving the committed frames either way — the
torn bytes are the interrupted append's, not committed events — but the empty
answer is never silent."
  (handler-case
      (values (decompress-zstd-prefix (subseq bytes offset)) nil)
    (error (cause)
      (let ((condition (make-condition 'zstd-torn-prefix-degraded
                                       :offset offset
                                       :cause cause)))
        (signal condition)
        (values (make-array 0 :element-type '(unsigned-byte 8)) condition)))))
