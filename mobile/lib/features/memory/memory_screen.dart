import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/fliq_api.dart';
import '../../core/data/memory_api.dart';
import '../../core/models/memory.dart';
import '../../core/networking/api_exception.dart';
import '../../core/ui/fliq_theme.dart';
import '../../core/ui/fliq_widgets.dart';
import '../discover/video_list_screen.dart';
import '../feed/format.dart';
import '../inbox/chat_screen.dart';

/// FLIQ MEMORY: search your own FLIQ history in plain words, like "the
/// cooking video Pema sent me last month". Private to you, off until you turn
/// it on, and you choose what goes in.
class MemoryScreen extends StatefulWidget {
  const MemoryScreen({super.key, this.initialQuery});

  /// Searched straight away, e.g. from the normal Search screen.
  final String? initialQuery;

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

const _examples = [
  'the video Pema sent me',
  'videos I liked last week',
  'cooking',
  'my comments this month',
];

IconData memorySourceIcon(String source) => switch (source) {
  'liked' => Icons.favorite_border,
  'saved' => Icons.bookmark_border,
  'watched' => Icons.play_circle_outline,
  'posted' => Icons.video_library_outlined,
  'comment' => Icons.mode_comment_outlined,
  'collection' => Icons.folder_outlined,
  'message' => Icons.chat_bubble_outline,
  _ => Icons.history,
};

class _MemoryScreenState extends State<MemoryScreen> {
  final _query = TextEditingController();
  MemoryOverview? _data;
  MemorySearch? _search;
  String? _error;
  bool _searching = false;
  bool _busy = false;

  FliqApi get _api => context.read<FliqApi>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _api.memoryOverview();
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
        final q = widget.initialQuery;
        if (d.enabled && q != null && q.trim().isNotEmpty && _search == null) {
          _run(q);
        }
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _turnOn() async {
    setState(() => _busy = true);
    try {
      var d = await _api.memorySettings(enabled: true);
      if (mounted) setState(() => _data = d);
      d = await _api.memoryRefresh();
      if (mounted) setState(() => _data = d);
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(String q) async {
    final text = q.trim();
    if (text.isEmpty) return;
    _query.text = text;
    FocusScope.of(context).unfocus();
    setState(() => _searching = true);
    try {
      final r = await _api.memorySearch(text);
      if (mounted) setState(() => _search = r);
    } on ApiException catch (e) {
      _say(e.message);
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _forget(MemoryResult r) async {
    try {
      await _api.memoryForget(r.id);
      if (!mounted) return;
      setState(() {
        final s = _search;
        if (s != null) {
          _search = MemorySearch(
            byMeaning: s.byMeaning,
            results: s.results.where((x) => x.id != r.id).toList(),
            words: s.words,
            sources: s.sources,
            people: s.people,
            when: s.when,
          );
        }
      });
      _say('Forgotten. It won\'t come back.');
    } on ApiException catch (e) {
      _say(e.message);
    }
  }

  void _open(MemoryResult r) {
    final nav = Navigator.of(context);
    final chat = r.conversationId;
    if (chat != null) {
      nav.push(
        MaterialPageRoute(
          builder: (_) =>
              ChatScreen(conversationId: chat, title: r.person?.name ?? 'Chat'),
        ),
      );
      return;
    }
    final v = r.video;
    if (v != null) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => VideoListScreen(
            title: v.user?.name ?? 'Video',
            load: (api) async => [await api.video(v.id)],
          ),
        ),
      );
    }
  }

  Future<void> _settings() async {
    final d = _data;
    if (d == null) return;
    final changed = await showModalBottomSheet<MemoryOverview>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _MemorySettingsSheet(start: d),
    );
    if (changed != null && mounted) {
      setState(() {
        _data = changed;
        if (!changed.enabled) _search = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(
        title: const Text('FLIQ Memory'),
        actions: [
          if (d != null && d.enabled)
            IconButton(
              key: const Key('memory_settings'),
              tooltip: 'What goes in',
              icon: const Icon(Icons.tune),
              onPressed: _settings,
            ),
        ],
      ),
      body: d == null
          ? (_error != null
                ? EmptyState(
                    icon: Icons.cloud_off,
                    title: 'Couldn\'t load your memory',
                    message: _error,
                    actionLabel: 'Try again',
                    onAction: _load,
                  )
                : const SkeletonList())
          : d.enabled
          ? _searchView(d)
          : _intro(),
    );
  }

  Widget _intro() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      children: [
        Center(
          child: Container(
            width: 88,
            height: 88,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: FliqColors.brandDiagonal,
            ),
            child: const Icon(
              Icons.manage_search,
              size: 44,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 20),
        const Center(
          child: GradientText(
            'Find anything you\'ve seen on FLIQ',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Search your own likes, saves, watch history, posts and comments '
          'in plain words, like “the cooking video Pema sent me last month”.',
          textAlign: TextAlign.center,
          style: TextStyle(color: FliqColors.muted, height: 1.4),
        ),
        const SizedBox(height: 20),
        const _Point(
          icon: Icons.lock_outline,
          text: 'Only you can search your memory.',
        ),
        const _Point(
          icon: Icons.tune,
          text: 'You choose what goes in. Chats stay out unless you add them.',
        ),
        const _Point(
          icon: Icons.delete_outline,
          text: 'Forget one thing, pause it, or delete it all any time.',
        ),
        const _Point(
          icon: Icons.auto_awesome_outlined,
          text:
              'To understand meaning, short descriptions of these things are '
              'sent to OpenAI. Nothing is shown to anyone else.',
        ),
        const SizedBox(height: 24),
        GradientButton(
          key: const Key('memory_turn_on'),
          label: 'Turn on FLIQ Memory',
          icon: Icons.bolt,
          loading: _busy,
          onPressed: _busy ? null : _turnOn,
        ),
      ],
    );
  }

  Widget _searchView(MemoryOverview d) {
    final s = _search;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            key: const Key('memory_query'),
            controller: _query,
            textInputAction: TextInputAction.search,
            onSubmitted: _run,
            decoration: InputDecoration(
              hintText: 'What do you remember?',
              prefixIcon: const Icon(Icons.manage_search),
              suffixIcon: IconButton(
                key: const Key('memory_go'),
                icon: _searching
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.arrow_forward),
                onPressed: _searching ? null : () => _run(_query.text),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          child: Row(
            children: [
              Icon(
                d.paused ? Icons.pause_circle_outline : Icons.lock_outline,
                size: 14,
                color: FliqColors.muted2,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  d.paused
                      ? 'Paused · ${d.total} things remembered'
                      : '${d.total} things remembered · only you can search them'
                            '${d.aiSearch ? '' : ' · matching words'}',
                  key: const Key('memory_status'),
                  style: const TextStyle(
                    color: FliqColors.muted2,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: s == null
              ? _suggestions(d)
              : RefreshIndicator(
                  onRefresh: () => _run(_query.text),
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      _Understood(search: s),
                      if (s.results.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 32),
                          child: EmptyState(
                            icon: Icons.search_off,
                            title: 'Nothing matched',
                            message: 'Try other words, a name, or a time like “last week”.',
                          ),
                        ),
                      for (final r in s.results)
                        _ResultTile(
                          result: r,
                          onTap: () => _open(r),
                          onForget: () => _forget(r),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _suggestions(MemoryOverview d) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Try', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in _examples)
              ActionChip(
                key: Key('memory_example_$e'),
                avatar: const Icon(Icons.north_east, size: 16),
                label: Text(e),
                onPressed: () => _run(e),
              ),
          ],
        ),
        const SizedBox(height: 24),
        const Text(
          'In your memory',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        for (final src in memorySources)
          if (d.sources.contains(src))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(memorySourceIcon(src), color: FliqColors.muted),
              title: Text(memorySourceLabel[src] ?? src),
              trailing: Text(
                '${d.counts[src] ?? 0}',
                style: const TextStyle(color: FliqColors.muted),
              ),
            ),
        if (d.total == 0)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Your history is being added. This takes a minute or two.',
              style: TextStyle(color: FliqColors.muted2),
            ),
          ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: FliqColors.cyan),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: const TextStyle(height: 1.35))),
      ],
    ),
  );
}

/// Shows how the question was understood: when, who, which kind.
class _Understood extends StatelessWidget {
  const _Understood({required this.search});
  final MemorySearch search;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      if (search.when != null) _chip(Icons.schedule, search.when!),
      for (final p in search.people) _chip(Icons.person_outline, p.name),
      for (final s in search.sources)
        _chip(memorySourceIcon(s), memorySourceShort[s] ?? s),
      if (search.words.isNotEmpty)
        _chip(
          search.byMeaning ? Icons.auto_awesome_outlined : Icons.text_fields,
          search.byMeaning
              ? 'about “${search.words.join(' ')}”'
              : '“${search.words.join(' ')}”',
        ),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('memory_understood'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Wrap(spacing: 6, runSpacing: 6, children: chips),
    );
  }

  Widget _chip(IconData icon, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: FliqColors.surface3,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: FliqColors.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: FliqColors.cyan),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12)),
      ],
    ),
  );
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.result,
    required this.onTap,
    required this.onForget,
  });
  final MemoryResult result;
  final VoidCallback onTap;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final r = result;
    final v = r.video;
    final thumb = v != null && v.thumbnailUrl.isNotEmpty
        ? ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.network(
              v.thumbnailUrl,
              width: 56,
              height: 74,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _placeholder(r.source),
            ),
          )
        : r.person != null
        ? Avatar(url: r.person!.avatarUrl, name: r.person!.name, size: 48)
        : _placeholder(r.source);
    return InkWell(
      key: Key('memory_result_${r.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            thumb,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      for (final s in r.sources) ...[
                        Icon(
                          memorySourceIcon(s),
                          size: 14,
                          color: FliqColors.pink,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          memorySourceShort[s] ?? s,
                          style: const TextStyle(
                            fontSize: 12,
                            color: FliqColors.pink,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        timeAgo(r.happenedAt),
                        style: const TextStyle(
                          fontSize: 12,
                          color: FliqColors.muted2,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    r.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(height: 1.3),
                  ),
                  if (r.why.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Why: ${r.why.join(' · ')}',
                      key: Key('memory_why_${r.id}'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: FliqColors.muted,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            PopupMenuButton<String>(
              key: Key('memory_more_${r.id}'),
              icon: const Icon(
                Icons.more_vert,
                size: 20,
                color: FliqColors.muted,
              ),
              onSelected: (_) => onForget(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'forget',
                  key: Key('memory_forget'),
                  child: Text('Forget this'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(String source) => Container(
    width: 56,
    height: 56,
    decoration: BoxDecoration(
      color: FliqColors.surface3,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(memorySourceIcon(source), color: FliqColors.muted),
  );
}

/// What goes in, pause, delete everything, turn off.
class _MemorySettingsSheet extends StatefulWidget {
  const _MemorySettingsSheet({required this.start});
  final MemoryOverview start;

  @override
  State<_MemorySettingsSheet> createState() => _MemorySettingsSheetState();
}

class _MemorySettingsSheetState extends State<_MemorySettingsSheet> {
  late MemoryOverview _d = widget.start;
  bool _busy = false;

  FliqApi get _api => context.read<FliqApi>();

  Future<void> _do(
    Future<MemoryOverview> Function() job, {
    bool close = false,
  }) async {
    setState(() => _busy = true);
    try {
      final d = await job();
      if (!mounted) return;
      setState(() => _d = d);
      if (close) Navigator.of(context).pop(d);
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseChats() async {
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ChatPicker(start: _d.chatIds, max: _d.maxChats),
    );
    if (picked != null && mounted) {
      await _do(() => _api.memorySettings(chatIds: picked));
    }
  }

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final data = await _api.memoryExport();
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/fliq-memory.json');
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(data),
      );
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/json')],
          subject: 'My FLIQ Memory',
        ),
      );
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn\'t save the export file')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              key: const Key('memory_confirm'),
              onPressed: () => Navigator.pop(c, true),
              child: Text(
                yes,
                style: const TextStyle(color: FliqColors.danger),
              ),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_d);
      },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'What goes in your memory',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              const Text(
                'Switching something off deletes it from your memory.',
                style: TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
              for (final src in memorySources)
                SwitchListTile(
                  key: Key('memory_source_$src'),
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(memorySourceIcon(src)),
                  title: Text(memorySourceLabel[src] ?? src),
                  subtitle: src == 'message'
                      ? const Text(
                          'Messages in your chats, including what others wrote to you',
                        )
                      : null,
                  value: d.sources.contains(src),
                  onChanged: _busy
                      ? null
                      : (on) {
                          final next = [
                            for (final s in memorySources)
                              if (s == src ? on : d.sources.contains(s)) s,
                          ];
                          _do(() => _api.memorySettings(sources: next));
                        },
                ),
              ListTile(
                key: const Key('memory_chats'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(memorySourceIcon('message')),
                title: const Text('Chats'),
                subtitle: Text(
                  d.chatIds.isEmpty
                      ? 'None. Chats only go in when you pick them, one by one.'
                      : '${d.chatIds.length} chosen by you. Includes what others wrote there.',
                ),
                trailing: const Icon(Icons.chevron_right),
                enabled: !_busy,
                onTap: _chooseChats,
              ),
              const Divider(height: 24),
              SwitchListTile(
                key: const Key('memory_pause'),
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.pause_circle_outline),
                title: const Text('Pause'),
                subtitle: const Text('Stop adding new things for now'),
                value: d.paused,
                onChanged: _busy
                    ? null
                    : (p) => _do(() => _api.memorySettings(paused: p)),
              ),
              ListTile(
                key: const Key('memory_refresh'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.refresh),
                title: const Text('Add my latest activity now'),
                subtitle: d.lastIndexedAt == null
                    ? null
                    : Text('Last updated ${timeAgo(d.lastIndexedAt!)}'),
                enabled: !_busy && !d.paused,
                onTap: () => _do(_api.memoryRefresh),
              ),
              ListTile(
                key: const Key('memory_export'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.download_outlined),
                title: const Text('Export my memory'),
                subtitle: const Text('Everything in it, as a file you keep'),
                enabled: !_busy,
                onTap: _export,
              ),
              ListTile(
                key: const Key('memory_forget_all'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.delete_sweep_outlined,
                  color: FliqColors.danger,
                ),
                title: const Text(
                  'Delete everything',
                  style: TextStyle(color: FliqColors.danger),
                ),
                subtitle: const Text('Empties your memory and pauses it'),
                enabled: !_busy,
                onTap: () async {
                  if (await _confirm(
                    'Delete everything?',
                    'Your memory is emptied and paused. Your likes, saves and chats themselves stay as they are.',
                    'Delete',
                  )) {
                    await _do(_api.memoryForgetAll);
                  }
                },
              ),
              ListTile(
                key: const Key('memory_turn_off'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.power_settings_new,
                  color: FliqColors.danger,
                ),
                title: const Text(
                  'Turn off FLIQ Memory',
                  style: TextStyle(color: FliqColors.danger),
                ),
                subtitle: const Text('Deletes your memory and stops it'),
                enabled: !_busy,
                onTap: () async {
                  if (await _confirm(
                    'Turn off FLIQ Memory?',
                    'Everything in your memory is deleted. You can turn it on again later.',
                    'Turn off',
                  )) {
                    await _do(
                      () => _api.memorySettings(enabled: false),
                      close: true,
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pick which chats FLIQ Memory may read. Nothing is picked until you pick it.
class _ChatPicker extends StatefulWidget {
  const _ChatPicker({required this.start, required this.max});
  final List<String> start;
  final int max;

  @override
  State<_ChatPicker> createState() => _ChatPickerState();
}

class _ChatPickerState extends State<_ChatPicker> {
  late final Set<String> _on = {...widget.start};
  List<MemoryChat>? _chats;
  String? _error;

  @override
  void initState() {
    super.initState();
    context
        .read<FliqApi>()
        .memoryChats()
        .then((c) {
          if (mounted) setState(() => _chats = c);
        })
        .catchError((Object e) {
          if (mounted) {
            setState(
              () => _error = e is ApiException ? e.message : 'Couldn\'t load',
            );
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final chats = _chats;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                'Chats your memory may read',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Only what you tick goes in, including what others wrote '
                'there. Unticking deletes that chat from your memory.',
                style: TextStyle(color: FliqColors.muted, fontSize: 13),
              ),
            ),
            Expanded(
              child: chats == null
                  ? (_error != null
                        ? Center(child: Text(_error!))
                        : const Center(child: CircularProgressIndicator()))
                  : chats.isEmpty
                  ? const Center(child: Text('You have no chats yet.'))
                  : ListView(
                      children: [
                        for (final c in chats)
                          CheckboxListTile(
                            key: Key('memory_chat_${c.id}'),
                            value: _on.contains(c.id),
                            secondary: Icon(
                              c.isGroup
                                  ? Icons.groups_outlined
                                  : Icons.person_outline,
                            ),
                            title: Text(c.title),
                            onChanged: (v) => setState(() {
                              if (v == true && _on.length < widget.max) {
                                _on.add(c.id);
                              } else {
                                _on.remove(c.id);
                              }
                            }),
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('memory_chats_save'),
                  onPressed: chats == null
                      ? null
                      : () => Navigator.of(context).pop([
                          for (final c in chats)
                            if (_on.contains(c.id)) c.id,
                        ]),
                  child: Text(
                    _on.length == 1
                        ? 'Allow 1 chat'
                        : 'Allow ${_on.length} chats',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
