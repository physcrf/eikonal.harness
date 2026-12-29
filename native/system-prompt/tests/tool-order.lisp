;;;; tool-order.lisp --- the configured model-facing tool order
;;;;
;;;; Port of tests/tool-order.spec.ts, fifteen cases (four of them parameterized).

(in-package #:eikonal.harness.native.system-prompt/tests)

(in-suite system-prompt-suite)

(test exports-the-rest-entry-as-unlisted-tools
  ;; The one place the public constant's value is pinned; everything else —
  ;; tests and deployment configs alike — references TOOL-ORDER-REST.
  (is (string= "<unlisted-tools>" +tool-order-rest+)))

(test assembles-tools-in-lexicographic-name-order-when-no-tool-order-is-configured
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-tools ctx (tool-provider (tool "charlie") (tool "alpha")))
    (add-tools ctx (tool-provider (tool "bravo")))
    (is (equal '("alpha" "bravo" "charlie") (tool-names (assembled ctx))))))

(test assembles-the-same-order-regardless-of-provider-registration-order
  (multiple-value-bind (forward registry) (mount)
    (declare (ignore registry))
    (add-tools forward (tool-provider (tool "alpha")))
    (add-tools forward (tool-provider (tool "zulu")))
    (multiple-value-bind (backward registry) (mount)
      (declare (ignore registry))
      (add-tools backward (tool-provider (tool "zulu")))
      (add-tools backward (tool-provider (tool "alpha")))
      (is (equal '("alpha" "zulu") (tool-names (assembled forward))))
      (is (equal '("alpha" "zulu") (tool-names (assembled backward)))))))

(test applies-a-configured-tool-order
  (multiple-value-bind (ctx registry)
      (mount (list :tool-order (vector "todo_write" +tool-order-rest+ "bash")))
    (declare (ignore registry))
    (add-tools ctx (tool-provider (tool "bash") (tool "echo_b")
                                  (tool "todo_write") (tool "echo_a")))
    ;; Listed positions first, then the rest at the rest entry lexicographically.
    (is (equal '("todo_write" "echo_a" "echo_b" "bash") (tool-names (assembled ctx))))))

(test rejects-the-assembly-when-tool-order-names-a-tool-that-is-not-registered
  (multiple-value-bind (ctx registry)
      (mount (list :tool-order (vector "todo_write" "ghost" +tool-order-rest+ "wraith")))
    (declare (ignore registry))
    (add-tools ctx (tool-provider (tool "bash") (tool "todo_write")))
    (is (signalled-with "toolOrder lists unregistered tools \"ghost\", \"wraith\"; known tools: bash, todo_write"
                        (lambda () (assembled ctx))))))

(test names-the-single-unregistered-tool-when-no-tools-are-registered-at-all
  (multiple-value-bind (ctx registry)
      (mount (list :tool-order (vector "ghost" +tool-order-rest+)))
    (declare (ignore registry))
    (is (signalled-with "toolOrder lists unregistered tool \"ghost\"; known tools: (none)"
                        (lambda () (assembled ctx))))))

(test rejects-a-provider-tool-named-like-the-reserved-rest-entry
  (dolist (tool-order (list nil (vector +tool-order-rest+)))
    (multiple-value-bind (ctx registry)
        (mount (if tool-order (list :tool-order tool-order) '()))
      (declare (ignore registry))
      (add-tools ctx (tool-provider (tool +tool-order-rest+)))
      (is (signalled-with
           (format nil "tool provider returned reserved tool name ~s" +tool-order-rest+)
           (lambda () (assembled ctx)))))))

(test keeps-collection-order-between-tools-that-share-a-name
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-tools ctx (tool-provider (tool "dup" "first") (tool "anchor") (tool "dup" "second")))
    (is (equal '("anchor" "first" "second")
               (mapcar (lambda (tool) (getf tool :description)) (tool-records (assembled ctx)))))))

(test canonicalizes-through-the-providers-and-the-waterfall-cannot-retool-it
  (multiple-value-bind (ctx registry) (mount)
    (declare (ignore registry))
    (add-tools ctx (tool-provider (tool "zulu") (tool "alpha")))
    (let ((seen 'unset))
      (context-on ctx 'system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore context))
                    ;; 0.2.1-rc.2 moved tool declarations out of the waterfall: the
                    ;; listener sees the presentation only, and a `:tools' member it
                    ;; returns is dropped rather than honoured.
                    (setf seen (getf assembly :tools :absent))
                    (funcall next)))
      (let ((assembly (assembled ctx)))
        (is (eq :absent seen))
        (is (equal '("alpha" "zulu") (tool-names assembly)))))))

(test rejects-a-tool-order-at-load-that-lacks-the-rest-entry
  (dolist (tool-order (list (vector) (vector "bash" "todo_write")))
    (is (signalled-with
         (format nil "must contain the ~s rest entry" +tool-order-rest+)
         (lambda ()
           (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
            (make-context) :configuration (list :tool-order tool-order)))))))

(test rejects-a-tool-order-at-load-with-a-duplicate
  (dolist (tool-order (list (vector "bash" "bash" +tool-order-rest+)
                            (vector +tool-order-rest+ "bash" +tool-order-rest+)))
    (is (signalled-with
         "more than once"
         (lambda ()
           (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
            (make-context) :configuration (list :tool-order tool-order)))))))

(test throws-from-direct-construction-too
  (is (signalled-with
       "rest entry"
       (lambda ()
         (make-system-prompt
          :context (make-context)
          :configuration
          (make-system-prompt-config
           (list :tool-order (vector "bash"))))))))
