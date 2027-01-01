/*
 * Novel-only promo filter: the stateful shell around the pure engine.
 *
 * Mirrors the userscript's scan loop — pre-AI works are exempt, hits are
 * recorded, an author with enough recent hits is muted (and stays muted
 * across sessions), and everything by a muted author is hidden. Screening
 * is synchronous and never triggers rebuilds: it just drops items from the
 * list it is handed, the same way hateByUser() does.
 *
 * Unlike the userscript, muted authors are visible and revocable: the mute
 * list is exposed to the shield settings page and [unmute] / [clearMuted]
 * take effect immediately.
 */
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pixez/er/app_container.dart';
import 'package:pixez/er/lprinter.dart';
import 'package:pixez/er/prefer.dart';
import 'package:pixez/models/novel_recom_response.dart';
import 'package:pixez/page/novel/filter/novel_filter_engine.dart';
import 'package:pixez/page/novel/filter/novel_filter_rules.dart';
import 'package:pixez/store/user_setting.dart';
import 'package:quiver/collection.dart';

/// One hidden novel. Kept newest-first and capped at
/// [NovelFilterRules.maxRecords]; only the per-author count depends on it.
@immutable
class FilterRecord {
  final int novelId;
  final String title;
  final String uid;
  final String authorName;
  final List<String> labels;

  const FilterRecord({
    required this.novelId,
    required this.title,
    required this.uid,
    required this.authorName,
    required this.labels,
  });
}

/// An author muted by the filter.
@immutable
class MutedAuthor {
  final String uid;
  final String name;
  /// When the author was muted, in milliseconds since epoch.
  final int at;

  const MutedAuthor({required this.uid, this.name = '', this.at = 0});

  Map<String, dynamic> toJson() => {'uid': uid, 'name': name, 'at': at};

  @override
  bool operator ==(Object other) =>
      other is MutedAuthor && other.uid == uid && other.name == name && other.at == at;

  @override
  int get hashCode => Object.hash(uid, name, at);
}

String encodeMutedAuthors(List<MutedAuthor> muted) =>
    jsonEncode([for (final m in muted) m.toJson()]);

/// Returns an empty list for missing or damaged data rather than throwing:
/// a broken prefs value must not take the novel lists down with it.
List<MutedAuthor> decodeMutedAuthors(String? json) {
  if (json == null || json.isEmpty) return const [];
  try {
    final raw = jsonDecode(json);
    if (raw is! List) return const [];
    return [
      for (final e in raw)
        if (e is Map && e['uid'] is String)
          MutedAuthor(
            uid: e['uid'] as String,
            name: e['name'] is String ? e['name'] as String : '',
            at: e['at'] is num ? (e['at'] as num).toInt() : 0,
          ),
    ];
  } catch (_) {
    return const [];
  }
}

/// Authors saved by the first format, which stored bare user ids only.
List<MutedAuthor> mutedAuthorsFromUids(List<String> uids) =>
    [for (final uid in uids) MutedAuthor(uid: uid)];

class NovelFilter {
  NovelFilter._({
    bool Function()? isEnabled,
    List<MutedAuthor>? Function()? loadMuted,
    void Function(List<MutedAuthor> muted)? saveMuted,
  }) : _isEnabled = isEnabled,
       _loadMuted = loadMuted,
       _saveMuted = saveMuted;

  static final NovelFilter instance = NovelFilter._();

  /// First format: a plain list of user ids. Still read so existing mutes
  /// carry over, then dropped.
  static const String _legacyMutedAuthorsKey = 'novel_filter_muted_authors';
  static const String mutedAuthorsKey = 'novel_filter_muted_authors_v2';

  /// Bound on the persisted list; far beyond any realistic spammer count.
  static const int _maxMutedAuthors = 2000;
  static const int _verdictCacheSize = 2000;

  final bool Function()? _isEnabled;
  final List<MutedAuthor>? Function()? _loadMuted;
  final void Function(List<MutedAuthor> muted)? _saveMuted;

  final LruMap<int, FilterVerdict> _verdicts =
      LruMap(maximumSize: _verdictCacheSize);
  final List<FilterRecord> _records = [];

  /// Newest first.
  final List<MutedAuthor> _muted = [];
  final Set<String> _mutedIds = <String>{};
  bool _mutedLoaded = false;
  String _lastSummary = '';

  /// Ticks whenever the mute list changes, so the settings UI can rebuild.
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// Whether the user kept the filter on (settings switch, default on).
  bool get enabled =>
      _isEnabled?.call() ??
      appContainer.read(userSettingProvider).novelPromoFilter;

  /// Authors muted so far, newest first. Loads the persisted list on first
  /// use, so the settings page sees it even before any novel list does.
  List<MutedAuthor> get mutedAuthors {
    _ensureMutedLoaded();
    return List.unmodifiable(_muted);
  }

  /// Most recent hidden novels, newest first.
  List<FilterRecord> get records => List.unmodifiable(_records);

  List<Novel> screenNovels(Iterable<Novel> novels) =>
      screen(novels, (n) => n.toFilterTarget());

  /// Returns the items that should stay visible.
  ///
  /// Runs in two passes on purpose: every item is judged first so the author
  /// mute count sees the whole batch, then muted authors' other works are
  /// hidden as well. The userscript rescans the page for the same reason.
  List<T> screen<T>(Iterable<T> items, FilterTarget Function(T item) toTarget) {
    final pairs = [for (final item in items) (item, toTarget(item))];
    if (!enabled) return [for (final p in pairs) p.$1];
    _ensureMutedLoaded();

    for (final p in pairs) {
      _judge(p.$2);
    }
    _autoMuteByAuthor();

    final visible = <T>[];
    final hiddenIds = <int>[];
    var fromMutedAuthors = 0;
    for (final p in pairs) {
      if (!isHidden(p.$2)) {
        visible.add(p.$1);
        continue;
      }
      hiddenIds.add(p.$2.id);
      if (p.$2.authorId.isNotEmpty && _mutedIds.contains(p.$2.authorId)) {
        fromMutedAuthors++;
      }
    }
    // One summary per distinct list content, so rebuilds do not spam the log.
    final signature = pairs.map((p) => p.$2.id).join(',');
    if (signature != _lastSummary) {
      _lastSummary = signature;
      LPrinter.d(
        '[NovelFilter] list: ${pairs.length} items, '
        '${hiddenIds.length} hidden '
        '($fromMutedAuthors from muted authors, '
        '${hiddenIds.length - fromMutedAuthors} new rule hits)',
      );
    }
    return visible;
  }

  /// A muted author, or a novel the rules blocked.
  bool isHidden(FilterTarget target) {
    if (target.authorId.isNotEmpty && _mutedIds.contains(target.authorId)) {
      return true;
    }
    return _verdicts[target.id]?.blocked ?? false;
  }

  /// Lifts an author's mute. Their already-blocked novels stay hidden by the
  /// rules, but the hits that caused the mute are forgotten so the author is
  /// not muted again until new ones pile up.
  void unmute(String uid) {
    if (!_mutedIds.remove(uid)) return;
    _muted.removeWhere((m) => m.uid == uid);
    _records.removeWhere((r) => r.uid == uid);
    _persistMuted();
    _notify();
  }

  void clearMuted() {
    if (_muted.isEmpty) return;
    _muted.clear();
    _mutedIds.clear();
    _records.clear();
    _persistMuted();
    _notify();
  }

  FilterVerdict _judge(FilterTarget target) {
    final cached = _verdicts[target.id];
    if (cached != null) return cached;

    final FilterVerdict verdict;
    final created = target.createdUtc;
    if (created != null && isPreAiEra(created)) {
      // Pre-ChatGPT works are exempt; the rules never even run.
      verdict = FilterVerdict.none;
    } else if (target.assembleText().length < 6) {
      verdict = FilterVerdict.none;
    } else {
      verdict = target.evaluate();
    }

    _verdicts[target.id] = verdict;
    if (verdict.blocked) _record(target, verdict);
    return verdict;
  }

  void _record(FilterTarget target, FilterVerdict verdict) {
    // A verdict can be re-judged after falling out of the LRU; do not count
    // the same novel twice.
    if (_records.any((r) => r.novelId == target.id)) return;
    LPrinter.d(
      '[NovelFilter] HIT #${target.id} uid=${target.authorId} '
      '"${target.title}" <- ${verdict.labels.join(' | ')} '
      '(score ${verdict.score})',
    );
    _records.insert(
      0,
      FilterRecord(
        novelId: target.id,
        title: target.title,
        uid: target.authorId,
        authorName: target.authorName,
        labels: verdict.labels.take(4).toList(),
      ),
    );
    if (_records.length > NovelFilterRules.maxRecords) {
      _records.removeRange(NovelFilterRules.maxRecords, _records.length);
    }
  }

  /// Enough hits from one author in the recent records mutes the author:
  /// spam rings post dozens of works in one go.
  void _autoMuteByAuthor() {
    final counts = <String, int>{};
    final names = <String, String>{};
    for (final r in _records) {
      if (r.uid.isEmpty) continue;
      counts[r.uid] = (counts[r.uid] ?? 0) + 1;
      names.putIfAbsent(r.uid, () => r.authorName);
    }
    var added = false;
    for (final entry in counts.entries) {
      if (entry.value >= NovelFilterRules.muteAfter &&
          !_mutedIds.contains(entry.key)) {
        _muted.insert(
          0,
          MutedAuthor(
            uid: entry.key,
            name: names[entry.key] ?? '',
            at: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        _mutedIds.add(entry.key);
        added = true;
        LPrinter.d(
          '[NovelFilter] MUTED AUTHOR uid=${entry.key} '
          '"${names[entry.key] ?? ""}" '
          '(${entry.value} hits in recent records)',
        );
      }
    }
    if (added) {
      _persistMuted();
      _notify();
    }
  }

  void _ensureMutedLoaded() {
    if (_mutedLoaded) return;
    _mutedLoaded = true;
    final loaded = _loadMuted?.call() ?? _readMuted();
    _mergeMuted(loaded);
    // Nothing saved yet, or Prefer is not initialised on a cold start:
    // look once more once it is.
    if (_loadMuted == null) _loadMutedAsync();
  }

  List<MutedAuthor> _readMuted() {
    final v2 = Prefer.getString(mutedAuthorsKey);
    if (v2 != null) return decodeMutedAuthors(v2);
    final legacy = Prefer.getStringList(_legacyMutedAuthorsKey);
    if (legacy != null) return mutedAuthorsFromUids(legacy);
    return const [];
  }

  Future<void> _loadMutedAsync() async {
    try {
      await Prefer.getInstance();
      _mergeMuted(_readMuted());
      _persistMuted(); // also migrates the legacy list and drops it
      _notify();
    } catch (_) {
      // Prefer unavailable; keep working with what we have.
    }
  }

  void _mergeMuted(List<MutedAuthor> loaded) {
    for (final m in loaded.reversed) {
      // Oldest first so the list still ends up newest-first.
      if (_mutedIds.add(m.uid)) _muted.insert(0, m);
    }
  }

  void _persistMuted() {
    while (_muted.length > _maxMutedAuthors) {
      _mutedIds.remove(_muted.removeLast().uid);
    }
    final save = _saveMuted;
    if (save != null) {
      save(List.unmodifiable(_muted));
      return;
    }
    Prefer.setString(mutedAuthorsKey, encodeMutedAuthors(_muted));
    Prefer.remove(_legacyMutedAuthorsKey);
  }

  void _notify() => changes.value++;

  @visibleForTesting
  factory NovelFilter.forTest({
    bool enabled = true,
    List<MutedAuthor>? Function()? loadMuted,
    void Function(List<MutedAuthor> muted)? saveMuted,
  }) {
    return NovelFilter._(
      isEnabled: () => enabled,
      loadMuted: loadMuted,
      saveMuted: saveMuted,
    );
  }

  @visibleForTesting
  void reset() {
    _verdicts.clear();
    _records.clear();
    _muted.clear();
    _mutedIds.clear();
    _mutedLoaded = false;
    _lastSummary = '';
  }
}

extension NovelFilterTargetX on Novel {
  FilterTarget toFilterTarget() => FilterTarget(
    id: id,
    title: title,
    caption: decodeEntities(caption),
    tags: [
      for (final t in tags) ...[t.name, if (t.translatedName != null) t.translatedName!],
    ],
    authorId: user.id.toString(),
    authorName: user.name,
    createdUtc: createDate.toUtc(),
  );
}

final RegExp _entity = RegExp(
  r'&(?:#(\d+)|#x([0-9a-fA-F]+)|(amp|lt|gt|quot|apos|nbsp));',
);

/// Captions arrive with HTML entities (`&amp;` inside a URL would hide a
/// `ref_id=` from the engine); decode the common ones before scoring.
String decodeEntities(String text) => text.replaceAllMapped(_entity, (m) {
  if (m[1] != null) return String.fromCharCode(int.parse(m[1]!));
  if (m[2] != null) return String.fromCharCode(int.parse(m[2]!, radix: 16));
  switch (m[3]) {
    case 'amp':
      return '&';
    case 'lt':
      return '<';
    case 'gt':
      return '>';
    case 'quot':
      return '"';
    case 'apos':
      return "'";
    case 'nbsp':
      return ' ';
  }
  return m[0]!;
});
