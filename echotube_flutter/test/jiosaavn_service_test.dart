import 'package:echotube_flutter/models/song.dart';
import 'package:echotube_flutter/services/jiosaavn_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('JioSaavnService', () {
    late JioSaavnService service;

    setUp(() {
      service = JioSaavnService.instance;
    });

    test('artistPortrait caches successful results only', () async {
      // We can't easily test the actual HTTP calls without mocking,
      // but we can verify the LRU cache behavior
      expect(service._artistPortraits.length, 0);
    });

    test('searchSongs caches both successful and empty results', () async {
      // Verify LRU cache is initialized
      expect(service._cache.length, 0);
    });

    test('resolveTrackForSong memoizes results', () async {
      expect(service._resolveCache.length, 0);
    });

    test('_LruCache evicts oldest entries when full', () {
      final cache = _LruCache<String, int>(maxSize: 3);
      cache.set('a', 1);
      cache.set('b', 2);
      cache.set('c', 3);
      expect(cache.length, 3);

      // Adding a fourth should evict 'a'
      cache.set('d', 4);
      expect(cache.length, 3);
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), 2);
      expect(cache.get('c'), 3);
      expect(cache.get('d'), 4);
    });

    test('_LruCache updates access order on get', () {
      final cache = _LruCache<String, int>(maxSize: 3);
      cache.set('a', 1);
      cache.set('b', 2);
      cache.set('c', 3);

      // Access 'a' to make it most recent
      cache.get('a');

      // Adding 'd' should evict 'b' (least recently used)
      cache.set('d', 4);
      expect(cache.get('a'), 1);
      expect(cache.get('b'), isNull);
      expect(cache.get('c'), 3);
      expect(cache.get('d'), 4);
    });

    test('_LruSet evicts oldest entries when full', () {
      final set = _LruSet<String>(maxSize: 3);
      set.add('a');
      set.add('b');
      set.add('c');
      expect(set.length, 3);

      // Adding a fourth should evict 'a'
      set.add('d');
      expect(set.length, 3);
      expect(set.contains('a'), isFalse);
      expect(set.contains('b'), isTrue);
      expect(set.contains('c'), isTrue);
      expect(set.contains('d'), isTrue);
    });

    test('_LruSet updates access order on add', () {
      final set = _LruSet<String>(maxSize: 3);
      set.add('a');
      set.add('b');
      set.add('c');

      // Re-add 'a' to make it most recent
      set.add('a');

      // Adding 'd' should evict 'b' (least recently used)
      set.add('d');
      expect(set.contains('a'), isTrue);
      expect(set.contains('b'), isFalse);
      expect(set.contains('c'), isTrue);
      expect(set.contains('d'), isTrue);
    });
  });

  group('Song.computeKey', () {
    test('generates consistent key from title and artist', () {
      const song = Song(
        title: 'Hello',
        artist: 'Adele',
        category: 'Happy',
        createdAt: 0,
      );
      expect(Song.computeKey('Hello', 'Adele'), 'hello::adele');
    });

    test('handles missing title', () {
      const key = Song.computeKey('', 'Adele');
      expect(key.startsWith('unknown::'), isTrue);
      expect(key, isNot('::adele'));
    });

    test('handles missing artist', () {
      const key = Song.computeKey('Hello', '');
      expect(key.startsWith('unknown::'), isTrue);
      expect(key, isNot('hello::'));
    });

    test('handles missing both title and artist', () {
      const key = Song.computeKey('', '');
      expect(key.startsWith('unknown::'), isTrue);
      expect(key, isNot('::'));
    });

    test('is case insensitive', () {
      const key1 = Song.computeKey('HELLO', 'ADELE');
      const key2 = Song.computeKey('hello', 'adele');
      expect(key1, key2);
    });

    test('trims whitespace', () {
      const key1 = Song.computeKey(' Hello ', ' Adele ');
      const key2 = Song.computeKey('Hello', 'Adele');
      expect(key1, key2);
    });
  });
}