;;;; response.lisp --- the HTTP answer of an image route

(in-package #:eikonal.harness.util.plugin-detail)

(defparameter +failure-statuses+
  '((:too-large . 413) (:network . 502) (:denied . 403) (:git-unavailable . 503) (:invalid . 400))
  "HTTP status of each detail failure.")

(defparameter +image-security-headers+
  '(("X-Content-Type-Options" . "nosniff")
    ("Content-Security-Policy" . "sandbox; default-src 'none'; style-src 'unsafe-inline'"))
  "The headers every image answer carries.

An SVG opened directly would otherwise run scripts on the authenticated API origin,
which is why the sandbox policy rides on the 404 and failure answers too.")

(defstruct (image-body (:constructor make-image-body (bytes media-type)))
  "An image read beside a detail document: its BYTES and MEDIA-TYPE."
  (bytes nil)
  (media-type nil))

(defun detail-image-response (outcome cache-control)
  "The answer of an image route.

OUTCOME is a DETAIL-IMAGE, NIL when there is none, or a failure reason keyword.
Answers `(:STATUS … :HEADERS … :BODY …)': the image with CACHE-CONTROL, 404 for
none, or the failure's status with its reason as the body.  Only an image is
cacheable."
  (cond
    ((image-body-p outcome)
     (list :status 200
           :headers (append (list (cons "Content-Type" (image-body-media-type outcome))
                                  (cons "Cache-Control" cache-control))
                            +image-security-headers+)
           :body (image-body-bytes outcome)))
    ((null outcome)
     (list :status 404
           :headers (append (list (cons "Content-Type" "text/plain; charset=utf-8")
                                  (cons "Cache-Control" "no-store"))
                            +image-security-headers+)
           :body "not found"))
    (t
     (list :status (or (cdr (assoc outcome +failure-statuses+)) 400)
           :headers (append (list (cons "Content-Type" "text/plain; charset=utf-8")
                                  (cons "Cache-Control" "no-store"))
                            +image-security-headers+)
           :body (string-downcase (string outcome))))))

