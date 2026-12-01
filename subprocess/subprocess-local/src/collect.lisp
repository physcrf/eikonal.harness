;;;; collect.lisp --- bounded output tails and private spill files
;;;;
;;;; Port of `subprocess/subprocess-local/src/output.ts'.
;;;;
;;;; COLLECTOR-PUSH ingests one chunk of a stream, keeping only the last
;;;; MAX-BYTES of it in memory.  On the first overflow a spill file is opened and
;;;; every chunk — including those already collected — is appended there while the
;;;; whole stream stays within the spill cap, so the head of a long output is
;;;; recoverable from the file and the tail from memory.  Errors and final results
;;;; cluster at the end of command output, which is what tail-keep is for.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The retained window is an adjustable vector with a start offset
;;;;     `chunks' is a plain array there.  Dropping the head of a Lisp list is
;;;;     O(1) and dropping its tail is O(n), so a list would make a long stream of
;;;;     small chunks quadratic; a vector with a start offset is O(1) in both
;;;;     directions, and %DROP-CHUNK-HEAD compacts it once the offset has walked
;;;;     far enough to be worth a pass.
;;;;
;;;;   A spill file is an owner-only file opened exclusively, exactly as upstream
;;;;     `openSync(path, "wx", 0o600)' is O_WRONLY|O_CREAT|O_EXCL at mode 0600, and
;;;;     an existing path — a planted symlink included — makes it fail rather than
;;;;     follow.  The name carries the process id, a counter, six random bytes, and
;;;;     the stream label, so it cannot be predicted in a shared temporary
;;;;     directory.
;;;;
;;;;   The private spill directory comes from MKDTEMP
;;;;     `mkdtempSync(join(tmpdir(), "dsh-subprocess-"))' creates a unique 0700
;;;;     directory and answers its name; SB-POSIX:MKDTEMP is the same call with the
;;;;     same mode, so the template spells the six trailing X's rather than the
;;;;     port inventing a random suffix and racing for it.
;;;;
;;;;   The directory is removed by an exit hook rather than an exit listener
;;;;     `process.once("exit", …)' runs after the coverage dump and cannot be
;;;;     observed from a test.  SB-EXT's own exit hooks are the sameslot in this
;;;;     image, reached through SYMBOL-VALUE because the symbol is not exported;
;;;;     see %REGISTER-EXIT-HOOK.
;;;;
;;;;   A failed seal stops advertising the file without dropping it
;;;;     `closeSync' failing in `seal' clears `spillFile' and leaves the descriptor
;;;;     alone.  A delayed writeback fault makes the file unreliable, so a read
;;;;     stops naming it; the in-memory tail keeps working and the file itself is
;;;;     left for the temporary-directory hygiene that removes it.
;;;;
;;;;   `snapshot' and `finalize' are one read
;;;;     Both exist to answer the settled stream: `finalize' as the batch result
;;;;     and `snapshot' as raw bytes plus the pre-truncation total.  A read from
;;;;     zero through SUBPROCESS-OUTPUT-READER-READ-FROM answers the same text, the
;;;;     same truncation fact, and the same spill path, so the two members have no
;;;;     counterpart here.  That read is also why the collector keeps no `dropped'
;;;;     flag: the original's `finalize' answers `truncated: this.dropped', set in
;;;;     the same loop that drops the head, and `:lossy' from zero is exactly
;;;;     `TOTAL' greater than the retained octet count — an inequality the loop
;;;;     makes true strictly on its first drop and that no later push can undo, and
;;;;     which cannot hold when the loop never ran.  The flag would therefore be a
;;;;     second copy of a fact the coordinates already carry.
;;;;
;;;;   The decoder replaces rather than rejects
;;;;     `slice.toString("utf8")' is WHATWG UTF-8 decoding, which substitutes
;;;;     U+FFFD for what it cannot decode; it never throws.  SBCL's decoder
;;;;     substitutes for each offending octet instead of for each maximal invalid
;;;;     subpart, so a malformed multi-octet sequence can yield a different number
;;;;     of replacement characters.  Everything a command actually prints is valid
;;;;     UTF-8 and decodes identically.

(in-package #:eikonal.harness.subprocess.subprocess-local)

(defparameter +utf-8-lossy+
  (list :utf-8 :replacement (code-char #xFFFD))
  "The external format a collected read decodes with.

A list rather than a keyword because the replacement character has to travel with
it; see the file header for how this differs from the original's decoder.")

(alexandria:define-constant +default-spill-prefix+ "dsh-subprocess-"
  :test #'equalp
  :documentation "The temporary-directory name prefix of the per-process private spill directory.")

(alexandria:define-constant +spill-template-suffix+ "XXXXXX"
  :test #'equalp
  :documentation "The placeholder MKDTEMP replaces, which is six characters by definition.")

(defconstant +spill-random-bytes+ 6
  "Random bytes in one spill file's name, which the original draws with
`randomBytes(6)' and renders as twelve hexadecimal characters.")

(defconstant +collect-chunk-compact-threshold+ 64
  "Retained chunks dropped before the chunk vector is compacted in place.

Every drop is then amortized against a pass over at most MAX-BYTES bytes, which
keeps the vector's length proportional to the retained window rather than to the
whole stream.")

(defvar *spill-counter* 0
  "Monotone count of spill files this process has opened, part of every name.")

(defvar *default-spill-dir* nil
  "The lazily created per-process spill directory, or NIL before the first call.

A directory shared by every spawn of this process, which is what the original's
module-level cache is.")

;;; ---------------------------------------------------------------------------
;;; The host exit hook
;;; ---------------------------------------------------------------------------

(defun %register-exit-hook (function)
  "Arrange for FUNCTION to run when this image exits, and answer an unregisterer.

SB-EXT's exit hooks are where `process.once('exit', …)' lands in this image, and
the variable is read through SYMBOL-VALUE because it is internal to SB-EXT: a
compile-time reference would break an image that drops it, and a NIL answer from
here means the hook is simply not registered.  The unregisterer is what the
service's effect returns, so unloading the plugin does not leave a hook behind."
  (let ((symbol (find-symbol "*EXIT-HOOKS*" "SB-EXT")))
    (if (and symbol (boundp symbol))
        (progn
          (push function (symbol-value symbol))
          (lambda ()
            (setf (symbol-value symbol)
                  (remove function (symbol-value symbol) :test #'eq))
            nil))
        nil)))

;;; ---------------------------------------------------------------------------
;;; The private spill directory
;;; ---------------------------------------------------------------------------

(defun %spill-directory-template ()
  "The MKDTEMP template a private spill directory is created from."
  (concatenate 'string (namestring (uiop:temporary-directory))
               +default-spill-prefix+
               +spill-template-suffix+))

(defun private-spill-dir ()
  "The private spill directory, creating it on first use.

Answers a fresh 0700 directory below the operating system's temporary directory,
which is where spilled command output lives when a caller did not name a
directory of its own.  A predictable world-readable path would let another local
user read command output or pre-create a symlink, which is why the name is
random rather than fixed.

An exit hook removes the directory when it holds no completed spill file: a
directory that never spilled is empty and safe to remove, while one holding a
spill file keeps it, because a spill file is retained as a full-output recovery
artifact until an external cleanup reclaims it."
  (or *default-spill-dir*
      (setf *default-spill-dir*
            (let ((dir (sb-posix:mkdtemp (%spill-directory-template))))
              (%register-exit-hook
               (lambda ()
                 (handler-case (sb-posix:rmdir dir)
                   ;; Best effort: ENOENT, ENOTEMPTY, EBUSY, and EPERM must not
                   ;; change the exit status, exactly as the original's empty
                   ;; catch documents.
                   (sb-posix:syscall-error () nil))))
              dir))))

(defun prepare-managed-process-binding (internals)
  "The spill directory a spawn will use, from INTERNALS or the process default.

INTERNALS is a plist and its `:spill-dir' member is the caller's own directory,
which is what a test hands over so nothing lands in the real temporary
directory."
  (or (getf internals :spill-dir) (private-spill-dir)))

;;; ---------------------------------------------------------------------------
;;; The spill file
;;; ---------------------------------------------------------------------------

(defun %hex-string (octets)
  "OCTETS rendered as lowercase hexadecimal, the way `toString('hex')' does."
  (with-output-to-string (out)
    (loop for octet across octets do (format out "~2,'0x" octet))))

(defun %spill-file-name (label)
  "A fresh spill file name for one stream LABEL.

The original joins the directory with `dsh-subprocess-${pid}-${counter}-${hex}-
${label}.log'; the name is built here and joined by its caller."
  (format nil "~a~d-~d-~a-~a.log"
          +default-spill-prefix+
          (sb-posix:getpid)
          (incf *spill-counter*)
          (%hex-string (eikonal.harness.util.crypto:random-octets +spill-random-bytes+))
          label))

(defun %open-spill-file (collector)
  "Create COLLECTOR's spill file and answer (values path stream).

The file is opened exclusively and owner-only, which is what defeats both
spill-path prediction and symlink planting in a shared temporary directory."
  (let ((path (concatenate 'string
                           (output-collector-spill-dir collector) "/"
                           (%spill-file-name (output-collector-label collector)))))
    (values path
            (sb-sys:make-fd-stream
             (sb-posix:open path
                            (logior sb-posix:o-wronly sb-posix:o-creat sb-posix:o-excl)
                            #o600)
             :output t
             :element-type '(unsigned-byte 8)
             :buffering :full
             :name path))))

;;; ---------------------------------------------------------------------------
;;; The collector
;;; ---------------------------------------------------------------------------

(defclass output-collector (subprocess-output-reader)
  ((max-bytes :initarg :max-bytes :reader output-collector-max-bytes)
   (max-spill-bytes :initarg :max-spill-bytes :initform nil
                    :reader output-collector-max-spill-bytes)
   (label :initarg :label :reader output-collector-label)
   (spill-dir :initarg :spill-dir :reader output-collector-spill-dir)
   (chunks :initform (make-array 16 :adjustable t :fill-pointer 0)
           :reader %collector-chunks)
   ;; One lock for the whole mutable state below: the stream's reader thread pushes
   ;; while a background job's read-output reads from the caller's thread.
   (lock :initform (eikonal.harness.threads:make-mutex :name "dsh output collector")
         :reader %collector-lock)
   (chunk-start :initform 0 :accessor %collector-chunk-start)
   (bytes :initform 0 :accessor %collector-bytes)
   (total :initform 0 :accessor %collector-total)
   (spill-stream :initform nil :accessor %collector-spill-stream)
   (spill-file :initform nil :accessor %collector-spill-file)
   (spill-disabled :initform nil :accessor %collector-spill-disabled-p))
  (:documentation
   "One stream's bounded in-memory tail, with an optional private spill file.

MAX-BYTES bounds the retained tail and TOTAL counts every octet ever ingested, so
the two together say where the retained window starts in whole-stream
coordinates.  A spill cap of NIL disables spilling entirely, which is the
diagnostic-tail shape: only the last MAX-BYTES are retained and the head is gone.

Reading is offset-based and non-consuming, so independent readers never consume
one another's output; see SUBPROCESS-OUTPUT-READER-READ-FROM."))

(defmethod initialize-instance :after ((collector output-collector) &key &allow-other-keys)
  (setf (%collector-spill-disabled-p collector)
        (null (output-collector-max-spill-bytes collector))))

(defun %retained-chunks (collector)
  "COLLECTOR's retained chunks, oldest first."
  (let* ((chunks (%collector-chunks collector))
         (start (%collector-chunk-start collector)))
    (loop for index from start below (length chunks) collect (aref chunks index))))

(defun %retained-octets (collector)
  "COLLECTOR's retained tail as one fresh octet vector.

The offset has to advance from the chunk just placed.  A `LOOP' stepping variable
— `for offset = 0 then (+ offset (length chunk))' — is computed after that
iteration's own clauses have advanced CHUNK, so with chunks of unequal length every
chunk after the first landed at the wrong offset; equal-length fixtures hide it,
because then the wrong arithmetic answers the right number."
  (let* ((retained (%retained-chunks collector))
         (size (reduce #'+ retained :key #'length :initial-value 0))
         (out (make-array size :element-type '(unsigned-byte 8)))
         (offset 0))
    (dolist (chunk retained)
      (replace out chunk :start1 offset)
      (incf offset (length chunk)))
    out))

(defun %drop-oldest-chunk (collector)
  "Forget COLLECTOR's oldest retained chunk, whole."
  (let* ((chunks (%collector-chunks collector))
         (head (aref chunks (%collector-chunk-start collector)))
         (start (1+ (%collector-chunk-start collector)))
         (count (- (length chunks) start)))
    (decf (%collector-bytes collector) (length head))
    (cond ((zerop count)
           (setf (fill-pointer chunks) 0)
           (setf (%collector-chunk-start collector) 0))
          ((>= start +collect-chunk-compact-threshold+)
           (loop for index from start below (length chunks)
                 for target from 0
                 do (setf (aref chunks target) (aref chunks index)))
           (setf (fill-pointer chunks) count)
           (setf (%collector-chunk-start collector) 0))
          (t (setf (%collector-chunk-start collector) start)))))

(defun %spill-all (collector chunk)
  "Append CHUNK, and every chunk already retained, to COLLECTOR's spill file.

The file is opened on the first overflow, and the whole retained window is written
to it then, which is what lets the head of a long stream be recovered from the
file.  A stream that grows past the spill cap discards the file instead, because
an incomplete spill is worse than none: it would look like the whole output."
  (let ((cap (output-collector-max-spill-bytes collector)))
    (when (and cap (> (%collector-total collector) cap))
      (%discard-spill collector)
      (return-from %spill-all nil)))
  (unless (%collector-spill-stream collector)
    (multiple-value-bind (path stream) (%open-spill-file collector)
      (setf (%collector-spill-file collector) path
            (%collector-spill-stream collector) stream)
      (dolist (prior (%retained-chunks collector))
        (write-sequence prior stream))))
  (write-sequence chunk (%collector-spill-stream collector)))

(defun %discard-spill (collector)
  "Close and remove COLLECTOR's spill file, and stop spilling for good.

A failed close puts the descriptor back so a later seal can retry it; a failed
unlink leaves at most the spill cap on disk, never an unbounded file."
  (let ((stream (%collector-spill-stream collector))
        (path (%collector-spill-file collector)))
    (setf (%collector-spill-stream collector) nil
          (%collector-spill-file collector) nil
          (%collector-spill-disabled-p collector) t)
    (when stream
      (handler-case (close stream)
        (error () (setf (%collector-spill-stream collector) stream))))
    (when path
      (handler-case (sb-posix:unlink path)
        (sb-posix:syscall-error () nil)))))

(defun %seal-spill (collector)
  "Close COLLECTOR's spill file once its stream has ended.

Idempotent.  A failed close makes the spill unreliable — it may be missing its
tail — so the file stops being advertised while every in-memory read keeps
working."
  (let ((stream (%collector-spill-stream collector)))
    (when stream
      (handler-case (close stream)
        (error () (setf (%collector-spill-file collector) nil)))
      (setf (%collector-spill-stream collector) nil))))

(defun collector-push (collector chunk)
  "Ingest CHUNK, counting it toward the whole-stream total.

On the first overflow of the in-memory cap the spill file is opened and every
chunk from then on is appended there; the in-memory tail then drops whole chunks
from its head, or the head of a single over-cap chunk, until it fits the cap
again.  The retained window is therefore byte-exact at the cap, which is what a
diagnostic tail has to be regardless of how the stream was chunked."
  (eikonal.harness.threads:with-mutex ((%collector-lock collector))
    (incf (%collector-total collector) (length chunk))
    (let ((max-bytes (output-collector-max-bytes collector)))
      (when (and (not (%collector-spill-disabled-p collector))
                 (or (> (+ (%collector-bytes collector) (length chunk)) max-bytes)
                     (%collector-spill-stream collector)))
        (%spill-all collector chunk))
      (vector-push-extend chunk (%collector-chunks collector))
      (incf (%collector-bytes collector) (length chunk))
      (loop while (> (%collector-bytes collector) max-bytes)
            do (let* ((chunks (%collector-chunks collector))
                      (head (aref chunks (%collector-chunk-start collector)))
                      (excess (- (%collector-bytes collector) max-bytes)))
                 (if (<= (length head) excess)
                     (%drop-oldest-chunk collector)
                     (progn
                       ;; Trim the head so the retained window is byte-exact at the
                       ;; cap; a whole-chunk drop would leave it short.
                       (setf (aref chunks (%collector-chunk-start collector))
                             (subseq head excess))
                       (decf (%collector-bytes collector) excess)))))))
  nil)

(defun %decode-collected (octets)
  "OCTETS decoded as UTF-8 with replacement characters for what cannot be decoded."
  (sb-ext:octets-to-string octets :external-format +utf-8-lossy+))

(defmethod subprocess-output-reader-read-from ((collector output-collector)
                                               from-byte)
  "Read what COLLECTOR captured since FROM-BYTE, in whole-stream coordinates.

When FROM-BYTE has slid out of the retained window the read is lossy: it answers
the whole retained tail and the gap is only recoverable from the spill file,
whose path is reported while the file is intact.  The window starts at
TOTAL minus the retained byte count, which is the coordinate the first dropped
chunk moved."
  (eikonal.harness.threads:with-mutex ((%collector-lock collector))
    (let* ((window-start (- (%collector-total collector) (%collector-bytes collector)))
           (retained (%retained-octets collector))
           (lossy (< from-byte window-start))
           (start (if lossy
                      0
                      (min (length retained) (max 0 (- from-byte window-start))))))
      (append (list :text (%decode-collected (subseq retained start))
                    :next-offset (%collector-total collector)
                    :lossy lossy)
              (let ((path (%collector-spill-file collector)))
                (when path (list :spill-path path)))))))
