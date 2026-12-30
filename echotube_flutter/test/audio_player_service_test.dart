import 'package:echotube_flutter/services/audio_player_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('_LruSet', () {
    test('evicts oldest entries when full', () {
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

    test('updates access order on add', () {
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

    test('remove works correctly', () {
      final set = _LruSet<String>(maxSize: 3);
      set.add('a');
      set.add('b');
      set.add('c');

      set.remove('b');
      expect(set.length, 2);
      expect(set.contains('b'), isFalse);
      expect(set.contains('a'), isTrue);
      expect(set.contains('c'), isTrue);
    });

    test('clear works correctly', () {
      final set = _LruSet<String>(maxSize: 3);
      set.add('a');
      set.add('b');
      set.add('c');

      set.clear();
      expect(set.length, 0);
      expect(set.contains('a'), isFalse);
    });
  });

  group('_LruCache', () {
    test('evicts oldest entries when full', () {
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

    test('updates access order on get', () {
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

    test('get returns null for missing key', () {
      final cache = _LruCache<String, int>(maxSize: 3);
      expect(cache.get('missing'), isNull);
    });

    test('remove works correctly', () {
      final cache = _LruCache<String, int>(maxSize: 3);
      cache.set('a', 1);
      cache.set('b', 2);

      cache.remove('a');
      expect(cache.length, 1);
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), 2);
    });

    test('clear works correctly', () {
      final cache = _LruCache<String, int>(maxSize: 3);
      cache.set('a', 1);
      cache.set('b', 2);

      cache.clear();
      expect(cache.length, 0);
      expect(cache.get('a'), isNull);
    });

    test('containsKey works correctly', () {
      final cache = _LruCache<String, int>(maxSize: 3);
      cache.set('a', 1);
      expect(cache.containsKey('a'), isTrue);
      expect(cache.containsKey('b'), isFalse);
    });
  });
}