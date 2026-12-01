;;;; launch-environment.lisp --- the frozen environment of one launch
;;;;
;;;; Port of packages/util/launch-environment/src/index.ts.
;;;;
;;;; The original builds a Map per layer and closes over it, so that a later
;;;; `chdir` or workspace switch cannot change what a consumer resolved at boot.
;;;; Here the layers are hash tables built once from the caller's alists, which
;;;; gives the same guarantee: nothing holds a reference to the caller's data.
;;;;
;;;; Two differences from the original:
;;;;
;;;; LOOKUP-KEY is the identity.  The original folds names to upper case on
;;;; Windows, where the environment is case-insensitive; POSIX is not, and this
;;;; port does not target Windows.
;;;;
;;;; The original declares an optional `launchEnvironment` slot on the Context
;;;; interface.  Common Lisp has no such declaration, so the name a launcher
;;;; provides is exported as +DSH-LAUNCH-ENVIRONMENT-KEY+.

(in-package #:eikonal.harness.util.launch-environment)

;;; ---------------------------------------------------------------------------
;;; Layers
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +source-order+ '(:process :project-env :user-env)
  :test #'equalp
  :documentation "Which layer supplied a value, most trusted first.

The environment this process inherited outranks the invoking directory's `.env`,
which outranks the harness home's `.env`.")

(defstruct (launch-environment-entry
            (:constructor make-launch-environment-entry (value source path)))
  "One resolved variable and the layer it came from."
  (value "" :type string)
  (source :process :type keyword)
  ;; Absent for :PROCESS, which no file supplied.
  (path nil :type (or null string)))

(defstruct (launch-environment-layer
            (:constructor make-launch-environment-layer (source path values)))
  "One layer's contents, copied out of the caller's alist."
  (source :process :type keyword)
  (path nil :type (or null string))
  (values (make-hash-table :test 'equal) :type hash-table))

(defun lookup-key (name)
  "The map key NAME resolves under.

The identity, because POSIX environment names are case-sensitive.  The original
folds them to upper case on Windows, where they are not."
  name)

(defclass launch-environment ()
  ((layers :initarg :layers :reader launch-environment-layers))
  (:documentation
   "The frozen environment of one launch, built by
CREATE-LAUNCH-ENVIRONMENT-SNAPSHOT.

Nothing mutates it afterwards, so a later `chdir`, workspace switch, or resumed
session observes the values a consumer resolved at boot."))

(defmethod print-object ((environment launch-environment) stream)
  "Print ENVIRONMENT as the number of layers it holds.

A layer's contents are the environment itself, which is both long and partly
secret, so only the count is shown."
  (print-unreadable-object (environment stream :type t :identity t)
    (format stream "~d layer~:p"
            (hash-table-count (launch-environment-layers environment)))))

(defun create-launch-environment-snapshot (layers)
  "Build the snapshot from each layer's contents.

LAYERS is a list of plists, in any order, each with :SOURCE, a :VALUES alist of
(name . value) pairs, and an optional :PATH naming the file behind the layer.
The result searches them in +SOURCE-ORDER+ rather than in the order given.

Every layer is copied, so mutating LAYERS afterwards cannot change the
snapshot."
  (let ((by-source (make-hash-table :test 'eq)))
    (dolist (layer layers)
      (let ((values (make-hash-table :test 'equal)))
        (dolist (pair (getf layer :values))
          (setf (gethash (lookup-key (car pair)) values) (cdr pair)))
        (setf (gethash (getf layer :source) by-source)
              (make-launch-environment-layer (getf layer :source)
                                             (getf layer :path)
                                             values))))
    (make-instance 'launch-environment :layers by-source)))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(defun launch-environment-get-from (environment name sources)
  "Resolve NAME only from SOURCES, retaining the canonical trust order.

SOURCES is a list of layer keywords; a layer left out is unreachable, and the
order they are written in does not matter.  Returns the winning entry, or NIL
when no reachable layer supplies NAME."
  (let ((key (lookup-key name))
        (layers (launch-environment-layers environment)))
    (dolist (source +source-order+)
      (when (member source sources)
        (let ((layer (gethash source layers)))
          (when layer
            (multiple-value-bind (value present)
                (gethash key (launch-environment-layer-values layer))
              (when present
                (return (make-launch-environment-entry
                         value source (launch-environment-layer-path layer)))))))))))

(defun launch-environment-get (environment name)
  "Resolve NAME across every layer, most trusted first."
  (launch-environment-get-from environment name +source-order+))

;;; ---------------------------------------------------------------------------
;;; The launcher's snapshot
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +dsh-launch-environment-key+ 'launch-environment
  :test #'equalp
  :documentation "Context name the launcher fills with this run's snapshot.

A symbol rather than the original's string, because this port's context store
is keyed by identity: a string key would only be found by the same string
object, which a consumer in another package cannot hold.

Absent in compositions the product CLI did not boot, which is what
LAUNCH-ENVIRONMENT-OF detects.")

(defun %process-environment ()
  "The inherited environment as a (name . value) alist.

Only the first `=` separates the name, since a value may contain more."
  (loop for entry in (sb-ext:posix-environ)
        for separator = (position #\= entry)
        when separator
          collect (cons (subseq entry 0 separator)
                        (subseq entry (1+ separator)))))

(defun launch-environment-of (ctx)
  "Return the launcher's snapshot, or the inherited environment as the sole
layer when the host provided none.

CTX is the consuming plugin's context.  A missing name signals on a plugin
context rather than returning NIL, so the probe catches that condition."
  (or (handler-case (cordis:context-get ctx +dsh-launch-environment-key+)
        (cordis:cannot-get-error () nil))
      (create-launch-environment-snapshot
       (list (list :source :process :values (%process-environment))))))

;;; ---------------------------------------------------------------------------
;;; SSH detection
;;; ---------------------------------------------------------------------------

(defun launched-through-ssh (environment)
  "Whether the inherited process layer carries an SSH marker.

Only the process layer counts: SSH_CONNECTION or SSH_TTY in a project or user
`.env` says nothing about how this process was launched, so a cloned or
hand-written `.env` cannot claim a session that does not exist.

The value must be non-empty, since an empty marker is how a shell unsets one."
  (some (lambda (name)
          (let ((entry (launch-environment-get-from environment name '(:process))))
            (and entry (plusp (length (launch-environment-entry-value entry))))))
        '("SSH_CONNECTION" "SSH_TTY")))
