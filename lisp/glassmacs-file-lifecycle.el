;;; glassmacs-file-lifecycle.el --- Safe local document rename and move -*- lexical-binding: t; -*-

;; Keep document identity inside upstream GNU Emacs.  Moving or renaming a
;; document uses rename-file and set-visited-file-name; the corresponding
;; Emacs buffer, undo stack, and windows remain in place.  Never silently
;; save modified documents, overwrite a destination, or operate on TRAMP.

(require 'cl-lib)
(require 'subr-x)

(defgroup glassmacs-file-lifecycle nil
  "Explicit local file lifecycle actions."
  :group 'glassmacs)

(defun glassmacs-file-lifecycle--source ()
  "Return a safe saved local visited source filename.
Refuse special buffers, TRAMP, symlink aliases, dirty or stale files."
  (unless (and buffer-file-name (stringp buffer-file-name))
    (user-error "Visit and save a local document before moving it"))
  (when (file-remote-p buffer-file-name)
    (user-error "Cannot move a remote document from the native File menu"))
  (when (buffer-modified-p)
    (user-error "Save changes before moving the document"))
  (when (file-symlink-p buffer-file-name)
    (user-error "Refusing to relocate a symbolic-link document"))
  (unless (file-regular-p buffer-file-name)
    (user-error "Source must be an existing local regular file"))
  (unless (verify-visited-file-modtime (current-buffer))
    (user-error "Document changed on disk; revert or reopen before moving"))
  (expand-file-name buffer-file-name))

(defun glassmacs-file-lifecycle--destination (path source)
  "Return safe local destination PATH distinct from SOURCE.
Check destination identity and reject existing paths and directories."
  (unless (and (stringp path)
               (not (string-empty-p path))
               (not (file-remote-p path)))
    (user-error "Choose a local destination, not a TRAMP path"))
  (let* ((destination (expand-file-name path))
         (parent (file-name-directory destination)))
    (when (equal destination source)
      (user-error "Destination is the current document"))
    (unless (and parent (file-directory-p parent))
      (user-error "Destination directory must already exist"))
    (when (or (file-exists-p destination) (file-symlink-p destination))
      (user-error "Destination exists; refusing to overwrite"))
    (when (cl-some
           (lambda (buffer)
             (with-current-buffer buffer
               (and buffer-file-name
                    (not (file-remote-p buffer-file-name))
                    (equal (expand-file-name buffer-file-name) destination))))
           (buffer-list))
      (user-error "Destination is already visited in another buffer"))
    destination))

(defun glassmacs-file-lifecycle-move (destination)
  "Move the current saved local file to DESTINATION, preserving its buffer.
This explicit operation never overwrites, saves edits, contacts a remote
host or silently creates directories.  If updating the visited filename
fails after the filesystem move, attempt to restore the original path
before reporting an error; never silently claim the move succeeded."
  (interactive
   (progn
     (unless (and buffer-file-name (not (file-remote-p buffer-file-name)))
       (user-error "Visit a saved local file before choosing Move"))
     (list (read-file-name "Move document to: "
                           (file-name-directory buffer-file-name)
                           buffer-file-name nil
                           (file-name-nondirectory buffer-file-name)))))
  (let* ((source (glassmacs-file-lifecycle--source))
         (target (glassmacs-file-lifecycle--destination destination source))
         (original (current-buffer)))
    ;; Two last checks immediately before altering the filesystem.
    (unless (and (not (file-exists-p target))
                 (not (file-symlink-p target))
                 (verify-visited-file-modtime original))
      (user-error "File state changed; refusing to move"))
    ;; Restrict this operation to same-filesystem renames.  A cross-volume
    ;; rename may be implemented as copy-then-delete by file handlers, which
    ;; defeats the atomicity and rollback assumptions of this command.
    (let ((source-device (file-attribute-device-number (file-attributes source)))
          (target-device (file-attribute-device-number
                          (file-attributes (file-name-directory target)))))
      (unless (and source-device target-device
                   (equal source-device target-device))
        (user-error "Cross-volume moves require Finder; source was not changed")))
    ;; This check also protects against a new destination appearing between
    ;; the earlier validation and the filesystem operation.  EMACS' prompt-
    ;; on-existing form is deliberately NOT used: refuse rather than prompt.
    (rename-file source target nil)
    ;; Buffer association is the critical step.  Cleanup and recent-file
    ;; bookkeeping must not be allowed to trigger filesystem rollback after
    ;; set-visited-file-name has already succeeded.
    (condition-case failure
        (set-visited-file-name target t)
      (error
       (let ((restored
              (condition-case nil
                  (progn
                    (rename-file target source nil)
                    t)
                (error nil))))
         (unless restored
           (display-warning
            'glassmacs-file-lifecycle
            (format "File moved to %s, but buffer update failed; manual recovery required" target)
            :error))
         (signal (car failure) (cdr failure)))))
    (set-buffer-modified-p nil)
    ;; recentf is advisory; its failure must not roll back a successful
    ;; association update.  Keep Emacs' buffer/window state authoritative.
    (when (and (bound-and-true-p recentf-mode)
               (fboundp 'recentf-add-file))
      (condition-case err
          (recentf-add-file target)
        (error
         (display-warning
          'glassmacs-file-lifecycle
          (format "Document moved but recentf update failed: %s"
                  (error-message-string err))
          :warning))))
    (message "Moved document to %s" target)
    target))

(defun glassmacs-file-lifecycle-rename (new-name)
  "Rename the current saved document in its existing directory to NEW-NAME.
The path cannot contain directory separators; use Move for relocation."
  (interactive (list (read-string "New document name: "
                                  (and buffer-file-name
                                       (file-name-nondirectory buffer-file-name)))))
  (unless (and (stringp new-name)
               (not (string-empty-p new-name))
               (not (member new-name '("." "..")))
               (not (string-match-p "[/\\\\]" new-name)))
    (user-error "Enter a plain filename without directory separators"))
  (let ((source (glassmacs-file-lifecycle--source)))
    (glassmacs-file-lifecycle-move
     (expand-file-name new-name (file-name-directory source)))))

(provide 'glassmacs-file-lifecycle)
;;; glassmacs-file-lifecycle.el ends here
