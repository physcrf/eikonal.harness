;;;; removal.lisp --- whether a bundle may be removed now
;;;;
;;;; Port of the guards `removeBundle' applies before it runs `pnpm remove' in
;;;; `packages/boot/plugin-manager/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   The runtime facts are arguments
;;;;     The original reads the loader's entries and the profile's started bundles.
;;;;     This port takes those facts as a plist so the order of the three refusals is
;;;;     testable:
;;;;       (:bundle (:name … :removable … :enabled …)   the bundle row, or NIL
;;;;        :hmr-p BOOL                                 whether hot reload is mounted
;;;;        :started-p BOOL                             started before this process
;;;;        :contributions ((:id … :name …) …)          rows the bundle's patch declares
;;;;        :entries ((:id … :name … :live-p …) …))     the loader's rows
;;;;   A refusal is a keyword
;;;;     `:not-removable', `:stop-profile', or `:bundle-in-use', as the original's
;;;;     ManagementFailure codes; NIL means removal may proceed.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +removal-refusals+
  '(:not-removable :stop-profile :bundle-in-use)
  "The reasons a removal is refused, in the order the checks run.")

(defun %contribution-live-p (contribution entries)
  "Whether ENTRY carries one of CONTRIBUTION's rows as a live plugin."
  (let ((id (getf contribution :id))
        (name (getf contribution :name)))
    (some (lambda (entry)
            (and (getf entry :live-p)
                 (equal (getf entry :id) id)
                 (equal (getf entry :name) name)))
          entries)))

(defun removal-refusal (facts)
  "The reason FACTS refuse a removal, or NIL when it may proceed."
  (let ((bundle (getf facts :bundle))
        (contributions (getf facts :contributions))
        (entries (getf facts :entries)))
    (cond
      ;; An absent or unmanaged bundle is not removable at all.
      ((or (null bundle) (not (getf bundle :removable)))
       :not-removable)
      ;; Without hot reload, a running bundle would keep its plugins until a restart.
      ((and (not (getf facts :hmr-p))
            (or (getf facts :started-p)
                (some (lambda (contribution) (%contribution-live-p contribution entries))
                      contributions)))
       :stop-profile)
      ;; A live row still holds the package open, so its files cannot go.
      ((some (lambda (contribution) (%contribution-live-p contribution entries))
             contributions)
       :bundle-in-use)
      (t nil))))
