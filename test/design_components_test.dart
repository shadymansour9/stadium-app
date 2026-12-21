// Night Match components (lib/widgets/design): states, RTL, both themes.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:stadium_app/screens/design_preview_screen.dart';
import 'package:stadium_app/services/lang.dart';
import 'package:stadium_app/widgets/design/design.dart';

Widget app(Widget child, {bool light = false, TextDirection dir = TextDirection.rtl}) => MaterialApp(
  theme: light ? AppTheme.light() : AppTheme.dark(),
  home: Directionality(textDirection: dir, child: Scaffold(body: Center(child: child))),
);

void main() {
  group('buttons', () {
    testWidgets('PrimaryButton taps, is 52 high and accent', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(PrimaryButton(label: 'מגיע', onPressed: () => taps++)));
      await tester.tap(find.text('מגיע'));
      expect(taps, 1);
      expect(tester.getSize(find.byType(FilledButton)).height, AppSize.button);
      final btn = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(btn.style!.backgroundColor!.resolve({}), AppColors.dark.accent);
    });

    testWidgets('PrimaryButton loading: spinner, same size, no taps', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(PrimaryButton(label: 'Book', loading: true, onPressed: () => taps++)));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Book'), findsNothing);
      expect(tester.getSize(find.byType(FilledButton)).height, AppSize.button);
      await tester.tap(find.byType(FilledButton));
      expect(taps, 0);
      final btn = tester.widget<FilledButton>(find.byType(FilledButton));
      // Still the accent fill while loading, not the disabled look.
      expect(btn.style!.backgroundColor!.resolve({WidgetState.disabled}), AppColors.dark.accent);
    });

    testWidgets('PrimaryButton disabled: surfaceRaised + textDisabled', (tester) async {
      await tester.pumpWidget(app(const PrimaryButton(label: 'Book', onPressed: null)));
      final btn = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(btn.onPressed, isNull);
      expect(btn.style!.backgroundColor!.resolve({WidgetState.disabled}), AppColors.dark.surfaceRaised);
      expect(btn.style!.foregroundColor!.resolve({WidgetState.disabled}), AppColors.dark.textDisabled);
    });

    testWidgets('Secondary, Danger and Ghost colours', (tester) async {
      await tester.pumpWidget(app(Column(mainAxisSize: MainAxisSize.min, children: [
        SecondaryButton(label: 'no', onPressed: () {}),
        DangerButton(label: 'cancel', onPressed: () {}),
        GhostButton(label: 'all', onPressed: () {}),
      ]), light: true));
      Color colorOf(String s) => tester.widget<Text>(find.text(s)).style!.color!;
      expect(colorOf('no'), AppColors.light.textPrimary);
      expect(colorOf('cancel'), AppColors.light.danger);
      expect(colorOf('all'), AppColors.light.accentText);
    });
  });

  group('StadiumCard', () {
    testWidgets('border, no shadow, taps', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(StadiumCard(onTap: () => taps++, child: const Text('card'))));
      await tester.tap(find.text('card'));
      expect(taps, 1);
      final box = tester.widget<AnimatedContainer>(find.byType(AnimatedContainer)).decoration! as BoxDecoration;
      expect(box.boxShadow, isNull);
      expect((box.border! as Border).top.color, AppColors.dark.border);
      expect(box.borderRadius, BorderRadius.circular(AppRadius.md));
    });
  });

  group('SlotPill', () {
    BoxDecoration deco(WidgetTester t) =>
        t.widget<AnimatedContainer>(find.byType(AnimatedContainer)).decoration! as BoxDecoration;

    testWidgets('free: surface, accent dot', (tester) async {
      await tester.pumpWidget(app(SizedBox(width: 120, child: SlotPill(time: '20:00', state: SlotState.free, onTap: () {}))));
      expect(deco(tester).color, AppColors.dark.surface);
      expect(tester.getSize(find.byType(AnimatedContainer)).height, AppSize.slot);
    });

    testWidgets('selected: accent fill, onAccent text', (tester) async {
      await tester.pumpWidget(app(SizedBox(width: 120, child: SlotPill(time: '20:00', state: SlotState.selected, onTap: () {}))));
      expect(deco(tester).color, AppColors.dark.accent);
      expect(tester.widget<Text>(find.text('20:00')).style!.color, AppColors.dark.onAccent);
    });

    testWidgets('booked: bg fill, disabled text, no line-through', (tester) async {
      await tester.pumpWidget(app(const SizedBox(width: 120, child: SlotPill(time: '17:00', state: SlotState.booked))));
      expect(deco(tester).color, AppColors.dark.bg);
      final style = tester.widget<Text>(find.text('17:00')).style!;
      expect(style.color, AppColors.dark.textDisabled);
      expect(style.decoration, isNot(TextDecoration.lineThrough));
    });

    testWidgets('mine: 1.5 accent border and "Yours" through tr()', (tester) async {
      addTearDown(() => isHebrew = true);
      await tester.pumpWidget(app(const SizedBox(width: 160, child: SlotPill(time: '21:30', state: SlotState.mine))));
      expect(find.text('שלך'), findsOneWidget);
      expect((deco(tester).border! as Border).top.width, 1.5);
      isHebrew = false;
      await tester.pumpWidget(app(const SizedBox(width: 161, child: SlotPill(time: '21:30', state: SlotState.mine)), dir: TextDirection.ltr));
      expect(find.text('Yours'), findsOneWidget);
    });

    testWidgets('free dot: lime in dark, dark green in light', (tester) async {
      Color dot() => (tester.widgetList<Container>(find.descendant(of: find.byType(SlotPill), matching: find.byType(Container)))
          .map((c) => c.decoration).whereType<BoxDecoration>().firstWhere((d) => d.shape == BoxShape.circle)).color!;
      await tester.pumpWidget(app(const SizedBox(width: 120, child: SlotPill(time: '20:00', state: SlotState.free))));
      expect(dot(), AppColors.dark.accent);
      await tester.pumpWidget(app(const SizedBox(width: 120, child: SlotPill(time: '20:00', state: SlotState.free)), light: true));
      await tester.pumpAndSettle();
      expect(dot(), AppColors.light.accentText);
      expect((deco(tester).border! as Border).top.color, AppColors.light.border);
    });

    testWidgets('a tap scales down and back', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(SizedBox(width: 120, child: SlotPill(time: '20:00', state: SlotState.free, onTap: () => taps++))));
      final gesture = await tester.startGesture(tester.getCenter(find.text('20:00')));
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 0.97);
      await gesture.up();
      await tester.pump();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      expect(taps, 1);
    });
  });

  group('chips, badges, avatars', () {
    testWidgets('AppChip selected = accentSoft + accent text', (tester) async {
      await tester.pumpWidget(app(Row(mainAxisSize: MainAxisSize.min, children: [
        AppChip(label: 'כדורגל', selected: true, onTap: () {}),
        AppChip(label: 'טניס', onTap: () {}),
      ])));
      expect(tester.widget<Text>(find.text('כדורגל')).style!.color, AppColors.dark.accentText);
      expect(tester.widget<Text>(find.text('טניס')).style!.color, AppColors.dark.textPrimary);
      final selected = tester.widgetList<AnimatedContainer>(find.byType(AnimatedContainer)).first.decoration! as BoxDecoration;
      expect(selected.color, AppColors.dark.accentSoft);
      expect(tester.getSize(find.byType(AnimatedContainer).first).height, AppSize.chip);
    });

    testWidgets('AppChips in a Wrap share one line', (tester) async {
      await tester.pumpWidget(app(SizedBox(width: 390, child: Wrap(children: [
        for (final s in ['כדורגל', 'פאדל', 'טניס']) AppChip(label: s, onTap: () {}),
      ]))));
      final ys = {for (final s in ['כדורגל', 'פאדל', 'טניס']) tester.getCenter(find.text(s)).dy};
      expect(ys.length, 1);
      expect(tester.getSize(find.byType(AppChip).first).width, lessThan(150));
    });

    testWidgets('StatusBadge: status colour at 14%', (tester) async {
      await tester.pumpWidget(app(const StatusBadge(label: 'ממתין לאישור שלך', tone: StatusTone.warning)));
      final box = tester.widget<Container>(find.byType(Container).first).decoration! as BoxDecoration;
      expect(box.color, AppColors.dark.warning.withValues(alpha: 0.14));
      expect(tester.widget<Text>(find.text('ממתין לאישור שלך')).style!.color, AppColors.dark.warning);
    });

    testWidgets('avatar initial, team colour text, stack +N', (tester) async {
      expect(initialOf(' מוחמד'), 'מ');
      expect(initialOf('dana'), 'D');
      expect(initialOf(''), '?');
      await tester.pumpWidget(app(Column(mainAxisSize: MainAxisSize.min, children: const [
        AppAvatar(name: 'יוסי', color: TeamColors.a),
        AvatarStack(names: ['a', 'b', 'c', 'd', 'e'], max: 3),
      ])));
      expect(tester.widget<Text>(find.text('י')).style!.color, TeamColors.onTeam);
      expect(find.text('+2'), findsOneWidget);
    });
  });

  group('fields, headers, nav, empty', () {
    testWidgets('AppTextField: label above, error below in danger', (tester) async {
      await tester.pumpWidget(app(const SizedBox(width: 300, child: AppTextField(label: 'טלפון', errorText: 'מספר לא תקין'))));
      expect(tester.getTopLeft(find.text('טלפון')).dy, lessThan(tester.getTopLeft(find.byType(TextFormField)).dy));
      expect(find.text('מספר לא תקין'), findsOneWidget);
      expect(tester.getSize(find.byType(TextFormField)).height, greaterThanOrEqualTo(AppSize.field));
    });

    testWidgets('SectionHeader action and AppBottomNav selection', (tester) async {
      var action = 0;
      var tab = -1;
      await tester.pumpWidget(app(Column(mainAxisSize: MainAxisSize.min, children: [
        SectionHeader(title: 'מגרשים קרובים', actionLabel: 'הכל', onAction: () => action++),
        AppBottomNav(current: 0, onSelect: (i) => tab = i, items: const [
          AppNavItem(0, 'tab_home', Icons.home_outlined, 'בית'),
          AppNavItem(1, 'tab_profile', Icons.person_outline, 'פרופיל'),
        ]),
      ])));
      await tester.tap(find.text('הכל'));
      await tester.tap(find.text('פרופיל'));
      expect(action, 1);
      expect(tab, 1);
      expect(tester.widget<Text>(find.text('בית')).style!.color, AppColors.dark.accentText);
      expect(tester.widget<Text>(find.text('פרופיל')).style!.color, AppColors.dark.textSecondary);
    });

    testWidgets('StatTile: the number and what it counts; a colour only when it needs attention', (tester) async {
      await tester.pumpWidget(app(const Column(children: [
        StatTile(value: '42', label: 'הזמנות'),
        StatTile(value: '₪145', label: 'חוב פתוח', tone: StatusTone.danger),
      ])));
      expect(find.text('הזמנות'), findsOneWidget);
      expect(tester.widget<Text>(find.text('42')).style!.color, AppColors.dark.textPrimary);
      expect(tester.widget<Text>(find.text('₪145')).style!.color, AppColors.dark.danger);
    });

    testWidgets('EmptyState shows icon, texts and action', (tester) async {
      var taps = 0;
      await tester.pumpWidget(app(EmptyState(icon: Icons.event_busy_outlined, title: 'אין הזמנות',
        subtitle: 'עוד לא הזמנת', actionLabel: 'מצא מגרש', onAction: () => taps++)));
      expect(find.byIcon(Icons.event_busy_outlined), findsOneWidget);
      await tester.tap(find.text('מצא מגרש'));
      expect(taps, 1);
    });

    testWidgets('AppTopBar inner screen: round back at the start (right in RTL), title centered', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const Scaffold(body: SizedBox())));
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(MaterialPageRoute<void>(builder: (_) => const Directionality(textDirection: TextDirection.rtl,
        child: Scaffold(appBar: AppTopBar(title: 'הזמנת מגרש')))));
      await tester.pumpAndSettle();
      final back = tester.getCenter(find.byType(CircleIconButton));
      final title = tester.getCenter(find.text('הזמנת מגרש'));
      expect(back.dx, greaterThan(title.dx));
      expect(title.dx, closeTo(195, 1));
    });

    for (final width in [390.0, 1440.0, 1920.0, 2560.0]) {
      testWidgets('AppTopBar main tab: the whole title shows at $width, on the content column', (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: Directionality(textDirection: TextDirection.rtl,
          child: Scaffold(
            appBar: AppTopBar(title: 'ההזמנות שלי', actions: [
              CircleIconButton(icon: Icons.menu_rounded, tooltip: 'x', onPressed: () {}),
              CircleIconButton(icon: Icons.notifications_none_rounded, tooltip: 'y', onPressed: () {}),
            ]),
            body: const PageList(children: [SizedBox(key: ValueKey('content'), height: 40)])))));
        final title = tester.getRect(find.text('ההזמנות שלי'));
        final natural = tester.renderObject<RenderBox>(find.text('ההזמנות שלי')).getMaxIntrinsicWidth(double.infinity);
        expect(title.width, moreOrLessEquals(natural, epsilon: 1));
        expect(title.right, moreOrLessEquals(tester.getRect(find.byKey(const ValueKey('content'))).right, epsilon: 1));
      });
    }

    testWidgets('AppTopBar main tab: no back, title at the start', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: AppTheme.dark(), home: const Directionality(textDirection: TextDirection.rtl,
        child: Scaffold(appBar: AppTopBar(title: 'ההזמנות שלי')))));
      expect(find.byType(CircleIconButton), findsNothing);
      expect(tester.getTopRight(find.text('ההזמנות שלי')).dx, closeTo(390 - AppSpace.screen, 1));
    });
  });

  group('design preview', () {
    for (final light in [false, true]) {
      testWidgets('builds on a phone without overflow (${light ? 'light' : 'dark'})', (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(app(const DesignPreviewScreen(), light: light));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.drag(find.byType(ListView), const Offset(0, -3000));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });
    }
  });
}
