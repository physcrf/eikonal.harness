;;;; registry.lisp --- roster, resolution, and document selection without a mount
;;;;
;;;; Port of the parts of packages/preset/agent-preset-registry/src/index.ts that
;;;; decide what the registry answers before any composition is mounted: which
;;;; preset is the default, how the roster is ordered and marked, which identity a
;;;; caller resolves, and what a composition document is built from.  The mount
;;;; machinery owns activation and late failure; this file takes the definitions
;;;; and their diagnostics as inputs, so it can be read and tested without a
;;;; loader.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The registry is a plist of definitions
;;;;     A definition is `(:config DEFINITION [:broken \"…\"])'; the service keeps
;;;;     them in an association list keyed by identity here, because a synchronous
;;;;     port never needs the original's promise bookkeeping to answer these.
;;;;   Refusals are one condition
;;;;     `RemoteError('agent-preset/not-found', …)' and `…/invalid' become
;;;;     AGENT-PRESET-ERROR with a :CODE member, which is the port's existing
;;;;     remote-error shape.
;;;;   The document dump is injected
;;;;     `dump(plugins, { schema: entryListSchema … })' is a YAML serializer this
;;;;     port does not have yet, so READ-DOCUMENT takes a DUMPER function; the
;;;;     serializer is a later slice and the caller decides when it is available.

(in-package #:eikonal.harness.preset.agent-preset-registry)

(define-condition agent-preset-error (error)
  ((code :initarg :code :reader agent-preset-error-code)
   (message :initarg :message :reader agent-preset-error-message)
   (agent-preset :initarg :agent-preset :reader agent-preset-error-agent-preset)
   (available :initarg :available :initform nil :reader agent-preset-error-available))
  (:documentation
   "One registry refusal, carrying the remote detail code a client switches on.

CODE is one of the `agent-preset/…' codes this package declares; AVAILABLE names
every declared identity when the refusal is a not-found.")
  (:report (lambda (condition stream)
             (format stream "~a" (agent-preset-error-message condition)))))

(defun agent-preset-not-found (id definitions)
  "Signal the not-found refusal for ID, naming every declared identity."
  (error 'agent-preset-error
         :code +agent-preset-not-found-code+
         :agent-preset id
         :available (mapcar (lambda (definition)
                              (getf (getf definition :config) :id))
                            definitions)
         :message (format nil "Unknown agent preset: ~a" id)))

(defun agent-preset-invalid (id reason)
  "Signal the invalid refusal for ID with REASON."
  (error 'agent-preset-error
         :code +agent-preset-invalid-code+
         :agent-preset id
         :message reason))

(defun agent-preset-default-id (policy)
  "The preset a subsequently created session composes.

The user-selected default wins over the deployment default; Settings owns the
former."
  (or (agent-preset-policy-selected-default policy)
      (agent-preset-policy-default policy)))

(defun agent-preset-definition-id (definition)
  (getf (getf definition :config) :id))

(defun %definition-order (definition)
  (or (getf (getf definition :config) :order) most-positive-fixnum))

(defun agent-preset-rows (definitions)
  "Every declared preset as a public record, sorted by order then identity.

An absent ORDER sorts last, which is the original's `?? Infinity'."
  (sort (mapcar (lambda (definition)
                  (let ((config (getf definition :config))
                        (broken (getf definition :broken)))
                    (make-agent-preset
                     :id (getf config :id)
                     :name (getf config :name)
                     :description (getf config :description)
                     :order (getf config :order)
                     :broken broken)))
                definitions)
        (lambda (left right)
          (let ((left-order (or (agent-preset-order left) most-positive-fixnum))
                (right-order (or (agent-preset-order right) most-positive-fixnum)))
            (if (= left-order right-order)
                (string< (agent-preset-id left) (agent-preset-id right))
                (< left-order right-order))))))

(defun agent-preset-roster (definitions default-id)
  "The selection roster: every current preset, marked when it is the default."
  (make-agent-preset-roster
   (coerce (mapcar (lambda (preset)
                     (make-agent-preset-row
                      :id (agent-preset-id preset)
                      :is-default (equal (agent-preset-id preset) default-id)
                      :name (agent-preset-name preset)
                      :description (agent-preset-description preset)
                      :broken (agent-preset-broken preset)))
                   (agent-preset-rows definitions))
           'vector)))

(defun agent-preset-resolve (definitions policy &optional id)
  "Resolve one identity without starting an Agent.

ID wins over the policy's default.  An unknown identity signals AGENT-PRESET-NOT-FOUND;
a defined-but-broken one answers its record with :BROKEN stated, because the
caller decides what a broken preset means."
  (let* ((wanted (or id (agent-preset-default-id policy)))
         (definition (find wanted definitions :key #'agent-preset-definition-id
                           :test #'equal)))
    (unless definition (agent-preset-not-found wanted definitions))
    (let ((config (getf definition :config)))
      (make-agent-preset :id (getf config :id)
                         :name (getf config :name)
                         :description (getf config :description)
                         :order (getf config :order)
                         :broken (getf definition :broken)))))

(defun agent-preset-document (definitions id &optional (dumper #'entry-list-yaml))
  "One declaration's child plugin list rendered by DUMPER, for viewing only.

DUMPER is called as `(FUNCALL DUMPER PLUGINS)' and answers the entry-list YAML
text; the default is this package's own writer, which emits the Loader's dialect
so `!!js' conditions read as declared."
  (let ((definition (find id definitions :key #'agent-preset-definition-id
                          :test #'equal)))
    (unless definition (agent-preset-not-found id definitions))
    (let ((config (getf definition :config)))
      (make-agent-preset-document
       :agent-preset (getf config :id)
       :content (funcall dumper (getf config :plugins))
       :name (getf config :name)
       :description (getf config :description)))))
