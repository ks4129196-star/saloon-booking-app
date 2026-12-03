import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_first_app/auth/auth_screen.dart';
import 'package:flutter_first_app/core/realtime.dart';
import 'package:flutter_first_app/main.dart';

void main() {
  // No server in widget tests, so no live-updates connection.
  setUpAll(() => Realtime.enabled = false);

  testWidgets('log in uses an email code by default, password on request', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AuthScreen()));
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();

    expect(find.text('EMAIL ADDRESS'), findsOneWidget);
    expect(find.text('PASSWORD'), findsNothing);
    expect(find.text('Send code'), findsOneWidget);

    await tester.tap(find.text('Mobile'));
    await tester.pumpAndSettle();
    expect(find.text('MOBILE NUMBER'), findsOneWidget);
    expect(find.text('PASSWORD'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    await tester.ensureVisible(find.text('Use email instead'));
    expect(find.text('Use email instead'), findsOneWidget);

    await tester.tap(find.text('Use email instead'));
    await tester.pumpAndSettle();
    expect(find.text('EMAIL ADDRESS'), findsOneWidget);
    expect(find.text('Send code'), findsOneWidget);

    await tester.ensureVisible(find.text('Use password instead'));
    await tester.tap(find.text('Use password instead'));
    await tester.pumpAndSettle();

    expect(find.text('PASSWORD'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(find.text('Email me a code instead'), findsOneWidget);
  });

  testWidgets('sign-up offers customer or shopkeeper accounts', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AuthScreen()));

    expect(find.text('I AM A'), findsOneWidget);
    expect(find.text('MOBILE NUMBER'), findsOneWidget);
    expect(find.text('Customer'), findsOneWidget);
    expect(find.text('Shopkeeper'), findsOneWidget);
    // Customer is the default.
    expect(find.text('Create shopkeeper account'), findsNothing);

    await tester.tap(find.text('Shopkeeper'));
    await tester.pumpAndSettle();
    expect(find.text('Create shopkeeper account'), findsOneWidget);
    expect(find.text('YOUR NAME (OWNER)'), findsOneWidget);

    // A shopkeeper must give a name.
    await tester.ensureVisible(find.text('Create shopkeeper account'));
    await tester.tap(find.text('Create shopkeeper account'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter your name so customers know who runs the salon.'),
      findsOneWidget,
    );

    // Logging in has no account type.
    await tester.ensureVisible(find.text('Log in'));
    await tester.tap(find.text('Log in'));
    await tester.pumpAndSettle();
    expect(find.text('I AM A'), findsNothing);
  });

  testWidgets('starts directly on the salon browser without a login page', (
    WidgetTester tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({}); // nothing saved
    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.text('Home'), findsOneWidget); // bottom navigation
    expect(find.text('Create account'), findsNothing);
    expect(find.text('Log in'), findsNothing);
  });
}
