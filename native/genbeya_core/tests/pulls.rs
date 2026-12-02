//! Comparing a pull request's branches as desktop's `compareBranches`
//! does with git, and fetching them into a shallow clone ([[GM-20]]).

use std::fs;
use std::path::Path;
use std::process::Command;

use genbeya_core::git::{self, RemoteOptions};
use genbeya_core::pulls;

fn sh(dir: &Path, args: &[&str]) -> String {
    let out = Command::new("git")
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .unwrap();
    assert!(out.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&out.stderr));
    String::from_utf8_lossy(&out.stdout).trim().to_string()
}

fn write(dir: &Path, path: &str, text: &str) {
    let file = dir.join(path);
    fs::create_dir_all(file.parent().unwrap()).unwrap();
    fs::write(file, text).unwrap();
}

fn commit(dir: &Path, message: &str) -> String {
    sh(dir, &["add", "-A"]);
    sh(dir, &["commit", "-q", "-m", message]);
    sh(dir, &["rev-parse", "HEAD"])
}

fn repo() -> (tempfile::TempDir, std::path::PathBuf) {
    let tmp = tempfile::tempdir().unwrap();
    let dir = tmp.path().join("repo");
    fs::create_dir(&dir).unwrap();
    sh(&dir, &["init", "-q", "-b", "main"]);
    sh(&dir, &["config", "user.name", "Ada"]);
    sh(&dir, &["config", "user.email", "ada@example.com"]);
    (tmp, dir)
}

#[test]
fn a_comparison_is_what_git_says() {
    let (_tmp, dir) = repo();
    write(&dir, "src/auth.ts", &(1..=40).map(|i| format!("line {i}\n")).collect::<String>());
    write(&dir, "src/old-name.ts", "export const value = 1;\nexport const other = 2;\nexport const third = 3;\n");
    write(&dir, "README.md", "# Demo\n");
    write(&dir, "pulls/PR-1.md", "---\nid: PR-1\n---\n");
    let root = commit(&dir, "root");
    sh(&dir, &["switch", "-q", "-c", "feature"]);
    write(&dir, "src/auth.ts", &(1..=40).map(|i| if i == 20 { "twenty\n".into() } else { format!("line {i}\n") }).collect::<String>());
    sh(&dir, &["mv", "src/old-name.ts", "src/new-name.ts"]);
    write(&dir, "src/added.ts", "new\n");
    let first = commit(&dir, "feature one");
    write(&dir, "pulls/PR-1.md", "---\nid: PR-1\n---\n\nApproved.\n");
    write(&dir, "README.md", "# Demo\n\nFrom the feature.\n");
    let head = commit(&dir, "feature two");
    sh(&dir, &["switch", "-q", "main"]);
    write(&dir, "other.txt", "on main\n");
    let target = commit(&dir, "main moves");

    let compared = pulls::compare_branches(&dir, "feature", "main", &[first.clone(), first[..7].to_string(), "nope".into()], Some("pulls")).unwrap();
    assert_eq!(compared.head.as_deref(), Some(head.as_str()));
    assert_eq!(compared.target.as_deref(), Some(target.as_str()));
    assert_eq!(compared.base.as_deref(), Some(root.as_str()));
    let counts = sh(&dir, &["rev-list", "--left-right", "--count", &format!("{target}...{head}")]);
    assert_eq!(format!("{}\t{}", compared.behind, compared.ahead), counts);
    let name_status = sh(&dir, &["diff", "--name-status", "-M", &root, &head]);
    let ours: Vec<String> = compared
        .files
        .iter()
        .map(|f| match &f.old_path {
            Some(old) => format!("{}\t{}\t{}", f.status, old, f.path),
            None => format!("{}\t{}", f.status, f.path),
        })
        .collect();
    // Git writes a rename's similarity after the R: R100.
    let theirs: Vec<String> = name_status.lines().map(|l| l.replacen("R100", "R", 1)).collect();
    assert_eq!(ours, theirs);
    assert_eq!(compared.change, Some(pulls::change_id(&dir, &root, &head, Some("pulls")).unwrap()));
    assert_eq!(compared.conflicts, Some(false));
    assert_eq!(compared.revisions[0].commit.as_deref(), Some(first.as_str()));
    assert_eq!(compared.revisions[0].change, Some(pulls::change_id(&dir, &root, &first, Some("pulls")).unwrap()));
    assert_eq!(compared.revisions[1].commit.as_deref(), Some(first.as_str()), "abbreviated");
    assert_eq!(compared.revisions[2].commit, None);

    // The diff of one file, with line numbers on both sides.
    let diff = pulls::file_diff(&dir, &root, &head, "src/auth.ts", None).unwrap();
    assert!(!diff.binary);
    let changed: Vec<_> = diff.hunks[0].lines.iter().filter(|l| l.origin != " ").collect();
    assert_eq!(changed[0].origin, "-");
    assert_eq!((changed[0].old_line, changed[0].new_line), (Some(20), None));
    assert_eq!((changed[1].text.as_str(), changed[1].new_line), ("twenty", Some(20)));
    let renamed = pulls::file_diff(&dir, &root, &head, "src/new-name.ts", Some("src/old-name.ts")).unwrap();
    assert!(renamed.hunks.is_empty(), "a pure rename has no lines");

    // A conflict, as git merge-tree finds it.
    sh(&dir, &["switch", "-q", "-c", "clash", &root]);
    write(&dir, "src/auth.ts", "replaced on the side\n");
    commit(&dir, "side");
    sh(&dir, &["switch", "-q", "main"]);
    write(&dir, "src/auth.ts", "replaced on main\n");
    commit(&dir, "main");
    let clash = pulls::compare_branches(&dir, "clash", "main", &[], None).unwrap();
    assert_eq!(clash.conflicts, Some(true));
    let git_says = Command::new("git").args(["merge-tree", "--write-tree", "--no-messages", "main", "clash"]).current_dir(&dir).status().unwrap();
    assert_eq!(git_says.code(), Some(1));

    // Branches this clone doesn't have.
    let missing = pulls::compare_branches(&dir, "gone", "main", &[], None).unwrap();
    assert_eq!((missing.head, missing.base, missing.conflicts), (None, None, None));
}

#[test]
fn branch_names_from_files_are_checked_before_fetching() {
    let (_tmp, dir) = repo();
    write(&dir, "a", "a\n");
    commit(&dir, "a");
    sh(&dir, &["remote", "add", "origin", "/nowhere"]);
    for bad in ["a:b", "-x", "a b", "a..b", "*", "refs/../x", ""] {
        let result = git::fetch_branches(&dir, &[bad.to_string()], None, &RemoteOptions::default(), None, None);
        assert!(matches!(result, Err(git::CoreError::InvalidArgument { .. })), "{bad:?}");
    }
}

#[test]
fn branch_tips_list_local_and_remote_branches_newest_first() {
    let (_tmp, dir) = repo();
    write(&dir, "a", "a\n");
    let first = commit(&dir, "a");
    sh(&dir, &["switch", "-q", "-c", "feature"]);
    write(&dir, "b", "b\n");
    sh(&dir, &["add", "-A"]);
    sh(&dir, &["-c", "user.name=A", "commit", "-q", "-m", "b", "--date", "2030-01-01T00:00:00Z"]);
    let feature = sh(&dir, &["rev-parse", "HEAD"]);
    sh(&dir, &["update-ref", "refs/remotes/origin/review", &first]);
    sh(&dir, &["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/review"]);
    let tips = pulls::branch_tips(&dir, 10).unwrap();
    let names: Vec<_> = tips.iter().map(|t| (t.name.as_str(), t.remote)).collect();
    assert_eq!(names[0], ("feature", false));
    assert!(names.contains(&("main", false)));
    assert!(names.contains(&("origin/review", true)));
    assert!(!names.iter().any(|(n, _)| n.ends_with("HEAD")));
    assert_eq!(tips[0].commit, feature);
    assert_eq!(pulls::branch_tips(&dir, 1).unwrap().len(), 1);
}
