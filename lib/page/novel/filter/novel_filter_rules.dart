/*
 * Rule table for the novel promo filter.
 *
 * Ported from the userscript "Pixiv 小说引流过滤器" v0.3.8 (the pure
 * ENGINE block). The rules are kept as plain data so that
 * novel_filter_engine.dart stays a line-by-line port; when syncing from a
 * newer userscript, update this table and bump [NovelFilterRules.engineVersion].
 *
 * Judging principles (do not relax):
 *   - Only AI-written declarations, portals, short links, group invites,
 *     "copy into browser" hints, promo params and known promo sites score.
 *   - Plain external links, netdisk / file links and "full text / resource"
 *     wording never score: human authors write "全文22000字
 *     文件链接https://mega.nz/..." as well, and counting it would wipe out
 *     normal works and their captions.
 */

class NovelTextRule {
  final String id;
  final String label;
  /// w >= 2 hides on its own; w = 1 needs another hit to add up.
  final int w;
  final RegExp re;

  const NovelTextRule(this.id, this.label, this.w, this.re);
}

class NovelDomainRule {
  final String id;
  final String label;
  final int w;
  final List<String>? hosts;
  final List<String>? suffixes;

  const NovelDomainRule(
    this.id,
    this.label,
    this.w, {
    this.hosts,
    this.suffixes,
  });
}

class NovelFilterRules {
  NovelFilterRules._();

  /// Userscript version this table was synced from.
  static const String engineVersion = '0.3.8';

  /// Fixed threshold: at least this much core-rule weight hides a novel.
  static const int defaultThreshold = 2;

  /// Same author hitting this many times (within the recent records) is muted.
  static const int muteAfter = 3;

  /// Most recent hidden records kept for the author mute count.
  static const int maxRecords = 200;

  /// ChatGPT went public 2022-11-30; works before that are exempt outright.
  static final DateTime preAiCutoff = DateTime.utc(2022, 11, 30);

  static final List<NovelTextRule> text = [
    NovelTextRule(
      'ai-written',
      'AI 代写声明',
      3,
      RegExp(
        r'(?:本文|本篇|本作|本文章|文章|作品|全文|内容)[^\n。;;，,]{0,8}(?:由|是|为|使用|用)[^\n。;;，,]{0,10}(?:ai|aigc|人工智能|chat\s*gpt|chatgpt|gpt-?\d|claude|deepseek|gemini|novelai|kimi|豆包|文心|通义|星火)[^\n。;;，,]{0,12}(?:编写|撰写|生成|创作|写作|润色)',
        caseSensitive: false,
      ),
    ),
    NovelTextRule(
      'ai-ad',
      'AI 工具广告',
      3,
      RegExp(
        r'(?:无限制|无限次|不限次|不设限|免费|最强的|史上最强|最新款)[^\n。;;，,]{0,8}ai[^\n。;;，,]{0,10}(?:聊天|绘图|绘画|写文|写作|生图|画图|对话|创作)|(?:ai)[^\n。;;，,]{0,6}(?:网站|平台|工具|软件)[^\n。;;，,]{0,12}(?:体验|注册|试用|免费|定制|生成)',
        caseSensitive: false,
      ),
    ),
    // Only the "delete characters to access" anti-censorship instruction
    // counts; "copy into the address bar" is a normal hint humans write too.
    NovelTextRule(
      'copy-open',
      '删字提示（反审查）',
      3,
      RegExp(
        r'(?:删除|去掉|去除|删掉)(?:中间|里面|其中|所有)?的?(?:中文|汉字|文字|字符|空格)',
        caseSensitive: false,
      ),
    ),
    NovelTextRule(
      'kw-ai',
      'AI 相关词',
      1,
      RegExp(
        r'(?<![a-z])(?:aigc|ai|chatgpt|chat\s*gpt|gpt-?\d|claude|deepseek|novelai|midjourney|stable\s*diffusion|sdxl|sd\s*webui|人工智能|大模型)(?![a-z])',
        caseSensitive: false,
      ),
    ),
    NovelTextRule(
      'kw-portal',
      '“传送门”字样',
      1,
      RegExp(r'传送门|传送地址|领取地址'),
    ),
    NovelTextRule(
      'kw-copy',
      '删字提示',
      1,
      RegExp(r'删除中文|去掉中文|手动输入网址'),
    ),
  ];

  static final List<NovelDomainRule> domain = [
    NovelDomainRule(
      'short-link',
      '短链平台',
      3,
      hosts: [
        'tinyurl.com', 'tiny.cc', 'tinurl.com', 'bit.ly', 'bitly.com', 't.cn',
        'url.cn', 'cutt.ly', 'cutt.us', 'rebrand.ly', 'lnkd.in', 'is.gd',
        'v.gd', 'shorturl.at', 's.id', 't.ly', 'ow.ly', 'short.io', 'suo.im',
        'dwz.cn', '6url.cn', 'suowo.cn', 'urlz.fr', 'u.nu', 'clck.ru', '24e.cn',
        'xhslink.com', 'sourl.cn', 'url.st', 'pse.is', 'lihi.cc', 'ppt.cc',
        '0rz.tw', 'reurl.cc', 'kutt.it',
      ],
    ),
    NovelDomainRule(
      'ai-promo',
      '已知 AI 引流站',
      3,
      hosts: ['aifun.ltd', 'aifordum.github.io'],
    ),
    NovelDomainRule(
      'free-host',
      '免费建站子域',
      1,
      suffixes: [
        '.github.io', '.gitlab.io', '.pages.dev', '.netlify.app', '.vercel.app',
        '.web.app', '.firebaseapp.com', '.notion.site', '.framer.website',
        '.glitch.me', '.repl.co', '.blogspot.com', '.weebly.com', '.wixsite.com',
        '.canva.site', '.herokuapp.com', '.onrender.com',
      ],
    ),
  ];

  /// Links on these domains are never counted: normal submissions use them.
  static const List<String> allow = [
    'pixiv.net', 'pximg.net', 'fanbox.cc', 'fantia.jp', 'booth.pm',
    'twitter.com', 'x.com', 't.co', 'bilibili.com', 'b23.tv',
    'weibo.com', 'weibo.cn', 'lofter.com', 'youtube.com', 'youtu.be',
    'nicovideo.jp', 'patreon.com', 'afdian.net', 'ko-fi.com', 'skeb.jp',
    'discord.gg', 'github.com', 'wikipedia.org', 'douban.com',
    // Netdisk / file sharing: humans put full text here, never promo.
    'mega.nz', 'mega.io', 'pan.baidu.com', 'yun.baidu.com', 'aliyundrive.com',
    'alipan.com', 'quark.cn', 'lanzou.com', 'lanzoux.com', 'lanzoui.com',
    'drive.google.com', 'onedrive.live.com', '115.com', 'ctfile.com',
  ];

  /// Two-label suffixes that stay whole when reducing to the base domain.
  static const Set<String> multiSuffix = {
    'com.cn', 'net.cn', 'org.cn', 'gov.cn', 'edu.cn', 'ac.cn',
    'com.hk', 'com.tw', 'com.mo', 'com.sg', 'com.my', 'com.ph', 'com.vn',
    'com.id', 'com.au', 'com.br', 'com.mx', 'com.ar', 'com.tr', 'com.ru',
    'com.ua', 'com.pl', 'co.jp', 'ne.jp', 'or.jp', 'co.kr', 'co.uk', 'org.uk',
    'ac.uk', 'gov.uk', 'co.nz', 'co.in', 'co.za', 'co.il', 'co.th', 'gen.tr',
    'com.sa', 'com.eg', 'com.pk',
  };

  /// Extension look-alikes, so "1.jpg" / "Pt.III" are not taken as domains.
  static const Set<String> notTld = {
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'avif', 'bmp', 'svg', 'mp4', 'webm',
    'mkv', 'mov', 'mp3', 'wav', 'flac', 'ogg', 'zip', 'rar', '7z', 'gz', 'tar',
    'pdf', 'txt', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'epub', 'mobi',
    'exe', 'apk', 'dmg', 'iso', 'css', 'js', 'json', 'xml', 'php', 'html',
    'htm', 'asp', 'jsp', 'py', 'rb', 'java', 'cpp', 'sh', 'bat', 'ps1', 'md',
    'yml', 'yaml', 'ini', 'dat', 'bin', 'msi', 'dll', 'so', 'jar', 'war',
    'ii', 'iv', 'vi', 'ix', 'xi',
  };

  /// Common / trusted TLDs: two-letter country codes always pass, the rest
  /// are looked up here.
  static final Set<String> knownTld = ('com net org edu gov mil int info biz '
          'name pro asia mobi '
          'app dev io co me tv cc ly gg so sh to ws fm am ac ai '
          'xyz top site online tech store shop club vip art fun live life '
          'world space website '
          'link cloud host press studio design page news blog wiki work ltd '
          'inc llc group '
          'cn jp kr tw hk mo sg my ph th vn id pk bd np lk mm kh la '
          'ru ua by kz pl cz sk hu ro bg gr tr il ae sa eg za ke ma ir jo '
          'lb kw qa bh '
          'uk de fr it es nl be ch at se no fi dk ie pt eu us ca mx br ar cl '
          'pe ve ec uy '
          'au nz icu buzz click lol cfd sbs cyou best monster quest bar rest '
          'fit review '
          'stream download racing party date trade win bid loan men kim '
          'science faith '
          'cricket webcam tk ml ga cf gq')
      .split(' ')
      .where((s) => s.isNotEmpty)
      .toSet();
}
