;;;; dump-driver-tree.lisp --- write the standard driver's composed tree as data.
;;;;
;;;;   sbcl --non-interactive --load tools/dump-driver-tree.lisp            # print
;;;;   sbcl --non-interactive --load tools/dump-driver-tree.lisp -- --write # docs/
;;;;
;;;; RH2.6: the tree is built by code (boot/standard-driver/src/tree.lisp).  This
;;;; projection writes the rows for one deterministic configuration so a change in
;;;; the composition shows up as a diffable .sexp instead of only as Lisp.
;;;; It is a projection, not the source of truth: editing it changes nothing.
(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" *load-truename*))

(handler-bind ((warning #'muffle-warning))
  (asdf:load-system "eikonal.harness.boot.standard-driver"))

(defun normalize (value)
  "Page-safe value: pathnames to namestrings, functions to names."
  (cond
    ((stringp value) value)
    ((pathnamep value) (namestring value))
    ((functionp value) (or (and (symbolp value) (symbol-name value))
                           "anonymous"))
    ((consp value) (cons (normalize (car value)) (normalize (cdr value))))
    ((vectorp value) (map 'vector #'normalize value))
    (t value)))

(let* ((package (find-package "EIKONAL.HARNESS.BOOT.STANDARD-DRIVER"))
       (resolve (symbol-function (find-symbol "RESOLVE-CONFIG" package)))
       (rows (symbol-function (find-symbol "TREE-ROWS" package)))
       (flatten (symbol-function (find-symbol "FLATTEN-ROWS" package)))
       (host-omitted (symbol-value (find-symbol "+OMITTED-HOST-ROWS+" package)))
       (agent-omitted (symbol-value (find-symbol "+OMITTED-AGENT-ROWS+" package)))
       (config (funcall resolve
                        (list :workspace "/tmp/eikonal-driver-tree/workspace"
                              :home "/tmp/eikonal-driver-tree/home")))
       (tree (funcall rows config))
       (flat (funcall flatten tree))
       (facts (normalize
               (list :format 1
                     :row-count (length flat)
                     :host-omitted host-omitted
                     :agent-omitted agent-omitted
                     :rows tree))))
  (let ((path (merge-pathnames "docs/driver-tree.sexp" (uiop:getcwd)))
        (args (uiop:command-line-arguments)))
    (cond
      ((member "--write" args :test #'string=)
       (with-open-file (out path :direction :output :if-exists :supersede
                                 :external-format :utf-8)
         (let ((*print-pretty* t) (*print-readably* nil) (*print-case* :downcase))
           (write facts :stream out)
           (terpri out))))
      ((member "--check" args :test #'string=)
       ;; Compare the printed bytes, not READ objects: the file is printed with
       ;; *PRINT-CASE* :DOWNCASE, so reading it back would intern lowercase
       ;; symbols that are not EQ to the driver's own.
       (let ((expected (with-output-to-string (out)
                         (let ((*print-pretty* t) (*print-readably* nil)
                               (*print-case* :downcase))
                           (write facts :stream out)
                           (terpri out))))
             (existing (uiop:read-file-string path)))
         (if (string= expected existing)
             (format t "~&DRIVER-TREE-OK rows=~d~%" (length flat))
             (progn (format t "~&DRIVER-TREE-MISMATCH~%")
                    (uiop:quit 1))))))
    (format t "~&DRIVER-TREE rows=~d~%" (length flat))))
