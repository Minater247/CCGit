# CCGit

It's `git` for ComputerCraft!

<img width="1512" height="982" alt="Screenshot 2026-06-03 at 4 18 48 PM" src="https://github.com/user-attachments/assets/b071d055-f73a-4b79-a3e8-24d9eadce2a6" />

Handles HTTP/S repositories and most `git` commands.

This repository was initialized and all work has been done with this project!

> If you want a text editor just as powerful to match, check out my Neovim clone for CC, [CCVim](https://github.com/Minater247/CCVim/tree/rewrite-2026)!

## Installation

```
wget https://raw.githubusercontent.com/Minater247/CCGit/refs/heads/main/git_installer.lua

git_installer
```

It installs by default in `/git`. Pass `--dir` to choose another directory.


## Supported Commands

Big list, so I left it for the end:

| Command | Supported Flags | Unsupported Flags | Notes |
| ------- | --------------- | ----------------- | ----- |
| `add` | `-A`, `--all` |  | `-p`, `--patch`, `-i`, `--interactive`, `--chmod`, `--intent-to-add`, `--sparse`, `--refresh`, `--pathspec-from-file`, `--pathspec-file-nul` not yet implemented |
| `apply` | `--check`, `--cached`, `--index`, `-R`, `--reverse` |  | `--3way`, `--reject`, `--whitespace`, `--include`, `--exclude`, `--recount`, `--binary`, `--unsafe-paths`, `-p`, `--directory` not yet implemented |
| `archive` | `-o`, `--output`, `--output=<file>` |  | `--format`, `--prefix`, `--worktree-attributes`, `--remote`, `--exec`, `--add-file`, `--add-virtual-file`, path filtering, compression formats not yet implemented |
| `branch` | `--show-current`, `-a`, `--all`, `-r`, `--remotes`, `-v`, `-vv`, `--verbose`, `-q`, `--quiet`, `-f`, `--force`, `-l`, `--list`, `-i`, `--ignore-case`, `-d`, `--delete`, `-D`, `-m`, `--move`, `-M`, `-c`, `--copy`, `-C`, `-t`, `--track`, `-u`, `--set-upstream-to`, `--set-upstream-to=<upstream>`, `--unset-upstream`, `--contains`, `--contains=<commit>`, `--no-contains`, `--no-contains=<commit>`, `--merged`, `--merged=<commit>`, `--no-merged`, `--no-merged=<commit>`, `--points-at`, `--points-at=<object>`, `--format`, `--format=<format>`, `--sort`, `--sort=<key>`, `--abbrev`, `--abbrev=<n>`, `--no-abbrev`, `--omit-empty`, `--color`, `--color=<when>`, `--no-color`, `--column`, `--column=<opts>`, `--no-column`, `--create-reflog`, `--no-create-reflog`, `--recurse-submodules`, `--no-recurse-submodules`, `--edit-description`, `--no-edit-description` |  | submodule recursion, branch descriptions, full display parity, full filtering parity, full sort parity not yet implemented |
| `cat-file` | `-t`, `-s`, `-p` |  | `--batch`, `--batch-check`, `--batch-command`, `--filters`, `--textconv`, `--path`, `--allow-unknown-type`, `--buffer`, `--unordered`, object-format options not yet implemented |
| `check-attr` | `-a`, `--all`, `--stdin`, `-z`, `--cached`, `--` |  | attribute macros, attribute source parity, full pathspec behavior not yet implemented |
| `check-ignore` | `-v`, `--verbose`, `-n`, `--non-matching`, `--no-index`, `--stdin`, `-z`, `-q`, `--quiet` |  | full pathspec behavior, full exclude precedence parity not yet implemented |
| `check-mailmap` | `--stdin`, `--mailmap-file`, `--mailmap-file=<file>` |  | `--mailmap-blob`, full mailmap parsing parity not yet implemented |
| `check-ref-format` |  |  | `--branch`, `--normalize`, `--allow-onelevel`, `--refspec-pattern` not yet implemented |
| `checkout` | `-b` |  | path checkout, `--orphan`, `--detach`, `--conflict`, `--merge`, `--force`, `--track`, `--recurse-submodules`, `--pathspec-from-file`, `--pathspec-file-nul` not yet implemented |
| `checkout-index` | `-a`, `--all`, `-f`, `--force`, `--prefix=<prefix>`, `--` |  | `--stdin`, `-z`, `--temp`, `--stage`, `--index`, `--quiet` not yet implemented |
| `cherry` | `-v` |  | full rev/list formatting parity not yet implemented |
| `cherry-pick` | `-n`, `--no-commit` |  | sequencer state, conflict parity, `--strategy`, `--strategy-option`, `--cleanup`, `--signoff`, `--rerere-autoupdate`, `--mainline`, `--continue`, `--abort`, `--skip` not yet implemented |
| `clean` | `-f`, `--force`, `-n`, `--dry-run` |  | `-d`, `-x`, `-X`, `-i`, `--interactive`, `-q`, `--quiet`, `-e`, pathspec filtering not yet implemented |
| `clone` |  | SSH remotes | `--depth`, `--bare`, `--mirror`, `--branch`, `--single-branch`, `--filter`, `--template`, `--recurse-submodules`, `--separate-git-dir`, `--origin`, `--config`, `--shallow-*`, `--jobs` not yet implemented |
| `column` | `--mode`, `--mode=<mode>`, `--no-mode`, `--raw-mode`, `--width`, `--width=<n>`, `--no-width`, `--indent`, `--indent=<text>`, `--no-indent`, `--nl`, `--nl=<text>`, `--no-nl`, `--padding`, `--padding=<n>`, `--no-padding`, `--command`, `--command=<name>`, `--no-command` |  | config-driven command modes, full layout parity not yet implemented |
| `commit` | `-m`, `--message`, `-a`, `--all`, `--allow-empty` | GPG signing | editor messages, `--template`, `--cleanup`, `--amend`, `--fixup`, `--squash`, `--signoff`, pathspec commits, hooks, `--allow-empty-message`, `--no-verify` not yet implemented |
| `commit-tree` | `-p`, `-m` | GPG signing | `-F` not yet implemented |
| `config` | `--global`, `--local`, `--no-global`, `--no-local`, `-f`, `--file`, `--file=<file>`, `--list`, `-l`, `--get`, `--get-all`, `--get-regexp`, `--get-colorbool`, `--add`, `--replace-all`, `--unset`, `--unset-all`, `--rename-section`, `--remove-section`, `--includes`, `--no-includes`, `--all`, `--regexp`, `--regexp=<pattern>`, `--fixed-value`, `--name-only`, `--show-origin`, `--show-scope`, `--show-names`, `-z`, `--null`, `--bool`, `--int`, `--bool-or-int`, `--bool-or-str`, `--path`, `--expiry-date`, `-t`, `--type`, `--type=<type>`, `--value`, `--value=<pattern>`, `--default`, `--default=<value>`, `--url`, `--url=<url>`, `--comment`, `--comment=<text>`, `--append` | `--system` | `--worktree`, `--blob`, `--edit`, complete type canonicalization, full URL matching parity, all native command forms not yet implemented |
| `count-objects` |  |  | `-v`, `--verbose`, `-H`, `--human-readable` not yet implemented |
| `credential` |  |  | external credential helpers not yet implemented |
| `describe` | `--always` |  | `--abbrev`, `--all`, `--tags`, `--dirty`, `--broken`, `--contains`, `--candidates`, `--exact-match`, `--long`, `--match`, `--exclude` not yet implemented |
| `diff` | `--name-only`, `--name-status`, `--stat`, `--full-index`, `--abbrev=<n>`, `--color`, `--color=<when>`, `--no-color`, `--`, `--cached`, `--staged` | External diff tools | rename detection, `--word-diff`, `--diff-algorithm`, `--pathspec-from-file`, `--pathspec-file-nul`, binary patches, submodule modes, full formatting flags not yet implemented |
| `diff-files` | `--name-only`, `--name-status`, `--no-commit-id`, `--cached`, `--staged`, `-r`, `--raw` |  | `--exit-code`, `--quiet`, full raw/diff formatting flags not yet implemented |
| `diff-index` | `--name-only`, `--name-status`, `--no-commit-id`, `--cached`, `--staged`, `-r`, `--raw` |  | `--exit-code`, `--quiet`, full raw/diff formatting flags not yet implemented |
| `diff-tree` | `--name-only`, `--name-status`, `--no-commit-id`, `--cached`, `--staged`, `-r`, `--raw` |  | `--exit-code`, `--quiet`, full raw/diff formatting flags not yet implemented |
| `fetch` |  | SSH remotes | `--prune`, `--tags`, `--no-tags`, `--depth`, `--deepen`, `--shallow-*`, `--filter`, `--refmap`, `--all`, `--multiple`, `--negotiation-tip`, `--atomic`, `--dry-run` not yet implemented |
| `fmt-merge-msg` | `-m`, `--message`, `--message=<text>`, `--no-message`, `--into-name`, `--into-name=<branch>`, `--log`, `--log=<n>`, `--summary`, `--summary=<n>`, `--no-log`, `--no-summary`, `-F`, `--file`, `--file=<file>` |  | full config interactions, octopus message parity, details parity not yet implemented |
| `for-each-ref` | `--format=<format>` |  | `--sort`, `--count`, `--shell`, `--perl`, `--python`, `--tcl`, `--merged`, `--no-merged`, `--contains`, `--no-contains`, `--points-at`, full format atoms not yet implemented |
| `fsck` |  |  | `--strict`, `--connectivity-only`, `--dangling`, `--no-dangling`, `--lost-found`, `--unreachable`, pack diagnostics, full native flags not yet implemented |
| `fsck-objects` |  |  | same missing behavior as `fsck` |
| `get-tar-commit-id` |  |  |  |
| `grep` | `--color`, `--color=<when>`, `--no-color` |  | `-E`, `-G`, `-F`, `-P`, `-n`, `--line-number`, `-C`, `-A`, `-B`, `--cached`, `--untracked`, `--no-index`, `-I`, `--text`, pathspec filtering not yet implemented |
| `hash-object` | `-w`, `--stdin`, `-t` |  | `--stdin-paths`, `--path`, `--no-filters`, `--literally`, object-format options not yet implemented |
| `help` |  |  | per-command help, man pages, formatted help not yet implemented |
| `init` |  |  | `--bare`, `--shared`, `--separate-git-dir`, `--object-format`, `--initial-branch`, `--template`, `--quiet` not yet implemented |
| `init-db` |  |  | same missing behavior as `init` |
| `interpret-trailers` | `--trailer`, `--trailer=<trailer>`, `--if-exists`, `--if-exists=<action>`, `--only-trailers`, `--parse` |  | `--if-missing`, `--where`, `--unfold`, `--no-divider`, `--only-input`, `--trim-empty`, config-driven trailer rules not yet implemented |
| `log` | `-<n>`, `-n`, `-n<n>`, `--max-count`, `--max-count=<n>`, `--oneline`, `--format`, `--format=<format>`, `--color`, `--color=<when>`, `--no-color` |  | revision walking options, `--graph`, `--decorate`, path limiting, date formats, pretty formats, diff output flags not yet implemented |
| `ls-files` | `-s`, `--stage` |  | `-d`, `--deleted`, `-m`, `--modified`, `-o`, `--others`, `-i`, `--ignored`, `-u`, `--unmerged`, `-k`, `--killed`, `--debug`, `--eol`, `--format`, pathspec filtering not yet implemented |
| `ls-remote` |  | SSH remotes | `--heads`, `--tags`, `--refs`, `--symref`, `--sort`, `--exit-code`, `--upload-pack`, `--server-option`, pattern filtering not yet implemented |
| `ls-tree` | `-r`, `--name-only`, `--name-status` |  | `-l`, `--long`, `--object-only`, `--abbrev`, `--format`, `--full-name`, `--full-tree`, `-d`, pathspec filtering not yet implemented |
| `mailinfo` | `-k`, `-b`, `-m`, `--message-id`, `--no-message-id`, `--scissors`, `--no-scissors`, `-u`, `-n`, `--encoding`, `--encoding=<encoding>`, `--quoted-cr`, `--quoted-cr=<action>` |  | full charset conversion, full patch cleanup, in-body headers, full mail parsing parity not yet implemented |
| `mailsplit` | `-b`, `--keep-cr`, `--mboxrd`, `-o`, `-o<dir>`, `-d`, `-d<n>`, `-f`, `-f<n>`, `--` |  | full mbox compatibility, full Maildir edge-case parity not yet implemented |
| `merge` | `--no-commit` |  | `--strategy`, `--strategy-option`, `--ff`, `--no-ff`, `--ff-only`, `--squash`, `--abort`, `--continue`, `--rerere-autoupdate`, `--signoff`, octopus merges not yet implemented |
| `merge-base` |  |  | multiple commits, `--all`, `--octopus`, `--is-ancestor`, `--independent`, `--fork-point` not yet implemented |
| `merge-file` | `-p`, `--stdout`, `--object-id`, `--ours`, `--theirs`, `--union`, `-L`, `-q`, `--quiet` |  | `--diff3`, `--zdiff3`, `--marker-size`, full marker label parity not yet implemented |
| `mktag` |  |  | full validation parity, full error parity not yet implemented |
| `mktree` | `-z`, `--missing` |  | `--batch`, full input validation parity not yet implemented |
| `mv` |  |  | `-f`, `--force`, `-n`, `--dry-run`, `-k`, sparse behavior, submodules, pathspec edge cases not yet implemented |
| `name-rev` | `--tags`, `--name-only`, `--all`, `--always` |  | `--stdin`, `--annotate-stdin`, `--refs`, `--exclude`, `--undefined`, `--no-undefined` not yet implemented |
| `notes` | `--ref`, `--ref=<ref>`, `-m`, `-m<message>`, `-f`, `--force` |  | `copy`, `merge`, `prune`, `get-ref`, `-F`, `-C`, `-c`, `--reuse-message`, `--reedit-message`, `--allow-empty` not yet implemented |
| `pack-refs` | `--all`, `--no-prune`, `--auto`, `--include`, `--include=<pattern>`, `--exclude`, `--exclude=<pattern>`, `--no-include`, `--no-exclude` |  | full pruning parity, full include/exclude parity, packed-refs edge-case parity not yet implemented |
| `prune` | `-n`, `--dry-run`, `-v`, `--verbose` |  | `--expire`, `--progress`, packed-object interactions not yet implemented |
| `prune-packed` | `-n`, `--dry-run`, `--no-dry-run`, `-q`, `--quiet`, `--no-quiet` |  | full native output parity, pack edge-case parity not yet implemented |
| `pull` |  | SSH remotes | merge options, rebase options, pruning options, tag options, depth options, conflict parity not yet implemented |
| `push` | `-f`, `--force`, `-u`, `--set-upstream`, `-d`, `--delete`, `--repo`, `--repo=<repository>` | SSH remotes | `--atomic`, `--porcelain`, `--tags`, `--all`, `--mirror`, `--force-with-lease`, `--push-option`, `--signed`, `--dry-run`, progress flags, full refspec forms not yet implemented |
| `read-tree` | `-u`, `--reset`, `--prefix=<prefix>` |  | `-m`, `--index-output`, `--empty`, `--exclude-per-directory`, `--recurse-submodules`, `--no-sparse-checkout` not yet implemented |
| `rebase` | `--abort` |  | `--continue`, `--skip`, `--interactive`, `--merge`, `--apply`, `--autosquash`, `--onto`, `--root`, `--fork-point`, `--autostash`, `--update-refs` not yet implemented |
| `reflog` | `--rewrite`, `--updateref`, `--dry-run`, `-n`, `--verbose`, `--expire`, `--expire=<time>`, `--expire-unreachable`, `--expire-unreachable=<time>`, `--stale-fix`, `--all`, `--single-worktree` |  | full date parsing, worktree handling, full reachability parity, full output parity not yet implemented |
| `remote` | `-v`, `--verbose` |  | `rename`, `set-url`, `get-url`, `prune`, `update`, `show`, `set-head`, `set-branches`, remote groups not yet implemented |
| `replace` | `-f`, `--force`, `-d`, `--delete`, `-l`, `--list`, `--format`, `--format=<format>` |  | `--edit`, `--graft`, `--convert-graft-file`, raw replacement creation, object-type replacement creation not yet implemented |
| `reset` | `--hard` |  | `--soft`, `--mixed`, `--merge`, `--keep`, `--patch`, path reset, `--recurse-submodules` not yet implemented |
| `restore` | `--staged`, `--source`, `--source=<tree>` |  | `--patch`, `--worktree`, conflict flags, `--recurse-submodules`, `--overlay`, `--pathspec-from-file`, `--pathspec-file-nul` not yet implemented |
| `rev-list` | `--all`, `-n`, `-n<n>`, `--max-count`, `--max-count=<n>` |  | revision range algebra, ordering flags, path limiting, filters, object traversal modes, bisect flags not yet implemented |
| `rev-parse` | `--short`, `--short=<n>` |  | repository query flags, path query flags, parseopt modes, `--verify`, `--quiet`, `--abbrev-ref`, `--symbolic`, `--symbolic-full-name` not yet implemented |
| `revert` | `-n`, `--no-commit` |  | `--continue`, `--abort`, `--skip`, `--strategy`, `--strategy-option`, `--cleanup`, `--mainline`, `--signoff`, `--rerere-autoupdate` not yet implemented |
| `rm` | `--cached` |  | `-f`, `--force`, `-n`, `--dry-run`, `-r`, `--recursive`, `--sparse`, `--ignore-unmatch`, `--pathspec-from-file`, `--pathspec-file-nul` not yet implemented |
| `shortlog` |  |  | `-n`, `--numbered`, `-s`, `--summary`, `-e`, `--email`, `--group`, `--format`, `--wrap`, revision filtering, path filtering not yet implemented |
| `show` | `--color`, `--color=<when>`, `--no-color` |  | pretty formats, decoration, diff options, path limiting, notes options not yet implemented |
| `show-branch` | `--list` |  | graph comparison, `--merge-base`, `--independent`, `--topics`, reflog selectors not yet implemented |
| `show-index` | `--object-format`, `--object-format=sha1` |  | non-SHA-1 object formats not yet implemented |
| `show-ref` |  |  | `--heads`, `--tags`, `--verify`, `--exists`, `--exclude-existing`, `--dereference`, `--hash`, `--abbrev` not yet implemented |
| `stage` | `-A`, `--all` |  | same missing behavior as `add` |
| `stash` |  |  | `--include-untracked`, `--all`, pathspec filtering, messages, index preservation, `branch`, `create`, `store`, `export`, `import` not yet implemented |
| `status` | `-s`, `--short`, `--porcelain`, `--porcelain=<version>`, `-u`, `--untracked-files`, `-u<mode>`, `--untracked-files=<mode>` |  | branch/ahead-behind, ignored files, rename detection, column output, pathspec filtering, sparse modes, submodule modes not yet implemented |
| `stripspace` | `-s`, `--strip-comments`, `-c`, `--comment-lines` |  | full cleanup mode parity not yet implemented |
| `switch` |  |  | `-c`, `--create`, `-C`, `--force-create`, `--detach`, `--guess`, `--discard-changes`, `--merge`, `--conflict`, `--recurse-submodules` not yet implemented |
| `symbolic-ref` | `-q`, `--quiet`, `-d`, `--delete` |  | `--short`, `-m` not yet implemented |
| `tag` | `-l`, `--list`, `-d` | GPG signing | annotated tags, `-a`, `-m`, `-F`, `-f`, `--force`, sorting, filtering, formatting, `--contains`, `--merged`, `--points-at`, `--verify`, `--cleanup` not yet implemented |
| `unpack-file` |  |  |  |
| `unpack-objects` | `-n`, `-q`, `-r`, `--strict`, `--strict=<mode>` |  | full recovery diagnostics, full strict diagnostics, native progress behavior not yet implemented |
| `update-index` | `-q`, `--quiet`, `--refresh`, `--really-refresh`, `--force-write-index`, `--add`, `--no-add`, `--remove`, `--no-remove`, `--force-remove`, `--ignore-missing`, `--no-ignore-missing`, `--info-only`, `--no-info-only`, `--verbose`, `--no-verbose`, `--stdin`, `-z`, `--index-info`, `--cacheinfo`, `--chmod`, `--chmod=<mode>`, `--assume-unchanged`, `--no-assume-unchanged`, `--skip-worktree`, `--no-skip-worktree`, `--fsmonitor-valid`, `--no-fsmonitor-valid`, `--index-version`, `--index-version=<n>`, `--no-index-version`, `--show-index-version`, `-g`, `--again` | FSMonitor, split index, untracked cache | `--unmerged`, `--replace`, `--no-replace`, `--unresolve`, resolve-undo, unsupported index versions not yet implemented |
| `update-ref` | `-d` |  | `--stdin`, transactions, `--create-reflog`, `--no-deref`, symbolic refs, reflog messages not yet implemented |
| `update-server-info` |  |  | force/output parity, pack info edge cases not yet implemented |
| `var` |  |  | full native variable set, full config interactions not yet implemented |
| `verify-commit` |  | GPG signature verification | native output flags not yet implemented |
| `verify-pack` | `-v`, `--verbose`, `--no-verbose`, `-s`, `--stat-only`, `--no-stat-only`, `--object-format`, `--object-format=sha1`, `--` |  | non-SHA-1 object formats, full checksum diagnostics, packed delta reporting parity not yet implemented |
| `verify-tag` |  | GPG signature verification | native output flags not yet implemented |
| `version` |  |  |  |
| `whatchanged` | `-<n>`, `-n`, `-n<n>`, `--max-count`, `--max-count=<n>`, `--oneline`, `--format`, `--format=<format>`, `--color`, `--color=<when>`, `--no-color` |  | same missing behavior as `log`; raw changed path parity not yet implemented |
| `write-tree` |  |  | `--prefix`, `--missing-ok`, full validation parity not yet implemented |
