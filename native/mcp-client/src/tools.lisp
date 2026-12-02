;;;; tools.lisp --- the model-facing name and the sync plan
;;;;
;;;; Port of the naming and planning half of `packages/mcp/mcp-client/src/tools.ts':
;;;; the DeepSeek function-name contract an MCP tool must be renamed to, the duplicate check
;;;; that refuses an invalid tool list, and the two-phase sync the original describes.
;;;;
;;;; Differences from the original:
;;;;   The sync is a plan
;;;;     The original fetches, disposes, and registers against a live ToolRuntime.  Here
;;;;     `MCP-TOOL-PLAN' answers what the swap would register (public name → raw tool) and
;;;;     the refusals it finds (a duplicate raw name or a public name collision), so the
;;;;     decision is testable without a registry.
;;;;   The hash is SHA-256 hex, as upstream
;;;;     A lossy normalization appends 12 hex characters of `sha256(server NUL raw)', so two
;;;;     MCP identities never collapse onto one public name.

(in-package #:eikonal.harness.native.mcp-client)

(alexandria:define-constant +max-public-name-length+ 64
  :test #'equalp
  :documentation "The DeepSeek function-name limit; a wire constant, not configuration.")

(alexandria:define-constant +public-name-hash-length+ 12
  :test #'equalp
  :documentation "Hex characters of the identity hash appended when normalization is lossy.")

(define-condition duplicate-tool-list-error (error)
  ((server :initarg :server :reader duplicate-tool-list-error-server)
   (name :initarg :name :reader duplicate-tool-list-error-name))
  (:report (lambda (condition stream)
             (format stream "mcp-client(~a): server listed tool ~s more than once — invalid tool list"
                     (duplicate-tool-list-error-server condition)
                     (duplicate-tool-list-error-name condition)))))

(defun %public-name-character-p (character)
  "Whether CHARACTER is allowed in a DeepSeek function name."
  (or (alphanumericp character)
      (char= character #\_)
      (char= character #\-)))

(defun %normalized-name (text)
  (map 'string (lambda (character)
                 (if (%public-name-character-p character) character #\_))
       text))

(defun public-tool-name (server-name raw-name)
  "The model-facing public name for one MCP tool.

The clean case is `mcp__<server>__<raw>' verbatim.  When replacement or length changes the
name, a 12-hex SHA-256 of `(server, raw)' is appended — truncated to fit — so distinct MCP
identities never collapse into one public name."
  (let* ((joined (format nil "mcp__~a__~a" server-name raw-name))
         (normalized (%normalized-name joined)))
    (if (and (equal normalized joined)
             (<= (length normalized) +max-public-name-length+))
        normalized
        (let* ((hash (subseq (eikonal.harness.util.crypto:sha256-hex
                              (format nil "~a~c~a" server-name #\Null raw-name))
                             0 +public-name-hash-length+))
               (room (- +max-public-name-length+ +public-name-hash-length+ 1)))
          (format nil "~a_~a" (subseq normalized 0 (min room (length normalized))) hash)))))

(defun mcp-tool-plan (server-name raw-names)
  "The registration plan for RAW-NAMES, or a refusal.

Answers an alist of public name → raw name in the server's order.  A raw name listed twice
is refused — an ambiguous tool list is the server's bug, and registering one of the two
would hide it.  Two distinct raw names that normalize onto one public name are refused too,
because the registry would otherwise silently keep whichever came last."
  (let ((plan '()))
    (dolist (raw raw-names)
      (when (> (count raw raw-names :test #'equal) 1)
        (error 'duplicate-tool-list-error :server server-name :name raw))
      (let ((public (public-tool-name server-name raw)))
        (when (assoc public plan :test #'equal)
          (error "mcp-client(~a): tools ~s and ~s both normalize to ~s"
                 server-name (cdr (assoc public plan :test #'equal)) raw public))
        (setf plan (append plan (list (cons public raw))))))
    plan))
