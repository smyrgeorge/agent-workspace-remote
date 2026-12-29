;;; agent-workspace-remote-run-tests.el --- Tests for Agent workspace remote: agent-workspace-remote run  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote run: the files it sends (git's, and those of
;; --send), the command's output and exit status, and its own failures.  On a
;; container that stands in for the machine: agent-workspace-remote-test-machine.el.
;; Which machine it runs on: agent-workspace-remote-request-tests.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)

;; ====== THE FILES ======

(ert-deftest agent-workspace-remote-run/sends-the-files-git-lists ()
  "The copy has the tracked files and the new ones, as they are now.
Not .git, nor what git ignores (.gitignore, .git/info/exclude); a tracked
file that .gitignore matches is there."
  (let ((dir (agent-workspace-remote-test-run--repository
              "project" ".gitignore" "*.log\n" "kept.log" "kept" "a.txt" "committed" "sub/b.txt" "b")))
    (agent-workspace-remote-test-run--write
     dir "a.txt" "changed" "new.txt" "new" "ignored.log" "x" "private" "x" ".git/info/exclude" "private\n")
    (should (equal (agent-workspace-remote-test-run--files dir)
                   '("./.gitignore" "./a.txt" "./kept.log" "./new.txt" "./sub/b.txt")))
    (should (equal (agent-workspace-remote-test-run--there dir nil "cat" "a.txt") "changed"))))

(ert-deftest agent-workspace-remote-run/deleted-here-gone-there ()
  "A file deleted here is gone from the copy after the next run.
Staged or not, its empty folder too; what a build made there stays."
  (let ((dir (agent-workspace-remote-test-run--repository
              "project" "a" "a" "sub/b" "b" "sub/deep/c" "c" "made/d" "d")))
    (agent-workspace-remote-test-run--there dir nil "touch" "made/output")
    (delete-file (expand-file-name "sub/b" dir))
    (delete-file (expand-file-name "made/d" dir))
    (agent-workspace-remote-test-run--git dir "rm" "--quiet" "sub/deep/c")
    (should (equal (agent-workspace-remote-test-run--files dir) '("./a" "./made/output")))
    (should (equal (agent-workspace-remote-test-run--there dir nil "ls") "a\nmade\n"))))

(ert-deftest agent-workspace-remote-run/changed-within-the-second ()
  "A file changed since the last run is sent, its size and its time the same.
As one written twice within a second: one git lists, one that --send
names, and one that a link there leads to."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "/sent/\n" "a" "before" "real" "before"))
         (names '("a" "sent/b" "real")))
    (cl-flet ((there () (agent-workspace-remote-test-run--there dir '("--send" "sent") "cat" "a" "sent/b" "sent/link")))
      (agent-workspace-remote-test-run--write dir "sent/b" "before")
      (make-symbolic-link "../real" (expand-file-name "sent/link" dir))
      (dolist (name names) (set-file-times (expand-file-name name dir) 1700000000))
      (should (equal "beforebeforebefore" (there)))
      (dolist (name names)
        (agent-workspace-remote-test-run--write dir name " after")
        (set-file-times (expand-file-name name dir) 1700000000))
      (should (equal " after after after" (there))))))

(ert-deftest agent-workspace-remote-run/links-stay-links ()
  "A link that git lists stays one, where it leads nowhere too."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a")))
    (make-symbolic-link "a" (expand-file-name "to-a" dir))
    (make-directory (expand-file-name "sub" dir))
    (make-symbolic-link "no such 'file'" (expand-file-name "sub/nowhere" dir))
    (dotimes (_ 2)
      (should (equal (agent-workspace-remote-test-run--there
                      dir nil "sh" "-c" "readlink to-a; readlink sub/nowhere")
                     "a\nno such 'file'\n")))
    (delete-file (expand-file-name "sub/nowhere" dir))
    (should (equal (agent-workspace-remote-test-run--files dir) '("./a" "./to-a")))))

(ert-deftest agent-workspace-remote-run/a-file-for-a-folder ()
  "A file takes the place of a folder, one a build filled too, and back."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" "a/b" "b"))
         (a (expand-file-name "a" dir)))
    (agent-workspace-remote-test-run--there dir nil "touch" "a/output")
    (delete-directory a t)
    (agent-workspace-remote-test-run--write dir "a" "a file")
    (should (equal (agent-workspace-remote-test-run--there dir nil "cat" "a") "a file"))
    (delete-file a)
    (agent-workspace-remote-test-run--write dir "a/b" "b again")
    (should (equal (agent-workspace-remote-test-run--there dir nil "cat" "a/b") "b again"))))

(ert-deftest agent-workspace-remote-run/a-submodules-files ()
  "A submodule's files are sent, and not its .git."
  (let ((module (agent-workspace-remote-test-run--repository "module" "m" "m"))
        (dir (agent-workspace-remote-test-run--repository "project" "a" "a")))
    (agent-workspace-remote-test-run--git dir "submodule" "--quiet" "add" module "module")
    (should (equal (agent-workspace-remote-test-run--files dir) '("./.gitmodules" "./a" "./module/m")))))

(ert-deftest agent-workspace-remote-run/sends-an-ignored-path ()
  "--send sends an ignored folder, its links as real files.
Of a checkout that a link leads to, only the files git lists there: what
it ignores isn't sent through a link of its own either, which is said."
  (let* ((library (agent-workspace-remote-test-run--repository
                   "library" ".gitignore" "/private/\n" "lib.el" "lib" "sub/more.el" "more"))
         (dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "/.deps/\n*.log\n" "a" "a"))
         (deps (expand-file-name ".deps/" dir)))
    (agent-workspace-remote-test-run--write library "private/notes" "secret" "new.el" "new")
    (make-symbolic-link "lib.el" (expand-file-name "same.el" library))
    (make-symbolic-link ".." (expand-file-name "sub/loop" library))
    (agent-workspace-remote-test-run--write dir ".deps/plain" "plain" ".deps/.hidden/x" "x" "other.log" "x")
    (make-symbolic-link library (expand-file-name "library" deps))
    (make-symbolic-link (expand-file-name "lib.el" library) (expand-file-name "one.el" deps))
    (make-symbolic-link "." (expand-file-name "loop" deps))
    (let ((files '("./.deps/.hidden/x" "./.deps/library/.gitignore" "./.deps/library/lib.el"
                   "./.deps/library/new.el" "./.deps/library/same.el" "./.deps/library/sub/more.el"
                   "./.deps/one.el" "./.deps/plain" "./.gitignore" "./a")))
      (should (equal (agent-workspace-remote-test-run--files dir "--send" ".deps/") files))
      (should (equal (agent-workspace-remote-test-run--there
                      dir '("--send" ".deps") "find" ".deps" "-type" "l")
                     ""))
      ;; Without it, they're gone again.
      (should (equal (agent-workspace-remote-test-run--files dir) '("./.gitignore" "./a"))))
    (make-symbolic-link "private/notes" (expand-file-name "to-private" library))
    (let* ((machine (agent-workspace-remote-test-machine))
           (run (agent-workspace-remote-test-run--call
                 machine dir "--on" "heavy" "--send" ".deps" "--" "find" ".deps" "-name" "*private*")))
      (should (equal (plist-get run :out) ""))
      (should (string-match-p "not sent, \\.deps/library/to-private: .*private/notes, which git ignores there"
                              (plist-get run :err))))))

(ert-deftest agent-workspace-remote-run/a-clone-in-an-ignored-path ()
  "Of a clone in what --send names, only the files git lists there.
Links beside it that lead to what it ignores send none of that either;
one that leads to another file of the ignored path sends it."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "/.deps/\n" "a" "a"))
         (deps (expand-file-name ".deps/" dir))
         (machine (agent-workspace-remote-test-machine)))
    (make-directory deps)
    (rename-file (directory-file-name
                  (agent-workspace-remote-test-run--repository "clone" ".gitignore" "private\n" "c" "c"))
                 (expand-file-name "clone" deps))
    (agent-workspace-remote-test-run--write deps "clone/private/key" "secret" "folder/f" "f")
    (make-symbolic-link "clone/private" (expand-file-name "to-folder" deps))
    (make-symbolic-link "clone/private/key" (expand-file-name "to-file" deps))
    (make-symbolic-link "folder" (expand-file-name "same" deps))
    (let ((run (agent-workspace-remote-test-run--call
                machine dir "--on" "heavy" "--send" ".deps" "--" "find" ".deps" "-type" "f")))
      (should (equal (sort (split-string (plist-get run :out) "\n" t) #'string<)
                     '(".deps/clone/.gitignore" ".deps/clone/c" ".deps/folder/f" ".deps/same/f")))
      (dolist (name '("to-folder" "to-file"))
        (should (string-match-p (concat "not sent, \\.deps/" name ": ") (plist-get run :err)))))))

(ert-deftest agent-workspace-remote-run/sends-a-link-named ()
  "--send names a link itself: a file, an ignored folder, a checkout."
  (let ((main (agent-workspace-remote-test-run--repository "main" ".gitignore" "/deps/\n.env\n" "m" "m"))
        (dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "deps\n.env\nmain\n")))
    (agent-workspace-remote-test-run--write main "deps/d" "d" ".env" "env")
    (dolist (name '("deps" ".env"))
      (make-symbolic-link (expand-file-name name main) (expand-file-name name dir)))
    (make-symbolic-link main (expand-file-name "main" dir))
    (should (equal (agent-workspace-remote-test-run--files dir "--send" "deps" "--send=.env" "--send" "main")
                   '("./.env" "./.gitignore" "./deps/d" "./main/.gitignore" "./main/m")))))

(ert-deftest agent-workspace-remote-run/sends-what-the-project-names ()
  "The ignored paths of `send' in crew.json are sent, --send's beside them.
Nothing else that's ignored; one that isn't there is said."
  (let* ((project (agent-workspace-remote-test-project
                   (json-serialize
                    '(:version 2 :agents []
                      :settings (:remote (:machines (:buildbox (:host "buildbox" :labels ["heavy"]))
                                          :send [".deps" "./no such/"]))))))
         (machine (agent-workspace-remote-test-machine)))
    (agent-workspace-remote-test-trust project "buildbox")
    (agent-workspace-remote-test-run--write
     project ".gitignore" "/.deps/\n*.log\n.env\n" ".deps/lib" "lib" "one.log" "1" "two.log" "2" ".env" "secret")
    (pcase-dolist (`(,options . ,files)
                   '((nil "./.agent-workspace/crew.json" "./.deps/lib" "./.gitignore")
                     (("--send" "one.log")
                      "./.agent-workspace/crew.json" "./.deps/lib" "./.gitignore" "./one.log")))
      (let ((run (apply #'agent-workspace-remote-test-command-on machine project "run" "--on" "heavy"
                        (append options '("--" "find" "." "!" "-type" "d")))))
        (should (equal (plist-get run :status) 0))
        (should (equal (sort (split-string (plist-get run :out) "\n" t) #'string<) files))
        (should (string-match-p "\\`agent-workspace-remote: not sent, no such: the project's crew\\.json names it.*\n\\'"
                                (plist-get run :err)))))))

(ert-deftest agent-workspace-remote-run/a-wrong-send ()
  "A wrong `send' in crew.json ends a run with 125, no machine needed."
  (let ((project (agent-workspace-remote-test-buildbox-project)))
    (pcase-dolist (`(,send . ,why)
                   '(("\".deps\"" . "send isn't a list of paths") ("[1]" . "send isn't a list of paths")
                     ("[\"\"]" . "send isn't a list of paths") ("[\"a\\nb\"]" . "send isn't a list of paths")
                     ("[\"../x\"]" . "crew.json's send: \\.\\./x: name a file or a folder in")
                     ("[\".git\"]" . "crew.json's send: \\.git: a \\.git is never sent")))
      (agent-workspace-remote-test-list
       project (format "{\"version\": 2, \"agents\": [], \"settings\": {\"remote\": {\"send\": %s, \"machines\": {\"buildbox\": {\"host\": \"buildbox\", \"labels\": [\"heavy\"]}}}}}" send))
      (agent-workspace-remote-test-ends
       (agent-workspace-remote-test-command nil project "run" "--on" "heavy" "--" "true") 125 why))))

;; Run without a machine: they end before one is needed.
(ert-deftest agent-workspace-remote-run/a-git-dir-named-by-a-link ()
  "--send names a link to a .git, or what's in it through one: refused."
  (let ((library (agent-workspace-remote-test-run--repository "library" "a" "a"))
        (dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "to-*\n")))
    (make-symbolic-link (expand-file-name ".git" library) (expand-file-name "to-git" dir))
    (make-symbolic-link (expand-file-name ".git/config" library) (expand-file-name "to-config" dir))
    (dolist (name '("to-git" "to-git/config" "to-git/refs" "to-config"))
      (let ((run (agent-workspace-remote-test-run--call nil dir "--on" "heavy" "--send" name "--" "true")))
        (should (equal (list name 125) (list name (plist-get run :status))))
        (should (string-match-p (concat "--send " name ": it leads to .*, and a \\.git is never sent")
                                (plist-get run :err)))))))

(ert-deftest agent-workspace-remote-run/a-folder-that-cant-be-read ()
  "A folder that can't be read or entered ends it with 125, and is named.
In what --send names, behind a link there, in a checkout there, and among
the files git lists, which takes the tracked ones for deleted."
  (skip-unless (not (zerop (user-uid))))
  (let ((library (agent-workspace-remote-test-run--repository "library" "shut/a" "a"))
        (dir (agent-workspace-remote-test-run--repository
              "project" ".gitignore" "/deps/\n/links/\n" "tracked/a" "a"))
        (outside (make-temp-file (expand-file-name "outside-" agent-workspace-remote-test-tmp) t)))
    (agent-workspace-remote-test-run--write dir "deps/shut/a" "a" "links/plain" "x" "new/a" "a")
    (make-symbolic-link library (expand-file-name "links/library" dir))
    (make-symbolic-link outside (expand-file-name "links/folder" dir))
    (pcase-dolist (`(,folder ,name . ,options)
                   `((,(expand-file-name "deps/shut" dir) "deps/shut" "--send" "deps")
                     (,(expand-file-name "deps/shut" dir) "deps/shut" "--send" "deps/shut")
                     (,outside "links/folder" "--send" "links")
                     (,(expand-file-name "shut" library) "shut/" "--send" "links/library")
                     (,(expand-file-name "tracked" dir) "tracked/")
                     (,(expand-file-name "new" dir) "new/")))
      (dolist (mode '(#o000 #o400 #o100))
        (set-file-modes folder mode)
        (let ((run (unwind-protect
                       (apply #'agent-workspace-remote-test-run--call nil dir
                              "--on" "heavy" (append options '("--" "true")))
                     (set-file-modes folder #o700))))
          (should (equal (list name mode 125) (list name mode (plist-get run :status))))
          (should (string-match-p "can't be read" (plist-get run :err)))
          (should (string-match-p (regexp-quote name) (plist-get run :err))))))))

(ert-deftest agent-workspace-remote-run/names-like-numbers ()
  "--send of a folder 1 leaves a tracked file 1.0 in the copy."
  (let ((dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "/1/\n" "1.0" "a" "01" "b")))
    (agent-workspace-remote-test-run--write dir "1/x" "x")
    (should (equal (agent-workspace-remote-test-run--files dir "--send" "1")
                   '("./.gitignore" "./01" "./1.0" "./1/x")))))

(ert-deftest agent-workspace-remote-run/spaces-and-quotes ()
  "Folders, files and arguments with spaces, quotes and more go as they are."
  (let* ((names '("it's \"a\" file" "$HOME `x` \\ *" "#hash" ";semi" "-dash" "αβγ"))
         (dir (apply #'agent-workspace-remote-test-run--repository "my \"pro\" ject's"
                     ".gitignore" "/its deps/\n" (cl-loop for name in names append (list name name))))
         (args '("a b" "it's" "\"$HOME\"" "" "two\nlines" "*" "\\" "-x" "αβγ")))
    (agent-workspace-remote-test-run--write dir "its deps/it's one" "x")
    (should (equal (agent-workspace-remote-test-run--files dir "--send" "its deps")
                   (sort (append '("./.gitignore" "./its deps/it's one")
                                 (mapcar (lambda (name) (concat "./" name)) names))
                         #'string<)))
    (delete-file (expand-file-name (car names) dir))
    (delete-file (expand-file-name (cadr names) dir))
    (should (equal (agent-workspace-remote-test-run--files dir) '("./#hash" "./-dash" "./.gitignore" "./;semi" "./αβγ")))
    (should (equal (apply #'agent-workspace-remote-test-run--there dir nil "printf" "<%s>\n" args)
                   (mapconcat (lambda (arg) (format "<%s>\n" arg)) args "")))))

(ert-deftest agent-workspace-remote-run/another-folder ()
  "--folder sends that folder, a part of a checkout too."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a" "sub/b" "b")))
    (should (equal (agent-workspace-remote-test-run--files
                    temporary-file-directory "--folder" (expand-file-name "sub" dir))
                   '("./b")))))

;; ====== THE COMMAND ======

(ert-deftest agent-workspace-remote-run/output-and-status ()
  "The command's output, its errors apart, and its exit status as it is.
255 too, which ssh also ends with, and 125, this command's own."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
        (machine (agent-workspace-remote-test-machine)))
    (dolist (status '(0 1 7 125 255))
      (should (equal (agent-workspace-remote-test-run--call
                      machine dir "--on" "heavy" "--"
                      "sh" "-c" (format "echo out; echo err >&2; exit %d" status))
                     (list :status status :out "out\n" :err "err\n"))))
    ;; No such command: the shell's own status for it.
    (should (equal (plist-get (agent-workspace-remote-test-run--call
                               machine dir "--on" "heavy" "--" "no-such-command")
                              :status)
                   127))))

(ert-deftest agent-workspace-remote-run/variables ()
  "A variable that --env names is the command's too, its value as it is.
One that isn't set isn't there, nor one not named."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
        (value "a b'c\"d $(touch /tmp/ran) `id` \\ $HOME;=\n*")
        ;; host: a name that the command's own variables have too.
        (process-environment (append '("AWR_EMPTY=" "AWR_OTHER=x" "host=mine" "LC_ALL=C.UTF-8") process-environment)))
    (setenv "AWR_VALUE" value)
    (setenv "AWR_UNSET" nil)
    (should (equal (agent-workspace-remote-test-run--there
                    dir '("--env" "AWR_VALUE" "--env=AWR_EMPTY" "--env" "AWR_UNSET" "--env" "host" "--env" "LC_ALL")
                    "sh" "-c" "printf '%s|' \"$host\" \"$LC_ALL\" \"$AWR_VALUE\" \"${AWR_EMPTY-none}\" \"${AWR_UNSET-none}\" \"${AWR_OTHER-none}\"")
                   (concat "mine|C.UTF-8|" value "||none|none|")))
    ;; Without one: a command with a "=" is still the command.
    (should (equal (plist-get (agent-workspace-remote-test-run--call
                               (agent-workspace-remote-test-machine) dir
                               "--on" "heavy" "--env" "AWR_EMPTY" "--" "no=command")
                              :status)
                   127))))

(ert-deftest agent-workspace-remote-run/a-line-for-bash ()
  "--bash has bash run its one argument there, with its status."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (run (agent-workspace-remote-test-run--call
               (agent-workspace-remote-test-machine) dir "--on" "heavy" "--bash" "--"
               "x=(1 2); echo \"${#x[@]} $(cat a)\" | tr a b; exit 3")))
    (should (equal run '(:status 3 :out "2 b\n" :err "")))))

(ert-deftest agent-workspace-remote-run/no-bash-there ()
  "Without bash on the machine, --bash ends with 125 and says so."
  (agent-workspace-remote-test-with-machine machine
    (agent-workspace-remote-test-machine-exec machine "rm" "/bin/bash")
    (let ((run (agent-workspace-remote-test-run--call
                machine (agent-workspace-remote-test-run--repository "project" "a" "a")
                "--on" "heavy" "--bash" "--" "echo ran")))
      (should (equal (list (plist-get run :status) (plist-get run :out)) '(125 "")))
      (should (string-match-p "no bash there" (plist-get run :err))))))

;; ====== ITS OWN FAILURES ======

(defun agent-workspace-remote-test-run--fails (machine dir why)
  "A run on MACHINE of DIR ends with 125, saying WHY, a regexp.
Its command runs neither there nor here."
  (let* ((ran (expand-file-name "ran" dir))
         (run (agent-workspace-remote-test-run--call
               machine dir "--on" "heavy" "--" "sh" "-c" "echo ran; touch \"$1\"" "sh" ran)))
    (should (equal (plist-get run :status) 125))
    (should (equal (plist-get run :out) ""))
    (should (string-match-p why (plist-get run :err)))
    (should-not (file-exists-p ran))))

(ert-deftest agent-workspace-remote-run/a-machine-not-reached ()
  "With the machine stopped, it ends with 125 and names it."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
        (machine (agent-workspace-remote-test-machine-start)))
    (unwind-protect
        (progn
          (should (equal (plist-get (agent-workspace-remote-test-run--call
                                     machine dir "--on" "heavy" "--" "cat" "a")
                                    :out)
                         "a"))
          (agent-workspace-remote-test-machine-stop machine)
          (agent-workspace-remote-test-run--fails machine dir "buildbox can't be reached"))
      (agent-workspace-remote-test-machine-remove machine))))

(ert-deftest agent-workspace-remote-run/files-not-sent ()
  "A sync that fails ends with 125, and the command doesn't run."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (machine (agent-workspace-remote-test-machine))
         (copy (string-trim (agent-workspace-remote-test-run--there dir nil "pwd"))))
    (agent-workspace-remote-test-run--write dir "b" "b")
    ;; Root's, not read-only: GNU rsync makes a folder of its own user's
    ;; writable, and sends the files (macOS's fails).  Its group's too: with a
    ;; umask of 002 here, the folder is its group's to write there.
    (agent-workspace-remote-test-machine-exec machine "chown" "root:root" copy)
    (unwind-protect
        (agent-workspace-remote-test-run--fails machine dir "buildbox: the files couldn't be sent")
      (agent-workspace-remote-test-machine-exec machine "chown" "builder:builder" copy))))

(ert-deftest agent-workspace-remote-run/a-file-not-deleted ()
  "A file deleted here that can't be deleted there ends it with 125.
Each time, until it can be: the copy still has it."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a" "s/deep/q" "q"))
        (machine (agent-workspace-remote-test-machine))
        (copy nil))
    (setq copy (string-trim (agent-workspace-remote-test-run--there dir nil "pwd")))
    (delete-directory (expand-file-name "s" dir) t)
    ;; s/deep not writable, then s not entered: no test sees the file there.
    (pcase-dolist (`(,folder . ,mode) '(("s/deep" . "500") ("s" . "000")))
      (let ((there (concat copy "/" folder)))
        (cl-flet ((chmod (mode)
                    (agent-workspace-remote-test-machine-call
                     (expand-file-name "bin/ssh" (plist-get machine :dir)) "buildbox" "chmod" mode there)))
          (chmod mode)
          (dotimes (_ 2)
            (agent-workspace-remote-test-run--fails
             machine dir "buildbox: s/deep/q, no longer sent, can't be deleted from ~/\\.cache/"))
          (chmod "700"))))
    (should (equal (agent-workspace-remote-test-run--files dir) '("./a")))))

(ert-deftest agent-workspace-remote-run/a-folder-not-ours ()
  "A folder in the copy's place without its marker isn't touched."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a")))
    (agent-workspace-remote-test-run--there dir nil "rm" "../made-by-agent-workspace-remote")
    (agent-workspace-remote-test-run--fails
     (agent-workspace-remote-test-machine) dir "buildbox: ~/\\.cache/.* is there and not ours")))

(ert-deftest agent-workspace-remote-run/a-wrong-use ()
  "A wrong use ends with 125, saying what's wrong, and connects to nothing."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a")))
    (pcase-dolist (`(,why . ,args)
                   '(("on which machine" "--" "true")
                     ("which command" "--on" "heavy")
                     ("which command" "--on" "heavy" "--")
                     ("give it a value" "--on")
                     ("a variable's name" "--on" "heavy" "--env" "A=b" "--" "true")
                     ("a variable's name" "--on" "heavy" "--env" "1A" "--" "true")
                     ("one argument, the line" "--on" "heavy" "--bash" "--" "echo" "a")
                     ("unknown argument \"--no\"" "--no" "heavy")
                     ("unknown argument \"--host\"" "--host" "buildbox" "--" "true")
                     ("a label is of letters" "--on" "-oProxyCommand=x" "--" "true")
                     ("a label is of letters" "--on" "a b" "--" "true")
                     ("--project nowhere: no such folder" "--on" "heavy" "--project" "nowhere" "--" "true")
                     ("no such folder" "--on" "heavy" "--folder" "nowhere" "--" "true")
                     ("isn't in a git checkout" "--on" "heavy" "--folder" "/" "--" "true")
                     ("no such file or folder" "--on" "heavy" "--send" "nowhere" "--" "true")
                     ("\\.git is never sent" "--on" "heavy" "--send" ".git" "--" "true")
                     ("by its path from there" "--on" "heavy" "--send" "." "--" "true")
                     ("by its path from there" "--on" "heavy" "--send" "/etc" "--" "true")
                     ("by its path from there" "--on" "heavy" "--send" "a/../../x" "--" "true")))
      (let ((run (apply #'agent-workspace-remote-test-run--call nil dir args)))
        (should (equal (cons args 125) (cons args (plist-get run :status))))
        (should (string-match-p why (plist-get run :err)))))
    (write-region "x" nil (expand-file-name "two\nlines" dir) nil 'silent)
    (let ((run (agent-workspace-remote-test-run--call nil dir "--on" "heavy" "--" "true")))
      (should (equal (plist-get run :status) 125))
      (should (string-match-p "a file's name has a newline" (plist-get run :err))))))

;; ====== THE TESTS' MACHINE ======

(ert-deftest agent-workspace-remote-run/a-machine-leaves-nothing ()
  "A machine removed leaves no container, key or SSH configuration.
Its `ssh' reads no file of the user's ~/.ssh, and its port is this
computer's alone."
  (let* ((machine (agent-workspace-remote-test-machine-start))
         (dir (plist-get machine :dir))
         (id (plist-get machine :id)))
    (unwind-protect
        (let ((config (agent-workspace-remote-test-machine-call
                       (expand-file-name "bin/ssh" dir) "-G" "buildbox")))
          (should (string-prefix-p "127.0.0.1:" (agent-workspace-remote-test-machine-docker "port" id "22")))
          (dolist (key '("identityfile" "userknownhostsfile"))
            (should (equal (cl-loop for line in (split-string config "\n")
                                    when (string-prefix-p (concat key " ") line)
                                    collect (string-prefix-p dir (string-trim (substring line (length key))
                                                                              "[ \"]+")))
                           '(t)))))
      (agent-workspace-remote-test-machine-remove machine))
    (should-not (file-exists-p dir))
    (should-not (memq machine agent-workspace-remote-test-machine--all))
    (should (equal (agent-workspace-remote-test-machine-docker
                    "ps" "--all" "--quiet" "--no-trunc" "--filter" (concat "id=" id))
                   ""))))

(provide 'agent-workspace-remote-run-tests)
;;; agent-workspace-remote-run-tests.el ends here
