# Change ID

A request for Genbeya: compute a pull request's change ID the same way on every machine, whatever the user's Git configuration ([[GM-19]]).

## Why

The change ID (`changeId` in `src/access/git/pull-access.ts`) hashes `git diff` output, so a verdict stays valid across rebases. Genbeya runs that command with the user's own Git configuration, and some settings change the output, so two desktops can compute different IDs for the same change, and an approval looks stale on one of them. Tried with Git 2.43 on one small change (2026-12-02):

| Setting | Changes the ID |
| --- | --- |
| `diff.noprefix=true` | yes: headers lose `a/` and `b/` |
| `diff.suppressBlankEmpty=true` | yes: empty context lines lose their space |
| `diff.orderFile=<file>` | yes: files come in another order |
| `diff.algorithm` (`histogram`, `patience`, `minimal`), `diff.indentHeuristic=false` | not on that change; they can place hunks differently on others |
| `diff.mnemonicPrefix`, `diff.context`, `diff.relative`, `color.ui` | no (or already overridden) |

The mobile app computes the ID with libgit2 and Git's defaults, and matches `git diff` with no such settings byte for byte (`native/genbeya_core/tests/change_id.rs`: edits, binary and empty files, modes, symlinks, submodules, every kind of path, attributes, and 150 random edits). A desktop with one of these settings can disagree with it, and with other desktops.

## Change

Pin what affects the output in `changeId`'s command, so it is Git's defaults everywhere:

```ts
"-c", "diff.noprefix=false",
"-c", "diff.mnemonicPrefix=false",
"-c", "diff.suppressBlankEmpty=false",
"-c", "diff.orderFile=",
"-c", "diff.algorithm=myers",
"-c", "diff.indentHeuristic=true",
"diff", "--src-prefix=a/", "--dst-prefix=b/", ...
```

(`-c diff.orderFile=` with an empty value turns it off; `--src-prefix` and `--dst-prefix` also cover `diff.srcPrefix` and `diff.dstPrefix`, which Git 2.45 added.) The IDs of changes made with default settings stay the same, so no approval goes stale.

## Test

`pull-access.spec.ts`: a repository whose local config sets each setting in the table; `changeId` gives the same ID as without them.
