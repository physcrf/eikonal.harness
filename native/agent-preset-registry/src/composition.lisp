;;;; composition.lisp --- plugin inventory from declared configuration
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/composition-inventory.ts.
;;;;
;;;; A preset's composition is an entry list.  Diagnostics show one row per
;;;; plugin: the declared id, the module, and the effective enablement after the
;;;; ancestor groups are folded in.  A `disabled' node may be a literal or a
;;;; `!!js' expression; outside a mount an expression is asked of the caller's
;;;; evaluator, and a refusal reports `conditional' rather than guessing.
;;;;
;;;; The two live-mount readers — MOUNTED-COMPOSITION-ROWS and
;;;; ACTIVE-COMPOSITION-MODULES — read the port's loader entry tree, which is
;;;; exactly the tree a retained mount holds.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Enablement is `T', `NIL', or `:CONDITIONAL'
;;;;     Upstream's `boolean | "conditional"' becomes `T', `NIL', or the keyword
;;;;     :CONDITIONAL, so the member is always stated and a boolean NIL is not
;;;;     confusable with "absent".
;;;;   The evaluator takes the expression form
;;;;     A `!!js' node is `(:EXPR FORM)' here and the Loader evaluates FORM, so
;;;;     the evaluator is called as `(FUNCALL EVALUATOR FORM)' rather than with a
;;;;     source string.  Throwing (signalling) is the refusal that leaves the row
;;;;     conditional.
;;;;   Payload members are kebab keywords
;;;;     `entryId' is :ENTRY-ID, `moduleName' is :MODULE-NAME, `useHostBase' is
;;;;     :USE-HOST-BASE, and a fiber state is the loader's own keyword.

(in-package #:eikonal.harness.native.agent-preset-registry)

(defun make-agent-preset-composition-row (&key entry-id module-name enabled condition fiber-state)
  "One plugin row a preset composition names.

ENTRY-ID is the declared id or NIL when the row declares none; MODULE-NAME is the
module specifier; ENABLED is T, NIL, or :CONDITIONAL; CONDITION is the row's own
`!!js' expression when it carries one; FIBER-STATE is present only when read from
a live mount."
  (unless (or (null entry-id) (stringp entry-id))
    (error "composition row requires an entry id string or null"))
  (unless (and (stringp module-name) (plusp (length module-name)))
    (error "composition row requires a module name"))
  (unless (member enabled '(t nil :conditional))
    (error "composition row requires a boolean or :conditional enablement"))
  (append (list :entry-id entry-id
                :module-name module-name
                :enabled enabled)
          (when (stringp condition) (list :condition condition))
          (when fiber-state (list :fiber-state fiber-state))))

(defun agent-preset-composition-row-enabled (row) (getf row :enabled))
(defun agent-preset-composition-row-entry-id (row) (getf row :entry-id))
(defun agent-preset-composition-row-module-name (row) (getf row :module-name))
(defun agent-preset-composition-row-condition (row) (getf row :condition))
(defun agent-preset-composition-row-fiber-state (row) (getf row :fiber-state))

(defun make-agent-preset-composition (&key id name is-default broken rows)
  "One preset's roster identity beside its composition rows.

ROWS is empty when BROKEN explains why they cannot be read."
  (unless (and (stringp id) (plusp (length id)))
    (error "composition requires a preset id"))
  (unless (and (vectorp rows) (not (stringp rows)))
    (error "composition requires a row array"))
  (append (list :id id :is-default (and is-default t))
          (when (stringp name) (list :name name))
          (when (stringp broken) (list :broken broken))
          (list :rows rows)))

(defun agent-preset-composition-id (composition) (getf composition :id))
(defun agent-preset-composition-rows (composition) (getf composition :rows))
(defun agent-preset-composition-broken (composition) (getf composition :broken))

(defun make-agent-preset-inspection (&key id modules leaked-services)
  "Active module references and isolation diagnostics for one retained revision."
  (unless (and (stringp id) (plusp (length id)))
    (error "inspection requires a preset id"))
  (unless (and (vectorp modules) (not (stringp modules)))
    (error "inspection requires a module array"))
  (unless (and (vectorp leaked-services) (not (stringp leaked-services)))
    (error "inspection requires a leaked-services array"))
  (list :id id :modules modules :leaked-services leaked-services))

(defun make-composition-module (&key module-name base-url (use-host-base nil))
  "One active module reference, with the bases needed to resolve its identity."
  (unless (and (stringp module-name) (plusp (length module-name)))
    (error "composition module requires a module name"))
  (unless (or (null base-url) (stringp base-url))
    (error "composition module base url requires a string"))
  (append (list :module-name module-name)
          (when (stringp base-url) (list :base-url base-url))
          (list :use-host-base (and use-host-base t))))

;;; ---------------------------------------------------------------------------
;;; Declared compositions
;;; ---------------------------------------------------------------------------

(defun %disabled-contribution (value evaluator)
  "One `disabled' node's contribution to effective enablement.

A `!!js' expression is asked of EVALUATOR; a refusal leaves the decision to a
mount and answers :CONDITIONAL.  Anything else disables exactly when Boolean of
it does, which in this JSON model is \"not NIL\"."
  (if (cordis-loader:expr-p value)
      (handler-case
          (if (funcall evaluator (cordis-loader:expr-form value)) t nil)
        (error () :conditional))
      (if value t nil)))

(defun %combine-disabled (outer own)
  "Combine an ancestor group's contribution with a row's own, Loader-style."
  (cond ((or (eq outer t) (eq own t)) t)
        ((or (eq outer :conditional) (eq own :conditional)) :conditional)
        (t nil)))

(defun %flatten-rows (rows outer-disabled evaluator found)
  "Flatten ROWS into plugin rows, folding OUTER-DISABLED into each row.

Group rows are structural: the Loader reports a group entry as always enabled and
lets children inherit its `disabled', so only their children are emitted."
  (loop for row across rows
        for disabled = (%combine-disabled
                        outer-disabled
                        (%disabled-contribution (getf row :disabled) evaluator))
        do (if (eq (getf row :group) t)
               (%flatten-rows (getf row :config) disabled evaluator found)
               (let ((id (getf row :id)))
                 (vector-push-extend
                  (make-agent-preset-composition-row
                   :entry-id (and (stringp id) (plusp (length id)) id)
                   :module-name (getf row :name)
                   :enabled (if (eq disabled t) nil (if (eq disabled :conditional)
                                                       :conditional
                                                       t))
                   :condition (when (cordis-loader:expr-p (getf row :disabled))
                                (princ-to-string
                                 (cordis-loader:expr-form (getf row :disabled)))))
                  found)))))

(defun definition-composition (rows evaluator)
  "Flatten declared child plugins for diagnostics before a successful activation.

ROWS is a parsed entry list and EVALUATOR the Loader-context evaluator for
`disabled' expressions.  Answers `(:rows …)' or `(:broken \"…\")' when the list
itself is malformed."
  (let ((problem (entry-list-problem rows)))
    (if problem
        (list :broken problem)
        (let ((found (make-array 0 :adjustable t :fill-pointer 0)))
          (%flatten-rows rows nil evaluator found)
          (list :rows (coerce found 'vector))))))

;;; ---------------------------------------------------------------------------
;;; Live mounts
;;; ---------------------------------------------------------------------------

(defun %tree-base-url (tree)
  "The configured module base URL of TREE's loader, when it states one."
  (let ((loader (ignore-errors
                  (cordis:context-get (cordis-loader:entry-tree-ctx tree) 'loader))))
    (and loader (getf (cordis-loader:loader-config loader) :base-url))))

(defun %owner-tree (entry)
  "The tree the entry sits directly in, or NIL at the root group."
  (ignore-errors
    (cordis-loader:entry-group-tree (cordis-loader:entry-parent entry))))

(defun %host-module-name (name)
  "NAME rendered as a composition row's module specifier."
  (cond ((stringp name) name)
        ((symbolp name) (string-downcase (symbol-name name)))
        (t (princ-to-string name))))

(defun %host-disabled-condition (options)
  "The row's `disabled' expression text, or NIL when it carries none."
  (let ((disabled (getf options :disabled)))
    (when (and (consp disabled) (eq (car disabled) :expr))
      (format nil "~s" (second disabled)))))

(defun %host-mounted-composition-rows (tree)
  "Plugin rows of one live native host composition, in mount order.

A native host entry states enablement directly, and its fiber state is the host
fiber's; the entry id is already the row's own id, with none of the Cordis
loader's owner prefix."
  (let ((found (make-array 0 :adjustable t :fill-pointer 0)))
    (dolist (entry (eikonal.harness.native.host:tree-entries tree))
      (unless (eikonal.harness.native.host:entry-group-p entry)
        (let ((options (eikonal.harness.native.host:entry-options entry))
              (fiber (eikonal.harness.native.host:entry-fiber entry)))
          (vector-push-extend
           (append
            (list :entry-id (eikonal.harness.native.host:entry-id entry)
                  :module-name (%host-module-name
                                (eikonal.harness.native.host:entry-name entry))
                  :enabled (eikonal.harness.native.host:entry-enabled-p entry))
            (let ((condition (%host-disabled-condition options)))
              (when condition (list :condition condition)))
            (when fiber
              (list :fiber-state
                    (eikonal.harness.native.host:fiber-state fiber))))
           found))))
    (coerce found 'vector)))

(defun mounted-composition-rows (tree)
  "Plugin rows of one live standing composition, in mount order.

Rows carry the mount's evaluated enablement and the root-fiber state."
  (if (eikonal.harness.native.host:host-tree-p tree)
      (%host-mounted-composition-rows tree)
      (let ((found (make-array 0 :adjustable t :fill-pointer 0)))
        (dolist (entry (cordis-loader:entry-tree-entries tree))
          (let ((options (cordis-loader:entry-options entry)))
            (unless (getf options :group)
              (let ((id (cordis-loader:entry-id entry))
                    (owner (ignore-errors
                             (cordis-loader:entry-owner-entry entry)))
                    (fiber (cordis-loader:entry-fiber entry)))
                (vector-push-extend
                 (append
                  (list :entry-id (if (and id owner)
                                      (subseq id (min (length id)
                                                      (1+ (length (cordis-loader:entry-id owner)))))
                                      id)
                        :module-name (getf options :name)
                        :enabled (not (cordis-loader:entry-disabled-of entry options)))
                  (when (cordis-loader:expr-p (getf options :disabled))
                    (list :condition
                          (format nil "~s" (cordis-loader:expr-form (getf options :disabled)))))
                  (when fiber (list :fiber-state (cordis:fiber-state fiber))))
                 found)))))
        (coerce found 'vector))))

(defun %host-active-composition-modules (tree)
  "Active module references of one native host composition.

A native host entry carries no module base URL: rows name hosted services, not
module specifiers, so the host base is never in play."
  (let ((modules (make-array 0 :adjustable t :fill-pointer 0)))
    (dolist (entry (eikonal.harness.native.host:tree-entries tree))
      (let ((fiber (eikonal.harness.native.host:entry-fiber entry)))
        (when (and (not (eikonal.harness.native.host:entry-group-p entry))
                   (eikonal.harness.native.host:entry-enabled-p entry)
                   fiber
                   (eq (eikonal.harness.native.host:fiber-state fiber) :active))
          (vector-push-extend
           (make-composition-module
            :module-name (%host-module-name
                          (eikonal.harness.native.host:entry-name entry))
            :base-url nil
            :use-host-base nil)
           modules))))
    (coerce modules 'vector)))

(defun active-composition-modules (tree)
  "Read active module references without exposing Loader entries.

Answers a vector in mount order; each module states its specifier, the declaring
configuration's base URL when one is configured, and whether its bare specifiers
use the application's module base (that is, whether it sits in the root tree).
A native host composition has no module base, so both are NIL there."
  (if (eikonal.harness.native.host:host-tree-p tree)
      (%host-active-composition-modules tree)
      (let ((modules (make-array 0 :adjustable t :fill-pointer 0)))
        (dolist (entry (cordis-loader:entry-tree-entries tree))
          (let ((options (cordis-loader:entry-options entry))
                (fiber (cordis-loader:entry-fiber entry)))
            (when (and (not (getf options :group))
                       (not (cordis-loader:entry-disabled-of entry options))
                       fiber
                       (eq (cordis:fiber-state fiber) :active))
              (let ((owner-tree (%owner-tree entry)))
                (vector-push-extend
                 (make-composition-module
                  :module-name (getf options :name)
                  :base-url (and owner-tree (%tree-base-url owner-tree))
                  :use-host-base (eq owner-tree tree))
                 modules)))))
        (coerce modules 'vector))))
