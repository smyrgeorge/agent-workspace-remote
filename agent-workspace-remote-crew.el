;;; agent-workspace-remote-crew.el --- What an agent on a machine may ask for  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace-remote

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; An agent on a machine runs agent-workspace, bd and agent-ui there, and what
;; it types is run here, as its own commands would be if it worked here.  The
;; machine isn't your computer: whatever runs there can send any request, so
;; each is checked here before anything runs.
;;
;; What's allowed is listed, for operations and their options alike: what a
;; newer version of a command adds is refused until it's added below.
;;
;; A request's arguments come typed, "=TEXT" or "@FILE": a file the agent
;; named there, its content now in FILE here.  An option that reads a file
;; takes only such a one, or - (the request's input), never a path.
;;
;; The arguments are read as the command reads them, so that nothing passes as
;; the value of something else; when that isn't certain, the request is
;; refused.  Then come two checks:
;;
;; - What the agent's role is denied (`agent-workspace-session-deny').  Its
;;   own program holds that too, but not for what a script there runs.
;; - Agent UI's JSON.  A source runs a command in Emacs, and a path is read or
;;   opened by it.
;;
;; docs/crew-commands.md lists what's allowed.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;; Agent workspace's, loaded with its parts.
(declare-function agent-workspace-agent-worktree "agent-workspace-core" (agent) t)
(declare-function agent-workspace-caller "agent-workspace-request")
(declare-function agent-workspace-place-text "agent-workspace-place" (agent text))
(declare-function agent-workspace-remote--others "agent-workspace-remote-work")
(declare-function agent-workspace-repository-worktree "agent-workspace-worktree-repositories")
(declare-function agent-workspace-session-deny "agent-workspace-session")
(defvar agent-workspace-command)
;; Agent UI's, which Agent workspace needs.
(defvar agent-ui-command)

;; ====== WHAT'S ALLOWED ======

;; An operation, then its options: "title=" takes a value, "body-file@" a
;; file, "json" nothing; "t|type=" is -t too.  bd's are those of bd 1.4.  Left
;; out: what reads or writes a file here (--file, --graph, --metadata @FILE,
;; --reason-file, the profiles), chooses another database or folder (--db, -C,
;; --repo), says who the agent is (--actor, --author), or never ends (--watch).

(defconst agent-workspace-remote--crew-filters
  '("a|assignee=" "l|label=" "label-any=" "n|limit=" "p|priority=" "priority-max=" "priority-min=" "s|status="
    "t|type=" "created-after=" "created-before=" "updated-after=" "updated-before=" "closed-after="
    "closed-before=" "desc-contains=" "notes-contains=" "title-contains=" "title=" "empty-description"
    "no-assignee" "no-labels" "parent=" "exclude-label=" "exclude-type=" "long" "r|reverse" "sort=")
  "The options of bd that choose issues, and how they're listed.
Those that an operation of bd doesn't have, it refuses itself.")

(defconst agent-workspace-remote--crew-texts
  '("acceptance=" "allow-empty-description" "append-notes=" "a|assignee=" "body-file@" "defer=" "d|description="
    "design=" "design-file@" "due=" "e|estimate=" "external-ref=" "force" "notes=" "parent=" "p|priority="
    "spec-id=" "s|status=" "stdin" "title=" "t|type=")
  "The options of bd that say what an issue is, for `create' and `update'.")

(defconst agent-workspace-remote--crew-allowed
  `(("agent-workspace"
     ("finish" "outcome=" "to=" "notes=" "notes-file@" "filed=")
     ("take")
     ("repository")
     ("send" "to=" "steer")
     ("status")
     ("flows"))
    ("bd"
     ;; Reading.
     ("show" "as-of=" "brief-deps" "children" "comments-tail=" "current" "id=" "include-comments"
      "include-dependents" "local-time" "long" "refs" "short" "thread")
     ("list" ,@agent-workspace-remote--crew-filters
      "all" "brief" "defer-after=" "defer-before=" "deferred" "due-after=" "due-before=" "external-contains="
      "external-ref=" "flat" "id=" "include-comments" "label-pattern=" "label-regex=" "no-pager" "no-parent"
      "no-pinned" "overdue" "pinned" "pretty" "ready" "skip-labels" "spec=" "tree")
     ("search" ,@agent-workspace-remote--crew-filters "external-contains=" "query=")
     ("query" "a|all" "n|limit=" "long" "parse-only" "r|reverse" "sort=")
     ("ready" "a|assignee=" "brief" "claim" "exclude-label=" "exclude-type=" "explain" "flat" "include-deferred"
      "l|label=" "label-any=" "label-pattern=" "label-regex=" "n|limit=" "parent=" "plain" "pretty" "p|priority="
      "s|sort=" "t|type=" "u|unassigned")
     ("blocked" "exclude-label=" "l|label=" "label-any=" "parent=")
     ("children" "pretty")
     ("count" ,@agent-workspace-remote--crew-filters
      "by-assignee" "by-label" "by-priority" "by-status" "by-type" "exclude-status=" "id=" "no-parent")
     ("stale" "d|days=" "exclude-label=" "l|label=" "label-any=" "n|limit=" "s|status=")
     ("status" "all" "assigned" "no-activity" "no-blocked")
     ("statuses")
     ("types" "sections")
     ("history" "events" "limit=")
     ("comments" "local-time")
     ("graph" "all" "box" "compact" "dot" "html" "open")
     ("graph check")
     ("lint" "s|status=" "t|type=")
     ("epic status" "eligible-only")
     ("dep list" "direction=" "t|type=")
     ("dep tree" "direction=" "format=" "d|max-depth=" "status=")
     ("dep cycles" "include-tracks" "limit=")
     ("label list")
     ("label list-all")
     ;; Creating and changing one.
     ("create" ,@agent-workspace-remote--crew-texts
      "context=" "deps=" "dry-run" "id=" "l|labels=" "no-inherit-labels" "silent" "skills=" "validate")
     ("update" ,@agent-workspace-remote--crew-texts
      "l|add-label=" "claim" "clear-notes" "if-assignee=" "if-revision=" "if-status=" "remove-label=" "set-labels=")
     ("comment" "stdin")
     ("comments add")
     ("note" "stdin")
     ("priority")
     ;; The links between them.
     ("link" "t|type=")
     ("dep add" "blocked-by=" "depends-on=" "no-cycle-check" "t|type=")
     ("dep remove")
     ("dep relate")
     ("dep unrelate")
     ;; What moves an issue: every role but a lead's is denied it.
     ("close" "f|force" "if-revision=" "r|reason=" "suggest-next")
     ("reopen" "if-revision=" "r|reason=")
     ("assign" "force" "if-revision=")
     ("label add")
     ("label remove")
     ("defer" "reason=" "until=")
     ("undefer"))
    ("agent-ui"
     ("show")
     ("update")
     ("append")
     ("remove")
     ("clear")
     ("title")
     ("list")
     ("get" "changed")
     ("types")
     ("batch")
     ("render" "ansi")))
  "What an agent on a machine may ask for: a command, then its operations.
See above for how their options are written.")

(defconst agent-workspace-remote--crew-common
  '(("agent-workspace" "h|help")
    ("bd" "json" "no-color" "q|quiet" "readonly" "v|verbose" "h|help")
    ("agent-ui" "canvas=" "h|help"))
  "The options that each command takes with any operation, before it too.")

;; ====== READING THE ARGUMENTS ======

(defun agent-workspace-remote--crew-refuse (string &rest args)
  "Refuse a request, saying why: STRING and ARGS, as `format' has them.
Its quotes as they are, for a terminal, not curved as `user-error' does."
  (user-error "%s" (apply #'format string args)))

(defun agent-workspace-remote--crew-option (name options)
  "The option NAME (\"type\", or \"t\") of OPTIONS: (LONG SHORT KIND), or nil.
KIND: `value', `file', or nil for one that takes nothing."
  (cl-loop for option in options
           for kind = (pcase (aref option (1- (length option))) (?= 'value) (?@ 'file))
           for names = (split-string (if kind (substring option 0 -1) option) "|")
           when (member name names)
           return (list (car (last names)) (and (cdr names) (car names)) kind)))

(defun agent-workspace-remote--crew-value (what kind item)
  "The value of the option WHAT, of KIND, that ITEM is: a text, or (file . FILE).
ITEM is the argument after it, or nil."
  (pcase item
    ('nil (agent-workspace-remote--crew-refuse "%s: give it a value" what))
    (`(file . ,_)
     (unless (eq kind 'file)
       (agent-workspace-remote--crew-refuse "%s takes no file" what))
     item)
    (`(,_ . ,text)
     (cond ((and (eq kind 'file) (not (equal text "-")))
            (agent-workspace-remote--crew-refuse
             "%s %s: a path of the machine's isn't read here; the command there sends the file itself" what text))
           ;; Maybe an option, that would pass for a value.
           ((string-match-p "\\`--?[A-Za-z]" text)
            (agent-workspace-remote--crew-refuse "%s: its value looks like an option, %s: write %s=VALUE"
                                                 what (truncate-string-to-width text 40) what)))
     text)))

(defun agent-workspace-remote--crew-read-long (what text items options)
  "Read TEXT, an option \"--NAME\" or \"--NAME=VALUE\" of WHAT, one of OPTIONS.
ITEMS are the arguments after it.  Return ((LONG SHORT . VALUE) . LEFT), LEFT
the items not read."
  (let* ((equals (string-search "=" text))
         (typed (substring text 0 equals))
         (value (and equals (substring text (1+ equals))))
         (option (or (agent-workspace-remote--crew-option (substring typed 2) options)
                     (agent-workspace-remote--crew-refuse
                      "%s: %s isn't an option that an agent on a machine may use" what typed)))
         (kind (nth 2 option)))
    (cons (cons (car option)
                (cons (cadr option)
                      (cond ((and (null kind) (member value '(nil "true" "false"))) t)
                            ((null kind) (agent-workspace-remote--crew-refuse "%s: %s takes no value" what typed))
                            ((and value (eq kind 'value)) value)
                            (t (agent-workspace-remote--crew-value typed kind
                                                                   (if value (cons 'text value) (car items)))))))
          (if (and kind (not value)) (cdr items) items))))

(defun agent-workspace-remote--crew-read-short (what text items options)
  "Read TEXT, \"-t\", \"-tVALUE\" or several, \"-qv\", of WHAT's OPTIONS.
ITEMS are the arguments after it.  Return (GIVEN . LEFT): a list of
\(LONG SHORT . VALUE), and the items not read."
  (let ((letters (substring text 1)) given)
    (while (not (string-empty-p letters))
      (let* ((typed (concat "-" (substring letters 0 1)))
             (option (or (agent-workspace-remote--crew-option (substring letters 0 1) options)
                         (agent-workspace-remote--crew-refuse
                          "%s: %s isn't an option that an agent on a machine may use" what typed)))
             (kind (nth 2 option)))
        (setq letters (substring letters 1))
        (push (cons (car option)
                    (cons (cadr option)
                          (cond ((null kind) t)
                                ((string-empty-p letters)
                                 (agent-workspace-remote--crew-value typed kind (pop items)))
                                (t (prog1 (agent-workspace-remote--crew-value
                                           typed kind (cons 'text (string-remove-prefix "=" letters)))
                                     (setq letters ""))))))
              given)))
    (cons (nreverse given) items)))

(defun agent-workspace-remote--crew-read (what items options &optional ends stop)
  "Read ITEMS, the arguments of WHAT, with OPTIONS.
Each is (text . TEXT) or (file . FILE).  ENDS non-nil: \"--\" ends the
options.  STOP: `first' to stop at the first word, `text' for all from there
on to be words.  Return (WORDS GIVEN LEFT): the words; the options given, a
list of (LONG SHORT . VALUE), VALUE t for one that takes none; and the items
not read."
  (let (words given done)
    (while (and items (not done))
      (pcase-let ((`(,kind . ,text) (car items)))
        (cond
         ((eq kind 'file)
          (agent-workspace-remote--crew-refuse "%s takes no file there" what))
         ((or (and ends (equal text "--"))
              (and (eq stop 'text) (not (string-prefix-p "-" text))))
          (setq words (append (reverse (mapcar #'cdr (if (equal text "--") (cdr items) items))) words)
                items nil))
         ((string-prefix-p "--" text)
          (pcase-let ((`(,one . ,left) (agent-workspace-remote--crew-read-long what text (cdr items) options)))
            (push one given)
            (setq items left)))
         ((and (string-prefix-p "-" text) (> (length text) 1))
          (pcase-let ((`(,several . ,left) (agent-workspace-remote--crew-read-short what text (cdr items) options)))
            (setq given (append (reverse several) given)
                  items left)))
         ((eq stop 'first) (setq done t))
         (t (push text words)
            (setq items (cdr items))))))
    (list (nreverse words) (nreverse given) items)))

(defun agent-workspace-remote--crew-parse (command items)
  "What ITEMS, the arguments of COMMAND, ask for: a plist, or a user error.
`:operation', `:words' and `:options', these two as
`agent-workspace-remote--crew-read' has them; nil for COMMAND's own help."
  (let* ((operations (or (cdr (assoc command agent-workspace-remote--crew-allowed))
                         (agent-workspace-remote--crew-refuse "%s isn't a command of the crew" command)))
         (common (cdr (assoc command agent-workspace-remote--crew-common)))
         (before (agent-workspace-remote--crew-read command items common nil 'first))
         (left (nth 2 before))
         (first (cdr (car left)))
         (operation (or (assoc (concat first " " (cdr (cadr left))) operations)
                        (assoc first operations)))
         (name (car operation)))
    (cond
     ((if first
          (and (equal first "help") (null (cdr left)))
        (assoc "help" (nth 1 before)))
      nil)
     ((not operation)
      (agent-workspace-remote--crew-refuse
       "%s isn't something an agent on a machine may ask for; it may ask for: %s"
       (string-join (delq nil (list command first)) " ") (mapconcat #'car operations ", ")))
     (t
      (let* ((what (concat command " " name))
             (after (agent-workspace-remote--crew-read
                     what (nthcdr (length (split-string name " ")) left) (append (cdr operation) common)
                     (or (equal command "bd") (equal name "send"))
                     (and (equal name "send") 'text)))
             (word (car (car after))))
        ;; `bd comments --json add ID' is an operation other than the one read
        ;; here: only an issue's id, never the name of one.
        (when (and (member name '("comments" "graph")) word
                   (not (string-match-p "\\`[A-Za-z0-9_.]+-[A-Za-z0-9_.-]+\\'" word)))
          (agent-workspace-remote--crew-refuse "%s: %s isn't an issue's id" what word))
        (list :operation name :words (car after) :options (append (nth 1 before) (nth 1 after))))))))

;; ====== WHAT THE ROLE IS DENIED ======

(defun agent-workspace-remote--crew-glob (pattern text)
  "Whether TEXT is what PATTERN says, a * in it any text.
Not by a regexp: its stack has an end, which a long TEXT may reach."
  (let* ((parts (split-string pattern "\\*"))
         (last (car (last parts)))
         (at (length (car parts))))
    (if (null (cdr parts))
        (equal pattern text)
      (and (string-prefix-p (car parts) text)
           (cl-loop for part in (butlast (cdr parts))
                    for found = (string-search part text at)
                    always found
                    do (setq at (+ found (length part))))
           (>= (- (length text) (length last)) at)
           (string-suffix-p last text)))))

(defun agent-workspace-remote--crew-denied-p (rule lines)
  "Whether RULE, in Claude Code's syntax, denies one of LINES, a command's."
  (when (string-match "\\`Bash\\(?:(\\(.*\\))\\)?\\'" rule)
    (let* ((pattern (or (match-string 1 rule) "*"))
           ;; "make:*" and "make *" are `make' alone too.
           (stem (and (string-match "\\(?::\\*\\| \\*\\)\\'" pattern) (substring pattern 0 (match-beginning 0))))
           (patterns (if stem (list pattern stem (concat stem " *")) (list pattern))))
      (seq-some (lambda (line)
                  (seq-some (lambda (pattern) (agent-workspace-remote--crew-glob pattern line)) patterns))
                lines))))

(defun agent-workspace-remote--crew-names (command)
  "The names that a rule may have COMMAND by.
Its own, and its file's here as a role's placeholder is filled in."
  (let ((file (pcase command
                ("agent-workspace" agent-workspace-command)
                ("agent-ui" agent-ui-command))))
    (cons command
          (when file
            (let ((short (abbreviate-file-name file)))
              (delete-dups
               (list file short (shell-quote-argument file)
                     (if (string-prefix-p "~/" short)
                         (concat "~/" (shell-quote-argument (substring short 2)))
                       (shell-quote-argument short)))))))))

(defun agent-workspace-remote--crew-lines (command items request)
  "The lines that a rule may know REQUEST by: ITEMS, the arguments of COMMAND.
As it's typed; and its operation with each option right after it, or after
its words, by its long name and by its short one: a rule names one of these."
  (let* ((operation (plist-get request :operation))
         (words (string-join (cons operation (plist-get request :words)) " "))
         (tails (list (mapconcat (pcase-lambda (`(,kind . ,text)) (if (eq kind 'file) "-" text)) items " ")
                      words)))
    (pcase-dolist (`(,long ,short . ,value) (plist-get request :options))
      (dolist (option (delq nil (list (concat "--" long) (and short (concat "-" short)))))
        (dolist (given (pcase value
                         ('t (list option))
                         (_ (let ((text (if (stringp value) value "-")))
                              (list (concat option " " text) (concat option "=" text))))))
          (push (concat operation " " given) tails)
          (push (concat words " " given) tails))))
    (cl-loop for name in (agent-workspace-remote--crew-names command)
             append (mapcar (lambda (tail) (concat name " " tail)) tails))))

(defun agent-workspace-remote--crew-check-deny (command items request deny)
  "A user error if DENY, rules, has one for REQUEST: ITEMS, COMMAND's arguments."
  (let* ((lines (agent-workspace-remote--crew-lines command items request))
         (rule (seq-find (lambda (rule) (agent-workspace-remote--crew-denied-p rule lines)) deny)))
    (when rule
      (agent-workspace-remote--crew-refuse
       "%s %s: this agent's role is denied it, by %s%s" command (plist-get request :operation) rule
       (if (equal command "bd")
           ". An issue is moved by agent-workspace finish; a text that only names such an option goes in a file (--body-file)"
         "")))))

;; ====== AGENT UI'S JSON ======

(defun agent-workspace-remote--crew-place (folder)
  "FOLDER, an agent's worktree, as one request's paths are checked against it.
A plist: `:folder', its full path, ending in /; `:parts', the names in its true
name, nil if it isn't there (/home/ada/demo has home, ada and demo); and
`:inside', a table of the files found in it.  Made anew for each request: a link
may change between two."
  (let ((file-name-handler-alist nil)
        (folder (file-name-as-directory (expand-file-name folder))))
    (list :folder folder
          :parts (when (file-directory-p folder) (split-string (file-truename folder) "/" t))
          :inside (make-hash-table :test #'equal))))

(defun agent-workspace-remote--crew-inside (what path dir place)
  "A user error, naming WHAT, unless PATH, from DIR, is in PLACE's folder.
PATH is read as Agent UI reads it, and followed where its links lead, once a
request: a diff names each file many times.  DIR is a full path, and PLACE as
`agent-workspace-remote--crew-place' has it."
  ;; No handler: one would connect, for /ssh:HOST:FILE.
  (let* ((file-name-handler-alist nil)
         (file (expand-file-name path dir))
         (inside (plist-get place :inside))
         (parts (plist-get place :parts)))
    (unless (gethash file inside)
      ;; `file-in-directory-p' would follow the worktree's links again for each file.
      (unless (and parts
                   (not (string-search "\0" path))
                   (equal parts (seq-take (split-string (file-truename file) "/" t) (length parts))))
        (agent-workspace-remote--crew-refuse
         "agent-ui: %s %s isn't in your worktree: name it by its path from the worktree's top" what path))
      (puthash file t inside))))

(defun agent-workspace-remote--crew-unquoted (name)
  "NAME, one of a diff's, without git's quotes (\"b/\\303\\251\") if it has any."
  (if (not (string-match "\\`\"\\(.*\\)\"" name))
      name
    (decode-coding-string
     (replace-regexp-in-string
      "\\\\\\(?:[0-7]\\{1,3\\}\\|.\\)"
      (lambda (match)
        (if (string-match-p "\\`.[0-7]" match)
            (unibyte-string (logand 255 (string-to-number (substring match 1) 8)))
          (substring match 1)))
      (encode-coding-string (match-string 1 name) 'utf-8) t t)
     'utf-8)))

(defun agent-workspace-remote--crew-diff-names (line)
  "The names of files that LINE, a diff's, may have, as it writes them; or nil."
  (cond
   ;; Two names, and where the second begins isn't sure: each place it may.
   ((string-match "\\`diff --git " line)
    (let* ((rest (substring line (match-end 0)))
           (at 0)
           (names (when (string-match "\\`\"\\(?:[^\"\\]\\|\\\\.\\)*\" *" rest)
                    (list (substring rest (match-end 0))))))
      (while (string-match " \"?b/" rest at)
        (setq at (1+ (match-beginning 0)))
        (push (substring rest at) names))
      names))
   ((string-match "\\`\\(?:---\\|\\+\\+\\+\\|rename to\\|copy to\\|diff --cc\\|diff --combined\\) " line)
    (let ((rest (substring line (match-end 0))))
      ;; diff -u's has its date after a tab.
      (list rest (car (split-string rest "\t")))))))

(defun agent-workspace-remote--crew-check-diff (diff dir place)
  "A user error if DIFF, a text, names a file from DIR that isn't in PLACE."
  (dolist (line (split-string diff "\n"))
    (dolist (name (agent-workspace-remote--crew-diff-names line))
      (let ((name (agent-workspace-remote--crew-unquoted name)))
        (unless (member name '("" "/dev/null"))
          (agent-workspace-remote--crew-inside "diff:" name dir place)
          (when (string-match "\\`[ab]/" name)
            (agent-workspace-remote--crew-inside "diff:" (substring name 2) dir place)))))))

(defun agent-workspace-remote--crew-json (text)
  "TEXT, JSON, as Lisp: an object a plist, an array a vector.
A user error if it isn't JSON.  Agent UI reads an array as a list, where one
that begins with false, a keyword, can't be told from an object."
  (condition-case err
      (json-parse-string text :object-type 'plist :array-type 'array :null-object nil :false-object :false)
    (error (agent-workspace-remote--crew-refuse "agent-ui: bad JSON: %s" (error-message-string err)))))

(defun agent-workspace-remote--crew-object-p (value)
  "Whether VALUE is an object with something in it: {} is nil, as null is.
VALUE is JSON as `agent-workspace-remote--crew-json' reads it."
  (consp value))

(defun agent-workspace-remote--crew-check-files (files dir place)
  "A user error if one of FILES, an array of Agent UI's, isn't in PLACE.
Each is a path from DIR, or an object with a `path'.  FILES an object: what's
in it is looked at the same way."
  (dolist (file (append files nil))
    (cond ((stringp file) (agent-workspace-remote--crew-inside "files:" file dir place))
          ((agent-workspace-remote--crew-object-p file)
           (cl-loop for (key path) on file by #'cddr
                    when (and (eq key :path) (stringp path))
                    do (agent-workspace-remote--crew-inside "files:" path dir place))))))

(defun agent-workspace-remote--crew-check-object (object place)
  "A user error if OBJECT, of Agent UI's JSON, may do more than show something.
Its paths have to be in PLACE.  Every one of its keys is looked at, one given
twice too: which of the two counts isn't ours to say."
  (let* ((folder (plist-get place :folder))
         (dir folder))
    (cl-loop for (key value) on object by #'cddr
             when (and (eq key :dir) (stringp value))
             do (agent-workspace-remote--crew-inside "dir" value folder place)
             (setq dir (file-name-as-directory (expand-file-name value folder))))
    (cl-loop
     for (key value) on object by #'cddr
     do (pcase key
          (:source
           (agent-workspace-remote--crew-refuse
            "agent-ui: no source from a machine, as it runs a command in the user's Emacs: update the component yourself"))
          ((and :file (guard (stringp value)))
           (agent-workspace-remote--crew-inside "file" value folder place))
          ((and :url (guard (stringp value)))
           (unless (string-match-p "\\`https?://" value)
             (agent-workspace-remote--crew-refuse "agent-ui: url %s: only an http or https address" value)))
          ((and :files (guard (or (vectorp value) (consp value))))
           (agent-workspace-remote--crew-check-files value dir place))
          ((and :diff (guard (stringp value)))
           (agent-workspace-remote--crew-check-diff value dir place)))
     (agent-workspace-remote--crew-check-value value place))))

(defun agent-workspace-remote--crew-check-value (value place)
  "A user error if VALUE, of Agent UI's JSON, may do more than show something.
That's a source, anywhere in it, or a path that isn't in PLACE."
  (cond ((agent-workspace-remote--crew-object-p value)
         (agent-workspace-remote--crew-check-object value place))
        ((vectorp value)
         (mapc (lambda (part) (agent-workspace-remote--crew-check-value part place)) value))))

(defun agent-workspace-remote--crew-check-json (request input folder)
  "A user error if the JSON of REQUEST, agent-ui's, isn't only to show something.
It's in REQUEST's words, or in INPUT, a file, or nil.  Its paths have to be in
FOLDER."
  (let* ((operation (plist-get request :operation))
         (words (plist-get request :words))
         (texts (cond ((member operation '("show" "batch" "render")) words)
                      ((member operation '("update" "append")) (cdr words))))
         (place (agent-workspace-remote--crew-place folder)))
    (when (and input (member operation '("show" "batch" "render" "update" "append")))
      (push (with-temp-buffer
              (let ((coding-system-for-read 'utf-8-unix)) (insert-file-contents input))
              (buffer-string))
            texts))
    (dolist (text texts)
      (unless (string-empty-p (string-trim text))
        (agent-workspace-remote--crew-check-value
         (agent-workspace-remote--crew-json text) place)))))

;; ====== THE REQUEST ======

(defun agent-workspace-remote--crew-check (command items input folder deny)
  "A user error if ITEMS, the arguments of COMMAND, aren't an agent's to give.
Else the operation they ask for, nil for COMMAND's own help.  ITEMS as
`agent-workspace-remote--crew-read' has them; INPUT the file with what the
command reads, or nil; FOLDER the agent's worktree here; DENY what its session
is denied, rules."
  (when-let* ((request (agent-workspace-remote--crew-parse command items)))
    (agent-workspace-remote--crew-check-deny command items request deny)
    (when (equal command "agent-ui")
      (agent-workspace-remote--crew-check-json request input folder))
    (plist-get request :operation)))

(defun agent-workspace-remote--crew-request (pid folder input command texts)
  "What to run for the request of an agent on a machine, as lines.
A user error if it isn't its to make.  PID is the command that carries the
agent, a text, and FOLDER where it runs.  COMMAND, TEXTS, its arguments
\(\"=TEXT\" or \"@FILE\"), and INPUT, the file with what it reads or empty, are
the request's.  The lines: the program; the folder to run it in; \"bring\" if
the agent's work has to come back first, or \"worktree\" if its worktree of
another repository has to, and is sent there after, else an empty one; the
folder of those worktrees; and that one of them, or empty."
  (let* ((agent (agent-workspace-caller (string-to-number pid)))
         (folder (directory-file-name (or (and agent (agent-workspace-agent-worktree agent)) folder)))
         (items (mapcar (lambda (text) (cons (if (string-prefix-p "@" text) 'file 'text) (substring text 1))) texts))
         (operation (agent-workspace-remote--crew-check
                     command items (and (not (string-empty-p input)) input)
                     folder (agent-workspace-session-deny agent)))
         (operation (and (equal command "agent-workspace") operation))
         ;; One of its role's, whether it's there yet or not.
         (worktree (and agent (equal operation "repository")
                        (when-let* ((name (car (plist-get (agent-workspace-remote--crew-parse command items) :words))))
                          (agent-workspace-repository-worktree agent name)))))
    (list (pcase command
            ("agent-workspace" agent-workspace-command)
            ("agent-ui" agent-ui-command)
            (_ command))
          (expand-file-name folder)
          (cond ((equal operation "finish") "bring") (worktree "worktree") (t ""))
          (if agent (agent-workspace-remote--others agent) "")
          (if worktree (directory-file-name worktree) ""))))

(defun agent-workspace-remote--crew-there (pid files)
  "Write each of FILES as FILE.there, its folders those of the agent's machine.
FILES have what a command answered the agent that PID, a text, carries."
  (let ((agent (or (agent-workspace-caller (string-to-number pid)) (user-error "No agent asked")))
        (coding-system-for-read 'utf-8-unix)
        (coding-system-for-write 'utf-8-unix))
    (dolist (file files)
      (let ((text (with-temp-buffer (insert-file-contents file) (buffer-string))))
        (write-region (agent-workspace-place-text agent text) nil (concat file ".there") nil 'silent)))))

(defun agent-workspace-remote--crew-packages ()
  "The commands of the crew whose files an agent on a machine reads too, as lines.
Each a name and the folder that has its bin/, skills/ and docs/ here."
  (cl-loop for (name . command) in `(("agent-workspace" . ,agent-workspace-command) ("agent-ui" . ,agent-ui-command))
           collect (format "%s %s" name
                           (directory-file-name
                            (expand-file-name "../" (file-name-directory (expand-file-name command)))))))

(provide 'agent-workspace-remote-crew)

;;; agent-workspace-remote-crew.el ends here
