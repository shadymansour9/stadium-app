import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'license.dart';
import '../theme/colors.dart';
import '../services/auth_service.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../widgets/court_info.dart';
import '../school/school_payments.dart';
import 'store_admin.dart';
import 'venue_modules.dart';
import '../school/school_admin.dart';
import '../widgets/design/design.dart';

// ==================== STORE: players ====================
// A venue's store page (products with sizes), a cart, the order (asked for
// here, placed by the server with prices and stock), and "My orders".

/// The venue sells in the app: it's connected and the store module is live.
bool storeOpenAt(Map<String, dynamic>? venue) => venueConnected(venue) && venueModule(venue, kModStore) == ModuleAccess.full;

bool anyStoreOpen() => venues.any(storeOpenAt);

/// "The store" row on a venue's booking page.
Widget storeBanner(BuildContext context, Map<String, dynamic> venue) => Padding(
  padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s16),
  child: RowGroup(children: [AppRow(
    semanticsId: 'store_banner',
    icon: Icons.storefront_outlined,
    title: tr('החנות של ${venue['name'] ?? ''}', "${venue['name'] ?? ''}'s store"),
    subtitle: tr('חולצות, גופיות ועוד. מזמינים כאן, אוספים במגרש', 'Shirts, tank tops and more. Order here, pick up at the venue'),
    onTap: () => navigateTo(context, StoreScreen(venueId: venue['id'] as String)),
  )]),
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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('נוסף לסל', 'Added to cart')), duration: const Duration(seconds: 1)));
  }

  Future<void> _openProduct(Map<String, dynamic> p) async {
    final sizes = ((p['sizes'] as List?) ?? const []).cast<String>();
    String? picked = sizes.isEmpty ? '' : null;
    await showAppSheet<void>(context, builder: (ctx) => StatefulBuilder(builder: (ctx, setS) => ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
        if (((p['photoUrl'] as String?) ?? '').isNotEmpty) ...[
          ClipRRect(borderRadius: BorderRadius.circular(AppRadius.md), child: AspectRatio(aspectRatio: 1.3, child: courtPhoto(p['photoUrl'] as String))),
          const SizedBox(height: AppSpace.s12),
        ],
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text((p['name'] as String?) ?? '', style: ctx.text.h1)),
          const SizedBox(width: AppSpace.s12),
          Text('₪${((p['price'] as num?) ?? 0).round()}', style: ctx.text.h1.tabular),
        ]),
        if (((p['description'] as String?) ?? '').isNotEmpty) ...[
          const SizedBox(height: AppSpace.s4),
          Text(p['description'] as String, style: ctx.text.body.copyWith(color: ctx.colors.textSecondary)),
        ],
        if (sizes.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s16),
          FieldLabel(tr('מידה', 'Size')),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            for (final s in sizes)
              AppChip(
                semanticsId: 'store_size_$s',
                label: _available(p, s) ? s : '$s · ${tr('אזל', 'sold out')}',
                selected: picked == s,
                onTap: _available(p, s) ? () => setS(() => picked = s) : null,
              ),
          ]),
        ],
        const SizedBox(height: AppSpace.s24),
        PrimaryButton(
          label: sizes.isEmpty && !_available(p, '') ? tr('אזל מהמלאי', 'Sold out') : picked == null ? tr('בחר מידה', 'Pick a size') : tr('הוסף לסל', 'Add to cart'),
          icon: Icons.add_shopping_cart_rounded,
          semanticsId: 'store_add_to_cart',
          onPressed: picked == null || !_available(p, picked!) ? null : () {
            _add(p, picked!);
            Navigator.pop(ctx);
          },
        ),
      ])));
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
      appBar: PlayerAppBar(title: tr('החנות', 'The store'), maxWidth: AppSize.wide),
      bottomNavigationBar: _cart.isEmpty ? null : AppBottomBar(child: PrimaryButton(
        label: tr('לסל · $_count פריטים · ₪${_total.round()}', 'Cart · $_count items · ₪${_total.round()}'),
        icon: Icons.shopping_bag_outlined,
        semanticsId: 'store_cart_open',
        onPressed: _checkout,
      )),
      body: !open
          ? EmptyState(icon: Icons.storefront_outlined, title: tr('החנות סגורה כרגע', 'The store is closed right now'))
          : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _products,
              builder: (context, snap) {
                if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
                if (!snap.hasData) return const SkeletonList();
                final all = snap.data!.docs.map((d) => {...d.data(), 'id': d.id}).toList()
                  ..sort((a, b) => ((a['name'] as String?) ?? '').compareTo((b['name'] as String?) ?? ''));
                if (all.isEmpty) return EmptyState(icon: Icons.checkroom_rounded, title: tr('עוד אין מוצרים בחנות', 'No products yet'));
                final cats = kStoreCategories.where((c) => all.any((p) => p['category'] == c)).toList();
                final shown = _category == null ? all : all.where((p) => p['category'] == _category).toList();
                return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
                    Text((venue?['name'] as String?) ?? '', style: uiText.h1),
                    Text(tr('מזמינים כאן, משלמים ואוספים במגרש', 'Order here, pay and pick up at the venue'), style: uiText.body.copyWith(color: textSecondary)),
                    if (cats.length > 1) ...[
                      const SizedBox(height: AppSpace.s12),
                      Wrap(spacing: 8, children: [
                        for (final c in [null, ...cats])
                          AppChip(label: c == null ? tr('הכל', 'All') : storeCategoryLabel(c), selected: _category == c, onTap: () => setState(() => _category = c)),
                      ]),
                    ],
                    const SizedBox(height: AppSpace.s16),
                    LayoutBuilder(builder: (context, box) => GridView.count(
                      crossAxisCount: box.maxWidth > 700 ? 4 : 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: AppSpace.item,
                      crossAxisSpacing: AppSpace.item,
                      childAspectRatio: 0.72,
                      children: [for (final p in shown) _ProductTile(product: p, onTap: () => _openProduct(p))],
                    )),
                    const SizedBox(height: AppSpace.s32),
                  ]);
              },
            ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  final Map<String, dynamic> product;
  final VoidCallback onTap;
  const _ProductTile({required this.product, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final p = product;
    final photo = (p['photoUrl'] as String?) ?? '';
    return StadiumCard(
      semanticsId: 'store_item_${p['id']}',
      onTap: onTap,
      padding: EdgeInsetsDirectional.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.md)),
          child: photo.isEmpty
              ? ColoredBox(color: c.surfaceRaised, child: Icon(storeCategoryIcon(p['category'] as String? ?? ''), color: c.textSecondary, size: 48))
              : courtPhoto(photo),
        )),
        Padding(
          padding: const EdgeInsetsDirectional.all(AppSpace.s12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((p['name'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyStrong),
            Text('₪${((p['price'] as num?) ?? 0).round()}', style: t.body.tabular),
            if (p['trackStock'] == true && totalStock(p) == 0)
              Text(tr('אזל מהמלאי', 'Sold out'), style: t.label.copyWith(color: c.danger)),
          ]),
        ),
      ]),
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
      appBar: schoolAppBar(tr('הסל שלי', 'My cart'), 'store_checkout_screen', maxWidth: 560),
      body: _orderId != null
          ? StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              // The server places it in a second or two.
              stream: schoolDb.collection('store_orders').doc(_orderId).snapshots(),
              builder: (context, snap) {
                final o = snap.data?.data();
                final status = o?['status'] as String? ?? kOrderPlacing;
                if (status == kOrderPlacing) return const SkeletonList();
                final ok = status != kOrderRejected;
                return Center(child: SingleChildScrollView(child: EmptyState(
                  icon: ok ? Icons.check_circle_outline_rounded : Icons.error_outline_rounded,
                  title: ok ? tr('ההזמנה התקבלה!', 'Order placed!') : tr('ההזמנה לא התקבלה', "The order didn't go through"),
                  subtitle: ok
                      ? tr('סה"כ ₪${((o?['total'] as num?) ?? 0).round()}. נשלח לך התראה כשההזמנה מוכנה, ומשלמים ואוספים במגרש.',
                           'Total ₪${((o?['total'] as num?) ?? 0).round()}. We\'ll notify you when it\'s ready; pay and pick up at the venue.')
                      : orderRejectReason(o ?? const {}),
                  action: PrimaryButton(
                    label: ok ? tr('מעולה', 'Great') : tr('חזרה לחנות', 'Back to the store'),
                    expand: false,
                    semanticsId: 'store_checkout_done',
                    onPressed: () => Navigator.pop(context, ok),
                  ),
                )));
              },
            )
          : PageList(maxWidth: 560, top: AppSpace.s16, children: [
                for (final l in widget.cart)
                  Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8), child: StadiumCard(padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Row(children: [
                      ClipRRect(borderRadius: BorderRadius.circular(AppRadius.md), child: SizedBox(width: 48, height: 48,
                        child: l.photoUrl.isEmpty ? ColoredBox(color: context.colors.surfaceRaised) : courtPhoto(l.photoUrl))),
                      const SizedBox(width: AppSpace.s12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(l.name, style: uiText.bodyStrong),
                        Text([if (l.size.isNotEmpty) tr('מידה ${l.size}', 'Size ${l.size}'), '₪${l.price.round()}'].join(' · '),
                          style: uiText.label),
                      ])),
                      const SizedBox(width: AppSpace.s8),
                      // Below one takes the item out of the cart.
                      SizedBox(width: 136, child: AppStepper(value: l.qty, max: 10, onChanged: (v) => setState(() {
                        if (v == 0) {
                          widget.cart.remove(l);
                        } else {
                          l.qty = v;
                        }
                      }))),
                    ]))),
                const SizedBox(height: AppSpace.s12),
                schoolMultiline(_note, tr('הערה למגרש (לא חובה)', 'A note for the venue (optional)'), 'store_checkout_note'),
                const SizedBox(height: AppSpace.s16),
                Row(children: [
                  Expanded(child: Text(tr('סה"כ', 'Total'), style: uiText.body.copyWith(color: textSecondary))),
                  Text('₪${total.round()}', style: uiText.h1),
                ]),
                const SizedBox(height: AppSpace.s4),
                Text(tr('משלמים במגרש (מזומן או PayBox) כשאוספים.', 'Pay at the venue (cash or PayBox) when you pick up.'),
                  style: uiText.label),
                const SizedBox(height: AppSpace.s16),
                PrimaryButton(label: tr('שלח הזמנה', 'Place order'), icon: Icons.send_rounded, loading: _busy, semanticsId: 'store_checkout_place', onPressed: widget.cart.isEmpty ? null : _place),
              ]),
    );
  }
}

class MyStoreOrdersScreen extends StatelessWidget {
  const MyStoreOrdersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      appBar: PlayerAppBar(title: tr('ההזמנות שלי מהחנות', 'My store orders')),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: schoolDb.collection('store_orders').where('userId', isEqualTo: uid).snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!snap.hasData) return const SkeletonList();
          final now = DateTime.now();
          final orders = snap.data!.docs.toList()
            ..sort((a, b) => (orderTime(b.data()) ?? now).compareTo(orderTime(a.data()) ?? now));
          if (orders.isEmpty) return EmptyState(icon: Icons.shopping_bag_outlined, title: tr('עוד לא הזמנת מהחנות', 'No store orders yet'));
          return PageList(maxWidth: AppSize.column, top: AppSpace.s16, children: [
              for (final d in orders)
                Builder(builder: (_) {
                  final o = d.data();
                  final status = o['status'] as String? ?? '';
                  final st = orderStatusLabel(status);
                  final t = orderTime(o);
                  final venue = venueById(o['venueId'] as String? ?? '');
                  return Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s12), child: StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: Text((venue?['name'] as String?) ?? '', style: uiText.bodyStrong)),
                        schoolTag(st.$1, st.$2),
                      ]),
                      if (t != null) Text('${t.day}/${t.month}/${t.year}', style: uiText.label),
                      const SizedBox(height: AppSpace.s4),
                      Text(orderItemsLabel(o), style: uiText.body),
                      if (status == kOrderRejected) Text(orderRejectReason(o), style: uiText.label.copyWith(color: colorError)),
                      const SizedBox(height: AppSpace.s4),
                      Row(children: [
                        Text('₪${((o['total'] as num?) ?? 0).round()}', style: uiText.bodyStrong),
                        const SizedBox(width: AppSpace.s8),
                        if (orderCounts(o)) schoolTag(paymentStateLabel(o).$1, paymentStateLabel(o).$2),
                        const Spacer(),
                        if (status == kOrderNew)
                          CompactButton(danger: true, label: tr('ביטול', 'Cancel'), onPressed: () async {
                              if (!await schoolConfirm(context, tr('לבטל את ההזמנה?', 'Cancel the order?'), orderItemsLabel(o), tr('בטל', 'Cancel'))) return;
                              try {
                                await d.reference.update({'status': kOrderCancelled, 'cancelledAt': FieldValue.serverTimestamp(), 'cancelledBy': 'customer'});
                              } catch (e) {
                                if (context.mounted) showAppError(context, e);
                              }
                            }),
                      ]),
                    ])));
                }),
            ]);
        },
      ),
    );
  }
}
