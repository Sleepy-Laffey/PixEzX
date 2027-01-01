/*
 * Screening-layer tests: exemption, per-author auto-mute, the two-pass
 * hide, record cap and persistence — the parts of the userscript's scan
 * loop that keep state — plus the mute management the app adds on top.
 */
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/novel/filter/novel_filter.dart';
import 'package:pixez/page/novel/filter/novel_filter_engine.dart';
import 'package:pixez/page/novel/filter/novel_filter_rules.dart';

FilterTarget promo(int id, {String uid = 'u1'}) => FilterTarget(
  id: id,
  title: '标题',
  caption: '本文由ChatGPT撰写。传送门 https://bit.ly/x',
  authorId: uid,
  authorName: 'spam-$uid',
  createdUtc: DateTime.utc(2024),
);

FilterTarget clean(int id, {String uid = 'u1'}) => FilterTarget(
  id: id,
  title: '普通的小说',
  caption: '这是一个关于猫的故事，更新到第三章了。',
  authorId: uid,
  authorName: 'spam-$uid',
  createdUtc: DateTime.utc(2024),
);

List<String> uidsOf(NovelFilter f) => f.mutedAuthors.map((m) => m.uid).toList();

void main() {
  late NovelFilter filter;
  late List<List<MutedAuthor>> saved;

  setUp(() {
    saved = [];
    filter = NovelFilter.forTest(saveMuted: saved.add);
  });

  test('hides rule hits, keeps the rest in order', () {
    final items = [clean(1), promo(2), clean(3), promo(4)];
    expect(filter.screen(items, (t) => t).map((t) => t.id), [1, 3]);
    expect(filter.records.map((r) => r.novelId), [4, 2]); // newest first
    expect(filter.records.first.labels, isNotEmpty);
  });

  test('pre-AI works are exempt even with blatant promo text', () {
    final old = FilterTarget(
      id: 9,
      title: '本文由ChatGPT撰写',
      caption: '传送门 https://bit.ly/x',
      authorId: 'u9',
      createdUtc: DateTime.utc(2020),
    );
    expect(filter.screen([old], (t) => t).single.id, 9);
    expect(filter.records, isEmpty);
  });

  test('unknown publish date is never exempt', () {
    const undated = FilterTarget(
      id: 10,
      title: '本文由ChatGPT撰写',
      caption: '',
      authorId: 'u10',
    );
    expect(filter.screen([undated], (t) => t), isEmpty);
  });

  test('too little text is never scored', () {
    const tiny = FilterTarget(id: 11, title: 'ai', caption: '', authorId: '');
    expect(filter.screen([tiny], (t) => t).single.id, 11);
  });

  test('third hit mutes the author, with a name; their other works vanish too', () {
    final items = [promo(1), promo(2), promo(3), clean(4), clean(5, uid: 'u2')];
    final visible = filter.screen(items, (t) => t);
    expect(visible.map((t) => t.id), [5]);
    expect(uidsOf(filter), ['u1']);
    expect(filter.mutedAuthors.single.name, 'spam-u1');
    expect(saved.single.map((m) => m.uid), ['u1']);

    // Already muted: anything else by u1 is hidden without being scored.
    final later = filter.screen([clean(6), clean(7, uid: 'u3')], (t) => t);
    expect(later.map((t) => t.id), [7]);
  });

  test('two hits are not enough to mute', () {
    filter.screen([promo(1), promo(2), clean(3)], (t) => t);
    expect(filter.mutedAuthors, isEmpty);
    expect(saved, isEmpty);
  });

  test('hits of one author across separate lists count together', () {
    filter.screen([promo(1)], (t) => t);
    filter.screen([promo(2)], (t) => t);
    expect(filter.mutedAuthors, isEmpty);
    expect(filter.screen([promo(3), clean(4)], (t) => t), isEmpty);
    expect(uidsOf(filter), ['u1']);
  });

  test('records are capped and only feed the mute count', () {
    final items = [for (var i = 0; i < 205; i++) promo(i, uid: 'u$i')];
    expect(filter.screen(items, (t) => t), isEmpty);
    expect(filter.records.length, NovelFilterRules.maxRecords);
    expect(filter.records.first.novelId, 204);
    expect(filter.mutedAuthors, isEmpty); // one hit per author
  });

  test('disabled filter passes everything through untouched', () {
    final off = NovelFilter.forTest(enabled: false);
    final items = [promo(1), promo(2), promo(3)];
    expect(off.screen(items, (t) => t).length, 3);
    expect(off.records, isEmpty);
    expect(off.mutedAuthors, isEmpty);
  });

  test('muted authors persist across sessions', () {
    filter.screen([promo(1), promo(2), promo(3)], (t) => t);
    final next = NovelFilter.forTest(loadMuted: () => saved.single);
    expect(next.screen([clean(9)], (t) => t), isEmpty);
    expect(uidsOf(next), ['u1']);
  });

  test('the same novel is judged and recorded once', () {
    final items = [promo(1), promo(2), clean(3)];
    filter.screen(items, (t) => t);
    filter.screen(items, (t) => t);
    expect(filter.records.length, 2);
  });

  test('isHidden reports muted authors and blocked novels', () {
    filter.screen([promo(1), promo(2), promo(3)], (t) => t);
    expect(filter.isHidden(clean(8)), isTrue);
    expect(filter.isHidden(clean(8, uid: 'u7')), isFalse);
    expect(filter.isHidden(promo(20, uid: 'u7')), isFalse); // not judged yet
    filter.screen([promo(20, uid: 'u7')], (t) => t);
    expect(filter.isHidden(promo(20, uid: 'u7')), isTrue);
  });

  group('mute management', () {
    test('unmute lifts the author and persists', () {
      filter.screen([promo(1), promo(2), promo(3)], (t) => t);
      filter.unmute('u1');
      expect(filter.mutedAuthors, isEmpty);
      expect(saved.last, isEmpty);
      // Their clean works are visible again; the blocked ones stay hidden.
      final visible = filter.screen([clean(5), promo(1)], (t) => t);
      expect(visible.map((t) => t.id), [5]);
    });

    test('unmute is not undone by the hits that caused it', () {
      filter.screen([promo(1), promo(2), promo(3)], (t) => t);
      filter.unmute('u1');
      // Same three works on screen again: no new hits, so no new mute.
      filter.screen([promo(1), promo(2), promo(3)], (t) => t);
      expect(filter.mutedAuthors, isEmpty);
      // Only fresh spam counts again, and needs the full count.
      filter.screen([promo(4)], (t) => t);
      expect(filter.mutedAuthors, isEmpty);
      filter.screen([promo(5), promo(6)], (t) => t);
      expect(uidsOf(filter), ['u1']);
    });

    test('unmute of an unknown author is a no-op', () {
      filter.unmute('nobody');
      expect(saved, isEmpty);
    });

    test('clearMuted empties the list and the hit records', () {
      filter.screen([promo(1), promo(2), promo(3), promo(9, uid: 'u2')], (t) => t);
      filter.clearMuted();
      expect(filter.mutedAuthors, isEmpty);
      expect(filter.records, isEmpty);
      expect(saved.last, isEmpty);
      expect(filter.screen([clean(4)], (t) => t).single.id, 4);
    });

    test('changes ticks on mute, unmute and clear', () {
      var ticks = 0;
      filter.changes.addListener(() => ticks++);
      filter.screen([promo(1), promo(2), promo(3)], (t) => t);
      expect(ticks, 1);
      filter.unmute('u1');
      expect(ticks, 2);
      filter.clearMuted();
      expect(ticks, 2); // nothing left to clear, nothing to announce
    });

    test('a muted author keeps the newest-first order', () {
      filter.screen([promo(1), promo(2), promo(3)], (t) => t);
      filter.screen([promo(4, uid: 'u2'), promo(5, uid: 'u2'), promo(6, uid: 'u2')], (t) => t);
      expect(uidsOf(filter), ['u2', 'u1']);
    });
  });

  group('persistence format', () {
    test('round-trips', () {
      const muted = [
        MutedAuthor(uid: '1', name: '甲', at: 10),
        MutedAuthor(uid: '2', name: '', at: 0),
      ];
      expect(decodeMutedAuthors(encodeMutedAuthors(muted)), muted);
    });

    test('damaged or missing data yields an empty list', () {
      expect(decodeMutedAuthors(null), isEmpty);
      expect(decodeMutedAuthors(''), isEmpty);
      expect(decodeMutedAuthors('not json'), isEmpty);
      expect(decodeMutedAuthors('{"uid":"1"}'), isEmpty);
      expect(decodeMutedAuthors('[1,"x",{"name":"no uid"}]'), isEmpty);
    });

    test('the first format (bare user ids) migrates with an empty name', () {
      final migrated = mutedAuthorsFromUids(['132513573', '132516722']);
      expect(migrated.map((m) => m.uid), ['132513573', '132516722']);
      expect(migrated.every((m) => m.name.isEmpty), isTrue);
    });

    test('migrated authors still hide their works', () {
      final legacy = NovelFilter.forTest(loadMuted: () => mutedAuthorsFromUids(['u1']));
      expect(legacy.screen([clean(1), clean(2, uid: 'u2')], (t) => t).map((t) => t.id), [2]);
    });
  });

  test('decodeEntities uncovers promo params hidden behind &amp;', () {
    expect(
      decodeEntities('https://x.vercel.app/?a=1&amp;ref_id=8'),
      'https://x.vercel.app/?a=1&ref_id=8',
    );
    expect(decodeEntities('&#65;&#x49;'), 'AI');
    expect(decodeEntities('&lt;b&gt; &quot;q&quot; &nbsp;&#39;'), '<b> "q"  \'');
    expect(decodeEntities('a &amp;&amp; b'), 'a && b');
  });
}
