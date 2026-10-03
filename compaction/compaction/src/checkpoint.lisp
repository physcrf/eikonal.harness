;;;; checkpoint.lisp --- the correlated replacement source
;;;;
;;;; Port of `compaction/src/checkpoint.ts'.
;;;;
;;;; A successful compaction replaces the selected surface span with one
;;;; `user/message' whose source is a checkpoint.  The source is a pure value
;;;; correlated with the transaction, not a message the backend authors twice:
;;;; COMPACT-CHECKPOINT-SOURCE builds it and IS-COMPACT-CHECKPOINT-SOURCE
;;;; recognizes it after a log round-trip, both without this root's Context merge,
;;;; which is why upstream keeps them on a cordis-free leaf.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   The marker is a plist
;;;;     `Object.freeze({ kind: 'plugin', plugin: 'compact' })' and a message
;;;;     source is the plist `(:kind :plugin :plugin "compact")' here, which is
;;;;     the shape DSH.LLM.LLM spells a source with.  Freezing has no counterpart:
;;;;     the session snapshots and deep-freezes the payload it logs, so a caller
;;;;     that mutates its own input afterwards cannot reach the log.
;;;;   The keys are keywords and the values are what the wire carries
;;;;     `kind' and `plugin' are keywords; `plugin' stays the string `"compact"'
;;;;     because it is a plugin name, not this port's interned discriminant (the
;;;;     reading DSH.CORE.SESSION's event-type vocabulary takes).
;;;;   An absent command is an absent member
;;;;     `sourceCommandId === undefined ? {} : { sourceCommandId }' is the same
;;;;     collapse here: the member is added only when one was given, so a
;;;;     checkpoint of an automatic compaction carries no key rather than a NIL.

(in-package #:dsh.compaction.compaction)

(defparameter +compact-checkpoint-marker+
  (list :kind :plugin :plugin "compact")
  "The backend-independent marker every concrete checkpoint carries.

A parameter rather than a constant because SBCL compares a constant's new value
with the old one by EQL when it reloads a fasl, and a list built by the reader is
a fresh cons each time.")

(defun compact-checkpoint-source (compaction-id &optional source-command-id)
  "Create a checkpoint source correlated with one compaction transaction.

COMPACTION-ID is the owning identity and SOURCE-COMMAND-ID the initiating manual
command, when present.  Answers the source a replacement `user/message' carries:
the marker, the identity, and the command only when one was given.  APPEND copies
the marker, so the answer never shares structure with the parameter."
  (if source-command-id
      (append +compact-checkpoint-marker+
              (list :compaction-id compaction-id
                    :source-command-id source-command-id))
      (append +compact-checkpoint-marker+
              (list :compaction-id compaction-id))))

(defun is-compact-checkpoint-source (source)
  "Whether SOURCE identifies a compaction checkpoint.

SOURCE is a message source restored from a surface user message.  Answers T when
it carries the backend-independent checkpoint marker — a plugin source naming the
`compact' plugin — so a consumer recognizes and correlates a replacement without
knowing which backend wrote it."
  (and (eq (getf source :kind) :plugin)
       (equal (getf source :plugin) (getf +compact-checkpoint-marker+ :plugin))
       t))