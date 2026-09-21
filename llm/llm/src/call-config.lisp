;;;; call-config.lisp --- the conversation call header and its identity
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/call-config.ts).
;;;;
;;;; Provider routing, model, reasoning effort, and sampling values are
;;;; request-header state that can affect cache reuse.  A request waterfall
;;;; replaces them, and the loop logs a changed snapshot rather than allowing
;;;; silent per-call drift, which is what the field-wise comparison below is for.
;;;;
;;;;   call config  (:provider "…" :model "…" [:reasoning-effort "…"]
;;;;                 [:temperature 0.5] [:max-tokens 100] [:stop #("…")])
;;;;
;;;; Three differences from the original:
;;;;
;;;;   A request is a plist
;;;;     `GenerateOptions` is the plist TYPES.LISP documents, so the process-local
;;;;     identity set is keyed by object identity over plists rather than over
;;;;     JavaScript objects.
;;;;
;;;;   The identity set is weakly keyed
;;;;     `WeakSet` holds its members only while something else does.  A hash table
;;;;     with :WEAKNESS :KEY does the same here, which matters because a
;;;;     long-running process builds one request per model call and a strong table
;;;;     would retain every one of them.
;;;;
;;;;   Immutability is not re-implemented
;;;;     `callConfigEquals` only reads, and the `deepFreeze` the loop applies to
;;;;     each built request has no counterpart; see DSH.UTIL.VALUES, which drops
;;;;     it, and MESSAGE.LISP, where the detaching copy takes its place.

(in-package #:dsh.llm.llm)

(defparameter +agent-loop-requests+
  (make-hash-table :test #'eq :weakness :key)
  "The request objects this process's agent loop assembled.

Identity is the point: the marker distinguishes a request the loop built, whose
content is a pure function of the session log, from a hand-built one-shot that
merely looks the same.")

(defun call-config-equals (a b)
  "Whether A and B state the same call configuration.

Every field is compared, including the stop list element-wise, because this is
the comparison a caller runs to decide whether a proposed configuration is a real
change worth a logged header snapshot or the held one restated."
  (when (and (equal (getf a :provider) (getf b :provider))
             (equal (getf a :model) (getf b :model))
             (equal (getf a :reasoning-effort) (getf b :reasoning-effort))
             (equal (getf a :temperature) (getf b :temperature))
             (equal (getf a :max-tokens) (getf b :max-tokens)))
    (let ((stop-a (getf a :stop))
          (stop-b (getf b :stop)))
      (if (or (null stop-a) (null stop-b))
          (eq stop-a stop-b)
          (and (= (length stop-a) (length stop-b))
               (every #'string= stop-a stop-b))))))

(defun mark-agent-loop-request (request)
  "Record REQUEST as assembled by this process's agent loop, and return it."
  (setf (gethash request +agent-loop-requests+) t)
  request)

(defun is-agent-loop-request (request)
  "Whether REQUEST is the exact object MARK-AGENT-LOOP-REQUEST recorded.

A copy with the same content is not one, which is the distinction the marker
exists to make."
  (and (gethash request +agent-loop-requests+) t))
