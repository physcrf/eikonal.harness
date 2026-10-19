;;;; translate.lisp --- what a server's capabilities permit
;;;;
;;;; Port of the capability half of `packages/lsp/lsp-stdio/src/translate.ts': the request
;;;; method each operation names, whether the server advertises that operation, whether it
;;;; allows the transient open/close a query needs, and the one position encoding this host
;;;; implements.
;;;;
;;;; Differences from the original:
;;;;   Capabilities are a string-keyed plist
;;;;     The server's `capabilities` object keeps its wire member names and is read with
;;;;     `JSON-OBJECT-FIELD'.

(in-package #:eikonal.harness.lsp.lsp-stdio)

(eikonal.harness.util.closed-set:define-closed-set +lsp-operations+ lsp-operation-p
  (:go-to-definition :find-references :go-to-implementation :hover))

(eikonal.harness.util.closed-set:define-closed-dispatch request-method (operation) +lsp-operations+
  (:go-to-definition "textDocument/definition")
  (:find-references "textDocument/references")
  (:go-to-implementation "textDocument/implementation")
  (:hover "textDocument/hover"))

(eikonal.harness.util.closed-set:define-closed-dispatch %capability-value (operation capabilities)
    +lsp-operations+
  (:go-to-definition (eikonal.harness.util.json:json-object-field capabilities "definitionProvider"))
  (:find-references (eikonal.harness.util.json:json-object-field capabilities "referencesProvider"))
  (:go-to-implementation (eikonal.harness.util.json:json-object-field capabilities "implementationProvider"))
  (:hover (eikonal.harness.util.json:json-object-field capabilities "hoverProvider")))

(defun supports-operation (capabilities operation)
  "Whether CAPABILITIES advertise OPERATION.

A provider member is present when the server sent `true' or an options object; `false' and an
absent member both mean no, and an options object is always a yes."
  (let ((value (%capability-value operation capabilities)))
    (cond
      ((null value) nil)
      ((eq value t) t)
      ((eq value :false) nil)
      ;; An options object: present, so the server supports the operation.
      (t (and (consp value) t)))))

(defun supports-transient-open (sync)
  "Whether SYNC allows the transient `didOpen'/`didClose' a query relies on.

The legacy enum form implies open/close for `Full' (1) and `Incremental' (2); the options
form requires an explicit `openClose: true', because the protocol defaults an omitted
`openClose' to false."
  (cond
    ((null sync) nil)
    ((integerp sync) (member sync '(1 2) :test #'=))
    ((consp sync) (and (eq (eikonal.harness.util.json:json-object-field sync "openClose") t) t))
    (t nil)))

(defun negotiate-position-encoding (encoding)
  "The negotiated position encoding, which this host only implements as `utf-16'.

An omitted encoding defaults to `utf-16'.  Any other value is refused: computing positions in
another encoding would silently misplace every range the host reports."
  (cond
    ((null encoding) "utf-16")
    ((equal encoding "utf-16") "utf-16")
    (t (error "server negotiated unsupported position encoding ~s; this host requires utf-16"
              encoding))))
