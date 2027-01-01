/*
 * Pure scoring engine of the novel promo filter: a line-by-line Dart port of
 * the ENGINE block of the userscript "Pixiv 小说引流过滤器" v0.3.8.
 *
 * No app dependencies beyond the rule table, so it stays unit-testable and
 * easy to diff against the original. The few places Dart cannot express the
 * original verbatim are marked "PORT:"; none of them changes what counts as
 * a hit.
 */
import 'novel_filter_rules.dart';

/// Result of scoring one text.
class FilterVerdict {
  final int score;
  final List<String> labels;
  final List<String> hosts;
  final bool blocked;

  const FilterVerdict({
    required this.score,
    required this.labels,
    required this.hosts,
    required this.blocked,
  });

  /// Verdict for works that are never scored (pre-AI era, too little text).
  static const FilterVerdict none = FilterVerdict(
    score: 0,
    labels: [],
    hosts: [],
    blocked: false,
  );
}

/// What the engine needs to know about one novel. Built from API models by
/// novel_filter.dart; plain data so tests can construct it directly.
class FilterTarget {
  final int id;
  final String title;
  final String caption;
  final List<String> tags;
  final String authorId;
  final String authorName;

  /// Publish time from a server field the author cannot edit. Null means
  /// unknown, which is never exempt.
  final DateTime? createdUtc;

  const FilterTarget({
    required this.id,
    required this.title,
    required this.caption,
    this.tags = const [],
    this.authorId = '',
    this.authorName = '',
    this.createdUtc,
  });

  /// The card text in the userscript's spirit: everything a card shows.
  String assembleText() => [title, caption, ...tags, authorName]
      .where((s) => s.isNotEmpty)
      .join('\n');

  FilterVerdict evaluate() =>
      evaluateText(assembleText(), title: title, chunks: [caption]);
}

/// A hit from the domain rules.
class HostHit {
  final int w;
  final String label;
  final String host;

  const HostHit(this.w, this.label, this.host);
}

// PORT: Dart has no String.normalize('NFKC'). This is the functional subset
// that matters for evasion: fullwidth ASCII (ＡＩ → AI, ／ → /), the
// ideographic space and circled alphanumerics. Halfwidth katakana, which NFKC
// folds to fullwidth (and urlView then strips as CJK noise), is stripped
// directly by urlView instead.
final RegExp _needsFold = RegExp(
  r'[\u2460-\u2473\u24B6-\u24E9\u3000\uFF01-\uFF5E]',
);

String _foldCompatibility(String s) {
  if (!_needsFold.hasMatch(s)) return s;
  final out = StringBuffer();
  for (final rune in s.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      out.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000) {
      out.write(' ');
    } else if (rune >= 0x2460 && rune <= 0x2473) {
      out.write(rune - 0x2460 + 1); // ①..⑳ → 1..20
    } else if (rune >= 0x24B6 && rune <= 0x24CF) {
      out.writeCharCode(rune - 0x24B6 + 0x41); // Ⓐ..Ⓩ → A..Z
    } else if (rune >= 0x24D0 && rune <= 0x24E9) {
      out.writeCharCode(rune - 0x24D0 + 0x61); // ⓐ..ⓩ → a..z
    } else {
      out.writeCharCode(rune);
    }
  }
  return out.toString();
}

final RegExp _zeroWidth = RegExp(
  r'[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFE00-\uFE0F\uFEFF]',
);

/// Base normalisation: fold width → drop zero-width → lowercase.
String normalizeText(String? input) {
  return _foldCompatibility(input ?? '')
      .replaceAll(_zeroWidth, '')
      .toLowerCase();
}

final RegExp _dotObfuscation = RegExp(
  r'\[\s*\.\s*\]|【\s*\.\s*】|［\s*\.\s*］|\(\s*\.\s*\)|（\s*\.\s*）|\(\s*dot\s*\)|（\s*点\s*）|\(\s*点\s*\)',
);
final RegExp _hxxp = RegExp(r'\bhxxps?(?=\s*:)');
// The original uses `:\s*\/\s*` → '://', which only eats one slash and so
// turns every '://' into ':///' (its own doc comment shows the intended
// output). Match both slashes so the "explicit URL" prefix check works.
final RegExp _schemeSpacing = RegExp(r':\s*/\s*/?\s*');

/// CJK noise inserted into URLs. Includes halfwidth katakana — see
/// [_foldCompatibility].
final RegExp _cjkNoise = RegExp(
  r'[\u2E80-\u2FFF\u3000-\u303F\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF\uFE30-\uFE4F\uAC00-\uD7AF\uFF61-\uFF9F]',
);
final RegExp _whitespace = RegExp(r'[\s\u3000]+');

/// URL view: undo obfuscation, then strip CJK inserted into URLs and all
/// whitespace. "ht中文tps://afe中文ngyue.com/Il4T2" → "https://afengyue.com/il4t2"
String urlView(String input) {
  var t = normalizeText(input);
  t = t.replaceAll(_dotObfuscation, '.');
  t = t.replaceAll(_hxxp, 'http');
  t = t.replaceAll(_schemeSpacing, '://');
  t = t.replaceAll(_cjkNoise, '');
  return t.replaceAll(_whitespace, '');
}

final RegExp _hostRe = RegExp(
  r'(?<![a-z0-9.@_-])((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,24}))(?![a-z0-9-])',
);
final RegExp _explicitPrefix = RegExp(r'(?:https?://|www\.)$');

/// Every host candidate in a URL view.
List<String> extractHosts(String view) {
  final out = <String>{};
  for (final m in _hostRe.allMatches(view)) {
    final host = m.group(1)!;
    final tld = m.group(2)!;
    if (host.length > 120) continue;
    if (NovelFilterRules.notTld.contains(tld)) continue;

    // An explicitly written URL always counts; otherwise the TLD must be
    // trusted so "Pt.III" is not taken for a domain.
    final after = m.end < view.length ? view[m.end] : '';
    final start = m.start - 9;
    final before = view.substring(start < 0 ? 0 : start, m.start);
    final explicit = after == '/' || _explicitPrefix.hasMatch(before);
    if (!explicit &&
        !(tld.length == 2 || NovelFilterRules.knownTld.contains(tld))) {
      continue;
    }

    out.add(host);
  }
  return out.toList();
}

final RegExp _ipv4 = RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$');
final RegExp _trailingDot = RegExp(r'\.$');

String _cleanHost(String host) => host.toLowerCase().replaceAll(_trailingDot, '');

/// Base domain: www.a.b.com.cn → b.com.cn; aifordum.github.io → github.io
String baseDomain(String? host) {
  final h = _cleanHost(host ?? '');
  if (h.isEmpty) return '';
  if (_ipv4.hasMatch(h)) return h;
  final labels = h.split('.').where((s) => s.isNotEmpty).toList();
  if (labels.length <= 2) return h;
  final lastTwo = labels.sublist(labels.length - 2).join('.');
  if (NovelFilterRules.multiSuffix.contains(lastTwo)) {
    return labels.sublist(labels.length - 3).join('.');
  }
  return lastTwo;
}

bool _isDomain(String h, String d) {
  final base = baseDomain(h);
  return h == d || base == d || h.endsWith('.$d');
}

/// Whether a host is on the allow list; allow-listed links never count.
bool isAllowlisted(String? host) {
  final h = _cleanHost(host ?? '');
  if (h.isEmpty) return false;
  return NovelFilterRules.allow.any((a) => _isDomain(h, a));
}

/// Judge a single host: a hit returns its weight, allow-listed or unknown
/// hosts return null (and never score).
HostHit? classifyHost(String? host) {
  final h = _cleanHost(host ?? '');
  if (h.isEmpty) return null;
  if (isAllowlisted(h)) return null;

  HostHit? best;
  for (final rule in NovelFilterRules.domain) {
    var hit = false;
    if (rule.hosts != null) {
      hit = rule.hosts!.any((d) => _isDomain(h, d));
    }
    if (!hit && rule.suffixes != null) {
      hit = rule.suffixes!.any((s) => h.endsWith(s) || h == s.substring(1));
    }
    if (hit && (best == null || rule.w > best.w)) {
      best = HostHit(rule.w, rule.label, h);
    }
  }
  return best;
}

/// AI in a title: AI / ai / Ai / aI / ＡＩ / A.I.
final RegExp _titleAi = RegExp(
  r'(?<![a-z])(?:ai|aigc|a\.i\.?)(?![a-z])',
  caseSensitive: false,
);

bool titleHasAi(String? title) => _titleAi.hasMatch(normalizeText(title));

// PORT: the original strips [\s\p{P}\p{S}] and counts what remains. Dart
// RegExp has no \p{..} classes, so count the real text characters (letters,
// digits, CJK) directly instead: same residue, same threshold.
final RegExp _urlLike = RegExp(
  r'(?:https?://|www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)+(?:/[^\s]*)?',
  caseSensitive: false,
);
final RegExp _wordChar = RegExp(
  r'[0-9A-Za-z\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u024F\u0370-\u03FF\u0400-\u04FF'
  r'\u0531-\u0556\u0561-\u0587\u0591-\u05EA\u0620-\u064A\u0660-\u0669\u0671-\u06D3'
  r'\u06F0-\u06FC\u0904-\u0939\u0958-\u0961\u0966-\u096F\u0E01-\u0E3A\u0E40-\u0E4E'
  r'\u0E50-\u0E59\u3041-\u3096\u30A0-\u30FA\u30FC-\u30FF\u3400-\u4DBF\u4E00-\u9FFF'
  r'\u3005\u3007\u303B\uAC00-\uD7A3\uF900-\uFAFF\uFF10-\uFF19\uFF21-\uFF3A\uFF41-\uFF5A]',
);

/// Whether a chunk is "nothing but a link". Humans usually write something
/// next to a link, so 3 or more remaining characters means it is not.
bool isLinkOnly(String? chunk) {
  final c = normalizeText(chunk);
  if (c.length < 6) return false;
  final hosts = extractHosts(urlView(chunk ?? ''));
  if (!hosts.any((h) => !isAllowlisted(h))) return false;
  final residue = c.replaceAll(_urlLike, '');
  var remaining = 0;
  for (final _ in _wordChar.allMatches(residue)) {
    remaining++;
    if (remaining > 2) return false;
  }
  return true;
}

final RegExp _promoParam = RegExp(
  r'(?:ref_id|invite_?code|invite|aff_?id|affiliate|promo_code|referral_code|from_id)(?==)',
);

/// Score one text. Only promo traits count; plain external links, netdisk /
/// file links and "full text" wording never do.
FilterVerdict evaluateText(
  String? text, {
  String? title,
  List<String> chunks = const [],
  int threshold = NovelFilterRules.defaultThreshold,
}) {
  final raw = normalizeText(text);
  final view = urlView(text ?? '');
  final labels = <String>[];
  final hosts = extractHosts(view);
  var score = 0;
  void add(int w, String label) {
    score += w;
    if (!labels.contains(label)) labels.add(label);
  }

  for (final r in NovelFilterRules.text) {
    if (r.re.hasMatch(raw) || r.re.hasMatch(view)) add(r.w, r.label);
  }

  // One hit per base domain, whatever the subdomain or short link.
  final seen = <String>{};
  for (final h in hosts) {
    final info = classifyHost(h);
    if (info == null) continue;
    final base = baseDomain(h);
    if (seen.contains(base)) continue;
    seen.add(base);
    add(info.w, '${info.label} · ${info.host}');
  }

  if (_promoParam.hasMatch(view)) add(1, '带推广参数');

  // Combo: AI in the title + a link-only caption. Both sides are strict:
  // humans writing about AI usually say more than a bare link.
  if (title != null && titleHasAi(title)) {
    for (final ch in chunks) {
      if (isLinkOnly(ch)) {
        add(3, '标题含AI + 简介只挂链接');
        break;
      }
    }
  }

  if (score > 20) score = 20;
  return FilterVerdict(
    score: score,
    labels: List.unmodifiable(labels),
    hosts: List.unmodifiable(hosts),
    blocked: score >= threshold,
  );
}

/// Works published before ChatGPT went public are exempt outright.
bool isPreAiEra(DateTime published) {
  return published.toUtc().isBefore(NovelFilterRules.preAiCutoff);
}
