;;;; profile.lisp --- profile discovery, initialization, and layer composition
;;;;
;;;; Port of `profile.ts` from `packages/boot/app-boot`, minus the module-fallback
;;;; family listed below.
;;;;
;;;; A profile is a directory under `$DSH_HOME/profiles/<name>` holding a manifest
;;;; (out-of-tree plugin dependencies plus the ordered `bundles` list) and the
;;;; user's own patch layer, applied after every bundle layer.  A bundle is a
;;;; package whose manifest declares `eikonal.harness.bundle.patch`; the tree is composed by
;;;; applying each bundle's patch list in `bundles` order over an empty entry
;;;; list, then the profile's own patches, then any launcher layers.
;;;;
;;;; Two things differ from the original beyond naming:
;;;;
;;;; The manifest is Lisp data, not `package.json`
;;;;   A manifest is read as data in the same dialect a configuration is, so the
;;;;   port needs no JSON reader, and a bundle's manifest is checked by the same
;;;;   reader that checks a profile's.  The file is `manifest.lisp` and the user
;;;;   patch layer is `cordis.patch.lisp`, which is the same rename the boot
;;;;   configuration already took from `cordis.yml`.
;;;;
;;;; A bundle is resolved from two directories, not through `node_modules`
;;;;   The original probes Node's own module search paths from two anchors, which
;;;;   is what makes an in-box bundle always come from the same installation as
;;;;   the running eikonal.harness.  There is no module graph here -- a plugin name resolves
;;;;   against the plugin table -- so the probe is reduced to the two anchors
;;;;   themselves: a bundle is a directory named by the package name beside the
;;;;   installation manifest, or inside the profile.  The precedence contract
;;;;   survives; the search path does not.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   healProfilesModuleFallback, healIsolatedProfileModuleFallback,
;;;;   unlinkProfileModuleFallback, createProfileResolutionGeneration,
;;;;   resolveModuleFallbackEntries, moduleFallbackCurrent, ensureSymlink,
;;;;   ensureProfileSymlink, ensureModuleProxy, packageProxySource,
;;;;   packageEntryFromPackage, ownedPackageNames, removeProfileSymlink,
;;;;   dependencyClosure, healProfileModuleFallback, installedProfilePackageNames
;;;;     Materialize a `node_modules` tree: symlinks, or ESM proxies when the
;;;;     process runs from pkg's virtual filesystem.  Its whole purpose is to give
;;;;     an out-of-tree plugin the installation's single module instance, which a
;;;;     port with no module graph has nothing to give.  The `resolve.exports`
;;;;     dependency and the `pkg` detection go with it.
;;;;
;;;;   ProfileModuleFallbackOptions, ProfileResolutionEntry,
;;;;   ProfileResolutionGeneration, ProfileResolutionMode
;;;;     Data types for the same materialization, with no producer left.
;;;;
;;;; Two diagnostics lose a remedy sentence that named a `dsh plugin` command:
;;;; this port has no plugin CLI, and naming a command that does not exist is
;;;; worse than naming none.

(in-package #:eikonal.harness.boot.app-boot)

;;; ---------------------------------------------------------------------------
;;; Where profiles live and what they are called
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +profiles-dir+ "profiles"
  :test #'equalp
  :documentation "Directory under the harness home holding every profile.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string; SBCL
compares a redefined constant by EQL and two equal strings never are.")

(alexandria:define-constant +profile-patch-filename+ "cordis.patch.lisp"
  :test #'equalp
  :documentation "The user patch layer inside a profile directory.

Hot-reloaded on long-lived surfaces, which is why the loader is handed its
patches rather than reading the file itself.")

(alexandria:define-constant +profile-manifest-filename+ "manifest.lisp"
  :test #'equalp
  :documentation "The manifest inside a profile directory, and inside every bundle.

One name for both, as the original uses one `package.json` for both.")

(alexandria:define-constant +installation-owned-profile-tuples+ '(("headless" "@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app"
     "@deepseek-ai/dsh-headless"))
  :test #'equalp
  :documentation "Installation-owned bundle tuples normalized to the shipped template.

A tuple that a shipped installation wrote once and has since retired: a profile
still holding exactly it is migrated on load, and any other list is left alone.")

;;; ---------------------------------------------------------------------------
;;; The manifest
;;; ---------------------------------------------------------------------------

(defun %plist-p (value)
  "Return T when VALUE is a property list with keyword keys.

An empty list is a property list, which is what an empty manifest is: the
original's check is that the parsed file is a JSON object, and `{}` passes it.
Anything that is not a list at all is refused here rather than by the loop."
  (and (listp value)
       (loop for tail on value by #'cddr
             always (and (consp tail)
                         (keywordp (car tail))
                         (consp (cdr tail))))))

(defun %plist-set (plist key value)
  "PLIST with KEY set to VALUE, appending KEY when it does not carry it.

The result is a fresh list, so a caller that spreads a manifest into a new one
does not disturb the manifest it read."
  (if (loop for (name nil) on plist by #'cddr thereis (eq name key))
      (loop for (name item) on plist by #'cddr
            append (if (eq name key) (list key value) (list name item)))
      (append plist (list key value))))

(defun manifest-bundles (manifest)
  "The ordered bundle list of MANIFEST, or NIL when it declares none."
  (let* ((dsh (getf manifest :dsh))
         (profile (and (listp dsh) (getf dsh :profile))))
    (and (listp profile) (getf profile :bundles))))

(defun manifest-bundle-platforms (manifest)
  "The platforms MANIFEST's bundle declares it loads on, or NIL.

A bundle that declares none loads everywhere, which is what every shipped bundle
in this port does.  The declaration is an allowlist of platform names, matching the
`dsh.bundle.platforms' field upstream added for bundles whose binaries only exist
on one system."
  (let* ((dsh (getf manifest :dsh))
         (bundle (and (listp dsh) (getf dsh :bundle)))
         (platforms (and (listp bundle) (getf bundle :platforms))))
    (when (and (listp platforms) (every #'stringp platforms))
      platforms)))

(defparameter *current-platform*
  (cond ((member :darwin *features*) "darwin")
        ((member :win32 *features*) "win32")
        (t "linux"))
  "The platform name bundle manifests are checked against.

The names are the ones a manifest declares, the same vocabulary upstream takes
from `process.platform'.  Rebindable so tests can exercise both sides without
depending on the machine they run on.")

(defun bundle-platform-supported-p (platforms &optional (platform *current-platform*))
  "Whether a bundle declaring PLATFORMS may load on PLATFORM.

PLATFORMS is the declaration from `manifest-bundle-platforms': NIL or an empty
list supports every platform, and a non-empty list is an allowlist."
  (or (null platforms)
      (member platform platforms :test #'string=)))

(defun manifest-bundle-patch (manifest)
  "The patch file MANIFEST declares as its bundle's layer, or NIL.

A manifest without one is not a bundle: naming a bundle-less package as a layer
is a misconfiguration, which LOAD-PROFILE-DIRECTORY reports."
  (let* ((dsh (getf manifest :dsh))
         (bundle (and (listp dsh) (getf dsh :bundle))))
    (and (listp bundle) (getf bundle :patch))))

(defun %manifest-with-bundles (manifest bundles)
  "MANIFEST with its `eikonal.harness.profile.bundles` list replaced by BUNDLES.

Every other manifest field, and every other `eikonal.harness.profile` field, is preserved:
the original spreads `manifest.eikonal.harness.profile` into the replacement for the same
reason."
  (let* ((dsh (getf manifest :dsh))
         (profile (and (listp dsh) (getf dsh :profile))))
    (%plist-set manifest :dsh
                (%plist-set dsh :profile
                            (%plist-set profile :bundles (copy-list bundles))))))

(defun read-profile-manifest (bin-name dir)
  "Read the manifest of the profile or bundle in DIR.

BIN-NAME prefixes the diagnostic.  A file that cannot be read, or whose text is
not a property list, signals: a manifest that cannot be parsed is a
misconfiguration, never a profile to skip."
  (let ((path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (let ((text (handler-case (uiop:read-file-string path)
                  (error (condition)
                    (error 'file-read-error
                           :bin-name bin-name :label "profile manifest"
                           :file path :cause condition)))))
      (let ((parsed (handler-case (read-data-text text)
                      (error (condition)
                        (error 'profile-manifest-data-error
                               :bin-name bin-name :file path :cause condition)))))
        (unless (%plist-p parsed)
          (error 'profile-manifest-shape-error :bin-name bin-name :file path))
        parsed))))

(defun write-profile-manifest (dir manifest)
  "Write MANIFEST as DIR's manifest, pretty-printed and newline-terminated.

The original writes two-space JSON with a trailing newline, so a manifest a
person edits by hand diffs cleanly against one dsh wrote."
  (with-open-file (stream (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                          :direction :output :if-exists :supersede
                          :if-does-not-exist :create)
    (let ((*print-pretty* t))
      (prin1 manifest stream))
    (terpri stream))
  manifest)

;;; ---------------------------------------------------------------------------
;;; Initializing a profile
;;; ---------------------------------------------------------------------------

(defparameter +profile-patch-template+
  (format nil ";; Your patch layer for this dsh profile, applied after every bundle layer:~%~
              ;; a top-level list of loader patch entries (id-targeted config~%~
              ;; overrides, disables, and insert lists; (:expr FORM) expressions~%~
              ;; allowed).~%~
              ()~%")
  "The user patch layer a new profile starts with.")

(defun init-profile (dir bundles)
  "Initialize DIR as a profile: manifest and empty user patch layer.

Existing files are never touched, so re-running is a no-op on an initialized
profile.  The original also writes a `pnpm-workspace.yaml` for the hoisted linker
out-of-tree plugins need; this port has no package manager to configure."
  (ensure-directories-exist (uiop:ensure-directory-pathname dir))
  (let ((manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (when (file-absent-p manifest-path)
      (write-profile-manifest
       dir (list :name (format nil "dsh-profile-~a" (%basename dir))
                 :private t
                 :dependencies '()
                 :dsh (list :profile (list :bundles (copy-list bundles)))))))
  (let ((patch-path (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)))
    (when (file-absent-p patch-path)
      (with-open-file (stream patch-path :direction :output :if-exists :supersede
                                         :if-does-not-exist :create)
        (write-string +profile-patch-template+ stream))))
  dir)

;;; ---------------------------------------------------------------------------
;;; Resolving a profile and its bundles
;;; ---------------------------------------------------------------------------

(defun resolve-profile-dir (name &optional (home (eikonal.harness.util.home-paths:resolve-dsh-home)))
  "Resolve a profile's directory under HOME, which may not exist yet.

A name is a single path component, so a separator, a relative reference, or the
empty string is refused rather than joined.  `node_modules` is refused as well:
the original reserves that sibling for the flat module fallback it maintains,
which this port has no counterpart for, and the name stays refused so that the
two implementations agree on which strings are profile names.

HOME defaults to the harness home, resolved at each call rather than at load."
  (when (or (string= name "")
            (search "/" name)
            (search "\\" name)
            (string= name ".")
            (string= name "..")
            (string= name "node_modules"))
    (error 'invalid-profile-name-error :name name))
  (eikonal.harness.util.home-paths:join-path home +profiles-dir+ name))

(defun resolve-bundle-dir (bin-name package-name install-anchor profile-dir)
  "Resolve one bundle package's directory, or signal when there is none.

INSTALL-ANCHOR is the manifest path of the running dsh installation and
PROFILE-DIR the profile's own directory.  Installation first is the contract that
an in-box bundle always comes from the same installation as the running dsh,
never from a profile-local copy.

The original walks Node's module search paths from each anchor; this port has no
module graph, so each anchor is probed directly for a directory named by
PACKAGE-NAME.  A scoped name keeps its separator and so lands one level deeper,
which is how the original's `node_modules` layout reads too."
  (dolist (root (list (%dirname install-anchor) profile-dir))
    (let ((candidate (eikonal.harness.util.home-paths:join-path root package-name)))
      (unless (file-absent-p
               (eikonal.harness.util.home-paths:join-path candidate +profile-manifest-filename+))
        (return-from resolve-bundle-dir candidate))))
  (error 'profile-bundle-resolution-error
         :bin-name bin-name :package-name package-name :profile-dir profile-dir))

;;; ---------------------------------------------------------------------------
;;; The loaded profile
;;; ---------------------------------------------------------------------------

(defstruct (profile-layer (:constructor make-profile-layer (&key package-name package-dir
                                                                patch-path patches)))
  "One resolved bundle layer of a profile."
  (package-name nil :type string :read-only t)
  (package-dir nil :type string :read-only t)
  (patch-path nil :type string :read-only t)
  (patches '() :type list :read-only t))

(defstruct (profile (:constructor make-profile (&key name dir layers patch-path patches
                                                   skipped-bundles)))
  "A loaded profile: its resolved bundle layers plus the user's own patch layer.

SKIPPED-BUNDLES names the declared bundles whose platform does not match this
machine, in declaration order.  They are skipped rather than refused, and the
manifest is left alone, so the same profile still loads on the platform the bundle
was built for."
  (name nil :type string :read-only t)
  (dir nil :type string :read-only t)
  (layers '() :type list :read-only t)
  (patch-path nil :type string :read-only t)
  (patches '() :type list :read-only t)
  (skipped-bundles '() :type list :read-only t))

(defun same-bundles (left right)
  "Return T when the two bundle lists hold the same names in the same order."
  (equal left right))

(defun normalize-shipped-profile (name dir manifest)
  "Migrate an exact installation-owned bundle tuple to its shipped template.

Every other manifest field is preserved, and any other bundle list is returned
untouched.  The original tells an absent `bundles` key from an empty list; here
both read as NIL, and neither can equal a retired tuple, so the two cases cannot
differ in an answer."
  (let ((installation-owned (cdr (assoc name +installation-owned-profile-tuples+
                                        :test #'string=)))
        (template (cdr (assoc name +profile-templates+ :test #'string=))))
    (if (and template installation-owned
             (same-bundles (manifest-bundles manifest) installation-owned))
        (write-profile-manifest dir (%manifest-with-bundles manifest template))
        manifest)))

(defun load-profile-directory (bin-name dir install-anchor &key (user-layer t))
  "Load the initialized profile in DIR without going through the harness home.

This is what an application-owned profile uses, whose package project and
lifecycle belong to that application.  INSTALL-ANCHOR is the owning dsh
installation's manifest path and is the first bundle anchor.  USER-LAYER NIL
skips the profile's own patch file, so a bundles-only consumer cannot fail on a
broken user layer."
  (let* ((manifest (read-profile-manifest bin-name dir))
         (bundles (manifest-bundles manifest))
         (skipped '())
         (layers (loop for package-name in bundles
                       append (let* ((package-dir (resolve-bundle-dir bin-name package-name
                                                                      install-anchor dir))
                                     (bundle-manifest (read-profile-manifest bin-name package-dir)))
                                ;; A bundle built for another platform is skipped
                                ;; before its patch is read, so an unreadable
                                ;; patch on this machine cannot fail the load.
                                (if (bundle-platform-supported-p
                                     (manifest-bundle-platforms bundle-manifest))
                                    (let ((declared (manifest-bundle-patch bundle-manifest)))
                                      (unless declared
                                        (error 'profile-bundle-patch-error
                                               :bin-name bin-name
                                               :package-name package-name))
                                      (let ((patch-path (%resolve package-dir declared)))
                                        (list (make-profile-layer
                                               :package-name package-name
                                               :package-dir package-dir
                                               :patch-path patch-path
                                               :patches (load-overlay-patches bin-name patch-path)))))
                                    (progn
                                      (push package-name skipped)
                                      '())))))
         (patch-path (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+))
         (patches (if (and user-layer (not (file-absent-p patch-path)))
                      (load-overlay-patches bin-name patch-path)
                      '())))
    (make-profile :name (%basename dir) :dir dir :layers layers
                  :patch-path patch-path :patches patches
                  :skipped-bundles (nreverse skipped))))

(defun load-profile (bin-name name install-anchor &key (home (eikonal.harness.util.home-paths:resolve-dsh-home))
                                                (user-layer t))
  "Load the profile NAME from HOME, initializing a shipped template if needed.

A name with no directory and no shipped template is a misconfiguration rather
than an empty profile.  INSTALL-ANCHOR is the first bundle anchor; USER-LAYER
NIL skips the profile's own patch file.

HOME is a keyword rather than the original's fourth positional, because the
option beside it is a keyword here and Common Lisp allows only one of the two in
a lambda list.  HOME is resolved at each call rather than at load, so a caller
that changes `$DSH_HOME` between calls sees the change."
  (let ((dir (resolve-profile-dir name home)))
    (when (file-absent-p (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+))
      (let ((template (cdr (assoc name +profile-templates+ :test #'string=))))
        (unless template
          (error 'profile-missing-error :bin-name bin-name :name name))
        (init-profile dir template)))
    (normalize-shipped-profile name dir (read-profile-manifest bin-name dir))
    (load-profile-directory bin-name dir install-anchor :user-layer user-layer)))

;;; ---------------------------------------------------------------------------
;;; Composing the layers
;;; ---------------------------------------------------------------------------

(defun compose-entries (layers &optional warn)
  "Compose LAYERS into the effective entry list over an empty root.

This is the same single APPLY-ENTRY-PATCHES call the boot include makes, so flag
derivation and a configuration dump see exactly what mounts.  WARN is a sink for
the patches that matched nothing; the default is silent because a boot repeats
them through the loader's logger.

The patches are cloned first.  APPLY-ENTRY-PATCHES detaches the row list but
takes an insert row from the patch list by reference, so composing the same
layers twice would otherwise let the second result share rows with the first."
  (let ((flattened '()))
    (dolist (layer layers)
      (dolist (patch layer)
        (push (cosmokit:clone patch) flattened)))
    (cordis-include:apply-entry-patches
     '() (nreverse flattened)
     (lambda (control &rest arguments)
       (when warn
         (funcall warn (%substitute-code control arguments)))))))
