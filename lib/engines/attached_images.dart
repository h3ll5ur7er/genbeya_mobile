/// Where images added to pages go and what they are called
/// ([[Attached images#the-convention]], [[GM-16]]): the wiki's `images/`
/// folder, `<date>-<slug>.<extension>`, linked relative to the page.
library;

import 'repository_path.dart';

/// The folder a wiki's images go in.
String pageImageFolder(String wikiRoot) =>
    wikiRoot.isEmpty ? 'images' : '$wikiRoot/images';

/// The slug of [alt]: lowercase letters, digits and dashes, at most 60
/// characters; [fallback] (`photo`, `screenshot`) when nothing is left.
String imageSlug(String alt, {String fallback = 'photo'}) {
  var slug = alt
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 60) {
    slug = slug.substring(0, 60).replaceAll(RegExp(r'-+$'), '');
  }
  return slug.isEmpty ? fallback : slug;
}

/// The path of a new image in [folder]: `<date>-<slug>.<extension>`, with
/// `-2`, `-3` when [taken] has the name already.
String imagePath(
  String folder,
  String date,
  String alt,
  String extension,
  bool Function(String path) taken, {
  String fallback = 'photo',
}) {
  final base = '$folder/$date-${imageSlug(alt, fallback: fallback)}';
  var path = '$base.$extension';
  for (var n = 2; taken(path); n++) {
    path = '$base-$n.$extension';
  }
  return path;
}

/// The Markdown that shows [image] in [page]: `![alt](images/…)`, relative
/// to the page. Brackets and line breaks in [alt] would end it early, so
/// they become spaces.
String pageImageReference(String page, String image, String alt) {
  final text = alt
      .replaceAll(RegExp(r'[\[\]\r\n]+'), ' ')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();
  return '![$text](${relativeLinkPath(page, image)})';
}
