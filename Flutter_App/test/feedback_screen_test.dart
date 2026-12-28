import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/feedback_entry.dart';
import 'package:smart_waste_to_wealth/features/feedback/feedback_screen.dart';

class _FakeAuth extends AuthController {
  final AuthState _state;
  _FakeAuth(this._state);
  @override
  AuthState build() => _state;
}

void main() {
  test('FeedbackEntry parses, sorts newest-first, summarizes and escapes CSV', () {
    final list = FeedbackEntry.listFromRtdb({
      'fb1766900000001-aa11bb': {
        'name': 'Riya Sharma',
        'role': 'STUDENT',
        'rating': 4,
        'message': 'Cool OLED eyes!',
        'createdAt': 1766900000001,
      },
      'fb1766900000002-cc22dd': {
        'name': '=cmd|calc',
        'role': 'JUDGE',
        'rating': 5,
        'message': 'Well built safety interlocks.',
        'createdAt': 1766900000002,
      },
    });
    expect(list.length, 2);
    expect(list.first.role, 'JUDGE');
    final sum = FeedbackSummary.fromEntries(list);
    expect(sum.total, 2);
    expect(sum.judges, 1);
    expect(sum.students, 1);
    expect(sum.averageRating, 4.5);

    final csv = FeedbackEntry.toCsv(list);
    expect(csv, contains("\"'=cmd|calc\""));
    expect(csv, contains('"Judge"'));
    expect(csv, contains('"Riya Sharma"'));
  });

  testWidgets('FeedbackScreen renders QR, filters by role, and gates delete to admin', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final entries = [
      const FeedbackEntry(
        id: 'fb1766900000002-cc22dd',
        name: 'Dr. Mehta',
        role: 'JUDGE',
        rating: 5,
        message: 'Strong exhibition project.',
        createdAtMs: 1766900000002,
      ),
      const FeedbackEntry(
        id: 'fb1766900000001-aa11bb',
        name: 'Kabir Das',
        role: 'STUDENT',
        rating: 4,
        message: 'Loved the live preview.',
        createdAtMs: 1766900000001,
      ),
    ];

    final adminAuth = AuthState(
      isInitialized: true,
      session: AuthSession(
        uid: 'uid-admin',
        email: 'admin@example.com',
        idToken: 'tok',
        refreshToken: 'rt',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        role: UserRole.admin,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(() => _FakeAuth(adminAuth)),
          feedbackListProvider.overrideWith((_) async => entries),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: FeedbackScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(QrImageView), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Dr. Mehta'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Dr. Mehta'), findsOneWidget);
    expect(find.text('Kabir Das'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNWidgets(2));
    expect(tester.takeException(), isNull);

    // Filter to Judge only
    final judgeChip = find.widgetWithText(ChoiceChip, 'Judge');
    await tester.ensureVisible(judgeChip);
    await tester.tap(judgeChip);
    await tester.pumpAndSettle();
    expect(find.text('Dr. Mehta'), findsOneWidget);
    expect(find.text('Kabir Das'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
