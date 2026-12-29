;;; agent-workspace-remote-copies-tests.el --- Tests for Agent workspace remote: the copies on a machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; A copy for each folder, one job at a time in it, a dead job's place taken,
;; the copies of folders that are gone removed and nothing else, and
;; `machines --copies'.  On a container: agent-workspace-remote-test-machine.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)

(defun agent-workspace-remote-test-copies--of (dir)
  "The folder of DIR's copy on the shared machine, once a job ran there."
  (directory-file-name
   (file-name-directory (string-trim (agent-workspace-remote-test-run--there dir nil "pwd")))))

(defun agent-workspace-remote-test-copies--there-p (machine file)
  "Non-nil if FILE is on MACHINE."
  (equal "yes" (agent-workspace-remote-test-run--on-machine
                machine "if [ -e \"$1\" ] || [ -L \"$1\" ]; then echo yes; fi" file)))

(defun agent-workspace-remote-test-copies--ticket (machine copy &optional old)
  "A job on MACHINE that has COPY, its connection open for a minute.
With OLD, it hasn't been heard of for long."
  (agent-workspace-remote-test-run--on-machine
   machine
   (concat "echo 'the other job' >\"$1/jobs/1.ABCDEFGHIJ\""
           (and old " && touch -t 202001010000 \"$1/jobs/1.ABCDEFGHIJ\""))
   copy)
  (agent-workspace-remote-test-machine-docker
   "exec" "--detach" "--user" "builder" (plist-get machine :id)
   "sh" "-c" "sleep 60; :" "aw-remote-lock-ABCDEFGHIJ"))

;; ====== ONE JOB AT A TIME ======

(ert-deftest agent-workspace-remote-copies/two-folders-at-once ()
  "Two folders have two copies, and their jobs run at the same time.
Each job ends only once the other runs."
  (let* ((machine (agent-workspace-remote-test-machine))
         (script "touch \"$HOME/$1\"; until [ -e \"$HOME/$2\" ]; do sleep 0.1; done; pwd; cat name")
         (runs (mapcar (lambda (names)
                         (agent-workspace-remote-test-run--start
                          machine (agent-workspace-remote-test-run--repository "project" "name" (car names))
                          "--" "sh" "-c" script "sh" (car names) (cadr names)))
                       '(("meet-one" "meet-two") ("meet-two" "meet-one"))))
         (ends (mapcar #'agent-workspace-remote-test-command-end runs)))
    (dolist (end ends) (agent-workspace-remote-test-ends end 0))
    (should (string-suffix-p "\nmeet-one" (plist-get (car ends) :out)))
    (should (string-suffix-p "\nmeet-two" (plist-get (cadr ends) :out)))
    (should-not (equal (car (split-string (plist-get (car ends) :out) "\n"))
                       (car (split-string (plist-get (cadr ends) :out) "\n"))))))

(ert-deftest agent-workspace-remote-copies/one-folder-one-job ()
  "A second job of a folder waits for the first, saying for what.
It has the files as they are once it has the copy."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "before"))
         (first (agent-workspace-remote-test-run--start
                 machine dir "--" "sh" "-c"
                 "echo started; until [ -e \"$HOME/one-go\" ]; do sleep 0.1; done; cat a >made")))
    (agent-workspace-remote-test-run--says first "started")
    (let ((second (agent-workspace-remote-test-run--start machine dir "--" "cat" "made" "a" "new")))
      (agent-workspace-remote-test-wait
       (lambda () (string-match-p "buildbox: waiting for another job of this folder to end: sh -c echo started.* (from 20[-0-9]+ [0-9:]+)$"
                                  (agent-workspace-remote-test-command-err second)))
       "The second didn't say what it waits for")
      (agent-workspace-remote-test-run--write dir "a" " after" "new" " new")
      (agent-workspace-remote-test-run--on-machine machine "touch one-go")
      (agent-workspace-remote-test-ends (agent-workspace-remote-test-command-end first) 0)
      (let ((end (agent-workspace-remote-test-command-end second)))
        (should (equal (list 0 "before after new") (list (plist-get end :status) (plist-get end :out))))))))

(ert-deftest agent-workspace-remote-copies/several-wait ()
  "Of several jobs of a folder started at once, no two run together."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (runs (cl-loop repeat 4 collect
                        (agent-workspace-remote-test-run--start
                         machine dir "--" "sh" "-c"
                         "mkdir alone || exit 9; sleep 0.5; rmdir alone; echo ran >>all; wc -l <all"))))
    (let ((ends (mapcar #'agent-workspace-remote-test-command-end runs)))
      (should (equal (mapcar (lambda (end) (plist-get end :status)) ends) '(0 0 0 0)))
      (should (equal (sort (mapcar (lambda (end) (string-to-number (plist-get end :out))) ends) #'<)
                     '(1 2 3 4))))))

(ert-deftest agent-workspace-remote-copies/a-killed-jobs-place ()
  "A job killed, here and there, leaves its ticket: the next one takes over."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (run (agent-workspace-remote-test-run--start machine dir "--" "sh" "-c" "pwd; sleep 300")))
    (agent-workspace-remote-test-run--says run "files\n")
    (let ((copy (file-name-directory (with-current-buffer (process-buffer run) (string-trim (buffer-string))))))
      (signal-process run 'KILL)
      (agent-workspace-remote-test-machine-exec machine "pkill" "-9" "-u" "builder")
      (agent-workspace-remote-test-command-end run)
      (should-not (equal "" (agent-workspace-remote-test-run--on-machine machine "ls \"$1/jobs\"" copy)))
      (should (equal (agent-workspace-remote-test-run--there dir nil "cat" "a") "a"))
      (should (equal "" (agent-workspace-remote-test-run--on-machine machine "ls \"$1/jobs\"" copy))))))

(ert-deftest agent-workspace-remote-copies/killed-here-running-there ()
  "A job whose command here was killed has the copy until it ends there."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (run (agent-workspace-remote-test-run--start
               machine dir "--" "sh" "-c"
               "echo started; until [ -e \"$HOME/killed-go\" ]; do sleep 0.1; done; echo done >made")))
    (agent-workspace-remote-test-run--says run "started")
    (signal-process run 'KILL)
    (let ((next (agent-workspace-remote-test-run--start machine dir "--" "cat" "made")))
      (agent-workspace-remote-test-wait
       (lambda () (string-match-p "waiting for another job" (agent-workspace-remote-test-command-err next)))
       "The next one didn't wait")
      ;; One interrupted while it waits ends at once, and keeps no place.
      (let ((interrupted (agent-workspace-remote-test-run--start machine dir "--" "true")))
        (agent-workspace-remote-test-wait
         (lambda () (string-match-p "waiting for another job" (agent-workspace-remote-test-command-err interrupted)))
         "The interrupted one didn't wait")
        (let ((start (float-time)))
          (signal-process interrupted 'TERM)
          (should (equal (plist-get (agent-workspace-remote-test-command-end interrupted) :status) 130))
          (should (< (- (float-time) start) 4))))
      ;; Longer than a connection without its command takes to end.
      (sleep-for 6)
      (should (process-live-p next))
      (agent-workspace-remote-test-run--on-machine machine "touch killed-go")
      (should (equal (plist-get (agent-workspace-remote-test-command-end next) :out) "done\n")))
    (delete-process run)))

(ert-deftest agent-workspace-remote-copies/a-silent-jobs-place ()
  "A job not heard of for minutes, its connection still open there: taken over."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (copy (agent-workspace-remote-test-copies--of dir)))
    (agent-workspace-remote-test-copies--ticket machine copy t)
    (should (equal (agent-workspace-remote-test-run--there dir nil "cat" "a") "a"))
    (should-not (agent-workspace-remote-test-copies--there-p machine (concat copy "/jobs/1.ABCDEFGHIJ")))))

(ert-deftest agent-workspace-remote-copies/taken-over-meanwhile ()
  "A job whose copy was taken over brings nothing back from it: 125."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (run (agent-workspace-remote-test-run--call
               machine dir "--on" "heavy" "--get" "made" "--" "sh" "-c" "echo x >made; rm ../jobs/*")))
    (agent-workspace-remote-test-ends run 125 "another job took over the copy")
    (should-not (file-exists-p (expand-file-name "made" dir)))))

;; ====== REMOVED, OR NOT ======

(ert-deftest agent-workspace-remote-copies/of-a-folder-that-is-gone ()
  "The next job on the machine removes the copy of a folder that's gone.
Not one without the marker, a link to one, another computer's, one whose
name isn't its folder's, or one that a job has."
  (let* ((machine (agent-workspace-remote-test-machine))
         (stays (agent-workspace-remote-test-run--repository "stays" "a" "a"))
         (dirs (cl-loop for name in '("gone" "unmarked" "linked" "elsewhere" "busy")
                        collect (agent-workspace-remote-test-run--repository name "a" "a")))
         (copies (mapcar #'agent-workspace-remote-test-copies--of dirs))
         (root (directory-file-name (file-name-directory (car copies)))))
    (pcase-let ((`(,gone ,unmarked ,linked ,elsewhere ,busy) copies))
      ;; A build's folder that nothing can be deleted from.
      (agent-workspace-remote-test-run--there (car dirs) nil "sh" "-c" "mkdir -p shut/in; touch shut/in/f; chmod 500 shut/in shut")
      (agent-workspace-remote-test-run--on-machine
       machine (concat "rm \"$1/made-by-agent-workspace-remote\" && mv \"$2\" \"$HOME/kept\" && ln -s \"$HOME/kept\" \"$2\" &&"
                       " { echo another; tail -n 1 \"$3/folder\"; } >new && mv new \"$3/folder\" &&"
                       " cp -R \"$3\" \"$4/misnamed\" && cp \"$5/folder\" \"$4/misnamed/folder\"")
       unmarked linked elsewhere root gone)
      (agent-workspace-remote-test-copies--ticket machine busy)
      (dolist (dir dirs) (delete-directory dir t))
      (let ((run (agent-workspace-remote-test-run--call machine stays "--on" "heavy" "--" "cat" "a")))
        (should (equal (list 0 "a") (list (plist-get run :status) (plist-get run :out))))
        (should (equal (plist-get run :err)
                       (format "agent-workspace-remote: buildbox: removed the copy of %s, a folder that is gone\n"
                               (directory-file-name (car dirs))))))
      (should-not (agent-workspace-remote-test-copies--there-p machine gone))
      (should (equal "" (agent-workspace-remote-test-run--on-machine machine "ls -d \"$1\"/.gone-* 2>/dev/null; :" root)))
      (dolist (copy (list unmarked "/home/builder/kept" elsewhere busy (concat root "/misnamed")))
        (should (agent-workspace-remote-test-copies--there-p machine (concat copy "/files/a"))))
      ;; Not left for another test's job to remove, once the minute is over.
      (agent-workspace-remote-test-machine-exec machine "pkill" "-f" "aw-remote-lock-ABCDEFGHIJ")
      (agent-workspace-remote-test-run--on-machine machine "rm -r \"$1\"" busy))))

(ert-deftest agent-workspace-remote-copies/files-behind-a-link ()
  "A copy whose files folder is a link: 125, nothing deleted through it."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a" "b" "b")))
    (agent-workspace-remote-test-run--there
     dir nil "sh" "-c" "mkdir ~/precious && echo mine >~/precious/b && cd .. && rm -r files && ln -s ~/precious files")
    (delete-file (expand-file-name "b" dir))
    (agent-workspace-remote-test-ends
     (agent-workspace-remote-test-run--call machine dir "--on" "heavy" "--" "true") 125 "files is a link")
    (should (equal "mine" (agent-workspace-remote-test-run--on-machine machine "cat precious/*")))))

(ert-deftest agent-workspace-remote-copies/tickets-behind-a-link ()
  "A copy whose tickets' folder is a link: no file it leads to is deleted.
Neither by the folder's next job, which ends with 125, nor once it's gone."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (other (agent-workspace-remote-test-run--repository "other" "a" "a")))
    (agent-workspace-remote-test-run--there
     dir nil "sh" "-c" "mkdir ~/numbered && echo mine >~/numbered/1.txt && cd .. && rm -r jobs && ln -s ~/numbered jobs")
    (agent-workspace-remote-test-ends
     (agent-workspace-remote-test-run--call machine dir "--on" "heavy" "--" "true") 125
     "jobs is a link.*\nagent-workspace-remote: buildbox can't take the files; the command didn't run\n\\'")
    (delete-directory dir t)
    (agent-workspace-remote-test-run--there other nil "true")
    (should (equal "mine" (agent-workspace-remote-test-run--on-machine machine "cat numbered/*")))))

;; ====== A FOLDER WHOSE NAME STARTS WITH A DOT ======

(ert-deftest agent-workspace-remote-copies/of-a-hidden-folder ()
  "The copy of a folder such as ~/.dotfiles is listed, and removed once it's gone."
  (let* ((machine (agent-workspace-remote-test-machine))
         (stays (agent-workspace-remote-test-run--repository "stays" "a" "a"))
         (hidden (agent-workspace-remote-test-run--repository ".dotfiles" "a" "a"))
         (copy (agent-workspace-remote-test-copies--of hidden))
         (listed (agent-workspace-remote-test-command-on
                  machine (agent-workspace-remote-test-run--project) "machines" "--copies")))
    (agent-workspace-remote-test-ends listed 0)
    (should (string-match-p (format " MB  %s$" (regexp-quote (directory-file-name hidden)))
                            (plist-get listed :out)))
    (delete-directory hidden t)
    (agent-workspace-remote-test-ends
     (agent-workspace-remote-test-run--call machine stays "--on" "heavy" "--" "true") 0
     (format "removed the copy of %s, a folder that is gone" (regexp-quote (directory-file-name hidden))))
    (should-not (agent-workspace-remote-test-copies--there-p machine copy))))

(ert-deftest agent-workspace-remote-copies/of-a-folder-named-as-a-removed-copy ()
  "A folder named .gone-x keeps its copy when another folder's job runs.
A copy being removed is named so there."
  (let* ((machine (agent-workspace-remote-test-machine))
         (other (agent-workspace-remote-test-run--repository "other" "a" "a"))
         (copy (agent-workspace-remote-test-copies--of
                (agent-workspace-remote-test-run--repository ".gone-x" "a" "a"))))
    (agent-workspace-remote-test-run--there other nil "true")
    (should (agent-workspace-remote-test-copies--there-p machine (concat copy "/files/a")))))

;; ====== LISTED ======

(ert-deftest agent-workspace-remote-copies/listed ()
  "`machines --copies': each copy's size and folder, those gone said."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project
                    nil :far '(:host "far.invalid") :new '(:host "buildbox" :labels ["new"])))
          (gone (agent-workspace-remote-test-run--repository "gone" "a" "a")))
      (agent-workspace-remote-test-trust project "far")
      (cl-flet ((copies (&rest args)
                  (apply #'agent-workspace-remote-test-command-on machine project "machines" "--copies" args)))
        (let ((run (copies "--on" "heavy")))
          (agent-workspace-remote-test-ends run 0)
          (should (equal (plist-get run :out) "buildbox: no copy\n")))
        (dolist (dir (list project gone))
          (agent-workspace-remote-test-ends
           (agent-workspace-remote-test-command-on
            machine project "run" "--on" "heavy" "--project" project "--folder" dir "--"
            "dd" "if=/dev/zero" "of=made" "bs=1024" "count=3072" "status=none")
           0))
        (delete-directory gone t)
        (let ((run (copies)))
          (agent-workspace-remote-test-ends run 125 "not listed: far, new$")
          (dolist (line (list "^buildbox: 2 copies, 6\\.[0-9] MB$"
                              (format "^ +3\\.[0-9] MB  %s$" (regexp-quote (directory-file-name project)))
                              (format "^ +3\\.[0-9] MB  %s, gone: the next job there removes its copy$"
                                      (regexp-quote (directory-file-name gone)))
                              "^far: can't be reached over SSH$"
                              "^new: not listed, as you don't trust it yet"))
            (should (string-match-p line (plist-get run :out)))))
        (agent-workspace-remote-test-ends (copies "--on" "none") 125 "has the label none")))))

(provide 'agent-workspace-remote-copies-tests)
;;; agent-workspace-remote-copies-tests.el ends here
