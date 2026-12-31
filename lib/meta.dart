import 'link.dart';
import 'video.dart';

/// Videos von Facebook, über den Player, den Facebook dafür anbietet.
class FacebookVideo extends Video {
  final bool hochkant;
  const FacebookVideo(super.id, {required this.hochkant});

  /// Alle Videos in einem Text, jedes nur einmal.
  static List<FacebookVideo> finden(String text) {
    final videos = <String, FacebookVideo>{};
    for (final m in facebookLink.allMatches(text)) {
      videos.putIfAbsent(
        m[2]!,
        () => FacebookVideo(m[2]!, hochkant: istReel(m)),
      );
    }
    return videos.values.take(Video.hoechstens).toList();
  }

  @override
  String get dienst => 'Facebook';

  @override
  String get herkunft => 'https://www.facebook.com';

  // „reel“ versteht der Player bei allen Videos.
  @override
  String get pfad => 'plugins/video.php?show_text=false&autoplay=true&href='
      '${Uri.encodeComponent('$herkunft/reel/$id')}';

  // Dieser Player ist immer so breit wie sein Rahmen. Ohne das Maß wäre ein
  // Reel am PC viel höher als das Fenster.
  @override
  String get mass => hochkant ? Video.hochformat : Video.querformat;
}

/// Reels von Instagram. Manche spielt Instagram nur auf der eigenen Seite ab.
/// Das steht dann im Player.
class InstagramVideo extends Video {
  const InstagramVideo(super.id);

  /// Alle Reels in einem Text, jedes nur einmal. „/p/“ ist meistens ein Foto.
  static List<InstagramVideo> finden(String text) => [
        for (final id in {
          for (final m in instagramLink.allMatches(text))
            if (m[1]!.toLowerCase() != 'p') m[2]!,
        })
          InstagramVideo(id),
      ].take(Video.hoechstens).toList();

  @override
  String get dienst => 'Instagram';

  @override
  String get herkunft => 'https://www.instagram.com';

  @override
  String get pfad => 'reel/$id/embed/';

  @override
  String get mass => Video.hochformat;
}
