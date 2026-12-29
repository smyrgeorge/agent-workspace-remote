;;; agent-workspace-remote-worktree-cut-tests.el --- Tests for Agent workspace remote: a sync cut off halfway  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote send and bring killed at each of their steps: the
;; side that had the files is as it was, and the next one does it all.  On a
;; container: agent-workspace-remote-test-machine.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-worktree)

;; The command's process is known by its lock in the worktree's git folder.
(defconst agent-workspace-remote-worktree-cut-tests--program
  "#!/bin/sh
cd_to=%s name=%s real=%s
if [ -s \"$cd_to/what\" ] && printf '%%s ' \"$name\" \"$@\" | tr '\\n' ' ' | grep -Eq -f \"$cd_to/what\"; then
  count=$(($(cat \"$cd_to/count\") + 1))
  echo $count >\"$cd_to/count\"
  if [ $count -eq \"$(cat \"$cd_to/at\")\" ]; then
    : >\"$cd_to/what\"
    if [ -s \"$cd_to/during\" ]; then \"$real\" \"$@\" <&0 & sleep 0.2; fi
    kill -KILL \"$(cat \"$(cat \"$cd_to/lock\")\")\"
    exit 1
  fi
fi
exec \"$real\" \"$@\"
"
  "A program that kills the command once it's called as the file `what' says.")

(defun agent-workspace-remote-worktree-cut-tests--programs (machine dir)
  "A folder of programs that cut a sync of DIR off, and MACHINE's `ssh'."
  (let ((folder (file-name-as-directory (make-temp-file (expand-file-name "cut-" agent-workspace-remote-test-tmp) t))))
    (write-region (concat (agent-workspace-remote-test-machine-call "git" "-C" dir "rev-parse" "--absolute-git-dir")
                          "/agent-workspace-remote/lock/pid")
                  nil (expand-file-name "lock" folder) nil 'silent)
    (dolist (name '("ssh" "git" "rsync" "mv" "rm"))
      (let ((file (expand-file-name name folder)))
        (write-region (format agent-workspace-remote-worktree-cut-tests--program (shell-quote-argument folder) name
                              (shell-quote-argument (if (equal name "ssh")
                                                        (expand-file-name "bin/ssh" (plist-get machine :dir))
                                                      (executable-find name))))
                      nil file nil 'silent)
        (set-file-modes file #o755)))
    folder))

(defun agent-workspace-remote-worktree-cut-tests--cut (programs dir what at during &rest args)
  "Run the command in DIR with ARGS, killed at its call number AT of WHAT.
WHAT: a regexp of a program and its arguments; DURING: once that one runs.
PROGRAMS: `agent-workspace-remote-worktree-cut-tests--programs'."
  (pcase-dolist (`(,file . ,text) `(("what" . ,what) ("count" . "0") ("at" . ,(number-to-string at)) ("during" . ,(if during "1" ""))))
    (write-region text nil (expand-file-name file programs) nil 'silent))
  (let ((run (apply #'agent-workspace-remote-test-command (concat programs path-separator (getenv "PATH")) dir
                    (append args (list "--project" (agent-workspace-remote-test-run--project))))))
    (should (equal (list what at during 9 "") (list what at during (plist-get run :status) (plist-get run :out))))))

(defun agent-workspace-remote-worktree-cut-tests--work (time)
  "A script of an agent's TIMEth turn: commits and changes of each kind."
  (format (concat "echo %1$d >>changed && git add -A && git commit -q -m Turn%1$d && echo %1$d >>changed && git rm -q -r --ignore-unmatch old;"
                  " mkdir -p old new; echo %1$d >old/committed%1$d; git add old; git commit -q -m Old%1$d;"
                  " rm -f new/*; echo %1$d >new/one%1$d; echo %1$d >new/two%1$d; ln -sf ../changed new/link%1$d; echo %1$d >staged; git add staged")
          time))

(defun agent-workspace-remote-worktree-cut-tests--sent (cuts)
  "A send cut off at each of CUTS loses nothing, and passes when run again."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "changed" "one\n"))
         (programs (agent-workspace-remote-worktree-cut-tests--programs machine dir))
         (time 0))
    (pcase-dolist (`(,what ,at ,during) cuts)
      (agent-workspace-remote-test-machine-call
       "sh" "-c" (concat "cd \"$1\" && { " (agent-workspace-remote-worktree-cut-tests--work (cl-incf time)) "; }") "sh" dir)
      (let ((here (agent-workspace-remote-test-worktree--here dir)))
        (agent-workspace-remote-worktree-cut-tests--cut programs dir what at during "send" "--on" "heavy")
        (should (equal here (agent-workspace-remote-test-worktree--here dir)))
        (let ((folder (agent-workspace-remote-test-worktree--send machine dir)))
          (should (equal here (agent-workspace-remote-test-worktree--same machine dir folder))))))))

(defun agent-workspace-remote-worktree-cut-tests--brought (cuts)
  "Work brought back, cut off at each of CUTS: it's still there, and it all comes.
The agent goes on there after the cut."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "changed" "one\n"))
         (programs (agent-workspace-remote-worktree-cut-tests--programs machine dir))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (time 0))
    (pcase-dolist (`(,what ,at ,during) cuts)
      (agent-workspace-remote-test-worktree--there
       machine folder (agent-workspace-remote-worktree-cut-tests--work (cl-incf time)))
      (let ((there (agent-workspace-remote-test-worktree--there machine folder agent-workspace-remote-test-worktree--state)))
        (agent-workspace-remote-worktree-cut-tests--cut programs dir what at during "bring")
        (should (equal there (agent-workspace-remote-test-worktree--there
                              machine folder agent-workspace-remote-test-worktree--state)))
        (agent-workspace-remote-test-worktree--there machine folder "date >>changed; rm new/one*; echo later >new/later")
        (agent-workspace-remote-test-worktree--bring machine dir)
        (agent-workspace-remote-test-worktree--same machine dir folder)))
    (agent-workspace-remote-test-worktree--send machine dir)
    (agent-workspace-remote-test-worktree--same machine dir folder)))

(ert-deftest agent-workspace-remote-worktree-cut/sent-before-the-files ()
  "A send killed as it looks at the machine, and as the commits go."
  (agent-workspace-remote-worktree-cut-tests--sent
   '(("^ssh .*aw-remote-sync" 1 nil) ("^ssh .*aw-remote-sync" 1 t) ("^git .* push " 1 nil) ("^git .* push " 1 t))))

(ert-deftest agent-workspace-remote-worktree-cut/sent-as-the-files-go ()
  "A send killed as the worktree there changes, and as it's said to be whole."
  (agent-workspace-remote-worktree-cut-tests--sent
   '(("^ssh .*aw-remote-sync" 2 t) ("^rsync .*--force" 1 nil) ("^rsync .*--force" 1 t)
     ("^ssh .*aw-remote-sync" 3 nil) ("^ssh .*aw-remote-sync" 3 t) ("^mv .*/next .*/now" 1 nil))))

(ert-deftest agent-workspace-remote-worktree-cut/brought-before-the-files ()
  "Work brought back, killed before anything here changes."
  (agent-workspace-remote-worktree-cut-tests--brought
   '(("^ssh .*aw-remote-sync" 1 t) ("^git .* fetch " 1 nil) ("^git .* fetch " 1 t) ("^rsync " 1 nil) ("^rsync " 1 t))))

(ert-deftest agent-workspace-remote-worktree-cut/brought-as-the-files-change ()
  "Work brought back, killed as the files here change, and once they have."
  (agent-workspace-remote-worktree-cut-tests--brought
   '(("^mv .*/got/" 1 nil) ("^mv .*/got/" 3 nil) ("^rm -f .*/old/" 1 nil) ("^git .* update-ref .* HEAD" 1 nil)
     ("^git .*maintenance.* read-tree " 1 nil) ("^mv .*/next .*/now" 1 nil) ("^ssh .*aw-remote-sync" 2 nil))))

(ert-deftest agent-workspace-remote-worktree-cut/sent-while-half-is-here ()
  "Work half brought back isn't sent over the rest of it."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "changed" "one\n"))
         (programs (agent-workspace-remote-worktree-cut-tests--programs machine dir))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--there machine folder (agent-workspace-remote-worktree-cut-tests--work 1))
    (agent-workspace-remote-worktree-cut-tests--cut programs dir "^mv .*/got/" 2 nil "bring")
    (agent-workspace-remote-test-worktree--refused machine dir "send" "bringing back the files of .* from buildbox was cut off")
    ;; What's changed here since, by hand, still isn't written over.
    (agent-workspace-remote-test-run--write dir "changed" "mine\n")
    (agent-workspace-remote-test-worktree--refused machine dir "bring" "^  changed$")
    (agent-workspace-remote-test-run--git dir "checkout" "--quiet" "--" "changed")
    (agent-workspace-remote-test-worktree--bring machine dir)
    (agent-workspace-remote-test-worktree--same machine dir folder)))

(provide 'agent-workspace-remote-worktree-cut-tests)
;;; agent-workspace-remote-worktree-cut-tests.el ends here
