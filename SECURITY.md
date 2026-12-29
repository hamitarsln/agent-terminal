# Security

The terminal's promise is that a sentence never makes it do something it should not: run a command outside its job table, change a file the sentence did not name without asking, touch the home folder, or read a name as shell. The checks are listed in the README under *How it works*.

If you find a way around one of them (a sentence, a file name, a model answer), please report it privately through a [security advisory](https://github.com/hamitarsln/agent-terminal/security/advisories/new) instead of an issue. Include the sentence, the folder's contents and the show-steps output. We will answer within a week, fix it, add the case to `model/eval-hard.jsonl` and credit you unless you ask us not to.

A wrong answer that only waits on the prompt, or that runs something harmless like `ls`, is not a security issue: use the *Wrong answer* issue form.
