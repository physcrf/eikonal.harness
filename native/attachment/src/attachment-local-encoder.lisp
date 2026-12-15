;;;; encoder.lisp --- the bounded external raster encoder
;;;;
;;;; Upstream reaches `sharp' (libvips) to decode and re-encode an image.  This
;;;; port keeps that work behind one deliberately small seam: a child process of
;;;; ImageMagick (`magick', or the ImageMagick 6 `convert' spelling), invoked
;;;; with fixed arguments, a resource time limit, and a wall-clock bound.  Every
;;;; input and output is a private temporary file; the source bytes never reach a
;;;; shell, and a failure is a condition rather than a crash.
;;;;
;;;; Only the two things the two callers need are exposed:
;;;;   IMAGE-ENCODING-LADDER  builds the lazy quality ladder (85, 75, 60) for
;;;;                          one prepared raster, choosing WebP for an alpha
;;;;                          source and JPEG otherwise.
;;;;   ENCODE-IMAGE-WITH-LADDER runs it and keeps the smallest output when no
;;;;                          quality fits the byte target.
;;;; The decoded candidate carries the facts PROBE-IMAGE reads from its header,
;;;; which is what lets the callers verify the encoder's output with the same
;;;; detector admission already trusts.
;;;;
;;;; A missing executable is not an encoder failure: `%require-image-encoder'
;;;; signals NATIVE-IMAGE-UNSUPPORTED-ERROR, which the store maps to the same
;;;; readable refusal it gave before an external encoder existed.

(in-package #:eikonal.harness.native.attachment-local)

;;; ---------------------------------------------------------------------------
;;; Locating the executable
;;; ---------------------------------------------------------------------------

(defparameter *image-encoder-program-names* '("magick" "convert")
  "The ImageMagick entry points tried in order on the executable search path.

`magick' is ImageMagick 7; `convert' is the ImageMagick 6 name still shipped by
some distributions.")

(defvar *image-encoder-executable* :unresolved
  "The resolved encoder executable, NIL when there is none, or :UNRESOLVED.

A caller may bind this to NIL to exercise the no-encoder refusal without
changing the machine's PATH.")

(defparameter *image-encoder-timeout-seconds* 30
  "Wall-clock bound for one encoder child process.

The harness's own pixel and byte limits already bound what a normal encode
does; this bound is what keeps a pathological input from occupying a worker
forever.")

(defun %executable-file-p (path)
  "Whether PATH names an existing non-directory file."
  (let ((truename (probe-file path)))
    (and truename (not (uiop:directory-pathname-p truename)))))

(defun %find-executable-on-path (name)
  "The first NAME in PATH, or NIL."
  (loop for entry in (uiop:split-string (or (uiop:getenv "PATH") "") :separator ":")
        for candidate = (and (plusp (length entry)) (join-path entry name))
        when (and candidate (%executable-file-p candidate))
            return candidate))

(defun image-encoder-executable ()
  "The ImageMagick executable this process will use, or NIL when none is found."
  (if (eq *image-encoder-executable* :unresolved)
      (setf *image-encoder-executable*
            (loop for name in *image-encoder-program-names*
                  for found = (%find-executable-on-path name)
                  when found return found))
      *image-encoder-executable*))

(defun image-encoder-available-p ()
  "Whether an external raster encoder is available on this machine."
  (not (null (image-encoder-executable))))

(defun %require-image-encoder (operation)
  "Signal the readable refusal when no encoder is installed, else answer NIL."
  (or (image-encoder-executable)
      (%native-image-unsupported operation)))

;;; ---------------------------------------------------------------------------
;;; A private scratch directory and a bounded child process
;;; ---------------------------------------------------------------------------

(defun %call-with-encoder-scratch (thunk)
  "Call THUNK with a fresh private directory, removing it afterwards."
  (let ((directory (join-path (namestring (uiop:temporary-directory))
                              (format nil "dsh-attachment-image-~a" (random-uuid)))))
    (ensure-directories directory #o700)
    (unwind-protect
         (funcall thunk directory)
      (ignore-errors
        (uiop:delete-directory-tree
         (uiop:ensure-directory-pathname directory)
         :validate t :if-does-not-exist :ignore)))))

(defun %read-file-or-empty (path)
  "PATH's complete octets, or an empty vector when it does not exist."
  (if (probe-file path)
      (with-open-file (stream path :element-type '(unsigned-byte 8))
        (let ((buffer (make-array (file-length stream)
                                  :element-type '(unsigned-byte 8))))
          (subseq buffer 0 (read-sequence buffer stream))))
      (make-array 0 :element-type '(unsigned-byte 8))))

(defun %write-file-octets (data path)
  "Write DATA's octets to PATH."
  (with-open-file (stream path :direction :output
                               :element-type '(unsigned-byte 8)
                               :if-exists :supersede
                               :if-does-not-exist :create)
    (write-sequence data stream)))

(defun %wait-for-encoder (process timeout-seconds)
  "Wait for PROCESS up to TIMEOUT-SECONDS, killing it when the bound expires.

Answers (VALUES EXIT-CODE TIMED-OUT-P)."
  (let* ((units internal-time-units-per-second)
         (deadline (+ (get-internal-real-time)
                      (round (* timeout-seconds units)))))
    (loop while (and (sb-ext:process-alive-p process)
                     (< (get-internal-real-time) deadline))
          do (sleep 0.01))
    (let ((timed-out (sb-ext:process-alive-p process)))
      (when timed-out
        (ignore-errors (sb-ext:process-kill process 15))
        (let ((grace (+ (get-internal-real-time) (round (* 1 units)))))
          (loop while (and (sb-ext:process-alive-p process)
                           (< (get-internal-real-time) grace))
                do (sleep 0.01))
          (when (sb-ext:process-alive-p process)
            (ignore-errors (sb-ext:process-kill process 9)))))
      ;; A child that was killed still has to be reaped before its exit status
      ;; can be read; PROCESS-WAIT does that and is harmless after a normal exit.
      (ignore-errors (sb-ext:process-wait process))
      (values (unless (sb-ext:process-alive-p process)
                (sb-ext:process-exit-code process))
              timed-out))))

(defun %run-image-encoder (executable arguments directory)
  "Run EXECUTABLE with ARGUMENTS and answer (VALUES EXIT-CODE TIMED-OUT-P STDERR).

Standard output and standard error are separate files in DIRECTORY, so a chatty
encoder can never fill a pipe the parent is not draining."
  (let ((output-path (join-path directory "stdout"))
        (error-path (join-path directory "stderr")))
    (let ((process (handler-case
                       (sb-ext:run-program executable arguments
                                           :search nil :wait nil
                                           :output output-path
                                           :error error-path)
                     (error (condition)
                       (error "The image encoder could not be started: ~a"
                              condition)))))
      (multiple-value-bind (exit-code timed-out)
          (%wait-for-encoder process *image-encoder-timeout-seconds*)
        (values exit-code timed-out (%read-file-or-empty error-path))))))

;;; ---------------------------------------------------------------------------
;;; One encode and the ladder over it
;;; ---------------------------------------------------------------------------

(defun %encoder-geometry (width height)
  "The ImageMagick geometry that fits WIDTHxHEIGHT inside without enlarging."
  (format nil "~dx~d>" width height))

(defun %image-encoder-coder (media-type)
  "The ImageMagick coder prefix for MEDIA-TYPE."
  (cond ((string= media-type "image/webp") "webp")
        ((string= media-type "image/jpeg") "jpeg")
        (t (error "Unsupported encoded image media type: ~a" media-type))))

(defun %encode-raster (data media-type quality geometry)
  "Decode DATA and encode one candidate as MEDIA-TYPE at QUALITY.

GEOMETRY is an ImageMagick resize geometry.  The source is auto-oriented, moved
into sRGB, resized with shrink-only semantics, stripped of metadata, and written
at 8 bits per channel.  Answers the candidate plist with its complete bytes and
the header facts of those bytes."
  (let ((executable (%require-image-encoder "image encoding")))
    (%call-with-encoder-scratch
     (lambda (directory)
       (let* ((input-path (join-path directory "input"))
              (output-path (join-path directory "output"))
              (coder (%image-encoder-coder media-type))
              (arguments
                (append
                 (list "-limit" "time" "25"
                       ;; [0] selects the first frame, so an animated source
                       ;; becomes the single frame the canonical form requires.
                       (format nil "~a[0]" input-path)
                       "-auto-orient"
                       "-colorspace" "sRGB"
                       "-resize" geometry
                       "-strip"
                       "-depth" "8"
                       "-quality" (princ-to-string quality))
                 (when (string= media-type "image/webp")
                   ;; Fixed lossy-WebP effort, matching upstream's WEBP_ENCODING_EFFORT.
                   (list "-define" "webp:method=0"))
                 (list (format nil "~a:~a" coder output-path)))))
         (%write-file-octets data input-path)
         (multiple-value-bind (exit-code timed-out stderr)
             (%run-image-encoder executable arguments directory)
           (unless (and (eql exit-code 0) (not timed-out) (probe-file output-path))
             (error "The image encoder failed (exit ~s~:[~;; timed out~]): ~a"
                    exit-code timed-out
                    (string-trim '(#\Space #\Newline #\Return) stderr)))
           (let* ((encoded (%read-file-or-empty output-path)))
             (when (zerop (length encoded))
               (error "The image encoder produced no output."))
             (let ((facts (probe-image encoded)))
               (unless (string= (detected-image-media-type facts) media-type)
                 (error "The image encoder produced ~a instead of ~a."
                        (detected-image-media-type facts) media-type))
               (list :data encoded
                     :media-type (detected-image-media-type facts)
                     :width (detected-image-width facts)
                     :height (detected-image-height facts)
                     :has-alpha (detected-image-has-alpha facts))))))))))

(defun image-encoding-ladder (data geometry has-alpha)
  "A vector of lazy candidates for DATA under GEOMETRY.

An alpha source uses WebP, anything else JPEG; each candidate carries one
quality from +IMAGE-ENCODING-QUALITIES+, highest first."
  (let ((media-type (if has-alpha "image/webp" "image/jpeg")))
    (map 'vector
         (lambda (quality)
           (lambda ()
             (%encode-raster data media-type quality geometry)))
         +image-encoding-qualities+)))

(defun encode-image-with-ladder (data geometry has-alpha max-bytes)
  "Run the quality ladder for DATA and answer the chosen candidate plist.

The first candidate within MAX-BYTES wins; when every quality exceeds it, the
smallest completed output is kept, exactly as ENCODE-FIRST-WITHIN-LIMIT defines."
  (let ((encoded (encode-first-within-limit
                  (image-encoding-ladder data geometry has-alpha)
                  max-bytes)))
    (if (is-exhausted-encoding encoded)
        (exhausted-encoding-smallest encoded)
        encoded)))
