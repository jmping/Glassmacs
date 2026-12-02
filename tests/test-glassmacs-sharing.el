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


(ert-deftest glassmacs-sharing-text-passes-only-selected-content-over-stdin ()
  "Only the exact selected text reaches the helper, never argv."
  (let ((system-type 'darwin)
        recorded-command transmitted eof)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-sharing--helper)
               (lambda () "/test/GlassmacsShare"))
              ((symbol-function 'make-process)
               (lambda (&rest options)
                 (setq recorded-command (plist-get options :command))
                 'test-helper-process))
              ((symbol-function 'process-send-string)
               (lambda (_process text) (setq transmitted text)))
              ((symbol-function 'process-send-eof)
               (lambda (_process) (setq eof t))))
      (with-temp-buffer
        (insert "private-prefix\nUnicode café Δ\nprivate-suffix")
        (goto-char (point-min))
        (search-forward "Unicode")
        (set-mark (match-beginning 0))
        (search-forward " Δ")
        (setq mark-active t)
        (let ((transient-mark-mode t))
          (glassmacs-share-selection))
        (should (equal transmitted "Unicode café Δ"))
        (should (equal recorded-command '("/test/GlassmacsShare" "--text-stdin")))
        (should eof)
        (should (equal (buffer-string)
                       "private-prefix\nUnicode café Δ\nprivate-suffix"))))))

(ert-deftest glassmacs-sharing-saved-file-passes-only-existing-local-path ()
  (let ((system-type 'darwin)
        recorded-command)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-sharing--helper)
               (lambda () "/test/GlassmacsShare"))
              ((symbol-function 'make-process)
               (lambda (&rest options)
                 (setq recorded-command (plist-get options :command))
                 'test-helper-process)))
      (let ((file (make-temp-file "glassmacs share local-")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (set-visited-file-modtime)
              (glassmacs-share-document)
              (should (equal recorded-command
                             (list "/test/GlassmacsShare" "--file" file)))
              (should-not (buffer-modified-p)))
          (delete-file file))))))

(provide 'test-glassmacs-sharing)
;;; test-glassmacs-sharing.el ends here
