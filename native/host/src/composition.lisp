;;;; composition.lisp --- the source-level harness composition macro
;;;;
;;;; A harness composition is trusted source code, but the loader still mounts a
;;;; row tree: dynamic rows, patches, and service reload operate on that tree.
;;;; DEFHARNESS closes the gap between the two.  The composition is written as
;;;; rows at definition time and checked there (string ids, unique ids, symbol
;;;; constructors, known options); the expansion is a DEFUN that answers the row
;;;; list for one resolved configuration.  Dependencies stay on the service
;;;; classes, so a row carries only the id, constructor, and per-deployment
;;;; config the loader needs.

(in-package #:eikonal.harness.native.host)

(defun %defharness-list-p (value)
  "Whether VALUE is a proper list."
  (and (listp value)
       (handler-case (progn (length value) t)
         (error () nil))))

(defun %defharness-row (form ids)
  "Expand one (:ROW ...) clause into a row-plist form.

IDS is a hash table of the ids already seen in this harness, so a duplicate is
refused at macroexpansion rather than discovered as two entries at mount time."
  (unless (and (%defharness-list-p form)
               (eq (first form) :row)
               (>= (length form) 3))
    (error "DEFHARNESS: malformed :ROW form ~s" form))
  (destructuring-bind (id constructor &rest options) (rest form)
    (unless (and (stringp id) (plusp (length id)))
      (error "DEFHARNESS: :ROW id must be a non-empty string; got ~s" id))
    (flet ((constructor-p (symbol)
             (and symbol (symbolp symbol) (not (keywordp symbol)))))
      (unless (or (constructor-p constructor)
                  (and (consp constructor)
                       (%defharness-list-p constructor)
                       (every #'constructor-p constructor)))
        (error "DEFHARNESS: :ROW ~s constructor must be a non-keyword symbol or a non-empty list of them; got ~s"
               id constructor)))
    (unless (evenp (length options))
      (error "DEFHARNESS: :ROW ~s options must be keyword/value pairs; got ~s"
             id options))
    (when (gethash id ids)
      (error "DEFHARNESS: duplicate row id ~s" id))
    (setf (gethash id ids) t)
    (let ((name "native-context-plugin")
          (service-config nil)
          (service-config-p nil)
          (provide nil)
          (provide-p nil)
          (inject nil)
          (inject-p nil)
          (publishes nil)
          (publishes-p nil)
          (seen '()))
      (loop for (key value) on options by #'cddr
            do (when (member key seen :test #'eq)
                 (error "DEFHARNESS: :ROW ~s repeats option ~s" id key))
               (push key seen)
               (case key
                 (:name (setf name value))
                 (:service-config (setf service-config value service-config-p t))
                 (:provide (setf provide value provide-p t))
                 (:inject (setf inject value inject-p t))
                 (:publishes (setf publishes value publishes-p t))
                 (otherwise
                  (error "DEFHARNESS: :ROW ~s has unknown option ~s" id key))))
      `(list :id ,id
             :name ,name
             :config (list :services
                           (vector ,@(mapcar (lambda (constructor)
                                               `',constructor)
                                             (if (consp constructor)
                                                 constructor
                                                 (list constructor))))
                           ,@(when provide-p `(:provide ,provide))
                           ,@(when service-config-p
                               `(:config ,service-config)))
             ,@(when inject-p `(:inject ,inject))
             ,@(when publishes-p `(:publishes ,publishes))))))

(defun %defharness-group (form ids)
  "Expand one (:GROUP ...) clause into a group-row form.

The group id and every child id share IDS with the surrounding harness, so no
two entries can collide.  Children may be rows or further groups."
  (unless (and (%defharness-list-p form)
               (eq (first form) :group)
               (>= (length form) 3))
    (error "DEFHARNESS: malformed :GROUP form ~s" form))
  (destructuring-bind (id &rest clauses) (rest form)
    (unless (and (stringp id) (plusp (length id)))
      (error "DEFHARNESS: :GROUP id must be a non-empty string; got ~s" id))
    (when (gethash id ids)
      (error "DEFHARNESS: duplicate row id ~s" id))
    (setf (gethash id ids) t)
    (let ((isolate nil)
          (isolate-p nil)
          (children '()))
      (dolist (clause clauses)
        (cond
          ((and (%defharness-list-p clause)
                (eq (first clause) :isolate))
           (when isolate-p
             (error "DEFHARNESS: group ~s repeats :ISOLATE" id))
           (unless (= 2 (length clause))
             (error "DEFHARNESS: group ~s has a malformed :ISOLATE clause ~s"
                    id clause))
           (setf isolate (second clause) isolate-p t))
          ((and (%defharness-list-p clause)
                (eq (first clause) :row))
           (push (%defharness-row clause ids) children))
          ((and (%defharness-list-p clause)
                (eq (first clause) :group))
           (push (%defharness-group clause ids) children))
          (t
           (error "DEFHARNESS: group ~s has an unknown clause ~s" id clause))))
      (unless children
        (error "DEFHARNESS: group ~s has no children" id))
      `(list :id ,id
             :name "group"
             :group t
             ,@(when isolate-p `(:isolate ,isolate))
             :config (list ,@(nreverse children))))))

(defmacro defharness (name lambda-list &body body)
  "Define NAME as a harness composition tree over LAMBDA-LIST's configuration.

LAMBDA-LIST must be a one-variable list.  BODY begins with an optional
docstring, then at most one `(:BIND ((VAR FORM) ...))' clause and one or more
row or group clauses.  A row clause is

    (:row ID CONSTRUCTOR
     [:name FORM] [:service-config FORM] [:provide FORM]
     [:inject FORM] [:publishes FORM])

and a group clause is

    (:group ID [:isolate FORM] CHILD-CLAUSE...)

where a child is a row or another group.  IDs must be non-empty strings and
unique across the harness; CONSTRUCTOR is a non-keyword symbol or a non-empty
list of them for a multi-service bundle.  SERVICE-CONFIG is the configuration
handed to the constructors; PROVIDE is the bundle's publish spec (an explicit
NIL is kept); INJECT and PUBLISHES are row-level options.

The macro checks the composition at macroexpansion and expands into a DEFUN that
returns the row list the loader mounts.  The rows remain data because dynamic
rows, patches, and reload operate on the tree; dependencies are on service
instances, not rows."
  (unless (and (symbolp name) (not (keywordp name)))
    (error "DEFHARNESS: NAME must be a non-keyword symbol; got ~s" name))
  (unless (and (%defharness-list-p lambda-list)
               (= 1 (length lambda-list))
               (symbolp (first lambda-list)))
    (error "DEFHARNESS: expected a one-variable lambda list; got ~s" lambda-list))
  (let ((docstring nil)
        (bindings nil)
        (have-bind nil)
        (rows nil)
        (ids (make-hash-table :test #'equal)))
    (when (and body (stringp (first body)))
      (setf docstring (pop body)))
    (dolist (form body)
      (cond
        ((and (%defharness-list-p form) (eq (first form) :bind))
         (when have-bind
           (error "DEFHARNESS: ~s has more than one :BIND clause" name))
         (unless (and (= 2 (length form))
                      (%defharness-list-p (second form)))
           (error "DEFHARNESS: ~s has a malformed :BIND clause ~s" name form))
         (dolist (binding (second form))
           (unless (and (%defharness-list-p binding)
                        (= 2 (length binding))
                        (symbolp (first binding)))
             (error "DEFHARNESS: ~s has a malformed :BIND entry ~s"
                    name binding)))
         (setf bindings (second form) have-bind t))
        ((and (%defharness-list-p form) (eq (first form) :row))
         (push (%defharness-row form ids) rows))
        ((and (%defharness-list-p form) (eq (first form) :group))
         (push (%defharness-group form ids) rows))
        (t
         (error "DEFHARNESS: ~s has an unknown composition form ~s" name form))))
    (unless rows
      (error "DEFHARNESS: ~s has no rows" name))
    `(defun ,name ,lambda-list
       ,@(when docstring (list docstring))
       (let* ,(or bindings '())
         (list ,@(nreverse rows))))))
