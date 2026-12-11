import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

// Marks the words the user searched for inside a piece of text, so they can
// see why a remedy or product is in the list. With no search words it draws
// an ordinary Text, exactly as before.
//
// How a word is found (it follows the Shop search, see shop_screen.dart):
//   - upper / lower case does not matter;
//   - "B-12" is found by "b12" and "5-HTP" by "5htp" (hyphens and underscores
//     may be left out or typed as a space);
//   - a word of 1-2 letters, or one with a digit in it, only marks a whole
//     word ("c" marks "Vitamin C" but not the c in "Coconut");
//   - everything else marks wherever it appears ("nettle" marks "Nettle" and
//     "Stinging Nettle").

/// Marker colour used on white / beige cards.
const Color kSearchMarkColor = Color(0xFFFFD54F);

/// The words to mark for what the user typed into a search box.
/// "Stinging Nettle; Nettle" gives: "Stinging Nettle", "Stinging", "Nettle",
/// "Nettle" (each phrase as a whole, and each word on its own).
List<String> searchHighlightTerms(String raw) {
  final out = <String>[];
  for (final part in raw.split(RegExp(r'[,;]'))) {
    final phrase = part.trim();
    if (phrase.isEmpty) continue;
    out.add(phrase);
    for (final word in phrase.split(RegExp(r'\s+'))) {
      if (word.isNotEmpty && word != phrase) out.add(word);
    }
  }
  return out;
}

/// A text with the search words marked.
class HighlightedText extends StatelessWidget {
  const HighlightedText({
    super.key,
    required this.text,
    required this.terms,
    this.style,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.textAlign,
    this.markColor = kSearchMarkColor,
    this.excerpt = false,
  });

  final String text;
  final List<String> terms;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final TextAlign? textAlign;

  /// Background of a marked word (use white on the yellow title bar).
  final Color markColor;

  /// For a one-line preview of a long text: when the first marked word is far
  /// from the start, begin the line shortly before it so it can be seen.
  final bool excerpt;

  @override
  Widget build(BuildContext context) {
    var marks = _findMarks(text, terms);
    if (marks.isEmpty) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        softWrap: softWrap,
        textAlign: textAlign,
      );
    }

    var shown = text;
    if (excerpt && marks.first.start > _kExcerptLead) {
      var cut = marks.first.start - _kExcerptLead;
      final space = text.indexOf(' ', cut);
      if (space != -1 && space < marks.first.start) cut = space + 1;
      if (cut < text.length) {
        final unit = text.codeUnitAt(cut);
        if (unit >= 0xDC00 && unit <= 0xDFFF) cut++; // not in the middle of a pair
      }
      shown = '${String.fromCharCode(0x2026)}${text.substring(cut)}'; // "..." sign
      final shift = cut - 1; // the dots take one place
      marks = marks.map((m) => _Mark(m.start - shift, m.end - shift)).toList();
    }

    final markStyle = TextStyle(backgroundColor: markColor, color: AppColors.dark);
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in marks) {
      if (m.start > at) spans.add(TextSpan(text: shown.substring(at, m.start)));
      spans.add(TextSpan(text: shown.substring(m.start, m.end), style: markStyle));
      at = m.end;
    }
    if (at < shown.length) spans.add(TextSpan(text: shown.substring(at)));

    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
      textAlign: textAlign,
    );
  }
}

/// How many characters of context an [HighlightedText.excerpt] keeps in front
/// of the first marked word.
const int _kExcerptLead = 24;

/// One marked stretch of a text: from [start] up to (not including) [end].
class _Mark {
  _Mark(this.start, this.end);
  final int start;
  final int end;
}

/// A text flattened for matching, plus where each character came from.
class _Flat {
  _Flat(this.text, this.where);
  final String text;

  /// where[i] = position in the original text of the character at text[i].
  final List<int> where;
}

/// Letters and digits (accented letters too).
bool _isWordChar(int c) {
  if (c >= 48 && c <= 57) return true; // 0-9
  if (c >= 65 && c <= 90) return true; // A-Z
  if (c >= 97 && c <= 122) return true; // a-z
  return c >= 0xC0 && c != 0xD7 && c != 0xF7 && c < 0x2000;
}

bool _hasDigit(String s) {
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 48 && c <= 57) return true;
  }
  return false;
}

/// Lower-cases [s] and turns every run of other characters into one space.
/// With [glue], hyphens and underscores vanish instead ("B-12" -> "b12").
_Flat _flatten(String s, bool glue) {
  final out = StringBuffer();
  final where = <int>[];
  var pending = false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (_isWordChar(c)) {
      if (pending && where.isNotEmpty) {
        out.write(' ');
        where.add(i);
      }
      pending = false;
      final lower = s[i].toLowerCase();
      out.write(lower);
      for (var k = 0; k < lower.length; k++) {
        where.add(i);
      }
    } else if (!(glue && (c == 45 || c == 95))) {
      pending = true;
    }
  }
  return _Flat(out.toString(), where);
}

/// Every stretch of [text] that matches one of [terms], in order, with
/// overlapping or touching stretches joined.
List<_Mark> _findMarks(String text, List<String> terms) {
  if (text.isEmpty || terms.isEmpty) return <_Mark>[];

  final views = <_Flat>[_flatten(text, false), _flatten(text, true)];
  final found = <_Mark>[];

  for (final term in terms) {
    final needles = <String>{};
    final spaced = _flatten(term, false).text;
    final glued = _flatten(term, true).text;
    if (spaced.isNotEmpty) needles.add(spaced);
    if (glued.isNotEmpty) needles.add(glued);

    for (final needle in needles) {
      final wholeWord = needle.length < 3 || _hasDigit(needle);
      for (final view in views) {
        final hay = view.text;
        var from = 0;
        while (true) {
          final s = hay.indexOf(needle, from);
          if (s < 0) break;
          final e = s + needle.length;
          var ok = true;
          if (wholeWord) {
            ok = (s == 0 || hay[s - 1] == ' ') &&
                (e == hay.length || hay[e] == ' ');
          }
          if (ok) found.add(_Mark(view.where[s], view.where[e - 1] + 1));
          from = s + 1;
        }
      }
    }
  }

  found.sort((a, b) =>
      a.start != b.start ? a.start.compareTo(b.start) : a.end.compareTo(b.end));
  final merged = <_Mark>[];
  for (final m in found) {
    if (merged.isNotEmpty && m.start <= merged.last.end) {
      if (m.end > merged.last.end) {
        merged[merged.length - 1] = _Mark(merged.last.start, m.end);
      }
    } else {
      merged.add(m);
    }
  }
  return merged;
}
