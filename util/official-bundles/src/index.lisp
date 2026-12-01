;;;; official-bundles.lisp --- official bundles offered by package name
;;;;
;;;; Port of `official-bundles.ts', `official-bundle-packages.ts', and the two
;;;; generated catalog entries: the on-demand bundles the distribution offers
;;;; without installing their provider runtimes, and the offline metadata a client
;;;; renders before anything is installed.
;;;;
;;;; Moved out of BOOT/APP-BOOT in the 0.2.1-rc.3 alignment: upstream keeps the
;;;; catalog in `util/official-bundles', beside the plugin manager's protected and
;;;; presented package lists, and app-boot only consumes it.
;;;;
;;;; Differences from the original:
;;;;   The catalog is data
;;;;     The generated table is the same two entries; here it is a parameter holding
;;;;     plists instead of a compiled TypeScript array.  Nothing in the port
;;;;     generates it, and a third on-demand bundle is a data edit.
;;;;   The icons ride as data URIs
;;;;     Each entry embeds its package-owned SVG, exactly as the generated file does.

(in-package #:eikonal.harness.util.official-bundles)

(alexandria:define-constant +default-profile-bundles+ '("@deepseek-ai/dsh-base")
  :test #'equalp
  :documentation "The bundle list a profile init uses for a name with no shipped template.")

(alexandria:define-constant +optional-bundles+ '("@deepseek-ai/dsh-experimental-agent-team-profile"
    "@deepseek-ai/dsh-experimental-agent-team-web-profile")
  :test #'equalp
  :documentation "The bundles the dsh installation ships for a person to switch on.

Each is a runtime dependency of the installation that declares `eikonal.harness.bundle.patch`,
is selected by no shipped template, and is offered switched off by the plugin
manager.")

(alexandria:define-constant +profile-templates+ '(("acp" "@deepseek-ai/dsh-base" "@deepseek-ai/dsh-acp-app")
    ("web" "@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app")
    ("headless" "@deepseek-ai/dsh-base" "@deepseek-ai/dsh-headless")
    ("sdk" "@deepseek-ai/dsh-base" "@deepseek-ai/dsh-sdk-app")
    ("sdk-minimal" "@deepseek-ai/dsh-sdk-minimal"))
  :test #'equalp
  :documentation "The shipped profile templates, auto-initialized on first use.

An alist of profile name to its ordered bundle list.  The original holds
`{ bundles }` records, because a template may grow more fields; a bundle list is
all any of them carries, so the record collapses into the list.")

(alexandria:define-constant +on-demand-bundles+ '("@deepseek-ai/dsh-subagent-claude-code"
    "@deepseek-ai/dsh-subagent-codex"
    "@deepseek-ai/dsh-cua-bundle")
  :test #'equalp
  :documentation "Official bundles offered without installing their provider runtimes.")

(defparameter +official-on-demand-catalog+
  (list
   (list :package-name "@deepseek-ai/dsh-subagent-claude-code"
         :meta (list :title (list :en "Claude Code subagent"
                                  :zh "Claude Code 子智能体")
                     :description (list :en "Delegate one task to Claude Code using its native authentication and settings."
                                        :zh "使用 Claude Code 原生认证和设置委派单个任务。")
                     :icon "data:image/svg+xml;base64,data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMzYiIGhlaWdodD0iMzYiIHZpZXdCb3g9IjAgMCAzNiAzNiIgZmlsbD0ibm9uZSIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIj48cmVjdCB4PSIxNC45ODkzIiB5PSIxNS4xODc3IiB3aWR0aD0iMTIuMjM2NSIgaGVpZ2h0PSIxMi4yMzY1IiByeD0iMiIgZmlsbD0idXJsKCNkc2hfcGx1Z2luX2FydF9SMGEpIiBmaWxsLW9wYWNpdHk9IjAuOCI+PC9yZWN0PjxyZWN0IHg9IjguODcxMDkiIHk9IjkuMDY5NyIgd2lkdGg9IjEyLjIzNjUiIGhlaWdodD0iMTIuMjM2NSIgcng9IjIiIGZpbGw9InVybCgjZHNoX3BsdWdpbl9hcnRfUjBiKSIgZmlsbC1vcGFjaXR5PSIwLjgiPjwvcmVjdD48ZGVmcz48bGluZWFyR3JhZGllbnQgaWQ9ImRzaF9wbHVnaW5fYXJ0X1IwYSIgeDE9IjIxLjEwNzUiIHkxPSIxNS4xODc3IiB4Mj0iMjEuMTA3NSIgeTI9IjI3LjQyNDMiIGdyYWRpZW50VW5pdHM9InVzZXJTcGFjZU9uVXNlIj48c3RvcCBzdG9wLWNvbG9yPSIjNDVFN0E0Ij48L3N0b3A+PHN0b3Agb2Zmc2V0PSIxIiBzdG9wLWNvbG9yPSIjMDU5MDlEIj48L3N0b3A+PC9saW5lYXJHcmFkaWVudD48bGluZWFyR3JhZGllbnQgaWQ9ImRzaF9wbHVnaW5fYXJ0X1IwYiIgeDE9IjE0Ljk4OTQiIHkxPSI5LjA2OTciIHgyPSIxNC45ODk0IiB5Mj0iMjEuMzA2MyIgZ3JhZGllbnRVbml0cz0idXNlclNwYWNlT25Vc2UiPjxzdG9wIHN0b3AtY29sb3I9IiM2OUI5RkYiPjwvc3RvcD48c3RvcCBvZmZzZXQ9IjEiIHN0b3AtY29sb3I9IiMzMjRERTIiPjwvc3RvcD48L2xpbmVhckdyYWRpZW50PjwvZGVmcz48L3N2Zz4K"))
   (list :package-name "@deepseek-ai/dsh-subagent-codex"
         :meta (list :title (list :en "Codex subagent"
                                  :zh "Codex 子智能体")
                     :description (list :en "Delegate one task to Codex using its native authentication and settings."
                                        :zh "使用 Codex 原生认证和设置委派单个任务。")
                     :icon "data:image/svg+xml;base64,data:image/svg+xml;base64,PHN2ZyB3aWR0aD0iMzYiIGhlaWdodD0iMzYiIHZpZXdCb3g9IjAgMCAzNiAzNiIgZmlsbD0ibm9uZSIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIj48cmVjdCB4PSIxNC45ODkzIiB5PSIxNS4xODc3IiB3aWR0aD0iMTIuMjM2NSIgaGVpZ2h0PSIxMi4yMzY1IiByeD0iMiIgZmlsbD0idXJsKCNkc2hfcGx1Z2luX2FydF9SMGEpIiBmaWxsLW9wYWNpdHk9IjAuOCI+PC9yZWN0PjxyZWN0IHg9IjguODcxMDkiIHk9IjkuMDY5NyIgd2lkdGg9IjEyLjIzNjUiIGhlaWdodD0iMTIuMjM2NSIgcng9IjIiIGZpbGw9InVybCgjZHNoX3BsdWdpbl9hcnRfUjBiKSIgZmlsbC1vcGFjaXR5PSIwLjgiPjwvcmVjdD48ZGVmcz48bGluZWFyR3JhZGllbnQgaWQ9ImRzaF9wbHVnaW5fYXJ0X1IwYSIgeDE9IjIxLjEwNzUiIHkxPSIxNS4xODc3IiB4Mj0iMjEuMTA3NSIgeTI9IjI3LjQyNDMiIGdyYWRpZW50VW5pdHM9InVzZXJTcGFjZU9uVXNlIj48c3RvcCBzdG9wLWNvbG9yPSIjNDVFN0E0Ij48L3N0b3A+PHN0b3Agb2Zmc2V0PSIxIiBzdG9wLWNvbG9yPSIjMDU5MDlEIj48L3N0b3A+PC9saW5lYXJHcmFkaWVudD48bGluZWFyR3JhZGllbnQgaWQ9ImRzaF9wbHVnaW5fYXJ0X1IwYiIgeDE9IjE0Ljk4OTQiIHkxPSI5LjA2OTciIHgyPSIxNC45ODk0IiB5Mj0iMjEuMzA2MyIgZ3JhZGllbnRVbml0cz0idXNlclNwYWNlT25Vc2UiPjxzdG9wIHN0b3AtY29sb3I9IiM2OUI5RkYiPjwvc3RvcD48c3RvcCBvZmZzZXQ9IjEiIHN0b3AtY29sb3I9IiMzMjRERTIiPjwvc3RvcD48L2xpbmVhckdyYWRpZW50PjwvZGVmcz48L3N2Zz4K"))
   (list :package-name "@deepseek-ai/dsh-cua-bundle"
         :platforms '("darwin")
         :listed-by-default nil
         :meta (list :title (list :en "Computer use" :zh "Computer Use")
                     :description (list :en "Currently supports macOS; Windows support is in development. Loads computer use for existing and new PTC sessions."
                                        :zh "目前仅支持 macOS，Windows 支持正在开发中。为已有及新建 PTC 会话加载 Computer Use。")))
   )
  "Official on-demand entries, independent of installed packages and registry
availability, with the package-owned localized text and self-contained icon.")

(defun official-bundle-catalog ()
  "The official on-demand catalog, as a fresh list."
  (copy-tree +official-on-demand-catalog+))

(defun official-bundle-entry (package-name)
  "The catalog entry for PACKAGE-NAME, or NIL when it is not an official bundle."
  (find package-name +official-on-demand-catalog+
        :key (lambda (entry) (getf entry :package-name)) :test #'equal))

(defun official-bundle-p (package-name)
  "Whether PACKAGE-NAME is an official bundle offered on demand."
  (and (member package-name +on-demand-bundles+ :test #'equal) t))

(defparameter *host-platform*
  (cond ((member :darwin *features*) "darwin")
        ((member :win32 *features*) "win32")
        (t "linux"))
  "The Host platform name bundle metadata is checked against.

Rebindable so tests can exercise both sides without depending on the machine they
run on; the vocabulary is `process.platform''s.")

(defun official-bundle-platforms (package-name)
  "The platforms PACKAGE-NAME declares, or NIL when it declares none."
  (let ((entry (official-bundle-entry package-name)))
    (and entry (getf entry :platforms))))

(defun official-bundle-platform-supported-p (package-name &optional (platform *host-platform*))
  "Whether PACKAGE-NAME may be offered on PLATFORM."
  (let ((platforms (official-bundle-platforms package-name)))
    (or (null platforms)
        (member platform platforms :test #'string=))))

(defun official-bundle-listed-by-default (package-name &optional (platform *host-platform*))
  "Whether PACKAGE-NAME is listed by default on PLATFORM.

A catalog entry that states `listedByDefault' overrides the default of true; an
entry that does not support PLATFORM is hidden even when it would otherwise be
listed, which is the original's `unsupported-platform' hidden offer."
  (let ((entry (official-bundle-entry package-name)))
    (when (and entry (official-bundle-platform-supported-p package-name platform))
      (if (member :listed-by-default entry :test #'eq)
          (getf entry :listed-by-default)
          t))))
