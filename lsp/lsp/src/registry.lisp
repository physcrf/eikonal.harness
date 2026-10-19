;;;; registry.lisp --- the extension-to-provider table
;;;;
;;;; Port of `packages/lsp/lsp/src/index.ts': the file-extension key a query is routed by, the
;;;; validation a provider registration performs, and the all-or-nothing rule that a bad
;;;; registration publishes nothing.
;;;;
;;;; Differences from the original:
;;;;   A provider is a plist
;;;;     `(:id "tsserver" :extension-to-language ((".ts" . "typescript") …))'.
;;;;   Registration answers a disposer
;;;;     The original returns one from `ctx.effect'; here `LSP-REGISTER-PROVIDER' answers a
;;;;     function that releases the id and every extension it claimed — the same unit of
;;;;     lifetime, without a context.

(in-package #:eikonal.harness.lsp.lsp)

(define-condition lsp-error (error)
  ((code :initarg :code :reader lsp-error-code)
   (message-text :initarg :message-text :reader lsp-error-message))
  (:report (lambda (condition stream)
             (write-string (lsp-error-message condition) stream))))

(defparameter +lsp-error-codes+
  '("LSP_INVALID_PROVIDER" "LSP_CONFLICT" "LSP_UNAVAILABLE"
    "LSP_DISPOSED" "LSP_UNSUPPORTED_OPERATION" "LSP_MALFORMED_RESPONSE")
  "Every code an LSP failure may carry.")

(defun %fail (code format-control &rest arguments)
  (error 'lsp-error :code code
         :message-text (apply #'format nil format-control arguments)))

(defun final-extension (file-path)
  "FILE-PATH's final extension as a lowercase, leading-dot key, or the empty string.

`Foo.TS' answers `.ts' and `foo.d.ts' answers `.ts', because only the final extension routes a
query.  A name with no dot, or a leading-dot dotfile like `.bashrc', answers the empty string:
neither has an extension a provider could claim.  Both separators are honored, so a caller's
platform does not change the answer."
  (let* ((slash (max (or (position #\/ file-path :from-end t) -1)
                     (or (position #\\ file-path :from-end t) -1)))
         (base (if (>= slash 0) (subseq file-path (1+ slash)) file-path))
         (dot (position #\. base :from-end t)))
    (if (or (null dot) (zerop dot))
        ""
        (string-downcase (subseq base dot)))))

(defun normalize-extension (extension)
  "EXTENSION lowercased and given a leading dot when it lacks one."
  (let ((lower (string-downcase extension)))
    (if (and (plusp (length lower)) (char= (char lower 0) #\.))
        lower
        (concatenate 'string "." lower))))

(defun extension-shape-p (extension)
  "Whether EXTENSION is a dot followed by non-dot, non-separator characters."
  (and (> (length extension) 1)
       (char= (char extension 0) #\.)
       (every (lambda (character)
                (not (member character '(#\. #\/ #\\))))
              (subseq extension 1))))

;;; ---------------------------------------------------------------------------
;;; The registry
;;;;

(defstruct (lsp-provider (:constructor make-lsp-provider (&key id extension-to-language)))
  "One language server and the extensions it claims."
  (id nil)
  (extension-to-language '()))

(defstruct (lsp-registry (:constructor make-lsp-registry))
  "The live providers and their extension routes."
  (provider-ids '())
  (routes '()))

(defun lsp-provider-ids (registry)
  "The ids currently registered, in registration order."
  (lsp-registry-provider-ids registry))

(defun %route-of (registry extension)
  (cdr (assoc extension (lsp-registry-routes registry) :test #'equal)))

(defun lsp-register-provider (registry provider)
  "REGISTRY with PROVIDER's routes, answering a disposer.

Everything is validated and conflict-checked **before** any mutation, because a half-applied
registration would leave routes pointing at a provider that never claimed them.  The
disposer releases the id and every extension together."
  (let ((id (lsp-provider-id provider))
        (entries (lsp-provider-extension-to-language provider))
        (pending '()))
    (when (or (null id) (zerop (length (string-trim '(#\Space #\Tab) id))))
      (%fail "LSP_INVALID_PROVIDER" "an LSP provider id must be a non-empty string"))
    (when (member id (lsp-registry-provider-ids registry) :test #'equal)
      (%fail "LSP_CONFLICT" "an LSP provider with id ~s is already registered" id))
    (when (null entries)
      (%fail "LSP_INVALID_PROVIDER" "LSP provider ~s registers no file extensions" id))
    (dolist (entry entries)
      (let* ((raw (car entry))
             (language (cdr entry))
             (extension (normalize-extension raw)))
        (unless (extension-shape-p extension)
          (%fail "LSP_INVALID_PROVIDER" "LSP provider ~s maps an invalid extension ~s" id raw))
        (when (or (null language) (zerop (length (string-trim '(#\Space #\Tab) language))))
          (%fail "LSP_INVALID_PROVIDER" "LSP provider ~s maps extension ~s to an empty language id"
                 id extension))
        (when (assoc extension pending :test #'equal)
          (%fail "LSP_INVALID_PROVIDER" "LSP provider ~s maps extension ~s more than once"
                 id extension))
        (push (cons extension (list :provider provider :language-id language)) pending)))
    (dolist (entry pending)
      (when (%route-of registry (car entry))
        (%fail "LSP_CONFLICT" "extension ~s is already handled by another LSP provider"
               (car entry))))
    ;; Every check passed: commit both halves together.  CLAIMED is kept because NREVERSE
    ;; destroys PENDING's structure, and the disposer must still name the same extensions.
    (let ((claimed (nreverse pending)))
    (setf (lsp-registry-provider-ids registry)
          (append (lsp-registry-provider-ids registry) (list id))
          (lsp-registry-routes registry)
          (append (lsp-registry-routes registry) claimed))
    (lambda ()
      (setf (lsp-registry-provider-ids registry)
            (remove id (lsp-registry-provider-ids registry) :test #'equal)
            (lsp-registry-routes registry)
            ;; CLAIMED holds (EXTENSION . ROUTE) pairs, so the extension is looked up in it.
            (remove-if (lambda (entry) (assoc (car entry) claimed :test #'equal))
                       (lsp-registry-routes registry)))
      nil))))

(defun lsp-route (registry file-path)
  "The route FILE-PATH is handled by, or NIL.

A route is `(:provider … :language-id "…")'."
  (%route-of registry (final-extension file-path)))

(defun lsp-query-route (registry file-path)
  "The route for FILE-PATH, refusing an unhandled extension.

The language id is what the server is told to synchronize the document as; it comes from the
route, not from the caller, so a query cannot lie about its language."
  (let ((route (lsp-route registry file-path)))
    (unless route
      (%fail "LSP_UNAVAILABLE" "no LSP provider handles ~s" file-path))
    route))
