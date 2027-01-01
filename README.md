<img src="./android/app/src/main/res/mipmap-xxhdpi/ic_launcher_round.png" alt="logo" width="144" height="144" align="right" />

# PixEzX

**PixEzX** 是第三方 pixiv 客户端 [PixEz Flutter](https://github.com/Notsfsssf/pixez-flutter) 的增强分支，
在原项目全部功能之上，加入了**针对小说区的主动引流过滤机制**，
用来解决 pixiv 小说区日益严重的机器人账号、AI 批量代写引流稿泛滥的问题。

名称里的 **X** 是 eXtended：功能是原项目的超集，上游的一切保持不变，只是多了过滤。



## 为什么要有这个分支

2025 年底以来，pixiv 小说区的推荐流被成批注册的小号刷屏：
同一批账号连发几十篇 AI 生成的色情标题党小说，简介里塞 `tinyurl.com` 之类的短链，
把读者引到站外。它们发稿频率极高、标题极端同质化，正常作者的作品被彻底淹没。
<br>
所以就有了这个分支，使用更加激进的过滤方案来尽可能的改善这个问题。当然值得注意到的是，这大概率会是一个漫长的对抗过程。

## 和上游的关系

| | |
|---|---|
| 上游 | [Notsfsssf/pixez-flutter](https://github.com/Notsfsssf/pixez-flutter)（作者 Perol_Notsfsssf） |
| 基线 | 上游 `master` @ `869b185b`（Riverpod 3 迁移、Flutter 3.50 之后） |
| 许可 | 与上游一致，**GPL-3.0** |
| 关系 | 独立分支，定期从上游合并更新；独立包名 `com.laffey.pixezx`，可与上游共存；过滤功能完全隔离在 `lib/page/novel/filter/`，不侵入插画侧任何代码 |

## 使用

过滤**默认开启**。

- **开关**：更多 → 偏好设置 → “小说引流过滤”
- **静音管理**：更多 → 屏蔽设定 → 底部“小说引流过滤静音的作者”
- 包名 `com.laffey.pixezx`（debug 构建为 `com.laffey.pixezx.debug`），可以和正式版 PixEz 装在同一台设备上

## 已知限制

- 这是**启发式**过滤，不可能零误伤。目前真机上命中的 82 篇**全部含短链**，其中 68 篇同时含 AI 代写声明，
  尚未观察到误伤；如果发现了，关掉开关或在屏蔽设置里解除即可。
  如果有正常作者被误伤，欢迎在 [Issues](/issues) 里贴上作品的链接，会尽力完善规则
- 文本规则针对的是**中文引流话术**；域名规则与语言无关。日文 / 英文的引流不在覆盖范围内
- 规则编译在包里，随版本更新，没有热更新能力
- 被解除静音的作者如果继续发引流稿，累计 3 篇新命中后会被再次静音

## 开发

### 环境

```bash
scoop install mise            # 或 brew / apt
mise install                  # 按 mise.toml 安装 Flutter 3.50.3
# 另需 Rust 工具链（rhttp）与 Android SDK / NDK 28.2 / VS Build Tools
```

### 代码生成

仓库不提交生成代码（`.g.dart` / `.freezed.dart` / l10n），拉取或改动后必须：

```bash
flutter pub get --enforce-lockfile
(cd plugins/rhttp/rhttp && dart run build_runner build)
dart run build_runner build
flutter gen-l10n
```

### 测试

```bash
flutter test
```

过滤引擎与过滤层有 **44 个用例**（`test/novel_filter_*.dart`），覆盖脚本注释里的全部样例、
防误伤红线（网盘链接零分）、全角变形、豁免、自动静音、解除静音、持久化迁移。

## 致谢与许可

- 上游项目 **PixEz Flutter** 及其全部贡献者——没有它就没有这个分支
- 本项目沿用 **GPL-3.0**，与上游一致

