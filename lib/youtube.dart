import 'video.dart';

class YoutubeVideo extends Video {
  final int start; // in Sekunden
  const YoutubeVideo(super.id, this.start);

  static final _link = RegExp(
    r'(?<![\w.@/-])(?:https?://)?(?:(?:www|m|music)\.)?'
    r'(?:youtube\.com/(?:watch\?(?:[^\s#]*&)?v=|(?:shorts|live|embed)/)|youtu\.be/)'
    r'([A-Za-z0-9_-]{11})(?![A-Za-z0-9_-])(\S*)',
    caseSensitive: false,
  );

  // „t=90“, „t=90s“ oder „t=1h2m3s“
  static final _zeit =
      RegExp(r'[?&#](?:t|start)=(?:(\d{1,2})h)?(?:(\d{1,3})m)?(?:(\d{1,5})s?)?');

  /// Alle Videos in einem Text, jedes nur einmal.
  static List<YoutubeVideo> finden(String text) {
    final videos = <String, YoutubeVideo>{};
    for (final link in _link.allMatches(text)) {
      final zeit = _zeit.firstMatch(link[0]!);
      int zahl(int gruppe) => int.parse(zeit?[gruppe] ?? '0');
      videos.putIfAbsent(
        link[1]!,
        () => YoutubeVideo(link[1]!, zahl(1) * 3600 + zahl(2) * 60 + zahl(3)),
      );
    }
    return videos.values.take(Video.hoechstens).toList();
  }

  @override
  String get dienst => 'YouTube';

  /// Die sparsamere Fassung von YouTube.
  @override
  String get herkunft => 'https://www.youtube-nocookie.com';

  @override
  String get pfad => 'embed/$id?autoplay=1&playsinline=1&rel=0&start=$start';
}
