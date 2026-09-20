;;;; include.lisp --- the file-backed tree

(in-package #:cordis-include/tests)

(in-suite include-suite)

(defvar *started* '()
  "What the rows of an included file started with, most recent first.")

(cordis:defplugin include-probe () (ctx config)
  (declare (ignore ctx))
  (push (list :started config) *started*))

(defun capture-warnings (box)
  "An exporter recording every message's arguments in the car of BOX.

The default exporter stops at INFO, which is below WARN, so a test that wants to see
a warning has to install one that reaches it."
  (let ((levels (make-hash-table)))
    (setf (gethash :default levels) cordis:+log-warn+)
    (cordis:make-exporter :levels levels
                          :export-fn (lambda (message)
                                       (push (format nil "~a"
                                                     (cordis:message-args message))
                                             (car box))))))

;;; ---------------------------------------------------------------------------
;;; Mounting a file
;;; ---------------------------------------------------------------------------

(test an-include-mounts-the-entries-its-file-holds
  (with-config-file (file "((:id \"a\" :name \"include-probe\" :config (:level 1)))")
    (with-include (include (list :path file))
      (is (typep include 'include))
      ;; the row is an entry of the include's own tree, and it started; its id is
      ;; prefixed by the entry that mounted the include, as a nested loader's is
      (is (equal "include:a" (entry-id (entry-tree-resolve include "a"))))
      (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve include "a")))))
      (is (equal '(:level 1) (second (first *started*)))))))

(test a-missing-file-is-written-from-the-initial-list
  (let ((file (namestring (merge-pathnames "fresh.lisp" *directory*))))
    (with-include (include (list :path file
                                 :initial '((:id "a" :name "include-probe"))))
      (is (uiop:file-exists-p file))
      (is (not (null (entry-tree-resolve include "a"))))
      ;; what was written is what this port reads back
      (is (equal '((:id "a" :name "include-probe")) (include-data include))))))

(test a-missing-file-without-an-initial-list-fails-its-fiber
  ;; The loader reports a plugin body that signals on the fiber rather than letting
  ;; it out of CONTEXT-PLUGIN, so the test reads the failure back from there.
  (let ((file (namestring (merge-pathnames "absent.lisp" *directory*))))
    (is (eq :failed (cordis:fiber-state (mount-include (list :path file)))))
    (is (search "config file not found"
                (princ-to-string (cordis:fiber-error (mount-include (list :path file))))))))

(test a-file-that-is-not-a-list-of-entries-is-refused
  ;; A plist is a list too, so the shape that is refused is a list whose elements are
  ;; not rows.
  (with-config-file (file "(:id \"a\" :name \"include-probe\")")
    (let ((fiber (mount-include (list :path file))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (search "top-level list of entries"
                  (princ-to-string (cordis:fiber-error fiber)))))))

(test an-extension-this-port-cannot-write-is-refused
  (let ((file (namestring (merge-pathnames "config.yaml" *directory*))))
    (let ((fiber (mount-include (list :path file))))
      (is (eq :failed (cordis:fiber-state fiber)))
      (is (search "is not supported" (princ-to-string (cordis:fiber-error fiber)))))))

;;; ---------------------------------------------------------------------------
;;; Keeping the file and the tree in step
;;; ---------------------------------------------------------------------------

(test an-include-persists-its-entries-back-to-the-file
  ;; The loader calls the tree's persist hook whenever an entry changes, which is
  ;; how the file stays in step with the running tree.
  (with-config-file (file "((:id \"a\" :name \"include-probe\"))")
    (with-include (include (list :path file))
      (entry-tree-update include "a" '(:disabled t))
      (is (search ":DISABLED T" (uiop:read-file-string file)))
      ;; and what was written parses back as the entry that produced it
      (include-read include t)
      (is (equal '((:id "a" :name "include-probe" :disabled t))
                 (include-data include))))))

(test a-file-this-process-cannot-write-is-marked-readonly
  ;; The access check is an append-open, so the test takes the write bit away and
  ;; puts it back.  It runs as an ordinary user: a root writes through a 0444 file
  ;; and would see nothing at all.
  (with-config-file (file "((:id \"a\" :name \"include-probe\"))")
    (with-include (writable (list :path file))
      ;; a writable file is not marked, or the check would be marking everything
      (is (not (include-readonly writable))))
    (sb-posix:chmod file #o444)
    (unwind-protect
         (with-include (include (list :path file))
           ;; a read-only file still mounts the rows it holds
           (is (include-readonly include))
           (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve include "a")))))
           ;; and a write-back is refused before the file is touched
           (is (search "readonly"
                       (princ-to-string
                        (handler-case (progn (entry-tree-update include "a" '(:disabled t)) nil)
                          (error (condition) condition)))))
           (is (equal "((:id \"a\" :name \"include-probe\"))"
                      (uiop:read-file-string file))))
      (sb-posix:chmod file #o644))))

(test an-include-refreshes-when-the-file-changes
  (with-config-file (file "((:id \"a\" :name \"include-probe\"))")
    (with-include (include (list :path file))
      (setf *started* '())
      ;; rewrite the file the way an editor would, then ask for a reload
      (write-config-file file
                         "((:id \"a\" :name \"include-probe\" :config (:level 2)))")
      (include-refresh include)
      (is (equal '(:level 2)
                 (getf (entry-options (entry-tree-resolve include "a")) :config)))
      (is (not (null *started*)))
      ;; an unchanged file is not applied again
      (setf *started* '())
      (include-refresh include)
      (is (null *started*)))))

(test a-broken-reload-keeps-the-running-tree
  (with-config-file (file "((:id \"a\" :name \"include-probe\"))")
    (with-include (include (list :path file))
      (let ((box (list nil)))
        (cordis:logger-service-add-exporter *root* (capture-warnings box))
        (write-config-file file "((:id \"a\" ")        ; truncated mid-edit
        (include-refresh include)
        ;; the row is still running, and the failure was reported
        (is (eq :active (cordis:fiber-state (entry-fiber (entry-tree-resolve include "a")))))
        (is (some (lambda (text) (search "keeping the running tree" text)) (car box)))))))

(test a-nested-include-resolves-its-path-against-the-outer-one
  ;; The original chains a base URL through contexts; here the enclosing tree is
  ;; what a relative path is read against.
  (write-config-file (namestring (merge-pathnames "inner.lisp" *directory*))
                     "((:id \"b\" :name \"include-probe\"))")
  (with-config-file (file "((:id \"nested\" :name \"include\" :config (:path \"inner.lisp\")))")
    (with-include (include (list :path file))
      ;; the nested include mounted the row its own file holds.  Its id chains
      ;; through the entry that mounted the outer include, while resolving it starts
      ;; from the tree a caller holds
      (is (equal "include:nested:b" (entry-id (entry-tree-resolve include "nested:b"))))
      (is (= 2 (length (entry-tree-entries include)))))))

;;; ---------------------------------------------------------------------------
;;; Configuration expressions
;;; ---------------------------------------------------------------------------

(test a-row-expression-stays-literal-until-the-row-runs
  ;; An include is an entry carrier, so the loader leaves its own config alone; the
  ;; row's fiber is what evaluates the expression, in the row's own context.
  (setf (uiop:getenv "CORDIS_INCLUDE_PROBE") "probe")
  (with-config-file
      (file "((:id \"a\" :name \"include-probe\" :config (:value (:expr (env \"CORDIS_INCLUDE_PROBE\")))))")
    (setf *started* '())
    (with-include (include (list :path file))
      (is (equal '(:value "probe") (second (first *started*))))
      ;; and the parsed file keeps the node, which is what a write-back preserves
      (is (expr-p (getf (getf (first (include-data include)) :config) :value))))))
