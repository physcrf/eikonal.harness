;;;; cache.lisp --- the account listing cache's decisions
;;;;
;;;; Port of the state machine in
;;;; `packages/llm/llm-deepseek-account/src/catalog.ts': credential-scoped listings,
;;;; single-flight loads, background refresh, and last-known-good retention.
;;;;
;;;; Differences from the original:
;;;;   No promises and no timers
;;;;     The original awaits a first load and abandons a wait; here `CATALOG-VIEW'
;;;;     answers the ACTION the caller must take — `:wait' for a first load,
;;;;     `:refresh' for a stale one in the background, `:none' otherwise — and the
;;;;     caller owns the async part.
;;;;   The scope is the pair itself
;;;;     The original hashes the token into the scope key.  The scope lives only in
;;;;     this object's own memory, so the port compares the endpoint and token
;;;;     directly instead of keeping a digest of a secret.

(in-package #:eikonal.harness.llm.llm-deepseek-account)

(defstruct (account-model-catalog (:constructor make-account-model-catalog (&key changed)))
  "One account route's listing cache.

CHANGED, when supplied, is called after a successful load publishes a new listing.
The port has no promise or timer of its own, so the callback is where a host hooks
the original's `changed' notification (the `llm/models-updated' event)."
  (scope nil)
  (listing nil)
  (settled-at nil)
  (inflight nil)
  (generation 0)
  (failing nil)
  (closed-p nil)
  (changed nil))

(defun catalog-current (catalog)
  "The last published view, without I/O."
  (list :signed-in-p (not (null (account-model-catalog-scope catalog)))
        :listing (account-model-catalog-listing catalog)))

(defun %scope-of (settings token)
  (and token (format nil "~a~c~a" (getf settings :url) #\Newline token)))

(defun catalog-rescope (catalog scope)
  "Point CATALOG at a new credential scope, dropping the previous listing."
  (setf (account-model-catalog-scope catalog) scope
        (account-model-catalog-listing catalog) nil
        (account-model-catalog-settled-at catalog) nil
        (account-model-catalog-inflight catalog) nil
        (account-model-catalog-failing catalog) nil)
  (incf (account-model-catalog-generation catalog))
  catalog)

(defun catalog-view (catalog settings token now)
  "The view for TOKEN at NOW, with the action the caller must take.

Answers `(:signed-in-p … :listing … :action :wait|:refresh|:none)'.  A first access of
a scope waits for its load; a stale listing refreshes in the background; a signed-out
token publishes nothing."
  (let ((scope (%scope-of settings token)))
    (unless (equal scope (account-model-catalog-scope catalog))
      (setf catalog (catalog-rescope catalog scope)))
    (cond
      ((null token) (append (catalog-current catalog) (list :action :none)))
      ((null (account-model-catalog-settled-at catalog))
       (append (catalog-current catalog) (list :action :wait)))
      ((>= (- now (account-model-catalog-settled-at catalog))
           (getf settings :max-age-ms))
       (append (catalog-current catalog) (list :action :refresh)))
      (t (append (catalog-current catalog) (list :action :none))))))

(defun catalog-begin-load (catalog)
  "Start a load, answering its generation, or NIL when one is already in flight."
  (when (account-model-catalog-inflight catalog)
    (return-from catalog-begin-load nil))
  (setf (account-model-catalog-inflight catalog) t)
  (incf (account-model-catalog-generation catalog))
  (account-model-catalog-generation catalog))

(defun catalog-record-load (catalog generation listing now)
  "Record a successful LISTING loaded by GENERATION, answering whether it counted.

A result from a superseded generation changes nothing: the scope moved on while the
load was in flight."
  (when (/= generation (account-model-catalog-generation catalog))
    (return-from catalog-record-load nil))
  (setf (account-model-catalog-listing catalog) listing
        (account-model-catalog-settled-at catalog) now
        (account-model-catalog-inflight catalog) nil
        (account-model-catalog-failing catalog) nil)
  ;; The original notifies consumers after a successful refresh; here the host
  ;; supplies the callback, because the cache owns no event bus.
  (let ((changed (account-model-catalog-changed catalog)))
    (when changed (funcall changed catalog)))
  t)

(defun catalog-record-failure (catalog generation now)
  "Record a failed load by GENERATION.

Answers `(:counted-p BOOL :warning MESSAGE-OR-NIL)': only the first failure of a
streak warns, and the message names whether the previous catalog is kept."
  (when (/= generation (account-model-catalog-generation catalog))
    (return-from catalog-record-failure (list :counted-p nil :warning nil)))
  (let ((first (not (account-model-catalog-failing catalog)))
        (fallback (if (null (account-model-catalog-listing catalog))
                      "using the bundled catalog"
                      "keeping the previous catalog")))
    (setf (account-model-catalog-settled-at catalog) now
          (account-model-catalog-inflight catalog) nil
          (account-model-catalog-failing catalog) t)
    (list :counted-p t
          :warning (when first fallback))))

(defun catalog-dispose (catalog)
  "Stop the cache: later results and accesses change nothing."
  (setf (account-model-catalog-closed-p catalog) t)
  (incf (account-model-catalog-generation catalog))
  catalog)
