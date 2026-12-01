;;;; tool-updates.lisp --- the developer-message and declaration projection

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defun developer (id content)
  (list :id id :role :developer :content content
        :source (list :kind :plugin :plugin "tools")))

(defun user (id text)
  (list :id id :role :user
        :content (vector (list :type :text :text text))
        :source (list :kind :user)))

(defun addition (name)
  (list :type :tool-addition :tool-name name))

(defun removal (name)
  (list :type :tool-removal :tool-name name))

(defun schema (name &key defer-loading)
  (append (list :name name :description name :parameters '())
          (when defer-loading (list :defer-loading t))))

(defun history (&key (tools (vector (schema "echo"))) (updates (vector)))
  (list :tools tools :updates updates))

(defun update-record (message-id additions)
  (list :message-id message-id :additions (coerce additions 'vector)))

(test a-route-without-tool-updates-gets-immediate-tools-only
  (let* ((messages (vector (user "m1" "hi") (developer "d1" (vector (addition "lazy")))))
         (tools (vector (schema "echo") (schema "lazy" :defer-loading t)))
         (projected (project-tool-updates messages tools nil)))
    ;; Developer messages are dropped and the deferral flag is stripped so the
    ;; declarations are immediately available.
    (is (= 1 (length (getf projected :messages))))
    (is (eq (aref messages 0) (aref (getf projected :messages) 0)))
    (is (= 2 (length (getf projected :tools))))
    (is (null (getf (aref (getf projected :tools) 1) :defer-loading))))
  ;; Without a deferred tool the list is returned as it arrived.
  (let* ((messages (vector (user "m1" "hi")))
         (tools (vector (schema "echo")))
         (projected (project-tool-updates messages tools nil)))
    (is (eq messages (getf projected :messages)))
    (is (eq tools (getf projected :tools)))))

(test an-incomplete-history-answers-the-current-declarations
  (let* ((messages (vector (user "m1" "hi")))
         (tools (vector (schema "echo")))
         ;; The update names a message the request does not carry.
         (projected (project-tool-updates messages tools :in-history
                                          (history :updates (vector (update-record "d-missing" '()))))))
    (is (eq tools (getf projected :tools)))
    (is (eq messages (getf projected :messages))))
  (let* ((messages (vector (user "m1" "hi")))
         (tools (vector (schema "echo")))
         (projected (project-tool-updates messages tools :in-history nil)))
    (is (eq tools (getf projected :tools)))))

(test a-declared-addition-activates-the-deferred-baseline-tool
  (let* ((messages (vector (user "m1" "hi")
                           (developer "d1" (vector (addition "lazy")))))
         (tools (vector (schema "echo") (schema "lazy")))
         (projected (project-tool-updates
                     messages tools :in-history
                     (history :tools (vector (schema "echo") (schema "lazy" :defer-loading t))
                              :updates (vector (update-record "d1" (list (addition "lazy"))))))))
    ;; The declaration stays deferred (its baseline was) and the message keeps the
    ;; block the first time it activates the tool.
    (is (not (null (getf projected :tools))))
    (is (search "lazy" (format nil "~s" (getf projected :tools))))
    (is (= 2 (length (getf projected :messages))))))

(test a-second-addition-for-an-offered-tool-is-dropped
  (let* ((messages (vector (user "m1" "hi")
                           (developer "d1" (vector (addition "echo")))
                           (developer "d2" (vector (addition "echo")))))
         (tools (vector (schema "echo")))
         (projected (project-tool-updates
                     messages tools :in-history
                     (history :tools (vector (schema "echo"))
                              :updates (vector (update-record "d1" (list (addition "echo")))
                                               (update-record "d2" (list (addition "echo"))))))))
    ;; The first message's addition is also dropped, because echo was already
    ;; offered by the history's baseline; so both developer messages disappear.
    (is (= 1 (length (getf projected :messages))))))

(test addition-only-routes-drop-removals-and-inactive-declarations
  (let* ((messages (vector (user "m1" "hi")
                           (developer "d1" (vector (removal "echo")))))
         (tools (vector (schema "echo")))
         (projected (project-tool-updates
                     messages tools :addition-only
                     (history :tools (vector (schema "echo") (schema "old"))
                              :updates (vector (update-record "d1" (list (removal "echo"))))))))
    ;; The removal block is dropped (this route cannot deactivate through history),
    ;; and the inactive declaration is dropped from the list.
    (is (null (find "old" (getf projected :tools)
                    :key (lambda (tool) (getf tool :name)) :test #'equal)))
    (is (= 1 (length (getf projected :messages))))))

(test in-history-routes-keep-removals-that-apply
  (let* ((messages (vector (user "m1" "hi")
                           (developer "d1" (vector (removal "echo")))))
         (tools (vector (schema "echo")))
         (projected (project-tool-updates
                     messages tools :in-history
                     (history :tools (vector (schema "echo"))
                              :updates (vector (update-record "d1" (list (removal "echo"))))))))
    ;; echo was offered by the baseline, so the removal is meaningful and kept.
    (is (= 2 (length (getf projected :messages))))))

(test a-removal-of-an-unoffered-tool-is-dropped
  (let* ((messages (vector (user "m1" "hi")
                           (developer "d1" (vector (removal "lazy")))))
         (tools (vector (schema "lazy")))
         (projected (project-tool-updates
                     messages tools :in-history
                     (history :tools (vector (schema "lazy" :defer-loading t))
                              :updates (vector (update-record "d1" (list (removal "lazy"))))))))
    ;; The deferred tool was never offered, so its removal cannot apply.
    (is (= 1 (length (getf projected :messages))))))

(test other-blocks-survive-and-partially-changed-content-copies
  (let* ((other (list :type :plugin-block :plugin "x" :form :custom))
         (messages (vector (user "m1" "hi")
                           ;; A removal of a tool that was never offered cannot apply.
                           (developer "d1" (vector other (removal "missing")))))
         (tools (vector (schema "offered")))
         (projected (project-tool-updates
                     messages tools :in-history
                     (history :tools (vector (schema "offered"))
                              :updates (vector (update-record "d1" (list (removal "missing"))))))))
    (let ((developer (aref (getf projected :messages) 1)))
      (is (= 1 (length (getf developer :content))))
      (is (eq other (aref (getf developer :content) 0)))
      ;; A filtered copy is a different message object.
      (is (not (eq developer (aref messages 1)))))))

(test the-messages-list-identity-is-preserved-when-nothing-changed
  (let* ((messages (vector (user "m1" "hi")))
         (tools (vector (schema "echo")))
         (projected (project-tool-updates
                     messages tools :in-history
                     (history :tools (vector (schema "echo"))
                              :updates (vector (update-record "d1" '()))))))
    ;; No developer message carries the update id, and nothing else changed, so the
    ;; callers list is returned unchanged.
    (is (eq messages (getf projected :messages)))))
