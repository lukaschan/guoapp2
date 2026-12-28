import 'dart:typed_data';

import 'models.dart';

class HongguoAccount {
  const HongguoAccount({
    this.loggedIn = false,
    this.expired = false,
    this.uid = '',
    this.name = '',
    this.avatar = '',
    this.vip = false,
  });
  factory HongguoAccount.fromJson(Map<String, dynamic> json) => HongguoAccount(
    loggedIn: json['loggedIn'] == true,
    expired: json['expired'] == true,
    uid: json['uid'] as String? ?? '',
    name: json['name'] as String? ?? '',
    avatar: json['avatar'] as String? ?? '',
    vip: json['vip'] == true,
  );
  final bool loggedIn;
  final bool expired;
  final String uid;
  final String name;
  final String avatar;
  final bool vip;
}

/// 登录流程的一步结果：signed-in / mfa（上行短信）/ pending / expired。
class HongguoLoginStep {
  const HongguoLoginStep({
    required this.status,
    this.account = const HongguoAccount(),
    this.mfaNumber = '',
    this.mfaContent = '',
  });
  factory HongguoLoginStep.fromJson(Map<String, dynamic> json) =>
      HongguoLoginStep(
        status: json['status'] as String? ?? '',
        account: HongguoAccount.fromJson(json),
        mfaNumber: json['mfaNumber'] as String? ?? '',
        mfaContent: json['mfaContent'] as String? ?? '',
      );
  final String status;
  final HongguoAccount account;
  final String mfaNumber;
  final String mfaContent;
  bool get signedIn => status == 'signed-in' && account.loggedIn;
}

class HongguoQrLogin {
  const HongguoQrLogin({
    required this.loginId,
    required this.image,
    required this.expiresIn,
  });
  factory HongguoQrLogin.fromJson(Map<String, dynamic> json) => HongguoQrLogin(
    loginId: json['loginId'] as String? ?? '',
    image: UriData.parse(json['image'] as String).contentAsBytes(),
    expiresIn: intValue(json['expiresIn']),
  );
  final String loginId;
  final Uint8List image;
  final int expiresIn;
}

/// 从分集 ID 取红果 vid：Episode.id 是复合 ID `hongguo:<seriesID>:<vid>`，
/// 也兼容纯数字 vid；取最后一段并校验，取不到返回 null。
String? hongguoVidFromEpisodeId(String episodeId) {
  final text = episodeId.trim();
  final vid = text.contains(':') ? text.split(':').last : text;
  return RegExp(r'^\d{1,30}$').hasMatch(vid) && vid.contains(RegExp('[1-9]'))
      ? vid
      : null;
}

Drama hongguoCloudDrama({
  required String seriesId,
  required String title,
  required String cover,
  required int episodes,
}) => Drama(
  id: 'hongguo:$seriesId',
  source: 'hongguo',
  sourceId: seriesId,
  title: title,
  cover: cover,
  episodes: episodes,
);

class HongguoCloudHistory {
  const HongguoCloudHistory({
    required this.seriesId,
    required this.title,
    required this.cover,
    required this.episodes,
    required this.episodeId,
    required this.vidIndex,
    required this.position,
    required this.duration,
    required this.updatedAtMs,
  });
  factory HongguoCloudHistory.fromJson(Map<String, dynamic> json) =>
      HongguoCloudHistory(
        seriesId: json['seriesId'] as String? ?? '',
        title: json['title'] as String? ?? '短剧',
        cover: json['cover'] as String? ?? '',
        episodes: intValue(json['episodes']),
        episodeId: json['episodeId'] as String? ?? '',
        vidIndex: intValue(json['vidIndex']),
        position: (json['position'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        updatedAtMs: intValue(json['updatedAtMs']),
      );
  final String seriesId;
  final String title;
  final String cover;
  final int episodes;
  final String episodeId;

  /// 云端 vid_index 是 1 基集号（GuoDuo 以 vid_index-1 为下标、max(1,vid_index) 显示集号），
  /// 与本地 WatchEntry.episode 的 1 基集号直接对应；0 表示未知，按第 1 集处理。
  final int vidIndex;
  final double position;
  final double duration;
  final int updatedAtMs;

  Drama get drama => hongguoCloudDrama(
    seriesId: seriesId,
    title: title,
    cover: cover,
    episodes: episodes,
  );

  WatchEntry toWatchEntry() {
    // 云端 duration 有时是全剧总时长（远超单集），不可信时置 0，避免误判已看完。
    final trustedDuration =
        duration > 0 && duration <= 6 * 3600 && position <= duration
        ? duration
        : 0.0;
    return WatchEntry(
      drama: drama,
      episode: vidIndex > 0 ? vidIndex : 1,
      position: position < 0 ? 0 : position,
      duration: trustedDuration,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAtMs),
    );
  }
}

class HongguoCloudFavorite {
  const HongguoCloudFavorite({
    required this.seriesId,
    required this.title,
    required this.cover,
    required this.episodes,
    required this.collectedAtMs,
  });
  factory HongguoCloudFavorite.fromJson(Map<String, dynamic> json) =>
      HongguoCloudFavorite(
        seriesId: json['seriesId'] as String? ?? '',
        title: json['title'] as String? ?? '短剧',
        cover: json['cover'] as String? ?? '',
        episodes: intValue(json['episodes']),
        collectedAtMs: intValue(json['collectedAtMs']),
      );
  final String seriesId;
  final String title;
  final String cover;
  final int episodes;
  final int collectedAtMs;
  Drama get drama => hongguoCloudDrama(
    seriesId: seriesId,
    title: title,
    cover: cover,
    episodes: episodes,
  );
}

class HongguoCloudReservation {
  const HongguoCloudReservation({
    required this.seriesId,
    required this.title,
    required this.cover,
    required this.episodes,
    required this.upcoming,
    required this.heat,
  });
  factory HongguoCloudReservation.fromJson(Map<String, dynamic> json) =>
      HongguoCloudReservation(
        seriesId: json['seriesId'] as String? ?? '',
        title: json['title'] as String? ?? '短剧',
        cover: json['cover'] as String? ?? '',
        episodes: intValue(json['episodes']),
        upcoming: json['upcoming'] == true,
        heat: json['heat'] as String? ?? '',
      );
  final String seriesId;
  final String title;
  final String cover;
  final int episodes;
  final bool upcoming;
  final String heat;
  Drama get drama => hongguoCloudDrama(
    seriesId: seriesId,
    title: title,
    cover: cover,
    episodes: episodes,
  );
}
