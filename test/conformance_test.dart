import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:genbeya_mobile/contracts/model.dart';
import 'package:genbeya_mobile/engines/checkbox_engine.dart';
import 'package:genbeya_mobile/engines/collation.dart';
import 'package:genbeya_mobile/engines/content_layout.dart';
import 'package:genbeya_mobile/engines/file_tree.dart';
import 'package:genbeya_mobile/engines/genbeya_link.dart';
import 'package:genbeya_mobile/engines/people.dart';
import 'package:genbeya_mobile/engines/people_engine.dart';
import 'package:genbeya_mobile/engines/remote_url.dart';
import 'package:genbeya_mobile/engines/search_engine.dart';
import 'package:genbeya_mobile/engines/line_origins.dart';
import 'package:genbeya_mobile/engines/planning.dart';
import 'package:genbeya_mobile/engines/pull_engine.dart';
import 'package:genbeya_mobile/engines/time_log.dart';
import 'package:genbeya_mobile/engines/pull_requests.dart';
import 'package:genbeya_mobile/engines/references.dart';
import 'package:genbeya_mobile/engines/repository_path.dart';
import 'package:genbeya_mobile/engines/wiki_engine.dart';
import 'package:genbeya_mobile/engines/js.dart';
import 'package:genbeya_mobile/engines/settings_engine.dart';
import 'package:genbeya_mobile/engines/task_engine.dart';
import 'package:genbeya_mobile/managers/suggestions.dart';

/// Runs every case in tool/conformance/cases through the Dart engines and
/// compares with what Genbeya's engines produced (tool/conformance/expected,
/// written by `npm run expected` there). See docs/Architecture.md, Conformance.
void main() {
  final cases =
      Directory('tool/conformance/cases')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  for (final file in cases) {
    final c = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final expected = jsonDecode(
      File(file.path.replaceFirst('/cases/', '/expected/')).readAsStringSync(),
    ) as Map<String, Object?>;
    test('${c['kind']} ${c['id']}', () {
      final actual = _run(
        c['kind']! as String,
        c['input']! as Map<String, Object?>,
      );
      final error = expected['error'] as String?;
      if (error != null) {
        expect(
          actual['error'],
          isNotNull,
          reason: 'Genbeya refuses this: $error',
        );
        if (actual['fromYaml'] != true) expect(actual['error'], error);
        return;
      }
      expect(actual['error'], isNull, reason: 'Genbeya accepts this');
      final key = expected.keys.firstWhere((k) => k != 'genbeya');
      expect(jsJson(actual[key]), jsJson(expected[key]));
    });
  }
}

final _settings = SettingsEngine();
final _tasks = TaskEngine();
final _wiki = WikiEngine();
final _people = PeopleEngine();
final _search = SearchEngine();

Map<String, Object?> _run(String kind, Map<String, Object?> input) {
  try {
    switch (kind) {
      case 'settings.parse':
        final settings = _settings.parse(
          input['content']! as String,
          _settings.defaults(input['folderName']! as String),
          input['windows'] as bool? ?? false,
        );
        return {'settings': settings.toJson()};
      case 'task.parse':
        final task = _tasks.parse(
          input['path']! as String,
          input['content']! as String,
          'hash',
          input['taskRoot']! as String,
        );
        return {'task': task.toJson()};
      case 'task.update':
        final content = input['content']! as String;
        final task = _tasks.parse(
          input['path']! as String,
          content,
          'hash',
          input['taskRoot']! as String,
        );
        final change = input['change'] as Map<String, Object?>? ?? const {};
        final body = switch (input['edit']) {
          'append' => '${task.body.trimRight()}\n\nAdded on the phone.\n',
          'replace' => 'New text\r\n\r\n- [ ] item\r\n',
          _ => null,
        };
        final changedFields = (change['fields'] as Map<String, Object?>?)?.map(
          (k, v) => MapEntry<String, FieldValue>(
            k,
            v is List ? v.cast<String>() : v!,
          ),
        );
        final taskInput = task.toInput().copyWith(
          title: change['title'] as String?,
          status: change['status'] as String?,
          priority: change['priority'] as String?,
          labels: (change['labels'] as List?)?.cast<String>(),
          type: change['type'] as String?,
          assignee: change['assignee'] as String?,
          epic: change['epic'] as String?,
          body: body,
          fields: {...task.fields, ...?changedFields},
        );
        final statuses = (input['statuses']! as List).cast<String>();
        return {
          'output': _tasks.serializeUpdate(
            content,
            _tasks.validate(taskInput, statuses),
          ),
        };
      case 'suggest.mentions':
        final people = [
          for (final p
              in (input['people']! as List).cast<Map<String, Object?>>())
            Person(
              handle: p['handle']! as String,
              name: p['name']! as String,
              email: p['email'] as String?,
              aliases: (p['aliases']! as List).cast<String>(),
              commits: p['commits']! as int,
            ),
        ];
        return {
          'output': [
            for (final query in (input['queries']! as List).cast<String>())
              () {
                final found = mentionSuggestions(people, query);
                return {
                  'handles': [for (final p in found) p.handle],
                  'insert': found.isEmpty
                      ? null
                      : [
                          mentionText(found[0], ''),
                          mentionText(found[0], ' x'),
                        ],
                };
              }(),
          ],
        };
      case 'suggest.references':
        final tasks = [
          for (final t
              in (input['tasks']! as List).cast<Map<String, Object?>>())
            _tasks.parse(
              t['path']! as String,
              '---\nid: ${t['id']}\ntitle: "${t['title']}"\nstatus: ${t['status']}\n---\n',
              'hash',
              'tasks',
            ),
        ];
        return {
          'output': [
            for (final c in referenceCandidates(
              tasks: tasks,
              pages: [
                for (final p
                    in (input['pages']! as List).cast<Map<String, Object?>>())
                  (path: p['path']! as String, title: p['title']! as String),
              ],
              files: (input['files']! as List).cast<String>(),
              wikiRoot: input['wikiRoot']! as String,
            ))
              {
                'target': c.target,
                'label': c.label,
                'detail': ?c.detail,
                'kind': c.kind,
              },
          ],
        };
      case 'suggest.dates':
        final today = input['today']! as String;
        return {
          'output': [
            for (final query in (input['queries']! as List).cast<String>())
              [
                for (final s in dateSuggestions(query, today))
                  {
                    'date': s.date,
                    'label': s.date == query.trim() ? null : s.label,
                  },
              ],
          ],
        };
      case 'task.new':
        final statuses = (input['statuses']! as List).cast<String>();
        return {
          'output': _tasks.serializeNew(
            input['id']! as String,
            _tasks.validate(
              _taskInput(input['input']! as Map<String, Object?>),
              statuses,
            ),
          ),
        };
      case 'task.nextId':
        final taken = (input['taken']! as List).cast<String>().toSet();
        return {
          'output': _tasks.nextId(
            input['prefix']! as String,
            (input['ids']! as List).cast<String>(),
            taken.contains,
          ),
        };
      case 'task.spelling':
        final files = (input['files']! as List).cast<String>();
        return {
          'output': [
            for (final epic in (input['epics']! as List).cast<String>())
              _tasks.existingSpelling(
                epic,
                files,
                input['taskRoot']! as String,
              ),
          ],
        };
      case 'task.template':
        if (input['types'] case final List types) {
          return {
            'output': {
              'templates': [
                for (final type in types.cast<String>())
                  _tasks.newTemplate(type),
              ],
              'paths': [
                for (final type in (input['paths']! as List).cast<String>())
                  _orError(() => _tasks.templatePath('tasks', type)),
              ],
            },
          };
        }
        return {
          'output': _tasks.parseTemplate(input['content']! as String).toJson(),
        };
      case 'collate':
        final strings = (input['strings']! as List).cast<String>().toList();
        stableSort(strings, collate);
        return {'output': strings};
      case 'link.parse':
        Map<String, Object?> itemJson(LinkItem item) => {
          'kind': item.kind,
          switch (item.kind) {
            'task' => 'id',
            'commit' => 'hash',
            _ => 'path',
          }: item.value,
        };
        return {
          'output': [
            for (final text in (input['texts']! as List).cast<String>())
              switch (parseGenbeyaLink(text)) {
                null => null,
                final link => {
                  'remote': link.remote,
                  'item': itemJson(link.item),
                  'described': describeLinkItem(link.item),
                },
              },
          ],
        };
      case 'link.format':
        return {
          'output': [
            for (final link
                in (input['links']! as List).cast<Map<String, Object?>>())
              () {
                final item = link['item']! as Map<String, Object?>;
                final value =
                    (item['id'] ?? item['hash'] ?? item['path'])! as String;
                return formatGenbeyaLink(link['remote']! as String, (
                  kind: item['kind']! as String,
                  value: value,
                ));
              }(),
          ],
        };
      case 'web.url':
        return {
          'output': {
            'files': [
              for (final f in (input['files']! as List).cast<List>())
                webFileUrl(
                  f[0] as String,
                  path: f[1] as String,
                  branch: f[2] as String,
                ),
            ],
            'commits': [
              for (final c in (input['commits']! as List).cast<List>())
                webCommitUrl(c[0] as String, c[1] as String),
            ],
          },
        };
      case 'search.area':
        final paths = (input['paths']! as List).cast<String>();
        return {
          'output': [
            for (final settings
                in (input['settings']! as List).cast<Map<String, Object?>>())
              [
                for (final path in paths)
                  _search.areaOf(
                    path,
                    wikiRoot: settings['wikiRoot']! as String,
                    taskRoot: settings['taskRoot']! as String,
                    pullRoot: settings['pullRoot']! as String,
                  ),
              ],
          ],
        };
      case 'search.excerpt':
        return {
          'output': [
            for (final item
                in (input['lines']! as List).cast<Map<String, Object?>>())
              () {
                final excerpt = _search.excerpt(item['line']! as String, [
                  for (final range
                      in (item['ranges']! as List).cast<Map<String, Object?>>())
                    (start: range['start']! as int, end: range['end']! as int),
                ]);
                return {
                  'text': excerpt.text,
                  'ranges': [
                    for (final range in excerpt.ranges)
                      {'start': range.start, 'end': range.end},
                  ],
                };
              }(),
          ],
        };
      case 'area.of':
        final paths = (input['paths']! as List).cast<String>();
        return {
          'output': [
            for (final settings
                in (input['settings']! as List).cast<Map<String, Object?>>())
              [
                for (final path in paths)
                  contentAreaOf(
                    path,
                    wikiRoot: settings['wikiRoot']! as String,
                    taskRoot: settings['taskRoot']! as String,
                    pullRoot: settings['pullRoot']! as String,
                  ),
              ],
          ],
        };
      case 'remote.parse':
        return {
          'output': [
            for (final url in (input['urls']! as List).cast<String>())
              {
                'remote': parseRemote(url)?.toJson(),
                'helper': namesRemoteHelper(url),
                'safe': withoutCredentials(url),
              },
          ],
        };
      case 'remote.same':
        return {
          'output': [
            for (final pair in (input['pairs']! as List).cast<List>())
              sameRepository(pair[0] as String, pair[1] as String),
          ],
        };
      case 'areas.parse':
        return {
          'output': {
            for (final e in areasOf(input['file'] as String?).entries)
              e.key: e.value.name,
          },
        };
      case 'collate.base':
        final strings = (input['strings']! as List).cast<String>().toList();
        stableSort(strings, collateBase);
        return {'output': strings};
      case 'collate.full':
        final strings = (input['strings']! as List).cast<String>().toList();
        stableSort(strings, collateFull);
        return {'output': strings};
      case 'file.tree':
        final files = (input['files']! as List).cast<String>();
        return {
          'output': [for (final node in buildFileTree(files)) node.toJson()],
        };
      case 'plan.tasks':
        final root = input['taskRoot']! as String;
        final statuses = (input['statuses']! as List).cast<String>();
        final plan = planTasks([
          for (final f
              in (input['files']! as List).cast<Map<String, Object?>>())
            _tasks.parse(
              f['path']! as String,
              f['content']! as String,
              'hash',
              root,
            ),
        ]);
        final dependencies = dependenciesOf(plan, statuses);
        final schedule = scheduleOf(plan, dependencies, statuses);
        final calendar = _calendar(input['calendar']! as Map<String, Object?>);
        return {
          'output': _sorted({
            'plan': [for (final t in plan) t.toJson()],
            'effort': [
              for (final t in plan)
                if (effortOf(
                      t.fields,
                      t.logged,
                      done: t.status == statuses.last,
                    )
                    case final e)
                  {
                    'estimate': e.estimate,
                    'logged': e.logged,
                    'remaining': e.remaining,
                    'forecast': e.forecast,
                    'variance': e.variance,
                  },
            ],
            'durations': [
              for (final t in plan)
                if (durationOf(t.fields) case final d)
                  d == null ? null : {'days': d.days, 'from': d.from},
            ],
            'dependencies': {
              'waitsFor': dependencies.waitsFor,
              'blocks': dependencies.blocks,
              'problems': dependencies.problems,
              'states': dependencies.states,
            },
            'schedule': {
              'tasks': [
                for (final t in schedule.tasks)
                  {
                    'id': t.id,
                    'duration': t.duration,
                    'earlyStart': t.earlyStart,
                    'earlyFinish': t.earlyFinish,
                    'lateStart': t.lateStart,
                    'lateFinish': t.lateFinish,
                    'float': t.float,
                    'freeFloat': t.freeFloat,
                    'critical': t.critical,
                  },
              ],
              'length': schedule.length,
              'undetermined': schedule.undetermined,
              'cyclic': schedule.cyclic,
            },
            'finishes': [
              for (final t in schedule.tasks)
                workdayDate(input['today']! as String, t.earlyFinish, calendar),
            ],
            'milestones': [
              for (final t in plan)
                [
                  milestoneDue(t.fields, calendar)?.name,
                  milestoneProblem(t.fields, calendar),
                ],
            ],
          }),
        };
      case 'plan.timelog':
        final body = input['body']! as String;
        final entries = [
          for (final e
              in (input['entries']! as List).cast<Map<String, Object?>>())
            (
              date: e['date']! as String,
              author: e['author']! as String,
              hours: e['hours']! as num,
              note: e['note']! as String,
            ),
        ];
        final log = timeLogOf(body);
        return {
          'output': _sorted({
            'log': {
              'entries': [
                for (final e in log.entries)
                  {
                    'date': e.date,
                    'author': e.author,
                    'hours': e.hours,
                    'note': e.note,
                  },
              ],
              'unreadable': log.unreadable,
              'total': log.total,
            },
            'added': [for (final e in entries) addTimeEntry(body, e)],
            'lines': [for (final e in entries) timeEntryLine(e)],
          }),
        };
      case 'plan.format':
        final calendar = _calendar(input['calendar']! as Map<String, Object?>);
        return {
          'output': {
            'effort': [
              for (final v in input['values']! as List) parseEffort(v),
            ],
            'hours': [
              for (final n in (input['numbers']! as List).cast<num>())
                [formatEffort(n), formatVariance(n), formatDays(n)],
            ],
            'workdays': [
              for (final d
                  in (input['days']! as List).cast<Map<String, Object?>>())
                workdayDate(d['today']! as String, d['days']! as num, calendar),
            ],
            'isWorkday': [
              for (final d in (input['dates']! as List).cast<String>())
                isWorkday(d, calendar),
            ],
          },
        };
      case 'pull.suggestion':
        return {
          'output': [
            for (final pair in (input['pairs']! as List).cast<List>())
              suggestionDiff(pair[0] as String, pair[1] as String),
          ],
        };
      case 'lines.authors':
        return {
          'output': lineAuthors([
            for (final r
                in (input['revisions']! as List).cast<Map<String, Object?>>())
              (
                author: r['author']! as String,
                before: r['before'] as String?,
                after: r['after'] as String?,
              ),
          ], (input['lines']! as List).cast<String>()),
        };
      case 'pull.parse':
        final pull = _pulls.parse(
          input['path']! as String,
          input['content']! as String,
          'hash',
        );
        final body = parsePullBody(pull.body);
        final open = openItems(body);
        return {
          'output': _sorted({
            'pull': pull.toJson(),
            'body': _bodyJson(body),
            'open': {
              'todos': [for (final t in open.todos) t.line],
              'topics': [for (final t in open.topics) t.line],
            },
          }),
        };
      case 'pull.edit':
        final a = input['args']! as Map<String, Object?>;
        final body = input['body']! as String;
        int line() => (a['line']! as num).toInt();
        return {
          'output': switch (input['op']) {
            'discussion' => addDiscussionReply(body, _newReply(a['reply'])!),
            'replyAt' => addReplyAt(body, line(), _newReply(a['reply'])!),
            'topic' => addTopic(
              body,
              a['title']! as String,
              _newLocation(a['location']),
              _newReply(a['reply']),
            ),
            'location' => addLocation(
              body,
              line(),
              _newLocation(a['location'])!,
            ),
            'setTodo' => setTodo(body, line(), a['done']! as bool),
            'dismiss' => dismissTodo(body, line(), a['reason']! as String),
            'promote' => promoteTodo(body, line(), a['reference']! as String),
            'shorten' => shortenTopic(body, line(), a['outcome']! as String),
            'replyText' => replyText(_newReply(a['reply'])!),
            final op => throw StateError('Unknown op $op'),
          },
        };
      case 'pull.write':
        final checked = _pulls.validate(
          (input['input']! as Map).cast<String, Object?>(),
        );
        return {
          'output': input.containsKey('original')
              ? _pulls.serializeUpdate(input['original']! as String, checked)
              : _pulls.serializeNew(
                  input['id']! as String,
                  checked,
                  input['author']! as String,
                ),
        };
      case 'pull.approvals':
        final body = parsePullBody(input['body']! as String);
        final approvals = approvalsOf(
          body.replies,
          (input['reviewers']! as List).cast<String>(),
          (input['changes']! as Map).cast<String, String?>(),
          input['current'] as String?,
        );
        final gates = gatesOf(
          approvals: approvals,
          required: (input['required']! as num).toInt(),
          openTodos: (input['openTodos']! as num).toInt(),
          todosBlock: input['todosBlock'] as bool? ?? true,
          conflicts: input['conflicts'] as bool?,
          uncommitted: (input['uncommitted'] as num?)?.toInt(),
          target: input['target']! as String,
        );
        return {
          'output': _sorted({
            'approvals': {
              'reviewers': [
                for (final r in approvals.reviewers)
                  {
                    'person': r.person,
                    'reply': _replyJson(r.reply),
                    'approval': r.approval,
                  },
              ],
              'effective': approvals.effective,
              'stale': approvals.stale,
              'changesRequested': approvals.changesRequested,
              'waitingFor': approvals.waitingFor,
            },
            'gates': [
              for (final g in gates)
                {'key': g.key, 'state': g.state, 'text': g.text},
            ],
            'revisions': verdictRevisions(body.replies),
            'tasks': taskIdsOf((
              source: input['source'] as String? ?? '',
              title: input['title'] as String? ?? '',
              body: input['body']! as String,
            ), input['prefix'] as String? ?? 'GENBEYA'),
          }),
        };
      case 'pull.misc':
        final root = input['pullRoot']! as String;
        List<PullRequest> pullsOn(List<Object?> list) => [
          for (final p in list.cast<Map<String, Object?>>())
            PullRequest(
              id: p['id']! as String,
              path: 'pulls/${p['id']}.md',
              title: p['id']! as String,
              status: 'open',
              author: '',
              source: p['source']! as String,
              target: '',
              reviewers: const [],
              mergeCommit: null,
              body: '',
              hash: '',
              branch: p['branch'] as String?,
            ),
        ];
        return {
          'output': _sorted({
            'next': [
              for (final n
                  in (input['next']! as List).cast<Map<String, Object?>>())
                _pulls.nextId(
                  n['prefix']! as String,
                  (n['ids']! as List).cast<String>(),
                  (id) => (n['taken']! as List).contains(id),
                ),
            ],
            'files': [
              for (final f in (input['files']! as List).cast<String>())
                _pulls.isPullFile(f, root),
            ],
            'path': _pulls.pathOf(root, 'PR-9'),
            'merged': [
              for (final p in _pulls.withBranches(
                pullsOn(input['present']! as List),
                pullsOn(input['onBranches']! as List),
              ))
                [p.id, p.branch],
            ],
          }),
        };
      case 'file.fragment':
        return {
          'output': [
            for (final fragment in input['fragments']! as List)
              if (parseFileFragment(fragment as String?) case final parsed)
                {
                  'lines': parsed.lines == null
                      ? null
                      : {'from': parsed.lines!.from, 'to': parsed.lines!.to},
                  'revision': parsed.revision,
                  'written': fileFragment(parsed),
                },
          ],
        };
      case 'link.relative':
        return {
          'output': [
            for (final pair in (input['pairs']! as List).cast<List>())
              if ((pair[0] as String, pair[1] as String) case (
                final from,
                final to,
              ))
                if (relativeLinkPath(from, to) case final link)
                  {
                    'link': link,
                    'resolved': resolveLinkPath(from, link),
                    'fromRoot': resolveLinkPath(from, '/$to'),
                  },
          ],
        };
      case 'page.name':
        final root = input['root']! as String;
        return {
          'output': {
            'names': [
              for (final name in (input['names']! as List).cast<String>())
                if (pagePath(root, name) case final path)
                  {
                    'path': path,
                    'problem': pageNameProblem(name),
                    'page': _wiki.isPage(path, wikiRoot: root),
                    'title': _wiki.titleOf(path),
                    'text': _wiki.newPage(path),
                  },
            ],
            'parents': [
              for (final parent in (input['parents']! as List).cast<String>())
                '${pageName(parent, root)}/',
            ],
          },
        };
      case 'wiki.tree':
        final files = (input['files']! as List).cast<String>();
        final wikiRoot = input['wikiRoot']! as String;
        final wikiHome = input['wikiHome']! as String;
        return {
          'output': {
            'tree': [
              for (final node in _wiki.tree(
                files,
                wikiRoot: wikiRoot,
                wikiHome: wikiHome,
              ))
                node.toJson(),
            ],
            'pages': [
              for (final page in _wiki.pages(
                files,
                wikiRoot: wikiRoot,
                wikiHome: wikiHome,
              ))
                {'title': page.title, 'path': page.path},
            ],
          },
        };
      case 'people.merge':
        final sources = input['sources']! as Map<String, Object?>;
        List<String> strings(String key) =>
            (sources[key]! as List).cast<String>();
        final merged = _people.merge(
          PeopleSources(
            configured: [
              for (final entry
                  in (sources['configured']! as List)
                      .cast<Map<String, Object?>>())
                PersonEntry(
                  handle: entry['handle']! as String,
                  name: entry['name']! as String,
                  email: entry['email'] as String?,
                  aliases: (entry['aliases'] as List?)?.cast<String>(),
                ),
            ],
            authors: [
              for (final author
                  in (sources['authors']! as List).cast<Map<String, Object?>>())
                (
                  name: author['name']! as String,
                  email: author['email']! as String,
                  commits: author['commits']! as int,
                ),
            ],
            assignees: strings('assignees'),
            commenters: strings('commenters'),
          ),
        );
        return {
          'output': {
            'people': [for (final person in merged) person.toJson()],
            'me': [
              for (final identity
                  in (input['identities']! as List)
                      .cast<Map<String, Object?>>())
                _people.me(merged, (
                  name: identity['name']! as String,
                  email: identity['email']! as String,
                )),
            ],
          },
        };
      case 'handle.slug':
        return {
          'output': [
            for (final text in (input['texts']! as List).cast<String>())
              handleSlug(text),
          ],
        };
      case 'task.comment':
        final content = input['content']! as String;
        return {
          'output': switch (input['op']) {
            'add' => _tasks.addComment(
              content,
              input['author']! as String,
              DateTime.parse(input['date']! as String).toUtc(),
              _tasks.validComment(input['text']! as String),
            ),
            'edit' => _tasks.editComment(
              content,
              input['index']! as int,
              _tasks.validComment(input['text']! as String),
            ),
            _ => _tasks.removeComment(content, input['index']! as int),
          },
        };
      case 'task.changes':
        ({String path, String? content})? version(Object? value) =>
            value is Map<String, Object?>
            ? (
                path: value['path']! as String,
                content: value['content'] as String?,
              )
            : null;
        return {
          'output': _tasks.changesBetween(
            version(input['before']),
            version(input['after'])!,
            input['taskRoot']! as String,
          ),
        };
      case 'page.toggle':
        // Where an item starts, the app's checked toggle writes Genbeya's
        // bytes; elsewhere it refuses, and the lenient port still matches.
        final content = input['content']! as String;
        final offset = input['offset']! as int;
        final checked = togglePageCheckbox(content, offset);
        if ((checked != null) != input['item']) {
          return {'error': 'The item check disagrees at $offset.'};
        }
        final at = content.length - stripFrontmatter(content).length + offset;
        return {'output': checked ?? toggleCheckboxAt(content, at)};
      case 'task.toggle':
        final content = input['content']! as String;
        final offset = input['offset']! as int;
        final task = _tasks.parse(
          input['path']! as String,
          content,
          'hash',
          input['taskRoot']! as String,
        );
        final checked = toggleDescriptionCheckbox(task.body, offset);
        if ((checked != null) != input['item']) {
          return {'error': 'The item check disagrees at $offset.'};
        }
        final body = checked ?? toggleCheckboxAt(task.body, offset);
        final statuses = (input['statuses']! as List).cast<String>();
        return {
          'output': _tasks.serializeUpdate(
            content,
            _tasks.validate(task.toInput().copyWith(body: body), statuses),
          ),
        };
    }
    throw StateError('Unknown case kind $kind');
  } on SettingsException catch (error) {
    return {'error': error.message, 'fromYaml': error.fromYaml};
  } on TaskException catch (error) {
    return {'error': error.message, 'fromYaml': error.fromYaml};
  } on PullException catch (error) {
    return {'error': error.message};
  } on PullBodyException catch (error) {
    return {'error': error.message};
  }
}

FieldValue _fieldValue(Object? value) =>
    value is List ? value.cast<String>() : value!;

/// A task input as the client sends it.
TaskInput _taskInput(Map<String, Object?> json) => TaskInput(
  title: json['title']! as String,
  status: json['status']! as String,
  priority: json['priority']! as String,
  assignee: json['assignee']! as String,
  labels: (json['labels']! as List).cast<String>(),
  body: json['body']! as String,
  epic: json['epic']! as String,
  type: json['type'] as String?,
  fields: (json['fields'] as Map<String, Object?>?)?.map(
    (k, v) => MapEntry(k, _fieldValue(v)),
  ),
);

Object? _orError(Object? Function() run) {
  try {
    return run();
  } on TaskException catch (error) {
    return {'error': error.message};
  }
}

final _pulls = PullEngine();

/// [value] with every map's keys in order, as the runner writes the pull
/// request cases.
Object? _sorted(Object? value) => switch (value) {
  final List<Object?> list => [for (final v in list) _sorted(v)],
  final Map<Object?, Object?> map => {
    for (final key in map.keys.map((k) => k.toString()).toList()..sort())
      key: _sorted(map[key]),
  },
  _ => value,
};

Map<String, Object?> _replyJson(PullReply r) => {
  'author': r.author,
  'date': r.date,
  'verdict': r.verdict == null
      ? null
      : {'kind': r.verdict!.kind, 'revision': r.verdict!.revision},
  'text': r.text,
  'line': r.line,
};

Map<String, Object?> _todoJson(PullTodo t) => {
  'text': t.text,
  'done': t.done,
  'line': t.line,
};

Map<String, Object?> _bodyJson(PullBody b) => {
  'description': b.description,
  'topics': [
    for (final t in b.topics)
      {
        'title': t.title,
        'outcome': t.outcome,
        'replies': [for (final r in t.replies) _replyJson(r)],
        'todos': [for (final x in t.todos) _todoJson(x)],
        'locations': [
          for (final l in t.locations)
            {
              'reference': l.reference,
              'path': l.path,
              'lines': l.lines == null
                  ? null
                  : {'from': l.lines!.from, 'to': l.lines!.to},
              'revision': l.revision,
              'suggestion': l.suggestion,
              'replies': [for (final r in l.replies) _replyJson(r)],
              'todos': [for (final x in l.todos) _todoJson(x)],
              'line': l.line,
              'end': l.end,
            },
        ],
        'line': t.line,
        'end': t.end,
      },
  ],
  'discussion': [for (final r in b.discussion) _replyJson(r)],
  'todos': [for (final t in b.todos) _todoJson(t)],
  'replies': [for (final r in b.replies) _replyJson(r)],
  'unreadable': b.unreadable,
};

NewReply? _newReply(Object? value) {
  if (value is! Map) return null;
  final verdict = value['verdict'];
  return (
    author: value['author']! as String,
    date: value['date']! as String,
    text: value['text']! as String,
    verdict: verdict is Map
        ? (
            kind: verdict['kind']! as String,
            revision: verdict['revision'] as String?,
          )
        : null,
  );
}

NewLocation? _newLocation(Object? value) {
  if (value is! Map) return null;
  return (
    reference: value['reference']! as String,
    suggestion: value['suggestion'] as String?,
    reply: _newReply(value['reply']),
    todo: value['todo'] as String?,
  );
}

PlanCalendar _calendar(Map<String, Object?> c) => (
  workdays: (c['workdays']! as List).cast<String>(),
  holidays: (c['holidays']! as List).cast<String>(),
  milestones: [
    for (final m in (c['milestones']! as List).cast<Map<String, Object?>>())
      Milestone(name: m['name']! as String, due: m['due']! as String),
  ],
);
