;;;; mount.lisp --- runtime plugin trees shared by Agents selecting one preset
;;;;
;;;; Port of the parts of packages/preset/agent-preset-registry/src/mount.ts this
;;;; port owns: the row audit that turns a mounted subtree into diagnostic lines,
;;;; and the mount itself — one native host tree over a registry-owned scope,
;;;; whose entries are the preset's declared child plugins.
;;;;
;;;; The native host is the only mounting path.  The earlier port kept a second
;;;; path for a Cordis entry tree while the registry's own suite still built
;;;; Cordis contexts; the host migration removed that branch together with the
;;;; reflected-store leak detector it needed, because a host group realm is opaque
;;;; and a preset's provisions stay inside its scope by construction.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Profile admission is an injected seam
;;;;     Upstream runs `prepareProfileEntries' itself.  This port takes ADMISSION,
;;;;     a function of the rows answering `(values ROWS BLOCKED)', so the policy
;;;;     (and whatever reads a plugin manifest) belongs to the deploying
;;;;     composition; EIKONAL.HARNESS.BOOT.APP-BOOT's PREPARE-PROFILE-ENTRIES is what it
;;;;     supplies.  A mount without ADMISSION mounts the rows exactly as declared.
;;;;   One condition detail
;;;;     `mountDetail' renders an Error, its AggregateError members, and its
;;;;     cause.  A Common Lisp condition has no such shape, so the detail is its
;;;;     report; a caller that aggregates failures formats them itself.

(in-package #:eikonal.harness.native.agent-preset-registry)

(defun mount-detail (condition)
  "The reportable text of a mount failure.

A CONDITION renders as its report; a string is already the detail a caller
composed."
  (if (stringp condition)
      condition
      (format nil "~a" condition)))

;;;; ROW-AUDIT and PRESET-MOUNT are the mount's own value shapes: a defstruct
;;;; accessor is a plain function, so a value crossing a scope boundary stays
;;;; readable through this package's readers.

(defstruct (row-audit (:constructor %make-row-audit (failed pending)))
  "Rows that did not reach a usable state, each rendered as one diagnostic line.

FAILED rows never started or their activation rejected; PENDING rows are waiting
for a service the composition does not supply, which a Host provider still
activating completes later."
  (failed '() :read-only t)
  (pending '() :read-only t))

(defun audit-rows (tree)
  "Audit the rows of one mounted native host tree.

The host tree has no import phase: a row that never started is a failed entry
whose ERROR is the construction refusal, and a PENDING row is waiting for
services its `:inject' names.  Answers a ROW-AUDIT; both lists are empty when
every enabled row is usable."
  (let ((failed '())
        (pending '()))
    (dolist (failure (eikonal.harness.native.host:inactive-entries tree))
      (let* ((entry (eikonal.harness.native.host:inactive-entry-entry failure))
             (outcome (eikonal.harness.native.host:inactive-entry-outcome failure))
             (id (eikonal.harness.native.host:entry-id entry))
             (name (eikonal.harness.native.host:entry-name entry)))
        (case (eikonal.harness.native.host:startup-outcome-kind outcome)
          (:failed
           (push (format nil "~a (~a): ~a" id name
                         (eikonal.harness.native.host:failure-detail outcome))
                 failed))
          (:pending
           (push (format nil "~a (~a): waiting for ~{~a~^, ~}"
                         id name
                         (eikonal.harness.native.host:startup-outcome-missing
                          outcome))
                 pending)))))
    (%make-row-audit (nreverse failed) (nreverse pending))))

(defstruct (preset-mount (:constructor %make-preset-mount (preset-id tree key)))
  "One live revision shared by Agents and scoped readers.

PRESET-ID is the preset the subtree was composed from, TREE the host tree whose
active rows form the standing composition, and KEY the standing scope key agents
are parented to."
  (preset-id nil :read-only t)
  (tree nil :read-only t)
  (key nil :read-only t))

(defun %admit-preset-rows (plugins admission warn)
  "PLUGINS as a list, with ADMISSION applied and every denial reported through WARN.

Compatibility policy decides admission first: a denied row mounts disabled, which
the audit then reads as intentionally inactive."
  (let ((rows (coerce plugins 'list)))
    (when admission
      (let ((report (lambda (row reason)
                      (when warn
                        (funcall warn (format nil "agent-preset: row ~s denied: ~a"
                                              (getf row :id) reason))))))
        (setf rows (nth-value 0 (funcall admission rows report)))))
    rows))

(defun mount-preset (ctx id plugins &key (admission nil) (warn nil))
  "Load one preset revision under its registry-owned scope.

CTX is a scope context the declaring registry owns; ID the preset identity;
PLUGINS the declared entry list.  ADMISSION, when given, is a function of the
rows answering `(values ROWS BLOCKED)' — the profile's compatibility policy,
applied before the subtree mounts so a denied row mounts disabled instead of
failing.  WARN hears one message per denied row.

The rows mount as a native host tree below CTX, so disposing the scope disposes
every row.  A host group realm is opaque: provisions stay inside the preset's
scope, which is the isolation the original's leak check enforced.  Answers a
PRESET-MOUNT; failed rows reject the mount."
  (unless (scope-of ctx)
    (error "agent-preset: mounting requires a scope"))
  (let* ((rows (%admit-preset-rows plugins admission warn))
         (tree (eikonal.harness.native.host:mount-tree ctx rows)))
    (let ((audit (audit-rows tree)))
      (when (row-audit-failed audit)
        (error (format nil "~{~a~^~%~}" (row-audit-failed audit)))))
    (%make-preset-mount id tree (scope-of ctx))))
