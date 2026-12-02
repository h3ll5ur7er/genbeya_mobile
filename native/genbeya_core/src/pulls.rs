//! What pull requests need from Git ([[GM-19]]): the change ID, as desktop
//! computes it in `access/git/pull-access.ts`.
//!
//! Desktop runs `git diff --no-color --no-ext-diff --no-textconv
//! --no-renames --unified=3 <base> <head> -- . ':(exclude,glob)<pulls>/*.md'`
//! (with `-c core.quotepath=false`), decodes the output as UTF-8 with
//! replacement characters, drops the lines starting with `@@` and `index `,
//! and hashes the rest joined by newlines. Here libgit2 makes the same
//! patch: its diff is Git's xdiff, with Git's defaults switched on (the
//! indent heuristic), the same headers, and the pull request files left
//! out as the pathspec does.

use std::path::Path;

use git2::{Delta, DiffOptions, Patch, Repository};
use sha2::{Digest, Sha256};

use crate::git::Result;

/// Whether `path` is a pull request file of `folder`: a Markdown file
/// directly in it, as `:(exclude,glob)<folder>/*.md` matches (`*` stops at
/// `/`; the case counts).
fn is_pull_file(path: &str, folder: &str) -> bool {
    let Some(rest) = path.strip_prefix(folder).and_then(|r| r.strip_prefix('/')) else {
        return false;
    };
    !rest.contains('/') && rest.ends_with(".md")
}

/// A path as Git prints it in a patch header with `core.quotepath=false`
/// (`quote_c_style`): as it is, unless it holds `"`, `\` or a control
/// character; then in quotes with C escapes, the prefix inside them.
fn quoted(prefix: &str, path: &[u8]) -> Vec<u8> {
    let needs = path.iter().any(|&b| b == b'"' || b == b'\\' || b < 0x20 || b == 0x7f);
    let mut out = Vec::new();
    if !needs {
        out.extend_from_slice(prefix.as_bytes());
        out.extend_from_slice(path);
        return out;
    }
    out.push(b'"');
    out.extend_from_slice(prefix.as_bytes());
    for &b in path {
        match b {
            b'"' => out.extend_from_slice(b"\\\""),
            b'\\' => out.extend_from_slice(b"\\\\"),
            7 => out.extend_from_slice(b"\\a"),
            8 => out.extend_from_slice(b"\\b"),
            9 => out.extend_from_slice(b"\\t"),
            10 => out.extend_from_slice(b"\\n"),
            11 => out.extend_from_slice(b"\\v"),
            12 => out.extend_from_slice(b"\\f"),
            13 => out.extend_from_slice(b"\\r"),
            b if b < 0x20 || b == 0x7f => out.extend_from_slice(format!("\\{b:03o}").as_bytes()),
            b => out.push(b),
        }
    }
    out.push(b'"');
    out
}

fn mode(mode: git2::FileMode) -> String {
    format!("{:06o}", i32::from(mode))
}

/// The patch Git prints for `base..head`, without the pull request files of
/// `exclude`. The hunks are libgit2's (Git's xdiff); the file headers are
/// written here as Git writes them, which libgit2 doesn't quite: it quotes
/// every path with bytes over 127, leaves out the tab Git puts after a
/// name with a space, and prints `---` and `+++` for a file without hunks.
pub fn change_patch(dir: &Path, base: &str, head: &str, exclude: Option<&str>) -> Result<Vec<u8>> {
    let repo = Repository::open(dir)?;
    let base = repo.revparse_single(base)?.peel_to_tree()?;
    let head = repo.revparse_single(head)?.peel_to_tree()?;
    let mut options = DiffOptions::new();
    options.context_lines(3).interhunk_lines(0).indent_heuristic(true);
    // Renames stay a deletion and an addition (`--no-renames`): no find_similar.
    let diff = repo.diff_tree_to_tree(Some(&base), Some(&head), Some(&mut options))?;
    let mut out = Vec::new();
    for index in 0..diff.deltas().len() {
        let Some(patch) = Patch::from_diff(&diff, index)? else { continue };
        let delta = patch.delta();
        let old_path = delta.old_file().path_bytes().unwrap_or_default();
        let new_path = delta.new_file().path_bytes().unwrap_or_default();
        if let Some(folder) = exclude {
            let path = if new_path.is_empty() { old_path } else { new_path };
            if is_pull_file(&String::from_utf8_lossy(path), folder) {
                continue;
            }
        }
        let a = quoted("a/", old_path);
        let b = quoted("b/", new_path);
        out.extend_from_slice(b"diff --git ");
        out.extend_from_slice(&a);
        out.push(b' ');
        out.extend_from_slice(&b);
        out.push(b'\n');
        let (old_mode, new_mode) = (delta.old_file().mode(), delta.new_file().mode());
        let (added, deleted) = (delta.status() == Delta::Added, delta.status() == Delta::Deleted);
        if added {
            out.extend_from_slice(format!("new file mode {}\n", mode(new_mode)).as_bytes());
        } else if deleted {
            out.extend_from_slice(format!("deleted file mode {}\n", mode(old_mode)).as_bytes());
        } else if old_mode != new_mode {
            out.extend_from_slice(format!("old mode {}\nnew mode {}\n", mode(old_mode), mode(new_mode)).as_bytes());
        }
        let label = |valid: bool, quoted: &[u8]| -> Vec<u8> {
            if valid { quoted.to_vec() } else { b"/dev/null".to_vec() }
        };
        let (la, lb) = (label(!added, &a), label(!deleted, &b));
        if delta.flags().is_binary() {
            out.extend_from_slice(b"Binary files ");
            out.extend_from_slice(&la);
            out.extend_from_slice(b" and ");
            out.extend_from_slice(&lb);
            out.extend_from_slice(b" differ\n");
            continue;
        }
        if patch.num_hunks() == 0 {
            continue;
        }
        // Git puts a tab after a name with a space, so patch(1) reads it whole.
        let tab = |valid: bool, path: &[u8]| if valid && path.contains(&b' ') { "\t" } else { "" };
        out.extend_from_slice(b"--- ");
        out.extend_from_slice(&la);
        out.extend_from_slice(tab(!added, old_path).as_bytes());
        out.extend_from_slice(b"\n+++ ");
        out.extend_from_slice(&lb);
        out.extend_from_slice(tab(!deleted, new_path).as_bytes());
        out.push(b'\n');
        for h in 0..patch.num_hunks() {
            let (hunk, lines) = patch.hunk(h)?;
            out.extend_from_slice(hunk.header());
            for l in 0..lines {
                let line = patch.line_in_hunk(h, l)?;
                if matches!(line.origin(), ' ' | '+' | '-') {
                    out.push(line.origin() as u8);
                }
                out.extend_from_slice(line.content());
            }
        }
    }
    Ok(out)
}

/// The change ID of `base..head`: desktop's `changeId`.
pub fn change_id(dir: &Path, base: &str, head: &str, exclude: Option<&str>) -> Result<String> {
    let patch = change_patch(dir, base, head, exclude)?;
    Ok(change_id_of(&patch))
}

/// The change ID of a patch as `git diff` printed it.
pub fn change_id_of(patch: &[u8]) -> String {
    let text = String::from_utf8_lossy(patch);
    let kept: Vec<&str> = text
        .split('\n')
        .filter(|line| !line.starts_with("@@") && !line.starts_with("index "))
        .collect();
    let digest = Sha256::digest(kept.join("\n").as_bytes());
    digest.iter().map(|b| format!("{b:02x}")).collect()
}

/// The best common ancestor of `a` and `b`, as `git merge-base` names it.
pub fn merge_base(dir: &Path, a: &str, b: &str) -> Result<Option<String>> {
    let repo = Repository::open(dir)?;
    let a = repo.revparse_single(a)?.peel_to_commit()?.id();
    let b = repo.revparse_single(b)?.peel_to_commit()?.id();
    match repo.merge_base(a, b) {
        Ok(base) => Ok(Some(base.to_string())),
        Err(e) if e.code() == git2::ErrorCode::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}
