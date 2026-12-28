import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core_bridge.dart';
import 'hongguo_account.dart';
import 'local_store.dart';
import 'models.dart';

/// 存量进度补报筛选：本地红果历史比云端同剧更新且集号/位置更靠前，
/// 或云端没有这部剧的，补报上云（本地删过的墓碑条目不补）。
/// 按更新时间倒序，最多 20 条。
List<WatchEntry> hongguoBackfillCandidates(
  List<WatchEntry> local,
  List<HongguoCloudHistory> cloud,
  Set<String> hiddenIds,
) {
  final cloudBySeries = {for (final item in cloud) item.seriesId: item};
  final candidates = <WatchEntry>[];
  for (final entry in local) {
    final drama = entry.drama;
    if (drama.source != 'hongguo' || !drama.id.startsWith('hongguo:')) {
      continue;
    }
    if (hiddenIds.contains(drama.id) || entry.episode < 1) continue;
    final remote = cloudBySeries[drama.id.substring('hongguo:'.length)];
    if (remote == null) {
      candidates.add(entry);
      continue;
    }
    final localMs = entry.updatedAt.millisecondsSinceEpoch;
    final remoteEpisode = remote.vidIndex > 0 ? remote.vidIndex : 1;
    final ahead =
        entry.episode > remoteEpisode ||
        (entry.episode == remoteEpisode &&
            entry.position > remote.position + 1);
    if (localMs > remote.updatedAtMs && ahead) candidates.add(entry);
  }
  candidates.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return candidates.take(20).toList();
}

/// 红果账号同步：登录状态、云端收藏/预约缓存、历史合并、收藏与进度写回。
/// 所有写回失败都静默（只记 lastError），不回滚本地、不阻塞界面。
class HongguoSync extends ChangeNotifier {
  HongguoSync(this.repository, this.store) {
    store.onFavoriteChanged = _favoriteChanged;
  }

  static HongguoSync? current;

  final AppRepository repository;
  final LocalStore store;

  HongguoAccount account = const HongguoAccount();
  List<HongguoCloudFavorite> cloudFavorites = const [];
  List<HongguoCloudReservation> cloudReservations = const [];
  bool loading = false;
  bool statusLoaded = false;
  String? lastError;
  String? lastSyncNote;
  DateTime? lastSyncAt;

  Future<void>? _syncing;
  String _lastReportKey = '';
  DateTime _lastReportAt = DateTime(2000);

  bool get loggedIn => account.loggedIn;

  @override
  void dispose() {
    if (store.onFavoriteChanged == _favoriteChanged) {
      store.onFavoriteChanged = null;
    }
    super.dispose();
  }

  Future<void> refreshStatus() async {
    try {
      account = await repository.hongguoAccount();
      lastError = null;
    } catch (error) {
      lastError = error.toString();
    }
    statusLoaded = true;
    notifyListeners();
    if (account.loggedIn) unawaited(syncAll());
  }

  /// 拉云端历史合并、刷新收藏/预约，并把本地存量红果追剧推上云端收敛。
  Future<void> syncAll() {
    final running = _syncing;
    if (running != null) return running;
    final future = _syncAll();
    _syncing = future;
    return future.whenComplete(() {
      if (identical(_syncing, future)) _syncing = null;
    });
  }

  Future<void> _syncAll() async {
    if (!account.loggedIn) {
      await refreshStatusOnly();
      if (!account.loggedIn) return;
    }
    loading = true;
    notifyListeners();
    try {
      // 合并前先留本地历史快照，合并后按它补报本地领先云端的存量进度。
      final localHistory = store.history;
      final hiddenIds = store.hongguoHiddenHistory.keys.toSet();
      final history = await repository.hongguoCloudHistory();
      final merged = await store.mergeCloudHistory(history);
      cloudFavorites = await repository.hongguoCloudFavorites();
      // 预约拉取失败不中断整轮同步：历史/收藏已合并，存量推送照常。
      String? reservationError;
      try {
        cloudReservations = await repository.hongguoCloudReservations();
      } catch (error) {
        reservationError = '预约同步失败：$error';
      }
      final pushed = await _pushLocalFavorites();
      final backfilled = await _backfillProgress(
        hongguoBackfillCandidates(localHistory, history, hiddenIds),
      );
      lastSyncAt = DateTime.now();
      lastError = [
        ?reservationError,
        if (backfilled.$2 > 0) '${backfilled.$2} 条播放进度补报失败',
      ].join('；');
      if (lastError!.isEmpty) lastError = null;
      lastSyncNote = [
        if (merged > 0) '合并 $merged 条观看记录',
        if (pushed.$1 > 0) '推送 ${pushed.$1} 部追剧到红果',
        if (pushed.$2 > 0) '${pushed.$2} 部推送失败',
        if (backfilled.$1 > 0) '补报 ${backfilled.$1} 条播放进度',
      ].join('，');
      if (pushed.$1 > 0) {
        cloudFavorites = await repository.hongguoCloudFavorites();
      }
    } catch (error) {
      lastError = error.toString();
      // 登录失效时核心已清 session，刷新状态让界面回到登录入口。
      await refreshStatusOnly();
    }
    loading = false;
    notifyListeners();
  }

  Future<void> refreshStatusOnly() async {
    try {
      account = await repository.hongguoAccount();
    } catch (_) {}
    statusLoaded = true;
    notifyListeners();
  }

  /// 本地追剧里红果源、云端收藏没有的，串行限速推上去；失败跳过计数。
  Future<(int, int)> _pushLocalFavorites() async {
    final cloudIds = cloudFavorites.map((item) => item.seriesId).toSet();
    final missing = store.favorites
        .where(
          (drama) =>
              drama.source == 'hongguo' &&
              drama.id.startsWith('hongguo:') &&
              !cloudIds.contains(drama.id.substring('hongguo:'.length)),
        )
        .toList();
    var pushed = 0;
    var failed = 0;
    for (final drama in missing) {
      final seriesId = drama.id.substring('hongguo:'.length);
      try {
        final confirmed = await repository.hongguoSetFavorite(seriesId, true);
        if (confirmed) {
          pushed++;
        } else {
          failed++;
        }
      } catch (_) {
        failed++;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    return (pushed, failed);
  }

  /// 存量进度补报：本地历史没存 vid，episodeId 传空由核心按
  /// seriesId+index 查详情解析。串行限速，失败跳过计数、不中断同步。
  Future<(int, int)> _backfillProgress(List<WatchEntry> candidates) async {
    var done = 0;
    var failed = 0;
    for (final entry in candidates) {
      try {
        await repository.hongguoReportProgress(
          seriesId: entry.drama.id.substring('hongguo:'.length),
          episodeId: '',
          index: entry.episode - 1,
          positionMs: (entry.position * 1000).round(),
        );
        done++;
      } catch (_) {
        failed++;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }
    return (done, failed);
  }

  void _favoriteChanged(Drama drama, bool added) {
    if (!account.loggedIn || drama.source != 'hongguo') return;
    if (!drama.id.startsWith('hongguo:')) return;
    final seriesId = drama.id.substring('hongguo:'.length);
    unawaited(() async {
      try {
        final confirmed = await repository.hongguoSetFavorite(seriesId, added);
        if (!confirmed) {
          lastError = added ? '追剧写回未获红果确认，稍后刷新重试' : '取消追剧写回未获红果确认';
          notifyListeners();
        }
        cloudFavorites = await repository.hongguoCloudFavorites();
        notifyListeners();
      } catch (error) {
        lastError = '追剧同步失败：$error';
        notifyListeners();
      }
    }());
  }

  /// 收藏 tab 里取消收藏：先写回云端，成功后刷新列表；
  /// 本地若也追了这部，一并取消（走本地变更回调会重复写回，故先摘回调）。
  Future<bool> removeCloudFavorite(HongguoCloudFavorite item) async {
    try {
      final confirmed = await repository.hongguoSetFavorite(
        item.seriesId,
        false,
      );
      cloudFavorites = await repository.hongguoCloudFavorites();
      notifyListeners();
      return confirmed;
    } catch (error) {
      lastError = '取消收藏失败：$error';
      notifyListeners();
      return false;
    }
  }

  /// 播放进度上报：同一集 30 秒内只报一次，换集立刻报，flush 补报最终位置。
  void reportProgress({
    required Drama drama,
    required Episode episode,
    required int index,
    required double positionSeconds,
    bool flush = false,
  }) {
    if (!account.loggedIn || drama.source != 'hongguo') return;
    if (!drama.id.startsWith('hongguo:')) return;
    final seriesId = drama.id.substring('hongguo:'.length);
    // Episode.id 是复合 ID「hongguo:<seriesID>:<vid>」，剥出 vid 再上报。
    final vid = hongguoVidFromEpisodeId(episode.id);
    if (vid == null) return;
    final key = '$seriesId:$vid';
    final now = DateTime.now();
    if (!flush &&
        key == _lastReportKey &&
        now.difference(_lastReportAt) < const Duration(seconds: 30)) {
      return;
    }
    _lastReportKey = key;
    _lastReportAt = now;
    unawaited(() async {
      try {
        await repository.hongguoReportProgress(
          seriesId: seriesId,
          episodeId: vid,
          index: index,
          positionMs: (positionSeconds * 1000).round(),
        );
      } catch (error) {
        // 服务端拒绝（带 code）与网络失败都显示在账号同步行，不打扰播放。
        lastError = '播放记录写回失败：$error';
        notifyListeners();
      }
    }());
  }

  Future<void> onSignedIn(HongguoAccount signedIn) async {
    account = signedIn;
    statusLoaded = true;
    notifyListeners();
    await syncAll();
  }

  Future<void> logout() async {
    try {
      account = await repository.hongguoLogout();
    } catch (_) {
      account = const HongguoAccount();
    }
    cloudFavorites = const [];
    cloudReservations = const [];
    lastSyncNote = null;
    notifyListeners();
  }
}
