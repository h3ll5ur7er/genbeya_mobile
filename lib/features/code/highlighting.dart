import 'package:material_ui/material_ui.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/diff.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/gradle.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/makefile.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/objectivec.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/scss.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/swift.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/github-dark.dart';
import 'package:re_highlight/styles/github.dart';

/// Files larger than this are shown without highlighting: it would take
/// too long on a phone.
const highlightLimit = 256 * 1024;

final _highlight = Highlight()
  ..registerLanguages({
    'bash': langBash,
    'c': langC,
    'cpp': langCpp,
    'csharp': langCsharp,
    'css': langCss,
    'dart': langDart,
    'diff': langDiff,
    'dockerfile': langDockerfile,
    'go': langGo,
    'gradle': langGradle,
    'ini': langIni,
    'java': langJava,
    'javascript': langJavascript,
    'json': langJson,
    'kotlin': langKotlin,
    'makefile': langMakefile,
    'markdown': langMarkdown,
    'objectivec': langObjectivec,
    'php': langPhp,
    'python': langPython,
    'ruby': langRuby,
    'rust': langRust,
    'scss': langScss,
    'sql': langSql,
    'swift': langSwift,
    'typescript': langTypescript,
    'xml': langXml,
    'yaml': langYaml,
  });

const _byExtension = {
  'sh': 'bash',
  'bash': 'bash',
  'zsh': 'bash',
  'c': 'c',
  'h': 'c',
  'cc': 'cpp',
  'cpp': 'cpp',
  'cxx': 'cpp',
  'hpp': 'cpp',
  'cs': 'csharp',
  'css': 'css',
  'dart': 'dart',
  'diff': 'diff',
  'patch': 'diff',
  'go': 'go',
  'gradle': 'gradle',
  'ini': 'ini',
  'toml': 'ini',
  'cfg': 'ini',
  'properties': 'ini',
  'java': 'java',
  'js': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'jsx': 'javascript',
  'json': 'json',
  'jsonc': 'json',
  'arb': 'json',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'md': 'markdown',
  'markdown': 'markdown',
  'm': 'objectivec',
  'mm': 'objectivec',
  'php': 'php',
  'py': 'python',
  'rb': 'ruby',
  'rs': 'rust',
  'scss': 'scss',
  'sass': 'scss',
  'less': 'scss',
  'sql': 'sql',
  'swift': 'swift',
  'ts': 'typescript',
  'tsx': 'typescript',
  'mts': 'typescript',
  'xml': 'xml',
  'html': 'xml',
  'htm': 'xml',
  'svg': 'xml',
  'plist': 'xml',
  'xib': 'xml',
  'vue': 'xml',
  'yml': 'yaml',
  'yaml': 'yaml',
};

/// The language [path] is highlighted as; null for plain text.
String? languageOf(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final lower = name.toLowerCase();
  if (lower == 'dockerfile' || lower.startsWith('dockerfile.')) {
    return 'dockerfile';
  }
  if (lower == 'makefile' || lower == 'gnumakefile') return 'makefile';
  final dot = lower.lastIndexOf('.');
  return dot < 0 ? null : _byExtension[lower.substring(dot + 1)];
}

/// [text] as one span per line, highlighted as [language] in the light or
/// dark theme, each line without its line break.
List<TextSpan> highlightLines(
  String text,
  String? language, {
  required bool dark,
}) {
  final lines = text.split('\n');
  if (language == null || text.length > highlightLimit) {
    return [for (final line in lines) TextSpan(text: _withoutCr(line))];
  }
  final TextSpan? whole;
  try {
    final renderer = TextSpanRenderer(
      null,
      dark ? githubDarkTheme : githubTheme,
    );
    _highlight.highlight(code: text, language: language).render(renderer);
    whole = renderer.span;
  } on Object {
    return [for (final line in lines) TextSpan(text: _withoutCr(line))];
  }
  if (whole == null) {
    return [for (final line in lines) TextSpan(text: _withoutCr(line))];
  }
  // Walk the spans, cutting them at line breaks, each piece keeping its style.
  final result = <TextSpan>[];
  var current = <TextSpan>[];
  void visit(InlineSpan span, TextStyle? style) {
    if (span is! TextSpan) return;
    final merged = style?.merge(span.style) ?? span.style;
    final text = span.text;
    if (text != null) {
      final parts = text.split('\n');
      for (var i = 0; i < parts.length; i++) {
        if (i > 0) {
          result.add(TextSpan(children: current));
          current = <TextSpan>[];
        }
        final part = _withoutCr(parts[i]);
        if (part.isNotEmpty) current.add(TextSpan(text: part, style: merged));
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      visit(child, merged);
    }
  }

  visit(whole, null);
  result.add(TextSpan(children: current));
  return result;
}

String _withoutCr(String line) =>
    line.endsWith('\r') ? line.substring(0, line.length - 1) : line;
