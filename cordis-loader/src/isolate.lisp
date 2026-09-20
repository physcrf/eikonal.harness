;;;; isolate.lisp --- per-entry service isolation and intercept config
;;;;
;;;; Port of vendor/loader/src/config/isolate.ts.
;;;;
;;;; An entry may declare two options that shape the context its plugin loads
;;;; into:
;;;;
;;;;   :isolate   ALIST of service name -> T, or -> a label string
;;;;   :intercept ALIST of service name -> that service's intercept config
;;;;
;;;; T gives the entry a scope of its own for that name, so a service provided
;;;; under it is invisible above.  A label string shares one scope with every
;;;; entry naming the same label.  The first form is the one the shipped presets
;;;; use, always on a group entry, which is how a group's provider and its
;;;; consumers share one scope while staying out of the root's.
;;;;
;;;; The options are alists rather than plists, following the convention
;;;; INJECT-RESOLVE set for a name -> value map in a configuration.
;;;;
;;;; Three things the original does are done differently here, all because this
;;;; port keeps contexts as explicit parent links rather than prototypes:
;;;;
;;;;   The `loader/entry-init` hook is not needed.  The original uses it to give
;;;;   an entry's context its own isolate and intercept maps, created as children
;;;;   of the parent's.  An ENTRY-CONTEXT already owns an empty table for each,
;;;;   and a lookup here walks the parent chain rather than delegating, so
;;;;   construction has already done what that hook does.
;;;;
;;;;   Delimiter marks are not ported.  Before moving an implementation between
;;;;   scopes, the original asks whether that implementation was provided from
;;;;   inside this entry, and answers by stamping a per-name symbol on the entry's
;;;;   context and reading it back through the prototype chain of the
;;;;   implementing fiber's context.  A walk up the parent links answers the same
;;;;   question, which is what FIBER-WITHIN-CONTEXT-P does.
;;;;
;;;;   The set of names an entry has scoped is remembered per entry instead of in
;;;;   the original's global delimiter table.  The original needs the table to
;;;;   visit names the entry has since dropped, so that their scope change is
;;;;   noticed; remembering the previous name set does the same work.

(in-package #:cordis-loader)

;;; ---------------------------------------------------------------------------
;;; Realms
;;; ---------------------------------------------------------------------------
;;; A realm mints one label per service name, and a context stores that label to
;;; say which scope the name resolves in.  Two contexts holding equal labels
;;; resolve the name to the same implementation, so a label's identity is a
;;; scope's identity.  The original carries it in a freshly minted symbol whose
;;; name records the scope; an uninterned symbol does the same here and keeps the
;;; scope readable when one shows up in a diagnostic.

(defclass realm ()
  ((store :initform (make-hash-table :test 'equal) :accessor realm-store))
  (:documentation
   "Mints and remembers the isolation label of each service name it scopes."))

(defun realm-p (value)
  "Return T when VALUE is a realm."
  (typep value 'realm))

(defgeneric realm-suffix (realm)
  (:documentation
   "Text naming REALM, used in the labels it mints and in diagnostics.

Only the two subclasses are ever installed, so the default method exists to
keep the generic total: PRINT-OBJECT dispatches on REALM and would otherwise
have nothing to call for a realm of some third kind.")
  (:method ((realm realm))
    "realm"))

(defmethod print-object ((realm realm) stream)
  "Print REALM as the suffix its labels carry."
  (print-unreadable-object (realm stream :type t :identity t)
    (format stream "~a" (realm-suffix realm))))

(defclass local-realm (realm)
  ((entry :initarg :entry :accessor local-realm-entry))
  (:documentation
   "The scope an entry gets for itself, shared by everything loaded beneath it."))

(defmethod realm-suffix ((realm local-realm))
  (format nil "#~a" (getf (entry-options (local-realm-entry realm)) :id)))

(defun make-local-realm (entry)
  "Create the realm ENTRY keeps for itself."
  (make-instance 'local-realm :entry entry))

(defclass global-realm (realm)
  ((label :initarg :label :accessor global-realm-label))
  (:documentation
   "A scope named by a label, shared by every entry that names it."))

(defmethod realm-suffix ((realm global-realm))
  (format nil "@~a" (global-realm-label realm)))

(defun make-global-realm (label)
  "Create the realm shared by every entry naming LABEL."
  (make-instance 'global-realm :label label))

(defun realm-access (realm name &optional create)
  "The isolation label REALM uses for NAME.

With CREATE the label is minted once and kept.  Without it a name the realm does
not scope still yields a label, freshly minted and matching nothing, which is
what the original's fallback does: it answers \"this realm does not scope NAME\"
without a second value for a caller to check."
  (or (gethash name (realm-store realm))
      (let ((minted (make-symbol (format nil "~a~a" name (realm-suffix realm)))))
        (when create
          (setf (gethash name (realm-store realm)) minted))
        minted)))

(defun realm-delete (realm name)
  "Forget NAME's label, so the next mint for it is a new scope."
  (remhash name (realm-store realm))
  nil)

(defun realm-size (realm)
  "How many names REALM scopes."
  (hash-table-count (realm-store realm)))

;;; ---------------------------------------------------------------------------
;;; The scope state and the queries over it
;;; ---------------------------------------------------------------------------

(defstruct (isolate-state (:constructor make-isolate-state ()))
  "The realms one loader's isolation hook has handed out.

REALMS is keyed by label string and holds the scopes shared between entries.
LOCAL-REALMS is keyed by entry and holds the scopes an entry keeps for itself.
SCOPED maps an entry to the names it scoped at the last patch, which is what lets
that patch notice a name the entry has since stopped scoping."
  (realms (make-hash-table :test 'equal) :type hash-table)
  (local-realms (make-hash-table :test 'eq) :type hash-table)
  (scoped (make-hash-table :test 'eq) :type hash-table))

(defun isolate-option-label (entry name)
  "The label ENTRY's :ISOLATE option gives NAME, or NIL when it gives none."
  (cdr (assoc name (getf (entry-options entry) :isolate) :test #'equal)))

(defun isolate-realm-of (state entry name label)
  "The realm ENTRY's LABEL names for NAME.

T means the entry's own realm, which is created on first use; a string means the
realm shared by that label, created on first use as well."
  (if (eq label t)
      (or (gethash entry (isolate-state-local-realms state))
          (setf (gethash entry (isolate-state-local-realms state))
                (make-local-realm entry)))
      (or (gethash label (isolate-state-realms state))
          (progn
            (unless (stringp label)
              (error "the :isolate label for ~a must be T or a string, got ~s"
                     name label))
            (setf (gethash label (isolate-state-realms state))
                  (make-global-realm label))))))

(defun isolate-access (state entry name &optional create)
  "The label ENTRY scopes NAME in, or NIL when it does not scope it."
  (let ((label (isolate-option-label entry name)))
    (and label (realm-access (isolate-realm-of state entry name label) name create))))

(defun fiber-within-context-p (fiber ctx)
  "Return T when FIBER was started inside CTX or below it.

This is the question the original asks with a delimiter mark stamped on the
entry's context and read back through the prototype chain of the implementing
fiber's context: was this implementation provided from inside this entry, or from
somewhere else that happens to resolve the same service name?"
  (loop for current = (cordis:fiber-parent fiber) then (cordis:context-parent current)
        while current
        thereis (eq current ctx)))

;;; ---------------------------------------------------------------------------
;;; The patch, and the two steps that follow the reload
;;; ---------------------------------------------------------------------------

(defun isolate-patch-entry (state entry)
  "Apply ENTRY's :ISOLATE and :INTERCEPT options to its own context.

Returns the names whose resolved scope moved, as (NAME OLD NEW), so the caller can
follow the implementations across and wake the dependents.  A name ENTRY has
stopped scoping counts too: it moves back to whatever scope its parent resolves.

The entry writes only its own entries.  What it inherits is read by walking, which
is this port's stand-in for the original prototypal copy of the parent's map."
  (let* ((ctx (entry-ctx entry))
         (options (entry-options entry))
         (names (mapcar #'car (getf options :isolate)))
         (previously-scoped (gethash entry (isolate-state-scoped state)))
         ;; a dropped name has to be revisited, so the union of both name sets is
         ;; read before either table is rewritten
         (watched (union names previously-scoped :test #'equal))
         (previous (mapcar (lambda (name)
                             (cons name (cordis:context-isolate-label ctx name)))
                           watched))
         (isolate-table (cordis:context-isolate-table ctx))
         (intercept-table (cordis:context-intercept-table ctx)))
    (clrhash isolate-table)
    (dolist (name names)
      (let ((label (isolate-access state entry name t)))
        (when label
          (setf (gethash name isolate-table) label))))
    (clrhash intercept-table)
    (dolist (pair (getf options :intercept))
      (setf (gethash (car pair) intercept-table) (cdr pair)))
    (setf (gethash entry (isolate-state-scoped state)) names)
    (loop for (name . old) in previous
          for new = (cordis:context-isolate-label ctx name)
          unless (equal old new)
            collect (list name old new))))

(defun isolate-described-impl (entry reflect old new)
  "The implementation the original's service diff describes for a moved name.

The original walks the old label then the new one, keeps the last implementation
that was provided from inside ENTRY, and stops at the first one provided from
outside it.  An implementation from outside therefore wins when both labels have
one, and that choice is what decides whose dependents the notification reaches."
  (let ((chosen nil))
    (dolist (label (list old new) chosen)
      (let ((impl (and label (gethash label (cordis:reflect-store reflect)))))
        (when (and impl (cordis:impl-fiber impl))
          (setf chosen impl)
          (unless (fiber-within-context-p (cordis:impl-fiber impl) (entry-ctx entry))
            (return chosen)))))))

(defun isolate-move-implementations (entry changes)
  "Re-key an implementation whose scope moved without its plugin restarting.

A reload is driven by the plugin's own config, so a scope change alone leaves the
implementation registered under the label it was provided with and nothing under
the new one.  The move happens only when the implementation was provided from
inside this entry and the new scope is empty, which are the original's two guards:
without the first, an implementation belonging to another entry that shares the
same named realm could be carried off.

Returns (NAME OLD NEW . IMPLEMENTATION) for every name in CHANGES that had an
implementation on either side, which is the set the notification that follows
filters over.  A name with no implementation anywhere moved nothing and tells no
one."
  (let ((reflect (cordis:context-reflect (entry-ctx entry)))
        (described '()))
    (dolist (change changes)
      (destructuring-bind (name old new) change
        (when (and old new)
          (let ((moving (gethash old (cordis:reflect-store reflect)))
                (existing (gethash new (cordis:reflect-store reflect)))
                (impl (isolate-described-impl entry reflect old new)))
            (when impl
              (push (list* name old new impl) described))
            (when (and moving
                       (null existing)
                       (cordis:impl-fiber moving)
                       (fiber-within-context-p (cordis:impl-fiber moving)
                                               (entry-ctx entry)))
              (remhash old (cordis:reflect-store reflect))
              (setf (gethash new (cordis:reflect-store reflect)) moving))))))
    (nreverse described)))

(defun isolate-notify-dependents (entry described)
  "Wake the dependents a scope move left resolving the wrong way.

The reload only restarts a plugin whose own config changed, so for a scope change
it is the dependents that have to be told.  The original's filter splits them in
two: when the implementation came from inside ENTRY it is the dependents outside
that lost it, and when it came from outside it is the dependents inside, which now
resolve the name through the entry's scope, that lost it there.  A dependent on the
same side as the implementation keeps the very record it had, so waking it would
reload it for nothing."
  (let ((ctx (entry-ctx entry)))
    (cordis:reflect-notify
     (cordis:context-reflect ctx) ctx (mapcar #'car described)
     (lambda (target name)
       (destructuring-bind (old new . impl) (cdr (assoc name described :test #'equal))
         (let ((label (cordis:context-isolate-label target name)))
           (and (or (equal label old) (equal label new))
                (not (eq (fiber-within-context-p (cordis:context-fiber target) ctx)
                         (fiber-within-context-p (cordis:impl-fiber impl)
                                                 ctx))))))))))

;;; ---------------------------------------------------------------------------
;;; Realm release
;;; ---------------------------------------------------------------------------

(defun isolate-release-realms (state tree entry legacy active)
  "Release the named realms ENTRY has stopped using.

A name is released only when no live entry still names its realm, which is what
keeps a realm shared by a group's rows alive when one of the rows goes away.
ACTIVE says the entry is being replaced rather than removed, in which case a scope
its new options still declare is left alone.

The original stops the whole sweep as soon as one name is kept, where a per-name
continuation is clearly meant.  The difference only defers a release to the next
sweep, so it is reproduced here rather than silently corrected."
  (dolist (pair (getf legacy :isolate))
    (let ((name (car pair)) (label (cdr pair)))
      (unless (eq label t)
        (when (and active (equal (isolate-option-label entry name) label))
          (return-from isolate-release-realms nil))
        (let ((realm (gethash label (isolate-state-realms state))))
          (when realm
            (when (find-if (lambda (other)
                             (equal (isolate-option-label other name) label))
                           (entry-tree-entries tree))
              (return-from isolate-release-realms nil))
            (realm-delete realm name)
            (when (zerop (realm-size realm))
              (remhash label (isolate-state-realms state))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Installation
;;; ---------------------------------------------------------------------------

(defun loader-isolate (ctx tree)
  "Install the hooks that apply the :ISOLATE and :INTERCEPT entry options.

CTX is the loader's context, where the hooks live and whose fiber disposes them.
TREE is the entry tree to read live entries from when deciding whether a named
realm is still in use.

The original reaches the tree through the `loader` service on CTX, which says
`ctx.loader`.  The tree is a parameter here because that lookup goes through a
name symbol which this package and a configuration package do not share."
  (let ((state (make-isolate-state)))
    (cordis:context-on
     ctx 'loader/patch-context
     (lambda (entry next)
       (let ((changes (isolate-patch-entry state entry)))
         ;; the reload runs while the entry's context already carries the new
         ;; scope, which is what lets the plugin re-resolve it
         (funcall next)
         (let ((described (isolate-move-implementations entry changes)))
           (when described
             (isolate-notify-dependents entry described))))))
    (cordis:context-on
     ctx 'loader/partial-dispose
     (lambda (entry legacy active)
       (isolate-release-realms state tree entry legacy active)))
    state))