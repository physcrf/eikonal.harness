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

(in-package #:eikonal.harness.native.session)

(defun %adapter-defaults (header)
  "HEADER's adapter-default record, or NIL when it states none.

An empty object is not a record here — it is `EIKONAL.HARNESS.UTIL.JSON:+EMPTY-OBJECT+`, the
keyword that package spells `{}` with — and it marks nothing, which is what the
original's `adapterDefaults?.reasoningEffort` reads off `{}`.  Returning NIL for
it is what keeps the three readers below total."
  (let ((defaults (getf header :adapter-defaults)))
    (and (%record-p defaults) defaults)))

(defun %adapter-default-marker (header key)
  "Whether HEADER's adapter defaults mark KEY as materialized by the adapter."
  (let ((defaults (%adapter-defaults header)))
    (and defaults (eq (getf defaults key) t))))

(defun canonical-header (header)
  "Normalize HEADER to the one canonical form.

An adapter-default record that marks nothing is dropped, and so is an empty tool
list, matching how a request is built.  HEADER is not mutated; the answer is a
fresh plist.

Both optional fields are read through tests that a `{}' fails rather than trips:
this is the function a request builder runs on the header it just assembled, so an
empty record reaching it is the ordinary case, not a malformed one."
  (let ((defaults (%adapter-defaults header))
        (tools (getf header :tools))
        (canonical (list :config (getf header :config))))
    (when (and defaults
               (or (eq (getf defaults :reasoning-effort) t)
                   (eq (getf defaults :max-tokens) t)))
      (setf canonical (append canonical (list :adapter-defaults defaults))))
    (when (and (%array-p tools) (plusp (length tools)))
      (setf canonical (append canonical (list :tools tools))))
    canonical))

(defun %same-schema (a b)
  "Whether two tool schemas hold the same data.

See the file header for how this differs from the original's serialized
comparison."
  (deep-equal-json a b))

(defun header-equals (a b)
  "Whether two canonical headers state the same request.

Every field is compared: the call configuration through EIKONAL.HARNESS.LLM.LLM's
CALL-CONFIG-EQUALS, the two adapter-default markers, and the tool schemas in
order.  An absent tool list and an empty one are the same canonical absence."
  (and (call-config-equals (getf a :config) (getf b :config))
       (eq (%adapter-default-marker a :reasoning-effort)
           (%adapter-default-marker b :reasoning-effort))
       (eq (%adapter-default-marker a :max-tokens)
           (%adapter-default-marker b :max-tokens))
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
            do (setf state (canonical-header (request-header-event-header event))))
    state))
