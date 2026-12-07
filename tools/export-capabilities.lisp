;;;; export-capabilities.lisp --- write the harness tool-capability snapshot
;;;;
;;;; Run with: sbcl --non-interactive --load tools/export-capabilities.lisp
;;;; The snapshot is the harness side of the cross-repo capability parity audit:
;;;; one row per tool registered anywhere in the standard tree's tool runtime,
;;;; with the model-facing name, description, and parameter schema.

(load "/home/crf/.quicklisp/setup.lisp")
(asdf:initialize-output-translations
 '(:output-translations (t ("/tmp/asdf-cache-ek/" :implementation :**/ :*.*.*))
   :ignore-inherited-configuration))
(let* ((script (or *load-truename* *default-pathname-defaults*))
       (repo (uiop:pathname-parent-directory-pathname
              (uiop:pathname-directory-pathname script))))
  (push repo asdf:*central-registry*)
  (defparameter *repo-root* repo))

(asdf:load-system "eikonal.harness.boot.standard-driver")

(defparameter +capability-safety+
  '(("ask_user_question" . :read)
    ("bash" . :execute)
    ("create_goal" . :write)
    ("edit" . :write)
    ("exit_plan_mode" . :write)
    ("get_goal" . :read)
    ("glob" . :read)
    ("grep" . :read)
    ("job_kill" . :execute)
    ("job_list" . :read)
    ("job_output" . :read)
    ("present" . :write)
    ("read" . :read)
    ("read_image" . :read)
    ("skill" . :read)
    ("todo_write" . :write)
    ("update_goal" . :write)
    ("web_fetch" . :network)
    ("web_search" . :network)
    ("working_directory" . :write)
    ("write" . :write))
  "The safety class of every standard-tree tool, by model-facing name.

The class states what a call can touch: `:read' observes, `:write' changes
durable or session state, `:execute' runs a subprocess or signal, and `:network'
leaves the host.  A tool without a row is an authoring error in the exporter, not
a default: a new tool must state its class here before the snapshot can build.")

(defun capability-safety (name)
  "The safety class NAME declares, signalling when the table lacks it."
  (or (cdr (assoc name +capability-safety+ :test #'equal))
      (error "export-capabilities: no safety class for tool ~s" name)))

(defun generate-capabilities ()
  "Boot the standard tree and answer the capability plist it registers."
  (let* ((root (format nil "/tmp/dsh-capabilities-~a-~a"
                       (get-universal-time) (random 1000000)))
         (output (merge-pathnames "docs/capabilities.sexp" *repo-root*)))
    (ensure-directories-exist (merge-pathnames "skills/" root))
    (multiple-value-bind (ctx path)
        (eikonal.harness.boot.standard-driver:boot-tree
         (eikonal.harness.boot.standard-driver:resolve-config
          (list :workspace root :home root)))
      (unwind-protect
           (let* ((registry (host:context-get
                             ctx eikonal.harness.native.tools:+tool-runtime-service-name+))
                  (schemas (eikonal.harness.native.tools:tool-runtime-all-schemas registry))
                  (rows (sort (map 'list
                                   (lambda (schema)
                                     (let ((name (getf schema :name)))
                                       (list :name name
                                             :safety (capability-safety name)
                                             :approval :deployment
                                             :description (getf schema :description)
                                             :parameters (getf schema :parameters))))
                                   schemas)
                              #'string< :key (lambda (row) (getf row :name)))))
             (list :tool_count (length rows) :tools rows))
        (eikonal.harness.boot.standard-driver:dispose-tree ctx path)))))

(defun write-capabilities (value)
  (let ((output (merge-pathnames "docs/capabilities.sexp" *repo-root*)))
    (with-open-file (stream output :direction :output :if-exists :supersede)
      (let ((*print-pretty* t) (*print-case* :downcase))
        (prin1 value stream)
        (terpri stream)))
    value))

(defun read-capabilities ()
  (with-open-file (stream (merge-pathnames "docs/capabilities.sexp" *repo-root*))
    (read stream)))

(defun check-capabilities ()
  "Regenerate and compare with the checked-in snapshot; answer the mismatch."
  (let ((generated (generate-capabilities))
        (stored (read-capabilities)))
    ;; EQUALP: EQUAL does not descend into general vectors, and the parameter
    ;; schemas carry vectors (#("label") and friends).  Everything here is data
    ;; (strings, keywords, lists, vectors), so EQUALP's extra leniency is safe.
    (cond ((equalp generated stored)
           (format t "~&CAPABILITIES-OK ~d tools~%" (getf generated :tool_count))
           0)
          (t
           (format t "~&CAPABILITIES-MISMATCH~%")
           (loop for g in (getf generated :tools)
                 for s in (getf stored :tools)
                 unless (equalp g s)
                   do (progn
                        (format t "~&  first differing tool: ~s~%"
                                (getf g :name))
                        (loop for (key gv) on g by #'cddr
                              for sv = (getf s key)
                              unless (equalp gv sv)
                                do (format t "~&    key ~s differs~%" key))
                        (return)))
           1))))

(unless (member :eikonal-capabilities-loaded *features*)
 (let ((arguments (uiop:command-line-arguments)))
  (cond ((member "--check" arguments :test #'string=)
         (uiop:quit (check-capabilities)))
        (t
         (let ((value (generate-capabilities)))
           (write-capabilities value)
           (format t "~&CAPABILITIES-EXPORTED ~d~%"
                   (getf value :tool_count)))))))
