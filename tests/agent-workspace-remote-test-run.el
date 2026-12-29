;;; agent-workspace-remote-test-run.el --- Runs for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the tests of bin/agent-workspace-remote run share: git checkouts to
;; send, and the command run on them, on the tests' machine.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)

(defun agent-workspace-remote-test-run--git (dir &rest args)
  "Run git with ARGS in DIR."
  (apply #'agent-workspace-remote-test-machine-call "git" "-C" dir
         "-c" "user.name=Test" "-c" "user.email=test@example.com" "-c" "protocol.file.allow=always" args))

(defun agent-workspace-remote-test-run--write (dir &rest files)
  "Write FILES in DIR: NAME TEXT NAME TEXT..., their folders made."
  (cl-loop for (name text) on files by #'cddr
           for file = (expand-file-name name dir)
           do (make-directory (file-name-directory file) t)
           do (write-region text nil file nil 'silent)))

(defun agent-workspace-remote-test-run--repository (name &rest files)
  "A new git checkout, in a folder NAME, with FILES committed.
FILES as `agent-workspace-remote-test-run--write' takes them; those that
.gitignore matches too."
  (let ((dir (file-name-as-directory
              (expand-file-name name (make-temp-file (expand-file-name "run-" agent-workspace-remote-test-tmp) t)))))
    (make-directory dir)
    (agent-workspace-remote-test-run--git dir "init" "--quiet")
    (apply #'agent-workspace-remote-test-run--write dir files)
    (agent-workspace-remote-test-run--git dir "add" "--force" ".")
    (agent-workspace-remote-test-run--git dir "commit" "--quiet" "--allow-empty" "-m" "First")
    dir))

(defvar agent-workspace-remote-test-run--project nil
  "The project that lists the machine buildbox, trusted, for every run.")

(defun agent-workspace-remote-test-run--project ()
  "The project that lists the machine buildbox, made by the first that asks.
Not the folder a test sends, whose files are the test's."
  (or agent-workspace-remote-test-run--project
      (let ((project (agent-workspace-remote-test-project
                      ;; Many: the tests of the places have projects of their own.
                      '(:buildbox (:host "buildbox" :labels ["heavy"] :max_jobs 50)))))
        (agent-workspace-remote-test-trust project "buildbox")
        (setq agent-workspace-remote-test-run--project project))))

(defun agent-workspace-remote-test-run--call (machine dir &rest args)
  "Run `agent-workspace-remote run' in DIR with ARGS, MACHINE's `ssh' in PATH.
MACHINE nil: PATH as it is.  A plist: `:status', `:out' and `:err'."
  (apply #'agent-workspace-remote-test-command
         (and machine (agent-workspace-remote-test-machine-path machine)) dir
         "run" "--project" (agent-workspace-remote-test-run--project) args))

(defun agent-workspace-remote-test-run--there (dir options &rest command)
  "The output of COMMAND run on the shared machine on DIR's copy, with OPTIONS.
It must end with 0."
  (let* ((machine (agent-workspace-remote-test-machine))
         (run (apply #'agent-workspace-remote-test-run--call machine dir
                     "--on" "heavy" (append options '("--") command))))
    (should (equal (list 0 (plist-get run :err)) (list (plist-get run :status) (plist-get run :err))))
    (plist-get run :out)))

(defun agent-workspace-remote-test-run--files (dir &rest options)
  "The files of DIR's copy on the shared machine, sorted, after a run with OPTIONS."
  (sort (split-string (agent-workspace-remote-test-run--there
                       dir options "find" "." "!" "-type" "d")
                      "\n" t)
        #'string<))

(defun agent-workspace-remote-test-run--start (machine dir &rest args)
  "Start `agent-workspace-remote run' in DIR with ARGS on MACHINE.
Its process, for `agent-workspace-remote-test-command-end'."
  (apply #'agent-workspace-remote-test-command-start (agent-workspace-remote-test-machine-path machine) dir
         "run" "--project" (agent-workspace-remote-test-run--project) "--on" "heavy" args))

(defun agent-workspace-remote-test-run--says (process text)
  "Wait until PROCESS, a command started, has TEXT, a regexp, in its output.
It fails at once if PROCESS ended without."
  (cl-flet ((said ()
              (with-current-buffer (process-buffer process)
                (save-excursion (goto-char (point-min)) (re-search-forward text nil t)))))
    (agent-workspace-remote-test-wait (lambda () (or (said) (not (process-live-p process))))
                                      (format "The command didn't say %s in time" text))
    (while (accept-process-output process 0.05))
    (unless (said)
      (ert-fail (format "The command ended without saying %s: %s" text
                        (agent-workspace-remote-test-command-err process))))))

(defun agent-workspace-remote-test-run--on-machine (machine script &rest args)
  "The output of SCRIPT run on MACHINE by sh with ARGS, as its user, not over SSH."
  (apply #'agent-workspace-remote-test-machine-docker "exec" "--user" "builder" "--workdir" "/home/builder"
         (plist-get machine :id) "sh" "-c" script "sh" args))

(provide 'agent-workspace-remote-test-run)
;;; agent-workspace-remote-test-run.el ends here
