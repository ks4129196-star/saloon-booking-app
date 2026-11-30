import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../models/salon.dart';

enum SortBy { nearest, leastWait, topRated, lowestPrice }

extension SortByLabel on SortBy {
  String get label => switch (this) {
    SortBy.nearest => 'Nearest',
    SortBy.leastWait => 'Least wait',
    SortBy.topRated => 'Top rated',
    SortBy.lowestPrice => 'Lowest price',
  };
}

enum ShopType { any, premium, budget, men, women, unisex }

extension ShopTypeLabel on ShopType {
  String get label => switch (this) {
    ShopType.any => 'Any',
    ShopType.premium => 'Premium',
    ShopType.budget => 'Budget Friendly',
    ShopType.men => 'Men',
    ShopType.women => 'Women',
    ShopType.unisex => 'Unisex',
  };
}

/// A service people filter by, matched against the salon's menu by keywords.
enum ServiceTag {
  haircut('Haircut', Icons.content_cut_rounded, ['cut']),
  beard('Beard Trim', Icons.face_retouching_natural, ['beard']),
  shave('Shave', Icons.face_rounded, ['shave']),
  hairColor('Hair Color', Icons.brush_rounded, ['colour', 'color', 'keratin']),
  facial('Facial', Icons.spa_outlined, ['facial']),
  spa('Spa', Icons.self_improvement_rounded, ['spa', 'massage']),
  nails('Nails', Icons.back_hand_outlined, ['manicure', 'pedicure', 'nail']),
  makeup('Makeup', Icons.auto_fix_high_rounded, ['makeup', 'threading']);

  const ServiceTag(this.label, this.icon, this.keywords);

  final String label;
  final IconData icon;
  final List<String> keywords;

  bool offeredBy(Salon s) => s.services.any((e) {
    final name = e.name.toLowerCase();
    return keywords.any(name.contains);
  });
}

enum Feature {
  liveChair('Live chair available'),
  openNow('Open now'),
  lowWait('Wait under 15 min'),
  walkIn('Walk-in available'),
  ac('AC shop'),
  homeService('Home service'),
  womenFriendly('Women friendly'),
  parking('Parking');

  const Feature(this.label);
  final String label;
}

/// Upper end of the price slider; the slider's top value means "and above".
const double kMaxPrice = 2000;

/// Everything the "Filter Shops" sheet can set. Immutable.
class SalonFilters {
  const SalonFilters({
    this.sort = SortBy.nearest,
    this.maxKm,
    this.minRating,
    this.services = const {},
    this.shopType = ShopType.any,
    this.price = const RangeValues(0, kMaxPrice),
    this.features = const {},
  });

  final SortBy sort;
  final double? maxKm; // null = any distance
  final double? minRating; // null = any rating
  final Set<ServiceTag> services;
  final ShopType shopType;
  final RangeValues price; // starting price of the salon's menu
  final Set<Feature> features;

  static const none = SalonFilters();

  bool get priceIsAny => price.start <= 0 && price.end >= kMaxPrice;

  /// How many filters are set (shown on the filter button badge).
  int get activeCount =>
      (sort != SortBy.nearest ? 1 : 0) +
      (maxKm != null ? 1 : 0) +
      (minRating != null ? 1 : 0) +
      services.length +
      (shopType != ShopType.any ? 1 : 0) +
      (priceIsAny ? 0 : 1) +
      features.length;

  bool get isEmpty => activeCount == 0;

  SalonFilters copyWith({
    SortBy? sort,
    double? Function()? maxKm,
    double? Function()? minRating,
    Set<ServiceTag>? services,
    ShopType? shopType,
    RangeValues? price,
    Set<Feature>? features,
  }) => SalonFilters(
    sort: sort ?? this.sort,
    maxKm: maxKm != null ? maxKm() : this.maxKm,
    minRating: minRating != null ? minRating() : this.minRating,
    services: services ?? this.services,
    shopType: shopType ?? this.shopType,
    price: price ?? this.price,
    features: features ?? this.features,
  );

  SalonFilters toggleFeature(Feature f) => copyWith(
    features: features.contains(f)
        ? ({...features}..remove(f))
        : {...features, f},
  );

  SalonFilters toggleService(ServiceTag t) => copyWith(
    services: services.contains(t)
        ? ({...services}..remove(t))
        : {...services, t},
  );

  /// [wait] is the walk-in wait in minutes, or null when not taking walk-ins.
  bool matches(Salon s, DateTime now, int? Function(Salon) wait) {
    if (maxKm != null && s.distance > maxKm! * 1000) return false;
    if (minRating != null && s.rating < minRating!) return false;
    if (!services.every((t) => t.offeredBy(s))) return false;

    final min = s.minPrice;
    if (!priceIsAny) {
      if (min == null) return false;
      if (min < price.start) return false;
      if (price.end < kMaxPrice && min > price.end) return false;
    }

    final type = s.type.toLowerCase();
    final tags = s.highlights.map((h) => h.toLowerCase()).toList();
    bool has(String word) => tags.any((h) => h.contains(word));
    final menOnly = has('men only') && !has('women only');
    final womenOnly = has('women only');

    switch (shopType) {
      case ShopType.any:
        break;
      case ShopType.premium:
        if (!type.contains('premium') && (min ?? 0) < 500) return false;
      case ShopType.budget:
        if (min == null || min > 250) return false;
      case ShopType.men:
        if (womenOnly) return false;
      case ShopType.women:
        if (menOnly) return false;
      case ShopType.unisex:
        if (!type.contains('unisex')) return false;
    }

    for (final f in features) {
      final ok = switch (f) {
        Feature.liveChair =>
          s.isOpen(now) && !s.allChairsOnBreak && s.freeChairs > 0,
        Feature.openNow => s.isOpen(now),
        Feature.lowWait => (wait(s) ?? 999) < 15,
        Feature.walkIn => s.isOpen(now) && !s.allChairsOnBreak,
        Feature.ac => tags.contains('ac') || has(' ac') || has('air'),
        Feature.homeService => has('home service'),
        Feature.womenFriendly => !menOnly,
        Feature.parking => has('parking'),
      };
      if (!ok) return false;
    }
    return true;
  }

  void sortList(List<Salon> list, int? Function(Salon) wait) {
    int byDistance(Salon a, Salon b) => a.distance.compareTo(b.distance);
    switch (sort) {
      case SortBy.nearest:
        list.sort(byDistance);
      case SortBy.leastWait:
        list.sort((a, b) {
          final c = (wait(a) ?? 9999).compareTo(wait(b) ?? 9999);
          return c != 0 ? c : byDistance(a, b);
        });
      case SortBy.topRated:
        list.sort((a, b) {
          final c = b.rating.compareTo(a.rating);
          return c != 0 ? c : byDistance(a, b);
        });
      case SortBy.lowestPrice:
        list.sort((a, b) {
          final c = (a.minPrice ?? 1 << 30).compareTo(b.minPrice ?? 1 << 30);
          return c != 0 ? c : byDistance(a, b);
        });
    }
  }
}

String fmtKm(double km) => km < 1
    ? '${(km * 1000).round()} m'
    : '${km.toStringAsFixed(km % 1 == 0 ? 0 : 1)} km';

String fmtRating(double r) => '${r.toStringAsFixed(1)}+';

String fmtPrice(RangeValues p) {
  final lo = '₹${p.start.round()}';
  final hi = p.end >= kMaxPrice
      ? '₹${kMaxPrice.round()}+'
      : '₹${p.end.round()}';
  return '$lo – $hi';
}

/// Opens the "Filter Shops" sheet. Returns the new filters, or null if the
/// sheet was dismissed. [countFor] gives the number of results for a draft,
/// shown live on the apply button.
Future<SalonFilters?> showFilterSheet(
  BuildContext context, {
  required SalonFilters initial,
  required int Function(SalonFilters) countFor,
}) {
  return showModalBottomSheet<SalonFilters>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
    ),
    builder: (_) => _FilterSheet(initial: initial, countFor: countFor),
  );
}

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({required this.initial, required this.countFor});

  final SalonFilters initial;
  final int Function(SalonFilters) countFor;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late SalonFilters _f = widget.initial;

  static const _distances = <double?>[null, 1, 3, 5, 10];
  static const _ratings = <double?>[null, 4.5, 4.0, 3.5];
  static const _priceBands = <(String, RangeValues)>[
    ('Any', RangeValues(0, kMaxPrice)),
    ('Under ₹400', RangeValues(0, 400)),
    ('₹400–699', RangeValues(400, 700)),
    ('₹700+', RangeValues(700, kMaxPrice)),
  ];

  void _set(SalonFilters f) => setState(() => _f = f);

  @override
  Widget build(BuildContext context) {
    final count = widget.countFor(_f);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          const SizedBox(height: AppSpacing.s),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, AppSpacing.s, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
                const Expanded(
                  child: Text(
                    'Filter Shops',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: _f.isEmpty ? null : () => _set(SalonFilters.none),
                  child: const Text('Reset'),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.divider),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.s,
                AppSpacing.m,
                AppSpacing.l,
              ),
              children: [
                _section('Sort by'),
                _wrap([
                  for (final s in SortBy.values)
                    _pill(
                      s.label,
                      _f.sort == s,
                      () => _set(_f.copyWith(sort: s)),
                    ),
                ]),
                _section('Distance'),
                _wrap([
                  for (final d in _distances)
                    _pill(
                      d == null ? 'Any' : fmtKm(d),
                      _f.maxKm == d,
                      () => _set(_f.copyWith(maxKm: () => d)),
                    ),
                ]),
                _section('Rating'),
                _wrap([
                  for (final r in _ratings)
                    _pill(
                      r == null ? 'Any' : fmtRating(r),
                      _f.minRating == r,
                      () => _set(_f.copyWith(minRating: () => r)),
                      icon: r == null ? null : Icons.star_rounded,
                    ),
                ]),
                _section('Services'),
                SizedBox(
                  height: 84,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: ServiceTag.values.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: AppSpacing.s),
                    itemBuilder: (_, i) {
                      final t = ServiceTag.values[i];
                      return _serviceTile(t, _f.services.contains(t));
                    },
                  ),
                ),
                _section('Shop Type'),
                _wrap([
                  for (final t in ShopType.values)
                    _pill(
                      t.label,
                      _f.shopType == t,
                      () => _set(_f.copyWith(shopType: t)),
                    ),
                ]),
                _section('Price Range'),
                _wrap([
                  for (final (label, range) in _priceBands)
                    _pill(
                      label,
                      _f.price == range,
                      () => _set(_f.copyWith(price: range)),
                    ),
                ]),
                RangeSlider(
                  values: _f.price,
                  min: 0,
                  max: kMaxPrice,
                  divisions: 40,
                  activeColor: AppColors.gold,
                  inactiveColor: AppColors.divider,
                  labels: RangeLabels(
                    '₹${_f.price.start.round()}',
                    _f.price.end >= kMaxPrice
                        ? '₹${kMaxPrice.round()}+'
                        : '₹${_f.price.end.round()}',
                  ),
                  onChanged: (v) => _set(_f.copyWith(price: v)),
                ),
                Center(
                  child: Text(
                    'Starting price ${fmtPrice(_f.price)}',
                    style: AppText.muted,
                  ),
                ),
                _section('Features'),
                LayoutBuilder(
                  builder: (context, c) {
                    final w = (c.maxWidth - AppSpacing.s) / 2;
                    return Wrap(
                      spacing: AppSpacing.s,
                      children: [
                        for (final f in Feature.values)
                          SizedBox(width: w, child: _checkbox(f)),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.m,
              AppSpacing.s,
              AppSpacing.m,
              AppSpacing.m,
            ),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: () => Navigator.pop(context, _f),
                child: Text(
                  count == 0
                      ? 'No shops match – apply anyway'
                      : 'Apply Filters  •  $count shop${count == 1 ? '' : 's'}',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.m, bottom: AppSpacing.s),
    child: Text(
      title,
      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
    ),
  );

  Widget _wrap(List<Widget> children) =>
      Wrap(spacing: AppSpacing.s, runSpacing: AppSpacing.s, children: children);

  Widget _pill(
    String label,
    bool selected,
    VoidCallback onTap, {
    IconData? icon,
  }) {
    return ChoiceChip(
      avatar: icon == null
          ? null
          : Icon(
              icon,
              size: 16,
              color: selected ? AppColors.onGold : AppColors.warning,
            ),
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      labelStyle: TextStyle(
        color: selected ? AppColors.onGold : AppColors.textPrimary,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(
        color: selected ? Colors.transparent : AppColors.divider,
      ),
      onSelected: (_) => onTap(),
    );
  }

  Widget _serviceTile(ServiceTag t, bool selected) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _set(_f.toggleService(t)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 76,
        decoration: BoxDecoration(
          color: selected
              ? AppColors.gold.withValues(alpha: 0.15)
              : AppColors.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppColors.gold : AppColors.divider,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              t.icon,
              color: selected ? AppColors.gold : AppColors.textPrimary,
            ),
            const SizedBox(height: 6),
            Text(
              t.label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.1,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? AppColors.gold : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkbox(Feature f) {
    final on = _f.features.contains(f);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _set(_f.toggleFeature(f)),
      child: Row(
        children: [
          Checkbox(
            value: on,
            activeColor: AppColors.gold,
            checkColor: AppColors.onGold,
            visualDensity: VisualDensity.compact,
            onChanged: (_) => _set(_f.toggleFeature(f)),
          ),
          Expanded(
            child: Text(
              f.label,
              style: const TextStyle(fontSize: 13.5),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
