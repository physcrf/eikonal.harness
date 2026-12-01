;;;; ci-setup.lisp --- install the Quicklisp systems the checkout needs
;;;;
;;;; Run after tools/ci-install-quicklisp.sh.  It loads the checkout's
;;;; bootstrap, verifies the pinned dist, and quickloads every third-party
;;;; system named by the .asd files.  The local eikonal.harness.* systems are
;;;; then loaded through the source registry bootstrap already registered, so
;;;; a missing Quicklisp dependency fails here rather than inside a suite.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))

(defparameter *ci-dist*
  (string-trim '(#\Space #\Tab #\Newline #\Return)
               (uiop:read-file-string
                (merge-pathnames "quicklisp-dist.txt"
                                 (directory-namestring *load-truename*))))
  "The distribution tools/ci-install-quicklisp.sh installed.")

(unless (string= *ci-dist* (ql:dist-version "quicklisp"))
  (error "ci-setup: Quicklisp dist is ~a, expected ~a"
         (ql:dist-version "quicklisp") *ci-dist*))

(defparameter *ci-dependencies*
  '("alexandria"
    "babel"
    "bordeaux-threads"
    "cffi"
    "chipz"
    "chunga"
    "cl-ppcre"
    "cl-quickcheck"
    "closer-mop"
    "com.inuoe.jzon"
    "dexador"
    "fiveam"
    "lparallel"
    "plump"
    "serapeum"
    "trivia"
    "usocket")
  "Third-party systems the production and test .asd files name.

The sb-* and uiop systems are part of SBCL/ASDF; the cordis/schemastery/
cosmokit systems are in this checkout and are loaded through the source
registry.  Keep this list alphabetical and update it when a production or
test .asd starts naming a new Quicklisp system.")

(ql:quickload *ci-dependencies* :silent t :prompt nil)
(asdf:load-system "eikonal.harness")
(asdf:load-system "eikonal.harness.host")

(format t "~&CI-SETUP-OK dist=~a~%" *ci-dist*)
