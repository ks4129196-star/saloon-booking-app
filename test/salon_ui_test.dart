// The salon look must fit a small phone (320 px wide) without overflowing.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_first_app/core/salon_visuals.dart';
import 'package:flutter_first_app/core/theme.dart';
import 'package:flutter_first_app/core/ui.dart';
import 'package:flutter_first_app/models/salon.dart';
import 'package:flutter_first_app/queue/queue_widgets.dart';
import 'package:flutter_first_app/salons/home_screen.dart';

Future<void> _pumpNarrow(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );
}

const _missing = 'assets/images/does_not_exist.png';

void main() {
  final now = DateTime(2026, 11, 22, 12);

  testWidgets('every salon shows the unisex salon logo', (tester) async {
    await _pumpNarrow(
      tester,
      const Column(
        children: [
          BrandMonogram(name: 'Glow & Grace Parlour'),
          BrandMonogram(name: 'Trimz'),
        ],
      ),
    );
    final logos = tester.widgetList<Image>(find.byType(Image));
    expect(logos, hasLength(2));
    for (final image in logos) {
      expect((image.image as AssetImage).assetName, salonLogoAsset);
    }
  });

  testWidgets('the logo asset is bundled with the app', (tester) async {
    final data = await rootBundle.load(salonLogoAsset);
    expect(data.lengthInBytes, greaterThan(0));
  });

  testWidgets('salons without photos get distinct bundled cover images', (
    tester,
  ) async {
    final first = Salon.fromJson({
      'id': 1,
      'name': 'Glow Studio',
      'lat': 0,
      'lon': 0,
      'open_min': 0,
      'close_min': 1440,
      'services': const [],
    });
    final second = Salon.fromJson({
      'id': 2,
      'name': 'The Royal Barber',
      'lat': 0,
      'lon': 0,
      'open_min': 0,
      'close_min': 1440,
      'services': const [],
    });
    await _pumpNarrow(
      tester,
      Column(
        children: [
          SizedBox(width: 250, height: 120, child: SalonPhoto(salon: first)),
          SizedBox(width: 250, height: 120, child: SalonPhoto(salon: second)),
        ],
      ),
    );
    final photos = tester
        .widgetList<Image>(find.byType(Image))
        .map((image) => (image.image as AssetImage).assetName)
        .toList();
    expect(photos, hasLength(2));
    expect(photos[0], isNot(photos[1]));
    for (final photo in photos) {
      final data = await rootBundle.load(photo);
      expect(data.lengthInBytes, greaterThan(0));
    }
  });

  testWidgets('falls back to initials when the logo cannot load', (
    tester,
  ) async {
    await _pumpNarrow(
      tester,
      const Column(
        children: [
          BrandMonogram(name: 'Glow & Grace Parlour', logoAsset: _missing),
          BrandMonogram(name: 'Trimz', logoAsset: _missing),
          BrandMonogram(name: '  ', logoAsset: _missing),
        ],
      ),
    );
    // Let the asset loads fail and the fallbacks build.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('GG'), findsOneWidget);
    expect(find.text('T'), findsOneWidget);
    expect(find.text('✂'), findsOneWidget);
  });

  testWidgets('a salon card with a long name fits a small phone', (
    tester,
  ) async {
    final salon = Salon.fromJson({
      'id': 1,
      'name': 'The Very Long Named Luxury Unisex Salon and Bridal Parlour',
      'type': 'Unisex salon & bridal studio',
      'address': '12 A Very Long Market Road, Near The Big Clock Tower',
      'lat': 0,
      'lon': 0,
      'open_min': 0,
      'close_min': 1440,
      'reviews': 120,
      'rating': 4.8,
      'wait_minutes': 35,
      'services': [
        {'id': 1, 'salon_id': 1, 'name': 'Cut', 'price': 300, 'minutes': 30},
      ],
      'chairs': [
        {'id': 1, 'salon_id': 1, 'name': 'Chair 1', 'status': 'free'},
        {'id': 2, 'salon_id': 1, 'name': 'Chair 2', 'status': 'busy'},
      ],
    });
    await _pumpNarrow(
      tester,
      SalonCard(salon: salon, now: now, taken: const {}, onTap: () {}),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('~35 min wait'), findsOneWidget);
  });

  testWidgets('the queue token ticket fits a small phone', (tester) async {
    final token = QueueToken.fromJson({
      'id': 't1',
      'number': 128,
      'status': 'waiting',
      'salon_id': 1,
      'salon_name': 'A Salon With A Rather Long Name Indeed',
      'customer_name': 'Asha',
      'walk_in': false,
      'services': const [],
      'minutes': 30,
      'ahead': 12,
      'estimated_start': now
          .add(const Duration(minutes: 95))
          .toUtc()
          .toIso8601String(),
    });
    await _pumpNarrow(
      tester,
      MyTokenCard(token: token, now: now, showSalon: true, onCancel: () {}),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('#128'), findsOneWidget);
    expect(find.text('12 people ahead of you'), findsOneWidget);
  });

  testWidgets('stat tiles fit two across on a small phone', (tester) async {
    await _pumpNarrow(
      tester,
      const Row(
        children: [
          Expanded(
            child: StatTile(
              value: '12',
              label: 'booked today',
              icon: Icons.event_available_rounded,
              color: AppColors.gold,
              note: '3 cancelled',
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: StatTile(
              value: '0',
              label: 'on break',
              icon: Icons.coffee_rounded,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
