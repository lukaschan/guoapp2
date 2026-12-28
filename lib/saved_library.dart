import 'package:flutter/material.dart';

import 'app_layout.dart';
import 'catalog_sort.dart';
import 'core_bridge.dart';
import 'drama_actions.dart';
import 'follow_state.dart';
import 'hongguo_account.dart';
import 'hongguo_login_view.dart';
import 'hongguo_sync.dart';
import 'ios_dialogs.dart';
import 'local_store.dart';
import 'models.dart';
import 'remote_widgets.dart';
import 'widgets.dart';

class SavedLibrary extends StatefulWidget {
  const SavedLibrary({
    super.key,
    required this.repository,
    required this.store,
    required this.history,
    required this.onOpen,
    required this.onContinue,
    this.onDownload,
    this.remoteAutofocus = false,
    this.onExitLeft,
    this.onExitUp,
  });

  final AppRepository repository;
  final LocalStore store;
  final bool history;
  final ValueChanged<Drama> onOpen;
  final ValueChanged<Drama> onContinue;
  final ValueChanged<Drama>? onDownload;
  final bool remoteAutofocus;
  final VoidCallback? onExitLeft;
  final VoidCallback? onExitUp;

  @override
  State<SavedLibrary> createState() => _SavedLibraryState();
}

class _SavedLibraryState extends State<SavedLibrary> {
  final _search = TextEditingController();
  String _filter = '';
  int _tab = 0;
  HongguoSync? _sync;

  HongguoSync get sync => _sync ??= HongguoSync.current ??= HongguoSync(
    widget.repository,
    widget.store,
  );

  @override
  void initState() {
    super.initState();
    if (!widget.history) {
      _tab = widget.store.savedDefaultTab == 'favorites' ? 0 : 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!sync.statusLoaded) sync.refreshStatus();
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _clearHistory() async {
    final epoch = widget.store.profileEpoch;
    final accepted = await confirmAction(
      context,
      title: '清空观看记录？',
      message: '这会删除当前用户的观看进度，追剧状态和手动已看标记会保留。',
      confirm: '清空',
      destructive: true,
    );
    if (accepted && mounted && epoch == widget.store.profileEpoch) {
      await saveUserChange(context, widget.store.clearHistory);
    }
  }

  void _actions(Drama drama) => showDramaActions(
    context,
    drama: drama,
    store: widget.store,
    history: widget.history,
    onContinue: () => widget.onContinue(drama),
    onDownload: widget.onDownload == null
        ? null
        : () => widget.onDownload!(drama),
  );

  Widget _tile(
    Drama drama, {
    HongguoCloudFavorite? cloudOnly,
    FocusNode? focusNode,
    VoidCallback? onFocus,
  }) {
    final watched = widget.store.watched(drama.id);
    final state = widget.store.following(drama.id);
    final badge = cloudOnly != null
        ? '收藏'
        : state == null
        ? null
        : '${state.label}${state.hasUpdates ? ' · ${state.updateLabel}' : ''}';
    void actions() =>
        cloudOnly != null ? _removeCloudFavorite(cloudOnly) : _actions(drama);
    return DramaTile(
      key: ValueKey('saved-${drama.id}'),
      drama: drama,
      repository: widget.repository,
      focusNode: focusNode,
      onFocus: onFocus,
      onTap: () => widget.onOpen(drama),
      onMore: actions,
      actions: DramaActionButton(drama: drama, onPressed: actions),
      badge: badge,
      subtitle: watched != null
          ? '第 ${watched.episode} 集 · ${formatPosition(watched.position)}'
          : cloudOnly != null
          ? cloudOnly.episodes > 0
                ? '红果收藏 · 共 ${cloudOnly.episodes} 集'
                : '红果收藏'
          : SourceSite.byId(drama.source).name,
    );
  }

  /// 「追剧与收藏」合并列表：本地追剧（原顺序）在前，云端独有收藏
  /// 按收藏时间倒序并入后面；两边都有只留本地条目（取消时两边一起取消）。
  List<(Drama, HongguoCloudFavorite?)> _mergedFavorites() {
    final local = widget.store.favorites;
    final localIds = local.map((drama) => drama.id).toSet();
    final cloudOnly = sync.loggedIn
        ? sync.cloudFavorites
              .where((item) => !localIds.contains(item.drama.id))
              .toList()
        : <HongguoCloudFavorite>[];
    final indexed = cloudOnly.indexed.toList()
      ..sort((a, b) {
        final byTime = b.$2.collectedAtMs.compareTo(a.$2.collectedAtMs);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    return [
      for (final drama in local) (drama, null),
      for (final entry in indexed) (entry.$2.drama, entry.$2),
    ];
  }

  Widget _tabs() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Row(
      children: [
        for (final tab in [(0, '追剧与收藏'), (1, '预约')])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              key: ValueKey('saved-tab-${tab.$1}'),
              label: Text(tab.$2),
              selected: _tab == tab.$1,
              onSelected: (_) => setState(() => _tab = tab.$1),
            ),
          ),
      ],
    ),
  );

  Future<void> _login() async {
    final account = await showHongguoLogin(context, widget.repository);
    if (account != null && mounted) {
      await sync.onSignedIn(account);
      final note = sync.lastSyncNote;
      if (mounted && note != null && note.isNotEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('红果同步完成：$note')));
      }
    }
  }

  Future<void> _logout() async {
    final accepted = await confirmAction(
      context,
      title: '退出红果账号？',
      message: '本地追剧和观看记录会保留，只是不再与红果同步。',
      confirm: '退出登录',
    );
    if (accepted) await sync.logout();
  }

  Widget _accountHeader({bool compact = false}) {
    final account = sync.account;
    if (!account.loggedIn && compact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
        child: Row(
          children: [
            const Icon(Icons.account_circle_outlined),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                account.expired
                    ? '红果登录已失效，重新登录后合并显示云端收藏'
                    : '登录红果后合并显示云端收藏并同步进度',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
            TextButton(onPressed: _login, child: const Text('登录红果')),
          ],
        ),
      );
    }
    if (!account.loggedIn) {
      return StatusPanel(
        title: account.expired ? '红果登录已失效' : '登录红果账号',
        message: '登录后这里合并显示红果收藏与预约，观看记录、追剧和播放进度也会同步。',
        icon: Icons.account_circle_outlined,
        action: '登录红果',
        onRetry: _login,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundImage: account.avatar.startsWith('http')
                ? NetworkImage(account.avatar)
                : null,
            child: account.avatar.startsWith('http')
                ? null
                : const Icon(Icons.person_rounded, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account.name.isEmpty ? '红果账号' : account.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  sync.loading
                      ? '正在同步…'
                      : sync.lastError ??
                            (sync.lastSyncNote?.isNotEmpty == true
                                ? sync.lastSyncNote!
                                : '已与红果同步'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '刷新同步',
            onPressed: sync.loading ? null : sync.syncAll,
            icon: const Icon(Icons.sync_rounded),
          ),
          TextButton(onPressed: _logout, child: const Text('退出')),
        ],
      ),
    );
  }

  Future<void> _removeCloudFavorite(HongguoCloudFavorite item) async {
    final accepted = await confirmAction(
      context,
      title: '取消收藏？',
      message: '「${item.title}」会从红果收藏里移除。',
      confirm: '取消收藏',
      destructive: true,
    );
    if (!accepted || !mounted) return;
    if (widget.store.isFavorite(item.drama.id)) {
      await saveUserChange(
        context,
        () => widget.store.toggleFavorite(item.drama),
      );
    } else {
      final confirmed = await sync.removeCloudFavorite(item);
      if (mounted && !confirmed) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('取消收藏未能同步到红果，请刷新后重试')));
      }
    }
  }

  Widget _cloudTile(
    Drama drama,
    String subtitle, {
    String? badge,
    VoidCallback? onTap,
    VoidCallback? onMore,
  }) => DramaTile(
    key: ValueKey('cloud-${drama.id}'),
    drama: drama,
    repository: widget.repository,
    onTap: onTap ?? () => widget.onOpen(drama),
    onMore: onMore,
    badge: badge,
    subtitle: subtitle,
  );

  Widget _reservationsPage() {
    final tiles = <Widget>[];
    if (sync.account.loggedIn) {
      for (final item in sync.cloudReservations) {
        tiles.add(
          _cloudTile(
            item.drama,
            item.upcoming
                ? item.heat
                : item.episodes > 0
                ? '已上线 · 共 ${item.episodes} 集'
                : '已上线',
            badge: item.upcoming ? item.heat : null,
            onTap: item.upcoming
                ? () => ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('「${item.title}」${item.heat}，上线后可观看'),
                    ),
                  )
                : null,
          ),
        );
      }
    }
    if (!sync.account.loggedIn) {
      return Column(
        children: [
          _tabs(),
          Expanded(child: _accountHeader()),
        ],
      );
    }
    final header = Column(children: [_tabs(), _accountHeader()]);
    if (tiles.isEmpty) {
      return Column(
        children: [
          header,
          Expanded(
            child: StatusPanel(
              title: sync.loading ? '正在同步红果预约' : '还没有预约的剧',
              message: sync.loading
                  ? '稍等一下，马上就好。'
                  : sync.lastError ?? '在红果 App 里预约后，点右上角刷新同步。',
              icon: Icons.event_available_outlined,
              action: '刷新同步',
              onRetry: sync.loading ? null : sync.syncAll,
            ),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = constraints.maxWidth < 600 ? 16.0 : 24.0;
        return CustomScrollView(
          key: PageStorageKey('saved-cloud-$_tab'),
          slivers: [
            SliverToBoxAdapter(child: header),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                padding,
                0,
                padding,
                20 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverGrid(
                gridDelegate: dramaGridDelegate(
                  context,
                  constraints.maxWidth - 2 * padding,
                ),
                delegate: SliverChildListDelegate(tiles),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.history
        ? widget.store
        : Listenable.merge([widget.store, sync]),
    builder: (context, _) {
      if (!widget.history && _tab == 1) return _reservationsPage();
      return _minePage(context);
    },
  );

  Widget _minePage(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final history = widget.store.history;
      final all = widget.history
          ? history
                .map((entry) => (entry.drama, null as HongguoCloudFavorite?))
                .toList()
          : _mergedFavorites();
      final items = all.where((entry) {
        final drama = entry.$1;
        if (!matchesDramaQuery(drama, _search.text)) return false;
        final state = widget.store.following(drama.id);
        return widget.history ||
            _filter.isEmpty ||
            (_filter == 'updates'
                ? state?.hasUpdates == true
                : state?.status.name == _filter);
      }).toList();
      final ids = items.map((entry) => entry.$1.id).toSet();
      final resume = history
          .where(
            (entry) =>
                ids.contains(entry.drama.id) &&
                (!entry.finished ||
                    entry.drama.episodes <= 0 ||
                    entry.episode < entry.drama.episodes),
          )
          .firstOrNull;
      final header = [
        if (!widget.history) ...[_tabs(), _accountHeader(compact: true)],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${widget.history ? '最近观看' : '追剧与收藏'} · ${all.length}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (widget.history && all.isNotEmpty)
                IconButton(
                  tooltip: '清空观看记录',
                  onPressed: _clearHistory,
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: ValueKey(
              widget.history ? 'history-search' : 'favorites-search',
            ),
            controller: _search,
            onChanged: (_) => setState(() {}),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: widget.history ? '搜索观看记录' : '搜索追剧与收藏',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '清空搜索',
                      onPressed: () => setState(_search.clear),
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        if (!widget.history)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                for (final filter in [
                  ('', '全部'),
                  for (final status in FollowStatus.values)
                    (status.name, status.label),
                  ('updates', '有更新'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('follow-filter-${filter.$1}'),
                      label: Text(filter.$2),
                      selected: _filter == filter.$1,
                      onSelected: (_) => setState(() => _filter = filter.$1),
                    ),
                  ),
              ],
            ),
          ),
        if (resume != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                key: const ValueKey('continue-watching'),
                leading: const Icon(Icons.play_circle_outline),
                title: Text(
                  '继续观看 · ${resume.drama.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '第 ${resume.episode} 集 · ${formatPosition(resume.position)}',
                ),
                onTap: () => widget.onContinue(resume.drama),
              ),
            ),
          ),
      ];
      final empty = StatusPanel(
        title: all.isEmpty
            ? widget.history
                  ? '还没有观看记录'
                  : '还没有追剧'
            : '没有匹配的记录',
        message: all.isEmpty ? '去发现页，挑一部喜欢的短剧。' : '可以更换搜索词或筛选条件。',
        icon: widget.history
            ? Icons.history_rounded
            : Icons.bookmark_border_rounded,
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          if (AppLayout.isTelevision(context)) {
            final columns = ((constraints.maxWidth - 36) / 150).floor().clamp(
              1,
              8,
            );
            final tileWidth =
                (constraints.maxWidth - 36 - (columns - 1) * 14) / columns;
            return Column(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .5,
                  ),
                  child: SingleChildScrollView(child: Column(children: header)),
                ),
                Expanded(
                  child: items.isEmpty
                      ? empty
                      : RemoteGrid(
                          key: ValueKey(
                            'saved-tv-${widget.history}-$_filter-${_search.text}',
                          ),
                          itemKeys: items.map((item) => item.$1.id).toList(),
                          columns: columns,
                          itemExtent:
                              DramaTile.extentFor(context, tileWidth - 14) + 14,
                          autofocus: widget.remoteAutofocus,
                          onExitLeft: widget.onExitLeft,
                          onExitUp: widget.onExitUp,
                          itemBuilder: (_, index, node, onFocus) => _tile(
                            items[index].$1,
                            cloudOnly: items[index].$2,
                            focusNode: node,
                            onFocus: onFocus,
                          ),
                        ),
                ),
              ],
            );
          }
          final padding = constraints.maxWidth < 600 ? 16.0 : 24.0;
          return CustomScrollView(
            key: PageStorageKey(
              'saved-${widget.history}-$_filter-${_search.text}',
            ),
            slivers: [
              SliverToBoxAdapter(child: Column(children: header)),
              if (items.isEmpty)
                SliverFillRemaining(hasScrollBody: false, child: empty)
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    0,
                    padding,
                    20 + MediaQuery.paddingOf(context).bottom,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: dramaGridDelegate(
                      context,
                      constraints.maxWidth - 2 * padding,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (_, index) =>
                          _tile(items[index].$1, cloudOnly: items[index].$2),
                      childCount: items.length,
                    ),
                  ),
                ),
            ],
          );
        },
      );
    },
  );
}
