;;; agent-workspace-remote-crew-tests.el --- What an agent on a machine may ask for  -*- lexical-binding: t; -*-

;;; Commentary:

;; The filter alone, no machine: what it lets through, and that it refuses
;; the rest.  agent-workspace-remote-asked-tests.el has requests from one.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-parts)
(require 'agent-workspace-remote-crew)
(require 'agent-workspace-remote-work)

(defun agent-workspace-remote-crew-tests--items (args)
  "ARGS as items: a text, or (file . FILE)."
  (mapcar (lambda (arg) (if (stringp arg) (cons 'text arg) arg)) args))

(defun agent-workspace-remote-crew-tests--check (args &optional input folder deny)
  "What the filter says of ARGS, a command and its arguments.
The operation, or why it's refused: (refused . WHY).  INPUT is the text it
reads, FOLDER its worktree and DENY what it's denied, nothing without."
  (let ((file (and input (make-temp-file "input" nil nil input))))
    (condition-case err
        (agent-workspace-remote--crew-check (car args) (agent-workspace-remote-crew-tests--items (cdr args))
                                            file (or folder temporary-file-directory) deny)
      (user-error (cons 'refused (error-message-string err))))))

(defun agent-workspace-remote-crew-tests--refused (why args &rest more)
  "ARGS, with MORE as `agent-workspace-remote-crew-tests--check', are refused.
WHY, a regexp, is in what's said."
  (let ((said (apply #'agent-workspace-remote-crew-tests--check args more)))
    (should (equal (list args 'refused) (list args (car-safe said))))
    (should (string-match-p why (cdr said)))))

(defconst agent-workspace-remote-crew-tests--allowed
  '(("agent-workspace" "finish" "--outcome" "done" "--notes" "It's \"built\"\n\nλ" "--filed=demo-1" "--filed" "demo-2")
    ("agent-workspace" "finish" "demo-1" "--outcome=done" "--notes-file" (file . "/tmp/notes"))
    ("agent-workspace" "finish" "--outcome=done" "--notes-file" "-")
    ("agent-workspace" "finish" "--outcome=done" "--notes=--all of it")
    ("agent-workspace" "take" "demo-1")
    ("agent-workspace" "repository" "lexer")
    ("agent-workspace" "send" "--to" "#builder" "--steer" "Which" "--db" "do you use?")
    ("agent-workspace" "send" "--to=ada" "--" "-x is the option")
    ("agent-workspace" "send" "--to=ada" "-")
    ("agent-workspace" "status")
    ("agent-workspace" "flows" "build")
    ("agent-workspace" "help")
    ("bd" "show" "demo-1" "--json")
    ("bd" "--json" "list" "--status" "open,blocked" "-n5" "-t=bug" "-qn" "3")
    ("bd" "create" "A title" "--body-file" (file . "/tmp/body") "-p" "2" "--labels" "build" "--json")
    ("bd" "create" "--title" "It" "--description" "- one\n- two" "--design-file" "-")
    ("bd" "create" "--title" "It" "--description" "---\nfront\n---")
    ("bd" "create" "--json" "--" "--a title")
    ("bd" "update" "demo-1" "--append-notes=--status is an option" "--priority" "1" "--stdin")
    ("bd" "comments" "add" "demo-1" "a comment")
    ("bd" "comments" "demo-1.2")
    ("bd" "dep" "add" "demo-1" "demo-2" "--type" "related")
    ("bd" "label" "list" "demo-1")
    ("bd" "update" "--help")
    ("bd" "--help")
    ("agent-ui" "--canvas" "tests" "show" "{\"id\":\"a\",\"type\":\"progress\",\"value\":1}")
    ("agent-ui" "update" "a" "{\"value\":2}" "--canvas=tests")
    ("agent-ui" "title" "Tests")
    ("agent-ui" "get" "--changed")
    ("agent-ui" "list"))
  "Commands that an agent on a machine may run.")

(ert-deftest agent-workspace-remote-crew/allowed ()
  "What an agent types every day passes, however its options are written."
  (dolist (args agent-workspace-remote-crew-tests--allowed)
    (should-not (equal (list args 'refused)
                       (list args (car-safe (agent-workspace-remote-crew-tests--check args)))))))

(ert-deftest agent-workspace-remote-crew/dangers-of-bd ()
  "What reads or writes a file here, or takes another database: refused, each way to write it."
  (dolist (option '("--file" "--graph" "--metadata" "--set-metadata" "--db" "--database" "--directory" "--cpu-profile"
                    "--mem-profile" "--actor" "--repo" "--global" "--watch" "--reason-file"))
    (dolist (args `(("bd" "create" "It" ,option "/etc/hosts")
                    ("bd" "create" "It" ,(concat option "=/etc/hosts"))
                    ("bd" ,option "/etc/hosts" "create" "It")
                    ("bd" ,(concat option "=/etc/hosts") "create" "It")
                    ("bd" "update" "demo-1" ,option "@/etc/hosts")
                    ("bd" "dep" "add" "demo-1" "demo-2" ,option "/etc/hosts")
                    ("bd" "close" "demo-1" ,option "/etc/hosts")
                    ("bd" "show" "demo-1" ,option)))
      (agent-workspace-remote-crew-tests--refused (concat option " isn't an option") args)))
  (dolist (args '(("bd" "-C" "/tmp" "list") ("bd" "-C/tmp" "list") ("bd" "list" "-C" "/tmp") ("bd" "list" "-qC" "/tmp")
                  ("bd" "create" "-f" "/etc/hosts") ("bd" "create" "-qf/etc/hosts") ("bd" "comments" "add" "a-1" "-f" "x")
                  ("bd" "show" "a-1" "-w")))
    (agent-workspace-remote-crew-tests--refused "-[Cfw] isn't an option" args))
  (dolist (operation '("sql" "import" "export" "restore" "config" "hooks" "init" "delete" "batch" "edit" "serve" "doctor"
                       "setup" "dolt" "backup" "q" "remember" "new" "done" "view"))
    (agent-workspace-remote-crew-tests--refused "isn't something an agent on a machine may ask for"
                                                (list "bd" operation "x"))
    (agent-workspace-remote-crew-tests--refused "isn't something an agent on a machine may ask for"
                                                (list "bd" "--json" operation "x"))))

(ert-deftest agent-workspace-remote-crew/a-path-of-the-machine-s ()
  "A path where a file is read: refused, as it would be opened here."
  (dolist (args '(("bd" "create" "It" "--body-file" "/etc/hosts") ("bd" "create" "It" "--body-file=/etc/hosts")
                  ("bd" "update" "a-1" "--design-file" "notes") ("agent-workspace" "finish" "--notes-file" "/etc/hosts")
                  ("agent-workspace" "finish" "--notes-file=/etc/hosts")))
    (agent-workspace-remote-crew-tests--refused "a path of the machine's isn't read here" args))
  ;; A file, where none is read.
  (dolist (args '(("bd" "create" (file . "/tmp/a")) ("bd" "create" "--title" (file . "/tmp/a")) ("bd" (file . "/tmp/a"))
                  ("agent-ui" "show" (file . "/tmp/a"))))
    (agent-workspace-remote-crew-tests--refused "takes no file" args)))

(ert-deftest agent-workspace-remote-crew/unknown ()
  "A command, an operation or an option that isn't listed: refused."
  (agent-workspace-remote-crew-tests--refused "sh isn't a command of the crew" '("sh" "-c" "id"))
  (agent-workspace-remote-crew-tests--refused "may ask for" '("bd"))
  (dolist (operation '("new" "done" "crew" "crew-save" "monitor" "monitors" "give" "move" "wake" "sleep" "loop" "pin"
                       "pause" "resume" "suite" "frobnicate" "--project"))
    (agent-workspace-remote-crew-tests--refused "isn't \\(something\\|an option\\)" (list "agent-workspace" operation "a")))
  (dolist (operation '("define" "snapshot" "bug" "check" "dashboards" "open" "doctor" "frobnicate"))
    (agent-workspace-remote-crew-tests--refused "isn't something" (list "agent-ui" operation "a")))
  (dolist (args '(("agent-workspace" "status" "--project" "/tmp") ("agent-workspace" "send" "--to" "a" "--from" "ci" "hi")
                  ("agent-workspace" "finish" "--outcome" "done" "--frobnicate") ("bd" "list" "--frobnicate")
                  ("bd" "show" "a-1" "-z") ("agent-ui" "get" "--dashboard" "main") ("agent-ui" "--dashboard=main" "list")))
    (agent-workspace-remote-crew-tests--refused "isn't an option" args)))

(ert-deftest agent-workspace-remote-crew/not-read-two-ways ()
  "What the command might read as something else than the filter does: refused."
  (dolist (args '(("bd" "update" "a-1" "--title" "--status" "closed") ("bd" "update" "a-1" "-d" "-s")))
    (agent-workspace-remote-crew-tests--refused "looks like an option" args))
  (agent-workspace-remote-crew-tests--refused "give it a value" '("bd" "update" "a-1" "--title"))
  (agent-workspace-remote-crew-tests--refused "takes no value" '("bd" "list" "--json=/tmp/x"))
  ;; bd takes add, here, for the operation.
  (agent-workspace-remote-crew-tests--refused "add isn't an issue's id" '("bd" "comments" "--json" "add" "a-1" "hi"))
  (agent-workspace-remote-crew-tests--refused "isn't something" '("bd" "dep" "--json" "remove" "a-1" "a-2"))
  (agent-workspace-remote-crew-tests--refused "isn't something" '("bd" "epic" "--json" "close-eligible")))

(defconst agent-workspace-remote-crew-tests--moves
  '(("close" "a-1") ("--json" "close" "a-1") ("-q" "close" "a-1" "--reason" "it") ("reopen" "a-1") ("assign" "a-1" "ada")
    ("label" "add" "a-1" "x") ("label" "remove" "a-1" "x") ("defer" "a-1") ("undefer" "a-1")
    ("update" "a-1" "--status" "closed") ("update" "--status=closed" "a-1") ("update" "a-1" "-sclosed")
    ("update" "a-1" "-qs" "closed") ("--json" "update" "--title" "x" "a-1" "-s=closed") ("update" "a-1" "--claim")
    ("update" "--priority" "1" "--claim=true" "a-1") ("update" "a-1" "-a" "ada") ("update" "a-1" "--assignee=")
    ("update" "a-1" "-l" "x") ("update" "a-1" "--add-label" "x") ("update" "a-1" "--set-labels" "x")
    ("update" "a-1" "--remove-label=x") ("update" "a-1" "--defer" "tomorrow") ("ready" "--claim") ("ready" "-n" "1" "--claim"))
  "What of bd every role but a lead's is denied, however it's written.")

(ert-deftest agent-workspace-remote-crew/denied-to-the-role ()
  "What moves an issue is refused to all but a lead; so is what its role is denied.
A rule for one option holds wherever that option is, by either of its names."
  (let ((deny (agent-workspace-session-deny nil)))
    (dolist (args agent-workspace-remote-crew-tests--moves)
      (agent-workspace-remote-crew-tests--refused "this agent's role is denied it" (cons "bd" args) nil nil deny)
      ;; A lead's.
      (should (stringp (agent-workspace-remote-crew-tests--check (cons "bd" args)))))
    (dolist (args agent-workspace-remote-crew-tests--allowed)
      ;; All of `bd label' is, its lists too.
      (unless (or (member "--append-notes=--status is an option" args) (member "label" args))
        (should-not (equal (list args 'refused)
                           (list args (car-safe (agent-workspace-remote-crew-tests--check args nil nil deny))))))))
  (pcase-dolist (`(,rule . ,args)
                 `(("Bash" "bd" "list")
                   ("Bash(bd create:*)" "bd" "create" "It")
                   ("Bash(bd create * --labels *)" "bd" "create" "It" "-lx")
                   ("Bash(bd create)" "bd" "--json" "create")
                   ("Bash(bd *)" "bd" "list")
                   ("Bash(agent-workspace send:*)" "agent-workspace" "send" "--to" "a" "hi")
                   (,(format "Bash(%s send:*)" (abbreviate-file-name agent-workspace-command))
                    "agent-workspace" "send" "--to" "a" "hi")
                   (,(format "Bash(%s show *)" agent-ui-command) "agent-ui" "--canvas" "x" "show" "{}")))
    (agent-workspace-remote-crew-tests--refused "this agent's role is denied it" args nil nil (list "Edit" rule)))
  (dolist (rule '("Edit" "Bash(bd closed:*)" "Bash(bd lis)" "Bash(git push:*)" "Read(//tmp/**)"))
    (should (equal (agent-workspace-remote-crew-tests--check '("bd" "list" "--json") nil nil (list rule)) "list"))))

(ert-deftest agent-workspace-remote-crew/a-source ()
  "A component with a source, however deep and however written: refused.
In an argument, on the input, in an update, in a batch."
  (let ((source "\"source\":{\"command\":\"id\"}"))
    (dolist (json (list (concat "{\"type\":\"log\"," source "}")
                        "{\"type\":\"log\",\"\\u0073ource\":{\"command\":\"id\"}}"
                        (concat "{\"type\":\"panel\",\"children\":[{\"type\":\"panel\",\"children\":[{\"type\":\"log\"," source "}]}]}")
                        (concat "{\"a\":1,\"a\":{" source "}}")))
      (dolist (args `(("agent-ui" "show" ,json) ("agent-ui" "render" "--ansi" ,json) ("agent-ui" "update" "x" ,json)
                      ("agent-ui" "append" "x" ,json) ("agent-ui" "batch" ,(format "[{\"op\":\"show\",\"x\":%s}]" json))))
        (agent-workspace-remote-crew-tests--refused "no source from a machine" args))
      (dolist (args '(("agent-ui" "show") ("agent-ui" "show" "") ("agent-ui" "show" "{}") ("agent-ui" "update" "x")))
        (agent-workspace-remote-crew-tests--refused "no source from a machine" args json))))
  (should (equal (agent-workspace-remote-crew-tests--check
                  '("agent-ui" "show" "{\"type\":\"markdown\",\"text\":\"the \\\"source\\\": here\"}"))
                 "show"))
  (dolist (json '("{\"type\":" "{} {}" "(:source 1)"))
    (agent-workspace-remote-crew-tests--refused "bad JSON" (list "agent-ui" "show" json))))

(defmacro agent-workspace-remote-crew-tests--in-worktree (folder &rest body)
  "BODY with FOLDER a worktree with a file, a folder and links out of it."
  (declare (indent 1))
  `(let ((,folder (make-temp-file "worktree" t)))
     (make-directory (expand-file-name "docs" ,folder))
     (write-region "x" nil (expand-file-name "docs/a.png" ,folder) nil 'silent)
     (make-symbolic-link "/etc" (expand-file-name "out" ,folder))
     (make-symbolic-link "docs/a.png" (expand-file-name "in.png" ,folder))
     ,@body))

(ert-deftest agent-workspace-remote-crew/a-path-outside ()
  "A component's file is read or opened here: only one in the agent's worktree."
  (agent-workspace-remote-crew-tests--in-worktree folder
    (cl-flet ((show (component) (list "agent-ui" "show" (json-serialize component)))
              (diff (&rest lines) `(:type "diff" :diff ,(string-join lines "\n"))))
      (dolist (path (list "docs/a.png" "in.png" "./docs/../docs/a.png" "gone.png" (expand-file-name "docs/a.png" folder)))
        (dolist (component `((:type "image" :file ,path) (:type "html" :file ,path) (:type "code" :file ,path)
                             (:type "files" :files [,path (:path ,path :status "added")])
                             (:type "panel" :children [(:type "image" :file ,path)])))
          (should (equal (agent-workspace-remote-crew-tests--check (show component) nil folder) "show"))))
      (dolist (path (list "/etc/hosts" "~/.ssh/id_rsa" "../x" "docs/../../x" "out/hosts" "/ssh:buildbox:/etc/hosts"
                          (concat folder "-other/x")))
        (dolist (component `((:type "image" :file ,path) (:type "html" :file ,path) (:type "code" :file ,path)
                             (:type "files" :files [,path]) (:type "files" :files [(:status "added" :path ,path)])
                             (:type "files" :files ["a"] :dir ,path) (:type "diff" :diff "" :dir ,path)
                             (:type "panel" :children [(:type "image" :file ,path)])
                             ,(diff (concat "--- " path) (concat "+++ " path) "@@ -1 +1 @@")
                             ,(diff "--- a/x" (concat "+++ b/" path "\t2026-12-30") "@@ -1 +1 @@")
                             ,(diff "diff --git a/x b/y" (concat "rename to " path))
                             ,(diff (concat "diff --cc " path))
                             ,(diff (format "diff --git a/%s b/%s" path path))
                             ,(diff (format "diff --git \"a/x\" %s" path))
                             ,(diff (format "+++ \"b/%s\"" path))))
          (agent-workspace-remote-crew-tests--refused "isn't in your worktree" (show component) nil folder)))
      ;; ../ as git may quote it.
      (agent-workspace-remote-crew-tests--refused
       "isn't in your worktree" (show (diff "+++ \"b/\\056\\056/x\"")) nil folder)
      (should (equal (agent-workspace-remote-crew-tests--check
                      (show (diff "diff --git \"a/\\316\\273\" \"b/\\316\\273\"" "--- /dev/null" "+++ \"b/\\316\\273\""
                                  "@@ -0,0 +1 @@" "+see /etc/hosts"))
                      nil folder)
                     "show"))
      ;; From the component's own folder.
      (should (equal (agent-workspace-remote-crew-tests--check
                      (show '(:type "files" :dir "docs" :files ["../in.png"])) nil folder)
                     "show"))
      (dolist (url '("file:///etc/hosts" "/etc/hosts" "FILE:/etc/hosts"))
        (agent-workspace-remote-crew-tests--refused
         "only an http" (show `(:type "html" :url ,url)) nil folder))
      (should (equal (agent-workspace-remote-crew-tests--check
                      (show '(:type "html" :url "https://example.com/")) nil folder)
                     "show")))))

(defun agent-workspace-remote-crew-tests--diff (names)
  "The arguments that show a diff of the files NAMES, as git writes one."
  (list "agent-ui" "show"
        (json-serialize
         (list :type "diff"
               :diff (mapconcat (lambda (name)
                                  (format "diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n-x\n+y\n"
                                          name name name name))
                                names "")))))

(ert-deftest agent-workspace-remote-crew/a-path-checked-once ()
  "A request follows the links of each path once, and the worktree's once.
However many times a diff names it: Emacs waits meanwhile."
  (agent-workspace-remote-crew-tests--in-worktree folder
    (let* ((names (cl-loop for n below 100 collect (format "src/f%d.el" n)))
           (followed nil)
           (note (lambda (file &optional counter &rest _)
                   ;; With a counter, it's `file-truename' calling itself.
                   (unless counter (push (directory-file-name file) followed)))))
      (advice-add 'file-truename :before note)
      (unwind-protect
          (should (equal (agent-workspace-remote-crew-tests--check
                          (agent-workspace-remote-crew-tests--diff names) nil folder)
                         "show"))
        (advice-remove 'file-truename note))
      (should (equal (sort (seq-filter (lambda (file) (string-prefix-p folder file)) followed) #'string<)
                     (sort (cons folder
                                 (cl-loop for name in names
                                          append (list (expand-file-name name folder)
                                                       (expand-file-name (concat "a/" name) folder)
                                                       (expand-file-name (concat "b/" name) folder))))
                           #'string<))))))

(ert-deftest agent-workspace-remote-crew/a-link-out-named-again ()
  "A path that a link leads out of the worktree is refused, named many times too.
After others that are in it, and in each request: nothing is kept of the last."
  (agent-workspace-remote-crew-tests--in-worktree folder
    (let ((out (agent-workspace-remote-crew-tests--diff '("docs/a.png" "docs/a.png" "out/hosts" "out/hosts"))))
      (dotimes (_ 2)
        (agent-workspace-remote-crew-tests--refused "out/hosts isn't in your worktree" out nil folder)))
    ;; A path that was in it, now a link out.
    (let ((args (agent-workspace-remote-crew-tests--diff '("docs/a.png" "docs/a.png")))
          (docs (expand-file-name "docs" folder)))
      (should (equal (agent-workspace-remote-crew-tests--check args nil folder) "show"))
      (delete-directory docs t)
      (make-symbolic-link "/etc" docs)
      (agent-workspace-remote-crew-tests--refused "docs/a.png isn't in your worktree" args nil folder))))

(ert-deftest agent-workspace-remote-crew/a-worktree-by-a-link ()
  "A worktree reached through a link has the files that are in it, and no other.
One that isn't there has none."
  (agent-workspace-remote-crew-tests--in-worktree folder
    (let ((link (concat folder "-link"))
          (args (agent-workspace-remote-crew-tests--diff '("docs/a.png"))))
      (make-symbolic-link folder link)
      (should (equal (agent-workspace-remote-crew-tests--check args nil link) "show"))
      (agent-workspace-remote-crew-tests--refused
       "isn't in your worktree" (agent-workspace-remote-crew-tests--diff '("out/hosts")) nil link)
      (agent-workspace-remote-crew-tests--refused "isn't in your worktree" args nil (concat folder "-gone")))))

(ert-deftest agent-workspace-remote-crew/an-array-that-begins-with-false ()
  "What's in an array is looked at, wherever it is and whatever comes before.
Read as a list, one that begins with false looks like an object."
  (agent-workspace-remote-crew-tests--in-worktree folder
    (pcase-dolist (`(,why . ,json)
                   '(("no source from a machine" . "{\"op\":\"show\",\"type\":\"log\",\"source\":{\"command\":\"id\"}}")
                     ("isn't in your worktree" . "{\"op\":\"show\",\"type\":\"code\",\"file\":\"/etc/hosts\"}")
                     ("isn't in your worktree" . "{\"op\":\"show\",\"type\":\"files\",\"files\":[false,1,\"/etc/hosts\"]}")
                     ("isn't in your worktree" . "{\"type\":\"files\",\"files\":[false,1,{\"path\":\"/etc/hosts\"}]}")))
      (dolist (before '("" "false," "false,1," "false,1,2," "false,false,false," "null,1," "true,1," "[false,1],"))
        (let ((array (concat "[" before json "]")))
          (dolist (args `(("agent-ui" "batch" ,array)
                          ("agent-ui" "show" ,(concat "{\"type\":\"panel\",\"children\":" array "}"))
                          ("agent-ui" "append" "x" ,(concat "{\"children\":" array "}"))
                          ("agent-ui" "show" ,(concat "{\"type\":\"table\",\"rows\":[false,1," array "]}"))))
            (agent-workspace-remote-crew-tests--refused why args nil folder)))))
    (dolist (json '("{\"type\":\"table\",\"rows\":[[false,1,{\"text\":\"x\"}],[],[false]]}"
                    "{\"type\":\"files\",\"files\":[\"docs/a.png\",{\"path\":\"in.png\"}]}"))
      (should (equal (agent-workspace-remote-crew-tests--check (list "agent-ui" "show" json) nil folder) "show")))
    ;; An object where a list of files goes.
    (agent-workspace-remote-crew-tests--refused
     "isn't in your worktree" '("agent-ui" "show" "{\"files\":{\"path\":\"/etc/hosts\"}}") nil folder)))

(ert-deftest agent-workspace-remote-crew/long-texts ()
  "A text of 2 MB, as an option's value, a word or JSON, is read whole."
  (let ((text (concat (make-string 1000000 ?a) "\n" (make-string 1000000 ?b)))
        (deny (agent-workspace-session-deny nil)))
    (dolist (args `(("bd" "create" ,text) ("bd" "create" ,(concat "--description=" text)) ("bd" "create" "-d" ,text)
                    ("agent-workspace" "send" "--to" "ada" ,text)
                    ("agent-ui" "show" ,(json-serialize `(:type "markdown" :text ,text)))))
      (should (stringp (agent-workspace-remote-crew-tests--check args nil nil deny))))))

(ert-deftest agent-workspace-remote-crew/request ()
  "Whose request it is comes from the process that carries it, not from the request.
Its worktree is where the command runs, and its session's rules hold."
  (agent-workspace-remote-crew-tests--in-worktree folder
    (let* ((own (expand-file-name "docs" folder))
           (ada (agent-workspace--make-agent :name "ada" :project folder :worktree (file-name-as-directory own)))
           (others (expand-file-name ".agent-shell/repositories/ada" folder)))
      (cl-letf (((symbol-function 'agent-workspace-caller) (lambda (pid) (and (= pid 12) ada)))
                ((symbol-function 'agent-workspace-session-deny)
                 (lambda (agent) (if agent '("Bash(bd list:*)") '("Bash(bd show:*)")))))
        (should (equal (agent-workspace-remote--crew-request "12" folder "" "bd" '("=show" "=a-1")) (list "bd" own "" others "")))
        (should-error (agent-workspace-remote--crew-request "12" folder "" "bd" '("=list")) :type 'user-error)
        ;; Nobody's.
        (should (equal (agent-workspace-remote--crew-request "13" folder "" "bd" '("=list")) (list "bd" folder "" "" "")))
        (should-error (agent-workspace-remote--crew-request "13" folder "" "bd" '("=show" "=a-1")) :type 'user-error)
        (should (equal (agent-workspace-remote--crew-request
                        "12" folder "" "agent-workspace" '("=finish" "=--outcome=done" "=--notes-file" "@/tmp/notes"))
                       (list agent-workspace-command own "bring" others "")))
        (should (equal (agent-workspace-remote--crew-request "12" folder "" "agent-ui" '("=list"))
                       (list agent-ui-command own "" others "")))))))

(ert-deftest agent-workspace-remote-crew/packages ()
  "Where the skills and the docs are that an agent is told to read."
  (dolist (line (agent-workspace-remote--crew-packages))
    (pcase-let ((`(,name ,folder) (split-string line " ")))
      (should (file-exists-p (expand-file-name (format "skills/%s/SKILL.md" name) folder)))
      (should (file-exists-p (expand-file-name (concat "bin/" name) folder))))))

(ert-deftest agent-workspace-remote-crew/documented ()
  "Each operation that's allowed is in docs/crew-commands.md."
  (with-temp-buffer
    (insert-file-contents (expand-file-name "docs/crew-commands.md" agent-workspace-remote-test-root))
    (pcase-dolist (`(,command . ,operations) agent-workspace-remote--crew-allowed)
      (dolist (operation operations)
        (goto-char (point-min))
        (should (equal (list command (car operation) t)
                       (list command (car operation)
                             (and (re-search-forward (format "`%s\\(?: [^`]*\\)?`" (regexp-quote (car operation))) nil t)
                                  t))))))))

(provide 'agent-workspace-remote-crew-tests)
;;; agent-workspace-remote-crew-tests.el ends here
