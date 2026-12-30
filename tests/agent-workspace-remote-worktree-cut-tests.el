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
(require 'agent-workspace-remote-work)

;; The command's process is known by its lock in the worktree's git folder.
;; What runs in the background reads the input by 3: `<&0' there is /dev/null
;; for dash, Ubuntu's sh.
(defconst agent-workspace-remote-worktree-cut-tests--program
  "#!/bin/sh
cd_to=%s name=%s real=%s
if [ -s \"$cd_to/what\" ] && printf '%%s ' \"$name\" \"$@\" | tr '\\n' ' ' | grep -Eq -f \"$cd_to/what\"; then
  count=$(($(cat \"$cd_to/count\") + 1))
  echo $count >\"$cd_to/count\"
  if [ $count -eq \"$(cat \"$cd_to/at\")\" ]; then
    : >\"$cd_to/what\"
    if [ -s \"$cd_to/during\" ]; then exec 3<&0; \"$real\" \"$@\" <&3 3<&- & sleep 0.2; fi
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

;; ====== ONE OF ANOTHER REPOSITORY, IN THE MIDDLE OF A TURN ======

(defun agent-workspace-remote-worktree-cut-tests--other (function)
  "Call FUNCTION with what works on an agent's worktree of another repository.
Its folder, and functions: one that runs the command for it with ARGS, one
that cuts a send of it off at a call, and one that runs a script in it there."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n"))
         (programs (agent-workspace-remote-worktree-cut-tests--programs machine dir))
         (call (lambda (&rest args)
                 (apply #'agent-workspace-remote-test-worktree--call machine dir (append args '("--other"))))))
    (funcall function dir call
             (lambda (what &optional at during)
               (agent-workspace-remote-worktree-cut-tests--cut programs dir what (or at 1) during "send" "--other" "--machine" "buildbox"))
             (lambda (script)
               ;; Other tests' worktrees are there too, of the same name.
               (agent-workspace-remote-test-run--on-machine
                machine (concat "at=$(grep -lxF -e \"$1\" .cache/agent-workspace-remote/clones/*/worktrees/*/folder) &&"
                                " cd \"${at%/folder}/files\" && " script)
                (directory-file-name (file-truename dir))))
             (lambda ()
               (let ((run (funcall call "send" "--machine" "buildbox" "--bring")))
                 ;; Whatever it says: that's for the caller.
                 (agent-workspace-remote-test-ends run 0 "")
                 (string-match "\\`buildbox:\\(.+\\)\n\\'" (plist-get run :out))
                 (agent-workspace-remote-test-worktree--same machine dir (match-string 1 (plist-get run :out)))
                 (plist-get run :err))))))

(ert-deftest agent-workspace-remote-worktree-cut/another-repository ()
  "A send of it cut off: nothing there is to come back, and it's sent again.
Work done there all the same is refused, and kept there by the next send."
  (agent-workspace-remote-worktree-cut-tests--other
   (lambda (dir call cut there send)
     (dolist (first '(t nil))
       (unless first
         (agent-workspace-remote-test-ends (funcall call "bring") 0))
       (agent-workspace-remote-test-run--write dir "one" (format "here %s\n" first) "two" (format "two %s\n" first))
       (funcall cut "^rsync .*--force")
       (dolist (args '(("bring") ("bring") ("bring" "--if-any")))
         (agent-workspace-remote-test-ends (apply call args) 0))
       ;; Known again: `bring --if-any' doesn't look, as a send comes after it.
       (should (equal (agent-workspace-remote--work-left-in dir) "buildbox"))
       (agent-workspace-remote-test-ends (funcall call "bring") 0)
       (should-not (agent-workspace-remote--work-left-in dir))
       (should (equal (funcall send) ""))
       ;; Work in what's half there.
       (agent-workspace-remote-test-ends (funcall call "bring") 0)
       (agent-workspace-remote-test-run--write dir "one" (format "again %s\n" first))
       (funcall cut "^rsync .*--force")
       (funcall there "echo built >built; git add built; git commit -qm Built; echo mine >two; echo new >new")
       (dolist (_ '(1 2))
         (agent-workspace-remote-test-ends
          (funcall call "bring") 1
          "the last send of .* was cut off, and work was done there since, .*:\n  new\n  two\n  (the commit: [0-9a-f]+)\n")
         (should (equal (agent-workspace-remote--work-left-in dir) "buildbox")))
       (agent-workspace-remote-test-ends (funcall call "bring" "--if-any") 0)
       (should (equal (agent-workspace-remote--work-left-in dir) "buildbox"))
       (let ((said (funcall send)))
         (should (string-match "kept there in the commit \\([0-9a-f]+\\)$" said))
         (should (equal (funcall there (format "c=%s; git show $c:built $c:two $c:new; git log -1 --format=%%s $c^" (match-string 1 said)))
                        "built\nmine\nnew\nBuilt")))
       (funcall there "echo there >>one")
       (agent-workspace-remote-test-ends (funcall call "bring") 0)
       (should-not (agent-workspace-remote--work-left-in dir))
       (funcall send)))))

(ert-deftest agent-workspace-remote-worktree-cut/another-repository-ended ()
  "A send of it cut off once the machine had it all, before it could say so.
Nothing there is taken for work; and work done there after it comes back.
Its first send, and one after a bring."
  (agent-workspace-remote-worktree-cut-tests--other
   (lambda (dir call cut there send)
     (dolist (time '("first" "later"))
       (dolist (args '(("bring" "--if-any") ("bring")))
         (agent-workspace-remote-test-run--write dir "one" (format "%s %s\n" time args))
         (funcall cut "^ssh .*aw-remote-sync" 3 t)
         (dotimes (_ 2)
           (agent-workspace-remote-test-ends (apply call args) 0))
         (should-not (agent-workspace-remote--work-left-in dir)))
       ;; With work there.
       (agent-workspace-remote-test-run--write dir "one" (concat time " again\n"))
       (funcall cut "^ssh .*aw-remote-sync" 3 t)
       (funcall there (format "echo %s >built; git add built; git commit -qm Built; echo more >>one" time))
       ;; Changed here too: it says so, and it's known that the work is there.
       (agent-workspace-remote-test-run--write dir "mine" "mine\n")
       (agent-workspace-remote-test-ends (funcall call "bring" "--agent") 1 ":\n  mine\n")
       (should (equal (agent-workspace-remote--work-left-in dir) "buildbox"))
       (delete-file (expand-file-name "mine" dir))
       (agent-workspace-remote-test-ends (funcall call "bring") 0)
       (should-not (agent-workspace-remote--work-left-in dir))
       (should (equal (agent-workspace-remote-test-machine-call "sh" "-c" "cd \"$1\" && git log -1 --format=%s && cat built one" "sh" dir)
                      (format "Built\n%s\n%s again\nmore" time time)))
       (should (equal (funcall send) ""))
       (agent-workspace-remote-test-ends (funcall call "bring") 0)))))

(ert-deftest agent-workspace-remote-worktree-cut/another-repository-given-up ()
  "Work in what's half there is given up as any is."
  (agent-workspace-remote-worktree-cut-tests--other
   (lambda (dir call cut there send)
     (agent-workspace-remote-test-run--write dir "one" "here\n")
     (funcall cut "^rsync .*--force")
     (funcall there "echo new >new")
     (agent-workspace-remote-test-ends (funcall call "bring") 1 "\n  new\n")
     (agent-workspace-remote-test-ends (funcall call "give-up") 0 "given up: what buildbox has of ")
     (should-not (agent-workspace-remote--work-left-in dir))
     (agent-workspace-remote-test-ends (funcall call "bring") 0)
     (should (equal (funcall send) "")))))

(ert-deftest agent-workspace-remote-worktree-cut/another-repository-gone ()
  "One that's half there and gone here: what was in it is kept there, and named."
  (agent-workspace-remote-worktree-cut-tests--other
   (lambda (dir _call cut there _send)
     (agent-workspace-remote-test-run--write dir "one" "here\n")
     (funcall cut "^rsync .*--force")
     (funcall there "echo built >built; git add built; git commit -qm Built; echo new >new")
     (let ((machine (agent-workspace-remote-test-machine))
           (real (directory-file-name (file-truename dir)))
           (at (string-trim (funcall there "pwd"))))
       (delete-directory dir t)
       (let* ((run (agent-workspace-remote-test-worktree--call
                    machine (agent-workspace-remote-test-worktree--new "a" "a\n") "send" "--machine" "buildbox"))
              (said (plist-get run :err)))
         (agent-workspace-remote-test-ends run 0 "removed the copy of ")
         (should (string-match (concat "the last send of " (regexp-quote real)
                                       " was cut off\\. .* kept there in the commit \\([0-9a-f]+\\)$")
                               said))
         (let ((commit (match-string 1 said)))
           (should (equal (agent-workspace-remote-test-run--on-machine
                           machine (concat "[ ! -e \"$1\" ] && cd \"${1%/worktrees/*}/git\" && git gc -q --prune=now &&"
                                           " git show \"$2:built\" \"$2:new\"")
                           at commit)
                          "built\nnew"))))))))

(ert-deftest agent-workspace-remote-worktree-cut/another-repository-first ()
  "Its first send cut off: work in what's there isn't passed over."
  (dolist (cut-at '("^rsync .*--force" "^mv .*/next .*/now"))
    (agent-workspace-remote-worktree-cut-tests--other
     (lambda (dir call cut there send)
       (agent-workspace-remote-test-run--write dir "one" "here\n")
       (funcall cut cut-at)
       (when (string-prefix-p "^mv" cut-at)
         ;; Before it's whole: so it's as never noted.
         (agent-workspace-remote-test-machine-call
          "sh" "-c" "cd \"$1\" && rm -rf \"$(git rev-parse --absolute-git-dir)/agent-workspace-remote/next\"" "sh" dir))
       (if (string-prefix-p "^mv" cut-at)
           ;; All of it was there: what's done on top comes back.
           (progn (funcall there "echo new >new")
                  (agent-workspace-remote-test-ends (funcall call "bring") 0)
                  (should (file-exists-p (expand-file-name "new" dir)))
                  (should (equal (funcall send) "")))
         (agent-workspace-remote-test-ends (funcall call "bring") 0)
         (funcall there "echo new >new")
         (agent-workspace-remote-test-ends (funcall call "bring") 1 "\n  new\n")
         (should (equal (agent-workspace-remote--work-left-in dir) "buildbox"))
         (should (string-search "kept there in the commit" (funcall send))))))))

;; ====== WHAT ISN'T THE SYNC'S ======

(ert-deftest agent-workspace-remote-worktree-cut/not-over-ignored ()
  "What stays out of a bring stays out of the one after it was cut off.
Whether .env there is committed, or deleted since; killed as the files here
change, and once they have.  A file made here meanwhile isn't written over."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" ".gitignore" "/.env*\n"))
         (programs (agent-workspace-remote-worktree-cut-tests--programs machine dir))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (cl-flet ((there (script) (agent-workspace-remote-test-worktree--there machine folder script))
              (text (file) (with-temp-buffer (insert-file-contents (expand-file-name file dir)) (buffer-string))))
      (agent-workspace-remote-test-run--write dir ".env" "secret")
      (there "echo theirs >.env; echo theirs >.env2; ln -s /etc/passwd out; git add -f .env .env2 out; git commit -q -m Env; echo x >>a")
      (agent-workspace-remote-worktree-cut-tests--cut programs dir "^mv .*/got/" 1 nil "bring")
      (agent-workspace-remote-test-run--write dir ".env2" "mine")
      (agent-workspace-remote-worktree-cut-tests--cut programs dir "^rm -rf .*/next" 1 nil "bring")
      (agent-workspace-remote-test-worktree--bring machine dir "not brought back, \\.env: a file of that name is here")
      (should (equal '("secret" "mine" "a\nx\n") (mapcar #'text '(".env" ".env2" "a"))))
      (should-not (file-symlink-p (expand-file-name "out" dir)))
      (agent-workspace-remote-test-worktree--send machine dir)
      (there "echo again >.env; git commit -q -a -m Again; echo y >>a")
      (agent-workspace-remote-worktree-cut-tests--cut programs dir "^mv .*/got/" 1 nil "bring")
      (there "git rm -q .env; git commit -q -m Gone")
      (agent-workspace-remote-test-worktree--bring machine dir)
      (should (equal "secret" (text ".env"))))))

(ert-deftest agent-workspace-remote-worktree-cut/a-link-replaced ()
  "A bring killed as it replaces a link here passes when run again.
A link to a file, and one to a folder, by a link and by a file."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" "b" "b\n" "folder/x" "x\n"))
         (programs (agent-workspace-remote-worktree-cut-tests--programs machine dir)))
    (agent-workspace-remote-test-machine-call
     "sh" "-c" "cd \"$1\" && ln -s a l && ln -s folder k && git add l k && git commit -q -m Links" "sh" dir)
    (let ((folder (agent-workspace-remote-test-worktree--send machine dir)))
      (pcase-dolist (`(,script . ,what) '(("ln -sf b l" . "^mv .*/got/l") ("rm k; echo file >k" . "^mv .*/got/k")))
        (agent-workspace-remote-test-worktree--there machine folder script)
        (agent-workspace-remote-worktree-cut-tests--cut programs dir what 1 nil "bring")
        (agent-workspace-remote-test-worktree--bring machine dir)
        (agent-workspace-remote-test-worktree--same machine dir folder)
        (agent-workspace-remote-test-worktree--send machine dir))
      (should (equal '("x") (directory-files (expand-file-name "folder" dir) nil "\\`[^.]"))))))

(ert-deftest agent-workspace-remote-worktree-cut/changed-during-a-bring ()
  "An edit, or a commit, made here while the files come is kept: refused."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" "b" "b\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (bin (file-name-as-directory (make-temp-file (expand-file-name "bin-" agent-workspace-remote-test-tmp) t)))
         (path (concat bin path-separator (agent-workspace-remote-test-machine-path machine))))
    (agent-workspace-remote-test-worktree--there machine folder "echo there >>a; git commit -q -a -m There; echo more >>a")
    (pcase-dolist (`(,change ,undo ,says)
                   '(("echo mine >a" "git checkout -q a" "^  a$")
                     ("echo mine >b; git commit -q -a -m Mine" "git reset -q --hard HEAD~1" "^  (the commit: ")))
      (write-region (format "#!/bin/sh\n(cd %s && %s) >/dev/null\nexec %s \"$@\"\n"
                            (shell-quote-argument dir) change (shell-quote-argument (executable-find "rsync")))
                    nil (concat bin "rsync") nil 'silent)
      (set-file-modes (concat bin "rsync") #o755)
      (let ((run (agent-workspace-remote-test-command path dir "bring" "--project" (agent-workspace-remote-test-run--project))))
        (agent-workspace-remote-test-ends run 1 says)
        (should (string-match-p "nothing was changed\\." (plist-get run :err))))
      (should (equal (if (string-search ">a" change) "mine" "a")
                     (agent-workspace-remote-test-machine-call "cat" (expand-file-name "a" dir))))
      (agent-workspace-remote-test-machine-call "sh" "-c" (concat "cd \"$1\" && " undo) "sh" dir))
    (agent-workspace-remote-test-worktree--bring machine dir)
    (agent-workspace-remote-test-worktree--same machine dir folder)))

(provide 'agent-workspace-remote-worktree-cut-tests)
;;; agent-workspace-remote-worktree-cut-tests.el ends here
