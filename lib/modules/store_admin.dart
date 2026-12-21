import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image/image.dart' as img;
import '../school/school_logic.dart';
import 'crm_logic.dart';
import '../theme/colors.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/court_info.dart';
import '../school/school_admin.dart';
import '../school/school_payments.dart';
import '../widgets/design/design.dart';

// ==================== STORE: venue admin ====================
// Orders (new / ready / picked up / cancelled, payment), products (photo,
// price, category, sizes with stock or unlimited, active) and revenue per
// day and month. Orders are placed by the server (functions/store.js).

const String kOrderPlacing = 'placing';
const String kOrderNew = 'new';
const String kOrderReady = 'ready';
const String kOrderPicked = 'picked_up';
const String kOrderCancelled = 'cancelled';
const String kOrderRejected = 'rejected';

const List<String> kStoreCategories = ['apparel', 'equipment', 'drinks', 'other'];
const List<String> kSizePresets = ['XS', 'S', 'M', 'L', 'XL', 'XXL'];

String storeCategoryLabel(String c) => switch (c) {
  'apparel' => tr('בגדים', 'Clothing'),
  'equipment' => tr('ציוד', 'Equipment'),
  'drinks' => tr('שתייה ואוכל', 'Food & drinks'),
  _ => tr('אחר', 'Other'),
};

/// Shown when a product has no photo.
IconData storeCategoryIcon(String c) => switch (c) {
  'apparel' => Icons.checkroom_rounded,
  'equipment' => Icons.sports_soccer_rounded,
  'drinks' => Icons.local_cafe_outlined,
  _ => Icons.shopping_bag_outlined,
};

(String, Color) orderStatusLabel(String s) => switch (s) {
  kOrderPlacing => (tr('בטיפול...', 'Placing...'), textSecondary),
  kOrderNew => (tr('חדשה', 'New'), accentAmber),
  kOrderReady => (tr('מוכנה לאיסוף', 'Ready to pick up'), accentGreen),
  kOrderPicked => (tr('נאספה', 'Picked up'), textSecondary),
  kOrderRejected => (tr('לא התקבלה', 'Not accepted'), colorError),
  _ => (tr('בוטלה', 'Cancelled'), textSecondary),
};

String orderRejectReason(Map<String, dynamic> o) => switch (o['reason'] as String? ?? '') {
  'stock' => tr('אזל מהמלאי${((o['rejectedSize'] as String?) ?? '').isNotEmpty ? ' במידה ${o['rejectedSize']}' : ''}', 'Out of stock${((o['rejectedSize'] as String?) ?? '').isNotEmpty ? ' in size ${o['rejectedSize']}' : ''}'),
  'size' => tr('המידה כבר לא קיימת', "That size isn't available any more"),
  'unavailable' => tr('המוצר כבר לא נמכר', 'The product is no longer sold'),
  _ => tr('נסה שוב', 'Please try again'),
};

/// "2× Shirt M, 1× Cap".
String orderItemsLabel(Map<String, dynamic> o) => ((o['items'] as List?) ?? const [])
    .map((i) => '\u2068${i['qty']}× ${i['name'] ?? ''}${((i['size'] as String?) ?? '').isNotEmpty ? ' ${i['size']}' : ''}\u2069')
    .join(', ');

/// Product photo: picked, shrunk and uploaded to store/{venueId}/products/.
Future<String?> pickStorePhoto(String venueId) async {
  final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2000, imageQuality: 90);
  if (picked == null) return null;
  final decoded = img.decodeImage(await picked.readAsBytes());
  if (decoded == null) throw Exception(tr('לא הצלחנו לקרוא את התמונה', "Couldn't read that image"));
  final resized = decoded.width > 1000 ? img.copyResize(decoded, width: 1000) : decoded;
  final ref = FirebaseStorage.instanceFor(bucket: kPhotoBucket)
      .ref('store/$venueId/products/${DateTime.now().millisecondsSinceEpoch}.jpg');
  await ref.putData(Uint8List.fromList(img.encodeJpg(resized, quality: 82)),
      SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public, max-age=31536000')).timeout(const Duration(seconds: 60));
  return ref.getDownloadURL();
}

DateTime? orderTime(Map<String, dynamic> o) {
  final t = o['placedAt'] ?? o['createdAt'];
  return t is Timestamp ? t.toDate() : null;
}

bool orderCounts(Map<String, dynamic> o) => [kOrderNew, kOrderReady, kOrderPicked].contains(o['status']);

class StoreAdminHome extends StatefulWidget {
  final String venueId;
  final bool readOnly;
  const StoreAdminHome({super.key, required this.venueId, this.readOnly = false});
  @override State<StoreAdminHome> createState() => _StoreAdminHomeState();
}

class _StoreAdminHomeState extends State<StoreAdminHome> {
  String _tab = 'orders';
  // Orders and Revenue listen separately: when both share one live query, the
  // tab opened second never gets the first value and loads forever.
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _orders, _revenue, _products;

  @override
  void initState() {
    super.initState();
    final orders = schoolDb.collection('store_orders').where('venueId', isEqualTo: widget.venueId);
    _orders = orders.snapshots();
    _revenue = orders.snapshots();
    _products = schoolDb.collection('store_products').where('venueId', isEqualTo: widget.venueId).snapshots();
  }

  Widget _tabChip(String id, IconData icon, String label) => Padding(
    padding: const EdgeInsetsDirectional.only(end: AppSpace.s8),
    child: AppChip(semanticsId: 'store_tab_$id', label: label, icon: icon, selected: _tab == id, onTap: () => setState(() => _tab = id)),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: _tab == 'products' && !widget.readOnly
          ? AppBottomBar(child: PrimaryButton(
              label: tr('מוצר חדש', 'New product'),
              icon: Icons.add_rounded,
              semanticsId: 'store_product_add',
              onPressed: () => navigateTo(context, StoreProductEditScreen(venueId: widget.venueId)),
            ))
          : null,
      body: Column(children: [
        Center(heightFactor: 1, child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSize.wide),
          child: SizedBox(height: AppSize.touch, child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen),
            children: [
              _tabChip('orders', Icons.receipt_long_outlined, tr('הזמנות', 'Orders')),
              _tabChip('products', Icons.checkroom_rounded, tr('מוצרים', 'Products')),
              _tabChip('revenue', Icons.bar_chart_outlined, tr('הכנסות', 'Revenue')),
            ],
          )),
        )),
        Expanded(child: switch (_tab) {
          'products' => _ProductsList(stream: _products, venueId: widget.venueId, readOnly: widget.readOnly),
          'revenue' => _StoreRevenue(stream: _revenue),
          _ => _OrdersList(stream: _orders, readOnly: widget.readOnly),
        }),
      ]),
    );
  }
}

// ---------------- orders ----------------

class _OrdersList extends StatefulWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final bool readOnly;
  const _OrdersList({required this.stream, required this.readOnly});
  @override State<_OrdersList> createState() => _OrdersListState();
}

class _OrdersListState extends State<_OrdersList> {
  String _filter = 'open';

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: widget.stream,
      builder: (context, snap) {
        if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return const SkeletonList();
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final all = snap.data!.docs.where((d) => d.data()['status'] != kOrderPlacing && d.data()['status'] != kOrderRejected).toList()
          ..sort((a, b) => (orderTime(b.data()) ?? now).compareTo(orderTime(a.data()) ?? now));
        bool isToday(Map<String, dynamic> o) => !(orderTime(o) ?? DateTime(2000)).isBefore(today);
        final filters = <(String, String, bool Function(Map<String, dynamic>))>[
          ('open', tr('פתוחות', 'Open'), (o) => o['status'] == kOrderNew || o['status'] == kOrderReady),
          ('today', tr('היום', 'Today'), isToday),
          ('unpaid', tr('לא שולמו', 'Unpaid'), (o) => orderCounts(o) && o['paymentStatus'] != kPayPaid),
          ('all', tr('הכל', 'All'), (o) => true),
        ];
        final f = filters.firstWhere((x) => x.$1 == _filter);
        final shown = all.where((d) => f.$3(d.data())).toList();
        return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final x in filters)
                AppChip(semanticsId: 'store_orders_${x.$1}', label: '${x.$2} (${all.where((d) => x.$3(d.data())).length})', selected: _filter == x.$1, onTap: () => setState(() => _filter = x.$1)),
            ]),
            const SizedBox(height: AppSpace.s12),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsetsDirectional.only(top: AppSpace.s32), child: EmptyState(icon: Icons.inbox_outlined, title: tr('אין הזמנות כאן', 'No orders here')))
            else
              AdaptiveGrid(children: [for (final d in shown) _OrderCard(id: d.id, order: d.data(), readOnly: widget.readOnly)]),
            const SizedBox(height: AppSpace.s32),
          ]);
      },
    );
  }
}

class _OrderCard extends StatefulWidget {
  final String id;
  final Map<String, dynamic> order;
  final bool readOnly;
  const _OrderCard({required this.id, required this.order, required this.readOnly});
  @override State<_OrderCard> createState() => _OrderCardState();
}

class _OrderCardState extends State<_OrderCard> {
  bool _busy = false;

  DocumentReference<Map<String, dynamic>> get _ref => schoolDb.collection('store_orders').doc(widget.id);

  Future<void> _set(String status) async {
    if (status == kOrderCancelled && !await schoolConfirm(context, tr('לבטל את ההזמנה?', 'Cancel this order?'),
        tr('המוצרים יחזרו למלאי.', 'The items go back into stock.'), tr('בטל הזמנה', 'Cancel order'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await _ref.update({
        'status': status,
        if (status == kOrderReady) 'readyAt': FieldValue.serverTimestamp(),
        if (status == kOrderPicked) 'pickedAt': FieldValue.serverTimestamp(),
        if (status == kOrderCancelled) ...{'cancelledAt': FieldValue.serverTimestamp(), 'cancelledBy': 'venue'},
      }).timeout(const Duration(seconds: 15));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final status = o['status'] as String? ?? '';
    final st = orderStatusLabel(status);
    final pay = paymentStateLabel(o);
    final t = orderTime(o);
    final phone = (o['phone'] as String?) ?? '';
    final open = status == kOrderNew || status == kOrderReady;
    Widget action(String id, String label, Color color, VoidCallback onTap) =>
        Expanded(child: CompactButton(semanticsId: '${id}_${widget.id}', label: label, danger: color == colorError, onPressed: _busy ? () {} : onTap));
    return StadiumCard(semanticsId: 'store_order_${widget.id}', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text((o['userName'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: uiText.bodyStrong)),
            schoolTag(st.$1, st.$2),
          ]),
          Text([
            if (t != null) '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}',
            if (phone.isNotEmpty) phone,
          ].join(' · '), style: uiText.label),
          const SizedBox(height: AppSpace.s8),
          Text(orderItemsLabel(o), style: uiText.body),
          if (((o['note'] as String?) ?? '').isNotEmpty)
            Text('"${o['note']}"', style: uiText.label),
          const SizedBox(height: AppSpace.s8),
          Row(children: [
            Text('₪${((o['total'] as num?) ?? 0).round()}', style: uiText.h2),
            const SizedBox(width: AppSpace.s8),
            if (status != kOrderCancelled) schoolTag(pay.$1, pay.$2),
            const Spacer(),
            if (phone.isNotEmpty) ...[
              IconButton(tooltip: tr('התקשר', 'Call'),
                onPressed: () => openExternalLink(context, Uri.parse('tel:$phone')), icon: Icon(Icons.phone_outlined, size: 20, color: context.colors.textSecondary)),
              IconButton(tooltip: 'WhatsApp',
                onPressed: () => openExternalLink(context, waLink(phone, tr('היי {name}, ההזמנה שלך מהחנות מוכנה לאיסוף', 'Hi {name}, your store order is ready to pick up'), name: (o['userName'] as String?) ?? '')),
                icon: const BrandLogo(Brand.whatsapp, size: 20)),
            ],
          ]),
          if (!widget.readOnly && (open || status == kOrderPicked)) ...[
            const SizedBox(height: AppSpace.s8),
            Row(children: [
              if (status == kOrderNew) action('store_order_ready', tr('מוכנה', 'Ready'), accentGreen, () => _set(kOrderReady)),
              if (status == kOrderReady) action('store_order_picked', tr('נאספה', 'Picked up'), accentGreen, () => _set(kOrderPicked)),
              if (open || o['paymentStatus'] != kPayPaid) ...[
                const SizedBox(width: AppSpace.s8),
                action('store_order_pay', tr('תשלום', 'Payment'), colorInfo, () => openPaymentSheetFor(context, _ref)),
              ],
              if (open) ...[
                const SizedBox(width: AppSpace.s8),
                action('store_order_cancel', tr('בטל', 'Cancel'), colorError, () => _set(kOrderCancelled)),
              ],
            ]),
          ],
        ]));
  }
}

// ---------------- revenue ----------------

class _StoreRevenue extends StatelessWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  const _StoreRevenue({required this.stream});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (!snap.hasData) return const SkeletonList();
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final orders = snap.data!.docs.map((d) => d.data()).where(orderCounts).toList();
        num sumWhere(bool Function(DateTime) inRange, {bool paidOnly = false}) => orders.fold<num>(0, (total, o) {
          final t = orderTime(o);
          if (t == null || !inRange(t)) return total;
          return total + (paidOnly ? ((o['amountPaid'] as num?) ?? 0) : ((o['total'] as num?) ?? 0));
        });
        final todayTotal = sumWhere((t) => !t.isBefore(today));
        final monthTotal = sumWhere((t) => t.year == now.year && t.month == now.month);
        final monthPaid = sumWhere((t) => t.year == now.year && t.month == now.month, paidOnly: true);
        final unpaid = orders.where((o) => o['paymentStatus'] != kPayPaid).fold<num>(0, (total, o) => total + paymentState(o, now).due);
        final days = [for (var i = 0; i < 14; i++) today.subtract(Duration(days: i))];
        return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
            AdaptiveGrid(equalHeights: true, minItemWidth: 160, maxColumns: 4, children: [
              for (final (value, label, tone) in [
                ('₪${todayTotal.round()}', tr('היום', 'Today'), StatusTone.neutral),
                ('₪${monthTotal.round()}', tr('החודש', 'This month'), StatusTone.neutral),
                ('₪${monthPaid.round()}', tr('נגבה החודש', 'Collected this month'), StatusTone.neutral),
                ('₪${unpaid.round()}', tr('עוד לא שולם', 'Still unpaid'), unpaid > 0 ? StatusTone.danger : StatusTone.neutral),
              ])
                StatTile(value: value, label: label, tone: tone),
            ]),
            const SizedBox(height: AppSpace.s24),
            FieldLabel(tr('לפי יום (14 ימים)', 'By day (14 days)')),
            for (final d in days)
              Builder(builder: (_) {
                final next = d.add(const Duration(days: 1));
                final total = sumWhere((t) => !t.isBefore(d) && t.isBefore(next));
                final count = orders.where((o) {
                  final t = orderTime(o);
                  return t != null && !t.isBefore(d) && t.isBefore(next);
                }).length;
                return Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s4),
                  child: Row(children: [
                    SizedBox(width: 90, child: Text('${dayShort(d.weekday)} ${d.day}/${d.month}', style: uiText.body.copyWith(color: textSecondary))),
                    Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(AppRadius.sm), child: LinearProgressIndicator(
                      value: monthTotal <= 0 ? 0 : (total / (monthTotal > 0 ? monthTotal : 1)).clamp(0.0, 1.0).toDouble(),
                      minHeight: 10, backgroundColor: borderColor, color: accentGreen))),
                    SizedBox(width: 110, child: Text(count == 0 ? '—' : tr('₪${total.round()} · $count', '₪${total.round()} · $count'),
                      textAlign: TextAlign.end, style: uiText.bodyStrong)),
                  ]),
                );
              }),
          ]);
      },
    );
  }
}

// ---------------- products ----------------

/// "M: 3 · L: 0" / "5 in stock" / "unlimited".
String stockLabel(Map<String, dynamic> p) {
  if (p['trackStock'] != true) return tr('ללא הגבלת מלאי', 'Unlimited');
  final stock = (p['stock'] as Map?) ?? const {};
  final sizes = ((p['sizes'] as List?) ?? const []).cast<String>();
  if (sizes.isEmpty) return tr('במלאי: ${stock['_'] ?? 0}', 'In stock: ${stock['_'] ?? 0}');
  return sizes.map((s) => '$s: ${stock[s] ?? 0}').join(' · ');
}

int totalStock(Map<String, dynamic> p) => ((p['stock'] as Map?) ?? const {}).values.fold<int>(0, (n, v) => n + ((v as num?)?.toInt() ?? 0));

class _ProductsList extends StatelessWidget {
  final Stream<QuerySnapshot<Map<String, dynamic>>> stream;
  final String venueId;
  final bool readOnly;
  const _ProductsList({required this.stream, required this.venueId, required this.readOnly});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return const SkeletonList();
        final docs = snap.data!.docs.toList()
          ..sort((a, b) => ((a.data()['name'] as String?) ?? '').compareTo((b.data()['name'] as String?) ?? ''));
        if (docs.isEmpty) {
          return EmptyState(icon: Icons.checkroom_rounded, title: tr('עוד אין מוצרים', 'No products yet'),
            subtitle: tr('הוסף חולצה או גופייה עם תמונה, מחיר ומידות.', 'Add a shirt or tank top with a photo, price and sizes.'));
        }
        return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
            AdaptiveGrid(children: [
              for (final d in docs)
                Opacity(opacity: d.data()['active'] == false ? 0.55 : 1, child: StadiumCard(semanticsId: 'store_product_${d.id}', onTap: readOnly ? null : () => navigateTo(context, StoreProductEditScreen(venueId: venueId, id: d.id, data: d.data())), padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Row(children: [
                          ClipRRect(borderRadius: BorderRadius.circular(AppRadius.md), child: SizedBox(width: 64, height: 64,
                            child: ((d.data()['photoUrl'] as String?) ?? '').isEmpty
                                ? ColoredBox(color: context.colors.surfaceRaised, child: Icon(storeCategoryIcon(d.data()['category'] as String? ?? ''), color: context.colors.textSecondary))
                                : courtPhoto(d.data()['photoUrl'] as String))),
                          const SizedBox(width: AppSpace.s12),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text((d.data()['name'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: uiText.bodyStrong),
                            Text('₪${((d.data()['price'] as num?) ?? 0).round()} · ${storeCategoryLabel(d.data()['category'] as String? ?? '')}',
                              style: uiText.label),
                            Text(stockLabel(d.data()), maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: uiText.label.copyWith(color: d.data()['trackStock'] == true && totalStock(d.data()) == 0 ? colorError : textSecondary)),
                            if (d.data()['active'] == false) schoolTag(tr('לא פעיל', 'Inactive'), textSecondary),
                          ])),
                        ]))),
            ]),
          ]);
      },
    );
  }
}

class StoreProductEditScreen extends StatefulWidget {
  final String venueId;
  final String? id;
  final Map<String, dynamic>? data;
  const StoreProductEditScreen({super.key, required this.venueId, this.id, this.data});
  @override State<StoreProductEditScreen> createState() => _StoreProductEditScreenState();
}

class _StoreProductEditScreenState extends State<StoreProductEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name, _desc, _price;
  late String _category;
  late List<String> _sizes;
  late bool _track, _active;
  final Map<String, TextEditingController> _stock = {};
  String _photoUrl = '';
  bool _busy = false, _uploading = false;

  bool get _isNew => widget.id == null;

  @override
  void initState() {
    super.initState();
    final d = widget.data ?? const {};
    _name = TextEditingController(text: (d['name'] as String?) ?? '');
    _desc = TextEditingController(text: (d['description'] as String?) ?? '');
    _price = TextEditingController(text: (d['price'] as num?)?.round().toString() ?? '');
    _category = (d['category'] as String?) ?? 'apparel';
    _sizes = ((d['sizes'] as List?) ?? (_isNew ? const ['S', 'M', 'L', 'XL'] : const [])).cast<String>().toList();
    _track = d['trackStock'] ?? true;
    _active = d['active'] != false;
    _photoUrl = (d['photoUrl'] as String?) ?? '';
    final stock = (d['stock'] as Map?) ?? const {};
    for (final k in stock.keys) {
      _stock[k as String] = TextEditingController(text: '${stock[k] ?? 0}');
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _desc, _price, ..._stock.values]) { c.dispose(); }
    super.dispose();
  }

  TextEditingController _stockCtrl(String key) => _stock[key] ??= TextEditingController(text: '0');

  Future<void> _addSize() async {
    final ctrl = TextEditingController();
    final v = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Text(tr('מידה', 'Size')),
      content: AppTextField(controller: ctrl, label: tr('למשל 10-12 או 42', 'e.g. 10-12 or 42'), semanticsId: 'store_size_new', onSubmitted: (x) => Navigator.pop(ctx, x)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(tr('הוסף', 'Add')))],
    ));
    ctrl.dispose();
    final s = (v ?? '').trim();
    if (s.isNotEmpty && !_sizes.contains(s)) setState(() => _sizes.add(s));
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _busy = true);
    final keys = _sizes.isEmpty ? ['_'] : _sizes;
    final data = <String, dynamic>{
      'venueId': widget.venueId,
      'name': _name.text.trim(),
      'description': _desc.text.trim(),
      'price': int.parse(_price.text.trim()),
      'category': _category,
      'sizes': _sizes,
      'trackStock': _track,
      'stock': {for (final k in keys) k: int.tryParse(_stockCtrl(k).text.trim()) ?? 0},
      'photoUrl': _photoUrl,
      'active': _active,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    try {
      if (_isNew) {
        await schoolDb.collection('store_products').add({...data, 'createdAt': FieldValue.serverTimestamp()}).timeout(const Duration(seconds: 15));
      } else {
        await schoolDb.collection('store_products').doc(widget.id).update(data).timeout(const Duration(seconds: 15));
      }
      if (!mounted) return;
      schoolSaved(context);
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  Future<void> _delete() async {
    if (!await schoolConfirm(context, tr('למחוק את המוצר?', 'Delete this product?'),
        tr('הזמנות קודמות נשארות. אם רק נגמר במלאי, עדיף לסמן "לא פעיל".', 'Past orders stay. If it just sold out, better mark it inactive.'), tr('מחק', 'Delete'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      await schoolDb.collection('store_products').doc(widget.id).delete().timeout(const Duration(seconds: 15));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final stockKeys = _sizes.isEmpty ? ['_'] : _sizes;
    return Scaffold(
      appBar: schoolAppBar(_isNew ? tr('מוצר חדש', 'New product') : tr('עריכת מוצר', 'Edit product'), 'store_product_edit_screen', maxWidth: 560),
      body: Form(key: _formKey, child: PageList(maxWidth: 560, top: AppSpace.s16, children: [
          if (_photoUrl.isNotEmpty) ...[
            Center(child: ClipRRect(borderRadius: BorderRadius.circular(AppRadius.md),
              child: SizedBox.square(dimension: 160, child: courtPhoto(_photoUrl)))),
            const SizedBox(height: AppSpace.s8),
          ],
          Center(child: CompactButton(
            semanticsId: 'store_product_photo',
            icon: Icons.add_a_photo_outlined,
            label: _uploading ? tr('מעלה תמונה...', 'Uploading...')
                : _photoUrl.isEmpty ? tr('הוסף תמונה', 'Add a photo') : tr('החלף תמונה', 'Change the photo'),
            onPressed: _uploading ? null : () async {
              setState(() => _uploading = true);
              try {
                final url = await pickStorePhoto(widget.venueId);
                if (url != null && mounted) setState(() => _photoUrl = url);
              } catch (e) {
                if (mounted) showAppError(this.context, e);
              }
              if (mounted) setState(() => _uploading = false);
            },
          )),
          const SizedBox(height: AppSpace.s16),
          AppTextField(controller: _name, label: tr('שם המוצר, למשל חולצת המועדון', 'Name, e.g. club shirt'), prefixIcon: Icons.checkroom_rounded,
            semanticsId: 'store_product_name', validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם', 'Enter a name') : null),
          const SizedBox(height: AppSpace.s12),
          AppTextField(controller: _price, label: tr('מחיר (₪)', 'Price (₪)'), prefixIcon: Icons.payments_outlined, keyboardType: TextInputType.number,
            semanticsId: 'store_product_price', validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return n == null || n < 0 ? tr('כתוב מחיר במספרים', 'Enter a number') : null;
            }),
          const SizedBox(height: AppSpace.s12),
          schoolMultiline(_desc, tr('תיאור (לא חובה): בד, צבע...', 'Description (optional): fabric, colour...'), 'store_product_desc'),
          const SizedBox(height: AppSpace.s24),
          FieldLabel(tr('סוג', 'Category')),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in kStoreCategories)
              AppChip(label: storeCategoryLabel(c), selected: _category == c, onTap: () => setState(() => _category = c)),
          ]),
          const SizedBox(height: AppSpace.s24),
          FieldLabel(tr('מידות (בלי מידות = מידה אחת)', 'Sizes (none = one size)')),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in {...kSizePresets, ..._sizes})
              AppChip(label: s, selected: _sizes.contains(s), onTap: () => setState(() {
                  if (!_sizes.contains(s)) {
                    _sizes.add(s);
                    _sizes.sort((a, b) {
                      final ia = kSizePresets.indexOf(a), ib = kSizePresets.indexOf(b);
                      return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
                    });
                  } else {
                    _sizes.remove(s);
                  }
                })),
            AppChip(label: tr('אחרת', 'Other'), icon: Icons.add_rounded, onTap: _addSize),
          ]),
          const SizedBox(height: AppSpace.s24),
          schoolSwitch('store_product_track', _track, (v) => setState(() => _track = v),
            tr('לנהל מלאי', 'Track stock'), tr('כשנגמר, אי אפשר להזמין את המידה הזו', "When it runs out, that size can't be ordered")),
          if (_track) ...[
            const SizedBox(height: AppSpace.s12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in stockKeys)
                SizedBox(width: 110, child: AppTextField(
                  controller: _stockCtrl(k),
                  label: k == '_' ? tr('כמה במלאי', 'In stock') : tr('מידה $k', 'Size $k'),
                  keyboardType: TextInputType.number,
                  semanticsId: 'store_stock_$k',
                )),
            ]),
          ],
          const SizedBox(height: AppSpace.s24),
          schoolSwitch('store_product_active', _active, (v) => setState(() => _active = v),
            tr('פעיל', 'Active'), tr('מוצר לא פעיל לא מוצג בחנות', "An inactive product isn't shown in the store")),
          const SizedBox(height: AppSpace.s24),
          PrimaryButton(label: tr('שמור', 'Save'), loading: _busy, semanticsId: 'store_product_save', onPressed: _uploading ? null : _save),
          if (!_isNew) ...[
            const SizedBox(height: AppSpace.s12),
            DangerButton(semanticsId: 'store_product_delete', label: tr('מחק מוצר', 'Delete product'), icon: Icons.delete_outline_rounded, onPressed: _busy ? null : _delete),
          ],
          const SizedBox(height: AppSpace.s32),
        ])),
    );
  }
}
