/**
 * Runs one conformance case through Genbeya's own engines, imported from the
 * checkout that generate.mjs points the `genbeya` alias at.
 */
import { SettingsEngine } from "genbeya/src/engines/settings-engine";
import { TaskEngine } from "genbeya/src/engines/task-engine";
import { contentAreaOf } from "genbeya/src/engines/settings-engine";
import { SearchEngine } from "genbeya/src/engines/search-engine";
import type { TaskInput } from "genbeya/src/contracts/model";
import { toggleCheckboxAt } from "genbeya/src/client/app/markdown/task-checkbox";
// Imports Angular, which generate.mjs stubs: only this plain function is used.
import { stripFrontmatter } from "genbeya/src/client/app/core/file-resource";
import { buildFileTree } from "genbeya/src/utilities/file-tree";
import { WikiEngine } from "genbeya/src/engines/wiki-engine";
import { PeopleEngine } from "genbeya/src/engines/people-engine";
import { handleSlug } from "genbeya/src/utilities/people";
import { CONTENT_AREAS } from "genbeya/src/contracts/model";
import { namesRemoteHelper, parseRemote, sameRepository, webUrl, withoutCredentials } from "genbeya/src/utilities/remote-url";
import { describeLinkItem, formatGenbeyaLink, parseGenbeyaLink } from "genbeya/src/utilities/genbeya-link";
import { mentionSuggestions, mentionText } from "genbeya/src/client/app/editor/mention-suggestions";
import { dateSuggestions } from "genbeya/src/client/app/editor/smart-dates";
import { referenceCandidates } from "genbeya/src/client/app/markdown/references";
import { pageName, pageNameProblem, pagePath } from "genbeya/src/client/app/features/wiki/wiki-pages";
import { relativeLinkPath, resolveLinkPath } from "genbeya/src/utilities/repository-path";
import { fileFragment, parseFileFragment } from "genbeya/src/utilities/references";
import { PullEngine } from "genbeya/src/engines/pull-engine";
import * as pulls from "genbeya/src/utilities/pull-requests";
import { lineAuthors } from "genbeya/src/engines/line-origins";
import * as planning from "genbeya/src/utilities/planning";
// Imports Angular, which generate.mjs stubs: only this plain function is used.
import { suggestionDiff } from "genbeya/src/client/app/features/pulls/comment-dialog";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

export interface Case {
  readonly id: string;
  readonly kind: "settings.parse" | "task.parse" | "task.update" | "page.toggle" | "task.toggle" | "collate" | "file.tree" | "wiki.tree" | "people.merge" | "handle.slug" | "collate.full" | "areas.parse" | "remote.parse" | "remote.same" | "area.of" | "collate.base" | "task.changes" | "search.area" | "search.excerpt" | "link.parse" | "link.format" | "web.url" | "task.comment" | "task.new" | "task.nextId" | "task.spelling" | "task.template" | "suggest.mentions" | "suggest.references" | "suggest.dates" | "page.name" | "link.relative" | "file.fragment" | "pull.parse" | "pull.edit" | "pull.write" | "pull.approvals" | "pull.misc" | "lines.authors" | "pull.suggestion" | "plan.tasks" | "plan.timelog" | "plan.format";
  readonly input: Record<string, any>;
}

const settings = new SettingsEngine();
const tasks = new TaskEngine();
const wiki = new WikiEngine();
const people = new PeopleEngine();
const search = new SearchEngine();
const pullEngine = new PullEngine();

/** `value` with every object's keys in order, so both sides compare without caring how they built them. */
function sorted(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(sorted);
  if (value && typeof value === "object") return Object.fromEntries(Object.keys(value).sort().map((key) => [key, sorted((value as any)[key])]));
  return value;
}

/**
 * content-store.ts areasAt: `git config --blob <commit>:.genbeya-content --list`
 * (here `--file`, the same parser), null when Git refuses it, then parseAreas,
 * which is private there and mirrored line for line.
 */
function areasOf(file: string | null): Record<string, string> {
  if (file === null) return Object.fromEntries(CONTENT_AREAS.map((area) => [area, "branch"]));
  const dir = mkdtempSync(join(tmpdir(), "areas-"));
  let listed: string | null;
  try {
    writeFileSync(join(dir, "areas"), file);
    listed = execFileSync("git", ["config", "--file", join(dir, "areas"), "--list"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  } catch {
    listed = null;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
  if (listed === null) return Object.fromEntries(CONTENT_AREAS.map((area) => [area, "branch"]));
  const values = new Map(listed.split("\n").map((line) => [line.slice(0, line.indexOf("=")), line.slice(line.indexOf("=") + 1).trim()]));
  return Object.fromEntries(CONTENT_AREAS.map((area) => [area, values.get(`areas.${area}`) === "branch" ? "branch" : "checkout"]));
}

/** What the desktop client sends to update a task: the whole task (task-model.ts inputOf) with the change applied. */
function inputOf(task: ReturnType<TaskEngine["parse"]>, change: Record<string, any>): TaskInput {
  return {
    title: task.title,
    status: task.status,
    priority: task.priority,
    assignee: task.assignee,
    labels: task.labels,
    type: task.type,
    fields: { ...task.fields, ...(change.fields ?? {}) },
    body: task.body,
    epic: task.epic,
    ...Object.fromEntries(Object.entries(change).filter(([key]) => key !== "fields")),
  } as TaskInput;
}

function run(c: Case): unknown {
  const i = c.input;
  switch (c.kind) {
    case "settings.parse":
      return { settings: settings.parse(i.content, settings.defaults(i.folderName), i.windows ?? false) };
    case "task.parse":
      return { task: tasks.parse(i.path, i.content, "hash", i.taskRoot) };
    case "task.update": {
      const task = tasks.parse(i.path, i.content, "hash", i.taskRoot);
      // Description edits as the editor sends them: a line appended, or the text replaced with CRLF lines.
      const body = i.edit === "append" ? `${task.body.trimEnd()}\n\nAdded on the phone.\n` : i.edit === "replace" ? "New text\r\n\r\n- [ ] item\r\n" : undefined;
      const change = { ...(i.change ?? {}), ...(body !== undefined && { body }) };
      return { output: tasks.serializeUpdate(i.content, tasks.validate(inputOf(task, change), i.statuses)) };
    }
    case "suggest.mentions":
      // What the comment box offers after `@`, and what picking the first inserts.
      return {
        output: i.queries.map((query: string) => {
          const found = mentionSuggestions(i.people, query);
          return { handles: found.map((person) => person.handle), insert: found[0] ? [mentionText(found[0], ""), mentionText(found[0], " x")] : null };
        }),
      };
    case "suggest.references":
      return { output: referenceCandidates({ ...i, statuses: [] }) };
    case "suggest.dates":
      // A typed date's label is in the user's language; the dates are what is inserted.
      return {
        output: i.queries.map((query: string) =>
          dateSuggestions(query, i.today).map((s) => ({ date: s.date, label: s.date === query.trim() ? null : s.label })),
        ),
      };
    case "task.new":
      // content-manager.ts createTask: validate, then serializeNew.
      return { output: tasks.serializeNew(i.id, tasks.validate(i.input, i.statuses)) };
    case "task.nextId": {
      const taken = new Set(i.taken);
      return { output: tasks.nextId(i.prefix, i.ids, (id) => taken.has(id)) };
    }
    case "task.spelling":
      return { output: i.epics.map((epic: string) => tasks.existingSpelling(epic, i.files, i.taskRoot)) };
    case "task.template":
      if (i.types)
        return {
          output: {
            templates: i.types.map((type: string) => tasks.newTemplate(type)),
            paths: i.paths.map((type: string) => { try { return tasks.templatePath("tasks", type); } catch (error) { return { error: (error as Error).message }; } }),
          },
        };
      return { output: tasks.parseTemplate(i.content) };
    case "page.toggle": {
      // wiki-page.ts toggleCheckbox: offsets count from the end of the frontmatter.
      const at = i.content.length - stripFrontmatter(i.content).length + i.offset;
      return { output: toggleCheckboxAt(i.content, at) };
    }
    case "collate":
      // The comparison Genbeya sorts names and titles with (file-tree.ts, wiki-engine.ts).
      return { output: [...i.strings].sort((a: string, b: string) => a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" })) };
    case "link.parse":
      return { output: i.texts.map((text: string) => { const link = parseGenbeyaLink(text); return link && { ...link, described: describeLinkItem(link.item) }; }) };
    case "link.format":
      return { output: i.links.map((link: any) => formatGenbeyaLink(link)) };
    case "web.url":
      return {
        output: {
          files: i.files.map(([remote, path, branch]: string[]) => webUrl(remote, { kind: "file", path, branch })),
          commits: i.commits.map(([remote, hash]: string[]) => webUrl(remote, { kind: "commit", hash })),
        },
      };
    case "search.area":
      return { output: i.settings.map((settings: any) => i.paths.map((path: string) => search.areaOf(path, settings))) };
    case "search.excerpt":
      return { output: i.lines.map(({ line, ranges }: any) => search.excerpt(line, ranges)) };
    case "area.of":
      return { output: i.settings.map((settings: any) => i.paths.map((path: string) => contentAreaOf(path, settings))) };
    case "remote.parse":
      return {
        output: i.urls.map((url: string) => ({ remote: parseRemote(url), helper: namesRemoteHelper(url), safe: withoutCredentials(url) })),
      };
    case "remote.same":
      return { output: i.pairs.map(([a, b]: [string, string]) => sameRepository(a, b)) };
    case "areas.parse":
      return { output: areasOf(i.file) };
    case "collate.base":
      // The comparison Genbeya sorts epics with (task-model.ts compareEpics).
      return { output: [...i.strings].sort((a: string, b: string) => a.localeCompare(b, undefined, { sensitivity: "base" })) };
    case "collate.full":
      // The comparison Genbeya sorts people with (people-engine.ts).
      return { output: [...i.strings].sort((a: string, b: string) => a.localeCompare(b)) };
    case "file.tree":
      return { output: buildFileTree(i.files) };
    case "plan.tasks": {
      // A project's tasks as planning sees them: effort, dependencies, the schedule, the calendar.
      const parsed = i.files.map((f: any) => tasks.parse(f.path, f.content, "hash", i.taskRoot));
      const plan = planning.planTasks(parsed);
      const dependencies = planning.dependenciesOf(plan, i.statuses);
      const schedule = planning.scheduleOf(plan, dependencies, i.statuses);
      const map = (m: ReadonlyMap<string, unknown>) => Object.fromEntries(m);
      return {
        output: sorted({
          plan,
          effort: plan.map((t) => planning.effortOf(t, t.status === i.statuses.at(-1))),
          durations: plan.map((t) => planning.durationOf(t)),
          dependencies: { waitsFor: map(dependencies.waitsFor), blocks: map(dependencies.blocks), problems: map(dependencies.problems), states: map(dependencies.states) },
          schedule,
          finishes: schedule.tasks.map((t) => planning.workdayDate(i.today, t.earlyFinish, i.calendar)),
          milestones: plan.map((t) => [planning.milestoneDue(t, i.calendar)?.name ?? null, planning.milestoneProblem(t, i.calendar)]),
        }),
      };
    }
    case "plan.timelog":
      // A description's time log read, and an entry added to it.
      return { output: sorted({ log: planning.timeLogOf(i.body), added: i.entries.map((e: any) => planning.addTimeEntry(i.body, e)), lines: i.entries.map((e: any) => planning.timeEntryLine(e)) }) };
    case "plan.format":
      return {
        output: {
          effort: i.values.map((v: any) => planning.parseEffort(v)),
          hours: i.numbers.map((n: number) => [planning.formatEffort(n), planning.formatVariance(n), planning.formatDays(n)]),
          workdays: i.days.map((d: any) => planning.workdayDate(d.today, d.days, i.calendar)),
          isWorkday: i.dates.map((d: string) => planning.isWorkday(d, i.calendar)),
        },
      };
    case "pull.suggestion":
      // The diff block of a suggestion: the selected lines removed, the edited ones added.
      return { output: i.pairs.map(([before, after]: [string, string]) => suggestionDiff(before, after)) };
    case "lines.authors":
      // Who added each line, from the file's history (newest first).
      return { output: lineAuthors(i.revisions, i.lines) };
    case "pull.parse": {
      // A pull request file: its fields, its body as read, and what is open.
      const pull = pullEngine.parse(i.path, i.content, "hash");
      const body = pulls.parsePullBody(pull.body);
      const open = pulls.openItems(body);
      return { output: sorted({ pull, body, open: { todos: open.todos.map((t) => t.line), topics: open.topics.map((t) => t.line) } }) };
    }
    case "pull.edit": {
      // One edit of a body, as the app's buttons make them.
      const a = i.args;
      const body: string = i.body;
      const result =
        i.op === "discussion" ? pulls.addDiscussionReply(body, a.reply)
        : i.op === "replyAt" ? pulls.addReplyAt(body, a.line, a.reply)
        : i.op === "topic" ? pulls.addTopic(body, a.title, a.location ?? null, a.reply ?? null)
        : i.op === "location" ? pulls.addLocation(body, a.line, a.location)
        : i.op === "setTodo" ? pulls.setTodo(body, a.line, a.done)
        : i.op === "dismiss" ? pulls.dismissTodo(body, a.line, a.reason)
        : i.op === "promote" ? pulls.promoteTodo(body, a.line, a.reference)
        : i.op === "shorten" ? pulls.shortenTopic(body, a.line, a.outcome)
        : i.op === "replyText" ? pulls.replyText(a.reply)
        : (() => { throw new Error(`Unknown op ${i.op}`); })();
      return { output: result };
    }
    case "pull.write": {
      // A new pull request file, or a file updated with an input checked first.
      const input = pullEngine.validate(i.input);
      return { output: i.original === undefined ? pullEngine.serializeNew(i.id, input, i.author) : pullEngine.serializeUpdate(i.original, input) };
    }
    case "pull.approvals": {
      // Which verdicts count, and the conditions for merging.
      const body = pulls.parsePullBody(i.body);
      const approvals = pulls.approvalsOf(body.replies, i.reviewers, new Map(Object.entries(i.changes)), i.current);
      const gates = pulls.gatesOf({ approvals, required: i.required, openTodos: i.openTodos, todosBlock: i.todosBlock, conflicts: i.conflicts, uncommitted: i.uncommitted, target: i.target });
      return { output: sorted({ approvals, gates, revisions: pulls.verdictRevisions(body.replies), tasks: pulls.taskIdsOf({ source: i.source ?? "", title: i.title ?? "", body: i.body }, i.prefix ?? "GENBEYA") }) };
    }
    case "pull.misc": {
      const pullsOn = (list: any[]) => list.map((p) => ({ ...p, reviewers: [], mergeCommit: null, body: "", hash: "", author: "", title: p.id, status: "open", path: `pulls/${p.id}.md` }));
      return {
        output: sorted({
          next: i.next.map((n: any) => pullEngine.nextId(n.prefix, n.ids, (id: string) => n.taken.includes(id))),
          files: i.files.map((f: string) => pullEngine.isPullFile(f, i.pullRoot)),
          path: pullEngine.pathOf(i.pullRoot, "PR-9"),
          merged: pullEngine.withBranches(pullsOn(i.present), pullsOn(i.onBranches)).map((p) => [p.id, p.branch ?? null]),
        }),
      };
    }
    case "file.fragment": {
      // The lines and revision a file reference's fragment names, and the fragment written back.
      return {
        output: i.fragments.map((fragment: string | null) => {
          const parsed = parseFileFragment(fragment ?? undefined);
          return { ...parsed, written: fileFragment(parsed) };
        }),
      };
    }
    case "link.relative": {
      // The link from a file to another, and where desktop resolves it back to.
      return {
        output: i.pairs.map(([from, to]: [string, string]) => {
          const link = relativeLinkPath(from, to);
          return { link, resolved: resolveLinkPath(from, link), fromRoot: resolveLinkPath(from, `/${to}`) };
        }),
      };
    }
    case "page.name": {
      // A name typed into New page (wiki-actions.ts createPage): its file, why
      // it is refused, the new page's title and text; and the name a page
      // under `parent` starts from.
      const settings = { wikiRoot: i.root, wikiHome: "Home.md" } as any;
      return {
        output: {
          names: i.names.map((name: string) => {
            const path = pagePath(i.root, name);
            return { path, problem: pageNameProblem(name), page: wiki.isPage(path, settings), title: wiki.titleOf(path), text: wiki.newPage(path) };
          }),
          parents: i.parents.map((parent: string) => `${pageName(parent, i.root)}/`),
        },
      };
    }
    case "wiki.tree": {
      const settings = { wikiRoot: i.wikiRoot, wikiHome: i.wikiHome };
      return { output: { tree: wiki.tree(i.files, settings), pages: wiki.pages(i.files, settings) } };
    }
    case "people.merge": {
      const merged = people.merge(i.sources);
      return { output: { people: merged, me: i.identities.map((identity: any) => people.me(merged, identity)) } };
    }
    case "handle.slug":
      return { output: i.texts.map(handleSlug) };
    case "task.comment":
      // Comments are signed in local time; generate.mjs runs in UTC.
      if (i.op === "add") return { output: tasks.addComment(i.content, i.author, new Date(i.date), tasks.validComment(i.text)) };
      if (i.op === "edit") return { output: tasks.editComment(i.content, i.index, tasks.validComment(i.text)) };
      return { output: tasks.removeComment(i.content, i.index) };
    case "task.changes":
      return { output: tasks.changesBetween(i.before, i.after, i.taskRoot) };
    case "task.toggle": {
      // task-panel.ts toggleCheckbox: the description with the checkbox flipped.
      const task = tasks.parse(i.path, i.content, "hash", i.taskRoot);
      const change = { body: toggleCheckboxAt(task.body, i.offset) };
      return { output: tasks.serializeUpdate(i.content, tasks.validate(inputOf(task, change), i.statuses)) };
    }
  }
}

export function runCase(c: Case): unknown {
  try {
    return run(c);
  } catch (error) {
    return { error: (error as Error).message };
  }
}

export { desktopRepository } from "./desktop-repository";
