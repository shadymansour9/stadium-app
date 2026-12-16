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
import '../theme/dimens.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design_widgets.dart';
import '../school/school_admin.dart';
import '../school/school_payments.dart';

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
    .map((i) => '${i['qty']}× ${i['name'] ?? ''}${((i['size'] as String?) ?? '').isNotEmpty ? ' ${i['size']}' : ''}')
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
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _orders, _products;

  @override
  void initState() {
    super.initState();
    _orders = schoolDb.collection('store_orders').where('venueId', isEqualTo: widget.venueId).snapshots();
    _products = schoolDb.collection('store_products').where('venueId', isEqualTo: widget.venueId).snapshots();
  }

  Widget _tabChip(String id, IconData icon, String label) => Padding(
    padding: const EdgeInsetsDirectional.only(end: 8),
    child: Semantics(identifier: 'store_tab_$id', button: true, selected: _tab == id, container: true, child: ChoiceChip(
      selected: _tab == id,
      onSelected: (_) => setState(() => _tab = id),
      avatar: Icon(icon, size: 18, color: _tab == id ? onAccent : accentGreen),
      label: Text(label),
      showCheckmark: false,
      selectedColor: accentGreen,
      backgroundColor: cardColor,
      labelStyle: TextStyle(color: _tab == id ? onAccent : textPrimary, fontWeight: FontWeight.w800),
      side: BorderSide(color: _tab == id ? accentGreen : borderColor),
    )),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      floatingActionButton: _tab == 'products' && !widget.readOnly
          ? Semantics(identifier: 'store_product_add', button: true, container: true, child: FloatingActionButton.extended(
              backgroundColor: accentGreen,
              foregroundColor: onAccent,
              onPressed: () => navigateTo(context, StoreProductEditScreen(venueId: widget.venueId)),
              icon: const Icon(Icons.add_rounded),
              label: Text(tr('מוצר חדש', 'New product'), style: const TextStyle(fontWeight: FontWeight.w900)),
            ))
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
            _tabChip('orders', Icons.receipt_long_rounded, tr('הזמנות', 'Orders')),
            _tabChip('products', Icons.checkroom_rounded, tr('מוצרים', 'Products')),
            _tabChip('revenue', Icons.bar_chart_rounded, tr('הכנסות', 'Revenue')),
          ])),
        ),
        Expanded(child: switch (_tab) {
          'products' => _ProductsList(stream: _products, venueId: widget.venueId, readOnly: widget.readOnly),
          'revenue' => _StoreRevenue(stream: _orders),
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
        if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return appLoading();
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
        return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
          padding: const EdgeInsets.all(spaceMd),
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final x in filters)
                Semantics(identifier: 'store_orders_${x.$1}', button: true, selected: _filter == x.$1, container: true, child: ChoiceChip(
                  selected: _filter == x.$1,
                  onSelected: (_) => setState(() => _filter = x.$1),
                  label: Text('${x.$2} (${all.where((d) => x.$3(d.data())).length})'),
                  showCheckmark: false,
                  selectedColor: accentGreen,
                  backgroundColor: cardColor,
                  labelStyle: TextStyle(color: _filter == x.$1 ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                  side: BorderSide(color: _filter == x.$1 ? accentGreen : borderColor),
                )),
            ]),
            const SizedBox(height: spaceSm),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsets.only(top: spaceXl), child: appEmptyState(icon: Icons.inbox_outlined, title: tr('אין הזמנות כאן', 'No orders here')))
            else
              AdaptiveGrid(children: [for (final d in shown) _OrderCard(id: d.id, order: d.data(), readOnly: widget.readOnly)]),
            const SizedBox(height: spaceXl),
          ],
        )));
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
    Widget action(String id, IconData icon, String label, Color color, VoidCallback onTap) =>
        Expanded(child: adminActionButton('${id}_${widget.id}', icon, label, color, _busy ? () {} : onTap));
    return Semantics(
      identifier: 'store_order_${widget.id}',
      container: true,
      child: Container(
        padding: const EdgeInsets.all(spaceMd),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text((o['userName'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900))),
            schoolTag(st.$1, st.$2),
          ]),
          Text([
            if (t != null) '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}',
            if (phone.isNotEmpty) phone,
          ].join(' · '), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: spaceXs),
          Text(orderItemsLabel(o), style: TextStyle(color: textPrimary, fontSize: 14, height: 1.4)),
          if (((o['note'] as String?) ?? '').isNotEmpty)
            Text('"${o['note']}"', style: TextStyle(color: textSecondary, fontSize: 13, fontStyle: FontStyle.italic)),
          const SizedBox(height: spaceXs),
          Row(children: [
            Text('₪${((o['total'] as num?) ?? 0).round()}', style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(width: spaceXs),
            if (status != kOrderCancelled) schoolTag(pay.$1, pay.$2),
            const Spacer(),
            if (phone.isNotEmpty) ...[
              IconButton(visualDensity: VisualDensity.compact, tooltip: tr('התקשר', 'Call'),
                onPressed: () => openExternalLink(context, Uri.parse('tel:$phone')), icon: Icon(Icons.phone_rounded, size: 20, color: accentGreen)),
              IconButton(visualDensity: VisualDensity.compact, tooltip: 'WhatsApp',
                onPressed: () => openExternalLink(context, waLink(phone, tr('היי {name}, ההזמנה שלך מהחנות מוכנה לאיסוף', 'Hi {name}, your store order is ready to pick up'), name: (o['userName'] as String?) ?? '')),
                icon: const Icon(Icons.chat_rounded, size: 20, color: Color(0xFF25D366))),
            ],
          ]),
          if (!widget.readOnly && (open || status == kOrderPicked)) ...[
            const SizedBox(height: spaceXs),
            Row(children: [
              if (status == kOrderNew) action('store_order_ready', Icons.check_rounded, tr('מוכנה', 'Ready'), accentGreen, () => _set(kOrderReady)),
              if (status == kOrderReady) action('store_order_picked', Icons.shopping_bag_rounded, tr('נאספה', 'Picked up'), accentGreen, () => _set(kOrderPicked)),
              if (open || o['paymentStatus'] != kPayPaid) ...[
                const SizedBox(width: spaceXs),
                action('store_order_pay', Icons.payments_outlined, tr('תשלום', 'Payment'), colorInfo, () => openPaymentSheetFor(context, _ref)),
              ],
              if (open) ...[
                const SizedBox(width: spaceXs),
                action('store_order_cancel', Icons.close_rounded, tr('בטל', 'Cancel'), colorError, () => _set(kOrderCancelled)),
              ],
            ]),
          ],
        ]),
      ),
    );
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
        if (!snap.hasData) return appLoading();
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
        return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
          padding: const EdgeInsets.all(spaceMd),
          children: [
            AdaptiveGrid(children: [
              adminStatTile('₪${todayTotal.round()}', tr('היום', 'Today'), Icons.today_rounded, accentGreen),
              adminStatTile('₪${monthTotal.round()}', tr('החודש', 'This month'), Icons.calendar_month_rounded, accentTeal),
              adminStatTile('₪${monthPaid.round()}', tr('נגבה החודש', 'Collected this month'), Icons.payments_rounded, colorInfo),
              adminStatTile('₪${unpaid.round()}', tr('עוד לא שולם', 'Still unpaid'), Icons.money_off_rounded, colorError),
            ]),
            const SizedBox(height: spaceLg),
            choiceLabel(tr('לפי יום (14 ימים)', 'By day (14 days)')),
            for (final d in days)
              Builder(builder: (_) {
                final next = d.add(const Duration(days: 1));
                final total = sumWhere((t) => !t.isBefore(d) && t.isBefore(next));
                final count = orders.where((o) {
                  final t = orderTime(o);
                  return t != null && !t.isBefore(d) && t.isBefore(next);
                }).length;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(children: [
                    SizedBox(width: 90, child: Text('${dayShort(d.weekday)} ${d.day}/${d.month}', style: TextStyle(color: textSecondary))),
                    Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(
                      value: monthTotal <= 0 ? 0 : (total / (monthTotal > 0 ? monthTotal : 1)).clamp(0.0, 1.0).toDouble(),
                      minHeight: 10, backgroundColor: borderColor, color: accentGreen))),
                    SizedBox(width: 110, child: Text(count == 0 ? '—' : tr('₪${total.round()} · $count', '₪${total.round()} · $count'),
                      textAlign: TextAlign.end, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w700))),
                  ]),
                );
              }),
          ],
        )));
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
        if (snap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
        if (!snap.hasData) return appLoading();
        final docs = snap.data!.docs.toList()
          ..sort((a, b) => ((a.data()['name'] as String?) ?? '').compareTo((b.data()['name'] as String?) ?? ''));
        if (docs.isEmpty) {
          return appEmptyState(icon: Icons.checkroom_rounded, title: tr('עוד אין מוצרים', 'No products yet'),
            subtitle: tr('הוסף חולצה או גופייה עם תמונה, מחיר ומידות.', 'Add a shirt or tank top with a photo, price and sizes.'));
        }
        return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
          padding: const EdgeInsets.fromLTRB(spaceMd, spaceMd, spaceMd, 96),
          children: [
            AdaptiveGrid(children: [
              for (final d in docs)
                Semantics(identifier: 'store_product_${d.id}', button: true, container: true, child: Material(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(radiusXl),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(radiusXl),
                    onTap: readOnly ? null : () => navigateTo(context, StoreProductEditScreen(venueId: venueId, id: d.id, data: d.data())),
                    child: Opacity(
                      opacity: d.data()['active'] == false ? 0.55 : 1,
                      child: Container(
                        padding: const EdgeInsets.all(spaceSm),
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
                        child: Row(children: [
                          ClipRRect(borderRadius: BorderRadius.circular(radiusMd), child: SizedBox(width: 64, height: 64,
                            child: ((d.data()['photoUrl'] as String?) ?? '').isEmpty
                                ? Container(color: bgSecondary, child: Icon(Icons.checkroom_rounded, color: textTertiary))
                                : courtPhoto(d.data()['photoUrl'] as String))),
                          const SizedBox(width: spaceSm),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text((d.data()['name'] as String?) ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w900)),
                            Text('₪${((d.data()['price'] as num?) ?? 0).round()} · ${storeCategoryLabel(d.data()['category'] as String? ?? '')}',
                              style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800, fontSize: 13)),
                            Text(stockLabel(d.data()), maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: d.data()['trackStock'] == true && totalStock(d.data()) == 0 ? colorError : textSecondary, fontSize: 12)),
                            if (d.data()['active'] == false) schoolTag(tr('לא פעיל', 'Inactive'), textSecondary),
                          ])),
                        ]),
                      ),
                    ),
                  ),
                )),
            ]),
          ],
        )));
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
      backgroundColor: cardColor,
      title: Text(tr('מידה', 'Size'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: appTextField(controller: ctrl, label: tr('למשל 10-12 או 42', 'e.g. 10-12 or 42'), identifier: 'store_size_new', onSubmitted: (x) => Navigator.pop(ctx, x)),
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
      backgroundColor: bgColor,
      appBar: schoolAppBar(_isNew ? tr('מוצר חדש', 'New product') : tr('עריכת מוצר', 'Edit product'), 'store_product_edit_screen'),
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Form(
        key: _formKey,
        child: ListView(padding: const EdgeInsets.all(spaceMd), children: [
          Center(child: Semantics(identifier: 'store_product_photo', button: true, container: true, child: InkWell(
            borderRadius: BorderRadius.circular(radiusLg),
            onTap: _uploading ? null : () async {
              setState(() => _uploading = true);
              try {
                final url = await pickStorePhoto(widget.venueId);
                if (url != null && mounted) setState(() => _photoUrl = url);
              } catch (e) {
                if (mounted) showAppError(this.context, e);
              }
              if (mounted) setState(() => _uploading = false);
            },
            child: ClipRRect(borderRadius: BorderRadius.circular(radiusLg), child: Container(
              width: 160, height: 160, color: bgSecondary,
              child: _uploading ? Center(child: CircularProgressIndicator(color: accentGreen))
                  : _photoUrl.isEmpty ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.add_a_photo_rounded, color: textSecondary, size: 36),
                      const SizedBox(height: 6),
                      Text(tr('תמונה', 'Photo'), style: TextStyle(color: textSecondary)),
                    ])
                  : courtPhoto(_photoUrl),
            )),
          ))),
          const SizedBox(height: spaceMd),
          appTextField(controller: _name, label: tr('שם המוצר, למשל חולצת המועדון', 'Name, e.g. club shirt'), icon: Icons.checkroom_rounded,
            identifier: 'store_product_name', validator: (v) => (v ?? '').trim().isEmpty ? tr('כתוב שם', 'Enter a name') : null),
          const SizedBox(height: spaceSm),
          appTextField(controller: _price, label: tr('מחיר (₪)', 'Price (₪)'), icon: Icons.payments_outlined, keyboardType: TextInputType.number,
            identifier: 'store_product_price', validator: (v) {
              final n = int.tryParse((v ?? '').trim());
              return n == null || n < 0 ? tr('כתוב מחיר במספרים', 'Enter a number') : null;
            }),
          const SizedBox(height: spaceSm),
          schoolMultiline(_desc, tr('תיאור (לא חובה): בד, צבע...', 'Description (optional): fabric, colour...'), 'store_product_desc'),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('סוג', 'Category')),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in kStoreCategories)
              ChoiceChip(
                selected: _category == c,
                onSelected: (_) => setState(() => _category = c),
                label: Text(storeCategoryLabel(c)),
                showCheckmark: false,
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                labelStyle: TextStyle(color: _category == c ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                side: BorderSide(color: _category == c ? accentGreen : borderColor),
              ),
          ]),
          const SizedBox(height: spaceLg),
          choiceLabel(tr('מידות (בלי מידות = מידה אחת)', 'Sizes (none = one size)')),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in {...kSizePresets, ..._sizes})
              FilterChip(
                selected: _sizes.contains(s),
                onSelected: (v) => setState(() {
                  if (v) {
                    _sizes.add(s);
                    _sizes.sort((a, b) {
                      final ia = kSizePresets.indexOf(a), ib = kSizePresets.indexOf(b);
                      return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
                    });
                  } else {
                    _sizes.remove(s);
                  }
                }),
                label: Text(s),
                showCheckmark: false,
                selectedColor: accentGreen,
                backgroundColor: cardColor,
                labelStyle: TextStyle(color: _sizes.contains(s) ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                side: BorderSide(color: _sizes.contains(s) ? accentGreen : borderColor),
              ),
            ActionChip(onPressed: _addSize, avatar: Icon(Icons.add_rounded, size: 18, color: accentGreen), label: Text(tr('אחרת', 'Other')),
              backgroundColor: cardColor, side: BorderSide(color: accentGreen.withValues(alpha: 0.6)),
              labelStyle: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: spaceLg),
          schoolSwitch('store_product_track', _track, (v) => setState(() => _track = v),
            tr('לנהל מלאי', 'Track stock'), tr('כשנגמר, אי אפשר להזמין את המידה הזו', "When it runs out, that size can't be ordered")),
          if (_track) ...[
            const SizedBox(height: spaceSm),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in stockKeys)
                SizedBox(width: 110, child: appTextField(
                  controller: _stockCtrl(k),
                  label: k == '_' ? tr('כמה במלאי', 'In stock') : tr('מידה $k', 'Size $k'),
                  keyboardType: TextInputType.number,
                  identifier: 'store_stock_$k',
                )),
            ]),
          ],
          const SizedBox(height: spaceLg),
          schoolSwitch('store_product_active', _active, (v) => setState(() => _active = v),
            tr('פעיל', 'Active'), tr('מוצר לא פעיל לא מוצג בחנות', "An inactive product isn't shown in the store")),
          const SizedBox(height: spaceLg),
          appPrimaryButton(
            label: _busy ? tr('שומר...', 'Saving...') : tr('שמור', 'Save'),
            icon: _busy ? null : Icons.check_rounded,
            onPressed: _busy || _uploading ? null : _save,
            identifier: 'store_product_save',
          ),
          if (!_isNew) ...[
            const SizedBox(height: spaceSm),
            Semantics(identifier: 'store_product_delete', button: true, container: true, child: TextButton.icon(
              onPressed: _busy ? null : _delete,
              icon: Icon(Icons.delete_outline, color: colorError),
              label: Text(tr('מחק מוצר', 'Delete product'), style: TextStyle(color: colorError, fontWeight: FontWeight.w800)),
            )),
          ],
          const SizedBox(height: spaceXl),
        ]),
      ))),
    );
  }
}
