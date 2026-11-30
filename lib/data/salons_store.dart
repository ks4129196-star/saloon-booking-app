import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../core/api_client.dart';
import '../core/realtime.dart';
import '../models/salon.dart';
import 'salon_repository.dart';

/// The salons near the user, shared by the Home, results and Favourites
/// screens: where the user is, the salons with their distance, today's booked
/// slots and the user's walk-in token. Kept fresh by live updates.
class SalonsStore extends ChangeNotifier {
  SalonsStore._() {
    // Queue sizes, chairs, salons and booked slots change live; refresh at
    // most once a second.
    _live = Realtime.instance.events
        .where((event) => event.type != 'booking:changed')
        .listen((_) {
          _liveReload?.cancel();
          _liveReload = Timer(const Duration(seconds: 1), () {
            if (!loading) load();
          });
        });
    ApiClient.instance.userId.addListener(_signedInChanged);
  }

  static final instance = SalonsStore._();

  // Used when location is unavailable. The demo salons are around here.
  static const _fallbackLat = 28.6139;
  static const _fallbackLon = 77.2090;

  final _repository = SalonRepository();
  StreamSubscription<RealtimeEvent>? _live;
  Timer? _liveReload;

  bool loading = false;
  bool _started = false;
  String? error;
  bool usingDemoLocation = false;
  String locationNote = '';
  double lat = _fallbackLat, lon = _fallbackLon;
  List<Salon> salons = const [];
  Map<int, Set<DateTime>> taken = const {};
  QueueToken? myToken;
  DateTime updatedAt = DateTime.now();

  Salon? byId(int id) => salons.where((s) => s.id == id).firstOrNull;

  /// Loads once; later calls do nothing (use [refresh]).
  Future<void> ensureLoaded() async {
    if (_started) return;
    _started = true;
    await refresh();
  }

  /// Finds the user again and reloads everything.
  Future<void> refresh() async {
    loading = salons.isEmpty;
    notifyListeners();
    await _locate();
    await load();
  }

  void _signedInChanged() {
    myToken = null;
    if (_started) load();
  }

  Future<void> _locate() async {
    var la = _fallbackLat, lo = _fallbackLon;
    var demo = true;
    var note = 'Using a demo location.';
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        note = 'GPS is off, showing distances from a demo location.';
      } else {
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.denied ||
            perm == LocationPermission.deniedForever) {
          note =
              'Location permission denied, showing distances from a demo '
              'location.';
        } else {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 15),
            ),
          );
          la = pos.latitude;
          lo = pos.longitude;
          demo = false;
          note = '';
        }
      }
    } catch (_) {
      note = 'Could not get location, showing distances from a demo location.';
    }
    lat = la;
    lon = lo;
    usingDemoLocation = demo;
    locationNote = note;
  }

  /// Reloads salons, booked slots and the user's token.
  Future<void> load() async {
    try {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final results = await Future.wait([
        _repository.fetchSalons(),
        _repository.fetchTakenSlots(today, today.add(const Duration(days: 1))),
      ]);
      final list = results[0] as List<Salon>;
      for (final s in list) {
        s.distance = Geolocator.distanceBetween(lat, lon, s.lat, s.lon);
      }
      QueueToken? token;
      if (ApiClient.instance.userId.value != null) {
        try {
          token = await _repository.fetchMyToken();
        } on RepositoryException {
          token = myToken; // keep showing the last known token
        }
      }
      salons = list;
      taken = results[1] as Map<int, Set<DateTime>>;
      myToken = token;
      updatedAt = DateTime.now();
      error = null;
    } on RepositoryException catch (e) {
      error = e.message;
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _live?.cancel();
    _liveReload?.cancel();
    ApiClient.instance.userId.removeListener(_signedInChanged);
    super.dispose();
  }
}
