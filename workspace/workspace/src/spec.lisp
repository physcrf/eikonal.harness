;;;; spec.lisp --- the durable workspace record and domain state
;;;;
;;;; Port of `packages/workspace/workspace/src/spec.ts': the two shapes the domain stores
;;;; and the defaults that keep an older record readable.
;;;;
;;;; Differences from the original:
;;;;   The wire object is read by hand
;;;;     `WORKSPACE-RECORD-FROM-JSON' and `WORKSPACE-DOMAIN-STATE-FROM-JSON' validate the
;;;;     members the zod schema declares, refusing a record that would otherwise be read
;;;;     with missing accounting.
;;;;   Defaults are applied on read
;;;;     `archivedSessionIds' and `pinnedSessionIds' default to empty, so a record written
;;;;     before those fields existed parses unchanged — the original's `.default([])'.

(in-package #:eikonal.harness.workspace.workspace)

(alexandria:define-constant +workspace-domain-name+ "workspace"
  :test #'equalp
  :documentation "The domain's identity in the storage composition.")

(alexandria:define-constant +workspace-domain-version+ 2
  :test #'equalp
  :documentation "The domain's version: the second generation added the archive and pin sets.")

(alexandria:define-constant +workspace-table-name+ "workspaces"
  :test #'equalp
  :documentation "The one table the domain owns.")

(defun workspace-id (value)
  "VALUE as a workspace id (branding has no runtime representation)."
  value)

(defun %require-string (object name)
  (let ((value (eikonal.harness.util.json:json-object-field object name)))
    (unless (stringp value)
      (error "workspace record ~a must be a string" name))
    value))

(defun %string-list (object name &key (default '()))
  (let ((value (eikonal.harness.util.json:json-object-field object name)))
    (cond
      ((null value) default)
      ((vectorp value) (coerce value 'list))
      ((listp value) value)
      (t (error "workspace ~a must be an array of strings" name)))))

(defun workspace-record-path (record) (getf record :path))
(defun workspace-record-title (record) (getf record :title))
(defun workspace-record-session-ids (record) (getf record :session-ids))

(defun workspace-record-from-json (object)
  "OBJECT read as one durable workspace record.

`path' is the `fs.realpath' canon stamped at create, `sessionIds' is the ordered ownership
account (array order is display order), and the timestamps are ISO-8601 strings."
  (list :path (%require-string object "path")
        :title (%require-string object "title")
        :session-ids (%string-list object "sessionIds")
        :created-at (%require-string object "createdAt")
        :updated-at (%require-string object "updatedAt")))

(defun workspace-domain-state-from-json (object)
  "OBJECT read as the registry's durable state, with the two session sets defaulted.

`initialized' distinguishes a valid empty registry from one that still needs the
header-only bootstrap; `workspaceIds' is the authoritative display order.  The archive and
pin sets are registry-global and never participate in the one-owner accounting."
  (let ((initialized (eikonal.harness.util.json:json-object-field object "initialized"))
        (pending (eikonal.harness.util.json:json-object-field object "pendingMutation")))
    (unless (or (eq initialized t) (null initialized))
      (error "workspace state initialized must be a boolean"))
    (when pending
      (let ((operation (eikonal.harness.util.json:json-object-field pending "operation")))
        (unless (member operation '("create" "delete") :test #'equal)
          (error "workspace pending mutation operation must be create or delete"))))
    (append (list :initialized (and initialized t)
                  :workspace-ids (%string-list object "workspaceIds")
                  :archived-session-ids (%string-list object "archivedSessionIds")
                  :pinned-session-ids (%string-list object "pinnedSessionIds"))
            (when (eikonal.harness.util.json:json-object-field object "defaultWorkspaceId")
              (list :default-workspace-id
                    (eikonal.harness.util.json:json-object-field object "defaultWorkspaceId")))
            (when pending
              (list :pending-mutation
                    (list :operation (eikonal.harness.util.json:json-object-field pending "operation")
                          :workspace-id (eikonal.harness.util.json:json-object-field pending "workspaceId")))))))
