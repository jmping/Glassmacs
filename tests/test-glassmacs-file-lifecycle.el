;;; test-glassmacs-file-lifecycle.el --- Explicit local move tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'glassmacs-file-lifecycle)

(ert-deftest glassmacs-file-lifecycle-moves-saved-document-with-buffer-identity ()
  (let* ((dir (make-temp-file "glassmacs-move-" t))
         (source (expand-file-name "original.R" dir))
         (target (expand-file-name "renamed.R" dir)))
    (unwind-protect
        (progn
          (with-temp-file source (insert "x <- 3\n"))
          (with-temp-buffer
            (insert-file-contents source t)
            (set-visited-file-modtime)
            (let ((buffer (current-buffer)))
              (should (equal (glassmacs-file-lifecycle-move target) target))
              (should (eq (current-buffer) buffer))
              (should (equal buffer-file-name target))
              (should (equal (buffer-string) "x <- 3\n"))
              (should-not (buffer-modified-p))
              (should-not (file-exists-p source))
              (should (file-exists-p target)))))
      (delete-directory dir t))))

(ert-deftest glassmacs-file-lifecycle-refuses-dirty-file-no-mutation ()
  (let* ((dir (make-temp-file "glassmacs-move-dirty-" t))
         (source (expand-file-name "dirty.R" dir))
         (target (expand-file-name "other.R" dir)))
    (unwind-protect
        (progn
          (with-temp-file source (insert "original"))
          (with-temp-buffer
            (insert-file-contents source t)
            (set-visited-file-modtime)
            (goto-char (point-max))
            (insert " unsaved")
            (should-error (glassmacs-file-lifecycle-move target) :type 'user-error)
            (should (equal buffer-file-name source))
            (should (file-exists-p source))
            (should-not (file-exists-p target))
            (should (buffer-modified-p))))
      (delete-directory dir t))))

(ert-deftest glassmacs-file-lifecycle-refuses-remote-before-stat ()
  (with-temp-buffer
    (setq buffer-file-name "/ssh:unreachable.invalid:/data/project.R")
    (cl-letf (((symbol-function 'file-regular-p)
               (lambda (&rest _) (error "remote file must not be probed")))
              ((symbol-function 'rename-file)
               (lambda (&rest _) (error "remote move must not happen"))))
      (should-error (glassmacs-file-lifecycle-move "/tmp/local.R")
                    :type 'user-error))))

(ert-deftest glassmacs-file-lifecycle-refuses-collisions-and-symlinks ()
  (let* ((dir (make-temp-file "glassmacs-collision-" t))
         (source (expand-file-name "source.R" dir))
         (target (expand-file-name "target.R" dir))
         (alias (expand-file-name "alias.R" dir)))
    (unwind-protect
        (progn
          (with-temp-file source (insert "s"))
          (with-temp-file target (insert "t"))
          (with-temp-buffer
            (insert-file-contents source t)
            (set-visited-file-modtime)
            (should-error (glassmacs-file-lifecycle-move target) :type 'user-error)
            (should (file-exists-p source))
            (should (equal (with-temp-buffer
                             (insert-file-contents target)
                             (buffer-string)) "t")))
          (make-symbolic-link source alias)
          (with-temp-buffer
            (setq buffer-file-name alias)
            (should-error (glassmacs-file-lifecycle-move
                           (expand-file-name "renamed.R" dir))
                          :type 'user-error)))
      (delete-directory dir t))))

(ert-deftest glassmacs-file-lifecycle-refuses-stale-source ()
  (let* ((dir (make-temp-file "glassmacs-stale-" t))
         (source (expand-file-name "source.R" dir))
         (target (expand-file-name "target.R" dir)))
    (unwind-protect
        (progn
          (with-temp-file source (insert "x"))
          (with-temp-buffer
            (insert-file-contents source t)
            (cl-letf (((symbol-function 'verify-visited-file-modtime)
                       (lambda (&rest _) nil)))
              (should-error (glassmacs-file-lifecycle-move target) :type 'user-error))
            (should (file-exists-p source))
            (should-not (file-exists-p target))))
      (delete-directory dir t))))

(ert-deftest glassmacs-file-lifecycle-move-rolls-back-on-rename-buffer-failure ()
  (let* ((dir (make-temp-file "glassmacs-rollback-" t))
         (source (expand-file-name "source.R" dir))
         (target (expand-file-name "target.R" dir)))
    (unwind-protect
        (progn
          (with-temp-file source (insert "saved"))
          (with-temp-buffer
            (insert-file-contents source t)
            (set-visited-file-modtime)
            (cl-letf (((symbol-function 'set-visited-file-name)
                       (lambda (&rest _) (error "simulated buffer update failure"))))
              (should-error (glassmacs-file-lifecycle-move target) :type 'error))
            (should (file-exists-p source))
            (should-not (file-exists-p target))
            (should (equal buffer-file-name source))))
      (delete-directory dir t))))

(ert-deftest glassmacs-file-lifecycle-refuses-invalid-new-name ()
  (with-temp-buffer
    (dolist (value '("" "." ".." "subdir/name.R" "../name.R"))
      (should-error (glassmacs-file-lifecycle-rename value) :type 'user-error))))


(ert-deftest glassmacs-file-lifecycle-refuses-cross-volume-move ()
  "A non-atomic cross-volume move must not copy/delete a source."
  (let* ((dir (make-temp-file "glassmacs-cross-volume-" t))
         (source (expand-file-name "source.R" dir))
         (target (expand-file-name "destination.R" dir))
         (renamed nil))
    (unwind-protect
        (progn
          (with-temp-file source (insert "safe"))
          (with-temp-buffer
            (insert-file-contents source t)
            (set-visited-file-modtime)
            (cl-letf (((symbol-function 'file-attributes)
                       (lambda (file &rest args)
                         (if (equal file source)
                             '(source-file) '(target-directory))))
                      ((symbol-function 'file-attribute-device-number)
                       (lambda (attributes)
                         (if (equal attributes '(source-file)) 555 777)))
                      ((symbol-function 'rename-file)
                       (lambda (&rest _) (setq renamed t))))
              (should-error (glassmacs-file-lifecycle-move target)
                            :type 'user-error))
            (should-not renamed)
            (should (file-exists-p source))
            (should-not (file-exists-p target))))
      (delete-directory dir t))))

(ert-deftest glassmacs-file-lifecycle-recentf-error-never-rolls-back-file ()
  "After visited identity changes, recent-file errors cannot undo the move."
  (let* ((dir (make-temp-file "glassmacs-recentf-" t))
         (source (expand-file-name "before.R" dir))
         (target (expand-file-name "after.R" dir))
         (recentf-mode t))
    (unwind-protect
        (progn
          (with-temp-file source (insert "saved"))
          (with-temp-buffer
            (insert-file-contents source t)
            (set-visited-file-modtime)
            (cl-letf (((symbol-function 'recentf-add-file)
                       (lambda (&rest _) (error "injected bookkeeping failure")))
                      ((symbol-function 'display-warning)
                       (lambda (&rest _) nil)))
              (should (equal (glassmacs-file-lifecycle-move target) target)))
            (should (equal buffer-file-name target))
            (should (file-exists-p target))
            (should-not (file-exists-p source))))
      (delete-directory dir t))))

(provide 'test-glassmacs-file-lifecycle)
;;; test-glassmacs-file-lifecycle.el ends here
