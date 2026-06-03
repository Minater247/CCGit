local Help = {}

Help.text = [=[usage: git <command> [<args>]

Common commands:
  clone <url> [dir]        Clone a public HTTP(S) repository
  fetch [remote|url]       Download objects and refs
  pull [remote]            Fetch and fast-forward current branch
  push [remote] [refspec]  Update remote refs over HTTP(S)
  ls-remote <url>          List refs from a remote repository
  credential <action>      Fill, approve, or reject stored credentials
  remote [-v]              Manage configured remotes
  init [dir]               Create an empty repository
  init-db [dir]            Alias for init
  add [-A|--all] [path...] Add file contents to the local index
  stage [path...]          Alias for add
  commit -m <msg> [-a]     Record indexed changes
  status                   Show working tree status
  diff                     Show tracked working tree changes
  log [-N]                 Show commit history
  whatchanged              Show commits with raw changed paths
  branch [name [start]]    List or create branches
  branch -d <name>         Delete a branch
  checkout <rev|branch>    Move HEAD and update the working tree
  checkout -b <name> [rev] Create and switch to a branch
  switch <branch>          Alias for checkout <branch>
  reset --hard <rev>       Move HEAD and update the working tree
  restore <path...>        Restore working tree files from the index or a tree
  rm [--cached] <path...>  Remove files from the working tree and index
  mv <src> <dst>           Move or rename a tracked file
  clean [-n|-f]            Remove untracked files
  apply [opts] <patch>     Apply a unified patch
  rev-parse [rev]          Resolve a revision
  rev-list [rev]           List commits reachable from a revision
  show-ref                 List refs
  show [rev]               Show an object or commit
  tag [name [rev]]         List or create lightweight tags
  cat-file (-t|-s|-p) obj  Inspect an object
  ls-tree [-r] <tree>      List tree contents
  ls-files [-s]            List indexed files
  hash-object [-w] <file>  Compute object IDs
  checkout-index [opts]    Copy files from the index
  read-tree <tree>         Read a tree into the index
  write-tree               Create a tree from the index
  mktree                   Build a tree object from stdin
  mktag                    Build an annotated tag object from stdin
  commit-tree <tree> -m m  Create a commit object
  update-index [opts] path  Register file contents in the index
  diff-tree <a> <b>        Compare tree objects
  diff-index <tree>        Compare a tree to the index/worktree
  diff-files               Compare index to working tree
  update-ref <ref> <rev>   Update a ref
  symbolic-ref <name>      Read or write symbolic refs
  for-each-ref             List refs with optional formatting
  grep <pattern>           Search tracked files
  check-ignore <path...>   Test gitignore rules
  check-attr <attr> -- p   Display gitattributes values
  check-mailmap <contact>  Resolve contacts through mailmap
  notes [subcommand]       Add, show, list, or remove object notes
  replace [opts] a b       Create, list, or delete replace refs
  name-rev <commit>        Find symbolic names for commits
  show-branch --list       Show branch heads
  unpack-file <blob>       Write a blob to a temporary file
  cherry [-v] up head      Find commits not applied upstream
  shortlog [rev]           Summarize commit subjects
  count-objects            Count loose objects
  merge-base <a> <b>       Find a common ancestor
  merge-file <a> <b> <c>   Run a three-way file merge
  merge <rev>              Merge another branch or commit
  rebase <upstream>        Replay current commits onto another commit
  cherry-pick <rev>        Apply an existing commit
  revert <rev>             Revert an existing commit
  stash [push|pop|list]    Save and restore local changes
  describe [--always]      Describe a commit by exact tag
  archive --output <file>  Create a tar archive from a tree
  get-tar-commit-id       Read commit ID from tar archive stdin
  config [key [value]]     Get or set repository config
  reflog [show|delete]     Manage ref logs
  check-ref-format <ref>   Validate a ref name
  fsck                     Verify reachable objects
  fsck-objects             Alias for fsck
  verify-commit <commit>   Validate commit objects
  verify-tag <tag>         Validate annotated tag objects
  prune [-n|-v]            Remove unreachable loose objects
  pack-refs [--all]        Pack refs into packed-refs
  update-server-info       Write dumb HTTP info files
  stripspace               Clean whitespace from stdin
  interpret-trailers       Add or parse commit-message trailers
  var <name>               Show Git logical variables
  fmt-merge-msg            Produce a merge commit message
  column                   Display stdin in columns
  mailsplit                Split mbox or Maildir messages
  mailinfo                 Extract patch and authorship from mail
  show-index               Show pack index contents from stdin
  verify-pack              Validate packed Git objects
  prune-packed             Remove loose objects also in packs
  unpack-objects           Unpack objects from stdin pack data
  help [command]           Show help

Submodules, pack compaction, patch mailbox/email, and full flag parity for partial command surfaces are not implemented yet.]=]

function Help.print()
    print(Help.text)
end

return Help
