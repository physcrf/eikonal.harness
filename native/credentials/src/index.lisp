;;;; index.lisp --- the credential-reference service definition
;;;;
;;;; Port of `packages/credentials/credentials/src/index.ts`, the half that needs
;;;; Cordis.
;;;;
;;;; The service is an abstract provider over two key spaces that answer two
;;;; questions.  A reference answers "what is behind this environment-variable
;;;; name", layered over the process environment, the provider-managed store, and
;;;; `.env` files; one seam-wide rule binds that half, that an empty stored value
;;;; is absent everywhere, so a blank never masquerades as a configured secret.
;;;; A record key answers "what credential does this plugin hold for this id",
;;;; where nothing can layer — an authorization grant has no environment to be
;;;; read from — so presence of the record is the whole fact and
;;;; CREDENTIAL-MODIFY-RECORD is the only write path, a correct write depending
;;;; on the current value.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service key is a symbol authored here
;;;;     The original passes the string `'credentials'` to the Service
;;;;     constructor, so a provider subclass registers under it whatever it is
;;;;     called.  A native service is registered under the name its class gives
;;;;     it, and the driver's `:provide' alist maps that native name onto
;;;;     +CREDENTIALS-SERVICE-NAME+ — the symbol a consumer imports.  There is no
;;;;     INITIALIZE-INSTANCE name pinning, which was a Cordis registration trick.
;;;;   The service is a plain native service, not a `cordis:service'
;;;;     `cordis:defservice credentials (cordis:service)' becomes a DEFINE-SERVICE
;;;;     class.  The class does not inherit `cordis:service', because the adapter
;;;;     provides the instance under +CREDENTIALS-SERVICE-NAME+ and a framework
;;;;     service would be activated a second time by that provide (see
;;;;     docs/migration-playbook.md §2.8).  The registration context arrives as a
;;;;     constructor argument, so the committed-change fan-out keeps dispatching
;;;;     through the host's Cordis event bus with no `cordis:context-get'.
;;;;   There is no asynchrony
;;;;     Every method that answered a promise answers its value.  What that
;;;;     removes is the machinery around it: a listener's returned thenable, and
;;;;     the `modifyRecord` callback's awaited result.  Nothing else changes, the
;;;;     exclusion MODIFY-RECORD promises being the provider's to implement.
;;;;
;;;;   An abstract method is a method that signals
;;;;     The original declares nine abstract methods, which is a compile-time
;;;;     obligation.  Here each is a generic function whose method on CREDENTIALS
;;;;     signals, so a provider that forgets one fails at the call rather than at
;;;;     compile time — as close as a dynamically typed language comes, and the
;;;;     same shape EIKONAL.HARNESS.SPILL.SPILL's SAVE-TEXT takes.
;;;;
;;;;   The INVARIANT rethrow is not ported
;;;;     The fan-out contains every listener failure except one coded
;;;;     `INVARIANT`, which is remembered and re-signalled once the rest have run.
;;;;     The only producer of that code is the `dsh-invariants` diagnostic
;;;;     service, which this port records as not ported, and the original's check
;;;;     reads a duck-typed `code` off any thrown value, so there is no condition
;;;;     type here for it to narrow to.  Containment itself — every listener runs
;;;;     and a broken observer cannot make a durable change look failed — is
;;;;     ported in full.

(in-package #:eikonal.harness.native.credentials)

;;; ---------------------------------------------------------------------------
;;; The service name
;;; ---------------------------------------------------------------------------

(defconstant +credentials-service-name+ 'credentials
  "The key a consumer resolves the credentials seam by.

The source passes the string `'credentials'` to the Service constructor, which is
the property a consumer reaches; this port's service names are symbols a consumer
imports, so the key is the class's own symbol — one spelling both the adapter's
`:provide' alist and a consumer's read meet.")

;;; ---------------------------------------------------------------------------
;;; The abstract service
;;; ---------------------------------------------------------------------------

(define-service credentials
    (:documentation
     "Abstract credential service, provided to the surrounding tree as `credentials'.

Subclass it, implement the nine operations, and mount the subclass as one native
service.  One implementation per tree key: the adapter's provide fails on a
duplicate, which is the same one-provider-per-context rule the source got from
Cordis' duplicate-service guard.

A native provider's own service name is what the native context knows it by, so
the adapter's `:provide' entry maps that name onto +CREDENTIALS-SERVICE-NAME+.

CONTEXT is the registration context the committed-change notification fans out
through — the host's Cordis event bus, because that is where a consumer registers
its observer.  DISPOSERS is what ACTIVATE recorded and DEACTIVATE runs in reverse;
the abstract seam owns no registration of its own, so the list is normally empty.
It exists so a subclass that registers its own effects has one place to record
them and the same lifecycle contract every native service keeps.

A consumer resolves a reference once per operation and must not cache across
operations; that per-operation read is what makes a changed credential reach the
next operation without a restart.  Providers call CREDENTIAL-NOTIFY-UPDATED or
CREDENTIAL-NOTIFY-RECORD-UPDATED only after the write or reload actually
committed, so a broken observer can never make a durable change look failed.")
  ((context :initarg :context :initform nil :reader credentials-context)
   (disposers :initform '() :accessor credentials-disposers)))

(defmethod activate ((provider credentials))
  "Start PROVIDER and reset the disposer list.

The abstract seam owns no registration of its own, so the list starts empty.  A
concrete provider that registers something pushes each disposer here and
DEACTIVATE runs them reversed; the empty case is still the same contract, which is
what makes a partial ACTIVATE safe to roll back."
  (setf (credentials-disposers provider) '())
  provider)

(defmethod deactivate ((provider credentials))
  "Run every disposer PROVIDER owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, because the
abstract seam registers nothing.  A concrete provider's disposers run newest-first
and the list is cleared afterwards."
  (dolist (dispose (reverse (credentials-disposers provider)))
    (funcall dispose))
  (setf (credentials-disposers provider) '())
  (values))

(defmethod cordis:service-ctx ((provider credentials))
  "The registration context the seam's notification fan-out dispatches through.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (credentials-context provider))

(defun %unimplemented (provider operation)
  "Report that PROVIDER implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of provider))
         :operation operation))

;;; ---------------------------------------------------------------------------
;;; The reference half
;;; ---------------------------------------------------------------------------

(defgeneric credential-resolve (provider ref)
  (:documentation
   "Resolve REF to its current value, or NIL while unconfigured.

The result is a resolved-credential plist; see TYPES.LISP for the shape.
Resolution is per call: a consumer re-resolves at each operation, and an empty
stored value is absent here, so a blank never masquerades as a configured
secret.")
  (:method ((provider credentials) ref)
    (declare (ignore ref))
    (%unimplemented provider 'credential-resolve)))

(defgeneric credential-describe (provider ref)
  (:documentation
   "Describe REF for a configuration surface without exposing the value.

The result is a credential-info plist: configured state, supplying source, and
writability.  The view has no member a value could ride in, which is what lets
the whole read half cross a wire boundary.")
  (:method ((provider credentials) ref)
    (declare (ignore ref))
    (%unimplemented provider 'credential-describe)))

(defgeneric credential-set (provider ref value)
  (:documentation
   "Durably store VALUE in the provider-managed writable source.

A provider refuses while a read-only source shadows REF — the write would appear
to succeed while resolution keeps returning the shadowing value — and refuses an
empty VALUE, which is what CREDENTIAL-UNSET is for.  A provider that committed the
write calls CREDENTIAL-NOTIFY-UPDATED afterwards.")
  (:method ((provider credentials) ref value)
    (declare (ignore ref value))
    (%unimplemented provider 'credential-set)))

(defgeneric credential-unset (provider ref)
  (:documentation
   "Remove REF from the provider-managed writable source.

Removing an absent reference is a no-op, and a no-op notifies nothing.  A
provider refuses while a read-only source shadows REF, as CREDENTIAL-SET does.")
  (:method ((provider credentials) ref)
    (declare (ignore ref))
    (%unimplemented provider 'credential-unset)))

;;; ---------------------------------------------------------------------------
;;; The record half
;;; ---------------------------------------------------------------------------

(defgeneric credential-read-record (provider key)
  (:documentation
   "Read the record stored for KEY, or NIL while none is stored.

The value is returned as its owner wrote it; a grant record's payload is not
interpreted on the way out.")
  (:method ((provider credentials) key)
    (declare (ignore key))
    (%unimplemented provider 'credential-read-record)))

(defgeneric credential-describe-record (provider key)
  (:documentation
   "Describe the record stored for KEY without exposing its value.

The result is a record-info plist: presence, discriminant, and writability.")
  (:method ((provider credentials) key)
    (declare (ignore key))
    (%unimplemented provider 'credential-describe-record)))

(defgeneric credential-list-records (provider)
  (:documentation
   "Enumerate every stored record's address and tag, as a vector of entry plists.

Unlike the reference half, which has no enumeration because a configuration
surface learns which references exist from settings schemas, records have no such
discovery path: a surface that cannot list them cannot show what a user is
authorized for, nor find an orphan left by an uninstalled plugin.")
  (:method ((provider credentials))
    (%unimplemented provider 'credential-list-records)))

(defgeneric credential-modify-record (provider key mutate)
  (:documentation
   "Serialized read-modify-write over one record, the only write path.

MUTATE receives the record as it stands at the moment the write is exclusive and
returns its replacement, or NIL to leave the entry untouched; NIL is unambiguous
because a record is never NIL.  The result is the record after the write, or the
current one when MUTATE declined.

Exclusion holds across processes where the backing store supports it, which is
what makes a token refresh safe: two processes rotating one refresh token
concurrently would otherwise lose whichever wrote first.  A provider that wrote
calls CREDENTIAL-NOTIFY-RECORD-UPDATED afterwards.")
  (:method ((provider credentials) key mutate)
    (declare (ignore key mutate))
    (%unimplemented provider 'credential-modify-record)))

(defgeneric credential-delete-record (provider key)
  (:documentation
   "Remove the record stored for KEY.

Removing an absent record is a no-op, and a no-op notifies nothing.")
  (:method ((provider credentials) key)
    (declare (ignore key))
    (%unimplemented provider 'credential-delete-record)))

;;; ---------------------------------------------------------------------------
;;; Committed-change notification
;;; ---------------------------------------------------------------------------

(defun %warn-listener-failure (provider event subject condition)
  "Report one contained listener failure.

Both lines go to the service's own context logger, as they do in the original.
The event name is downcased because a Common Lisp symbol prints its name in
upper case, and the original's message spells the event the way the event is
registered.  The message is passed as an argument rather than as the control
string, so a subject or an event name holding a tilde cannot be read as format
syntax."
  (let ((logger (cordis:context-logger (cordis:service-ctx provider))))
    (cordis:logger-warn logger "~a"
                        (format nil "credentials: a ~a listener for ~s failed"
                                (string-downcase (string event)) subject))
    (cordis:logger-warn logger "~a" condition)))

(defun %fan-out (provider event subject)
  "Dispatch EVENT with SUBJECT, containing every listener failure.

Every listener runs, and a throw is logged without changing the committed
operation's outcome — a broken observer must never make a durable change look
failed.  This reaches the raw listener list rather than going through
CONTEXT-EMIT, because that function stops at the first throwing listener and
starves the ones behind it; EIKONAL.HARNESS.LLM.LLM's own notification does the same, and for
the same reason."
  (let ((ctx (cordis:service-ctx provider)))
    (dolist (listener (cordis:events-dispatch (cordis:context-events ctx)
                                               :emit event (list subject) ctx))
      (handler-case (funcall listener subject)
        (error (condition) (%warn-listener-failure provider event subject condition))))))

(defun credential-notify-updated (provider ref)
  "Fan `credentials/reference-updated` out for REF, with contained failures.

A provider calls this only after the write or reload committed."
  (%fan-out provider 'credentials/reference-updated ref))

(defun credential-notify-record-updated (provider key)
  "Fan `credentials/record-updated` out for KEY, on the same terms.

Separate from the reference event because the two key grammars are disjoint: a
listener that received both on one event could not tell which space a subject
belongs to."
  (%fan-out provider 'credentials/record-updated key))
