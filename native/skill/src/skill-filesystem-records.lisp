;;;; records.lisp --- the skill filesystem provider's internal records
;;;;
;;;; The provider scans roots, lists directory entries, locates skill files,
;;;; reads them, and parses frontmatter.  Each of those is a class here so the
;;;; scan passes named records instead of keyword plists; the public candidate
;;;; and definition types stay the registry's own structures.

(in-package #:eikonal.harness.native.skill-filesystem)

(defclass frontmatter-document ()
  ((data :initarg :data :initform nil :reader frontmatter-document-data)
   (body :initarg :body :initform nil :reader frontmatter-document-body))
  (:documentation
   "The mapping and body `parse-frontmatter' reads out of one skill file."))

(defun make-frontmatter-document (&key data body)
  "Build one parsed frontmatter document."
  (make-instance 'frontmatter-document :data data :body body))

(defclass skill-file-text ()
  ((path :initarg :path :initform nil :reader skill-file-text-path)
   (content :initarg :content :initform nil :reader skill-file-text-content))
  (:documentation
   "The resolved path and text one skill file read returned."))

(defun make-skill-file-text (&key path content)
  "Build one raw skill-file read."
  (make-instance 'skill-file-text :path path :content content))

(defclass parsed-skill ()
  ((name :initarg :name :initform nil :reader parsed-skill-name)
   (description :initarg :description :initform nil :reader parsed-skill-description)
   (when-to-use :initarg :when-to-use :initform nil :reader parsed-skill-when-to-use)
   (invocation :initarg :invocation :initform nil :reader parsed-skill-invocation)
   (metadata :initarg :metadata :initform nil :reader parsed-skill-metadata)
   (path :initarg :path :initform nil :reader parsed-skill-path)
   (content :initarg :content :initform nil :reader parsed-skill-content))
  (:documentation
   "One admitted skill file: its frontmatter fields and trimmed body."))

(defun make-parsed-skill (&key name description when-to-use invocation
                               metadata path content)
  "Build one admitted skill file."
  (make-instance 'parsed-skill
                 :name name
                 :description description
                 :when-to-use when-to-use
                 :invocation invocation
                 :metadata metadata
                 :path path
                 :content content))

(defclass skill-root ()
  ((path :initarg :path :initform nil :reader skill-root-path)
   (source :initarg :source :initform nil :reader skill-root-source)
   (rank :initarg :rank :initform nil :reader skill-root-rank)
   (project-root :initarg :project-root :initform nil
                 :reader skill-root-project-root)
   (skip-system :initarg :skip-system :initform nil
                :reader skill-root-skip-system)
   (trusted-host :initarg :trusted-host :initform nil
                 :reader skill-root-trusted-host))
  (:documentation
   "One directory the provider scans, with the rank it contributes."))

(defun make-skill-root (&key path source rank project-root skip-system trusted-host)
  "Build one scanned skill root."
  (make-instance 'skill-root
                 :path path
                 :source source
                 :rank rank
                 :project-root project-root
                 :skip-system skip-system
                 :trusted-host trusted-host))

(defclass skill-directory-entry ()
  ((name :initarg :name :initform nil :reader skill-directory-entry-name)
   (type :initarg :type :initform nil :reader skill-directory-entry-type)
   (path :initarg :path :initform nil :reader skill-directory-entry-path))
  (:documentation
   "One child of a scanned skill root, after symbolic links are followed."))

(defun make-skill-directory-entry (&key name type path)
  "Build one listed skill root entry."
  (make-instance 'skill-directory-entry
                 :name name :type type :path path))

(defclass skill-locator ()
  ((path :initarg :path :initform nil :reader skill-locator-path)
   (directory :initarg :directory :initform nil :reader skill-locator-directory))
  (:documentation
   "Where one discovered skill lives: its file and its resource directory."))

(defun make-skill-locator (&key path directory)
  "Build one skill locator."
  (make-instance 'skill-locator :path path :directory directory))
