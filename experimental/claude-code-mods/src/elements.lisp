;;;; elements.lisp --- the `ui.render' element vocabulary
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/elements.ts': the `Box',
;;;; `Text', and `Button' constructors a `ui.render' hook answers with, tree
;;;; validation, serialization with callbacks replaced by action ids, and the
;;;; searches a mod's test does over a tree.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An element is a structure with a brand slot
;;;;     `elementBrand' is a symbol-keyed marker; the structure's own type is that
;;;;     marker, so IS-UI-ELEMENT is a type check rather than a property read.
;;;;   Props are string-keyed plists
;;;;     A constructor's argument is a plain object in the original; a prop name is a
;;;;     wire name, so the plist keys are strings.
;;;;   A regexp pattern is a (:REGEXP "source") value
;;;;     `RegExp' matches as a search, which REGEXP-VALUE from TOOL-NAMES's
;;;;     vocabulary already provides.
;;;;   A node is an element, a string, a number, :false, NIL, or a vector
;;;;     `null | undefined | false' all draw nothing and are NIL or :FALSE here;
;;;;     what a number draws is its decimal text.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (ui-element (:constructor %make-ui-element (type props)))
  "One element a constructor returned: its type and its props."
  (type "" :read-only t)
  (props '() :read-only t))

(defun element-p (value)
  "Whether VALUE is an element one of this module's constructors returned."
  (ui-element-p value))

(defun %element (type props)
  (%make-ui-element type (copy-list props)))

(defun box (&optional props)
  "The `Box' constructor's element."
  (%element "Box" (or props '())))

(defun text (&optional props)
  "The `Text' constructor's element."
  (%element "Text" (or props '())))

(defun button (&optional props)
  "The `Button' constructor's element."
  (%element "Button" (or props '())))

(defun ui-elements ()
  "The constructors `$.ui.resolve(e)' returns, as a plist of functions."
  (list "Box" #'box "Text" #'text "Button" #'button))

(defun %prop (element name)
  (nth-value 0 (json-object-field (ui-element-props element) name)))

;;; ---------------------------------------------------------------------------
;;; Flattening and validation
;;; ---------------------------------------------------------------------------

(define-condition element-tree-error (error)
  ()
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "a tree node is not an element, text, or a list of them" stream))))

(defun children-of (node)
  "Flatten NODE into the elements and text runs it draws, dropping what draws nothing."
  (cond
    ((or (null node) (eq node :false)) '())
    ((stringp node) (if (zerop (length node)) '() (list node)))
    ((numberp node) (list (princ-to-string node)))
    ((element-p node) (list node))
    ((vectorp node) (loop for child across node append (children-of child)))
    (t (error 'element-tree-error))))

(defun tree-problem (node)
  "Check NODE against the vocabulary: NIL for a valid tree, else the reason it fails."
  (handler-case
      (loop for child in (children-of node)
            do (cond
                 ((stringp child) nil)
                 ((equal (ui-element-type child) "Button")
                  (let ((label (%prop child "label"))
                        (on-press (%prop child "onPress")))
                    (unless (stringp label)
                      (return-from tree-problem "a Button needs a string label"))
                    (when (and on-press (not (functionp on-press)))
                      (return-from tree-problem "a Button onPress must be a function"))))
                 (t (let ((nested (tree-problem (%prop child "children"))))
                      (when nested
                        (return-from tree-problem nested))))))
    (error (condition)
      (princ-to-string condition))))

;;; ---------------------------------------------------------------------------
;;; Serialization
;;; ---------------------------------------------------------------------------

(defun %scalar-props (props)
  "PROPS' scalar members, excluding `children' and `onPress'."
  (let ((out '()))
    (loop for (name value) on props by #'cddr
          unless (or (equal name "children") (equal name "onPress"))
            do (when (or (stringp value) (numberp value) (eq value t) (eq value :false))
                 (setf out (append out (list name value)))))
    out))

(defun serialize-tree (node hold-action)
  "Serialize a validated tree for a client.

Scalars are kept, children flattened, and each `onPress' replaced by the id
HOLD-ACTION returns for it.  Answers the serialized nodes in drawing order."
  (coerce
   (loop for child in (children-of node)
         collect (cond
                   ((stringp child) child)
                   ((equal (ui-element-type child) "Button")
                    (let ((on-press (%prop child "onPress")))
                      (append (list "type" "Button"
                                    "props" (%scalar-props (ui-element-props child))
                                    "children" #())
                              (when (functionp on-press)
                                (list "actionId" (funcall hold-action on-press))))))
                   (t (list "type" (ui-element-type child)
                            "props" (%scalar-props (ui-element-props child))
                            "children" (serialize-tree (%prop child "children") hold-action)))))
   'vector))

;;; ---------------------------------------------------------------------------
;;; Searches and the plain text
;;; ---------------------------------------------------------------------------

(defun %node-text (child)
  "CHILD's drawn text; an element's own children join in order."
  (cond
    ((stringp child) child)
    ((equal (ui-element-type child) "Button") (or (%prop child "label") ""))
    (t (with-output-to-string (out)
         (dolist (grandchild (children-of (%prop child "children")))
           (write-string (%node-text grandchild) out))))))

(defun %text-matches-p (expected actual)
  (cond
    ((regexp-value-p expected) (and (ppcre:scan (regexp-value-pattern expected) actual) t))
    ((stringp expected) (not (null (search expected actual))))
    (t nil)))

(defun find-all (node pattern)
  "Every element of NODE matching PATTERN, in drawing order.

PATTERN is a plist of `:TYPE', `:TEXT', and/or `:LABEL'; an empty pattern matches
every element.  `:TEXT' matches the element's whole drawn text, a string as a
substring and a REGEXP-VALUE as a search; `:LABEL' matches a Button's label."
  (let ((found '()))
    (labels ((visit (child)
               (unless (stringp child)
                 (let ((matches-type (or (null (getf pattern :type))
                                         (equal (ui-element-type child) (getf pattern :type))))
                       (matches-text (or (null (getf pattern :text))
                                         (%text-matches-p (getf pattern :text) (%node-text child))))
                       (matches-label (or (null (getf pattern :label))
                                          (and (equal (ui-element-type child) "Button")
                                               (%text-matches-p (getf pattern :label)
                                                                (or (%prop child "label") ""))))))
                   (when (and matches-type matches-text matches-label)
                     (push child found))
                   (unless (equal (ui-element-type child) "Button")
                     (dolist (grandchild (children-of (%prop child "children")))
                       (visit grandchild)))))))
      (dolist (child (children-of node))
        (visit child)))
    (nreverse found)))

(defun render-text (node)
  "The plain text NODE draws, one line per top-level node."
  (format nil "~{~a~^~%~}" (loop for child in (children-of node) collect (%node-text child))))
