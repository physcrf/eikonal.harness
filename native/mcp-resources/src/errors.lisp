;;;; errors.lisp --- the refusals this module authors itself
;;;;
;;;; Port of the two plain throws in `packages/mcp/mcp-resources/src/index.ts'.
;;;; The original throws a `new Error' for each — a server name already used in
;;;; one scope, and a server name the calling agent cannot see.  Here each gets a
;;;; condition class on the module root, so the API layer catches a type rather
;;;; than matching a message, and a caller could route on a code.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per family, on a root of its own
;;;;     `Error' carries no domain type, so the classes are new information rather
;;;;     than a ported shape.  MCP-RESOURCES-ERROR-CODE is the programmatic tag;
;;;;     no caller parses a report.
;;;;
;;;;   The sentence is reproduced verbatim, rebuilt from the offending server
;;;;     The original interpolates the server name into its diagnostics and the
;;;;     ported cases assert those substrings, so each family renders the same
;;;;     sentence from the SERVER slot rather than carrying a pre-rendered MESSAGE.

(in-package #:eikonal.harness.native.mcp-resources)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition mcp-resources-error (error)
  ((code :initarg :code :reader mcp-resources-error-code))
  (:documentation
   "Base for every refusal this module authors itself.

CODE is the stable machine-readable tag — `:server-registered' or
`:server-unavailable' — and is what a caller routes on.  The base states no
report: each family renders its own sentence, because each has a different one."))

;;; ---------------------------------------------------------------------------
;;; Registration and resolution refusals
;;; ---------------------------------------------------------------------------

(define-condition mcp-resource-server-registered-error (mcp-resources-error)
  ((server :initarg :server :reader mcp-resource-server-registered-error-server))
  (:default-initargs :code :server-registered)
  (:report (lambda (condition stream)
             (format stream "MCP resource server \"~a\" is already registered in this scope"
                     (mcp-resource-server-registered-error-server condition))))
  (:documentation
   "A server name was registered twice in one scope.

SERVER is the offending name, kept so a caller can report it without parsing the
report."))

(define-condition mcp-resource-server-unavailable-error (mcp-resources-error)
  ((server :initarg :server :reader mcp-resource-server-unavailable-error-server))
  (:default-initargs :code :server-unavailable)
  (:report (lambda (condition stream)
             (format stream "MCP resource server \"~a\" is unavailable in this agent's scope"
                     (mcp-resource-server-unavailable-error-server condition))))
  (:documentation
   "A resource operation named a server the calling agent cannot see.

SERVER is the resolved name, kept so a caller can report it without parsing the
report."))
