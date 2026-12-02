;;; glassmacs-sharing.el --- Explicit macOS Share integration -*- lexical-binding: t; -*-

;; Sharing is user-initiated, read-only and fail-closed.  Emacs remains the
;; document owner; the macOS system share picker is an optional helper.
;; The helper accepts text on stdin (not in argv, logs or temporary files),
;; or an existing saved local file by path.  No hidden export or upload occurs.

(require 'cl-lib)

(defgroup glassmacs-sharing nil
  "Explicit macOS Share integration."
  :group 'glassmacs)

(defcustom glassmacs-sharing-helper nil
  "Absolute executable path for the optional native macOS Share helper.
When nil, look for the helper inside the packaged Glassmacs application.
No network action occurs while resolving this preference."
  :type '(choice (const :tag "Bundled helper" nil) file)
  :group 'glassmacs-sharing)

(defvar glassmacs-root)

(defun glassmacs-sharing--helper ()
  "Find an existing native helper, or return nil without launching it."
  (let ((helper (or glassmacs-sharing-helper
                    (and (boundp 'glassmacs-root)
                         (expand-file-name "macos/GlassmacsShare" glassmacs-root)))))
    (when (and helper (file-name-absolute-p helper)
               (file-executable-p helper))
      helper)))

(defun glassmacs-sharing--available-p ()
  "Whether the current session can invoke a native macOS Share helper."
  (and (eq system-type 'darwin)
       (display-graphic-p)
       (glassmacs-sharing--helper)))

(defun glassmacs-sharing--selection ()
  "Return selected text, refusing empty or inactive regions."
  (unless (and (use-region-p) (< (region-beginning) (region-end)))
    (user-error "Select some text before choosing Share Selection"))
  (buffer-substring-no-properties (region-beginning) (region-end)))

(defun glassmacs-sharing--file ()
  "Return a safe local saved file path; never save or stage implicitly."
  (unless (and buffer-file-name (stringp buffer-file-name))
    (user-error "Visit and save a local file before using Share Document"))
  (when (file-remote-p buffer-file-name)
    (user-error "Remote documents cannot be shared as local files"))
  (when (buffer-modified-p)
    (user-error "Save the document explicitly before sharing the file"))
  (when (file-symlink-p buffer-file-name)
    (user-error "Share Document requires a direct local regular file, not a symlink"))
  (unless (file-regular-p buffer-file-name)
    (user-error "Share Document requires an existing regular local file"))
  (unless (verify-visited-file-modtime (current-buffer))
    (user-error "The saved file changed on disk; reopen or revert before sharing"))
  (expand-file-name buffer-file-name))

(defun glassmacs-sharing--require-helper ()
  "Return native helper or raise a useful error on unsupported platforms."
  (unless (and (eq system-type 'darwin) (display-graphic-p))
    (user-error "The native Share sheet requires graphical macOS"))
  (or (glassmacs-sharing--helper)
      (user-error "The native Share helper is not available in this build")))

(defun glassmacs-share-selection ()
  "Open the macOS Share sheet for precisely the active text selection.
No document is saved, no other buffers are inspected, and no content is
shared until the user chooses a destination in the native sheet."
  (interactive)
  (let ((text (glassmacs-sharing--selection))
        (helper (glassmacs-sharing--require-helper)))
    ;; Hand text to the native helper over a process pipe rather than
    ;; including private data in the process command line.
    (let ((process (make-process
                    :name "glassmacs-share-text"
                    :buffer nil :noquery t
                    :command (list helper "--text-stdin")
                    :connection-type 'pipe)))
      ;; Emacs process output is asynchronous, but the contents are only
      ;; transmitted to the on-machine picker process after the user acts.
      (process-send-string process text)
      (process-send-eof process)
      (message "Share sheet requested for selected text"))))

(defun glassmacs-share-document ()
  "Open the macOS Share sheet for the current saved local file.
Dirty, unsaved and remote documents are deliberately refused rather than
silently exported or copied into a temporary location."
  (interactive)
  (let ((file (glassmacs-sharing--file))
        (helper (glassmacs-sharing--require-helper)))
    (make-process :name "glassmacs-share-file"
                  :buffer nil :noquery t
                  :command (list helper "--file" file))
    (message "Share sheet requested for the saved document")))

(provide 'glassmacs-sharing)
;;; glassmacs-sharing.el ends here
