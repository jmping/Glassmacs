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

(provide 'test-glassmacs-r-semantic)
