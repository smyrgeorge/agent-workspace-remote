;;; agent-workspace-remote-get-tests.el --- Tests for Agent workspace remote: the files brought back  -*- lexical-binding: t; -*-

;;; Commentary:

;; run --get: files and folders of the copy brought back, whatever the
;; command ended with, and nothing written out of the folder, whatever
;; the job left there.  On a container: agent-workspace-remote-test-machine.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)

(defun agent-workspace-remote-test-get--run (dir paths script)
  "Run SCRIPT by sh on DIR's copy on the shared machine, then get PATHS."
  (apply #'agent-workspace-remote-test-run--call (agent-workspace-remote-test-machine) dir "--on" "heavy"
         (append (cl-loop for path in paths append (list "--get" path)) (list "--" "sh" "-c" script))))

(defun agent-workspace-remote-test-get--text (dir file)
  "The text of FILE in DIR, nil if it isn't there."
  (let ((file (expand-file-name file dir)))
    (and (file-exists-p file) (with-temp-buffer (insert-file-contents file) (buffer-string)))))

(ert-deftest agent-workspace-remote-get/after-a-pass-and-a-failure ()
  "A file and a folder come back, and the command's status stays.
What's in the folder here already stays too; a missing one is said."
  (dolist (status '(0 3 255))
    (let* ((dir (agent-workspace-remote-test-run--repository "project" "a" "a" "out/mine" "mine" "out/old" "old"))
           (run (agent-workspace-remote-test-get--run
                 dir '("report.txt" "./out/" "none")
                 (format "echo said; echo r >report.txt; mkdir -p out/sub; echo new >out/old; echo x >out/sub/x; chmod +x out/sub/x; echo no >other; exit %d"
                         status))))
      (agent-workspace-remote-test-ends run status "\\`agent-workspace-remote: buildbox: not brought back, none: it isn't there\n\\'")
      (should (equal (plist-get run :out) "said\n"))
      (should (equal (mapcar (lambda (file) (agent-workspace-remote-test-get--text dir file))
                             '("report.txt" "out/old" "out/sub/x" "out/mine" "other" "a"))
                     '("r\n" "new\n" "x\n" "mine" nil "a")))
      (should (file-executable-p (expand-file-name "out/sub/x" dir))))))

(ert-deftest agent-workspace-remote-get/any-name ()
  "Names with spaces, quotes and more come back as they are."
  (let ((dir (agent-workspace-remote-test-run--repository "it's a \"project\"" "a" "a"))
        (names '("#hash" ";semi" "-dash" "it's \"one\"" "$HOME *" "αβγ" "sub dir/x y")))
    (agent-workspace-remote-test-ends
     (agent-workspace-remote-test-get--run
      dir names (concat "mkdir 'sub dir'; "
                        (mapconcat (lambda (name) (format "echo got >./%s" (shell-quote-argument name))) names "; ")))
     0)
    (dolist (name names)
      (should (equal (cons name (agent-workspace-remote-test-get--text dir name)) (cons name "got\n"))))))

(ert-deftest agent-workspace-remote-get/a-path-out-of-the-folder ()
  "--get of a path that isn't in the folder, or of a .git: 125, nothing run."
  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a")))
    (dolist (path '("../x" "/etc/passwd" "a/../../x" "." ".." "./" ".git" ".git/hooks" "sub/.GIT/config" "a\nb"))
      (let ((run (agent-workspace-remote-test-run--call nil dir "--on" "heavy" "--get" path "--" "true")))
        (should (equal (list path 125) (list path (plist-get run :status))))
        (should (string-match-p "by its path from there\\|is never brought back\\|a name with a newline"
                                (plist-get run :err)))))))

(ert-deftest agent-workspace-remote-get/links-made-there ()
  "Links that a job left: those that lead out of the folder stay there.
Neither what they lead to on the machine, nor a .git, comes back."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (run (agent-workspace-remote-test-get--run
               dir '("away/hostname" "top" "out")
               (concat "ln -s /etc away; ln -s ../x top; mkdir -p out/deep out/lib/.git out/.Git; cd out; echo f >f;"
                       " echo x >lib/.git/config; echo x >.Git/config; echo l >lib/l;"
                       " ln -s f same; ln -s ../../a deep/up; ln -s .. deep/parent;"
                       " ln -s /etc/hostname absolute; ln -s ../../x over; ln -s deep/parent/../../x trick;"
                       " ln -s ../../../x deep/over"))))
    (should (equal (plist-get run :status) 0))
    (dolist (name '("top" "out/absolute" "out/over" "out/trick" "out/deep/over"))
      (should (string-match-p (format "not brought back, %s: a link that leads out of the folder$" name) (plist-get run :err)))
      (should-not (file-symlink-p (expand-file-name name dir))))
    (should (string-match-p "not brought back, away/hostname: it's behind a link there$" (plist-get run :err)))
    (should-not (file-symlink-p (expand-file-name "away" dir)))
    (should-not (file-exists-p (expand-file-name "away" dir)))
    (dolist (name '("out/lib/.git" "out/.Git"))
      (should (string-match-p (format "not brought back, %s: a \\.git never is$" (regexp-quote name)) (plist-get run :err)))
      (should-not (file-exists-p (expand-file-name name dir))))
    (should (equal (agent-workspace-remote-test-get--text dir "out/lib/l") "l\n"))
    (should (equal (mapcar (lambda (name) (file-symlink-p (expand-file-name name dir)))
                           '("out/same" "out/deep/up" "out/deep/parent"))
                   '("f" "../../a" "..")))))

(ert-deftest agent-workspace-remote-get/links-here ()
  "A folder here that's a link isn't written through, at any depth.
A file that's one is replaced, what it leads to as it was."
  (let ((dir (agent-workspace-remote-test-run--repository "project" ".gitignore" "/out\n/deep/\n"))
        (outside (file-name-as-directory
                  (make-temp-file (expand-file-name "outside-" agent-workspace-remote-test-tmp) t))))
    (agent-workspace-remote-test-run--write outside "f" "mine")
    (agent-workspace-remote-test-run--write dir "deep/kept" "kept")
    (make-symbolic-link outside (expand-file-name "out" dir))
    (make-symbolic-link outside (expand-file-name "deep/out" dir))
    (make-symbolic-link (expand-file-name "f" outside) (expand-file-name "deep/f" dir))
    (let ((run (agent-workspace-remote-test-get--run
                dir '("out/f" "deep") "mkdir -p out deep/out; for f in out/f out/new deep/f deep/out/f; do echo theirs >$f; done")))
      (should (equal (plist-get run :status) 0))
      (dolist (name '("out" "deep/out"))
        (should (string-match-p (format "not brought back, %s: it's a link here" name) (plist-get run :err)))
        (should (file-symlink-p (expand-file-name name dir)))))
    (should (equal (directory-files outside nil "\\`[^.]") '("f")))
    (should (equal (agent-workspace-remote-test-get--text outside "f") "mine"))
    (should (equal (agent-workspace-remote-test-get--text dir "deep/f") "theirs\n"))
    (should-not (file-symlink-p (expand-file-name "deep/f" dir)))))

(ert-deftest agent-workspace-remote-get/a-file-for-a-folder ()
  "A folder here isn't replaced by a file from there, nor a file by a folder."
  (let* ((dir (agent-workspace-remote-test-run--repository "project" "a/x" "x" "b" "b"))
         (run (agent-workspace-remote-test-get--run dir '("a" "b") "rm -r a b; echo a >a; mkdir b; echo y >b/y")))
    (agent-workspace-remote-test-ends run 0 "not brought back, a: it's a folder here, and none there\n")
    (should (string-match-p "not brought back, b: it's a folder there, and a file here\n" (plist-get run :err)))
    (should (equal (agent-workspace-remote-test-get--text dir "a/x") "x"))
    (should (equal (agent-workspace-remote-test-get--text dir "b") "b"))))

(ert-deftest agent-workspace-remote-get/not-all-of-it ()
  "A file that can't be read there: 125 if the command passed, and said.
The command's own status if it failed; the others come back."
  (pcase-dolist (`(,status . ,ends) '((0 . 125) (3 . 3)))
    (let* ((dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
           (run (agent-workspace-remote-test-get--run
                 dir '("out") (format "mkdir out; echo x >out/x; echo y >out/y; chmod 000 out/y; exit %d" status))))
      (agent-workspace-remote-test-ends
       run ends (format "buildbox: the files couldn't all be brought back; the command's exit status: %d" status))
      (should (equal (agent-workspace-remote-test-get--text dir "out/x") "x\n"))
      (should-not (file-exists-p (expand-file-name "out/y" dir))))))

(provide 'agent-workspace-remote-get-tests)
;;; agent-workspace-remote-get-tests.el ends here
