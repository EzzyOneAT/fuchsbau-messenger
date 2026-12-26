import 'link.dart';
import 'video.dart';

class TiktokVideo extends Video {
  const TiktokVideo(super.id);

  /// Alle Videos in einem Text, jedes nur einmal.
  static List<TiktokVideo> finden(String text) => [
        for (final id in {for (final m in tiktokLink.allMatches(text)) m[2]!})
          TiktokVideo(id),
      ].take(Video.hoechstens).toList();

  @override
  String get dienst => 'TikTok';

  @override
  String get herkunft => 'https://www.tiktok.com';

  @override
  String get pfad => 'player/v1/$id?autoplay=1&rel=0';
}
