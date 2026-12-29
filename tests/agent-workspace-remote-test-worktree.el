;;; agent-workspace-remote-test-worktree.el --- Worktrees for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the tests of bin/agent-workspace-remote send and bring share: a
;; project with a worktree on a branch of its own, sent to the tests' machine
;; and brought back, what an agent does there, and how both sides are.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)

(defun agent-workspace-remote-test-worktree--add (repository branch)
  "A new worktree of REPOSITORY on the new BRANCH, in a folder of its own."
  (let ((dir (expand-file-name branch (make-temp-file (expand-file-name "worktree-" agent-workspace-remote-test-tmp) t))))
    (agent-workspace-remote-test-run--git repository "worktree" "add" "--quiet" "-b" branch dir)
    (file-name-as-directory dir)))

(defun agent-workspace-remote-test-worktree--new (&rest files)
  "A worktree on the branch agent, of a new project on main with FILES committed."
  (let ((repository (apply #'agent-workspace-remote-test-run--repository "app" files)))
    (agent-workspace-remote-test-run--git repository "branch" "-M" "main")
    (agent-workspace-remote-test-run--git repository "config" "user.name" "Somebody")
    (agent-workspace-remote-test-run--git repository "config" "user.email" "somebody@example.com")
    (agent-workspace-remote-test-worktree--add repository "agent")))

(defun agent-workspace-remote-test-worktree--call (machine dir operation &rest args)
  "Run OPERATION, send or bring, in DIR with ARGS, MACHINE's `ssh' in PATH."
  (apply #'agent-workspace-remote-test-command (agent-workspace-remote-test-machine-path machine) dir
         operation "--project" (agent-workspace-remote-test-run--project) args))

(defun agent-workspace-remote-test-worktree--send (machine dir &rest args)
  "Send DIR to MACHINE with ARGS: the folder it's in there.  It must pass."
  (let ((run (apply #'agent-workspace-remote-test-worktree--call machine dir "send" "--on" "heavy" args)))
    (agent-workspace-remote-test-ends run 0)
    (should (string-match "\\`buildbox:\\(/home/builder/\\.cache/.+\\)\n\\'" (plist-get run :out)))
    (match-string 1 (plist-get run :out))))

(defun agent-workspace-remote-test-worktree--bring (machine dir &optional says)
  "Bring back to DIR what changed on MACHINE; it passes, and says SAYS, a regexp."
  (let ((run (agent-workspace-remote-test-worktree--call machine dir "bring")))
    (agent-workspace-remote-test-ends run 0 says)
    (should (equal (plist-get run :out) ""))))

(defun agent-workspace-remote-test-worktree--refused (machine dir operation &rest says)
  "OPERATION of DIR on MACHINE is refused, with 1, and says each of SAYS, a regexp."
  (let ((run (apply #'agent-workspace-remote-test-worktree--call machine dir operation
                    (and (equal operation "send") '("--on" "heavy")))))
    (should (equal (list 1 "") (list (plist-get run :status) (plist-get run :out))))
    (dolist (text (cons "nothing was changed\\." says))
      (should (string-match-p text (plist-get run :err))))))

(defun agent-workspace-remote-test-worktree--there (machine folder script)
  "The output of SCRIPT run by sh in FOLDER on MACHINE, as an agent would."
  (agent-workspace-remote-test-run--on-machine machine (concat "cd \"$1\" || exit 1\n" script) folder))

(defconst agent-workspace-remote-test-worktree--state
  (concat "git status --short --branch --untracked-files=all; git log --format='%H %an %s'; git diff HEAD;"
          " git rev-parse main; git ls-files -s; git ls-files -z --others --exclude-standard | tr '\\0' '\\n' |"
          " while IFS= read -r f; do if [ -L \"$f\" ]; then readlink \"$f\"; else ls -l \"$f\" | cut -c 1-4; cat \"$f\"; fi; done")
  "A script that says all that a sync is to have the same on both sides.")

(defun agent-workspace-remote-test-worktree--here (dir)
  "The state of DIR, as `agent-workspace-remote-test-worktree--state' says it."
  (agent-workspace-remote-test-machine-call "sh" "-c" (concat "cd \"$1\" || exit 1\n" agent-workspace-remote-test-worktree--state)
                                            "sh" dir))

(defun agent-workspace-remote-test-worktree--same (machine dir folder)
  "DIR and FOLDER on MACHINE are the same for git; its state."
  (let ((here (agent-workspace-remote-test-worktree--here dir)))
    (should (equal here (agent-workspace-remote-test-worktree--there
                         machine folder agent-workspace-remote-test-worktree--state)))
    here))

(defconst agent-workspace-remote-test-worktree--files
  '("changed" "one\n" "gone" "gone\n" "moved" "a file that moves, long enough to be known again\n" "run.sh" "echo hi\n"
    "kind" "a file\n" "folder/x" "x\n" "folder/y" "y\n" ".gitignore" "*.log\n/build/\n")
  "Files that `agent-workspace-remote-test-worktree--work' changes.")

(defconst agent-workspace-remote-test-worktree--work
  (concat "echo two >>changed && git add changed && git commit -q -m Second && echo three >>changed &&"
          " rm gone && git mv moved 'moved to' && chmod +x run.sh && rm kind && mkdir kind && echo in >kind/in &&"
          " rm -r folder && echo file >folder && mkdir -p new/deep && echo new >'new/deep/it'\"'\"'s \"new\"' &&"
          " echo '#' >'#hash' && ln -s ../changed new/link && ln -s nowhere dangling &&"
          " echo staged >staged && git add staged && echo more >>staged && echo secret >a.log && mkdir build && echo b >build/b")
  "A script of all that a worktree can have: a commit, changes staged and not.
New files, a deletion, a move, an executable bit, links, a file that becomes a
folder and a folder that becomes a file, and files that git ignores.")

(provide 'agent-workspace-remote-test-worktree)
;;; agent-workspace-remote-test-worktree.el ends here
