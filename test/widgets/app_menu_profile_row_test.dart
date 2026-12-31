import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/widgets/app_menu_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FixedUser extends AppUserNotifier {
  @override
  AsyncValue<AppUser?> build() => AsyncValue.data(
    AppUser(uid: 'u1', displayName: 'Dana', createdAt: DateTime(2026)),
  );
}

void main() {
  testWidgets('menu opened without a ref still shows the user name', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appUserProvider.overrideWith(_FixedUser.new)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppMenuSheet(
                context,
                title: 'Recorder',
                items: const [],
                showProfileRow: true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Dana'), findsOneWidget);
  });

  testWidgets('a divider sets the destructive item apart', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppMenuSheet(
              context,
              title: 'Song',
              items: const [
                AppMenuItem(icon: Icons.tune, label: 'Tuner'),
                AppMenuItem(
                  icon: Icons.delete_outline,
                  label: 'Delete',
                  destructive: true,
                ),
              ],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // One under the title, one before Delete.
    final dividers = find.byType(Divider);
    expect(dividers, findsNWidgets(2));
    final y = tester.getCenter(dividers.last).dy;
    expect(y, greaterThan(tester.getCenter(find.text('Tuner')).dy));
    expect(y, lessThan(tester.getCenter(find.text('Delete')).dy));
  });

  testWidgets('a switch in a menu row says what it switches', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showAppMenuSheet(
              context,
              title: 'Metronome',
              items: [
                AppMenuItem(
                  icon: Icons.vibration,
                  label: 'Haptics',
                  onTap: () {},
                  trailing: Switch(value: true, onChanged: (_) {}),
                ),
              ],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byType(Switch)),
      isSemantics(label: 'Haptics', hasToggledState: true, isToggled: true),
    );
  });
}
