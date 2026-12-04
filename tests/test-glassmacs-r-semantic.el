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


(ert-deftest glassmacs-r-semantic-comint-hook-preserves-command-history ()
  (should (glassmacs-r-semantic--console-input "income <- 2")))

(ert-deftest glassmacs-r-semantic-dataset-schema-stream-is-strict ()
  (let* ((values '("GLASSMACS_SCHEMA_BEGIN"
                   "GLASSMACS_SCHEMA_DATASET" "survey" "2"
                   "income" "weight"
                   "GLASSMACS_SCHEMA_DATASET" "other" "0"
                   "GLASSMACS_SCHEMA_END"))
         (schemas (glassmacs-r-semantic--parse-schemas
                   values '("survey" "other"))))
    (should (equal schemas '(("survey" "income" "weight")))))
  (dolist (bad '(("GLASSMACS_SCHEMA_BEGIN" "GLASSMACS_SCHEMA_DATASET"
                  "survey" "2" "income" "GLASSMACS_SCHEMA_END")
                 ("GLASSMACS_SCHEMA_BEGIN" "GLASSMACS_SCHEMA_DATASET"
                  "survey" "129" "GLASSMACS_SCHEMA_END")
                 ("GLASSMACS_SCHEMA_BEGIN" "GLASSMACS_SCHEMA_DATASET"
                  "survey" "1" "bad
column" "GLASSMACS_SCHEMA_END")
                 ("GLASSMACS_SCHEMA_BEGIN" "GLASSMACS_SCHEMA_DATASET"
                  "survey" "1" "income" "GLASSMACS_SCHEMA_DATASET"
                  "survey" "0" "GLASSMACS_SCHEMA_END")))
    (should-error (glassmacs-r-semantic--parse-schemas bad '("survey"))
                  :type 'user-error)))

(ert-deftest glassmacs-r-semantic-runtime-schema-command-is-bounded ()
  (let (seen)
    (cl-letf (((symbol-function 'ess-get-words-from-vector)
               (lambda (command &rest _)
                 (setq seen command)
                 '("GLASSMACS_SCHEMA_BEGIN" "GLASSMACS_SCHEMA_DATASET"
                   "survey" "1" "income" "GLASSMACS_SCHEMA_END"))))
      (should (equal (glassmacs-r-semantic--runtime-schemas
                      nil '((:dataset "survey" :name "incom")))
                     '(("survey" "income"))))
      (should (string-match-p "bindingIsActive" seen))
      (should (string-match-p "base::get" seen))
      (should (string-match-p "survey" seen))))
  (cl-letf (((symbol-function 'ess-get-words-from-vector)
             (lambda (&rest _) (ert-fail "No query on invalid input"))))
    (should-error (glassmacs-r-semantic--runtime-schemas
                   nil '((:dataset "bad\";system('oops')")))
                  :type 'user-error)
    (should-error (glassmacs-r-semantic--runtime-schemas
                   nil (mapcar (lambda (i) (list :dataset (format "s%d" i)))
                               (number-sequence 1 33)))
                  :type 'user-error)))

(ert-deftest glassmacs-r-semantic-parser-discovers-uninferred-datasets ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "survey <- stats::setNames(base::data.frame(1), 'income')\n")
    (insert "survey$incom\n")
    (let* ((refs (glassmacs-r-semantic--source-references))
           (ref (cl-find-if (lambda (x)
                              (equal (plist-get x :name) "incom"))
                            refs)))
      (should ref)
      (should (equal (plist-get ref :dataset) "survey"))
      (should-not (plist-get ref :columns)))))

(ert-deftest glassmacs-r-semantic-namespaced-mask-and-formula-references ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "base::with(survey, income + weight)\n")
    (insert "dplyr::filter(survey, income > 1)\n")
    (insert "stats::lm(income ~ weight, data=survey)\n")
    (let ((refs (glassmacs-r-semantic--source-references)))
      (should (cl-some (lambda (x)
                         (and (equal (plist-get x :name) "income")
                              (equal (plist-get x :dataset) "survey")
                              (eq (plist-get x :scope) 'column-first)))
                       refs))
      (should (cl-some (lambda (x)
                         (and (equal (plist-get x :name) "weight")
                              (equal (plist-get x :dataset) "survey")))
                       refs)))))


(ert-deftest glassmacs-r-semantic-named-ess-process-invalidates-snapshot ()
  (let ((p (make-process :name "semantic-named-ess"
                         :command '("cat") :connection-type 'pipe :noquery t)))
    (unwind-protect
        (with-temp-buffer
          (insert "income")
          (should (glassmacs-r-semantic-accept-snapshot
                   p (buffer-chars-modified-tick) '("income") nil))
          (glassmacs-r-semantic--before-send (process-name p) "x <- 2")
          (should-not glassmacs-r-semantic--snapshot))
      (delete-process p))))

(ert-deftest glassmacs-r-semantic-rejects-newline-schema-count ()
  (should-error
   (glassmacs-r-semantic--parse-schemas
    '("GLASSMACS_SCHEMA_BEGIN" "GLASSMACS_SCHEMA_DATASET"
      "survey" "1
2" "income" "GLASSMACS_SCHEMA_END")
    '("survey"))
   :type 'user-error))

(ert-deftest glassmacs-r-semantic-unqualified-dynamic-calls-abstain ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "with(survey, income)\n")
    (insert "custom::filter(survey, income > 1)\n")
    (insert "survey[[key]]\n")
    (insert "dplyr::mutate(survey, new = income, other = new)\n")
    (should-not (glassmacs-r-semantic--source-references))))


(ert-deftest glassmacs-r-semantic-namespaced-transform-definitions ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "dplyr::mutate(survey, adjusted=income+weight)\n")
    (insert "dplyr::summarise(survey, average=income)\n")
    (insert "base::transform(survey, scaled=income*2)\n")
    (let ((refs (glassmacs-r-semantic--source-references)))
      (should (cl-some (lambda (x)
                         (and (equal (plist-get x :name) "income")
                              (equal (plist-get x :dataset) "survey")))
                       refs))
      (should-not (cl-some (lambda (x)
                             (member (plist-get x :name)
                                     '("adjusted" "average" "scaled")))
                           refs)))))

(ert-deftest glassmacs-r-semantic-multiple-mutation-definitions-abstain ()
  (unless (executable-find "Rscript") (ert-skip "Rscript not installed"))
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "dplyr::mutate(survey, adjusted=income, extra=adjusted)\n")
    (insert "base::transform(survey, one=income, two=one)\n")
    (should-not (glassmacs-r-semantic--source-references))))


(ert-deftest glassmacs-r-semantic-manual-global-candidate-does-not-edit ()
  (let ((p (make-process :name "semantic-manual-r"
                         :command '("cat") :connection-type 'pipe :noquery t)))
    (unwind-protect
        (with-temp-buffer
          (setq major-mode 'ess-r-mode)
          (setq-local glassmacs-r-target-session "manual")
          (insert "incom")
          (goto-char 3)
          (let ((session (glassmacs-session--make :id "manual" :process p)))
            (cl-letf (((symbol-function 'glassmacs-sessions-find)
                       (lambda (_) session))
                      ((symbol-function 'glassmacs-r-session-remote-p)
                       (lambda (_) nil))
                      ((symbol-function 'glassmacs-queue-running)
                       (lambda (_) nil))
                      ((symbol-function 'glassmacs-queue-pending)
                       (lambda (_) nil))
                      ((symbol-function 'glassmacs-r-semantic--inventory)
                       (lambda (_) '("income"))))
              (glassmacs-r-semantic-suggest-global-name-at-point)
              (should (equal (buffer-string) "incom"))
              (should (= (length glassmacs-r-semantic--overlays) 1))
              (should (equal
                       (overlay-get (car glassmacs-r-semantic--overlays)
                                    'glassmacs-suggestion) "income"))
              (insert "x")
              (should-not glassmacs-r-semantic--overlays))))
      (delete-process p))))


(ert-deftest glassmacs-r-semantic-session-termination-clears-evidence ()
  (let ((p (make-process :name "semantic-dead-session"
                         :command '("cat") :connection-type 'pipe :noquery t)))
    (unwind-protect
        (with-temp-buffer
          (insert "income")
          (should (glassmacs-r-semantic-accept-snapshot
                   p (buffer-chars-modified-tick) '("income") nil))
          (let ((session (glassmacs-session--make
                          :id "semantic-dead" :process p :state 'ready
                          :execution-identity '(:kind local))))
            (cl-letf (((symbol-function 'glassmacs-sessions--record)
                       (lambda (&rest _) nil)))
              (glassmacs-sessions--terminate session))
            (should (eq (glassmacs-session-state session) 'terminated))
            (should-not glassmacs-r-semantic--snapshot)))
      (delete-process p))))

(provide 'test-glassmacs-r-semantic)
