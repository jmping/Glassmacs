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


(ert-deftest glassmacs-native-quick-look-explicit-unchanged-file-only ()
  "Quick Look must receive only the local saved file, never buffer text."
  (let ((system-type 'darwin) command)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'executable-find)
               (lambda (name) (and (equal name "qlmanage") "/usr/bin/qlmanage")))
              ((symbol-function 'make-process)
               (lambda (&rest args)
                 (setq command (plist-get args :command))
                 'fake)))
      (let ((file (make-temp-file "glassmacs-ql spaced-" nil ".qmd")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (glassmacs-quick-look-document)
              (should (equal command (list "/usr/bin/qlmanage" "-p" file)))
              (setq command nil)
              (insert "uncommitted source")
              (should-error (glassmacs-quick-look-document) :type 'user-error)
              (should-not command))
          (delete-file file))))))

(ert-deftest glassmacs-native-quick-look-refuses-tramp-without-probing ()
  "No Quick Look subprocess or remote file access is allowed for TRAMP."
  (let ((system-type 'darwin) spawned)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'file-regular-p)
               (lambda (&rest _) (error "should not stat remote file")))
              ((symbol-function 'make-process)
               (lambda (&rest _) (setq spawned t) 'fake)))
      (with-temp-buffer
        (setq buffer-file-name "/ssh:nonexistent.invalid:/data/report.pdf")
        (should-error (glassmacs-quick-look-document) :type 'user-error)
        (should-not spawned)))))

(ert-deftest glassmacs-native-open-with-requires-existing-app-bundle ()
  "Only explicitly selected local app bundles pass validation."
  (let ((app (make-temp-file "glassmacs-app-" t ".app"))
        (link (concat (make-temp-name (expand-file-name "glassmacs-link-" temporary-file-directory)) ".app")))
    (unwind-protect
        (progn
          (make-directory (expand-file-name "Contents" app))
          (with-temp-file (expand-file-name "Contents/Info.plist" app)
            (insert "<plist></plist>"))
          (should (equal (glassmacs-native--application-path app) app))
          (should-error (glassmacs-native--application-path "/ssh:offline:/Applications/App.app")
                        :type 'user-error)
          (should-error (glassmacs-native--application-path "/tmp/foo.sh")
                        :type 'user-error)
          (make-symbolic-link app link)
          (should-error (glassmacs-native--application-path link)
                        :type 'user-error))
      (when (file-symlink-p link) (delete-file link))
      (delete-directory app t))))

(ert-deftest glassmacs-native-open-with-passes-explicit-application-argv ()
  (let ((system-type 'darwin) observed)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'glassmacs-native--run-open)
               (lambda (&rest arguments) (setq observed arguments))))
      (let ((file (make-temp-file "glassmacs-external-file-" nil ".R"))
            (app (make-temp-file "glassmacs-app-choice-" t ".app")))
        (unwind-protect
            (progn
              (make-directory (expand-file-name "Contents" app))
              (with-temp-file (expand-file-name "Contents/Info.plist" app)
                (insert "<plist></plist>"))
              (with-temp-buffer
                (setq buffer-file-name file)
                (glassmacs-open-with-application app)
                (should (equal observed (list "-a" app file)))
                (setq observed nil)
                (insert "unsaved")
                (should-error (glassmacs-open-with-application app) :type 'user-error)
                (should-not observed)))
          (delete-file file)
          (delete-directory app t))))))

(ert-deftest glassmacs-native-open-with-refuses-remote-file-and-app ()
  (let ((system-type 'darwin) launched)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'file-regular-p)
               (lambda (&rest _) (error "unwanted remote stat")))
              ((symbol-function 'glassmacs-native--run-open)
               (lambda (&rest _) (setq launched t))))
      (with-temp-buffer
        (setq buffer-file-name "/ssh:host.invalid:/data/code.R")
        (should-error (glassmacs-open-with-application "/Applications/Preview.app")
                      :type 'user-error)
        (should-not launched)))))

(ert-deftest glassmacs-native-services-do-not-override-upstream-commands ()
  "Services integration is discovery-only, not new command/key bindings."
  (should (commandp 'glassmacs-macos-services-help))
  (should (fboundp 'glassmacs-macos-services-help))
  (should (not (boundp 'glassmacs-services-rewrite-on-input))))


(ert-deftest glassmacs-native-quick-look-and-open-with-reject-stale-disk-files ()
  "Changed-on-disk files must not open via external native facilities."
  (let ((system-type 'darwin) invoked)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'verify-visited-file-modtime)
               (lambda (&rest _) nil))
              ((symbol-function 'glassmacs-native--run-open)
               (lambda (&rest _) (setq invoked t)))
              ((symbol-function 'make-process)
               (lambda (&rest _) (setq invoked t))))
      (let ((file (make-temp-file "glassmacs-stale-" nil ".R")))
        (unwind-protect
            (with-temp-buffer
              (setq buffer-file-name file)
              (should-error (glassmacs-quick-look-document) :type 'user-error)
              (should-error (glassmacs-open-with-application "/Applications/Preview.app")
                            :type 'user-error)
              (should-not invoked))
          (delete-file file))))))


(ert-deftest glassmacs-native-dropped-files-are-local-deduplicated-and-ordered ()
  (let ((one (make-temp-file "glassmacs-dropped-1-" nil ".R"))
        (two (make-temp-file "glassmacs-dropped-2-" nil ".qmd"))
        (opened nil))
    (unwind-protect
        (cl-letf (((symbol-function 'find-file)
                   (lambda (path) (push path opened))))
          (glassmacs-native-open-dropped-files (list one two one))
          (should (equal (nreverse opened) (list one two))))
      (delete-file one)
      (delete-file two))))

(ert-deftest glassmacs-native-dropped-files-reject-mixed-remote-atomically ()
  (let ((local (make-temp-file "glassmacs-dropped-local-"))
        (opened nil))
    (unwind-protect
        (cl-letf (((symbol-function 'find-file)
                   (lambda (&rest _) (setq opened t)))
                  ((symbol-function 'file-regular-p)
                   (lambda (path)
                     (if (file-remote-p path)
                         (error "never stat a TRAMP file")
                       t))))
          (should-error
           (glassmacs-native-open-dropped-files
            (list local "/ssh:never-connect.invalid:/home/secret.R"))
           :type 'user-error)
          (should-not opened))
      (delete-file local))))

(ert-deftest glassmacs-native-dropped-files-refuse-missing-and-directories ()
  (let ((directory (make-temp-file "glassmacs-drop-dir-" t))
        (opened nil))
    (unwind-protect
        (cl-letf (((symbol-function 'find-file)
                   (lambda (&rest _) (setq opened t))))
          (should-error
           (glassmacs-native-open-dropped-files (list directory))
           :type 'user-error)
          (should-error
           (glassmacs-native-open-dropped-files
            (list (expand-file-name "missing-file.R" directory)))
           :type 'user-error)
          (should-not opened))
      (delete-directory directory t))))

(ert-deftest glassmacs-native-drag-drop-discovery-not-a-replacement-handler ()
  (should (commandp 'glassmacs-native-drag-drop-help))
  (should-not (boundp 'glassmacs-native-drop-replaces-cocoa-handler)))

(provide 'test-glassmacs-native)
;;; test-glassmacs-native.el ends here
