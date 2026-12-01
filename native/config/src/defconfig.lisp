;;;; defconfig.lisp --- the definition-surface macro
;;;;
;;;; DEFCONFIG is the only macro in this system, and it exists for the same
;;;; reason DEFINE-SERVICE does: one declaration should produce the class, the
;;;; schema, and the checked constructor together, so they cannot drift.

(in-package #:eikonal.harness.native.config)

(defmacro defconfig (name &body specs)
  "Define NAME as a configuration class, its schema, and MAKE-NAME.

Each SPEC is `(SLOT &key type default required documentation)'.  A slot with no
DEFAULT and no REQUIRED may be omitted; a REQUIRED slot must be stated; a field
cannot be both.  MAKE-NAME takes one plist whose keys may be keywords or symbols:
they are matched by name, so `:max-items' and `'max-items' are the same field.

    (defconfig todo-config
      ((max-items :type :positive-integer :default 100
                  :documentation \"How many items a call may keep.\")))

    (make-todo-config '(:max-items 5))   ; => TODO-CONFIG
    (todo-config-max-items ...)          ; => 5"
  (let* ((body (if (and (= 1 (length specs))
                        (consp (first specs))
                        (consp (first (first specs))))
                   (first specs)
                   specs))
         (package (symbol-package name))
         (class-name (symbol-name name))
         (reader (lambda (slot)
                   (intern (format nil "~A-~A" class-name (symbol-name slot))
                           package)))
         (maker (intern (format nil "MAKE-~A" class-name) package))
         (schema (intern (format nil "~A-SCHEMA" class-name) package))
         (slots
           (loop for spec in body
                 for slot = (first spec)
                 for options = (rest spec)
                 collect `(,slot
                           :initarg ,(intern (symbol-name slot) :keyword)
                           :reader ,(funcall reader slot)
                           ,@(when (getf options :documentation)
                               `(:documentation ,(getf options :documentation)))))))
    `(progn
       (defclass ,name () ,slots)
       (defparameter ,schema (make-config-schema ',name ',body)
         ,(format nil "The schema DEFCONFIG generated for ~a." name))
       (defun ,maker (plist)
         ,(format nil "Construct a ~a from PLIST, validated by its schema." name)
         (config-from-plist ,schema ',name plist))
       ',name)))
