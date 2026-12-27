import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core_bridge.dart';
import 'hongguo_account.dart';
import 'local_store.dart';
import 'models.dart';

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
      lastSyncAt = DateTime.now();
      lastError = reservationError;
      lastSyncNote = [
        if (merged > 0) '合并 $merged 条观看记录',
        if (pushed.$1 > 0) '推送 ${pushed.$1} 部追剧到红果',
        if (pushed.$2 > 0) '${pushed.$2} 部推送失败',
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

  /// 本地我的追剧里红果源、云端收藏没有的，串行限速推上去；失败跳过计数。
  /// 本地历史存量不批量推，靠后续播放上报自然收敛。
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
    if (!RegExp(r'^\d{1,30}$').hasMatch(episode.id)) return;
    final key = '$seriesId:${episode.id}';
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
          episodeId: episode.id,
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
