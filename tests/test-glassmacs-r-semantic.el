;;; test-glassmacs-r-semantic.el --- Semantic diagnostics tests -*- lexical-binding: t; -*-
(require 'ert)
(require 'glassmacs-r-semantic)

(ert-deftest glassmacs-r-semantic-column-typo-prefers-schema ()
  (let ((glassmacs-r-semantic-typos t))
    (should (equal (plist-get (glassmacs-r-semantic-resolve
                               "incom" '("incom") '("income") nil 'column-only)
                              :suggestion) "income"))
    (should-not (glassmacs-r-semantic-resolve
                 "incom" '("incom") '("income") nil 'column-first))))

(ert-deftest glassmacs-r-semantic-shadowing-is-informational ()
  (let ((glassmacs-r-semantic-shadowing t))
    (should (eq (plist-get (glassmacs-r-semantic-resolve
                            "income" '("income") '("income") nil 'column-first)
                           :kind) 'shadow))
    (should-not (glassmacs-r-semantic-resolve
                 "income" '("income") '("income") nil 'column-only)))
  (let ((glassmacs-r-semantic-shadowing nil))
    (should-not (glassmacs-r-semantic-resolve
                 "income" '("income") '("income") nil 'column-first))))

(ert-deftest glassmacs-r-semantic-abstains-on-uncertainty ()
  (let ((glassmacs-r-semantic-typos t))
    (should-not (glassmacs-r-semantic-resolve "incom" '("income") nil nil 'unknown))
    (should-not (glassmacs-r-semantic-resolve "incom" '("income") nil '("incom") 'global))
    (should-not (glassmacs-r-semantic-resolve "incom" '("income" "incomp") nil nil 'global))))

(ert-deftest glassmacs-r-semantic-snapshot-invalidated-by-edit ()
  (let ((p (make-process :name "semantic-fixture" :command '("cat")
                         :connection-type 'pipe :noquery t)))
    (unwind-protect
        (with-temp-buffer
          (let ((default-directory temporary-file-directory))
            (insert "summary(incom)")
            (should (glassmacs-r-semantic-accept-snapshot
                     p (buffer-chars-modified-tick) '("income") nil))
            (should (glassmacs-r-semantic-current-p p))
            (insert "\n")
            (should-not (glassmacs-r-semantic-current-p p))))
      (delete-process p))))

(provide 'test-glassmacs-r-semantic)
