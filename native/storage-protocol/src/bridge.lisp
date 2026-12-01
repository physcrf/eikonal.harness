;;;; bridge.lisp --- the two directions of the storage protocol bridge
;;;;
;;;; The source system stays in the tree while `boot/' keeps its literal
;;;; EIKONAL.HARNESS.STORAGE.STORAGE symbols and the source storage-domain suite keeps
;;;; calling the legacy generics through the native hub.  Two packages spelling one
;;;; protocol would be two sets of classes and generic functions, and neither side
;;;; would dispatch the other's objects, so this file specializes each spelling on
;;;; the other's classes.
;;;;
;;;; Legacy consumer -> native object
;;;;   The source storage-domain suite mounts the native hub and keeps calling
;;;;   STORAGE-BACKEND-REGISTRY, STORAGE-MOUNT-FORM and STORAGE-FORM with the
;;;;   legacy symbols.  Each method here delegates to the native generic of the
;;;;   same name, which is the one the native hub and the native backends
;;;;   implement.  The registry operations are plain functions, so the native
;;;;   registry subclasses the source one instead (see the table section below).
;;;;
;;;; Native consumer -> legacy object
;;;;   A native storage-domain service can be handed a legacy backend registered
;;;;   through the hub, and a native hub can be handed a legacy registry.  The
;;;;   native generic therefore delegates to the legacy generic on the legacy
;;;;   classes, so a mixed stack answers both spellings.
;;;;
;;;; The conditions are bridged downward only.  ERRORS.LISP makes each native
;;;; condition a subclass of its source counterpart, so a source handler catches
;;;; a native backend's or the native hub's refusal by class and by code.  A
;;;; native handler still does not catch a source condition: the native class is
;;;; the subclass, so the legacy provider must keep its own handlers until it
;;;; retires.  The two suites use their own package's backend, so neither crosses
;;;; that direction in the tree as it stands.
;;;; This file goes away with the source system.

(in-package #:eikonal.harness.native.storage-protocol)

;;; ---------------------------------------------------------------------------
;;; The registry table
;;; ---------------------------------------------------------------------------
;;; The registry operations are plain functions on both sides, not generics, so
;;; they cannot be specialized.  The native registry subclasses the source one
;;; (REGISTRY.LISP), which makes every source operation read its effective
;;; `backends' slot; this method makes the native operations read a legacy
;;; registry's slot the same way.

(defmethod %backends
    ((registry eikonal.harness.storage.storage:backend-registry))
  (eikonal.harness.storage.storage::%backends registry))

;;; ---------------------------------------------------------------------------
;;; Legacy consumer -> native backend and unit
;;; ---------------------------------------------------------------------------

(defmethod eikonal.harness.storage.storage:backend-close
    ((backend storage-backend))
  (backend-close backend))

(defmethod eikonal.harness.storage.storage:backend-kv
    ((backend storage-backend))
  (backend-kv backend))

(defmethod eikonal.harness.storage.storage:kv-open-unit
    ((facet kv-facet) descriptor)
  (kv-open-unit facet descriptor))

(defmethod eikonal.harness.storage.storage:unit-load-all ((unit kv-unit))
  (unit-load-all unit))

(defmethod eikonal.harness.storage.storage:unit-put-record
    ((unit kv-unit) table key value)
  (unit-put-record unit table key value))

(defmethod eikonal.harness.storage.storage:unit-delete-record
    ((unit kv-unit) table key)
  (unit-delete-record unit table key))

(defmethod eikonal.harness.storage.storage:unit-backup-record
    ((unit kv-unit) table key)
  (unit-backup-record unit table key))

(defmethod eikonal.harness.storage.storage:unit-set-global
    ((unit kv-unit) value)
  (unit-set-global unit value))

(defmethod eikonal.harness.storage.storage:unit-close ((unit kv-unit))
  (unit-close unit))

;;; ---------------------------------------------------------------------------
;;; Native consumer -> legacy backend and unit
;;; ---------------------------------------------------------------------------

(defmethod backend-close
    ((backend eikonal.harness.storage.storage:storage-backend))
  (eikonal.harness.storage.storage:backend-close backend))

(defmethod backend-kv
    ((backend eikonal.harness.storage.storage:storage-backend))
  (eikonal.harness.storage.storage:backend-kv backend))

(defmethod kv-open-unit
    ((facet eikonal.harness.storage.storage:kv-facet) descriptor)
  (eikonal.harness.storage.storage:kv-open-unit facet descriptor))

(defmethod unit-load-all
    ((unit eikonal.harness.storage.storage:kv-unit))
  (eikonal.harness.storage.storage:unit-load-all unit))

(defmethod unit-put-record
    ((unit eikonal.harness.storage.storage:kv-unit) table key value)
  (eikonal.harness.storage.storage:unit-put-record unit table key value))

(defmethod unit-delete-record
    ((unit eikonal.harness.storage.storage:kv-unit) table key)
  (eikonal.harness.storage.storage:unit-delete-record unit table key))

(defmethod unit-backup-record
    ((unit eikonal.harness.storage.storage:kv-unit) table key)
  (eikonal.harness.storage.storage:unit-backup-record unit table key))

(defmethod unit-set-global
    ((unit eikonal.harness.storage.storage:kv-unit) value)
  (eikonal.harness.storage.storage:unit-set-global unit value))

(defmethod unit-close
    ((unit eikonal.harness.storage.storage:kv-unit))
  (eikonal.harness.storage.storage:unit-close unit))

;;; ---------------------------------------------------------------------------
;;; The hub routes, native `storage' class -> legacy
;;; ---------------------------------------------------------------------------

(defmethod eikonal.harness.storage.storage:storage-backend-registry
    ((hub storage))
  (storage-backend-registry hub))

(defmethod eikonal.harness.storage.storage:storage-mount-form
    ((hub storage) form facility)
  (storage-mount-form hub form facility))

(defmethod eikonal.harness.storage.storage:storage-form
    ((hub storage) form)
  (storage-form hub form))

(defmethod eikonal.harness.storage.storage:storage-domain ((hub storage))
  (storage-domain hub))

;;; ---------------------------------------------------------------------------
;;; The hub routes, legacy `storage' class -> native
;;; ---------------------------------------------------------------------------

(defmethod storage-backend-registry
    ((hub eikonal.harness.storage.storage:storage))
  (eikonal.harness.storage.storage:storage-backend-registry hub))

(defmethod storage-mount-form
    ((hub eikonal.harness.storage.storage:storage) form facility)
  (eikonal.harness.storage.storage:storage-mount-form hub form facility))

(defmethod storage-form
    ((hub eikonal.harness.storage.storage:storage) form)
  (eikonal.harness.storage.storage:storage-form hub form))

(defmethod storage-domain
    ((hub eikonal.harness.storage.storage:storage))
  (eikonal.harness.storage.storage:storage-domain hub))
