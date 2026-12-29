;;; agent-workspace-remote-test-jobs.el --- Jobs for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the tests of a job that's cut off or stopped share: a machine whose
;; network is cut, a job of several processes, and which of them are left.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)

(defun agent-workspace-remote-test-jobs--quick (machine)
  "MACHINE with an `ssh' that sees a lost connection in 3 seconds, not 45."
  (let* ((dir (make-temp-file (expand-file-name "quick-" agent-workspace-remote-test-tmp) t))
         (ssh (expand-file-name "bin/ssh" dir)))
    (make-directory (file-name-directory ssh))
    (with-temp-file ssh
      (insert "#!/bin/sh\nexec " (shell-quote-argument (expand-file-name "bin/ssh" (plist-get machine :dir)))
              " -o ServerAliveInterval=1 -o ServerAliveCountMax=3 \"$@\"\n"))
    (set-file-modes ssh #o755)
    (plist-put (copy-sequence machine) :dir dir)))

(defun agent-workspace-remote-test-jobs--network (machine state)
  "Set the network of MACHINE to STATE, \"up\" or \"down\".
Its own link, not Docker's network, which the other tests' machines have too."
  (agent-workspace-remote-test-machine-docker
   "exec" "--privileged" (plist-get machine :id) "ip" "link" "set" "eth0" state))

(defun agent-workspace-remote-test-jobs--left (machine mark)
  "The processes on MACHINE that have MARK in their arguments, a line each."
  (string-join (seq-filter (lambda (line) (and (string-match-p (regexp-quote mark) line)
                                               (not (string-prefix-p "Z" line))))
                           (split-string (agent-workspace-remote-test-machine-exec machine "ps" "-A" "-o" "stat,args")
                                         "\n" t))
               "\n"))

(defun agent-workspace-remote-test-jobs--none-left (machine mark)
  "Wait until no process on MACHINE has MARK in its arguments."
  (agent-workspace-remote-test-wait
   (lambda () (equal "" (agent-workspace-remote-test-jobs--left machine mark)))
   (format "Left on the machine: %s" (agent-workspace-remote-test-jobs--left machine mark))))

(defun agent-workspace-remote-test-jobs--family (seconds)
  "A script that says \"started\" and goes on for SECONDS, with others.
A child, one that no TERM ends, one in a group of its own, and a daemon,
which nothing shows as its own any more."
  (format (concat "sleep %1$d & (trap '' TERM; while :; do sleep %1$d; done) & setsid sleep %1$d &"
                  " (setsid sh -c 'sleep %1$d & sleep %1$d' >/dev/null 2>&1 &);"
                  " sleep 1; echo started; sleep %1$d; echo not stopped")
          seconds))

(defun agent-workspace-remote-test-jobs--lines (text prefix)
  "The lines of TEXT that start with PREFIX."
  (seq-filter (lambda (line) (string-prefix-p prefix line)) (split-string text "\n" t)))

(provide 'agent-workspace-remote-test-jobs)
;;; agent-workspace-remote-test-jobs.el ends here
