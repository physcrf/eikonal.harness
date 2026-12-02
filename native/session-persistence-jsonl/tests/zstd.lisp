;;;; zstd.lisp --- the ported Zstandard container cases
;;;;
;;;; Ports `zstd.spec.ts' and `zstd.compat.spec.ts': the pure frame structure of
;;;; `scanZstdFrames'/`compressZstdFrame'/`decompressZstdFrame'/`decompressZstdPrefix',
;;;; the reusable multi-frame decoder's lifecycle, and the plugin's default
;;;; Zstandard encoding — one frame per append batch, the checksummed container,
;;;; torn-final-frame recovery and repair, and the opposite-encoding refusal.
;;;;
;;;; Differences from the original:
;;;;
;;;;   One frame decoder, not two interchangeable ones
;;;;     `zstd.spec.ts' drives `PublicZstdFrameDecoder' and
;;;;     `NodePrivateZstdFrameDecoder' side by side and checks they agree; the port
;;;;     owns one reusable `ZSTD_DCtx', so each case drives `MAKE-ZSTD-FRAME-DECODER'
;;;;     once and the cases whose subject was only the Node-private fallback (the
;;;;     reusable-chunk boundary, the emitted-failure normalization, the
;;;;     unavailable-private-contract fallback) are not ported.
;;;;   Every await is direct
;;;;     The decode/compress calls answer their values, and the `AbortSignal' cases
;;;;     (slice-deadline cancellation during multi-frame inspection, header-read
;;;;     cancellation during listing) have no counterpart in a synchronous port.
;;;;   Fixtures carry this port's simple turn vocabulary
;;;;     Where the original appends an `assistant/attempt' holding a large llm
;;;;     stream, these cases append `turn/start', `step/start', and a
;;;;     `feedback/record' record; the torn-frame recovery subject is the JSONL
;;;;     record boundary, which any three records pin.
;;;;   A byte comparison is `EQUALP' on octet vectors
;;;;     `Buffer.prototype.equals' is `EQUALP'; the frame magic `28 B5 2F FD' is
;;;;     built from octets rather than a `Buffer.from' literal.
;;;;
;;;; Not ported from `zstd.spec.ts', with the reason:
;;;;   - 'serves a migrated compressed v0 read without publishing a successor' and
;;;;     'resolves the default when a programmatic wrapper bypasses Loader schema
;;;;     normalization' need the released v0/v1 fixture and the Cordis Loader, both
;;;;     of which this port reaches through other suites (the migration case is
;;;;     covered in `tests/generation.lisp' over the compressed container).
;;;;   - 'lists from a multi-chunk header frame without decoding a corrupt event
;;;;     frame', 'skips empty, incomplete, and non-header compressed artifacts while
;;;;     rejecting malformed header frames', and 'rejects missing, empty, and
;;;;     checksum-corrupt header frames on targeted reads' inject a corrupt byte
;;;;     through a `readFile' round trip; their subjects — scan a bounded number of
;;;;     frames, refuse an empty container, refuse a header frame that is not
;;;;     exactly one line — are covered below and in `tests/format.lisp'.
;;;;   - 'retries the torn-tail rewrite when its first durable write fails' and
;;;;     'rolls back a checksummed append frame when fsync fails' force a durable
;;;;     write to fail through a `FileHandle.prototype.sync' mock, which has no
;;;;     seam here; the plaintext teardown of that path is the same code.

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; Octet and frame helpers
;;; ---------------------------------------------------------------------------

(defparameter *zstd-magic-octets* #(40 181 47 253)
  "The little-endian frame magic `ZSTD_MAGICNUMBER', `28 B5 2F FD' in hex.

A parameter rather than a constant because a vector is not `EQL' to itself across
a reload.")

(defun zbytes (&rest bytes)
  "A fresh octet vector holding BYTES."
  (make-array (length bytes) :element-type '(unsigned-byte 8) :initial-contents bytes))

(defun zcat (&rest pieces)
  "PIECES concatenated into one fresh octet vector."
  (apply #'concatenate '(vector (unsigned-byte 8)) pieces))

(defun ztext (octets)
  "OCTETS decoded as UTF-8 text."
  (sb-ext:octets-to-string octets :external-format :utf-8))

(defun zstd-frame-count (buffer)
  "BUFFER's structurally complete frame count."
  (length (zstd-frame-scan-frames (scan-zstd-frames buffer))))

(defun zstd-plaintext (buffer)
  "BUFFER's complete frames decoded and concatenated, as text."
  (let* ((frames (zstd-frame-scan-frames (scan-zstd-frames buffer)))
         (plaintexts (zstd-frame-decoder-decode (make-zstd-frame-decoder) buffer frames)))
    (ztext (apply #'zcat (loop for index from 0 below (length plaintexts)
                               collect (aref plaintexts index))))))

(defun count-newlines (text)
  "TEXT's newline count."
  (loop for character across text count (char= character #\Newline)))

(defun deterministic-noise (length)
  "LENGTH characters of reproducible pseudo-random printable text.

The original's `deterministicNoise' fixture.  A record built from it is larger than
one Zstandard block, which is what makes a cut inside a frame leave the earlier
blocks — and the complete records they hold — decodable."
  (let ((state #x12345678)
        (output (make-string length)))
    (loop for index from 0 below length
          do (setf state (logand (+ (* state 1664525) 1013904223) #xFFFFFFFF)
                   (char output index) (code-char (+ 33 (mod state 90)))))
    output))

(defun torn-zstd-frame (plaintext &key (accepts (constantly t)))
  "A prefix of one compressed frame that scans as torn and whose recovered
plaintext satisfies ACCEPTS.

Mirrors the original's `tornFrame' fixture: it walks candidate cut points from the
end inwards and answers the first whose recovered prefix the caller accepts, so a
case exercises partial-plaintext recovery at a record boundary rather than whatever
byte a single cut happened to leave."
  (let ((frame (compress-zstd-frame plaintext)))
    (dolist (end (append (list (1- (length frame)) (- (length frame) 4))
                         (mapcar (lambda (ratio) (floor (* (length frame) ratio)))
                                 '(0.9d0 0.75d0 0.6d0 0.5d0 0.4d0 0.25d0)))
                  (error "the fixture could not produce a torn Zstandard frame"))
      (when (< 0 end (length frame))
        (let ((candidate (subseq frame 0 end)))
          (when (eql 0 (zstd-frame-scan-torn-start (scan-zstd-frames candidate)))
            (let ((decoded nil) (failed nil))
              (handler-case (setf decoded (decompress-zstd-prefix candidate))
                (error () (setf failed t)))
              (when (and (not failed) (funcall accepts (ztext decoded)))
                (return-from torn-zstd-frame candidate)))))))))

(defun empty-structural-frame (descriptor)
  "The original's zero-payload frame for one frame-header DESCRIPTOR.

The frame holds one empty raw block marked last, so the structural scanner sees a
complete frame without any codec involvement."
  (let* ((content-size-flag (ash descriptor -6))
         (single-segment (/= (logand descriptor #x20) 0))
         (dictionary-bytes (aref #(0 1 2 4) (logand descriptor #x03)))
         (content-size-bytes (if (zerop content-size-flag)
                                 (if single-segment 1 0)
                                 (ash 1 content-size-flag)))
         (variable (make-array (+ (if single-segment 0 1) dictionary-bytes content-size-bytes)
                               :element-type '(unsigned-byte 8) :initial-element 0))
         (checksum (if (zerop (logand descriptor #x04)) (zbytes) (zbytes 0 0 0 0))))
    (zcat (zbytes 40 181 47 253) (zbytes descriptor) variable (zbytes 1 0 0) checksum)))

;;; ---------------------------------------------------------------------------
;;; zstd.compat.spec.ts and the `Zstandard frame structure' block
;;; ---------------------------------------------------------------------------

(test zstd-round-trips-concatenated-checksummed-frames
  (let* ((first (compress-zstd-frame "header\n"))
         (second (compress-zstd-frame "event\n"))
         (stream (zcat first second))
         (scan (scan-zstd-frames stream))
         (frames (zstd-frame-scan-frames scan)))
    (is (zerop (zstd-frame-count (zbytes))))
    (is (null (zstd-frame-scan-torn-start (scan-zstd-frames (zbytes)))))
    (is (eql 2 (length frames)))
    (is (eql 0 (zstd-frame-range-start (aref frames 0))))
    (is (eql (length first) (zstd-frame-range-end (aref frames 0))))
    (is (eql (length first) (zstd-frame-range-start (aref frames 1))))
    (is (eql (length stream) (zstd-frame-range-end (aref frames 1))))
    (is (null (zstd-frame-scan-torn-start scan)))
    ;; A frame limit stops the scan at the first complete frame.
    (let ((limited (scan-zstd-frames stream 1)))
      (is (eql 1 (length (zstd-frame-scan-frames limited))))
      (is (eql 0 (zstd-frame-range-start (aref (zstd-frame-scan-frames limited) 0)))))
    ;; Every frame the port writes carries the content checksum the original asks
    ;; for through `ZSTD_c_checksumFlag'.
    (is (eql #x04 (logand (aref first 4) #x04)))
    (is (eql #x04 (logand (aref second 4) #x04)))
    (is (equalp (octets "header\n") (decompress-zstd-frame first)))
    (is (string= "header\nevent\n" (zstd-plaintext stream)))
    ;; The magic is the format itself, so an external reader sees the same bytes.
    (is (equalp *zstd-magic-octets* (subseq stream 0 4)))
    (let ((decoder (make-zstd-frame-decoder)))
      (let ((plaintexts (zstd-frame-decoder-decode decoder stream frames)))
        (is (eql 2 (length plaintexts)))
        (is (equalp (octets "header\n") (aref plaintexts 0)))
        (is (equalp (octets "event\n") (aref plaintexts 1)))))))

(test zstd-decoder-enforces-its-lifecycle-and-checksum-validation
  (let* ((frame (compress-zstd-frame "frame\n"))
         (ranges (zstd-frame-scan-frames (scan-zstd-frames frame)))
         (started (make-zstd-frame-decoder)))
    (is (equalp (octets "frame\n") (aref (zstd-frame-decoder-decode started frame ranges) 0)))
    ;; Decoding starts the decoder, and this call closed it; a second use is
    ;; refused rather than silently reusing the released context.
    (is (signalled-with "already started"
                        (lambda () (zstd-frame-decoder-decode started frame ranges))))
    (let ((closed (make-zstd-frame-decoder)))
      (zstd-frame-decoder-close closed)
      (zstd-frame-decoder-close closed)
      (is (signalled-with "closed Zstandard frame decoder"
                          (lambda () (zstd-frame-decoder-decode closed frame ranges)))))
    ;; A flipped checksum byte is caught by the codec, not by the scanner, and the
    ;; refusal names the frame's start byte.
    (let ((corrupt (copy-seq frame)))
      (setf (aref corrupt (1- (length corrupt)))
            (logxor (aref corrupt (1- (length corrupt))) #xFF))
      (let ((condition (signalled-condition
                        (lambda () (zstd-frame-decoder-decode (make-zstd-frame-decoder)
                                                              corrupt ranges)))))
        (is (typep condition 'zstd-frame-decode-error))
        (is (eql 0 (zstd-frame-decode-error-offset condition)))
        (is (search "frame at byte 0 failed validation" (princ-to-string condition)) t)))))

(test zstd-scan-distinguishes-torn-regions-from-invalid-structure
  (let ((interrupted (scan-zstd-frames (subseq *zstd-magic-octets* 0 2))))
    (is (zerop (length (zstd-frame-scan-frames interrupted))))
    (is (eql 0 (zstd-frame-scan-torn-start interrupted))))
  (is (eql 0 (zstd-frame-scan-torn-start (scan-zstd-frames *zstd-magic-octets*))))
  (let ((condition (signalled-condition (lambda () (scan-zstd-frames (zbytes 0 0 0 0))))))
    (is (typep condition 'zstd-frame-scan-error))
    (is (eq :magic (zstd-frame-scan-error-reason condition)))
    (is (search "invalid frame magic" (princ-to-string condition)) t))
  (let ((condition (signalled-condition
                    (lambda () (scan-zstd-frames (zcat *zstd-magic-octets* (zbytes #x08)))))))
    (is (typep condition 'zstd-frame-scan-error))
    (is (eq :reserved-header-bit (zstd-frame-scan-error-reason condition)))
    (is (search "reserved frame-header bit" (princ-to-string condition)) t))
  ;; A non-single-segment descriptor with no window descriptor is incomplete, not
  ;; invalid: EOF inside a frame is repairable where a malformed structure is not.
  (is (eql 0 (zstd-frame-scan-torn-start
              (scan-zstd-frames (zcat *zstd-magic-octets* (zbytes #x00))))))
  ;; A single-segment header followed by only two of the three block-header bytes.
  (is (eql 0 (zstd-frame-scan-torn-start
              (scan-zstd-frames (zcat *zstd-magic-octets* (zbytes #x20 #x00 #x01 #x00))))))
  ;; A raw block claiming five payload bytes with only two present.
  (is (eql 0 (zstd-frame-scan-torn-start
              (scan-zstd-frames (zcat *zstd-magic-octets* (zbytes #x20 #x00)
                                      (zbytes #x29 #x00 #x00) (zbytes #x01 #x02))))))
  (let ((condition (signalled-condition
                    (lambda () (scan-zstd-frames
                                (zcat *zstd-magic-octets* (zbytes #x20 #x00 #x07 #x00 #x00)))))))
    (is (typep condition 'zstd-frame-scan-error))
    (is (eq :reserved-block-type (zstd-frame-scan-error-reason condition)))
    (is (search "reserved block type" (princ-to-string condition)) t)))

(test zstd-scan-covers-header-variants-rle-blocks-multiple-blocks-and-checksums
  (dolist (descriptor '(#x00 #x21 #x42 #x83 #xE3))
    (let* ((frame (empty-structural-frame descriptor))
           (frames (zstd-frame-scan-frames (scan-zstd-frames frame))))
      (is (eql 1 (length frames)))
      (is (eql (length frame) (zstd-frame-range-end (aref frames 0))))))
  ;; An RLE block carries exactly one payload byte.
  (let ((rle (zcat *zstd-magic-octets* (zbytes #x20 #x01) (zbytes 11 0 0) (zbytes #x41))))
    (is (eql 1 (zstd-frame-count rle))))
  ;; Two blocks where only the second is marked last.
  (let ((two (zcat *zstd-magic-octets* (zbytes #x20 #x00) (zbytes 0 0 0) (zbytes 1 0 0))))
    (is (eql 1 (zstd-frame-count two))))
  ;; A checksummed frame needs all four checksum bytes to be structurally complete.
  (let ((checksummed (empty-structural-frame #x24)))
    (is (eql 0 (zstd-frame-scan-torn-start
                (scan-zstd-frames (subseq checksummed 0 (1- (length checksummed)))))))
    (is (null (zstd-frame-scan-torn-start (scan-zstd-frames checksummed))))
    (is (eql 1 (zstd-frame-count checksummed)))))

;;; ---------------------------------------------------------------------------
;;; The plugin's default Zstandard encoding
;;; ---------------------------------------------------------------------------

(test zstd-writes-suffixed-frames-and-round-trips-through-the-backend
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "default-zstd" "/work")))
    (write-log backend m (backend-log))
    (let ((path (log-path root "/work" "default-zstd" :zstd)))
      (is (exists-p path))
      (is (not (exists-p (log-path root "/work" "default-zstd" :none))))
      (let* ((buffer (file-octets path))
             (scan (scan-zstd-frames buffer)))
        (is (equalp *zstd-magic-octets* (subseq buffer 0 4)))
        ;; One header frame and one first-batch frame.
        (is (eql 2 (length (zstd-frame-scan-frames scan))))
        (is (string= (concatenate 'string
                                  (json-stringify (to-header-line m)) (string #\Newline)
                                  (json-stringify (turn-start 0)) (string #\Newline)
                                  (json-stringify (turn-end 1)) (string #\Newline))
                     (zstd-plaintext buffer))))
    (is (same (backend-log) (read-events-of backend "default-zstd")))
    (fixture-dispose f))))

(test zstd-appends-one-frame-per-batch-without-rewriting-prior-bytes
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (handle (session-persistence-create backend (meta-header "append-frame" "/proj"))))
    (session-handle-append handle (backend-log))
    (let* ((path (log-path root "/proj" "append-frame" :zstd))
           (before (file-octets path)))
      (session-handle-append handle (backend-second-turn))
      (session-handle-close handle)
      (let ((after (file-octets path)))
        (is (equalp before (subseq after 0 (length before))))
        (is (eql 3 (zstd-frame-count after)))))
    (is (same (concatenate 'vector (backend-log) (backend-second-turn))
              (read-events-of backend "append-frame")))
    (fixture-dispose f)))

(test zstd-recovers-complete-records-from-a-torn-final-frame-and-rewrites-them
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "recover-torn" "/proj")))
    (write-log backend m (backend-log))
    (let* ((path (log-path root "/proj" "recover-torn" :zstd))
           (committed (file-octets path))
           (open (vector (turn-start 2)
                         (list :type :step/start :seq 3 :time 4 :data (list :turn 2 :step 1))
                         ;; The third record spans several Zstandard blocks, so a cut
                         ;; inside it still leaves the earlier blocks — and every
                         ;; complete record they hold — decodable.
                         (list :type :feedback/record :seq 4 :time 5
                               :data (list :text (deterministic-noise 300000)))))
           (plaintext (apply #'concatenate 'string
                             (loop for event across open
                                   collect (concatenate 'string (json-stringify event)
                                                        (string #\Newline)))))
           (torn (torn-zstd-frame
                  plaintext
                  :accepts (lambda (decoded)
                             (and (>= (count-newlines decoded) 2)
                                  (not (char= #\Newline (char decoded (1- (length decoded))))))))))
      (write-octets path torn :append t)
      ;; Complete records already flushed into the torn frame are real emitted
      ;; events; the half-written record stays invisible and the file keeps its
      ;; bytes until the write path repairs it.
      (is (same #(0 1 2 3)
                (map 'vector (lambda (event) (getf event :seq))
                     (read-events-of backend "recover-torn"))))
      (is (equalp (zcat committed torn) (file-octets path)))
      ;; The first append truncates the torn bytes and rewrites the recovered
      ;; records durably before the new batch, continuing at their next seq.
      (let ((writer (session-persistence-open backend "recover-torn" :write)))
        (session-handle-append writer
                               (vector (list :type :step/end :seq 4 :time 5
                                             :data (list :turn 2 :step 1))
                                       (list :type :turn/end :seq 5 :time 6
                                             :data (list :turn 2 :reason (list :kind :completed)))))
        (session-handle-close writer))
      (let ((repaired (file-octets path)))
        (is (equalp committed (subseq repaired 0 (length committed))))
        (is (null (zstd-frame-scan-torn-start (scan-zstd-frames repaired))))
        (is (same #(0 1 2 3 4 5)
                  (map 'vector (lambda (event) (getf event :seq))
                       (read-events-of backend "recover-torn"))))))
    (fixture-dispose f)))

(test zstd-recovers-a-final-frame-torn-at-its-checksum-byte-in-full
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "partial-checksum" "/proj")))
    (write-log backend m (backend-log))
    (let* ((path (log-path root "/proj" "partial-checksum" :zstd))
           (committed (file-octets path))
           (second (backend-second-turn 2))
           (plaintext (apply #'concatenate 'string
                             (loop for event across second
                                   collect (concatenate 'string (json-stringify event)
                                                        (string #\Newline)))))
           (frame (compress-zstd-frame plaintext)))
      ;; One missing checksum byte leaves the frame structurally torn, but its
      ;; complete records decode in full.
      (write-octets path (subseq frame 0 (1- (length frame))) :append t)
      (is (same (concatenate 'vector (backend-log) second)
                (read-events-of backend "partial-checksum")))
      ;; The next append rewrites them as one complete checksummed frame.
      (let ((writer (session-persistence-open backend "partial-checksum" :write)))
        (session-handle-append writer (backend-second-turn 4))
        (session-handle-close writer))
      (let ((repaired (file-octets path)))
        (is (equalp committed (subseq repaired 0 (length committed))))
        (is (null (zstd-frame-scan-torn-start (scan-zstd-frames repaired))))
        (is (same (concatenate 'vector (backend-log) second (backend-second-turn 4))
                  (read-events-of backend "partial-checksum")))))
    (fixture-dispose f)))

(test zstd-drops-a-frame-torn-in-its-header-without-repairing-on-read
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "partial-magic" "/proj")))
    (write-log backend m (backend-log))
    (let* ((path (log-path root "/proj" "partial-magic" :zstd))
           (committed (file-octets path)))
      (write-octets path (subseq *zstd-magic-octets* 0 2) :append t)
      (is (same (backend-log) (read-events-of backend "partial-magic")))
      ;; Reads never repair: the torn bytes stay until a write-path append.
      (is (equalp (zcat committed (subseq *zstd-magic-octets* 0 2)) (file-octets path))))
    (fixture-dispose f)))

(test zstd-rejects-a-complete-frame-containing-a-torn-jsonl-record
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "complete-bad-jsonl" "/proj")))
    (write-log backend m (backend-log))
    (write-octets (log-path root "/proj" "complete-bad-jsonl" :zstd)
                  (compress-zstd-frame "{\"type\":\"turn/start\"")
                  :append t)
    (is (signalled-with "complete frame contains a torn JSONL record"
                        (lambda () (read-events-of backend "complete-bad-jsonl"))))
    (fixture-dispose f)))

(test zstd-a-read-rejects-a-present-artifact-that-carries-no-frame
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "raw-zero-frame" "/proj")))
    (write-log backend m (backend-log))
    ;; The path still exists, so zero frames is corruption rather than absence.
    (write-octets (log-path root "/proj" "raw-zero-frame" :zstd) (zbytes))
    (is (signalled-with "empty or header-less Zstandard session log"
                        (lambda () (read-events-of backend "raw-zero-frame"))))
    (fixture-dispose f)))

(test zstd-rejects-a-header-frame-that-is-not-exactly-one-header-line
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "two-lines" "/work")))
    (write-octets (log-path root "/work" "two-lines" :zstd)
                  (compress-zstd-frame
                   (concatenate 'string (json-stringify (to-header-line m)) (string #\Newline)
                                (json-stringify (turn-start 0)) (string #\Newline))))
    (is (signalled-with "first frame is not exactly one header line"
                        (lambda () (read-events-of backend "two-lines"))))
    (is (signalled-with "first frame is not exactly one header line"
                        (lambda () (session-persistence-list backend))))
    (fixture-dispose f)))

;;; ---------------------------------------------------------------------------
;;; Encoding selection
;;; ---------------------------------------------------------------------------

(test zstd-rejects-a-root-owned-by-the-opposite-encoding-in-both-directions
  (let* ((raw-root (make-scratch-dir))
         (raw (mount-jsonl :compression :none :root raw-root))
         (raw-backend (backend-fixture-backend raw)))
    (write-log raw-backend (meta-header "raw-log" "/proj") (backend-log))
    (fixture-dispose raw)
    (let ((as-zstd (mount-jsonl :compression :zstd :root raw-root)))
      (is (signalled-with "configured for compression"
                          (lambda () (session-persistence-list (backend-fixture-backend as-zstd)))))
      (fixture-dispose as-zstd)))
  (let* ((zstd-root (make-scratch-dir))
         (zstd (mount-jsonl :compression :zstd :root zstd-root))
         (zstd-backend (backend-fixture-backend zstd)))
    (write-log zstd-backend (meta-header "zstd-log" "/proj") (backend-log))
    (fixture-dispose zstd)
    (let ((as-raw (mount-jsonl :compression :none :root zstd-root)))
      (is (signalled-with "configured for compression"
                          (lambda () (session-persistence-list (backend-fixture-backend as-raw)))))
      (fixture-dispose as-raw))))

(test zstd-torn-prefix-recovery-failure-is-a-typed-degradation
  (let* ((f (mount-jsonl :compression :zstd))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (m (meta-header "typed-torn" "/proj")))
    (write-log backend m (backend-log))
    (let* ((path (log-path root "/proj" "typed-torn" :zstd))
           (committed (file-octets path)))
      ;; A torn frame whose compressed block is damaged is the case the recovery
      ;; path cannot decompress at all: the read still serves the committed
      ;; prefix, but the empty recovered tail is paired with a typed notification
      ;; instead of being silent.  (A short, clean truncation decodes to an empty
      ;; prefix without an error, so it would not exercise this path.)
      (let* ((body (compress-zstd-frame
                    (with-output-to-string (out)
                      (dotimes (index 8)
                        (format out "{\"i\":~D}~%" index)))))
             (torn (subseq body 0 11)))
        (setf (aref torn 7) (logxor (aref torn 7) #xff))
        (write-octets path torn :append t))
      (let ((seen nil))
        (handler-bind ((zstd-torn-prefix-degraded (lambda (condition)
                                                    (setf seen condition))))
          (let ((parsed (eikonal.harness.native.session-persistence-jsonl::%read-zstd-prefix
                         (file-octets path))))
            (is (typep seen 'zstd-torn-prefix-degraded))
            (is (eql :zstd-torn-prefix
                     (zstd-torn-prefix-degraded-code seen)))
            (is (= (length committed)
                   (zstd-torn-prefix-degraded-offset seen)))
            (is (eq seen (getf parsed :torn-recovery)))
            (is (same (backend-log) (getf parsed :events)))))))
    (fixture-dispose f)))
