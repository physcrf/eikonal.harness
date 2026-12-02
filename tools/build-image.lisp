;;;; build-image.lisp --- save the harness as an executable image
;;;;
;;;;   tools/build-image.sh [--prod|--dev] [--output PATH] [--compression]
;;;;
;;;; The wrapper sets the three environment variables this file reads and then
;;;; runs this file with SBCL.  Building is the only part of the image story that
;;;; uses ASDF; the saved image's startup path does not (see
;;;; docs/image-deployment.md).

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))

(defun image-kind-from-environment ()
  "IMAGE_KIND as :PROD or :DEV, defaulting to :PROD."
  (let ((raw (uiop:getenv "IMAGE_KIND")))
    (cond ((or (null raw) (string= "" raw)) :prod)
          ((string-equal raw "prod") :prod)
          ((string-equal raw "dev") :dev)
          (t (error "IMAGE_KIND must be prod or dev; got ~s" raw)))))

(defun image-compression-from-environment ()
  "IMAGE_COMPRESSION as a boolean, defaulting to NIL (an uncompressed core)."
  (let ((raw (uiop:getenv "IMAGE_COMPRESSION")))
    (and raw (member raw '("1" "t" "true" "yes") :test #'string-equal) t)))

(let* ((kind (image-kind-from-environment))
       (output (uiop:getenv "IMAGE_OUTPUT"))
       (output (and output (plusp (length output)) (uiop:parse-native-namestring output))))
  (asdf:load-system "eikonal.harness.boot.delivery")
  ;; The call is resolved by name because SBCL may read the whole file before
  ;; running LOAD-SYSTEM, so a package-qualified symbol here could be read before
  ;; the delivery package exists.
  (let ((build (find-symbol "BUILD-IMAGE" "EIKONAL.HARNESS.BOOT.DELIVERY")))
    (unless (and build (fboundp build))
      (error "eikonal.harness.boot.delivery:BUILD-IMAGE is not loaded"))
    (funcall build
             kind
             :output output
             :compression (image-compression-from-environment))))
