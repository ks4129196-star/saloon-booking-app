import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import 'salon_repository.dart';

/// The signed-in user's saved salons, kept in sync with the server. Empty
/// for guests.
class FavoritesStore extends ValueNotifier<Set<int>> {
  FavoritesStore._() : super(const {}) {
    ApiClient.instance.userId.addListener(_reload);
    _reload();
  }

  static final instance = FavoritesStore._();

  final _repository = SalonRepository();

  bool get signedIn => ApiClient.instance.userId.value != null;

  bool contains(int salonId) => value.contains(salonId);

  Future<void> _reload() async {
    if (!signedIn) {
      value = const {};
      return;
    }
    try {
      value = (await _repository.fetchFavorites()).toSet();
    } on RepositoryException {
      // Keep what we had; the next toggle or sign-in retries.
    }
  }

  /// Saves or un-saves [salonId]. Shows the change straight away and undoes it
  /// if the server refuses. Throws [RepositoryException] on failure.
  Future<void> toggle(int salonId) async {
    final on = !value.contains(salonId);
    final before = value;
    value = on ? {...value, salonId} : ({...value}..remove(salonId));
    try {
      await _repository.setFavorite(salonId, on);
    } on RepositoryException {
      value = before;
      rethrow;
    }
  }
}
