;;;; utils.lisp --- shared helpers used by context, services, and fibers
;;;;
;;;; Port of vendor/cordis/src/utils.ts, excluding the JavaScript-only helpers
;;;; listed below.  Everything they did observably is either reproduced by
;;;; another mechanism or has no Common Lisp counterpart to reproduce.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   symbols, getTraceable, createTraceable, createShadow*,
;;;;   withProps, getPropertyDescriptor, joinPrototype, createCallable
;;;;     The Proxy layer.  Its load-bearing effect was rebinding `this.ctx` to
;;;;     the reading context inside service methods, which decides which
;;;;     isolation scope and intercept chain a service resolves against.  This
;;;;     port passes the context explicitly instead: see CONTEXT-SLOT-VALUE,
;;;;     REFLECT-GET-IMPL, SERVICE-RESOLVE-CONFIG, and CONTEXT-LOGGER.
;;;;
;;;;   buildOuterStack, composeError
;;;;     Rewrite the caller's frames into a thrown async error's stack string.
;;;;     A Common Lisp condition carries no comparable stack text to splice, so
;;;;     the original's diagnostics cannot be reproduced and its error VALUES
;;;;     already propagate unchanged.
;;;;
;;;;   isConstructor, isObject
;;;;     Shape tests for JavaScript values.  TRIVIA's `type` pattern, CLOS
;;;;     classes, and FUNCTIONP answer the same questions here; CLOS also
;;;;     removes the need for the original's `Symbol.hasInstance` hook on
;;;;     Service.
;;;;
;;;; Helpers that a library already provides are not rewritten here.
;;;; ALEXANDRIA supplies the hash-table and list utilities, CL-PPCRE the log
;;;; line splitter, SERAPEUM the alist accessor used by the built-in property
;;;; table.

(in-package #:cordis)

;;; ---------------------------------------------------------------------------
;;; DisposableList
;;; ---------------------------------------------------------------------------
;;; Ordered collection with O(1) deletion by value.  A cell is a one-element
;;; list held in ORDER, so removing an entry unlinks it by clearing its CAR
;;; rather than walking the list; ENTRIES maps each live value to its cell.
;;; `dl-clear` returns the values in REVERSE insertion order, which is the order
;;; effects must be torn down in.

(defclass disposable-list ()
  ((entries :initform (make-hash-table :test 'eq) :accessor dl-entries)
   (order :initform '() :accessor dl-order))
  (:documentation "Ordered disposable collection with O(1) removal by value."))

(defun make-disposable-list ()
  "Create an empty DISPOSABLE-LIST."
  (make-instance 'disposable-list))

(defmethod print-object ((list disposable-list) stream)
  "Print LIST as its live size.

Deleted entries leave a cleared cell behind, so the order list overcounts and
DL-LENGTH is what tells the truth."
  (print-unreadable-object (list stream :type t :identity t)
    ;; ~:P only appends an S, so it would print "1 entrys".  The two-way
    ;; conditional is what gets the irregular plural right.
    (let ((count (dl-length list)))
      (format stream "~d ~:[entries~;entry~]" count (= count 1)))))

(defun dl-values (list)
  "Values in insertion order, as a fresh list."
  (loop for cell in (reverse (dl-order list))
        when (car cell)
          collect (car cell)))

(defun dl-push (list value)
  "Append VALUE.  Returns a thunk removing that occurrence from LIST."
  (let ((cell (list value)))
    (push cell (dl-order list))
    (setf (gethash value (dl-entries list)) cell)
    (lambda ()
      (when (eq (gethash value (dl-entries list)) cell)
        (remhash value (dl-entries list)))
      (setf (car cell) nil)
      t)))

(defun dl-delete (list value)
  "Remove VALUE.  Returns T when it was present."
  (let ((cell (gethash value (dl-entries list))))
    (when cell
      (remhash value (dl-entries list))
      (setf (car cell) nil)
      t)))

(defun dl-clear (list)
  "Remove everything, returning the values in reverse insertion order."
  (let ((values (dl-values list)))
    (clrhash (dl-entries list))
    (setf (dl-order list) '())
    (nreverse values)))

(defun dl-length (list)
  "Number of values currently held by LIST."
  (loop for cell in (dl-order list) count (car cell)))

;;; ---------------------------------------------------------------------------
;;; Effect diagnostics
;;; ---------------------------------------------------------------------------

(defstruct (effect-meta (:constructor make-effect-meta (&key label children)))
  "Diagnostics node: a human-readable effect label plus nested effect metas."
  (label "anonymous" :type string)
  (children '() :type list))

;;; ---------------------------------------------------------------------------
;;; Types shared across module boundaries
;;; ---------------------------------------------------------------------------
;;; These three are declared here rather than beside the code that owns them,
;;; because the readers cross files in both directions: CONTEXT reads PROP and
;;; IMPL before reflect.lisp is compiled, and SERVICE reads PLUGIN-SPEC before
;;; registry.lisp is.  This file is compiled first, so defining them here is
;;; what lets every other file use the accessors without a forward declaration.

(defstruct (prop (:constructor make-prop (&key kind getter setter)))
  "A declared context property: either a service or a computed accessor."
  (kind :service :type keyword)
  (getter nil)
  (setter nil))

(defstruct (impl (:constructor make-impl (&key name fiber value check)))
  "Concrete service implementation record owned by the root reflect service."
  (name nil)
  (fiber nil)
  (value nil)
  (check nil))

(defstruct (plugin-spec (:constructor make-plugin-spec
                                      (&key name callback invoke inject config
                                            provide intercept)))
  "Resolved plugin metadata shared by every fiber of one plugin."
  (name nil)
  (callback nil)
  (invoke nil)
  (inject nil)
  (config nil)
  (provide nil)
  (intercept nil))

;;; ---------------------------------------------------------------------------
;;; Conditions
;;; ---------------------------------------------------------------------------

(define-condition cordis-error (error)
  ((code :initarg :code :reader cordis-error-code)
   (detail :initarg :detail :initform nil :reader cordis-error-detail))
  (:report (lambda (condition stream)
             (format stream "~a~@[ (~a)~]"
                     (or (cordis-error-detail condition)
                         (cordis-error-code condition))
                     (and (cordis-error-detail condition)
                          (cordis-error-code condition)))))
  (:documentation "Framework error carrying a stable machine-readable code."))

(define-condition inactive-effect-error (cordis-error)
  ()
  (:default-initargs :code :inactive-effect)
  (:documentation
   "Signalled when an effect is created on a disposed or unloading context."))

(define-condition invalid-effect-error (cordis-error)
  ()
  (:default-initargs :code :invalid-effect)
  (:documentation
   "Signalled when an effect body returns something other than a function or a
list of functions."))

(define-condition invalid-plugin-error (cordis-error)
  ((value :initarg :value :initform nil :reader invalid-plugin-error-value))
  (:default-initargs :code :invalid-plugin)
  (:report (lambda (condition stream)
             (format stream "invalid plugin, expect a registered plugin name, a \
function, a class, or an object with an APPLY method, received ~s"
                     (invalid-plugin-error-value condition)))))

(define-condition invalid-inject-error (cordis-error)
  ((inject :initarg :inject :initform nil :reader invalid-inject-error-inject))
  (:default-initargs :code :invalid-inject)
  (:report (lambda (condition stream)
             (format stream "invalid inject declaration, expect a list of \
service names or an alist of name to intercept config, received ~s"
                     (invalid-inject-error-inject condition)))))

(define-condition validation-error (cordis-error)
  ((issues :initarg :issues :initform '() :reader validation-error-issues))
  (:default-initargs :code :invalid-config)
  (:report (lambda (condition stream)
             (format stream "invalid config:~{~%  - ~a~}"
                     (mapcar (lambda (issue)
                               (destructuring-bind (message &optional path) issue
                                 (if path
                                     (format nil "~a (at ~{~a~^.~})" message path)
                                     message)))
                             (validation-error-issues condition))))))

(define-condition aggregate-error (cordis-error)
  ((errors :initarg :errors :initform '() :reader aggregate-error-errors))
  (:default-initargs :code :aggregate)
  (:report (lambda (condition stream)
             (format stream "~d listener(s) failed: ~{~%  - ~a~}"
                     (length (aggregate-error-errors condition))
                     (mapcar (lambda (error) (princ-to-string error))
                             (aggregate-error-errors condition))))))

;;; The original throws plain `Error`s for every property-access failure, which
;;; leaves a caller no way to tell them apart.  They get condition types here.

(define-condition property-error (cordis-error)
  ((name :initarg :name :reader property-error-name))
  (:documentation
   "Base for the property failures CONTEXT-GET and CONTEXT-SET signal."))

(define-condition cannot-get-error (property-error)
  ((reason :initarg :reason :initform "without inject"
           :reader cannot-get-error-reason))
  (:default-initargs :code :cannot-get)
  (:report (lambda (condition stream)
             (format stream "cannot get property ~s ~a"
                     (property-error-name condition)
                     (cannot-get-error-reason condition)))))

(define-condition cannot-set-error (property-error)
  ((reason :initarg :reason :initform "without provide"
           :reader cannot-set-error-reason))
  (:default-initargs :code :cannot-set)
  (:report (lambda (condition stream)
             (format stream "cannot set property ~s ~a"
                     (property-error-name condition)
                     (cannot-set-error-reason condition)))))

(define-condition duplicate-property-error (property-error)
  ((kind :initarg :kind :reader duplicate-property-error-kind))
  (:default-initargs :code :duplicate-property)
  (:report (lambda (condition stream)
             (format stream "property ~s is already declared as ~(~a~)"
                     (property-error-name condition)
                     (duplicate-property-error-kind condition)))))

(define-condition duplicate-service-error (property-error)
  ((provider :initarg :provider :reader duplicate-service-error-provider))
  (:default-initargs :code :duplicate-service)
  (:report (lambda (condition stream)
             (format stream "service ~s has been registered at <~a>"
                     (property-error-name condition)
                     (duplicate-service-error-provider condition)))))

(defun inactive-effect ()
  "Signal the standard INACTIVE_EFFECT error."
  (error 'inactive-effect-error))

(defun invalid-effect ()
  "Signal the standard INVALID_EFFECT error."
  (error 'invalid-effect-error))

;;; ---------------------------------------------------------------------------
;;; Small helpers
;;; ---------------------------------------------------------------------------

(defun bailed-p (value)
  "Return T when VALUE should stop a bail/serial dispatch.

The TypeScript original tests `value !== null && value !== false &&
value !== undefined`.  In Common Lisp NIL is both `null` and `false`, so the
predicate reduces to `value is not NIL`."
  (not (null value)))

(defun plist-merge (plists)
  "Shallow-merge PLISTS; later entries win.  NIL elements are skipped."
  (let ((result '()))
    (dolist (plist plists result)
      (loop for (key value) on plist by #'cddr
            do (setf (getf result key) value)))))

(defun hash-has-key-p (table key)
  "Return T when TABLE has an entry for KEY, even one whose value is NIL.

Needed because the inject map stores NIL for a service requested without
intercept config, and the original tests membership with `key in object`
rather than by truthiness.  ALEXANDRIA has no equivalent, since the idiomatic
CL spelling is the two-value GETHASH this wraps."
  (nth-value 1 (gethash key table)))

(defun split-lines (string)
  "Split STRING on newlines, tolerating CRLF.

CL-PPCRE drops trailing empty strings unless given a limit, and the original
splitter keeps them, so an explicit negative limit restores that."
  (cl-ppcre:split "\\r?\\n" string :limit -1))

(defun hyphenate (name)
  "Lower-case NAME, turning spaces and underscores into hyphens.

Stands in for cosmokit's `hyphenate` used to derive logger names from fiber
names.  Accepts a string or a symbol."
  (let ((string (string-downcase (string name))))
    (substitute #\- #\_ (substitute #\- #\Space string))))

;;; ---------------------------------------------------------------------------
;;; MOP access
;;; ---------------------------------------------------------------------------
;;; Reading a class's slots is what lets CONTEXT derive which of its slots a
;;; derived context inherits, and what lets SERVICE-EXTEND and SERVICE-MEMBER
;;; resolve a slot by name.  Those live in different files and neither can be
;;; compiled before the other, so the two wrappers are here.
;;;
;;; Every call site runs after the class has been instantiated at least once,
;;; which is what finalizes its inheritance; CLASS-SLOTS signals on a class that
;;; has not been finalized yet.  That is a property of the MOP rather than of
;;; any one implementation, so it holds through CLOSER-MOP too.

(defun %class-slots (class)
  "Slot definitions of CLASS."
  (closer-mop:class-slots class))

(defun %slot-definition-name (slot)
  "Name of SLOT, a slot definition object."
  (closer-mop:slot-definition-name slot))

;;; ---------------------------------------------------------------------------
;;; Shared tables
;;; ---------------------------------------------------------------------------

(defvar *effect-meta* (make-hash-table :test 'eq)
  "Maps a registered effect's disposer to its EFFECT-META.

Populated when an effect is created and cleared when its disposer runs or its
fiber unloads, so it cannot grow past the live effect set.  Nested effects are
reported as children of the effect that registered them.")

(defvar *plugins* (make-hash-table :test 'eq)
  "Plugin metadata registered by DEFPLUGIN and DEFSERVICE, keyed by name symbol.")

;;; ---------------------------------------------------------------------------
;;; Dispatch `this`
;;; ---------------------------------------------------------------------------

(defvar *updating-fiber* nil
  "The fiber currently being updated, bound around the `internal/config` and
`internal/update` waterfalls.

The TypeScript original passes the fiber as the waterfall's `this` argument and
the built-in `internal/update` listener reads `this._hooks`.  Common Lisp
listeners have no `this`, so the equivalent is bound dynamically here.")

(defun normalize-effect (result)
  "Normalize an effect body result into a list of disposers.

Accepts a single function, NIL, or a list whose elements are functions or NIL.
Anything else signals INVALID-EFFECT-ERROR."
  (cond
    ((null result) '())
    ((functionp result) (list result))
    ((consp result)
     (let ((items '()))
       (dolist (item result)
         (cond ((null item))
               ((functionp item) (push item items))
               (t (invalid-effect))))
       (nreverse items)))
    (t (invalid-effect))))

;;; ---------------------------------------------------------------------------
;;; A recoverable plugin activation failure
;;; ---------------------------------------------------------------------------

(define-condition plugin-activation-failed (condition)
  ((plugin :initarg :plugin :reader plugin-activation-failed-plugin)
   (cause :initarg :cause :reader plugin-activation-failed-cause))
  (:documentation
   "A lifecycle plugin's ACTIVATE threw; SKIP-PLUGIN is available to a handler.

This is SIGNALLED from inside the activation's restart-case, before the original
CAUSE is re-signalled.  A handler that invokes SKIP-PLUGIN disables the plugin and
continues; an unhandled signal returns, and the error propagates exactly as before.")
  (:report (lambda (condition stream)
             (format stream "plugin activation failed: ~a"
                     (plugin-activation-failed-cause condition)))))
