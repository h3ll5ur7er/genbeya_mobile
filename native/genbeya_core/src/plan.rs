//! What plans need from Git ([[GM-18]]): the committed history of the
//! task folder, as desktop's `folderHistory` reads it with `git log
//! --no-merges --no-renames --patch --unified=<whole file> -- <folder>`,
//! and the author date of a commit as `%aI` writes it.

use std::path::Path;

use git2::{DiffOptions, Oid, Repository, Sort};

use crate::git::{CoreError, Result};

/// Versions larger than this are left out, as binary files are
/// (desktop's `core.bigFileThreshold`).
const VERSION_LIMIT: usize = 256 * 1024;

/// A file a commit changed: its text after it, None where it deleted it.
#[derive(Debug, Clone)]
pub struct FolderFile {
    pub path: String,
    pub content: Option<String>,
}

#[derive(Debug, Clone)]
pub struct FolderCommit {
    pub hash: String,
    pub author: String,
    /// The author date, ISO 8601 with its offset, as `%aI`.
    pub date: String,
    pub subject: String,
    pub files: Vec<FolderFile>,
}

/// `git log`'s `%aI`: the time in its own offset, `2026-10-01T10:00:00+02:00`,
/// and `Z` for UTC, as Git writes it since 2.45 (older versions wrote
/// `+00:00`).
fn iso(time: git2::Time) -> String {
    let offset = time.offset_minutes() as i64;
    let local = time.seconds() + offset * 60;
    let days = local.div_euclid(86_400);
    let secs = local.rem_euclid(86_400);
    // Civil from days, after Howard Hinnant's algorithm.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    let sign = if offset < 0 { '-' } else { '+' };
    let zone = if offset == 0 {
        "Z".to_string()
    } else {
        format!("{sign}{:02}:{:02}", offset.abs() / 60, offset.abs() % 60)
    };
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}{zone}", secs / 3600, secs % 3600 / 60, secs % 60)
}

/// The author date of `revision`, as `%aI`; None when there is no such commit.
pub fn commit_date(dir: &Path, revision: &str) -> Result<Option<String>> {
    let repo = Repository::open(dir)?;
    let Ok(object) = repo.revparse_single(revision) else { return Ok(None) };
    let Ok(commit) = object.peel_to_commit() else { return Ok(None) };
    let date = iso(commit.author().when());
    Ok(Some(date))
}

/// The text of a blob as a whole-file patch gives it back: its lines, each
/// ending in a newline. None for what the patch leaves out: binary, empty
/// or over [VERSION_LIMIT].
fn text_of(repo: &Repository, id: Oid) -> Option<String> {
    if id.is_zero() {
        return None;
    }
    let blob = repo.find_blob(id).ok()?;
    let bytes = blob.content();
    if bytes.is_empty() || bytes.len() > VERSION_LIMIT || blob.is_binary() {
        return None;
    }
    let mut text = String::from_utf8_lossy(bytes).into_owned();
    if !text.ends_with('\n') {
        text.push('\n');
    }
    Some(text)
}

/// The commits from `start` back that changed files below `folder`, newest
/// first, at most `limit`, merges left out; each with the files it changed
/// and their text after it.
pub fn folder_history(dir: &Path, start: &str, folder: &str, limit: usize) -> Result<Vec<FolderCommit>> {
    let repo = Repository::open(dir)?;
    let start = repo
        .revparse_single(start)?
        .peel_to_commit()
        .map_err(|_| CoreError::InvalidArgument { message: format!("{start} is no commit") })?;
    let mut walk = repo.revwalk()?;
    walk.set_sorting(Sort::TIME)?;
    walk.push(start.id())?;
    let prefix = if folder.is_empty() { String::new() } else { format!("{folder}/") };
    let mut commits = vec![];
    for id in walk {
        if commits.len() >= limit {
            break;
        }
        let commit = repo.find_commit(id?)?;
        if commit.parent_count() > 1 {
            continue;
        }
        let parent = commit.parents().next();
        let mut options = DiffOptions::new();
        if !folder.is_empty() {
            options.pathspec(folder).disable_pathspec_match(false);
        }
        let diff = repo.diff_tree_to_tree(
            parent.as_ref().map(|p| p.tree()).transpose()?.as_ref(),
            Some(&commit.tree()?),
            Some(&mut options),
        )?;
        let mut files = vec![];
        for delta in diff.deltas() {
            let Some(path) = delta.new_file().path().or(delta.old_file().path()) else { continue };
            let path = path.to_string_lossy().to_string();
            if !path.starts_with(&prefix) {
                continue;
            }
            match delta.status() {
                git2::Delta::Deleted => {
                    // A deletion git shows as lines, which it does for text.
                    if text_of(&repo, delta.old_file().id()).is_some() {
                        files.push(FolderFile { path, content: None });
                    }
                }
                _ => {
                    if let Some(text) = text_of(&repo, delta.new_file().id()) {
                        // A mode change alone has no lines to show.
                        if delta.old_file().id() != delta.new_file().id() {
                            files.push(FolderFile { path, content: Some(text) });
                        }
                    }
                }
            }
        }
        if diff.deltas().len() == 0 {
            continue;
        }
        let author = commit.author();
        commits.push(FolderCommit {
            hash: commit.id().to_string(),
            author: author.name().unwrap_or("").to_string(),
            date: iso(author.when()),
            subject: commit.summary().ok().flatten().unwrap_or("").to_string(),
            files,
        });
    }
    Ok(commits)
}
