;;;; zstd.lisp --- Zstandard frame primitives for the JSONL persistence backend
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/zstd.ts, including the
;;;; pure structural scanner it owns and the two interchangeable frame decoders of
;;;; `zstd-public-decoder.ts' and `zstd-private-decoder.ts'.  The backend owns a
;;;; concatenated-frame container so it can append and recover batches without
;;;; exposing compression mechanics through the persistence seam.
;;;;
;;;; Differences from the original:
;;;;
;;;;   libzstd is called in-process through CFFI rather than through `node:zlib'
;;;;     `node:zlib' wraps the same libzstd, and quicklisp ships no zstd binding,
;;;;     so this module binds the C entry points directly.  A frame this build
;;;;     writes is a libzstd frame and the original reads it unchanged, and vice
;;;;     versa: the container is the format itself, not a substitute.  The library
;;;;     is loaded once at load time and its absence is recorded rather than
;;;;     signalled (`ZSTD-AVAILABLE-P'), so a host without libzstd still loads this
;;;;     system and runs the uncompressed path; a configured `:zstd' is refused at
;;;;     plugin load with the recorded reason (see
;;;;     ASSERT-SUPPORTED-JSONL-COMPRESSION).
;;;;   `win32.ts' is not ported
;;;;     The platform dispatch that chose a Windows implementation is gone; the
;;;;     frame mechanics here are the POSIX ones the rest of the backend uses.
;;;;   There is no asynchrony
;;;;     Every function answers its value.  The `promisify' wrappers, the
;;;;     `performance.now()' yield deadlines, and every `AbortSignal' check are
;;;;     gone; a frame remains one indivisible synchronous decode, which is what
;;;;     the original guarantees even in its streaming decoder.
;;;;   The Node-private decoder optimization has no counterpart
;;;;     `NodePrivateZstdFrameDecoder' reached into a Node stream's private handle
;;;;     to reuse one native context and output chunk across frames, falling back
;;;;     to `PublicZstdFrameDecoder' when that shape was unavailable.  This port
;;;;     always owns one reusable `ZSTD_DCtx', so `MAKE-ZSTD-FRAME-DECODER' has a
;;;;     single implementation and the reach-in probe has nothing to select.
;;;;   A generator is a vector
;;;;     `ZstdFrameDecoder.decode' answers a generator whose buffers stay valid
;;;;     only until the iterator advances.  `ZSTD-FRAME-DECODER-DECODE' answers a
;;;;     vector of fresh plaintext octet vectors instead — a stronger guarantee,
;;;;     since no answer aliases decoder-owned storage.
;;;;   A bare Error is a condition
;;;;     The untagged `throw new Error(...)' sites become the classes of
;;;;     `errors.lisp', so a caller routes on a class and a `code' rather than on
;;;;     the wording.  A `{ cause }' of the original's frame-refusal wrapper is
;;;;     carried in the same slot.

(in-package #:eikonal.harness.session.session-persistence-jsonl)

;;; ---------------------------------------------------------------------------
;;; The in-process libzstd binding
;;; ---------------------------------------------------------------------------

(cffi:define-foreign-library libzstd
  (:unix (:or "libzstd.so.1" "libzstd.so"))
  (t (:default "libzstd")))

(cffi:defcfun ("ZSTD_compressBound" %zstd-compress-bound) :size
  (source-size :size))

(cffi:defcfun ("ZSTD_createCCtx" %zstd-create-cctx) :pointer)

(cffi:defcfun ("ZSTD_freeCCtx" %zstd-free-cctx) :size
  (context :pointer))

(cffi:defcfun ("ZSTD_CCtx_setParameter" %zstd-cctx-set-parameter) :size
  (context :pointer) (parameter :int) (value :int))

(cffi:defcfun ("ZSTD_compress2" %zstd-compress2) :size
  (context :pointer)
  (destination :pointer) (destination-capacity :size)
  (source :pointer) (source-size :size))

(cffi:defcfun ("ZSTD_createDCtx" %zstd-create-dctx) :pointer)

(cffi:defcfun ("ZSTD_freeDCtx" %zstd-free-dctx) :size
  (context :pointer))

(cffi:defcfun ("ZSTD_DCtx_reset" %zstd-dctx-reset) :size
  (context :pointer) (directive :int))

(cffi:defcfun ("ZSTD_decompressStream" %zstd-decompress-stream) :size
  (context :pointer) (output :pointer) (input :pointer))

(cffi:defcfun ("ZSTD_isError" %zstd-is-error) :unsigned-int
  (code :size))

(cffi:defcfun ("ZSTD_getErrorName" %zstd-get-error-name) :string
  (code :size))

(cffi:defcstruct zstd-in-buffer
  "libzstd's `ZSTD_inBuffer': SOURCE, SIZE, and the consumed POSITION."
  (source :pointer)
  (size :size)
  (position :size))

(cffi:defcstruct zstd-out-buffer
  "libzstd's `ZSTD_outBuffer': DESTINATION, SIZE, and the produced POSITION."
  (destination :pointer)
  (size :size)
  (position :size))

(defconstant +zstd-c-checksum-flag+ 201
  "`ZSTD_c_checksumFlag': write a 32-bit content checksum at the end of the frame.")

(defconstant +zstd-reset-session-only+ 1
  "`ZSTD_reset_session_only': start a new frame without discarding parameters.")

(defconstant +zstd-decode-chunk-bytes+ 131072
  "The output window one streaming decode step offers.

`ZSTD_DStreamOutSize()' is the format's recommended floor and answers 128 KiB on
libzstd 1.5, so the window is that: one chunk per step for every frame libzstd
offers a step at a time, and a bounded step for a frame that produces more.")

(defun %zstd-heap-octets (size)
  "SIZE octets allocated off the heap, to be released with CFFI:FOREIGN-FREE.

The buffers here are caller-sized — a compression bound and a decode window — so
they are too large for the control stack CFFI's WITH-FOREIGN-OBJECTS allocates on."
  (cffi:foreign-alloc :unsigned-char :count (max 1 size)))

(defun %zstd-fill (destination octets)
  "OCTETS copied into the foreign buffer DESTINATION."
  (loop for index from 0 below (length octets)
        do (setf (cffi:mem-aref destination :unsigned-char index) (aref octets index)))
  destination)

(defvar *zstd-load-error* nil
  "The condition that kept libzstd from loading, or NIL when it loaded.

Kept so a refusal can name why the host cannot run `:zstd' rather than repeating a
generic message.")

(defun %load-zstd-library ()
  "Load the process's libzstd once, answering whether it is usable."
  (handler-case
      (progn (cffi:use-foreign-library libzstd) t)
    (error (condition)
      (setf *zstd-load-error* condition)
      nil)))

(defvar *zstd-loaded-p* (%load-zstd-library)
  "Whether the in-process libzstd binding loaded and can be called.")

(defun zstd-available-p ()
  "Whether this build can read and write Zstandard frames here.

False only when the host's libzstd shared library could not be loaded; the
uncompressed path never depends on it."
  *zstd-loaded-p*)

(defun %ensure-zstd ()
  "Require the libzstd binding, refusing `:zstd' with the recorded load failure."
  (unless *zstd-loaded-p*
    (error 'zstd-unsupported-error :value :zstd :reason *zstd-load-error*))
  (values))

;;; ---------------------------------------------------------------------------
;;; Small octet helpers
;;; ---------------------------------------------------------------------------
;;; The scanner and both codecs work on octet vectors; these three are local so
;;; this module loads before the format layer that owns the shared ones.

(defun %zstd-octets (input)
  "INPUT's octets: a string is encoded as UTF-8, an octet vector is itself."
  (if (stringp input)
      (sb-ext:string-to-octets input :external-format :utf-8)
      input))

(defun %zstd-join (pieces)
  "The octet vectors PIECES concatenated into one fresh vector."
  (let* ((total (loop for piece in pieces sum (length piece)))
         (out (make-array total :element-type '(unsigned-byte 8)))
         (position 0))
    (dolist (piece pieces out)
      (replace out piece :start1 position)
      (incf position (length piece)))))

(defun %zstd-copy-out (pointer size)
  "SIZE octets at POINTER as a fresh octet vector."
  (let ((out (make-array size :element-type '(unsigned-byte 8))))
    (loop for index from 0 below size
          do (setf (aref out index) (cffi:mem-aref pointer :unsigned-char index)))
    out))

(defun %zstd-error-name (code)
  "libzstd's own name for the error CODE it answered."
  (%zstd-get-error-name code))

(defun %zstd-check (code)
  "CODE as a successful size, or a libzstd refusal naming its own reason."
  (when (/= (%zstd-is-error code) 0)
    (error 'zstd-runtime-error :message (%zstd-error-name code)))
  code)

;;; ---------------------------------------------------------------------------
;;; The structural scanner
;;; ---------------------------------------------------------------------------

(defconstant +zstd-magic+ #xFD2FB528
  "The little-endian magic number that starts every Zstandard frame.")

(defstruct (zstd-frame-range (:constructor %make-zstd-frame-range (start end)))
  "The byte range one structurally complete Zstandard frame occupies.

START is inclusive and END exclusive, exactly as the original spells them."
  (start 0 :read-only t)
  (end 0 :read-only t))

(defstruct (zstd-frame-scan (:constructor %make-zstd-frame-scan (frames torn-start)))
  "The structural scan of a concatenated Zstandard stream.

FRAMES holds the complete frames in file order.  TORN-START is the start of an
incomplete final frame when EOF interrupts one, or NIL when every frame is
complete — a start of zero is a real answer, so NIL is unambiguous."
  (frames #() :read-only t)
  (torn-start nil :read-only t))

(defun %zstd-u8 (buffer offset)
  "BUFFER's unsigned byte at OFFSET."
  (aref buffer offset))

(defun %zstd-u24-le (buffer offset)
  "BUFFER's three little-endian bytes at OFFSET as one unsigned integer."
  (logior (aref buffer offset)
          (ash (aref buffer (+ offset 1)) 8)
          (ash (aref buffer (+ offset 2)) 16)))

(defun %zstd-u32-le (buffer offset)
  "BUFFER's four little-endian bytes at OFFSET as one unsigned integer."
  (logior (aref buffer offset)
          (ash (aref buffer (+ offset 1)) 8)
          (ash (aref buffer (+ offset 2)) 16)
          (ash (aref buffer (+ offset 3)) 24)))

(defun %zstd-frame-end (buffer offset size)
  "The exclusive end of the frame starting at OFFSET, or NIL when EOF interrupts it.

SIZE is BUFFER's length.  An invalid complete structure is refused with
ZSTD-FRAME-SCAN-ERROR; the bytes ending inside the frame — the shape a crash
leaves — answer NIL, which the caller reports as a torn final frame's start."
  (macrolet ((incomplete () `(return-from %zstd-frame-end nil)))
    (when (< (- size offset) 4) (incomplete))
    (unless (= (%zstd-u32-le buffer offset) +zstd-magic+)
      (error 'zstd-frame-scan-error :reason :magic :offset offset))
    (incf offset 4)
    (when (= offset size) (incomplete))
    (let ((descriptor (%zstd-u8 buffer offset)))
      (incf offset)
      (when (/= (logand descriptor #x18) 0)
        (error 'zstd-frame-scan-error :reason :reserved-header-bit :offset (1- offset)))
      (let* ((content-size-flag (ash descriptor -6))
             (single-segment (/= (logand descriptor #x20) 0))
             (checksum (/= (logand descriptor #x04) 0))
             (dictionary-flag (logand descriptor #x03))
             (dictionary-bytes (if (= dictionary-flag 3) 4 dictionary-flag))
             (content-size-bytes (if (zerop content-size-flag)
                                     (if single-segment 1 0)
                                     (ash 1 content-size-flag)))
             (header-rest (+ (if single-segment 0 1) dictionary-bytes content-size-bytes)))
        (when (< (- size offset) header-rest) (incomplete))
        (incf offset header-rest)
        (loop
          (when (< (- size offset) 3) (incomplete))
          (let* ((block-header (%zstd-u24-le buffer offset))
                 (last-block (/= (logand block-header 1) 0))
                 (block-type (logand (ash block-header -1) #x03))
                 (block-size (ash block-header -3)))
            (incf offset 3)
            (when (= block-type #x03)
              (error 'zstd-frame-scan-error :reason :reserved-block-type :offset (- offset 3)))
            (let ((payload-bytes (if (= block-type #x01) 1 block-size)))
              (when (< (- size offset) payload-bytes) (incomplete))
              (incf offset payload-bytes)
              (when last-block (return)))))
        (when checksum
          (when (< (- size offset) 4) (incomplete))
          (incf offset 4))
        offset))))

(defun scan-zstd-frames (buffer &optional max-frames)
  "Locate structurally complete Zstandard frames without decompressing their blocks.

BUFFER is the complete bytes currently present in the session artifact.  MAX-FRAMES
is an optional complete-frame limit for a metadata-only reader, or NIL for none.
An invalid complete structure is refused with ZSTD-FRAME-SCAN-ERROR; EOF inside the
final frame answers that frame's start for repair.  Answers a ZSTD-FRAME-SCAN."
  (let ((frames '())
        (limit (or max-frames most-positive-fixnum))
        (size (length buffer))
        (offset 0))
    (labels ((answer (torn-start)
               (return-from scan-zstd-frames
                 (%make-zstd-frame-scan (coerce (nreverse frames) 'vector) torn-start))))
      (loop while (< offset size)
            for start = offset
            for end = (%zstd-frame-end buffer offset size)
            do (if (null end)
                   (answer start)
                   (progn
                     (push (%make-zstd-frame-range start end) frames)
                     (setf offset end)
                     (when (= (length frames) limit) (answer nil)))))
      (answer nil))))

;;; ---------------------------------------------------------------------------
;;; Compression
;;; ---------------------------------------------------------------------------

(defun compress-zstd-frame (input)
  "Compress INPUT as one independently decodable, checksummed Zstandard frame.

INPUT is a string (encoded as UTF-8) or an octet vector.  The frame carries the
32-bit content checksum the original requests through `ZSTD_c_checksumFlag', so a
reader validates integrity on decode.  Answers a fresh octet vector, and every call
starts a new frame, so a container is exactly the frames appended to it."
  (%ensure-zstd)
  (let* ((octets (%zstd-octets input))
         (size (length octets))
         (bound (%zstd-check (%zstd-compress-bound size)))
         (context (%zstd-create-cctx)))
    (when (cffi:null-pointer-p context)
      (error 'zstd-runtime-error :message "ZSTD_createCCtx answered NULL"))
    (let ((destination (%zstd-heap-octets bound))
          (source (%zstd-heap-octets size)))
      (unwind-protect
           (progn
             (%zstd-check (%zstd-cctx-set-parameter context +zstd-c-checksum-flag+ 1))
             (%zstd-copy-out destination
                             (%zstd-check (%zstd-compress2 context destination bound
                                                           (%zstd-fill source octets) size))))
        (cffi:foreign-free destination)
        (cffi:foreign-free source)
        (%zstd-free-cctx context)))))

;;; ---------------------------------------------------------------------------
;;; Decompression
;;; ---------------------------------------------------------------------------

(defun %zstd-decode-chunks (context octets &key require-frame)
  "Feed OCTETS to CONTEXT and collect the plaintext one frame produces.

WITH REQUIRE-FRAME, the input must end exactly where the frame does, or
ZSTD-RUNTIME-ERROR refuses it; without it, whatever plaintext the available bytes
produce is answered, which is how the original's `ZSTD_e_flush' prefix decode
recovers a torn final frame.  A frame that reaches its end is validated, checksum
included, by libzstd itself.  Answers two values: the plaintext octet vector and
whether every input byte belonged to the decoded frame."
  (let ((size (length octets))
        (chunks '())
        (produced 0)
        (consumed 0))
    (let ((input (cffi:foreign-alloc '(:struct zstd-in-buffer)))
          (output (cffi:foreign-alloc '(:struct zstd-out-buffer)))
          (window (%zstd-heap-octets +zstd-decode-chunk-bytes+))
          (source (%zstd-heap-octets size)))
      (unwind-protect
           (progn
             (%zstd-fill source octets)
             (setf (cffi:foreign-slot-value input '(:struct zstd-in-buffer) 'source) source
                   (cffi:foreign-slot-value input '(:struct zstd-in-buffer) 'size) size
                   (cffi:foreign-slot-value input '(:struct zstd-in-buffer) 'position) 0)
             (loop
               (setf (cffi:foreign-slot-value output '(:struct zstd-out-buffer) 'destination) window
                     (cffi:foreign-slot-value output '(:struct zstd-out-buffer) 'size)
                     +zstd-decode-chunk-bytes+
                     (cffi:foreign-slot-value output '(:struct zstd-out-buffer) 'position) 0)
               (let ((code (%zstd-decompress-stream context output input)))
                 (when (/= (%zstd-is-error code) 0)
                   (error 'zstd-runtime-error :message (%zstd-error-name code)))
                 (let ((position (cffi:foreign-slot-value output '(:struct zstd-out-buffer)
                                                          'position)))
                   (when (plusp position)
                     (when (> (+ produced position) array-dimension-limit)
                       (error 'zstd-decoder-error :reason :output-too-large))
                     (push (%zstd-copy-out window position) chunks)
                     (incf produced position)))
                 (setf consumed (cffi:foreign-slot-value input '(:struct zstd-in-buffer)
                                                         'position))
                 (cond
                   ((zerop code) (return))
                   ((= consumed size)
                    (when require-frame
                      (error 'zstd-runtime-error :message "incomplete Zstandard frame"))
                    (return))))))
        (cffi:foreign-free input)
        (cffi:foreign-free output)
        (cffi:foreign-free window)
        (cffi:foreign-free source)))
    (values (%zstd-join (nreverse chunks)) (= consumed size))))

(defun %zstd-with-dctx (function)
  "Call FUNCTION with a fresh decode context, freeing it afterwards."
  (%ensure-zstd)
  (let ((context (%zstd-create-dctx)))
    (when (cffi:null-pointer-p context)
      (error 'zstd-runtime-error :message "ZSTD_createDCtx answered NULL"))
    (unwind-protect (funcall function context)
      (%zstd-free-dctx context))))

(defun decompress-zstd-frame (input)
  "Decompress one complete Zstandard frame and validate its checksum.

INPUT is one structurally complete frame, exactly as SCAN-ZSTD-FRAMES delimits it.
Answers the frame's plaintext octet vector."
  (%zstd-with-dctx (lambda (context)
                     (%zstd-decode-chunks context (%zstd-octets input)
                                          :require-frame t))))

(defun decompress-zstd-prefix (input)
  "Recover the available plaintext from a structurally incomplete final frame.

INPUT begins at a known torn frame boundary.  The frame end and its checksum are
deliberately not required — that is what lets a caller keep whatever complete blocks
an append had already flushed — so a caller that meets a malformed byte here is
recovering from a crash and treats the refusal as `no plaintext recovered'."
  (%zstd-with-dctx (lambda (context)
                     (%zstd-decode-chunks context (%zstd-octets input)))))

;;; ---------------------------------------------------------------------------
;;; The reusable multi-frame decoder
;;; ---------------------------------------------------------------------------

(defclass zstd-frame-decoder ()
  ((context :initarg :context :reader %decoder-context)
   (started :initform nil :accessor %decoder-started-p)
   (closed :initform nil :accessor %decoder-closed-p))
  (:documentation
   "A synchronous multi-frame Zstandard decoder over one reusable native context.

One context is reused across frames — the optimization the original's Node-private
decoder reached into Node for — and every answer is a fresh plaintext octet vector,
so nothing aliases decoder-owned storage.  A decoder starts at most once and is
closed by the call that starts it."))

(defun make-zstd-frame-decoder ()
  "A frame decoder that can be started once and must then be closed."
  (%ensure-zstd)
  (let ((context (%zstd-create-dctx)))
    (when (cffi:null-pointer-p context)
      (error 'zstd-runtime-error :message "ZSTD_createDCtx answered NULL"))
    (make-instance 'zstd-frame-decoder :context context)))

(defun zstd-frame-decoder-p (object)
  "Whether OBJECT is a frame decoder."
  (typep object 'zstd-frame-decoder))

(defmethod print-object ((decoder zstd-frame-decoder) stream)
  (print-unreadable-object (decoder stream :type t)
    (format stream "~:[open~;closed~]" (%decoder-closed-p decoder))))

(defun zstd-frame-decoder-close (decoder)
  "Release DECODER's native context; repeated calls are harmless."
  (unless (%decoder-closed-p decoder)
    (setf (%decoder-closed-p decoder) t)
    (%zstd-free-dctx (%decoder-context decoder)))
  (values))

(defun %zstd-decoder-frame (decoder source range)
  "One frame's plaintext, from a range the structural scan already accepted."
  (let ((context (%decoder-context decoder)))
    (%zstd-check (%zstd-dctx-reset context +zstd-reset-session-only+))
    (multiple-value-bind (plaintext exact) (%zstd-decode-chunks context
                                                                 (subseq source
                                                                         (zstd-frame-range-start range)
                                                                         (zstd-frame-range-end range))
                                                                 :require-frame t)
      ;; A scanned range holds exactly one frame and no trailing bytes; the same
      ;; invariant the original asserts, kept so a scanner defect cannot silently
      ;; drop bytes from a concatenated stream.
      (unless exact
        (error 'zstd-decoder-error :reason :trailing-input))
      plaintext)))

(defun zstd-frame-decoder-decode (decoder source frames)
  "Decode every structurally complete FRAME range in SOURCE, in source order.

FRAMES is a vector of ZSTD-FRAME-RANGE within SOURCE.  Answers a vector of fresh
plaintext octet vectors, one per frame; a frame that fails to decode — checksum
included — is refused with ZSTD-FRAME-DECODE-ERROR naming its start byte and
carrying the decoder's own reason.  A decoder starts once and this call closes it,
whether it answers or signals."
  (when (%decoder-started-p decoder)
    (error 'zstd-decoder-error :reason :already-started))
  (when (%decoder-closed-p decoder)
    (error 'zstd-decoder-error :reason :closed))
  (setf (%decoder-started-p decoder) t)
  (unwind-protect
       (let ((plaintexts '()))
         (loop for index from 0 below (length frames)
               for range = (aref frames index)
               do (push (handler-case (%zstd-decoder-frame decoder source range)
                          (error (condition)
                            (error 'zstd-frame-decode-error
                                   :offset (zstd-frame-range-start range)
                                   :cause condition)))
                        plaintexts))
         (coerce (nreverse plaintexts) 'vector))
    (zstd-frame-decoder-close decoder)))
