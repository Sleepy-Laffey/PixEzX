/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'package:bot_toast/bot_toast.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:pixez/er/leader.dart';
import 'package:pixez/i18n.dart';
import 'package:pixez/models/ban_illust_id.dart';
import 'package:pixez/models/ban_tag.dart';
import 'package:pixez/models/ban_user_id.dart';
import 'package:pixez/models/show_ai_response.dart';
import 'package:pixez/network/api_client.dart';
import 'package:pixez/page/novel/filter/novel_filter.dart';
import 'package:pixez/page/shield/user_show_ai_setting.dart';
import 'package:pixez/store/mute_store.dart';
import 'package:pixez/utils/haptic_util.dart';

class ShieldPage extends ConsumerStatefulWidget {
  @override
  _ShieldPageState createState() => _ShieldPageState();
}

class _ShieldPageState extends ConsumerState<ShieldPage> {
  @override
  void initState() {
    final muteStore = ref.read(muteStoreProvider.notifier);
    muteStore.fetchBanAI();
    muteStore.fetchBanIllusts();
    muteStore.fetchBanUserIds();
    muteStore.fetchBanComments();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final muteStore = ref.watch(muteStoreProvider);
    final sortedBanTags = muteStore.banTags.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: Text(I18n.of(context).shielding_settings)),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Card(
              margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(Icons.smart_toy_outlined),
                    title: Text(I18n.of(context).ai_work_display_settings),
                    trailing: Icon(Icons.chevron_right),
                    onTap: () async {
                      try {
                        BotToast.showLoading();
                        Response response = await apiClient.getUserAISettings();
                        var showAIResponse = ShowAIResponse.fromJson(
                          response.data,
                        );
                        Leader.push(
                          context,
                          UserShowAISetting(showAI: showAIResponse.showAI),
                        );
                      } catch (e) {
                      } finally {
                        BotToast.closeAllLoading();
                      }
                    },
                  ),
                  SwitchListTile(
                    secondary: Icon(Icons.visibility_off_outlined),
                    title: Text(
                      I18n.of(context)
                          .make_works_with_ai_generated_flags_invisible,
                    ),
                    value: muteStore.banAIIllust,
                    onChanged: (v) {
                      HapticUtil.light();
                      ref.read(muteStoreProvider.notifier).changeBanAI(v);
                    },
                  ),
                ],
              ),
            ),
            _buildBanSection(
              context,
              title: I18n.of(context).tag,
              icon: Icons.label_outline,
              onAdd: () => _showBanTagAddDialog(context),
              children: sortedBanTags
                  .map(
                    (f) => GestureDetector(
                      onLongPress: () {
                        HapticUtil.heavy();
                        Clipboard.setData(ClipboardData(text: f.name));
                        BotToast.showText(
                          text: I18n.of(context).copied_to_clipboard,
                        );
                      },
                      child: ActionChip(
                        onPressed: () => deleteTag(context, f),
                        label: Text(f.name),
                      ),
                    ),
                  )
                  .toList(),
            ),
            _buildBanSection(
              context,
              title: I18n.of(context).painter,
              icon: Icons.person_outline,
              children: muteStore.banUserIds
                  .map(
                    (f) => ActionChip(
                      onPressed: () => _deleteUserIdTag(context, f),
                      label: Text(f.name ?? ""),
                    ),
                  )
                  .toList(),
            ),
            _buildBanSection(
              context,
              title: I18n.of(context).illust,
              icon: Icons.image_outlined,
              children: muteStore.banillusts
                  .map(
                    (f) => ActionChip(
                      onPressed: () => _deleteIllust(context, f),
                      label: Text(f.name),
                    ),
                  )
                  .toList(),
            ),
            ValueListenableBuilder<int>(
              valueListenable: NovelFilter.instance.changes,
              builder: (context, value, child) =>
                  _buildNovelMutedAuthorsSection(context),
            ),
            Container(height: MediaQuery.of(context).padding.bottom + 20),
          ],
        ),
      ),
    );
  }

  Widget _buildBanSection(
    BuildContext context, {
    required String title,
    required IconData icon,
    String? subtitle,
    required List<Widget> children,
    VoidCallback? onAdd,
  }) {
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 16, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: subtitle == null ? null : Text(subtitle),
            trailing: onAdd == null
                ? null
                : IconButton(onPressed: onAdd, icon: Icon(Icons.add)),
          ),
          if (children.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Wrap(spacing: 8.0, runSpacing: 8.0, children: children),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Authors the novel promo filter muted on its own. Lives in the mute
  /// settings so the user can see who is hidden and undo it.
  Widget _buildNovelMutedAuthorsSection(BuildContext context) {
    final muted = NovelFilter.instance.mutedAuthors;
    final i18n = I18n.of(context);
    return _buildBanSection(
      context,
      title: i18n.novel_filter_muted_authors,
      icon: Icons.shield_outlined,
      subtitle: i18n.novel_filter_muted_authors_hint,
      children: [
        for (final m in muted)
          ActionChip(
            avatar: const Icon(Icons.person_off_outlined, size: 18),
            onPressed: () => _unmuteNovelAuthor(context, m),
            label: Text(m.name.isNotEmpty ? m.name : m.uid),
          ),
        if (muted.length > 1)
          ActionChip(
            onPressed: () => _unmuteAllNovelAuthors(context),
            label: Text(i18n.unmute_all),
          ),
      ],
    );
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String content,
  }) async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: <Widget>[
            TextButton(
              child: Text(I18n.of(context).cancel),
              onPressed: () => Navigator.pop(context),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, "OK"),
              child: Text(I18n.of(context).ok),
            ),
          ],
        );
      },
    );
    return result == "OK";
  }

  Future _unmuteNovelAuthor(BuildContext context, MutedAuthor author) async {
    HapticUtil.light();
    final i18n = I18n.of(context);
    final name = author.name.isNotEmpty ? author.name : author.uid;
    if (!context.mounted) return;
    if (await _confirm(
      context,
      title: i18n.unmute,
      content: i18n.unmute_author_confirm(name),
    )) {
      NovelFilter.instance.unmute(author.uid);
      BotToast.showText(text: i18n.unmuted);
    }
  }

  Future _unmuteAllNovelAuthors(BuildContext context) async {
    HapticUtil.light();
    final i18n = I18n.of(context);
    if (!context.mounted) return;
    if (await _confirm(
      context,
      title: i18n.unmute_all,
      content: i18n.unmute_all_confirm,
    )) {
      NovelFilter.instance.clearMuted();
      BotToast.showText(text: i18n.unmuted);
    }
  }

  Future deleteTag(BuildContext context, BanTagPersist f) async {
    final result = await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(I18n.of(context).delete),
          content: Text(I18n.of(context).delete_tag),
          actions: <Widget>[
            TextButton(
              child: Text(I18n.of(context).cancel),
              onPressed: () {
                Navigator.pop(context);
              },
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context, "OK");
              },
              child: Text(I18n.of(context).ok),
            ),
          ],
        );
      },
    );
    switch (result) {
      case "OK":
        {
          ref.read(muteStoreProvider.notifier).deleteBanTag(f.id!);
        }
        break;
    }
  }

  _showBanTagAddDialog(BuildContext context) async {
    final controller = TextEditingController();
    final result = await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(I18n.of(context).input),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('regex example:"r\'pattern\'"'),
              SizedBox(height: 8),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: I18n.of(context).input_regexp_hint,
                  hintStyle: TextStyle(fontSize: 12),
                ),
                onSubmitted: (value) {
                  Navigator.pop(context, value);
                },
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              child: Text(I18n.of(context).cancel),
              onPressed: () {
                Navigator.pop(context);
              },
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context, controller.text);
              },
              child: Text(I18n.of(context).ok),
            ),
          ],
        );
      },
    );
    if (result != null && result is String && result.isNotEmpty) {
      ref
          .read(muteStoreProvider.notifier)
          .insertBanTag(BanTagPersist(name: result, translateName: ""));
    }
  }

  Future _deleteIllust(BuildContext context, BanIllustIdPersist f) async {
    final result = await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(I18n.of(context).delete),
          content: Text(I18n.of(context).delete_tag),
          actions: <Widget>[
            TextButton(
              child: Text(I18n.of(context).cancel),
              onPressed: () {
                Navigator.pop(context);
              },
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context, "OK");
              },
              child: Text(I18n.of(context).ok),
            ),
          ],
        );
      },
    );
    switch (result) {
      case "OK":
        {
          ref.read(muteStoreProvider.notifier).deleteBanIllusts(f.id!);
        }
        break;
    }
  }

  Future _deleteUserIdTag(BuildContext context, BanUserIdPersist f) async {
    final result = await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(I18n.of(context).delete),
          content: Text(I18n.of(context).delete_tag),
          actions: <Widget>[
            TextButton(
              child: Text(I18n.of(context).cancel),
              onPressed: () {
                Navigator.pop(context);
              },
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context, "OK");
              },
              child: Text(I18n.of(context).ok),
            ),
          ],
        );
      },
    );
    switch (result) {
      case "OK":
        {
          ref.read(muteStoreProvider.notifier).deleteBanUserId(f.id!);
        }
        break;
    }
  }
}
