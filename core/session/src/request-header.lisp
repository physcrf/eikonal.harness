;;;; request-header.lisp --- reconstructing the header a request was built under
;;;;
;;;; Port of packages/core/session/src/request-header.ts.
;;;;
;;;; A `request/header' event is a full snapshot of the call configuration and
;;;; the assembled tool schemas for the next request.  Anyone holding a session
;;;; log reconstructs the header in force at any point by taking the latest
;;;; snapshot; the loop uses the same equality helper to avoid logging a header
;;;; that did not change.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The system prompt is not a header field
;;;;     It never was here either: upstream normalizes it away and derives it as
;;;;     surface node 0, a `system/message' event.  What is ported is the
;;;;     normalization that makes an empty tool list and an empty adapter-default
;;;;     record absent fields, so one representation reaches logging, folding,
;;;;     and comparison.
;;;;
;;;;   Schema equality is structural, not serialized
;;;;     The original compares `JSON.stringify(a) === JSON.stringify(b)', which
;;;;     is order-sensitive over object keys.  DEEP-EQUAL-JSON ignores plist key
;;;;     order, so two schemas differing only in key order compare equal here.
;;;;     Two schemas assembled through the same path — the case the original
;;;;     names — never differ in key order, so the difference is reachable only
;;;;     by a hand-built schema.

(in-package #:dsh.core.session)

(defun canonical-header (header)
  "Normalize HEADER to the one canonical form.

An adapter-default record that marks nothing is dropped, and so is an empty tool
list, matching how a request is built.  HEADER is not mutated; the answer is a
fresh plist."
  (let ((defaults (getf header :adapter-defaults))
        (tools (getf header :tools))
        (canonical (list :config (getf header :config))))
    (when (or (eq (getf defaults :reasoning-effort) t)
              (eq (getf defaults :max-tokens) t))
      (setf canonical (append canonical (list :adapter-defaults defaults))))
    (when (and tools (plusp (length tools)))
      (setf canonical (append canonical (list :tools tools))))
    canonical))

(defun %same-schema (a b)
  "Whether two tool schemas hold the same data.

See the file header for how this differs from the original's serialized
comparison."
  (deep-equal-json a b))

(defun header-equals (a b)
  "Whether two canonical headers state the same request.

Every field is compared: the call configuration through DSH.LLM.LLM's
CALL-CONFIG-EQUALS, the two adapter-default markers, and the tool schemas in
order.  An absent tool list and an empty one are the same canonical absence."
  (and (call-config-equals (getf a :config) (getf b :config))
       (eq (getf (getf a :adapter-defaults) :reasoning-effort)
           (getf (getf b :adapter-defaults) :reasoning-effort))
       (eq (getf (getf a :adapter-defaults) :max-tokens)
           (getf (getf b :adapter-defaults) :max-tokens))
       (let ((a-tools (or (getf a :tools) (vector)))
             (b-tools (or (getf b :tools) (vector))))
         (and (= (length a-tools) (length b-tools))
              (every #'%same-schema a-tools b-tools)))))

(defun fold-request-header (events &optional from)
  "Fold the header events of EVENTS into the header in force after the last one.

Non-header events are skipped.  FROM continues a previous fold, which is what
lets a live session keep the same state incrementally; without it the answer is
NIL until a header event appears.  This is the pure offline reconstruction path."
  (let ((state from))
    (loop for event across events
          when (eq (event-type event) :request/header)
            do (setf state (canonical-header (getf (event-data event) :header))))
    state))
