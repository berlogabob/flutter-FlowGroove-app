import 'dart:async';
import 'dart:io';

import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// Comes with image_picker.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../design_render/fixtures.dart';
import '../helpers/fake_firestore.dart';
import '../helpers/mocks.mocks.dart';
import '../helpers/routed_test_harness.dart';

class _HangingHttpClient extends Fake implements HttpClient {
  @override
  set autoUncompress(bool value) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      Completer<HttpClientRequest>().future;
}

/// As on a Mac, where nothing takes the photo.
class _NoCamera extends CameraDelegatingImagePickerPlatform {}

Future<void> _openSheet(
  WidgetTester tester, {
  Map<String, dynamic>? userDoc,
}) async {
  // The upload's photo URL never answers: no image error, a plain avatar.
  debugNetworkImageHttpClientProvider = _HangingHttpClient.new;
  addTearDown(() => debugNetworkImageHttpClientProvider = null);
  await pumpRoutedTestApp(
    tester,
    initialLocation: '/main/profile',
    overrides: [
      ...renderOverrides(
        key: userDoc == null ? 'profile_currently_using' : 'profile',
      ),
      if (userDoc != null)
        userDocProvider.overrideWith((ref) => Stream.value(userDoc)),
    ],
    productionRoutes: true,
  );
  await tester.pumpAndSettle();
  await tester.tap(
    find
        .ancestor(
          of: find.byType(CircleAvatar).first,
          matching: find.byType(GestureDetector),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Widget? _trailing(WidgetTester tester, String title) =>
    tester.widget<ListTile>(find.widgetWithText(ListTile, title)).trailing;

void main() {
  testWidgets('Edit name is a full touch target', (tester) async {
    await pumpRoutedTestApp(
      tester,
      initialLocation: '/main/profile',
      overrides: renderOverrides(key: 'profile'),
      productionRoutes: true,
    );
    await tester.pumpAndSettle();
    final button = find.ancestor(
      of: find.byTooltip('Edit name'),
      matching: find.byType(IconButton),
    );
    final size = tester.getSize(button);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('photo sheet: in-use mark is trailing green text', (
    tester,
  ) async {
    await _openSheet(tester);

    for (final t in [
      'Use Telegram Photo',
      'Import photo from Telegram',
      'Use Google Photo',
      'Take Photo',
      'Choose from Gallery',
      'Remove Photo',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    // Uploaded photo: both upload tiles carry the mark, others do not.
    for (final t in ['Take Photo', 'Choose from Gallery']) {
      final mark = _trailing(tester, t)! as Text;
      expect(mark.data, '✓ Currently using');
      expect(mark.style!.color, MonoPulseColors.successGreen);
    }
    expect(_trailing(tester, 'Use Telegram Photo'), isNull);
    expect(_trailing(tester, 'Use Google Photo'), isNull);
    expect(_trailing(tester, 'Remove Photo'), isNull);
    // Neutral icons: no blue Telegram, no red Remove.
    for (final tile in tester.widgetList<ListTile>(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(ListTile),
      ),
    )) {
      expect((tile.leading! as Icon).color, isNull);
    }
  });

  testWidgets('photo sheet: unlinked Telegram offers linking', (tester) async {
    await _openSheet(tester, userDoc: {'photoSource': 'upload'});

    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Link Telegram'),
      ),
      findsOneWidget,
    );
    expect(find.text('Import photo from Telegram'), findsOneWidget);
    expect(find.text('Remove Photo'), findsNothing);
    expect(find.text('✓ Currently using'), findsNothing);
  });

  testWidgets('photo sheet: no camera, no Take Photo', (tester) async {
    await _openSheet(tester);
    expect(find.text('Take Photo'), findsOneWidget);
    Navigator.of(tester.element(find.text('Take Photo'))).pop();
    await tester.pumpAndSettle();

    final before = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _NoCamera();
    addTearDown(() => ImagePickerPlatform.instance = before);
    await _openSheet(tester);
    expect(find.text('Take Photo'), findsNothing);
    expect(find.text('Choose from Gallery'), findsOneWidget);
  });

  testWidgets('photo sheet: a tile closes the sheet', (tester) async {
    await _openSheet(tester);

    await tester.tap(find.text('Remove Photo'));
    await tester.pumpAndSettle();

    expect(find.text('Choose from Gallery'), findsNothing);
  });

  testWidgets('a photo that cannot be removed says so and offers a retry', (
    tester,
  ) async {
    await _openSheet(tester); // No Firebase here: the removal fails.
    await tester.tap(find.text('Remove Photo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not remove the photo.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not remove the photo.'), findsOneWidget);
  });

  testWidgets('the avatar is a named button for a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpRoutedTestApp(
      tester,
      initialLocation: '/main/profile',
      overrides: renderOverrides(key: 'profile'),
      productionRoutes: true,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Change profile photo')),
      isSemantics(isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('a picture left on the phone is not shown as this user', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('profile');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/profile_photo.jpg').writeAsBytesSync([1, 2, 3]);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => dir.path,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.runAsync(() async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/profile',
        overrides: renderOverrides(key: 'profile'),
        productionRoutes: true,
      );
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await tester.pump();
    });
    expect(
      tester
          .widget<CircleAvatar>(find.byType(CircleAvatar).first)
          .backgroundImage,
      isNull,
    );
  });

  testWidgets('a name changed offline says where it is', (tester) async {
    final user = MockUser();
    when(user.uid).thenReturn('test-user-id');
    final auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);
    final firestore = FakeFirestore()..offline = true;
    await pumpRoutedTestApp(
      tester,
      initialLocation: '/main/profile',
      overrides: [
        for (final o in renderOverrides(key: 'profile'))
          if (!{
            firebaseAuthProvider,
            firebaseFirestoreProvider,
          }.contains((o as dynamic).origin))
            o,
        firebaseAuthProvider.overrideWithValue(auth),
        firebaseFirestoreProvider.overrideWithValue(firestore),
      ],
      productionRoutes: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit name'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'Riley Two');
    await tester.tap(find.byTooltip('Save name'));
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(firestore.docs['users/test-user-id'], {'displayName': 'Riley Two'});
    expect(
      find.text(
        'Your name is saved on this phone. It will sync when you are online.',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 30));
  });
}
