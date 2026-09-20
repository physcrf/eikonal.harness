;;;; suite.lisp --- the test suite, its fixtures, and its entry point

(in-package #:cordis-include/tests)

(def-suite include-suite
  :description "Common Lisp port of the Cordis file-backed loader subtree.")

(in-suite include-suite)

(defvar *directory* nil
  "Scratch directory the file-backed tests write their configuration files in.

Bound by RUN-TESTS, which also removes it again.")

(defvar *root* nil
  "The context the current include was mounted under, for reading the log buffer.")

(defun write-config-file (file content)
  "Write CONTENT to FILE, the way an editor rewrites a configuration file."
  (with-open-file (stream file :direction :output :if-exists :supersede
                                    :if-does-not-exist :create)
    (write-string content stream))
  file)

(defmacro with-config-file ((variable content) &body body)
  "Bind VARIABLE to the namestring of a fresh configuration file holding CONTENT."
  `(let ((,variable (namestring (merge-pathnames "config.lisp" *directory*))))
     (write-config-file ,variable ,content)
     ,@body))

(defun mount-include (config &optional root)
  "Mount an include with CONFIG under ROOT, or under a fresh context, and return its fiber.

The include is loaded as the plugin of a loader entry, which is how a configuration
mounts one and what makes its rows reachable as that entry's subtree.  A test that
expects the include to fail reads the condition back from the returned fiber, which
is where the loader puts a plugin body that signalled."
  (let* ((root (or root (cordis:make-context)))
         (loader (cordis-loader:make-loader root))
         (id (entry-tree-create loader (list :id "include" :name "include"
                                             :config config))))
    (entry-fiber (entry-tree-resolve loader id))))

(defmacro with-include ((variable config) &body body)
  "Bind VARIABLE to an include mounted on a fresh loader with CONFIG."
  `(let* ((*root* (cordis:make-context))
          (fiber (mount-include ,config *root*)))
     (let ((,variable (entry-subtree (fiber-entry fiber))))
       ,@body)))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let ((*directory* (uiop:ensure-directory-pathname
                      (format nil "/tmp/cordis-include-~a/" (random 1000000)))))
    (ensure-directories-exist *directory*)
    (unwind-protect
         (let* ((results (run 'include-suite))
                (passed (results-status results)))
           (explain! results)
           (format t "~&~:[FAILED~;PASSED~]: Cordis include Common Lisp port~%" passed)
           (unless passed
             (error "cordis-include test suite failed"))
           t)
      (uiop:delete-directory-tree *directory* :validate t :if-does-not-exist :ignore))))
