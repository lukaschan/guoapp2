import 'package:duanju_app/hongguo_series.dart';
import 'package:duanju_app/models.dart';
import 'package:duanju_app/season_strip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 29);
  Drama drama({int episodes = 100, String onlineDate = '2026-08-21'}) =>
      Drama(
        id: 'hongguo:1',
        source: 'hongguo',
        title: '测试 第一季',
        episodes: episodes,
        onlineDate: onlineDate,
      );

  group('seasonUpcoming', () {
    test('past date is not upcoming', () {
      expect(seasonUpcoming(drama(), now), isFalse);
    });
    test('future date is upcoming', () {
      expect(seasonUpcoming(drama(onlineDate: '2026-12-01'), now), isTrue);
    });
    test('no date and no episodes is upcoming', () {
      expect(
        seasonUpcoming(drama(episodes: 0, onlineDate: ''), now),
        isTrue,
      );
    });
    test('no date with episodes is not upcoming', () {
      expect(seasonUpcoming(drama(onlineDate: ''), now), isFalse);
    });
  });

  group('seasonOnlineLabel', () {
    test('released', () {
      expect(seasonOnlineLabel(drama(), now), '08-21 上线');
    });
    test('upcoming', () {
      expect(
        seasonOnlineLabel(drama(onlineDate: '2026-12-01'), now),
        '12-01 待上线',
      );
    });
    test('no date', () {
      expect(seasonOnlineLabel(drama(onlineDate: ''), now), isNull);
    });
  });

  group('seasonStatusText', () {
    final entry = HongguoSeriesEntry(drama: drama(), season: 1, unit: '季');
    test('selected', () {
      expect(
        seasonStatusText(entry, selected: true, watched: null, now: now),
        '正在浏览',
      );
    });
    test('episode count', () {
      expect(
        seasonStatusText(entry, selected: false, watched: null, now: now),
        '共 100 集',
      );
    });
    test('watched', () {
      final watched = WatchEntry(
        drama: drama(),
        episode: 7,
        position: 10,
        duration: 100,
        updatedAt: now,
      );
      expect(
        seasonStatusText(entry, selected: false, watched: watched, now: now),
        '看至第7集',
      );
    });
    test('finished falls back to episode count', () {
      final watched = WatchEntry(
        drama: drama(),
        episode: 7,
        position: 100,
        duration: 100,
        updatedAt: now,
      );
      expect(
        seasonStatusText(entry, selected: false, watched: watched, now: now),
        '共 100 集',
      );
    });
  });
}
