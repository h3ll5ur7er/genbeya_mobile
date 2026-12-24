//! The plan's history as desktop's `folderHistory` reads it ([[GM-18]]):
//! the core against `git log --patch` of the task folder, parsed as
//! `parseFolderLog` parses it.

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::Path;
use std::process::Command;

use genbeya_core::plan;

fn git(dir: &Path, args: &[&str], date: Option<&str>) -> String {
    let mut command = Command::new("git");
    command
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_NOSYSTEM", "1");
    if let Some(date) = date {
        command.env("GIT_AUTHOR_DATE", date).env("GIT_COMMITTER_DATE", date);
    }
    let out = command.output().unwrap();
    assert!(out.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&out.stderr));
    String::from_utf8_lossy(&out.stdout).to_string()
}

/// Desktop's `folderHistory`: the command, then `parseFolderLog`.
fn desktop(dir: &Path, folder: &str, limit: usize) -> Vec<(String, String, String, String, Vec<(String, Option<String>)>)> {
    let output = git(
        dir,
        &[
            "-c", "core.quotepath=false", "-c", "core.bigFileThreshold=262144", "log", "--no-merges",
            "--no-renames", "--no-show-signature", &format!("--max-count={limit}"),
            "--format=%x00%H%x00%an%x00%aI%x00%s", "--patch", "--unified=1000000", "--no-ext-diff",
            "--no-textconv", "--", folder,
        ],
        None,
    );
    let mut commits = vec![];
    let mut header: Option<Vec<String>> = None;
    let mut files: Vec<(String, Option<String>)> = vec![];
    // path, deleted, lines, hunks
    let mut file: Option<(Option<String>, bool, Vec<String>, bool)> = None;
    fn close_file(file: &mut Option<(Option<String>, bool, Vec<String>, bool)>, files: &mut Vec<(String, Option<String>)>) {
        if let Some((Some(path), deleted, lines, hunks)) = file.take() {
            if deleted || hunks {
                files.push((path, if deleted { None } else { Some(format!("{}\n", lines.join("\n"))) }));
            }
        }
    }
    let text = output.strip_suffix('\n').unwrap_or(&output);
    for line in text.split('\n') {
        if line.starts_with('\0') {
            close_file(&mut file, &mut files);
            if let Some(h) = header.take() {
                commits.push((h[1].clone(), h[2].clone(), h[3].clone(), h.get(4).cloned().unwrap_or_default(), std::mem::take(&mut files)));
            }
            files.clear();
            let mut fields: Vec<String> = line.split('\0').map(str::to_string).collect();
            // Git before 2.45 writes UTC as +00:00, later versions as Z.
            if let Some(date) = fields.get_mut(3) {
                if let Some(utc) = date.strip_suffix("+00:00") {
                    *date = format!("{utc}Z");
                }
            }
            header = Some(fields);
        } else if line.starts_with("diff --git ") {
            close_file(&mut file, &mut files);
            file = Some((None, false, vec![], false));
        } else if let Some(f) = file.as_mut() {
            if f.3 {
                if line.starts_with("@@") || line.starts_with('\\') || line.starts_with('-') {
                    continue;
                }
                f.2.push(line[1..].to_string());
            } else if line.starts_with("deleted file mode") {
                f.1 = true;
            } else if let Some(p) = line.strip_prefix("--- ").filter(|_| f.1) {
                f.0 = Some(p.trim_start_matches("a/").to_string());
            } else if let Some(p) = line.strip_prefix("+++ ").filter(|l| *l != "/dev/null") {
                f.0 = Some(p.trim_start_matches("b/").to_string());
            } else if line.starts_with("@@") {
                f.3 = true;
            }
        }
    }
    close_file(&mut file, &mut files);
    if let Some(h) = header.take() {
        commits.push((h[1].clone(), h[2].clone(), h[3].clone(), h.get(4).cloned().unwrap_or_default(), files));
    }
    commits
}

fn ours(dir: &Path, folder: &str, limit: usize) -> Vec<(String, String, String, String, Vec<(String, Option<String>)>)> {
    plan::folder_history(dir, "HEAD", folder, limit)
        .unwrap()
        .into_iter()
        .map(|c| (c.hash, c.author, c.date, c.subject, c.files.into_iter().map(|f| (f.path, f.content)).collect()))
        .collect()
}

#[test]
fn the_task_folders_history_is_desktops() {
    let tmp = tempfile::tempdir().unwrap();
    let dir = tmp.path().join("repo");
    fs::create_dir(&dir).unwrap();
    git(&dir, &["init", "-q", "-b", "main"], None);
    git(&dir, &["config", "user.name", "Ada Lovelace"], None);
    git(&dir, &["config", "user.email", "ada@example.com"], None);
    let write = |path: &str, bytes: &[u8]| {
        let file = dir.join(path);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(file, bytes).unwrap();
    };
    let mut day = 0;
    let mut commit = |message: &str| {
        day += 1;
        let date = format!("2026-11-{day:02}T10:00:00+0{}:00", day % 3);
        git(&dir, &["add", "-A"], None);
        git(&dir, &["commit", "-q", "--allow-empty", "-m", message], Some(&date));
    };
    let task = |id: &str, status: &str| format!("---\nid: {id}\ntitle: {id}\nstatus: {status}\n---\n\nText.\n");
    write("tasks/PL-1.md", task("PL-1", "todo").as_bytes());
    write("README.md", b"readme\n");
    commit("Create PL-1");
    write("tasks/PL-1.md", task("PL-1", "doing").as_bytes());
    write("tasks/Epic/PL-2.md", task("PL-2", "todo").as_bytes());
    commit("Move and create");
    write("README.md", b"only code\n");
    commit("Code only");
    write("tasks/.images/PL-1/a.png", &[0x89, b'P', b'N', b'G', 0, 1, 2]);
    write("tasks/empty.md", b"");
    write("tasks/no-newline.md", b"---\nid: PL-3\ntitle: x\n---");
    write("tasks/crlf.md", b"---\r\nid: PL-4\r\ntitle: y\r\n---\r\n");
    write("tasks/big.md", &vec![b'x'; 300 * 1024]);
    commit("Odd files");
    fs::set_permissions(dir.join("tasks/PL-1.md"), fs::Permissions::from_mode(0o755)).unwrap();
    commit("Mode only");
    fs::remove_file(dir.join("tasks/Epic/PL-2.md")).unwrap();
    fs::remove_file(dir.join("tasks/empty.md")).unwrap();
    fs::rename(dir.join("tasks/crlf.md"), dir.join("tasks/Epic/crlf.md")).unwrap();
    commit("Delete and move");
    git(&dir, &["switch", "-q", "-c", "side"], None);
    write("tasks/side.md", task("PL-5", "todo").as_bytes());
    commit("Side task");
    git(&dir, &["switch", "-q", "main"], None);
    write("tasks/PL-1.md", task("PL-1", "done").as_bytes());
    commit("Finish PL-1");
    git(&dir, &["merge", "-q", "--no-ff", "-m", "Merge side", "side"], Some("2026-11-20T10:00:00+00:00"));

    let theirs = desktop(&dir, "tasks", 300);
    let mine = ours(&dir, "tasks", 300);
    assert!(theirs.len() >= 6, "{}", theirs.len());
    for (a, b) in mine.iter().zip(theirs.iter()) {
        assert_eq!(a, b, "commit {}", b.3);
    }
    assert_eq!(mine.len(), theirs.len());
    // The limit counts commits that changed the folder.
    assert_eq!(ours(&dir, "tasks", 2), desktop(&dir, "tasks", 2));
    let utc = |date: String| date.trim().strip_suffix("+00:00").map_or(date.trim().to_string(), |d| format!("{d}Z"));
    assert_eq!(plan::commit_date(&dir, "HEAD~1").unwrap(), Some(utc(git(&dir, &["show", "-s", "--format=%aI", "HEAD~1"], None))));
    assert_eq!(plan::commit_date(&dir, "nope").unwrap(), None);
}
