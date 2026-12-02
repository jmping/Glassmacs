;;; test-glassmacs-native.el --- Conservative macOS integration tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'glassmacs-native)

(ert-deftest glassmacs-native-refuses-remote-before-file-probing ()
  (with-temp-buffer
    (setq buffer-file-name "/ssh:never-connect.invalid:/home/data.R")
    (cl-letf (((symbol-function 'file-exists-p)
               (lambda (&rest _) (error "must not probe remote file"))))
      (should-error (glassmacs-native--local-file) :type 'user-error))))

(ert-deftest glassmacs-native-refuses-unvisited-and-missing-files ()
  (with-temp-buffer
    (should-error (glassmacs-native--local-file) :type 'user-error)
    (setq buffer-file-name (make-temp-name
                            (expand-file-name "glassmacs-missing-"
                                              temporary-file-directory)))
    (should-error (glassmacs-native--local-file) :type 'user-error)))

(ert-deftest glassmacs-native-finder-reveal-uses-explicit-local-path ()
  (let ((system-type 'darwin) args)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-native--run-open)
               (lambda (&rest paths) (setq args paths))))
      (let ((file (make-temp-file "glassmacs native aa-")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (glassmacs-reveal-in-finder)
              (should (equal args (list "-R" file))))
          (delete-file file))))))

(ert-deftest glassmacs-native-default-app-requires-saved-unchanged-file ()
  (let ((system-type 'darwin) args)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-native--run-open)
               (lambda (&rest paths) (setq args paths))))
      (let ((file (make-temp-file "glassmacs external-")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (glassmacs-open-in-default-app)
              (should (equal args (list file)))
              (setq args nil)
              (insert "unsaved changes")
              (should-error (glassmacs-open-in-default-app) :type 'user-error)
              (should-not args))
          (delete-file file))))))

(ert-deftest glassmacs-native-clipboard-copy-is-literal ()
  (with-temp-buffer
    (insert "readRDS(\"x\") -- .... -- tehh")
    (goto-char (point-min))
    (search-forward "readRDS")
    (set-mark (match-beginning 0))
    (search-forward " ....")
    (setq mark-active t)
    (let ((transient-mark-mode t))
      (glassmacs-copy-selection-plain)
      (should (equal (current-kill 0 t) "readRDS(\"x\") -- ...."))
      (should (equal (buffer-string) "readRDS(\"x\") -- .... -- tehh")))))

(ert-deftest glassmacs-native-paste-literal-is-plain-text ()
  (with-temp-buffer
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'gui-get-selection)
               (lambda (&rest _) (propertize "teh -- x <- 1" 'face 'bold))))
      (glassmacs-paste-plain)
      (should (equal (buffer-string) "teh -- x <- 1"))
      (should-not (text-properties-at (point-min))))))

(ert-deftest glassmacs-native-paste-respects-read-only-buffers ()
  (with-temp-buffer
    (setq buffer-read-only t)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'gui-get-selection)
               (lambda (&rest _) "never insert")))
      (should-error (glassmacs-paste-plain) :type 'buffer-read-only)
      (should (equal (buffer-string) "")))))

(ert-deftest glassmacs-native-print-refuses-source-and-remote-before-spawn ()
  (let ((system-type 'darwin) spawned)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-native--print-helper)
               (lambda () "/tmp/test/GlassmacsPrint"))
              ((symbol-function 'make-process)
               (lambda (&rest _) (setq spawned t) 'fake)))
      (let ((file (make-temp-file "glassmacs-print-source-" nil ".R")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (should-error (glassmacs-native-print-saved-file) :type 'user-error)
              (should-not spawned))
          (delete-file file)))
      (with-temp-buffer
        (setq buffer-file-name "/ssh:host.invalid:/tmp/secret.pdf")
        (should-error (glassmacs-native-print-saved-file) :type 'user-error)
        (should-not spawned)))))

(ert-deftest glassmacs-native-print-pdf-passes-existing-file-only ()
  (let ((system-type 'darwin) command)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-native--print-helper)
               (lambda () "/tmp/test/GlassmacsPrint"))
              ((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq command (plist-get args :command))
                 'fake)))
      (let ((file (make-temp-file "glassmacs print-" nil ".pdf")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (glassmacs-native-print-saved-file)
              (should (equal command (list "/tmp/test/GlassmacsPrint" "--pdf" file)))
              (setq command nil)
              (insert "dirty")
              (should-error (glassmacs-native-print-saved-file) :type 'user-error)
              (should-not command))
          (delete-file file))))))


(ert-deftest glassmacs-native-commands-do-not-probe-tramp-or-spawn ()
  "Native integration rejects remote document identities before I/O."
  (let ((system-type 'darwin)
        process-started)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'file-regular-p)
               (lambda (&rest _) (error "remote file stat is prohibited")))
              ((symbol-function 'make-process)
               (lambda (&rest _) (setq process-started t)))
              ((symbol-function 'glassmacs-native--run-open)
               (lambda (&rest _) (setq process-started t))))
      (with-temp-buffer
        (setq buffer-file-name "/ssh:offline.invalid:/work/report.pdf")
        (should-error (glassmacs-open-in-default-app) :type 'user-error)
        (should-error (glassmacs-native-print-saved-file) :type 'user-error)
        (should-error (glassmacs-copy-file-path) :type 'user-error)
        (should-not process-started)))))

(provide 'test-glassmacs-native)
;;; test-glassmacs-native.el ends here
