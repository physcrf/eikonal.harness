;;;; profile-plugins.lisp --- the bundle list inside a profile manifest
;;;;
;;;; Port of `profile-plugins.ts` from `packages/boot/app-boot`, minus its
;;;; dependency inventory, listed below.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   readProfilePlugins, reconcileProfilePlugins, optionalManifest,
;;;;   bundleManifest, ProfilePluginLocation, ProfilePluginDependency,
;;;;   ProfilePluginInventory, ProfilePluginReconciliation
;;;;     List what a package manager installed: each dependency's version is read
;;;;     from `node_modules/<name>/package.json`, and whether it is a bundle is
;;;;     decided by the resolver that materializes the fallback tree.  Both halves
;;;;     need the module graph this port does not have, and the whole file exists
;;;;     to reconcile activation after a package operation, which nothing here
;;;;     performs.  What survives is the manifest write, which the profile's own
;;;;     recovery also uses.

(in-package #:eikonal.harness.boot.app-boot)

(defun write-profile-bundles (profile-dir manifest bundles)
  "Write BUNDLES as PROFILE-DIR's ordered bundle list, returning the manifest.

Every other manifest field is preserved, so a package operation's edits to the
dependency list survive a bundle activation change."
  (let ((updated (%manifest-with-bundles manifest bundles)))
    (write-profile-manifest profile-dir updated)
    updated))
