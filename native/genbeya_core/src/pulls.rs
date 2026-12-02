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

/// A revision a verdict names, compared with the target: its commit, if
/// this clone has it, and the change it holds.
#[derive(Debug, Clone)]
pub struct ComparedRevision {
    pub revision: String,
    pub commit: Option<String>,
    pub change: Option<String>,
}

/// What merging a source into a target brings (desktop's `compareBranches`).
#[derive(Debug, Clone)]
pub struct PullComparison {
    pub head: Option<String>,
    pub target: Option<String>,
    /// Where they meet; None when this clone's history doesn't reach it.
    pub base: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub files: Vec<crate::git::ChangedFile>,
    pub change: Option<String>,
    pub revisions: Vec<ComparedRevision>,
    /// Whether merging conflicts; None when it can't be worked out.
    pub conflicts: Option<bool>,
}

fn commit_of(repo: &Repository, revision: &str) -> Option<git2::Oid> {
    if revision.starts_with('-') || revision.contains("..") || revision.contains(':') {
        return None;
    }
    repo.revparse_single(revision).ok()?.peel_to_commit().ok().map(|c| c.id())
}

fn base_of(repo: &Repository, a: git2::Oid, b: git2::Oid) -> Option<git2::Oid> {
    repo.merge_base(a, b).ok()
}

/// Compares `source` with `target` (revisions this clone resolves, such as
/// `origin/feature`), and the `revisions` verdicts name with `target`.
pub fn compare_branches(
    dir: &Path,
    source: &str,
    target: &str,
    revisions: &[String],
    exclude: Option<&str>,
) -> Result<PullComparison> {
    let repo = Repository::open(dir)?;
    let head = commit_of(&repo, source);
    let target_commit = commit_of(&repo, target);
    let compared = |revision: &String| -> Result<ComparedRevision> {
        let commit = commit_of(&repo, revision);
        let change = match (commit, target_commit) {
            (Some(commit), Some(target)) => match base_of(&repo, target, commit) {
                Some(base) => Some(change_id(dir, &base.to_string(), &commit.to_string(), exclude)?),
                None => None,
            },
            _ => None,
        };
        Ok(ComparedRevision { revision: revision.clone(), commit: commit.map(|c| c.to_string()), change })
    };
    let revisions = revisions.iter().map(compared).collect::<Result<Vec<_>>>()?;
    let (Some(head), Some(target)) = (head, target_commit) else {
        return Ok(PullComparison {
            head: head.map(|c| c.to_string()),
            target: target_commit.map(|c| c.to_string()),
            base: None,
            ahead: 0,
            behind: 0,
            files: vec![],
            change: None,
            revisions,
            conflicts: None,
        });
    };
    let base = base_of(&repo, target, head);
    let (ahead, behind) = repo.graph_ahead_behind(head, target).unwrap_or((0, 0));
    let mut files = vec![];
    let mut change = None;
    if let Some(base) = base {
        let mut options = DiffOptions::new();
        options.indent_heuristic(true);
        let mut diff = repo.diff_tree_to_tree(
            Some(&repo.find_commit(base)?.tree()?),
            Some(&repo.find_commit(head)?.tree()?),
            Some(&mut options),
        )?;
        // `git diff -M`: renames at Git's 50% similarity.
        diff.find_similar(Some(git2::DiffFindOptions::new().renames(true)))?;
        files = diff
            .deltas()
            .map(|d| {
                let status = match d.status() {
                    Delta::Added => "A",
                    Delta::Deleted => "D",
                    Delta::Renamed => "R",
                    Delta::Copied => "C",
                    Delta::Typechange => "T",
                    _ => "M",
                };
                let path = d.new_file().path().or(d.old_file().path());
                crate::git::ChangedFile {
                    status: status.into(),
                    path: path.map(|p| p.to_string_lossy().into()).unwrap_or_default(),
                    old_path: matches!(d.status(), Delta::Renamed | Delta::Copied)
                        .then(|| d.old_file().path().map(|p| p.to_string_lossy().into()))
                        .flatten(),
                }
            })
            .collect();
        change = Some(change_id(dir, &base.to_string(), &head.to_string(), exclude)?);
    }
    let conflicts = repo
        .merge_commits(&repo.find_commit(target)?, &repo.find_commit(head)?, None)
        .ok()
        .map(|index| index.has_conflicts());
    Ok(PullComparison {
        head: Some(head.to_string()),
        target: Some(target.to_string()),
        base: base.map(|b| b.to_string()),
        ahead: ahead as u32,
        behind: behind as u32,
        files,
        change,
        revisions,
        conflicts,
    })
}

/// A line of a file's diff: ' ', '+' or '-', with its numbers in the old
/// and the new file.
#[derive(Debug, Clone)]
pub struct DiffLine {
    pub origin: String,
    pub old_line: Option<u32>,
    pub new_line: Option<u32>,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct DiffHunk {
    pub header: String,
    pub lines: Vec<DiffLine>,
}

/// One file's diff, for the Files tab.
#[derive(Debug, Clone)]
pub struct FileDiff {
    pub binary: bool,
    pub hunks: Vec<DiffHunk>,
}

/// The diff of `path` (`old_path` before, for a rename) from `base` to `head`.
pub fn file_diff(dir: &Path, base: &str, head: &str, path: &str, old_path: Option<&str>) -> Result<FileDiff> {
    let repo = Repository::open(dir)?;
    let base = repo.revparse_single(base)?.peel_to_tree()?;
    let head = repo.revparse_single(head)?.peel_to_tree()?;
    let mut options = DiffOptions::new();
    options
        .indent_heuristic(true)
        .context_lines(3)
        .disable_pathspec_match(true)
        .pathspec(path);
    if let Some(old) = old_path {
        options.pathspec(old);
    }
    let mut diff = repo.diff_tree_to_tree(Some(&base), Some(&head), Some(&mut options))?;
    if old_path.is_some() {
        diff.find_similar(Some(git2::DiffFindOptions::new().renames(true)))?;
    }
    let mut result = FileDiff { binary: false, hunks: vec![] };
    for index in 0..diff.deltas().len() {
        let delta = diff.get_delta(index).unwrap();
        let new_path = delta.new_file().path().map(|p| p.to_string_lossy().to_string());
        if new_path.as_deref() != Some(path) && delta.old_file().path().map(|p| p.to_string_lossy().to_string()).as_deref() != Some(path) {
            continue;
        }
        let Some(patch) = Patch::from_diff(&diff, index)? else { continue };
        if patch.delta().flags().is_binary() {
            result.binary = true;
            continue;
        }
        for h in 0..patch.num_hunks() {
            let (hunk, count) = patch.hunk(h)?;
            let mut lines = vec![];
            for l in 0..count {
                let line = patch.line_in_hunk(h, l)?;
                let origin = line.origin();
                if !matches!(origin, ' ' | '+' | '-') {
                    continue;
                }
                let text = String::from_utf8_lossy(line.content());
                lines.push(DiffLine {
                    origin: origin.to_string(),
                    old_line: line.old_lineno(),
                    new_line: line.new_lineno(),
                    text: text.trim_end_matches('\n').trim_end_matches('\r').to_string(),
                });
            }
            result.hunks.push(DiffHunk {
                header: String::from_utf8_lossy(hunk.header()).trim_end().to_string(),
                lines,
            });
        }
    }
    Ok(result)
}

/// A branch this clone has: local (`main`) or the remote's (`origin/main`).
#[derive(Debug, Clone)]
pub struct BranchTip {
    pub name: String,
    pub commit: String,
    pub remote: bool,
}

/// The local branches and the remote's, newest commit first, at most
/// `max`: where desktop reads pull request files from its local branches,
/// a phone has the remote's.
pub fn branch_tips(dir: &Path, max: usize) -> Result<Vec<BranchTip>> {
    let repo = Repository::open(dir)?;
    let mut tips = vec![];
    for branch in repo.branches(None)? {
        let (branch, kind) = branch?;
        let Some(name) = branch.name()?.map(str::to_string) else { continue };
        if name.ends_with("/HEAD") {
            continue;
        }
        let Ok(commit) = branch.get().peel_to_commit() else { continue };
        tips.push((commit.time().seconds(), BranchTip {
            name,
            commit: commit.id().to_string(),
            remote: kind == git2::BranchType::Remote,
        }));
    }
    tips.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.name.cmp(&b.1.name)));
    Ok(tips.into_iter().take(max).map(|(_, tip)| tip).collect())
}
