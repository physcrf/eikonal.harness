;;;; build.lisp --- saving the executable images
;;;;
;;;; BUILD-IMAGE loads the systems once, records which kind of image is being
;;;; saved, optionally loads Slynk for the dev variant, and calls
;;;; `sb-ext:save-lisp-and-die' with ENTRY-POINT as the toplevel.  Everything the
;;;; image does at startup is already compiled into it; neither ASDF nor a
;;;; compiler is on the startup path.
;;;;
;;;; The two variants are one build with one flag:
;;;;
;;;;   prod  no Slynk, production debug policy, reports and exits
;;;;   dev   Slynk loaded when the build host has it, debug policy, holds after
;;;;         a successful boot unless --once
;;;;
;;;; Compression is off: the baseline is cold-start latency, and an uncompressed
;;;; core is the faster start.  IMAGE-COMPRESSION can be passed when image size
;;;; matters more.

(in-package #:eikonal.harness.boot.delivery)

(defun checkout-root ()
  "This checkout's root directory.

The delivery system lives in `<root>/boot/delivery/', so two parents up from the
system's source directory is the checkout the image belongs to."
  (uiop:pathname-parent-directory-pathname
   (uiop:pathname-parent-directory-pathname
    (asdf:system-source-directory "eikonal.harness.boot.delivery"))))

(defun default-image-path (kind)
  "Where BUILD-IMAGE writes the KIND image when no output is stated."
  (merge-pathnames (if (eq kind :dev)
                       "build/eikonal-harness-dev"
                       "build/eikonal-harness")
                   (checkout-root)))

(defun %built-at-string ()
  "The build timestamp --version prints, as a stable readable string."
  (multiple-value-bind (second minute hour day month year)
      (get-decoded-time)
    (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0d"
            year month day hour minute second)))

(defun %slynk-present-p ()
  "Whether the build host's ASDF can find Slynk."
  (handler-case (and (asdf:find-system "slynk" nil) t)
    (error () nil)))

(defun %load-slynk ()
  "Load Slynk for a dev image when it is installed.  Answer whether it loaded.

A build host without Slynk still produces a working dev image; `--slynk' then
reports the absence at run time.  This keeps the build reproducible on a host
whose Quicklisp does not carry Slynk."
  (if (%slynk-present-p)
      (handler-case
          (progn
            (asdf:load-system "slynk")
            (format t "~&build: slynk loaded~%")
            t)
        (error (condition)
          (format *error-output* "~&build: slynk failed to load: ~a~%" condition)
          nil))
      (progn
        (format t "~&build: slynk is not installed; dev image built without it~%")
        nil)))

(defun build-image (kind &key output (compression nil))
  "Save an executable image of KIND (`:PROD' or `:DEV') to OUTPUT.

KIND selects the startup defaults recorded in the image and whether Slynk is
loaded; OUTPUT defaults to `build/eikonal-harness[-dev]' in this checkout.  This
function does not return: `sb-ext:save-lisp-and-die' replaces the process.  The
saved image's toplevel is ENTRY-POINT."
  (unless (member kind '(:prod :dev))
    (error "image kind must be :prod or :dev; got ~s" kind))
  (asdf:load-system "eikonal.harness.boot.delivery")
  (let* ((slynk (and (eq kind :dev) (%load-slynk)))
         (output (or output (default-image-path kind)))
         (output (if (stringp output)
                     (merge-pathnames output (checkout-root))
                     output)))
    (setf *image-kind* kind
          *image-build-info* (list :kind kind
                                   :version +version+
                                   :slynk (and slynk t)
                                   :built-at (%built-at-string)))
    ;; A production image is hardened before it is saved; the dev image keeps
    ;; its native packages writable for Slynk sessions.
    (when (eq kind :prod)
      (let ((locked (lock-native-packages)))
        (format t "~&build: locked ~d native package~:p~%" (length locked))))
    (ensure-directories-exist output)
    (format t "~&build: saving ~(~a~) image to ~a (slynk=~a compression=~a)~%"
            kind output (if slynk "yes" "no") compression)
    (force-output)
    (sb-ext:save-lisp-and-die output
                              :executable t
                              :toplevel #'entry-point
                              :save-runtime-options t
                              :compression compression)))

(defun build-prod-image (&key output (compression nil))
  "Save the production image: no Slynk, production policy, report and exit."
  (build-image :prod :output output :compression compression))

(defun build-dev-image (&key output (compression nil))
  "Save the development image: Slynk when present, debug policy, holds by default."
  (build-image :dev :output output :compression compression))
