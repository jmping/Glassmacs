;;; test-glassmacs-sharing.el --- Privacy-first native Share tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'glassmacs-sharing)

(ert-deftest glassmacs-sharing-selection-requires-active-region ()
  (with-temp-buffer
    (insert "secret-one secret-two")
    (goto-char (point-min))
    (should-error (glassmacs-sharing--selection) :type 'user-error)
    (set-mark (point))
    (search-forward "secret-one")
    (setq mark-active t)
    (let ((transient-mark-mode t))
      (should (equal (glassmacs-sharing--selection) "secret-one")))))

(ert-deftest glassmacs-sharing-file-refuses-unvisited-and-dirty-buffers ()
  (with-temp-buffer
    (should-error (glassmacs-sharing--file) :type 'user-error)
    (let ((file (make-temp-file "glassmacs-share-test-")))
      (unwind-protect
          (progn
            (setq buffer-file-name file)
            (set-visited-file-modtime)
            (should (equal (glassmacs-sharing--file) file))
            (insert "unsaved work")
            (should-error (glassmacs-sharing--file) :type 'user-error)
            (should (equal (with-temp-buffer
                             (insert-file-contents file)
                             (buffer-string))
                           "")))
        (delete-file file)))))

(ert-deftest glassmacs-sharing-file-refuses-remote-and-missing ()
  (with-temp-buffer
    (setq buffer-file-name "/ssh:example.invalid:/home/research/analysis.R")
    (should-error (glassmacs-sharing--file) :type 'user-error)
    ;; The remote refusal must happen before filesystem probing.
    (setq buffer-file-name
          (expand-file-name "definitely-missing" temporary-file-directory))
    (should-error (glassmacs-sharing--file) :type 'user-error)))

(ert-deftest glassmacs-sharing-rejects-unsupported-platform-before-process ()
  (let ((system-type 'gnu/linux))
    (with-temp-buffer
      (insert "some private text")
      (goto-char (point-min))
      (set-mark (point))
      (goto-char (point-max))
      (setq mark-active t)
      (let ((transient-mark-mode t))
        (should-error (glassmacs-share-selection) :type 'user-error)))
    (with-temp-buffer
      (should-error (glassmacs-share-document) :type 'user-error))))

(provide 'test-glassmacs-sharing)
;;; test-glassmacs-sharing.el ends here
