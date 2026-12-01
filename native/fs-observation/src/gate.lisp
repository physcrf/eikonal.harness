;;;; gate.lisp --- the observed-state gate
;;;;
;;;; Ported from EIKONAL.HARNESS.FS.FS-OBSERVATION-POLICY with the wiring removed:
;;;; the state, the owner seam, and the four decisions are unchanged, because they
;;;; are the policy's whole substance.  What moved is the registration, which this
;;;; system states as activate/deactivate on a native service.

(in-package #:eikonal.harness.native.fs-observation)

(defclass observed-state-gate ()
  ((observed :initform (make-hash-table :weakness :key :test #'eq)
             :accessor gate-observed))
  (:documentation
   "Per-load observed-file state: OWNER -> TARGET-KEY -> observation.

An entry's presence is the prior-observation record, and its :KIND keeps a
confirmed absence distinct from a target never seen."))

(defun make-observed-state-gate ()
  (make-instance 'observed-state-gate))

(defun gate-get (gate owner target-key)
  (let ((by-target (gethash owner (gate-observed gate))))
    (and by-target (gethash target-key by-target))))

(defun gate-set (gate owner target-key observation)
  (let ((by-target (gethash owner (gate-observed gate))))
    (unless by-target
      (setf by-target (make-hash-table :test #'equal))
      (setf (gethash owner (gate-observed gate)) by-target))
    (setf (gethash target-key by-target) observation))
  observation)

(defun gate-clear (gate)
  "Drop every recorded observation, so a reloaded service starts clean."
  (setf (gate-observed gate) (make-hash-table :weakness :key :test #'eq))
  (values))

(defun gate-write-intent (gate target actor)
  "Unseen or absent means :CREATE-IF-ABSENT; present means :REPLACE-IF-VERSION."
  (let* ((owner (fs-observation-owner actor))
         (prior (and owner (gate-get gate owner (fs-target-target-key target)))))
    (if (eq (and prior (fs-observation-kind prior)) :present)
        (list :kind :replace-if-version :version (fs-observation-version prior))
        (list :kind :create-if-absent))))

(defun %prior-required (gate target actor verb)
  "The prior observation, or the FS_NOT_OBSERVED / FS_NOT_FOUND failure."
  (let* ((owner (fs-observation-owner actor))
         (prior (and owner (gate-get gate owner (fs-target-target-key target)))))
    (unless (and owner prior)
      (error (make-fs-error
              (format nil "~a requires reading \"~a\" first"
                      verb (fs-target-display-path target))
              +fs-not-observed-code+)))
    (when (eq (fs-observation-kind prior) :absent)
      (error (make-fs-error
              (format nil "cannot ~a \"~a\": not found"
                      verb (fs-target-display-path target))
              +fs-not-found-code+)))
    prior))

(defun gate-edit-intent (gate target actor)
  (list :version (fs-observation-version (%prior-required gate target actor "edit"))))

(defun gate-delete-intent (gate target actor)
  (list :version (fs-observation-version (%prior-required gate target actor "delete"))))

(defun gate-observe (gate target observation actor)
  "Record an authoritative presence or absence; an ownerless actor records nothing."
  (let ((owner (fs-observation-owner actor)))
    (when owner
      (gate-set gate owner (fs-target-target-key target) observation)))
  (values))
