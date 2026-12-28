import 'dart:convert';

import 'package:duanju_app/hongguo_account.dart';
import 'package:duanju_app/hongguo_sync.dart';
import 'package:duanju_app/local_snapshot.dart';
import 'package:duanju_app/local_store.dart';
import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

class HongguoFixtureRepository extends FixtureRepository {
  HongguoAccount account = const HongguoAccount(
    loggedIn: true,
    uid: '42',
    name: '测试账号',
  );
  List<HongguoCloudHistory> history = const [];
  List<HongguoCloudFavorite> favorites = const [];
  final List<(String, bool)> favoriteWrites = [];
  final List<(String, String, int, int)> progressWrites = [];

  @override
  Future<HongguoAccount> hongguoAccount() async => account;
  @override
  Future<List<HongguoCloudHistory>> hongguoCloudHistory() async => history;
  @override
  Future<List<HongguoCloudFavorite>> hongguoCloudFavorites() async => favorites;
  @override
  Future<List<HongguoCloudReservation>> hongguoCloudReservations() async =>
      const [];
  @override
  Future<bool> hongguoSetFavorite(String seriesId, bool add) async {
    favoriteWrites.add((seriesId, add));
    favorites = add
        ? [
            ...favorites,
            HongguoCloudFavorite(
              seriesId: seriesId,
              title: '剧$seriesId',
              cover: '',
              episodes: 0,
              collectedAtMs: 0,
            ),
          ]
        : favorites.where((item) => item.seriesId != seriesId).toList();
    return true;
  }

  @override
  Future<bool> hongguoReportProgress({
    required String seriesId,
    required String episodeId,
    required int index,
    required int positionMs,
  }) async {
    progressWrites.add((seriesId, episodeId, index, positionMs));
    return true;
  }
}

HongguoCloudHistory cloudHistory(
  String seriesId, {
  int vidIndex = 3,
  double position = 42,
  double duration = 90,
  required int updatedAtMs,
}) => HongguoCloudHistory(
  seriesId: seriesId,
  title: '云端剧$seriesId',
  cover: '',
  episodes: 80,
  episodeId: '900$seriesId',
  vidIndex: vidIndex,
  position: position,
  duration: duration,
  updatedAtMs: updatedAtMs,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const drama = Drama(id: 'hongguo:100', source: 'hongguo', title: '本地剧');

  Future<LocalStore> createStore([Map<String, Object> initial = const {}]) {
    SharedPreferences.setMockInitialValues(initial);
    return SharedPreferences.getInstance().then((prefs) {
      final store = LocalStore(prefs);
      addTearDown(store.dispose);
      return store;
    });
  }

  test('墓碑字段在默认与 per-user 形式都可保存，非法字段仍被拒', () async {
    expect(LocalSnapshot.owns('hongguoHiddenHistory'), isTrue);
    expect(LocalSnapshot.owns('profile.kid.hongguoHiddenHistory'), isTrue);
    expect(LocalSnapshot.owns('hongguoHiddenHistor'), isFalse);
    expect(LocalSnapshot.owns('profile.kid.hongguoHiddenHistor'), isFalse);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final snapshot = LocalSnapshot.empty(prefs);
    await snapshot.commit({
      'profiles': '[]',
      'hongguoHiddenHistory': '{"hongguo:1":123}',
      'profile.kid.hongguoHiddenHistory': '{"hongguo:2":456}',
    });
    final reloaded = LocalSnapshot(prefs);
    expect(reloaded.getString('hongguoHiddenHistory'), '{"hongguo:1":123}');
    expect(
      reloaded.getString('profile.kid.hongguoHiddenHistory'),
      '{"hongguo:2":456}',
    );
    await expectLater(
      snapshot.commit({'hongguoHiddenHistor': '{}'}),
      throwsStateError,
    );
  });

  test('vid_index 映射为 1 基集号，异常 duration 置 0', () {
    final entry = cloudHistory(
      '7',
      vidIndex: 0,
      updatedAtMs: 1000,
    ).toWatchEntry();
    expect(entry.episode, 1);
    expect(
      cloudHistory('7', vidIndex: 12, updatedAtMs: 1000).toWatchEntry().episode,
      12,
    );
    final wholeSeries = cloudHistory(
      '7',
      duration: 54129,
      position: 42,
      updatedAtMs: 1000,
    ).toWatchEntry();
    expect(wholeSeries.duration, 0);
    expect(wholeSeries.finished, isFalse);
  });

  test('云端历史合并新者胜，墓碑过滤旧记录、新进度复活', () async {
    final store = await createStore();
    await store.saveWatch(
      WatchEntry(
        drama: drama,
        episode: 2,
        position: 10,
        duration: 90,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(2000),
      ),
    );
    // 云端更旧：不覆盖。
    var merged = await store.mergeCloudHistory([
      cloudHistory('100', vidIndex: 5, updatedAtMs: 1000),
    ]);
    expect(merged, 0);
    expect(store.watched(drama.id)!.episode, 2);
    // 云端更新：覆盖。
    merged = await store.mergeCloudHistory([
      cloudHistory('100', vidIndex: 5, position: 33, updatedAtMs: 3000),
    ]);
    expect(merged, 1);
    expect(store.watched(drama.id)!.episode, 5);
    expect(store.watched(drama.id)!.position, 33);
    // 本地删除后，同一条云端记录不复活。
    await store.removeHistory(drama.id);
    expect(store.watched(drama.id), isNull);
    expect(store.hongguoHiddenHistory.containsKey(drama.id), isTrue);
    merged = await store.mergeCloudHistory([
      cloudHistory('100', vidIndex: 5, updatedAtMs: 3000),
    ]);
    expect(merged, 0);
    expect(store.watched(drama.id), isNull);
    // 云端出现晚于墓碑的新进度：重新出现并清墓碑。
    final future = DateTime.now().millisecondsSinceEpoch + 60000;
    merged = await store.mergeCloudHistory([
      cloudHistory('100', vidIndex: 6, updatedAtMs: future),
    ]);
    expect(merged, 1);
    expect(store.watched(drama.id)!.episode, 6);
    expect(store.hongguoHiddenHistory.containsKey(drama.id), isFalse);
  });

  test('清空历史给红果剧写墓碑并可重启恢复', () async {
    final store = await createStore();
    await store.saveWatch(
      WatchEntry(
        drama: drama,
        episode: 1,
        position: 5,
        duration: 90,
        updatedAt: DateTime.now(),
      ),
    );
    await store.clearHistory();
    expect(store.history, isEmpty);
    expect(store.hongguoHiddenHistory.containsKey(drama.id), isTrue);
    final prefs = await SharedPreferences.getInstance();
    final restarted = LocalStore(prefs);
    addTearDown(restarted.dispose);
    expect(restarted.hongguoHiddenHistory.containsKey(drama.id), isTrue);
    final merged = await restarted.mergeCloudHistory([
      cloudHistory('100', updatedAtMs: 1000),
    ]);
    expect(merged, 0);
    expect(restarted.history, isEmpty);
  });

  test('备份包含墓碑且旧备份可导入', () async {
    final store = await createStore();
    await store.saveWatch(
      WatchEntry(
        drama: drama,
        episode: 1,
        position: 5,
        duration: 90,
        updatedAt: DateTime.now(),
      ),
    );
    await store.clearHistory();
    final backup =
        jsonDecode(await store.exportBackup()) as Map<String, dynamic>;
    final profiles = backup['profiles'] as List;
    final library = (profiles.first as Map)['library'] as Map<String, dynamic>;
    expect(library['hongguoHiddenHistory'], isA<Map>());
    expect(
      (library['hongguoHiddenHistory'] as Map).containsKey(drama.id),
      isTrue,
    );
    library.remove('hongguoHiddenHistory');
    await store.importBackup(jsonEncode(backup));
    expect(store.hongguoHiddenHistory, isEmpty);
  });

  test('同步：合并历史、存量追剧推云端、追剧开关写回、进度节流', () async {
    final store = await createStore();
    final repository = HongguoFixtureRepository();
    final sync = HongguoSync(repository, store);
    addTearDown(sync.dispose);
    await store.toggleFavorite(drama);
    // 未登录时不写回。
    expect(repository.favoriteWrites, isEmpty);
    repository.history = [cloudHistory('200', updatedAtMs: 5000)];
    repository.favorites = const [];
    await sync.refreshStatus();
    await sync.syncAll();
    expect(sync.loggedIn, isTrue);
    expect(store.watched('hongguo:200'), isNotNull);
    expect(repository.favoriteWrites, [('100', true)]);
    expect(sync.cloudFavorites.map((item) => item.seriesId), contains('100'));
    // 追剧开关写回（取消）。
    await store.toggleFavorite(drama);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(repository.favoriteWrites.last, ('100', false));
    // 进度节流：同集 30 秒内只报一次，flush 补报，换集立刻报。
    final episode = Episode({
      'id': 'hongguo:100:12345',
      'currentEpisode': 4,
    }, 4);
    sync.reportProgress(
      drama: drama,
      episode: episode,
      index: 3,
      positionSeconds: 12,
    );
    sync.reportProgress(
      drama: drama,
      episode: episode,
      index: 3,
      positionSeconds: 20,
    );
    sync.reportProgress(
      drama: drama,
      episode: episode,
      index: 3,
      positionSeconds: 25,
      flush: true,
    );
    sync.reportProgress(
      drama: drama,
      episode: Episode({'id': 'hongguo:100:12346', 'currentEpisode': 5}, 5),
      index: 4,
      positionSeconds: 3,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(repository.progressWrites, [
      ('100', '12345', 3, 12000),
      ('100', '12345', 3, 25000),
      ('100', '12346', 4, 3000),
    ]);
  });

  test('复合分集 ID 剥出 vid，纯数字兼容，非法返回 null', () {
    expect(hongguoVidFromEpisodeId('hongguo:100:90012'), '90012');
    expect(hongguoVidFromEpisodeId('90012'), '90012');
    expect(hongguoVidFromEpisodeId('hongguo:100:'), isNull);
    expect(hongguoVidFromEpisodeId('hongguo:100:abc'), isNull);
    expect(hongguoVidFromEpisodeId(''), isNull);
  });

  test('存量补报筛选：本地领先或云端缺失才补，墓碑与落后不补', () {
    WatchEntry local(String id, int episode, double position, int ms) =>
        WatchEntry(
          drama: Drama(id: id, source: 'hongguo', title: '剧$id'),
          episode: episode,
          position: position,
          duration: 90,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(ms),
        );
    final candidates = hongguoBackfillCandidates(
      [
        local('hongguo:100', 12, 30, 9000), // 云端第 9 集，本地更新且靠前
        local('hongguo:200', 3, 10, 9000), // 云端没有
        local('hongguo:300', 2, 10, 9000), // 云端更靠前
        local('hongguo:400', 8, 10, 1000), // 本地更旧
        local('hongguo:500', 8, 10, 9000), // 墓碑
        WatchEntry(
          drama: const Drama(id: 'other:1', source: 'other', title: '其他源'),
          episode: 5,
          position: 10,
          duration: 90,
          updatedAt: DateTime(2026),
        ),
      ],
      [
        cloudHistory('100', vidIndex: 9, position: 80, updatedAtMs: 5000),
        cloudHistory('300', vidIndex: 6, updatedAtMs: 5000),
        cloudHistory('400', vidIndex: 2, updatedAtMs: 5000),
      ],
      {'hongguo:500'},
    );
    expect(candidates.map((entry) => entry.drama.id), [
      'hongguo:100',
      'hongguo:200',
    ]);
  });

  test('同步时补报存量进度，episodeId 传空由核心按集号解析', () async {
    final store = await createStore();
    final repository = HongguoFixtureRepository();
    final sync = HongguoSync(repository, store);
    addTearDown(sync.dispose);
    await store.saveWatch(
      WatchEntry(
        drama: drama,
        episode: 12,
        position: 30,
        duration: 90,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(9000),
      ),
    );
    repository.history = [
      cloudHistory('100', vidIndex: 9, position: 80, updatedAtMs: 5000),
    ];
    await sync.refreshStatus();
    await sync.syncAll();
    expect(repository.progressWrites, [('100', '', 11, 30000)]);
    expect(sync.lastSyncNote, contains('补报 1 条播放进度'));
  });

  test('追剧页默认 tab 默认预约，保存后重启恢复，非法字段仍被拒', () async {
    expect(LocalSnapshot.owns('savedDefaultTab'), isTrue);
    expect(LocalSnapshot.owns('profile.kid.savedDefaultTab'), isTrue);
    expect(LocalSnapshot.owns('savedDefaultTa'), isFalse);
    final store = await createStore();
    expect(store.savedDefaultTab, 'reservations');
    await store.setSavedDefaultTab('favorites');
    expect(store.savedDefaultTab, 'favorites');
    final prefs = await SharedPreferences.getInstance();
    final restarted = LocalStore(prefs);
    addTearDown(restarted.dispose);
    expect(restarted.savedDefaultTab, 'favorites');
    await restarted.setSavedDefaultTab('bogus');
    expect(restarted.savedDefaultTab, 'favorites');
    final snapshot = LocalSnapshot.empty(prefs);
    await expectLater(
      snapshot.commit({'savedDefaultTa': 'favorites'}),
      throwsStateError,
    );
  });
}
