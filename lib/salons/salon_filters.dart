import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../models/salon.dart';

enum SortBy {
  recommended('Recommended', Icons.auto_awesome_rounded),
  nearest('Nearest first', Icons.near_me_rounded),
  lowestPrice('Lowest price', Icons.currency_rupee_rounded),
  topRated('Highest rated', Icons.star_rounded),
  leastWait('Shortest wait', Icons.hourglass_bottom_rounded),
  mostChairs('Most free chairs', Icons.event_seat_rounded);

  const SortBy(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Premium or budget, judged from the salon's own prices.
enum ShopType {
  any('Any'),
  premium('Premium'),
  budget('Budget Friendly');

  const ShopType(this.label);
  final String label;
}

/// A service people filter by, matched against the salon's menu by keywords.
enum ServiceTag {
  haircut('Haircut', Icons.content_cut_rounded, ['cut']),
  beard('Beard Trim', Icons.face_retouching_natural, ['beard']),
  shave('Shave', Icons.face_rounded, ['shave']),
  hairColor('Hair Color', Icons.brush_rounded, ['colour', 'color', 'keratin']),
  facial('Facial', Icons.spa_outlined, ['facial']),
  hairSpa('Hair Spa', Icons.water_drop_outlined, ['hair spa']),
  hairWash('Hair Wash', Icons.shower_outlined, ['wash']),
  waxing('Waxing', Icons.cleaning_services_outlined, ['wax']),
  massage('Massage', Icons.self_improvement_rounded, ['massage']),
  nails('Nails', Icons.back_hand_outlined, ['manicure', 'pedicure', 'nail']),
  makeup('Makeup', Icons.auto_fix_high_rounded, ['makeup', 'threading']);

  const ServiceTag(this.label, this.icon, this.keywords);

  final String label;
  final IconData icon;
  final List<String> keywords;

  bool matches(Service s) {
    final name = s.name.toLowerCase();
    return keywords.any(name.contains);
  }

  bool offeredBy(Salon s) => s.services.any(matches);

  /// The tag for a service, for its icon; null when none fits.
  static ServiceTag? of(Service s) =>
      ServiceTag.values.where((t) => t.matches(s)).firstOrNull;
}

enum Feature {
  liveChair('Live chair available'),
  openNow('Open now'),
  availableToday('Free slot today'),
  offers('Special offers'),
  walkIn('Walk-in available'),
  ac('AC shop'),
  homeService('Home service'),
  womenFriendly('Women friendly'),
  parking('Parking available'),
  cardUpi('Card / UPI');

  const Feature(this.label);
  final String label;
}

/// Upper end of the price slider; the slider's top value means "and above".
const double kMaxPrice = 2000;

/// What a filter needs to know about a salon beyond its own data.
class FilterContext {
  const FilterContext({
    required this.now,
    required this.wait,
    required this.taken,
  });

  final DateTime now;

  /// Walk-in wait in minutes, or null when not taking walk-ins.
  final int? Function(Salon) wait;

  /// Start times already booked today, by salon.
  final Map<int, Set<DateTime>> taken;
}

/// Everything the "Filter Shops" sheet can set. Immutable.
class SalonFilters {
  const SalonFilters({
    this.sort = SortBy.recommended,
    this.maxKm,
    this.minRating,
    this.services = const {},
    this.category,
    this.shopType = ShopType.any,
    this.price = const RangeValues(0, kMaxPrice),
    this.features = const {},
    this.maxWait,
  });

  final SortBy sort;
  final double? maxKm; // null = any distance
  final double? minRating; // null = any rating
  final Set<ServiceTag> services;
  final SalonCategory? category; // null = all
  final ShopType shopType;

  /// With [services] chosen, each chosen service's price must fall in this
  /// range; otherwise the salon's starting price must.
  final RangeValues price;
  final Set<Feature> features;
  final int? maxWait; // minutes; null = any

  static const none = SalonFilters();

  bool get priceIsAny => price.start <= 0 && price.end >= kMaxPrice;

  /// How many filters are set (sorting is not a filter).
  int get activeCount =>
      (maxKm != null ? 1 : 0) +
      (minRating != null ? 1 : 0) +
      services.length +
      (category != null ? 1 : 0) +
      (shopType != ShopType.any ? 1 : 0) +
      (priceIsAny ? 0 : 1) +
      features.length +
      (maxWait != null ? 1 : 0);

  bool get isEmpty => activeCount == 0 && sort == SortBy.recommended;

  SalonFilters copyWith({
    SortBy? sort,
    double? Function()? maxKm,
    double? Function()? minRating,
    Set<ServiceTag>? services,
    SalonCategory? Function()? category,
    ShopType? shopType,
    RangeValues? price,
    Set<Feature>? features,
    int? Function()? maxWait,
  }) => SalonFilters(
    sort: sort ?? this.sort,
    maxKm: maxKm != null ? maxKm() : this.maxKm,
    minRating: minRating != null ? minRating() : this.minRating,
    services: services ?? this.services,
    category: category != null ? category() : this.category,
    shopType: shopType ?? this.shopType,
    price: price ?? this.price,
    features: features ?? this.features,
    maxWait: maxWait != null ? maxWait() : this.maxWait,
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

  bool _priceFits(int p) =>
      p >= price.start && (price.end >= kMaxPrice || p <= price.end);

  bool matches(Salon s, FilterContext c) {
    if (maxKm != null && s.distance > maxKm! * 1000) return false;
    if (minRating != null && s.rating < minRating!) return false;
    if (category != null && s.category != category) return false;

    // Services, priced by the chosen services themselves when there are any.
    for (final t in services) {
      final offered = s.services.where(t.matches);
      if (offered.isEmpty) return false;
      if (!priceIsAny && !offered.any((e) => _priceFits(e.price))) {
        return false;
      }
    }
    final min = s.minPrice;
    if (services.isEmpty && !priceIsAny) {
      if (min == null || !_priceFits(min)) return false;
    }

    switch (shopType) {
      case ShopType.any:
        break;
      case ShopType.premium:
        if (!s.type.toLowerCase().contains('premium') && (min ?? 0) < 500) {
          return false;
        }
      case ShopType.budget:
        if (min == null || min > 250) return false;
    }

    final live = s.isOpen(c.now) && !s.allChairsOnBreak;
    if (maxWait != null) {
      final w = c.wait(s);
      if (w == null || w > maxWait!) return false;
    }
    for (final f in features) {
      final ok = switch (f) {
        Feature.liveChair => live && s.freeChairs > 0,
        Feature.openNow => s.isOpen(c.now),
        Feature.availableToday =>
          s.chairs.isNotEmpty &&
              s
                  .slotsToday(c.now, c.taken[s.id] ?? const {})
                  .any((slot) => !slot.taken),
        Feature.offers => s.offers.any((o) => o.isLive(c.now)),
        Feature.walkIn => s.amenities.contains(Amenity.walkIn),
        Feature.ac => s.amenities.contains(Amenity.ac),
        Feature.homeService => s.amenities.contains(Amenity.homeService),
        Feature.womenFriendly => s.category != SalonCategory.male,
        Feature.parking => s.amenities.contains(Amenity.parking),
        Feature.cardUpi => s.amenities.contains(Amenity.cardUpi),
      };
      if (!ok) return false;
    }
    return true;
  }

  void sortList(List<Salon> list, FilterContext c) {
    int byDistance(Salon a, Salon b) => a.distance.compareTo(b.distance);
    int then(int first, Salon a, Salon b) =>
        first != 0 ? first : byDistance(a, b);
    int waitOf(Salon s) => c.wait(s) ?? 9999;
    switch (sort) {
      case SortBy.recommended:
        double score(Salon s) {
          final w = c.wait(s);
          return s.rating * 2 -
              s.distance / 1000 * 0.6 +
              (w == null ? -2 : (w == 0 ? 1.5 : -math.min(w, 60) / 30)) +
              (s.freeChairs > 0 ? 1 : 0);
        }
        list.sort((a, b) => then(score(b).compareTo(score(a)), a, b));
      case SortBy.nearest:
        list.sort(byDistance);
      case SortBy.leastWait:
        list.sort((a, b) => then(waitOf(a).compareTo(waitOf(b)), a, b));
      case SortBy.topRated:
        list.sort((a, b) => then(b.rating.compareTo(a.rating), a, b));
      case SortBy.lowestPrice:
        int priceOf(Salon s) => s.minPrice ?? 1 << 30;
        list.sort((a, b) => then(priceOf(a).compareTo(priceOf(b)), a, b));
      case SortBy.mostChairs:
        int free(Salon s) =>
            s.isOpen(c.now) && !s.allChairsOnBreak ? s.freeChairs : -1;
        list.sort((a, b) => then(free(b).compareTo(free(a)), a, b));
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

/// One removable chip per active filter, for the results screen.
List<(String, SalonFilters)> activeFilterChips(SalonFilters f) => [
  if (f.features.contains(Feature.liveChair))
    ('Live', f.toggleFeature(Feature.liveChair)),
  if (f.maxKm != null) (fmtKm(f.maxKm!), f.copyWith(maxKm: () => null)),
  if (f.minRating != null)
    ('${fmtRating(f.minRating!)} rating', f.copyWith(minRating: () => null)),
  if (f.category != null) (f.category!.label, f.copyWith(category: () => null)),
  if (f.shopType != ShopType.any)
    (f.shopType.label, f.copyWith(shopType: ShopType.any)),
  for (final t in f.services) (t.label, f.toggleService(t)),
  if (!f.priceIsAny)
    (fmtPrice(f.price), f.copyWith(price: const RangeValues(0, kMaxPrice))),
  if (f.maxWait != null)
    ('Wait < ${f.maxWait} min', f.copyWith(maxWait: () => null)),
  for (final x in f.features)
    if (x != Feature.liveChair) (x.label, f.toggleFeature(x)),
];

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
    showDragHandle: false,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
  bool _allServices = false;

  static const _distances = <double?>[null, 1, 3, 5, 10];
  static const _ratings = <double?>[null, 4.5, 4.0, 3.5];
  static const _waits = <int?>[null, 10, 20, 30];
  static const _priceBands = <(String, RangeValues)>[
    ('Any', RangeValues(0, kMaxPrice)),
    ('₹0–199', RangeValues(0, 199)),
    ('₹200–399', RangeValues(200, 399)),
    ('₹400–699', RangeValues(400, 699)),
    ('₹700+', RangeValues(700, kMaxPrice)),
  ];

  void _set(SalonFilters f) => setState(() => _f = f);

  @override
  Widget build(BuildContext context) {
    final count = widget.countFor(_f);
    final tags = _allServices
        ? ServiceTag.values
        : ServiceTag.values.take(4).toList();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.92,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scroll) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 44,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, AppSpacing.s, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(context),
                ),
                Expanded(
                  child: Text(
                    'Filter Shops',
                    textAlign: TextAlign.center,
                    style: AppText.display(19),
                  ),
                ),
                TextButton(
                  onPressed: _f.isEmpty ? null : () => _set(SalonFilters.none),
                  child: const Text('Reset'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m + 4,
                0,
                AppSpacing.m + 4,
                AppSpacing.l,
              ),
              children: [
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
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: [
                    for (final t in tags)
                      _serviceTile(t, _f.services.contains(t)),
                    if (!_allServices)
                      _moreTile(() => setState(() => _allServices = true)),
                  ],
                ),
                _section('Salon Category'),
                _wrap([
                  _pill(
                    'All',
                    _f.category == null,
                    () => _set(_f.copyWith(category: () => null)),
                  ),
                  for (final c in SalonCategory.values)
                    _pill(
                      c.label,
                      _f.category == c,
                      () => _set(_f.copyWith(category: () => c)),
                    ),
                ]),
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
                const SizedBox(height: AppSpacing.s),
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
                    _f.services.isEmpty
                        ? '${fmtPrice(_f.price)} · starting price'
                        : '${fmtPrice(_f.price)} · price of '
                              '${_f.services.map((t) => t.label).join(', ')}',
                    textAlign: TextAlign.center,
                    style: AppText.muted,
                  ),
                ),
                _section('Waiting Time'),
                _wrap([
                  for (final w in _waits)
                    _pill(
                      w == null ? 'Any' : 'Under $w min',
                      _f.maxWait == w,
                      () => _set(_f.copyWith(maxWait: () => w)),
                      icon: w == null ? null : Icons.timer_outlined,
                    ),
                ]),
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
                _section('Sort By'),
                _wrap([
                  for (final s in SortBy.values)
                    _pill(
                      s.label,
                      _f.sort == s,
                      () => _set(_f.copyWith(sort: s)),
                      icon: s.icon,
                    ),
                ]),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.m + 4,
              AppSpacing.s + 4,
              AppSpacing.m + 4,
              AppSpacing.m,
            ),
            decoration: const BoxDecoration(
              color: AppColors.surface,
              boxShadow: AppColors.cardShadow,
            ),
            child: SafeArea(
              top: false,
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  onPressed: () => Navigator.pop(context, _f),
                  child: Text(
                    count == 0
                        ? 'Apply Filters · no shops match'
                        : 'Apply Filters · $count shop${count == 1 ? '' : 's'}'
                              '${_f.activeCount > 0 ? ' · ${_f.activeCount} filters' : ''}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.l - 4, bottom: 10),
    child: Text(title, style: AppText.display(16)),
  );

  Widget _wrap(List<Widget> children) =>
      Wrap(spacing: AppSpacing.s, runSpacing: AppSpacing.s, children: children);

  Widget _pill(
    String label,
    bool selected,
    VoidCallback onTap, {
    IconData? icon,
  }) => BrandPill(label: label, selected: selected, onTap: onTap, icon: icon);

  Widget _serviceTile(ServiceTag t, bool selected) => _tile(
    icon: t.icon,
    label: t.label,
    selected: selected,
    onTap: () => _set(_f.toggleService(t)),
  );

  Widget _moreTile(VoidCallback onTap) => _tile(
    icon: Icons.more_horiz_rounded,
    label: 'More',
    selected: false,
    onTap: onTap,
  );

  Widget _tile({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 72,
          height: 74,
          decoration: BoxDecoration(
            color: selected ? AppColors.tint : AppColors.surface,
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
                icon,
                color: selected ? AppColors.gold : AppColors.textPrimary,
              ),
              const SizedBox(height: 5),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.gold : AppColors.textPrimary,
                ),
              ),
            ],
          ),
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
            checkColor: Colors.white,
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

/// A rounded choice pill: red when selected, outlined white otherwise.
class BrandPill extends StatelessWidget {
  const BrandPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.trailing,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final IconData? trailing;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppColors.textPrimary;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.gold : AppColors.surface,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? AppColors.gold : AppColors.divider,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 16,
                    color: selected
                        ? Colors.white
                        : (icon == Icons.star_rounded
                              ? AppColors.star
                              : AppColors.textSecondary),
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 3),
                  Icon(trailing, size: 16, color: fg),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
