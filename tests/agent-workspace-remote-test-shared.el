;;; agent-workspace-remote-test-shared.el --- A machine of several users for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the tests of a machine whose users share one limit have: its other
;; accounts, the folder its admin made, its limits, and who has a place there.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

(defconst agent-workspace-remote-test-shared--folder "/var/lib/agent-workspace-remote"
  "The folder that a machine's users share.")

(defun agent-workspace-remote-test-shared--root (machine script &rest args)
  "The output of SCRIPT run on MACHINE by sh with ARGS, as root."
  (apply #'agent-workspace-remote-test-machine-exec machine "sh" "-c" script "sh" args))

(defun agent-workspace-remote-test-shared--as (machine account)
  "MACHINE with an `ssh' that logs in as ACCOUNT, whose umask there is 077."
  (let* ((dir (make-temp-file (expand-file-name "account-" agent-workspace-remote-test-tmp) t))
         (ssh (expand-file-name "bin/ssh" dir)))
    (make-directory (file-name-directory ssh))
    (with-temp-file ssh
      (insert "#!/usr/bin/env bash\n"
              "case ${!#} in 'exec sh -s'*) set -- \"${@:1:$#-1}\" \"umask 077; ${!#}\" ;; esac\n"
              "exec " (shell-quote-argument (expand-file-name "bin/ssh" (plist-get machine :dir)))
              " -o User=" account " \"$@\"\n"))
    (set-file-modes ssh #o755)
    (plist-put (copy-sequence machine) :dir dir)))

(defun agent-workspace-remote-test-shared--set-up (machine)
  "Give MACHINE the accounts maria and olga, and the folder that its users share.
It's as the docs have its admin make it.  Olga isn't in its group."
  (agent-workspace-remote-test-shared--root
   machine "set -e
addgroup builders
addgroup builder builders
for account in maria olga; do
  adduser -D -s /bin/sh \"$account\"
  echo \"$account:*\" | chpasswd -e
  cp -R /home/builder/.ssh \"/home/$account/.ssh\"
  chown -R \"$account:$account\" \"/home/$account/.ssh\"
done
addgroup maria builders
install -d -m 755 \"$1\" \"$1/agents\"
install -d -m 770 -g builders \"$1/jobs\" \"$1/agents/jobs\""
   agent-workspace-remote-test-shared--folder))

(defmacro agent-workspace-remote-test-shared--with (names &rest body)
  "Run BODY with a machine whose users share one limit, removed after.
NAMES: (MACHINE BUILDER MARIA OLGA), bound to it, and to it as each account
logs in; nil for one that isn't used.  MACHINE as
`agent-workspace-remote-test-with-machine' takes it."
  (declare (indent 1))
  (let ((machine (car (ensure-list (car names)))))
    `(agent-workspace-remote-test-with-machine ,(car names)
       (agent-workspace-remote-test-shared--set-up ,machine)
       (let ,(cl-loop for name in (cdr names) for account in '("builder" "maria" "olga")
                      when name collect `(,name (agent-workspace-remote-test-shared--as ,machine ,account)))
         ,@body))))

(defun agent-workspace-remote-test-shared--limits (machine text)
  "Write TEXT to the limits of MACHINE's users; nil: there are none."
  (agent-workspace-remote-test-shared--root
   machine (if text "printf '%s' \"$2\" >\"$1/limits\"; chmod 644 \"$1/limits\"" "rm -f \"$1/limits\"")
   agent-workspace-remote-test-shared--folder (or text "")))

(defun agent-workspace-remote-test-shared--tickets (machine &optional kind)
  "The tickets on MACHINE for its jobs, or KIND's, \"agents/jobs\": their text."
  (agent-workspace-remote-test-shared--root
   machine "cd \"$1/$2\" && ls -A | while read -r file; do cat \"$file\"; done"
   agent-workspace-remote-test-shared--folder (or kind "jobs")))

(defun agent-workspace-remote-test-shared--names (machine &optional kind)
  "The files on MACHINE in its jobs' folder, or KIND's: a list."
  (split-string (agent-workspace-remote-test-shared--root
                 machine "ls -A \"$1/$2\"" agent-workspace-remote-test-shared--folder (or kind "jobs"))
                "\n" t))

(defun agent-workspace-remote-test-shared--hold (machine kind count)
  "Have COUNT places of KIND, \"jobs\" or \"agents/jobs\", on MACHINE for root.
Those that root had before are free again."
  (agent-workspace-remote-test-shared--root
   machine "pkill -f 'aw-remote-job-ROOT[0-9]' ; rm -f \"$1/$2\"/*.ROOT*; :"
   agent-workspace-remote-test-shared--folder kind)
  (dotimes (i count)
    (let ((run (format "ROOT%d" i)))
      (agent-workspace-remote-test-machine-docker
       "exec" "--detach" (plist-get machine :id) "sh" "-c" "sleep 600; :" (concat "aw-remote-job-" run))
      (agent-workspace-remote-test-shared--root
       machine "until pgrep -f \"aw-remote-job-$3\" >/dev/null; do sleep 0.1; done
umask 022
printf 'root (from 2027-01-02 10:02)\\n0.%s\\n\\n\\nrunning\\n%s\\n\\n' \"$3\" \"$(date +%s)\" >\"$1/$2/$4.$3\""
       agent-workspace-remote-test-shared--folder kind run (number-to-string (1+ i))))))

(defun agent-workspace-remote-test-shared--project (&rest keys)
  "A project that lists buildbox, trusted, with KEYS, as JSON has them."
  (let ((project (agent-workspace-remote-test-project
                  `(:buildbox (:host "buildbox" :labels ["heavy"] ,@keys)))))
    (agent-workspace-remote-test-trust project "buildbox")
    project))

(defun agent-workspace-remote-test-shared--command (machine project &rest args)
  "Run the command in PROJECT with ARGS for MACHINE's account, and no agent."
  (let ((process-environment (cons "AGENT_WORKSPACE_AGENT" process-environment)))
    (apply #'agent-workspace-remote-test-command-on machine project args)))

;; ====== JOBS AND AGENTS ======

(defconst agent-workspace-remote-test-shared--from "(from 20[-0-9]+ [0-9:]+)"
  "Since when a job is there, in a message.")

(defun agent-workspace-remote-test-shared--start (machine project name dir)
  "Start a job of PROJECT, NAME, on MACHINE, which sends DIR.
It says NAME, and goes on until root makes /tmp/NAME-go there."
  (agent-workspace-remote-test-command-start
   (agent-workspace-remote-test-machine-path machine) dir "run" "--project" project "--on" "heavy" "--"
   "sh" "-c" "echo \"$0\"; echo secret >secret; until [ -e \"/tmp/$0-go\" ]; do sleep 0.1; done" name))

(defun agent-workspace-remote-test-shared--agent (path project name &rest options)
  "Start an agent of PROJECT, NAME, with PATH and OPTIONS, its input left open.
It says NAME, and goes on until root makes /tmp/NAME-go there."
  (let* ((default-directory project)
         (process-environment (cons (concat "AGENT_WORKSPACE_AGENT=" name)
                                    (agent-workspace-remote-test-environment path)))
         (err (make-temp-file "err"))
         (process (make-process
                   :name "agent-workspace-remote" :buffer (generate-new-buffer " *agent*")
                   :connection-type 'pipe :noquery t :sentinel #'ignore
                   :command `("sh" "-c" "exec \"$@\" 2>\"$0\"" ,err ,agent-workspace-remote-test-command
                              "agent" ,@(or options '("--on" "heavy")) "--"
                              "sh" "-c" "echo \"$0\"; until [ -e \"/tmp/$0-go\" ]; do sleep 0.1; done" ,name))))
    (process-put process 'err err)
    process))

(defun agent-workspace-remote-test-shared--go (machine &rest names)
  "Let the jobs and agents NAMES on MACHINE end."
  (dolist (name names)
    (agent-workspace-remote-test-shared--root machine "touch \"/tmp/$1-go\"" name)))

(defun agent-workspace-remote-test-shared--says (process why)
  "Wait until PROCESS said WHY, a regexp, on stderr."
  (agent-workspace-remote-test-wait
   (lambda () (string-match-p why (agent-workspace-remote-test-command-err process)))
   (format "It didn't say %s: %s" why (agent-workspace-remote-test-command-err process))))

(defun agent-workspace-remote-test-shared--ends (process status)
  "PROCESS ends with STATUS; what it said on stderr."
  (let ((end (agent-workspace-remote-test-command-end process)))
    (should (equal (list status (plist-get end :err)) (list (plist-get end :status) (plist-get end :err))))
    (plist-get end :err)))

(defun agent-workspace-remote-test-shared--watched (machine project)
  "What watch says once of MACHINE's account, in PROJECT: ((KEY . TEXT)...)."
  (let ((run (agent-workspace-remote-test-shared--command machine project "watch" "--machine" "buildbox")))
    (should (equal (list 0 "") (list (plist-get run :status) (plist-get run :err))))
    (delq nil (mapcar (lambda (line) (when (string-match "\\`[^ ]+ \\([a-z]+\\) ?\\(.*\\)\\'" line)
                                       (cons (match-string 1 line) (match-string 2 line))))
                      (split-string (plist-get run :out) "\n" t)))))

(provide 'agent-workspace-remote-test-shared)
;;; agent-workspace-remote-test-shared.el ends here
