;;;; extraction.lisp --- the text one event contributes

(in-package #:eikonal.harness.session-query.session-query/tests)

(in-suite session-query-suite)

(defun text-block (text) (list :type :text :text text))
(defun reasoning-block (text) (list :type :reasoning :text text))
(defun tool-call-block (name arguments)
  (list :type :tool-call :name name :arguments arguments))

(test a-user-message-contributes-its-text-blocks
  (let ((event (list :type :user/message
                     :data (list :content (vector (text-block "  hello  ")
                                                  (reasoning-block "hidden"))))))
    ;; Reasoning is not semantic text; surrounding whitespace is trimmed.
    (is (equal "hello" (extract-session-event-text event)))))

(test an-assistant-message-contributes-its-text-and-tool-calls
  (let ((event (list :type :assistant/message
                     :data (list :message
                                 (list :content (vector (text-block "answer")
                                                        (tool-call-block "read" "{\"p\":1}")))))))
    (is (equal (format nil "answer~%read~%{\"p\":1}")
               (extract-session-event-text event)))))

(test a-tool-call-and-a-tool-result-contribute-their-parts
  (let ((call (list :type :tool/call
                    :data (list :name "bash" :arguments "ls")))
        (result (list :type :tool/result
                      :data (list :message (list :content (vector (text-block "output")))
                                  :error (list :name "ToolError" :code "E_FAIL")))))
    (is (equal (format nil "bash~%ls") (extract-session-event-text call)))
    (is (equal (format nil "output~%ToolError~%E_FAIL") (extract-session-event-text result))))
  ;; A successful result has no error parts.
  (let ((ok (list :type :tool/result
                  :data (list :message (list :content (vector (text-block "fine")))))))
    (is (equal "fine" (extract-session-event-text ok)))))

(test a-todo-write-contributes-statuses-and-contents
  (let ((event (list :type :todo/write
                     :data (list :todos (list :todos (vector (list :status "pending"
                                                                   :content "write tests")
                                                             (list :status "done"
                                                                   :content "read code")))))))
    (is (equal (format nil "pending~%write tests~%done~%read code")
               (extract-session-event-text event)))))

(test a-turn-end-contributes-its-outcome
  (flet ((turn-end (reason)
           (extract-session-event-text (list :type :turn/end :data (list :reason reason)))))
    (is (equal (format nil "error~%boom")
               (turn-end (list :kind :error :error (list :message "boom")))))
    (is (equal "aborted" (turn-end (list :kind :aborted))))
    (is (equal "max-tokens" (turn-end (list :kind :max-tokens))))
    (is (equal "interrupted" (turn-end (list :kind :interrupted))))
    ;; A completed turn has nothing to search; an unknown reason stays out too.
    (is (equal "" (turn-end (list :kind :completed))))
    (is (equal "" (turn-end (list :kind :something-new))))))

(test structural-and-unknown-events-contribute-nothing
  (dolist (type '(:turn/start :step/start :step/end :assistant/attempt :request/header
                  :plugin/some-record))
    (is (equal "" (extract-session-event-text (list :type type :data (list :content "x"))))))
  ;; An unknown content block does not become searchable because it holds strings.
  (let ((event (list :type :user/message
                     :data (list :content (vector (list :type :mystery :text "secret"))))))
    (is (equal "" (extract-session-event-text event)))))

(test the-service-defaults-and-the-closed-error-taxonomy
  (is (= 50 +session-query-read-window-max+))
  (is (= 4 +session-query-default-persisted-read-concurrency+))
  (is (= 5 +session-query-default-prepared-session-cache-size+))
  ;; Every code starts with the service's prefix and the list has no duplicates.
  (is (every (lambda (code)
                (and (> (length code) 14) (equal (subseq code 0 14) "SESSION_QUERY_")))
              +session-query-error-codes+))
  (is (= (length +session-query-error-codes+)
         (length (remove-duplicates +session-query-error-codes+ :test #'equal))))
  ;; A cursor value is opaque: the identity keeps it as it is.
  (is (equal "abc" (session-search-cursor "abc"))))
