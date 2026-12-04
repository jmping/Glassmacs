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


(ert-deftest glassmacs-r-semantic-parser-span-validation ()
  (with-temp-buffer
    (insert "df$incom\n")
    (let ((refs (glassmacs-r-semantic--parse-rows
                 "1\t4\t8\tincom\tcolumn-only\tincome\n1\t4\t8\twrong\tcolumn-only\tincome\n99\t1\t4\tname\tcolumn-only\tincome\n")))
      (should (= (length refs) 1))
      (should (= (plist-get (car refs) :start) 4)))))

(ert-deftest glassmacs-r-semantic-real-parse-only-column-review ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "survey <- base::data.frame(income=1)\nsurvey$incom\n")
    (let ((before (buffer-string)))
      (glassmacs-r-semantic-review-source)
      (should (equal before (buffer-string)))
      (should (= (length glassmacs-r-semantic--overlays) 1))
      (should (string-match-p "income" (overlay-get
                                        (car glassmacs-r-semantic--overlays)
                                        'help-echo)))
      (insert "\n")
      (should-not glassmacs-r-semantic--overlays))))

(ert-deftest glassmacs-r-semantic-real-parser-never-executes-source ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (let ((marker (make-temp-name (expand-file-name "review-side-effect-" temporary-file-directory))))
    (unwind-protect
        (with-temp-buffer
          (setq major-mode 'ess-r-mode)
          (insert (format "file.create(%S)\n" marker))
          (glassmacs-r-semantic-review-source)
          (should-not (file-exists-p marker)))
      (when (file-exists-p marker) (delete-file marker)))))


(ert-deftest glassmacs-r-semantic-runtime-invalidates-only-matching-process ()
  (let ((p (make-process :name "semantic-a" :command '("cat") :connection-type 'pipe :noquery t))
        (q (make-process :name "semantic-b" :command '("cat") :connection-type 'pipe :noquery t)))
    (unwind-protect
        (with-temp-buffer
          (insert "income")
          (should (glassmacs-r-semantic-accept-snapshot p (buffer-chars-modified-tick) '("income") nil))
          (glassmacs-r-semantic-invalidate-process q)
          (should (glassmacs-r-semantic-current-p p))
          (glassmacs-r-semantic-invalidate-process p)
          (should-not glassmacs-r-semantic--snapshot))
      (delete-process p)
      (delete-process q))))

(ert-deftest glassmacs-r-semantic-runtime-rejects-partial-and-stale-submissions ()
  (with-temp-buffer
    (let* ((session (glassmacs-session--make :id "s"))
           (entry (glassmacs-entry--make :session-id "s" :state 'completed
                     :source "x <- 1" :origin (list :buffer (buffer-name) :operation 'buffer))))
      (should (glassmacs-r-semantic--whole-entry-p entry session "x <- 1"))
      (should-not (glassmacs-r-semantic--whole-entry-p entry session "x <- 2"))
      (setf (glassmacs-entry-state entry) 'failed)
      (should-not (glassmacs-r-semantic--whole-entry-p entry session "x <- 1"))
      (setf (glassmacs-entry-state entry) 'completed
            (glassmacs-entry-origin entry) (list :buffer (buffer-name) :operation 'region))
      (should-not (glassmacs-r-semantic--whole-entry-p entry session "x <- 1")))))

(ert-deftest glassmacs-r-semantic-inventory-rejects-incomplete-result ()
  (cl-letf (((symbol-function 'ess-get-words-from-vector)
             (lambda (&rest _) '("GLASSMACS_NAMES_BEGIN" "income"))))
    (should-error (glassmacs-r-semantic--inventory nil) :type 'user-error))
  (cl-letf (((symbol-function 'ess-get-words-from-vector)
             (lambda (&rest _) '("GLASSMACS_NAMES_BEGIN" "income" "GLASSMACS_NAMES_END"))))
    (should (equal (glassmacs-r-semantic--inventory nil) '("income")))))

(ert-deftest glassmacs-r-semantic-explicit-suggestion-replacement ()
  (with-temp-buffer
    (insert "incom")
    (let ((ov (make-overlay 1 6)))
      (overlay-put ov 'glassmacs-suggestion "income")
      (push ov glassmacs-r-semantic--overlays)
      (add-hook 'after-change-functions #'glassmacs-r-semantic-clear nil t)
      (goto-char 2)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) nil)))
        (glassmacs-r-semantic-apply-suggestion)
        (should (equal (buffer-string) "incom")))
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
        (glassmacs-r-semantic-apply-suggestion)
        (should (equal (buffer-string) "income"))
        (should-not glassmacs-r-semantic--overlays)))))

(provide 'test-glassmacs-r-semantic)
