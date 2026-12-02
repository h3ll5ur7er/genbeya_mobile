//! The change ID of the core against desktop's: the same `git diff`
//! command line `access/git/pull-access.ts` runs (with the options its
//! `Git` class puts first), the same filtering and hash ([[GM-19]]).

use std::fs;
use std::os::unix::fs::{symlink, PermissionsExt};
use std::path::Path;
use std::process::Command;

use genbeya_core::pulls;

fn git(dir: &Path, args: &[&str]) -> Vec<u8> {
    let out = Command::new("git")
        .args(args)
        .current_dir(dir)
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .unwrap();
    assert!(out.status.success(), "git {args:?}: {}", String::from_utf8_lossy(&out.stderr));
    out.stdout
}

fn text(dir: &Path, args: &[&str]) -> String {
    String::from_utf8(git(dir, args)).unwrap().trim().to_string()
}

/// What desktop's `changeId` hashes: `git diff` as it runs it.
fn desktop_patch(dir: &Path, base: &str, head: &str, exclude: Option<&str>) -> Vec<u8> {
    let pathspec = exclude.map(|folder| format!(":(exclude,glob){folder}/*.md"));
    let mut args = vec![
        "-c", "core.quotepath=false", "-c", "color.ui=false", "-c", "core.hooksPath=/dev/null",
        "-c", "core.fsmonitor=false", "diff", "--no-color", "--no-ext-diff", "--no-textconv",
        "--no-renames", "--unified=3", base, head, "--", ".",
    ];
    if let Some(spec) = &pathspec {
        args.push(spec);
    }
    git(dir, &args)
}

struct Repo {
    _tmp: tempfile::TempDir,
    dir: std::path::PathBuf,
}

impl Repo {
    fn new() -> Self {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("repo");
        fs::create_dir(&dir).unwrap();
        git(&dir, &["init", "-q", "-b", "main"]);
        git(&dir, &["config", "user.name", "Ada"]);
        git(&dir, &["config", "user.email", "ada@example.com"]);
        git(&dir, &["config", "core.autocrlf", "false"]);
        Repo { _tmp: tmp, dir }
    }

    fn write(&self, path: &str, bytes: &[u8]) {
        let file = self.dir.join(path);
        fs::create_dir_all(file.parent().unwrap()).unwrap();
        fs::write(file, bytes).unwrap();
    }

    fn remove(&self, path: &str) {
        fs::remove_file(self.dir.join(path)).unwrap();
    }

    fn commit(&self, message: &str) -> String {
        git(&self.dir, &["add", "-A"]);
        git(&self.dir, &["commit", "-q", "--allow-empty", "-m", message]);
        text(&self.dir, &["rev-parse", "HEAD"])
    }

    /// The core's patch and ID match desktop's for `base..head`.
    fn check(&self, case: &str, base: &str, head: &str, exclude: Option<&str>) {
        let ours = pulls::change_patch(&self.dir, base, head, exclude).unwrap();
        let theirs = desktop_patch(&self.dir, base, head, exclude);
        let kept = |patch: &[u8]| -> String {
            String::from_utf8_lossy(patch)
                .split('\n')
                .filter(|l| !l.starts_with("@@") && !l.starts_with("index "))
                .collect::<Vec<_>>()
                .join("\n")
        };
        assert_eq!(kept(&ours), kept(&theirs), "{case}: the hashed text differs");
        assert_eq!(
            pulls::change_id(&self.dir, base, head, exclude).unwrap(),
            pulls::change_id_of(&theirs),
            "{case}"
        );
    }
}

const LINES: &str = "fn main() {\n    let a = 1;\n    let b = 2;\n    println!(\"{}\", a + b);\n}\n\nfn other() {\n    // nothing\n}\n";

#[test]
fn the_change_id_is_desktops_for_text_edits() {
    let r = Repo::new();
    r.write("src/main.rs", LINES.as_bytes());
    r.write("README.md", b"# Demo\n");
    let base = r.commit("base");

    r.write("src/main.rs", LINES.replace("let b = 2;", "let b = 3;").replace("// nothing", "// something\n    // more").as_bytes());
    r.write("src/new.rs", b"pub fn new() {}\n");
    r.remove("README.md");
    r.write("docs/no-newline.txt", b"last line without newline");
    let head = r.commit("edits");
    r.check("edits, an added and a deleted file, no newline at the end", &base, &head, None);

    // Many hunks apart and close together, and whitespace-only changes.
    let long: String = (1..=200).map(|i| format!("line {i}\n")).collect();
    r.write("long.txt", long.as_bytes());
    let base2 = r.commit("long");
    let changed = long
        .replace("line 5\n", "line five\n")
        .replace("line 9\n", "line nine\n")
        .replace("line 100\n", "line 100 \n")
        .replace("line 199\n", "");
    r.write("long.txt", changed.as_bytes());
    let head2 = r.commit("long edits");
    r.check("hunks near and far, trailing space", &base2, &head2, None);
}

#[test]
fn the_change_id_is_desktops_where_the_indent_heuristic_matters() {
    // Git's default indent heuristic places this added block differently.
    let r = Repo::new();
    let before = "def a():\n    pass\n\ndef c():\n    pass\n";
    let after = "def a():\n    pass\n\ndef b():\n    pass\n\ndef c():\n    pass\n";
    r.write("x.py", before.as_bytes());
    let base = r.commit("base");
    r.write("x.py", after.as_bytes());
    let head = r.commit("add b");
    r.check("an added function between two", &base, &head, None);

    let r = Repo::new();
    r.write("y.c", b"{\n  a();\n}\n\n{\n  c();\n}\n");
    let base = r.commit("base");
    r.write("y.c", b"{\n  a();\n}\n\n{\n  b();\n}\n\n{\n  c();\n}\n");
    let head = r.commit("add b");
    r.check("an added block between braces", &base, &head, None);
}

#[test]
fn the_change_id_is_desktops_for_files_that_are_not_plain_text() {
    let r = Repo::new();
    r.write("bin/data.bin", &[0, 1, 2, 3, 255, 0, 9]);
    r.write("latin1.txt", b"caf\xe9\n");
    r.write("crlf.txt", b"one\r\ntwo\r\n");
    r.write("run.sh", b"echo hi\n");
    r.write("empty-later.txt", b"something\n");
    r.write(".gitattributes", b"*.dat binary\n");
    r.write("table.dat", b"plain text marked binary\n");
    let base = r.commit("base");

    r.write("bin/data.bin", &[0, 1, 2, 4, 255, 0, 9, 7]);
    r.write("latin1.txt", b"caf\xe9 cr\xe8me\n");
    r.write("crlf.txt", b"one\r\nzwei\r\n");
    fs::set_permissions(r.dir.join("run.sh"), fs::Permissions::from_mode(0o755)).unwrap();
    r.write("empty-later.txt", b"");
    r.write("brand-new-empty.txt", b"");
    r.write("table.dat", b"changed text marked binary\n");
    r.write("bin/added.png", &[0x89, b'P', b'N', b'G', 0, 0, 1]);
    let head = r.commit("changes");
    r.check("binary, latin-1, CRLF, a mode change, empty files, attributes", &base, &head, None);

    // A mode change together with an edit, a symlink added and changed,
    // a file turned into a symlink.
    symlink("run.sh", r.dir.join("link")).unwrap();
    let base2 = r.commit("link");
    r.write("run.sh", b"echo hello\n");
    fs::set_permissions(r.dir.join("run.sh"), fs::Permissions::from_mode(0o644)).unwrap();
    r.remove("link");
    symlink("crlf.txt", r.dir.join("link")).unwrap();
    r.remove("latin1.txt");
    symlink("crlf.txt", r.dir.join("latin1.txt")).unwrap();
    let head2 = r.commit("relink");
    r.check("mode and content, symlinks, a file becoming a link", &base2, &head2, None);
}

#[test]
fn the_change_id_is_desktops_for_paths_of_every_kind() {
    let r = Repo::new();
    r.write("a.txt", b"a\n");
    r.write("a/b.txt", b"b\n");
    r.write("a-b.txt", b"c\n");
    let base = r.commit("base");
    for path in ["a.txt", "a/b.txt", "a-b.txt"] {
        r.write(path, b"changed\n");
    }
    r.write("café/été.md", b"accents\n");
    r.write("with space.txt", b"space\n");
    r.write("quote\"d.txt", b"quote\n");
    r.write("tab\there.txt", b"tab\n");
    r.write("back\\slash.txt", b"backslash\n");
    r.write("Ünïcödé.TXT", b"upper\n");
    // A rename stays a deletion and an addition.
    r.remove("a-b.txt");
    r.write("renamed/a-b.txt", b"changed\n");
    let head = r.commit("paths");
    r.check("ordering, accents, spaces, quotes, tabs, backslashes, a rename", &base, &head, None);
}

#[test]
fn pull_request_files_dont_count_and_the_rest_of_their_folder_does() {
    let r = Repo::new();
    r.write("pulls/PR-1.md", b"---\nid: PR-1\n---\n");
    r.write("src/app.ts", b"export {};\n");
    let base = r.commit("base");
    r.write("pulls/PR-1.md", b"---\nid: PR-1\n---\n\nApproved.\n");
    r.write("pulls/PR-2.md", b"---\nid: PR-2\n---\n");
    r.write("pulls/PR-3.MD", b"upper case extension\n");
    r.write("pulls/notes/inside.md", b"in a subfolder\n");
    r.write("pulls/script.sh", b"echo review me\n");
    r.write("pullsx/PR-4.md", b"another folder\n");
    r.write("src/app.ts", b"export const x = 1;\n");
    let head = r.commit("replies and code");
    r.check("the pull request folder", &base, &head, Some("pulls"));

    // Only replies: the same ID as no change at all.
    let r2 = Repo::new();
    r2.write("pulls/PR-1.md", b"one\n");
    let base = r2.commit("base");
    r2.write("pulls/PR-1.md", b"one\ntwo\n");
    let head = r2.commit("reply");
    r2.check("replies only", &base, &head, Some("pulls"));
    assert_eq!(
        pulls::change_id(&r2.dir, &base, &head, Some("pulls")).unwrap(),
        pulls::change_id(&r2.dir, &base, &base, Some("pulls")).unwrap()
    );
    // A nested pull folder.
    let r3 = Repo::new();
    r3.write("review/pulls/PR-1.md", b"one\n");
    r3.write("review/pulls/code.md", b"one\n");
    let base = r3.commit("base");
    r3.write("review/pulls/PR-1.md", b"two\n");
    r3.write("pulls/PR-9.md", b"not the folder\n");
    let head = r3.commit("edit");
    r3.check("a nested folder", &base, &head, Some("review/pulls"));
}

#[test]
fn a_rebased_change_keeps_its_id() {
    let r = Repo::new();
    r.write("a.txt", &(1..=50).map(|i| format!("{i}\n")).collect::<String>().into_bytes());
    let root = r.commit("root");
    git(&r.dir, &["switch", "-q", "-c", "feature"]);
    r.write("a.txt", &(1..=50).map(|i| if i == 40 { "forty\n".to_string() } else { format!("{i}\n") }).collect::<String>().into_bytes());
    let feature = r.commit("feature");
    let before = pulls::change_id(&r.dir, &root, &feature, None).unwrap();
    git(&r.dir, &["switch", "-q", "main"]);
    let mut lines: Vec<String> = (1..=50).map(|i| format!("{i}\n")).collect();
    lines.insert(0, "zero\n".into());
    r.write("a.txt", lines.concat().as_bytes());
    let main = r.commit("main moved");
    git(&r.dir, &["switch", "-q", "feature"]);
    git(&r.dir, &["rebase", "-q", "main"]);
    let rebased = text(&r.dir, &["rev-parse", "HEAD"]);
    r.check("rebased", &main, &rebased, None);
    assert_eq!(pulls::change_id(&r.dir, &main, &rebased, None).unwrap(), before);
}

#[test]
fn the_change_id_is_desktops_at_the_edges() {
    let r = Repo::new();
    r.write("gone with space.txt", b"bye\n");
    r.write("modified space.txt", b"one\n");
    r.write("empty-gone.txt", b"");
    r.write("late-nul.txt", &[b"x".repeat(9000), vec![0], b"\n".to_vec()].concat());
    r.write("early-nul.txt", &[b"x".repeat(100), vec![0], b"\n".to_vec()].concat());
    r.write(".gitattributes", b"*.nodiff -diff\n*.fn diff=custom\n");
    r.write("data.nodiff", b"text but -diff\n");
    r.write("code.fn", b"a\nb\nc\nd\ne\nf\ng\n");
    r.write("both-no-newline.txt", b"one");
    r.write("long-line.txt", &[b"y".repeat(20000), b"\n".to_vec()].concat());
    let base = r.commit("base");

    r.remove("gone with space.txt");
    r.write("modified space.txt", b"two\n");
    r.remove("empty-gone.txt");
    r.write("late-nul.txt", &[b"x".repeat(9000), vec![0], b"\nmore\n".to_vec()].concat());
    r.write("early-nul.txt", &[b"x".repeat(100), vec![0], b"\nmore\n".to_vec()].concat());
    r.write("data.nodiff", b"changed but -diff\n");
    r.write("code.fn", b"a\nb\nc\nD\ne\nf\ng\n");
    r.write("both-no-newline.txt", b"two");
    r.write("long-line.txt", &[b"y".repeat(20000), b"z\n".to_vec()].concat());
    let head = r.commit("edges");
    r.check("spaces, empty, NULs, attributes, long lines", &base, &head, None);
}

#[test]
fn the_change_id_is_desktops_for_a_submodule() {
    let r = Repo::new();
    r.write("a.txt", b"a\n");
    let base = r.commit("base");
    // A gitlink, as a submodule's commit is recorded.
    git(&r.dir, &["update-index", "--add", "--cacheinfo", &format!("160000,{base},vendor/lib")]);
    git(&r.dir, &["commit", "-q", "-m", "submodule"]);
    let head = text(&r.dir, &["rev-parse", "HEAD"]);
    r.check("a submodule added", &base, &head, None);
    r.write("a.txt", b"b\n");
    git(&r.dir, &["add", "a.txt"]);
    git(&r.dir, &["update-index", "--cacheinfo", &format!("160000,{head},vendor/lib")]);
    git(&r.dir, &["commit", "-q", "-m", "submodule moved"]);
    let moved = text(&r.dir, &["rev-parse", "HEAD"]);
    r.check("a submodule moved", &head, &moved, None);
}

/// A small deterministic random source, so a failure can be replayed.
struct Lcg(u64);
impl Lcg {
    fn next(&mut self, below: usize) -> usize {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        ((self.0 >> 33) as usize) % below
    }
}

#[test]
fn the_change_id_is_desktops_for_random_edits() {
    // Lines from a small vocabulary repeat a lot, which is where diff
    // algorithms choose between equally short edits.
    const WORDS: [&str; 12] = ["", "{", "}", "  return x;", "fn a() {", "fn b() {", "// note", "let x = 1;", "if x {", "} else {", "end", "    "];
    let r = Repo::new();
    let mut rng = Lcg(42);
    let mut files: Vec<Vec<String>> = (0..4)
        .map(|_| (0..rng.next(40) + 5).map(|_| WORDS[rng.next(WORDS.len())].to_string()).collect())
        .collect();
    let write = |files: &Vec<Vec<String>>| {
        for (i, lines) in files.iter().enumerate() {
            r.write(&format!("f{i}.txt"), (lines.join("\n") + "\n").as_bytes());
        }
    };
    write(&files);
    let mut base = r.commit("start");
    for round in 0..150 {
        for _ in 0..rng.next(6) + 1 {
            let file = &mut files[rng.next(4)];
            let at = rng.next(file.len() + 1);
            match rng.next(3) {
                0 => file.insert(at, WORDS[rng.next(WORDS.len())].to_string()),
                1 if at < file.len() && file.len() > 1 => {
                    file.remove(at);
                }
                _ if at < file.len() => file[at] = WORDS[rng.next(WORDS.len())].to_string(),
                _ => file.push(WORDS[rng.next(WORDS.len())].to_string()),
            }
        }
        write(&files);
        let head = r.commit(&format!("round {round}"));
        r.check(&format!("round {round}"), &base, &head, None);
        // Now and then compare across several rounds, for bigger diffs.
        if round % 10 != 9 {
            continue;
        }
        base = head;
    }
}
