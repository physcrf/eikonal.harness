;;;; index.lisp --- exclusive registration for the computer-use capability
;;;;
;;;; Port of `packages/computer-use/computer-use/src/index.ts': one provider slot, one
;;;; name, and a disposer that is owned by the registration that took it.
;;;;
;;;; Differences from the original:
;;;;   A registration is a struct plus a disposer
;;;;     The original uses a Cordis `Service' and `ctx.effect'; this port keeps the
;;;;     rule the effect implements — one slot, cleared only by the registration that
;;;;     took it — and answers the disposer function directly.
;;;;   The name is a plain string
;;;;     The brand in `brand.ts' is a TypeScript typing device with no runtime effect, so
;;;;     `COMPUTER-USE-PROVIDER-NAME-OF' is the identity function; it exists so a
;;;;     provider names its registration in one place.

(in-package #:eikonal.harness.computer-use.computer-use)

(defstruct (computer-use-registry (:constructor make-computer-use-registry))
  "The capability's single provider slot."
  (registration nil)
  (generation 0))

(defun computer-use-provider-name (registry)
  "The registered provider's name, including while its resources are closing."
  (computer-use-registry-registration registry))

(defun computer-use-provider-name-of (name)
  "NAME as a provider identity."
  name)

(defun register-computer-use-provider (registry name)
  "Reserve REGISTRY's sole provider slot for NAME, answering a disposer.

A second registration fails even when it repeats the current name: providers must stop
their tools and await owned work before releasing the slot, so a re-registration would
mean two owners of one capability."
  (when (computer-use-registry-registration registry)
    (error "computer use provider ~s is already registered"
           (computer-use-registry-registration registry)))
  (setf (computer-use-registry-registration registry)
        (computer-use-provider-name-of name))
  (let ((generation (incf (computer-use-registry-generation registry))))
    ;; The disposer clears the slot only when this registration still owns it, so a
    ;; late disposal cannot take a newer provider's place.
    (lambda ()
      (when (and (eql generation (computer-use-registry-generation registry))
                 (equal (computer-use-registry-registration registry)
                        (computer-use-provider-name-of name)))
        (setf (computer-use-registry-registration registry) nil))
      nil)))
