/*
 * Engine parity tests for the novel promo filter. The cases come from the
 * userscript's own comments: the false-positive red lines it calls out, the
 * obfuscation examples it documents, and the weight table it publishes.
 */
import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/novel/filter/novel_filter_engine.dart';

void main() {
  group('normalizeText', () {
    test('folds fullwidth ASCII, circled chars and zero-width, lowercases', () {
      expect(normalizeText('ＡＩ ＣｈａｔＧＰＴ／'), 'ai chatgpt/');
      expect(normalizeText('a\u200Bi\u00AD'), 'ai');
      expect(normalizeText('①Ⓐ'), '1a');
      expect(normalizeText(null), '');
    });
  });

  group('urlView', () {
    test('undoes the documented obfuscations', () {
      // The example from the userscript header.
      expect(urlView('ht中文tps://afe中文ngyue.com/Il4T2'),
          'https://afengyue.com/il4t2');
      // hxxp/hxxps both fold to http; "(dot)" needs parentheses, "[.]" brackets.
      expect(urlView('hxxps://example (dot) com'), 'http://example.com');
      expect(urlView('hxxp://example[.]com'), 'http://example.com');
      expect(urlView('example【.】com'), 'example.com');
      expect(urlView('example（点）com'), 'example.com');
      // Halfwidth katakana inserted into a URL is noise too.
      expect(urlView('https://aｱｲb.com/'), 'https://ab.com/');
    });
  });

  group('extractHosts', () {
    test('takes explicit URLs and trusted TLDs only', () {
      expect(extractHosts('https://bit.ly/abc'), ['bit.ly']);
      expect(extractHosts('https://aifun.ltd/x'), ['aifun.ltd']);
      expect(extractHosts('see pt.iii and 1.jpg'), isEmpty);
      expect(extractHosts('go to example.unknowntld'), isEmpty);
      expect(
        extractHosts('go to example.unknowntld/'),
        ['example.unknowntld'],
      );
      expect(extractHosts('visit foo.xyz today'), ['foo.xyz']);
      expect(extractHosts('visit foo.cn today'), ['foo.cn']);
    });
  });

  group('baseDomain', () {
    test('reduces to the registrable domain', () {
      expect(baseDomain('www.a.b.com.cn'), 'b.com.cn');
      expect(baseDomain('aifordum.github.io'), 'github.io');
      expect(baseDomain('1.2.3.4'), '1.2.3.4');
      expect(baseDomain('example.com.'), 'example.com');
      expect(baseDomain(null), '');
    });
  });

  group('classifyHost', () {
    test('allow list wins over everything', () {
      expect(classifyHost('www.pixiv.net'), isNull);
      expect(classifyHost('pan.baidu.com'), isNull);
      expect(classifyHost('115.com'), isNull);
      expect(classifyHost('drive.google.com'), isNull);
      expect(classifyHost('github.com'), isNull);
    });

    test('takes the heaviest matching rule', () {
      expect(classifyHost('aifordum.github.io')!.w, 3); // ai-promo > free-host
      expect(classifyHost('someone.github.io')!.w, 1);
      expect(classifyHost('bit.ly')!.w, 3);
      expect(classifyHost('my-notes.vercel.app')!.w, 1);
      expect(classifyHost('tiny.cc')!.label, '短链平台');
    });

    test('unknown plain links never score', () {
      expect(classifyHost('my-blog.example.com'), isNull);
      expect(classifyHost(''), isNull);
    });
  });

  group('evaluateText', () {
    test('never punishes what human authors write', () {
      // The userscript's own red line.
      final fullText = evaluateText('全文22000字 文件链接https://mega.nz/abc123');
      expect(fullText.score, 0);
      expect(fullText.blocked, isFalse);
      expect(evaluateText('本作投稿于fanbox：https://www.fanbox.cc/@someone').score, 0);
      expect(evaluateText('插图版在这 https://www.pixiv.net/artworks/12345').score, 0);
      expect(evaluateText('续篇请移步 https://my-blog.example.com/next').score, 0);
      // "复制进地址栏" is a normal hint; only "删字" counts.
      final copyHint = evaluateText('复制下面的网址到地址栏打开 https://x.com/a');
      expect(copyHint.score, 0);
      expect(copyHint.blocked, isFalse);
    });

    test('AI-written declaration hides on its own', () {
      final v = evaluateText('本文由ChatGPT撰写，仅供参考');
      expect(v.blocked, isTrue);
      expect(v.labels, contains('AI 代写声明'));
      expect(v.score, greaterThanOrEqualTo(3));
    });

    test('fullwidth evasion is folded before matching', () {
      expect(evaluateText('本文由ＣｈａｔＧＰＴ撰写').blocked, isTrue);
      expect(evaluateText('本文由A\u200BI撰写').blocked, isTrue);
    });

    test('AI tool ads hide on their own', () {
      final v = evaluateText('免费AI聊天工具，注册即可体验');
      expect(v.blocked, isTrue);
      expect(v.labels, contains('AI 工具广告'));
    });

    test('anti-censorship character deletion hint hides', () {
      final v = evaluateText('地址里有中文，删除中间的汉字即可访问');
      expect(v.blocked, isTrue);
      expect(v.labels, contains('删字提示（反审查）'));
    });

    test('short links and known promo sites hide', () {
      final v = evaluateText('传送门 https://bit.ly/3xyz');
      expect(v.blocked, isTrue);
      expect(v.labels, contains('短链平台 · bit.ly'));
      expect(v.labels, contains('“传送门”字样'));
      expect(v.hosts, ['bit.ly']);
      expect(evaluateText('https://aifun.ltd/').blocked, isTrue);
    });

    test('free hosting alone is not enough; combined it is', () {
      final alone = evaluateText('我的小站 https://my-notes.vercel.app/');
      expect(alone.score, 1);
      expect(alone.blocked, isFalse);
      expect(evaluateText('传送门 https://my-notes.vercel.app/').blocked, isTrue);
      final promo = evaluateText('https://my-notes.vercel.app/?ref_id=8');
      expect(promo.blocked, isTrue);
      expect(promo.labels, contains('带推广参数'));
    });

    test('counts one hit per base domain', () {
      expect(
        evaluateText('https://a.blogspot.com/x https://b.blogspot.com/y').score,
        1,
      );
    });

    test('title AI + link-only caption combo', () {
      final blocked = evaluateText(
        'AI 诊疗所',
        title: 'AI 诊疗所',
        chunks: ['https://my-notes.vercel.app/'],
      );
      expect(blocked.blocked, isTrue);
      expect(blocked.labels, contains('标题含AI + 简介只挂链接'));

      // A human writing about AI says more than a bare link.
      final kept = evaluateText(
        'AI 诊疗所',
        title: 'AI 诊疗所',
        chunks: ['这是关于AI的短篇，后续请访问 https://my-notes.vercel.app/ 谢谢'],
      );
      expect(kept.labels, isNot(contains('标题含AI + 简介只挂链接')));
      expect(kept.blocked, isFalse);
    });

    test('AI inside a word in the title does not count', () {
      expect(titleHasAi('Maintain'), isFalse);
      expect(titleHasAi('Rain'), isFalse);
      expect(titleHasAi('ＡＩ生成'), isTrue);
      expect(titleHasAi('A.I.诊疗所'), isTrue);
      expect(titleHasAi(null), isFalse);
    });

    test('score is capped at 20 and the threshold is configurable', () {
      final v = evaluateText(
        '本文由ChatGPT撰写。免费AI聊天工具。删除中间的汉字。'
        '传送门 https://bit.ly/a https://tinyurl.com/b https://aifun.ltd/c '
        'https://x.vercel.app/?ref_id=1&invite=2',
      );
      expect(v.score, 20);
      expect(
        evaluateText('传送门 https://my-notes.vercel.app/', threshold: 5).blocked,
        isFalse,
      );
    });
  });

  group('isLinkOnly', () {
    test('link plus (almost) nothing', () {
      expect(isLinkOnly('https://my-notes.vercel.app/'), isTrue);
      expect(isLinkOnly('https://bit.ly/abc'), isTrue);
      expect(isLinkOnly('续文: https://bit.ly/abc'), isTrue); // 2 residue chars
      expect(isLinkOnly('续文在此: https://bit.ly/abc'), isFalse); // 4 chars
      expect(isLinkOnly('https://mega.nz/abc'), isFalse); // allow-listed host
      expect(isLinkOnly('short'), isFalse);
      expect(isLinkOnly('没有链接的文字内容在这里'), isFalse);
      expect(isLinkOnly(null), isFalse);
    });
  });

  group('FilterTarget', () {
    test('assembles the card text from every field', () {
      const t = FilterTarget(
        id: 1,
        title: '本文由AI生成',
        caption: '',
        tags: ['ai', '人工智能'],
        authorName: 'someone',
      );
      expect(t.assembleText(), '本文由AI生成\nai\n人工智能\nsomeone');
      expect(t.evaluate().blocked, isTrue);
    });
  });

  group('isPreAiEra', () {
    test('ChatGPT public release is the cut-off', () {
      expect(isPreAiEra(DateTime.utc(2021, 5, 1)), isTrue);
      expect(isPreAiEra(DateTime.utc(2022, 11, 29, 23, 59)), isTrue);
      expect(isPreAiEra(DateTime.utc(2022, 11, 30)), isFalse);
      expect(isPreAiEra(DateTime.utc(2023, 1, 1)), isFalse);
      // JST publish times are compared in UTC.
      expect(isPreAiEra(DateTime.parse('2022-11-30T08:00:00+09:00')), isTrue);
    });
  });
}
