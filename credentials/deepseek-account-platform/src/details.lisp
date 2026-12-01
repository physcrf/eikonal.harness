;;;; details.lisp --- the account profile and wallet projection
;;;;
;;;; Port of the projection half of
;;;; `packages/credentials/deepseek-account-platform/src/details.ts'.
;;;;
;;;; Differences from the original:
;;;;   JSON is read with the port's own reader
;;;;     A projection takes the already-decoded object (string keys) and answers a
;;;;     keyword plist; a malformed payload is the `:protocol' failure, as the original's
;;;;     `safeParse' is.
;;;;   Only the projections are here
;;;;     The requests and the field plumbing belong to the account service; `read-account-
;;;;     detail''s "a failure is `:failed', never a zero balance" rule is stated as
;;;;     `detail-outcome'.

(in-package #:eikonal.harness.credentials.deepseek-account-platform)

(defun %field (object name)
  (loop for (key value) on object by #'cddr
        when (and (stringp key) (equal key name))
          return value))

(defun %object-p (value)
  (or (eq value eikonal.harness.util.json:+empty-object+)
      (and (consp value) (eikonal.harness.util.json:json-object-p value))))

(defparameter +decimal-scanner+
  (ppcre:create-scanner "^[-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$")
  "Platform's decimal grammar: an omitted fraction or integer part and an exponent.")

(alexandria:define-constant +wallet-currencies+ '("CNY" "USD")
  :test #'equalp
  :documentation "The currencies a wallet may be denominated in.")

(defun project-profile (user)
  "USER projected as the UI's account profile.

USER is Platform's user object: `id', `email', optional mobile fields, and `id_profile'
with a name and picture.  A malformed object is the `:protocol' failure."
  (unless (%object-p user)
    (error 'platform-auth-error :code "protocol"))
  (let ((email (%field user "email"))
        (mobile (%field user "mobile"))
        (mobile-number (%field user "mobile_number"))
        (identity (%field user "id_profile")))
    (unless (stringp email)
      (error 'platform-auth-error :code "protocol"))
    (when (and identity (not (null identity)) (not (%object-p identity)))
      (error 'platform-auth-error :code "protocol"))
    (let ((picture (and (%object-p identity) (%field identity "picture")))
          (name (and (%object-p identity) (%field identity "name"))))
      (list :id (let ((id (%field user "id")))
                  (if (or (null id) (eq id :null)) nil id))
            :avatar-url (or (and (stringp picture) (plusp (length picture)) picture) nil)
            :name (or (and (stringp name) (plusp (length name)) name) nil)
            ;; The contact falls back through mobile, mobile_number, then email.
            :contact (or (and (stringp mobile) (plusp (length mobile)) mobile)
                         (and (stringp mobile-number) (plusp (length mobile-number)) mobile-number)
                         (and (stringp email) (plusp (length email)) email)
                         nil)))))

(defun project-wallets (summary)
  "SUMMARY projected as `(:normal-wallets … :bonus-wallets …)'.

A wallet is `(:currency \"CNY\"|\"USD\" :balance DECIMAL-STRING)'; a malformed payload is
the `:protocol' failure."
  (unless (%object-p summary)
    (error 'platform-auth-error :code "protocol"))
  (flet ((wallets (name)
           (let ((rows (%field summary name)))
             (unless (vectorp rows)
               (error 'platform-auth-error :code "protocol"))
             (map 'list
                  (lambda (row)
                    (unless (%object-p row)
                      (error 'platform-auth-error :code "protocol"))
                    (let ((currency (%field row "currency"))
                          (balance (%field row "balance")))
                      (unless (and (stringp currency)
                                   (member currency +wallet-currencies+ :test #'equal)
                                   (stringp balance)
                                   (ppcre:scan +decimal-scanner+ balance))
                        (error 'platform-auth-error :code "protocol"))
                      (list :currency currency :balance balance)))
                  rows))))
    (list :normal-wallets (wallets "normal_wallets")
          :bonus-wallets (wallets "bonus_wallets"))))

(defun project-bonus (row)
  "One unnotified bonus ROW projected for the UI.

`title' defaults to absent and `expires_at' to the empty string, as the original's
transforms do, because the service treats those as optional presentation facts."
  (unless (%object-p row)
    (error 'platform-auth-error :code "protocol"))
  (let ((order-id (%field row "order_id"))
        (message (%field row "msg")))
    (unless (and (stringp order-id) (stringp message))
      (error 'platform-auth-error :code "protocol"))
    (let ((title (%field row "title"))
          (expires-at (%field row "expires_at")))
      (append (let ((campaign (%field row "campaign")))
                (when campaign (list :campaign campaign)))
              (let ((amount (%field row "amount")))
                (when amount (list :amount amount)))
              (let ((currency (%field row "currency")))
                (when currency (list :currency currency)))
              (let ((granted-at (%field row "granted_at")))
                (when granted-at (list :granted-at granted-at)))
              (list :order-id order-id
                    :expires-at (if (stringp expires-at) expires-at "")
                    :message message)
              (when (stringp title) (list :title title))))))

(defun project-bonuses (rows)
  "ROWS projected as a list of bonus notifications."
  (unless (vectorp rows)
    (error 'platform-auth-error :code "protocol"))
  (map 'list #'project-bonus rows))

(defun detail-outcome (thunk)
  "THUNK's detail outcome: its value, or `(:status :failed)'.

A failure never becomes a zero balance, and an unauthorized answer is re-signalled
rather than reported as a failed field."
  (handler-case (funcall thunk)
    (error (condition)
      (if (typep condition 'platform-auth-error)
          (if (equal (platform-auth-error-code condition) "expired")
              (error condition)
              (list :status :failed))
          (list :status :failed)))))
