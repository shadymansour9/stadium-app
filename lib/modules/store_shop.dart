import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'license.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../school/school_payments.dart';
import 'store_admin.dart';
import 'venue_modules.dart';
import '../school/school_admin.dart';

// ==================== STORE: players ====================
// A venue's store page (products with sizes), a cart, the order (asked for
// here, placed by the server with prices and stock), and "My orders".

/// The venue sells in the app: the store module is live.
bool storeOpenAt(Map<String, dynamic>? venue) => venueModule(venue, kModStore) == ModuleAccess.full;

bool anyStoreOpen() => venues.any(storeOpenAt);

/// "🛍️ The store" banner on a venue's booking page.
Widget storeBanner(BuildContext context, Map<String, dynamic> venue) => Padding(
  padding: const EdgeInsets.only(bottom: spaceMd),
  child: Semantics(identifier: 'store_banner', button: true, container: true, child: Material(
    color: accentAmber.withValues(alpha: 0.08),
    borderRadius: BorderRadius.circular(radiusLg),
    child: InkWell(
      borderRadius: BorderRadius.circular(radiusLg),
      onTap: () => navigateTo(context, StoreScreen(venueId: venue['id'] as String)),
      child: Container(
        padding: const EdgeInsets.all(spaceSm),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: accentAmber.withValues(alpha: 0.4))),
        child: Row(children: [
          Icon(Icons.storefront_rounded, color: accentAmber, size: 28),
          const SizedBox(width: spaceSm),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('החנות של ${venue['name'] ?? ''}', "${venue['name'] ?? ''}'s store"),
              style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
            Text(tr('חולצות, גופיות ועוד. מזמינים כאן, אוספים במגרש', 'Shirts, tank tops and more. Order here, pick up at the venue'),
              style: TextStyle(color: textSecondary, fontSize: 12)),
          ])),
          Icon(isHebrew ? Icons.chevron_left : Icons.chevron_right, color: textSecondary),
        ]),
      ),
    ),
  )),
);

class _CartLine {
  final String productId, name, size, photoUrl;
  final num price;
  int qty;
  _CartLine({required this.productId, required this.name, required this.size, required this.photoUrl, required this.price}) : qty = 1;
}

class StoreScreen extends StatefulWidget {
  final String venueId;
  const StoreScreen({super.key, required this.venueId});
  @override State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _products;
  final List<_CartLine> _cart = [];
  String? _category;

  @override
  void initState() {
    super.initState();
    _products = schoolDb.collection('store_products').where('venueId', isEqualTo: widget.venueId).where('active', isEqualTo: true).snapshots();
  }

  int get _count => _cart.fold(0, (n, l) => n + l.qty);
  num get _total => _cart.fold<num>(0, (n, l) => n + l.price * l.qty);

  bool _available(Map<String, dynamic> p, String size) {
    if (p['trackStock'] != true) return true;
    final key = size.isEmpty ? '_' : size;
    final inCart = _cart.where((l) => l.productId == p['id'] && l.size == size).fold<int>(0, (n, l) => n + l.qty);
    return (((p['stock'] as Map?) ?? const {})[key] as num? ?? 0) > inCart;
  }

  void _add(Map<String, dynamic> p, String size) {
    setState(() {
      final existing = _cart.where((l) => l.productId == p['id'] && l.size == size);
      if (existing.isNotEmpty) {
        existing.first.qty++;
      } else {
        _cart.add(_CartLine(productId: p['id'] as String, name: (p['name'] as String?) ?? '', size: size,
          photoUrl: (p['photoUrl'] as String?) ?? '', price: (p['price'] as num?) ?? 0));
      }
    });
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('נוסף לסל', 'Added to cart')), backgroundColor: accentGreen, duration: const Duration(seconds: 1)));
  }

  Future<void> _openProduct(Map<String, dynamic> p) async {
    final sizes = ((p['sizes'] as List?) ?? const []).cast<String>();
    String? picked = sizes.isEmpty ? '' : null;
    await showModalBottomSheet(
      context: context,
      backgroundColor: cardColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => SafeArea(child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(spaceMd), children: [
        if (((p['photoUrl'] as String?) ?? '').isNotEmpty)
          ClipRRect(borderRadius: BorderRadius.circular(radiusLg), child: AspectRatio(aspectRatio: 1.3, child: courtPhoto(p['photoUrl'] as String))),
        const SizedBox(height: spaceSm),
        Row(children: [
          Expanded(child: Text((p['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900))),
          Text('₪${((p['price'] as num?) ?? 0).round()}', style: TextStyle(color: accentGreen, fontSize: 20, fontWeight: FontWeight.w900)),
        ]),
        if (((p['description'] as String?) ?? '').isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(p['description'] as String, style: TextStyle(color: textSecondary, height: 1.4)),
        ],
        if (sizes.isNotEmpty) ...[
          const SizedBox(height: spaceMd),
          choiceLabel(tr('מידה', 'Size')),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in sizes)
              Builder(builder: (_) {
                final ok = _available(p, s);
                return Semantics(identifier: 'store_size_$s', button: true, selected: picked == s, container: true, child: ChoiceChip(
                  selected: picked == s,
                  onSelected: ok ? (_) => setS(() => picked = s) : null,
                  label: Text(ok ? s : '$s · ${tr('אזל', 'sold out')}'),
                  showCheckmark: false,
                  selectedColor: accentGreen,
                  backgroundColor: cardColor,
                  disabledColor: bgSecondary,
                  labelStyle: TextStyle(color: picked == s ? onAccent : ok ? textPrimary : textTertiary, fontWeight: FontWeight.w800),
                  side: BorderSide(color: picked == s ? accentGreen : borderColor),
                ));
              }),
          ]),
        ],
        const SizedBox(height: spaceLg),
        appPrimaryButton(
          label: sizes.isEmpty && !_available(p, '') ? tr('אזל מהמלאי', 'Sold out') : picked == null ? tr('בחר מידה', 'Pick a size') : tr('הוסף לסל', 'Add to cart'),
          icon: Icons.add_shopping_cart_rounded,
          identifier: 'store_add_to_cart',
          onPressed: picked == null || !_available(p, picked!) ? null : () {
            _add(p, picked!);
            Navigator.pop(ctx);
          },
        ),
      ]))),
    );
  }

  Future<void> _checkout() async {
    if (!await requireAccount(context) || !mounted) return;
    final result = await navigateTo<bool>(context, _StoreCheckoutScreen(venueId: widget.venueId, cart: _cart));
    if (result == true && mounted) setState(() => _cart.clear());
  }

  @override
  Widget build(BuildContext context) {
    final venue = venueById(widget.venueId);
    final open = storeOpenAt(venue);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('החנות', 'STORE')),
      bottomNavigationBar: _cart.isEmpty ? null : SafeArea(child: Padding(
        padding: const EdgeInsets.all(spaceSm),
        child: appPrimaryButton(
          label: tr('לסל · $_count פריטים · ₪${_total.round()}', 'Cart · $_count items · ₪${_total.round()}'),
          icon: Icons.shopping_bag_rounded,
          identifier: 'store_cart_open',
          onPressed: _checkout,
        ),
      )),
      body: !open
          ? appEmptyState(icon: Icons.storefront_outlined, title: tr('החנות סגורה כרגע', 'The store is closed right now'))
          : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _products,
              builder: (context, snap) {
                if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
                if (!snap.hasData) return appLoading();
                final all = snap.data!.docs.map((d) => {...d.data(), 'id': d.id}).toList()
                  ..sort((a, b) => ((a['name'] as String?) ?? '').compareTo((b['name'] as String?) ?? ''));
                if (all.isEmpty) return appEmptyState(icon: Icons.checkroom_rounded, title: tr('עוד אין מוצרים בחנות', 'No products yet'));
                final cats = kStoreCategories.where((c) => all.any((p) => p['category'] == c)).toList();
                final shown = _category == null ? all : all.where((p) => p['category'] == _category).toList();
                return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000), child: ListView(
                  padding: const EdgeInsets.all(spaceMd),
                  children: [
                    Text((venue?['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
                    Text(tr('מזמינים כאן, משלמים ואוספים במגרש', 'Order here, pay and pick up at the venue'), style: TextStyle(color: textSecondary)),
                    if (cats.length > 1) ...[
                      const SizedBox(height: spaceSm),
                      Wrap(spacing: 8, children: [
                        for (final c in [null, ...cats])
                          ChoiceChip(
                            selected: _category == c,
                            onSelected: (_) => setState(() => _category = c),
                            label: Text(c == null ? tr('הכל', 'All') : storeCategoryLabel(c)),
                            showCheckmark: false,
                            selectedColor: accentGreen,
                            backgroundColor: cardColor,
                            labelStyle: TextStyle(color: _category == c ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                            side: BorderSide(color: _category == c ? accentGreen : borderColor),
                          ),
                      ]),
                    ],
                    const SizedBox(height: spaceMd),
                    GridView.count(
                      crossAxisCount: MediaQuery.of(context).size.width > 700 ? 4 : 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: spaceSm,
                      crossAxisSpacing: spaceSm,
                      childAspectRatio: 0.72,
                      children: [
                        for (final p in shown)
                          Semantics(identifier: 'store_item_${p['id']}', button: true, container: true, child: Material(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(radiusLg),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openProduct(p),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                Expanded(child: ((p['photoUrl'] as String?) ?? '').isEmpty
                                    ? Container(color: bgSecondary, child: Icon(Icons.checkroom_rounded, color: textTertiary, size: 48))
                                    : courtPhoto(p['photoUrl'] as String)),
                                Padding(
                                  padding: const EdgeInsets.all(spaceXs),
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text((p['name'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                                    Text('₪${((p['price'] as num?) ?? 0).round()}', style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900)),
                                    if (p['trackStock'] == true && totalStock(p) == 0)
                                      Text(tr('אזל מהמלאי', 'Sold out'), style: TextStyle(color: colorError, fontSize: 12)),
                                  ]),
                                ),
                              ]),
                            ),
                          )),
                      ],
                    ),
                    const SizedBox(height: spaceXl),
                  ],
                )));
              },
            ),
    );
  }
}

class _StoreCheckoutScreen extends StatefulWidget {
  final String venueId;
  final List<_CartLine> cart;
  const _StoreCheckoutScreen({required this.venueId, required this.cart});
  @override State<_StoreCheckoutScreen> createState() => _StoreCheckoutScreenState();
}

class _StoreCheckoutScreenState extends State<_StoreCheckoutScreen> {
  final _note = TextEditingController();
  bool _busy = false;
  String? _orderId;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _place() async {
    setState(() => _busy = true);
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final profile = (await schoolDb.collection('users').doc(user.uid).get()).data() ?? const {};
      final ref = await schoolDb.collection('store_orders').add({
        'venueId': widget.venueId,
        'userId': user.uid,
        'userName': (profile['name'] as String?) ?? user.displayName ?? '',
        'phone': (profile['phone'] as String?) ?? '',
        'note': _note.text.trim(),
        'status': kOrderPlacing,
        'items': [for (final l in widget.cart) {'productId': l.productId, 'size': l.size, 'qty': l.qty}],
        'createdAt': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 15));
      if (mounted) setState(() => _orderId = ref.id);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.cart.fold<num>(0, (n, l) => n + l.price * l.qty);
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('הסל שלי', 'My cart'), 'store_checkout_screen'),
      body: _orderId != null
          ? StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              // The server places it in a second or two.
              stream: schoolDb.collection('store_orders').doc(_orderId).snapshots(),
              builder: (context, snap) {
                final o = snap.data?.data();
                final status = o?['status'] as String? ?? kOrderPlacing;
                if (status == kOrderPlacing) return appLoading(message: tr('שולח את ההזמנה...', 'Placing your order...'));
                final ok = status != kOrderRejected;
                return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(spaceLg),
                  children: [
                    Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 72, color: ok ? accentGreen : colorError),
                    const SizedBox(height: spaceSm),
                    Text(ok ? tr('ההזמנה התקבלה!', 'Order placed!') : tr('ההזמנה לא התקבלה', "The order didn't go through"),
                      textAlign: TextAlign.center, style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900)),
                    const SizedBox(height: spaceXs),
                    Text(ok
                        ? tr('סה"כ ₪${((o?['total'] as num?) ?? 0).round()}. נשלח לך התראה כשההזמנה מוכנה, ומשלמים ואוספים במגרש.',
                             'Total ₪${((o?['total'] as num?) ?? 0).round()}. We\'ll notify you when it\'s ready; pay and pick up at the venue.')
                        : orderRejectReason(o ?? const {}),
                      textAlign: TextAlign.center, style: TextStyle(color: textSecondary, height: 1.5)),
                    const SizedBox(height: spaceLg),
                    appPrimaryButton(
                      label: ok ? tr('מעולה', 'Great') : tr('חזרה לחנות', 'Back to the store'),
                      icon: Icons.check_rounded,
                      identifier: 'store_checkout_done',
                      onPressed: () => Navigator.pop(context, ok),
                    ),
                  ],
                )));
              },
            )
          : Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: ListView(
              padding: const EdgeInsets.all(spaceMd),
              children: [
                for (final l in widget.cart)
                  Container(
                    margin: const EdgeInsets.only(bottom: spaceXs),
                    padding: const EdgeInsets.all(spaceSm),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
                    child: Row(children: [
                      ClipRRect(borderRadius: BorderRadius.circular(radiusMd), child: SizedBox(width: 48, height: 48,
                        child: l.photoUrl.isEmpty ? Container(color: bgSecondary) : courtPhoto(l.photoUrl))),
                      const SizedBox(width: spaceSm),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(l.name, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w800)),
                        Text([if (l.size.isNotEmpty) tr('מידה ${l.size}', 'Size ${l.size}'), '₪${l.price.round()}'].join(' · '),
                          style: TextStyle(color: textSecondary, fontSize: 12)),
                      ])),
                      IconButton(onPressed: () => setState(() { if (l.qty > 1) { l.qty--; } else { widget.cart.remove(l); } }),
                        icon: Icon(Icons.remove_circle_outline, color: accentGreen)),
                      Text('${l.qty}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
                      IconButton(onPressed: l.qty >= 10 ? null : () => setState(() => l.qty++),
                        icon: Icon(Icons.add_circle_outline, color: accentGreen)),
                    ]),
                  ),
                const SizedBox(height: spaceSm),
                schoolMultiline(_note, tr('הערה למגרש (לא חובה)', 'A note for the venue (optional)'), 'store_checkout_note'),
                const SizedBox(height: spaceMd),
                Row(children: [
                  Expanded(child: Text(tr('סה"כ', 'Total'), style: TextStyle(color: textSecondary, fontSize: 16))),
                  Text('₪${total.round()}', style: TextStyle(color: textPrimary, fontSize: 22, fontWeight: FontWeight.w900)),
                ]),
                const SizedBox(height: 4),
                Text(tr('משלמים במגרש (מזומן או PayBox) כשאוספים.', 'Pay at the venue (cash or PayBox) when you pick up.'),
                  style: TextStyle(color: textSecondary, fontSize: 12)),
                const SizedBox(height: spaceMd),
                appPrimaryButton(
                  label: _busy ? tr('שולח...', 'Sending...') : tr('שלח הזמנה', 'Place order'),
                  icon: _busy ? null : Icons.send_rounded,
                  identifier: 'store_checkout_place',
                  onPressed: _busy || widget.cart.isEmpty ? null : _place,
                ),
              ],
            ))),
    );
  }
}

class MyStoreOrdersScreen extends StatelessWidget {
  const MyStoreOrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('ההזמנות שלי מהחנות', 'MY STORE ORDERS')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('store_orders').where('userId', isEqualTo: uid).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return appLoading();
          final now = DateTime.now();
          final orders = snap.data!.docs.toList()
            ..sort((a, b) => (orderTime(b.data()) ?? now).compareTo(orderTime(a.data()) ?? now));
          if (orders.isEmpty) return appEmptyState(icon: Icons.shopping_bag_outlined, title: tr('עוד לא הזמנת מהחנות', 'No store orders yet'));
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
            padding: const EdgeInsets.all(spaceMd),
            children: [
              for (final d in orders)
                Builder(builder: (_) {
                  final o = d.data();
                  final status = o['status'] as String? ?? '';
                  final st = orderStatusLabel(status);
                  final t = orderTime(o);
                  final venue = venueById(o['venueId'] as String? ?? '');
                  return Container(
                    margin: const EdgeInsets.only(bottom: spaceSm),
                    padding: const EdgeInsets.all(spaceMd),
                    decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text((venue?['name'] as String?) ?? '', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 16))),
                        schoolTag(st.$1, st.$2),
                      ]),
                      if (t != null) Text('${t.day}/${t.month}/${t.year}', style: TextStyle(color: textSecondary, fontSize: 12)),
                      const SizedBox(height: 4),
                      Text(orderItemsLabel(o), style: TextStyle(color: textPrimary)),
                      if (status == kOrderRejected) Text(orderRejectReason(o), style: TextStyle(color: colorError, fontSize: 12)),
                      const SizedBox(height: 4),
                      Row(children: [
                        Text('₪${((o['total'] as num?) ?? 0).round()}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
                        const SizedBox(width: spaceXs),
                        if (orderCounts(o)) schoolTag(paymentStateLabel(o).$1, paymentStateLabel(o).$2),
                        const Spacer(),
                        if (status == kOrderNew)
                          TextButton(
                            onPressed: () async {
                              if (!await schoolConfirm(context, tr('לבטל את ההזמנה?', 'Cancel the order?'), orderItemsLabel(o), tr('בטל', 'Cancel'))) return;
                              try {
                                await d.reference.update({'status': kOrderCancelled, 'cancelledAt': FieldValue.serverTimestamp(), 'cancelledBy': 'customer'});
                              } catch (e) {
                                if (context.mounted) showAppError(context, e);
                              }
                            },
                            child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
                          ),
                      ]),
                    ]),
                  );
                }),
            ],
          )));
        },
      ),
    );
  }
}
