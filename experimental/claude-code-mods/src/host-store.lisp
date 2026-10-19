;;;; host-store.lisp --- `$.store', one durable JSON object per plugin
;;;;
;;;; Port of the `store.*' ops of `createHostOps' in
;;;; `packages/experimental/claude-code-mods/src/host-ops.ts'.  The store is a
;;;; storage domain: one table, one record per plugin, holding a JSON object of
;;;; the plugin's keys.  A write that would push the record past the byte ceiling
;;;; is refused rather than truncated.
;;;;
;;;; Differences from the original:
;;;;   The domain is opened through the facility the caller passes
;;;;     `ctx.get('storageDomain').open(spec)' resolves the service from the
;;;;     context; here the facility is an argument, so a deployment (or a case)
;;;;     decides which backend serves the domain.
;;;;   A key that is not stated is not there
;;;;     `JSON-PARSE' keeps `null' as the symbol `NULL' and a member that is absent
;;;;     answers NIL from `JSON-OBJECT-FIELD'; the record keeps only stated keys,
;;;;     which is what `{ ...current, [name]: value }' does for a value that is
;;;;     JSON null: the member exists with a null value, and this port stores it
;;;;     as `NULL' rather than dropping it.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +store-domain-spec+
  (domain-define
   (list :name "claude_code_mods" :version 1
         :tables (list "store"
                       (make-domain-table
                        (schemastery:schema-dict (schemastery:schema-any))))))
  "The `$.store' domain: one table, one JSON record per plugin.")

(defun make-host-store (source)
  "The `$.store' state over SOURCE, opening the domain on first use.

SOURCE is the storage facility the domain opens on, or a function of no arguments
answering an already-open domain, which is what a case with its own table stub
passes."
  (let ((domain nil))
    (lambda ()
      (or domain
          (setf domain (if (functionp source)
                           (funcall source)
                           (domain-facility-open source +store-domain-spec+)))))))

(defun %store-mod-name (context op)
  (let ((mod (getf context :mod)))
    (unless mod
      (error "$.~a needs a loaded mod" op))
    (loaded-mod-name mod)))

(defun %store-record (table name)
  (or (kv-table-get table name) (list)))

(defun %store-key (input op)
  (let ((key (json-object-field input "key")))
    (unless (and (stringp key) (plusp (length key)))
      (error "$.~a key must be a non-empty string" op))
    key))

(defun host-store-ops (source)
  "The `store.*' handlers over SOURCE, as a function of the op name.

SOURCE is a storage facility or a thunk answering an open domain; see
MAKE-HOST-STORE."
  (let ((open-domain (make-host-store source)))
    (lambda (op)
      (cond
        ((equal op "store.get")
         (lambda (input context)
           (let* ((name (%store-mod-name context "store.get"))
                  (record (%store-record (domain-table (funcall open-domain) "store") name)))
             (json-object-field record (%store-key input "store.get")))))
        ((equal op "store.set")
         (lambda (input context)
           (let* ((name (%store-mod-name context "store.set"))
                  (key (%store-key input "store.set"))
                  (value (json-object-field input "value"))
                  (table (domain-table (funcall open-domain) "store"))
                  (current (%store-record table name))
                  (next (%store-with current key value))
                  (encoded (json-stringify next)))
             (when (> (length encoded) +store-max-bytes+)
               (error "$.store.set: ~a's store would exceed ~a bytes of JSON"
                      name +store-max-bytes+))
             (kv-table-put table name next)
             nil)))
        ((equal op "store.delete")
         (lambda (input context)
           (let* ((name (%store-mod-name context "store.delete"))
                  (key (%store-key input "store.delete"))
                  (table (domain-table (funcall open-domain) "store"))
                  (current (%store-record table name)))
             (when (loop for (name nil) on current by #'cddr thereis (equal name key))
               (kv-table-put table name (%store-without current key)))
             nil)))
        ((equal op "store.keys")
         (lambda (input context)
           (declare (ignore input))
           (let* ((name (%store-mod-name context "store.keys"))
                  (record (%store-record (domain-table (funcall open-domain) "store") name)))
             (coerce (loop for (key nil) on record by #'cddr collect key) 'vector))))
        (t nil)))))

(defun %store-with (record key value)
  "RECORD with KEY replaced by VALUE, appending the member when it is new."
  (if (loop for (name nil) on record by #'cddr thereis (equal name key))
      (loop for (name item) on record by #'cddr
            collect name
            collect (if (equal name key) value item))
      (append record (list key value))))

(defun %store-without (record key)
  "RECORD without KEY."
  (loop for (name item) on record by #'cddr
        unless (equal name key)
          append (list name item)))
