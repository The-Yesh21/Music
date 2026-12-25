import 'song.dart';

/// Matches catalog aliases without changing stored keys or listening history.
class SongIdentity {
  SongIdentity(this.song)
    : artists = song.artist
          .split(_creditSeparator)
          .map(_normalize)
          .where((name) => !_unknownArtists.contains(name))
          .toList() {
    final title = _normalize(song.title);
    titles = {if (title.isNotEmpty) title};
    for (final credit in {...artists, _normalize(song.artist)}) {
      if (credit.isEmpty || _unknownArtists.contains(credit)) continue;
      for (final suffix in [' by $credit', ' $credit']) {
        if (title.endsWith(suffix) && title.length > suffix.length) {
          titles.add(title.substring(0, title.length - suffix.length));
        }
      }
    }
  }

  final Song song;
  final List<String> artists;
  late final Set<String> titles;

  static final _creditSeparator = RegExp(
    r',|;|\s+(?:feat\.?|ft\.?|featuring)\s+',
    caseSensitive: false,
  );
  static final _punctuation = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
  static const _unknownArtists = {
    '',
    'unknown',
    'unknown artist',
    'various artists',
  };

  static String _normalize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r"['’]"), '')
      .replaceAll(_punctuation, ' ')
      .trim();

  bool get hasDedicatedKey =>
      song.songKey.startsWith('essential_classics::') ||
      song.songKey.startsWith('gdrive::');

  bool matches(SongIdentity other) {
    if (song.songKey == other.song.songKey) return true;
    if (hasDedicatedKey || other.hasDedicatedKey) return false;
    final id = song.apiId;
    if (id != null && id.isNotEmpty && id == other.song.apiId) return true;
    if (artists.isEmpty ||
        other.artists.isEmpty ||
        !titles.any(other.titles.contains)) {
      return false;
    }
    return artists.first == other.artists.first ||
        (artists.length == other.artists.length &&
            artists.every(other.artists.contains)) ||
        (artists.length == 1 && other.artists.contains(artists.single)) ||
        (other.artists.length == 1 && artists.contains(other.artists.single));
  }

  /// Keep one visible row per recording and give existing downloads and likes
  /// priority. Removed aliases continue to hide later catalog variants.
  static List<Song> visibleLibrary(Iterable<Song> songs) {
    final records = songs.map(SongIdentity.new).toList();
    final byToken = <String, List<int>>{};
    final groups = <List<SongIdentity>>[];

    for (final record in records) {
      final tokens = [
        'key:${record.song.songKey}',
        if (!record.hasDedicatedKey)
          ...record.titles.map((title) => 'title:$title'),
        if (!record.hasDedicatedKey && (record.song.apiId?.isNotEmpty ?? false))
          'id:${record.song.apiId}',
      ];
      final candidates = {for (final token in tokens) ...?byToken[token]};
      final match = candidates
          .where((index) => groups[index].any(record.matches))
          .firstOrNull;
      final index = match ?? groups.length;
      if (match == null) groups.add([]);
      groups[index].add(record);
      for (final token in tokens) {
        final indices = byToken.putIfAbsent(token, () => []);
        if (!indices.contains(index)) indices.add(index);
      }
    }

    int priority(Song song) =>
        (song.isDownloaded ? 8 : 0) +
        (song.isLiked ? 4 : 0) +
        (song.isCustom ? 2 : 0) +
        ((song.streamUrl?.isNotEmpty ?? false) ? 1 : 0);

    return [
      for (final group in groups)
        if (!group.any((record) => record.song.isRemoved))
          group
              .map((record) => record.song)
              .reduce(
                (best, next) => priority(next) > priority(best) ? next : best,
              ),
    ];
  }
}
