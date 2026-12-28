import 'dart:math' as math;

import '../widgets/common.dart' show canonicalNoteSubjectName;
import 'api.dart';
import 'models.dart';

/// What is put on the pages of a note's book print (drawings, margin notes, bookmarks) is saved under the note's id plus this.
const int kBookMarksBase = 1000000000;

/// A hand-drawn note has a second print, laid out as pages of a book; Book view opens that one.
class BookPrint {
  final String v; // "bk" and the start of the file's hash
  final int pages;
  const BookPrint(this.v, this.pages);
  String get sha => v.startsWith('bk') ? v.substring(2) : '';

  static BookPrint? of(Note note) {
    final b = asMap(note.raw['book']);
    final v = asStr(b['v']), pages = asInt(b['pages']);
    return v.isEmpty || pages < 1 ? null : BookPrint(v, pages);
  }
}

/// The same place in a print of another length: first page to first, last to last, the rest in proportion.
int mapPage(int page, int from, int to) {
  final p = math.max(1, page);
  if (from < 2 || to < 1 || from == to) return to >= 1 ? math.min(p, to) : p;
  if (p >= from) return to;
  // only the last page of one is the last page of the other: reaching it is what marks a note as read
  return (1 + ((p - 1) * (to - 1) / (from - 1)).round()).clamp(1, to > 1 ? to - 1 : 1);
}

/// The note after ([dir] 1) or before (-1) this one in its subject, in the order of the shelf. A topic with an HL and an
/// SL edition counts once, in the edition that is being read.
Note? noteBeside(List<Note> library, Note note, int dir) {
  final subject = canonicalNoteSubjectName(note.subject);
  String topic(Note n) => n.code.isNotEmpty ? n.code : n.title;
  final row = <String, Note>{};
  for (final n in library) {
    if (!n.hasPdf || canonicalNoteSubjectName(n.subject) != subject) continue;
    final old = row[topic(n)];
    if (old == null || n.id == note.id || old.id != note.id && n.level == note.level && old.level != note.level) row[topic(n)] = n;
  }
  final list = row.values.toList();
  final at = list.indexWhere((n) => n.id == note.id);
  final to = at + dir;
  return at < 0 || to < 0 || to >= list.length ? null : list[to];
}
