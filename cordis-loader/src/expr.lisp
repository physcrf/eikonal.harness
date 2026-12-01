;;;; expr.lisp --- expressions inside configuration
;;;;
;;;; A configuration value may be an expression rather than a literal, written
;;;; (:EXPR FORM).  The original reaches the same end from the other side: its
;;;; configuration files are YAML, a `!!js` tag marks a JavaScript expression, and
;;;; INTERPOLATE walks the tree evaluating each one in a `with (ctx)` scope.
;;;;
;;;; Holding a form rather than a string is what having a Lisp reader buys.  The
;;;; form is read as data, `#.` never runs at read time, and evaluating it is a
;;;; separate act performed here with an explicit scope.
;;;;
;;;; That scope is CORDIS-LOADER/CONFIG, so a file can write (ENV "X") unqualified.
;;;; It offers three functions, chosen from what the shipped configurations
;;;; actually do: read an environment variable, read the working directory, and
;;;; read something from the context being configured.  Everything else in a form
;;;; is ordinary CL, which is the same power the original's `eval` had.
;;;;
;;;; The scope comes first in this file because EVALUATE binds its *CTX*.  A
;;;; special variable has to be declared before any code that binds it: compiled
;;;; the other way round, the binding is lexical, and the EVAL below reads the
;;;; unbound global instead.

;;; ---------------------------------------------------------------------------
;;; The scope configuration expressions are evaluated in
;;; ---------------------------------------------------------------------------

(in-package #:cordis-loader/config)

(defvar *ctx* nil
  "The context the expression being evaluated is configuring.

Bound by CORDIS-LOADER:EVALUATE.  Its presence is why a configuration file never
has to name the context it belongs to.")

(defun env (name)
  "Return the environment variable NAME, or NIL when it is unset.

The counterpart of `process.env.X`, which is what most of the original's
expressions read."
  (uiop:getenv name))

(defun cwd ()
  "Return the working directory as a string without a trailing separator.

UIOP hands back a directory pathname whose namestring ends in a separator, where
`process.cwd()` returns none, and configuration expressions concatenate this
value onto relative paths."
  (let ((name (namestring (uiop:getcwd))))
    (if (> (length name) 1)
        (string-right-trim "/" name)
        name)))

(defun ctx-get (name)
  "Read the service or property NAME out of the context being configured.

The counterpart of `ctx.get('name')`.  NAME is a symbol, which is how the port
spells every context property."
  (cordis:context-get *ctx* name))

;;; ---------------------------------------------------------------------------
;;; Expressions inside a configuration
;;; ---------------------------------------------------------------------------

(in-package #:cordis-loader)

(defparameter +expr-tag+ :expr
  "Tags a configuration expression, as the original's `!!js` tag did.")

(defun expr-p (value)
  "Return T when VALUE is a configuration expression, (:EXPR FORM).

A two-element proper list is required.  Testing the shape this way rather than by
length keeps a dotted list from signalling here, since a configuration is
arbitrary data and most of it is not an expression."
  (and (consp value)
       (consp (cdr value))
       (null (cddr value))
       (eq (car value) +expr-tag+)))

(defun expr-form (value)
  "Return the form an expression carries."
  (second value))

(defun evaluate (ctx form)
  "Evaluate FORM as a configuration expression against CTX.

The scope is bound, not the form's own package: a form read out of a file is
already interned in CORDIS-LOADER/CONFIG, and evaluating there is what lets it
reach ENV, CWD and CTX-GET."
  (let ((config:*ctx* ctx)
        (*package* (find-package '#:cordis-loader/config)))
    (eval form)))

(defun interpolate (ctx value)
  "Return VALUE with every configuration expression in it evaluated against CTX.

Plists and vectors are walked, so an expression may sit anywhere inside a
plugin's configuration, which is exactly where the original's tag could sit.  A
string and an octet vector pass through: both are vectors in CL, and neither has
elements an expression could hide in."
  (cond ((expr-p value) (evaluate ctx (expr-form value)))
        ((or (stringp value) (typep value 'cosmokit:octet-vector)) value)
        ((vectorp value)
         (map 'vector (lambda (item) (interpolate ctx item)) value))
        ((and (alexandria:proper-list-p value) (not (null value))
              (evenp (length value))
              (every #'keywordp (loop for (key nil) on value by #'cddr collect key)))
         ;; A plist: walk its values, keeping the keys.  An inject list is a list
         ;; of service NAMES and must not be read as a plist: one or an odd number
         ;; of names would be rounded to a key/value pair and gain a NIL, which the
         ;; loader then treats as a service name (the persona row's `(system-prompt
         ;; NIL)` came from exactly that).
         (loop for (key item) on value by #'cddr
               append (list key (interpolate ctx item))))
        ((and (consp value) (not (alexandria:proper-list-p value)))
         ;; A dotted pair, as an inject map's `(name . config)' entry is.
         (cons (interpolate ctx (car value)) (interpolate ctx (cdr value))))
        ((consp value)
         (mapcar (lambda (item) (interpolate ctx item)) value))
        (t value)))
