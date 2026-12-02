;;; glassmacs-native.el --- Conservative macOS document actions -*- lexical-binding: t; -*-

;; Emacs owns buffers and editing state.  These optional integrations call
;; system facilities on explicit user request, without changing buffers,
;; connecting to remote hosts or silently exporting source documents.

(require 'cl-lib)
(require 'subr-x)

(defgroup glassmacs-native nil
  "Opt-in system services on graphical macOS."
  :group 'glassmacs)

(defun glassmacs-native--mac-p ()
  "Non-nil when Apple's graphical application facilities are usable."
  (and (eq system-type 'darwin) (display-graphic-p)))

(defun glassmacs-native--require-mac ()
  "Refuse to invoke macOS GUI services from another environment."
  (unless (glassmacs-native--mac-p)
    (user-error "This action requires graphical macOS")))

(defun glassmacs-native--local-file ()
  "Return the visited existing local file, refusing remote and unsaved files."
  (unless (and buffer-file-name (stringp buffer-file-name))
    (user-error "Visit a local file before using this action"))
  (when (file-remote-p buffer-file-name)
    (user-error "This action does not support remote files"))
  (unless (file-regular-p buffer-file-name)
    (user-error "The local file is not an existing regular file; save it first"))
  (expand-file-name buffer-file-name))

(defun glassmacs-native--run-open (&rest arguments)
  "Run macOS open with ARGUMENTS, signaling a user-facing error on failure."
  (glassmacs-native--require-mac)
  (let ((open (or (executable-find "open")
                  (and (file-executable-p "/usr/bin/open") "/usr/bin/open"))))
    (unless open (user-error "The macOS open command is unavailable"))
    (unless (zerop (apply #'call-process open nil nil nil arguments))
      (user-error "macOS could not complete the requested action"))))

(defun glassmacs-open-in-default-app ()
  "Open the current *saved local file* in its macOS default application.
This command never saves modifications or exports an Emacs buffer.  A
modified buffer is refused because the on-disk document would be stale."
  (interactive)
  (glassmacs-native--require-mac)
  (when (buffer-modified-p)
    (user-error "Save changes explicitly before opening this file externally"))
  (let ((file (glassmacs-native--local-file)))
    (unless (verify-visited-file-modtime (current-buffer))
      (user-error "The file changed on disk; reopen it before opening externally"))
    (glassmacs-native--run-open file)))

(defun glassmacs-copy-file-path ()
  "Copy the visited local file's absolute path as plain text.
No contact is made with remote/TRAMP paths."
  (interactive)
  (let ((file (glassmacs-native--local-file)))
    (kill-new file)
    (message "Copied local file path")))

(defun glassmacs-copy-selection-plain ()
  "Copy the exact active region without fontification or text properties.
The selection must be active; code, paths and command tokens are unchanged."
  (interactive)
  (unless (use-region-p)
    (user-error "Select text before copying it as plain text"))
  (let ((text (buffer-substring-no-properties
               (region-beginning) (region-end))))
    (kill-new text)
    (message "Copied selected text without formatting")))

(defun glassmacs-paste-plain ()
  "Paste literal clipboard text, without invoking smart punctuation.
Uses Emacs' normal clipboard integration and the current insertion rules.
This command does not change an Emacs user keybinding."
  (interactive)
  (let ((text (if (and (display-graphic-p)
                       (fboundp 'gui-get-selection))
                  (gui-get-selection 'CLIPBOARD 'STRING)
                nil)))
    ;; Fall back to ordinary Emacs kill-ring semantics, e.g. on terminal
    ;; frames or when the platform clipboard has no plain text.
    (unless (stringp text)
      (setq text (current-kill 0 t)))
    (unless (stringp text)
      (user-error "No plain text is available to paste"))
    (insert-for-yank (substring-no-properties text))))

(defun glassmacs-native--print-helper ()
  "Locate the bundled native Print/PDF helper, without launching it."
  (when (and (boundp 'glassmacs-root)
             (stringp glassmacs-root))
    (let ((path (expand-file-name "macos/GlassmacsPrint" glassmacs-root)))
      (and (file-executable-p path) path))))

(defun glassmacs-native-print-available-p ()
  "Non-nil if a native macOS print dialog can be shown."
  (and (glassmacs-native--mac-p)
       (glassmacs-native--print-helper)))

(defun glassmacs-native-print-saved-file ()
  "Show the native macOS Print/PDF dialog for an unchanged local PDF.
The user must explicitly export/render other source formats first.
No source code is converted, printed, shared or staged silently."
  (interactive)
  (glassmacs-native--require-mac)
  (when (buffer-modified-p)
    (user-error "Save changes explicitly before printing this file"))
  (let ((file (glassmacs-native--local-file))
        (helper (glassmacs-native--print-helper)))
    (unless (verify-visited-file-modtime (current-buffer))
      (user-error "The PDF changed on disk; reopen it before printing"))
    (unless (string-equal (downcase (or (file-name-extension file) "")) "pdf")
      (user-error "Native printing requires a PDF; explicitly export or render it first"))
    (unless helper (user-error "This build does not include native PDF printing"))
    (make-process :name "glassmacs-native-print"
                  :buffer nil :noquery t
                  :command (list helper "--pdf" file))
    (message "Requested the native macOS Print/PDF dialog")))

(provide 'glassmacs-native)
;;; glassmacs-native.el ends here
