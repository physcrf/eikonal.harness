;;;; expr.lisp --- configuration expressions and their evaluation scope

(in-package #:cordis-loader/tests)

(in-suite loader-suite)

(test the-scope-package-is-reachable-through-its-local-nickname
  ;; CORDIS-LOADER takes the nickname rather than the scope package taking it
  ;; globally, so no other system loading into this image can collide with a
  ;; package spelled CONFIG.
  (is (not (null (find-package '#:cordis-loader/config))))
  (is (null (find-package '#:config)))
  (is (eq (find-symbol "*CTX*" '#:cordis-loader/config)
          (let ((*package* (find-package '#:cordis-loader)))
            (read-from-string "config:*ctx*")))))

(test expr-p-recognizes-only-a-two-element-list
  (is (expr-p (list :expr '(env "HOME"))))
  (is (not (expr-p '(:expr))))
  (is (not (expr-p '(:expr (a) (b)))))
  (is (not (expr-p :expr)))
  (is (not (expr-p "(:expr x)")))
  ;; a configuration is arbitrary data, so a dotted list must not signal
  (is (not (expr-p '(:expr . 1)))))

(test evaluate-sees-the-context-it-is-configuring
  ;; The scope's *CTX* is what a form reads to reach the context, and the binding
  ;; only works because *CTX* is declared special before EVALUATE is compiled.
  (let* ((root (cordis:make-context))
         (seen (evaluate root (read-expr "(ctx-get 'events)"))))
    (is (eq (cordis:context-events root) seen))))

(test evaluate-offers-environment-and-working-directory
  (let ((root (cordis:make-context)))
    (setf (uiop:getenv "CORDIS_EXPR_PROBE") "probe")
    (is (equal "probe" (evaluate root (read-expr "(env \"CORDIS_EXPR_PROBE\")"))))
    ;; the environment variable is unset
    (is (null (evaluate root (read-expr "(env \"CORDIS_EXPR_ABSENT\")"))))
    ;; CWD drops the trailing separator that UIOP's namestring carries
    (let ((cwd (evaluate root (read-expr "(cwd)"))))
      (is (stringp cwd))
      (is (not (eql #\/ (char cwd (1- (length cwd)))))))))

(test interpolate-walks-plists-and-vectors
  (let ((root (cordis:make-context)))
    (setf (uiop:getenv "CORDIS_EXPR_PROBE") "probe")
    ;; an expression nested in a plist, which is where a plugin's config keeps it
    (is (equal '(:a "probe" :b 1)
               (interpolate root (list :a (list :expr (read-expr "(env \"CORDIS_EXPR_PROBE\")"))
                                       :b 1))))
    ;; and one nested in a vector
    (is (equalp (vector "probe" :plain)
                (interpolate root (vector (list :expr (read-expr "(env \"CORDIS_EXPR_PROBE\")"))
                                          :plain))))))

(test interpolation-keeps-a-list-of-service-names-intact
  ;; A row's `:inject' is a list of service names.  Treating it as a plist rounded
  ;; one name to `(name nil)' and handed the loader a NIL service name; the same
  ;; happened to any odd number of names.
  (let ((root (cordis:make-context)))
    (is (equal '(a) (interpolate root '(a))))
    (is (equal '(a b c) (interpolate root '(a b c))))
    (is (equal '(:id "row" :inject (system-prompt))
               (interpolate root (list :id "row" :inject (list 'system-prompt)))))
    ;; a dotted pair, as an inject map entry, keeps its shape
    (is (equal '((tools . nil)) (interpolate root '((tools . nil)))))))

(test interpolation-leaves-plain-data-alone
  (let ((root (cordis:make-context)))
    (is (equal '(:s "text" :n 7) (interpolate root '(:s "text" :n 7))))
    ;; a string is a vector, and must pass through rather than being mapped
    (is (equal "text" (interpolate root "text")))))
