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

(let* ((root (format nil "/tmp/dsh-capabilities-~a" (get-universal-time)))
       (output (merge-pathnames "docs/capabilities.sexp" *repo-root*)))
  (ensure-directories-exist (merge-pathnames "skills/" root))
  (multiple-value-bind (ctx path)
      (eikonal.harness.boot.standard-driver:boot-tree
       (eikonal.harness.boot.standard-driver:resolve-config
        (list :workspace root :home root)))
    (unwind-protect
         (let* ((registry (cordis:context-get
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
           (with-open-file (stream output :direction :output :if-exists :supersede)
             (let ((*print-pretty* t) (*print-case* :downcase))
               (prin1 (list :tool_count (length rows) :tools rows)
                      stream)
               (terpri stream)))
           (format t "~&CAPABILITIES-EXPORTED ~d -> ~a~%" (length rows) output))
      (eikonal.harness.boot.standard-driver:dispose-tree ctx path))))
