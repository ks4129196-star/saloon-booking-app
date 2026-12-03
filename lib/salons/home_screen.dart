import 'package:material_ui/material_ui.dart';

import '../core/salon_visuals.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/salons_store.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import '../owner/manage_salons_screen.dart';
import '../queue/queue_widgets.dart';
import 'salon_detail_page.dart';
import 'salon_filters.dart';
import 'salon_results_screen.dart';

/// The customer home: logo, hero banner, search, popular services, salon
/// categories and the salons near you.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.profile,
    required this.onReloadProfile,
    this.onOpenBookings,
  });

  final Profile profile;
  final Future<void> Function() onReloadProfile;

  /// Switches the shell to the Bookings tab (bell icon).
  final VoidCallback? onOpenBookings;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _store = SalonsStore.instance;

  @override
  void initState() {
    super.initState();
    _store.ensureLoaded();
  }

  Future<void> _push(Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => screen),
    );
    if (mounted) _store.load();
  }

  void _openResults({
    SalonFilters filters = SalonFilters.none,
    bool search = false,
    bool openFilters = false,
  }) {
    _push(
      SalonResultsScreen(
        profile: widget.profile,
        initialFilters: filters,
        autofocusSearch: search,
        openFiltersFirst: openFilters,
      ),
    );
  }

  void _openSalon(Salon salon) =>
      _push(SalonDetailPage(salon: salon, profile: widget.profile));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            if (_store.loading && _store.salons.isEmpty) {
              return const Center(child: CircularProgressIndicator());
            }
            if (_store.error != null && _store.salons.isEmpty) {
              return ErrorView(message: _store.error!, onRetry: _store.refresh);
            }
            return RefreshIndicator(
              onRefresh: () async {
                await widget.onReloadProfile();
                await _store.refresh();
              },
              child: _content(DateTime.now()),
            );
          },
        ),
      ),
    );
  }

  Widget _content(DateTime now) {
    final near = [..._store.salons]
      ..sort((a, b) => a.distance.compareTo(b.distance));
    final profile = widget.profile;
    const pad = EdgeInsets.symmetric(horizontal: AppSpacing.m + 4);
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.l),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.m + 4,
            AppSpacing.m,
            AppSpacing.s,
            AppSpacing.s,
          ),
          child: Row(
            children: [
              const Expanded(child: BarberLiveLogo()),
              IconButton(
                tooltip: 'My bookings and queue updates',
                icon: Badge(
                  isLabelVisible: _store.myToken != null,
                  smallSize: 9,
                  backgroundColor: AppColors.gold,
                  child: const Icon(Icons.notifications_none_rounded, size: 28),
                ),
                onPressed: widget.onOpenBookings,
              ),
            ],
          ),
        ),
        Padding(
          padding: pad,
          child: Row(
            children: [
              Text(
                profile.isGuest
                    ? 'Hello there 👋'
                    : 'Hi, ${profile.displayName.split(' ').first} 👋',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              const Icon(
                Icons.location_on_rounded,
                size: 16,
                color: AppColors.gold,
              ),
              const SizedBox(width: 2),
              Text(
                _store.usingDemoLocation ? 'Demo location' : 'Near you',
                style: AppText.muted,
              ),
            ],
          ),
        ),
        if (_store.usingDemoLocation && _store.locationNote.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.m + 4,
              6,
              AppSpacing.m + 4,
              0,
            ),
            child: Text(
              _store.locationNote,
              style: const TextStyle(color: AppColors.warning, fontSize: 12),
            ),
          ),
        const SizedBox(height: AppSpacing.m),
        Padding(
          padding: pad,
          child: _HeroBanner(onBookNow: () => _openResults()),
        ),
        const SizedBox(height: AppSpacing.m),
        Padding(
          padding: pad,
          child: _SearchField(onTap: () => _openResults(search: true)),
        ),
        if (profile.isShopkeeper &&
            !_store.salons.any((s) => s.ownerId == profile.id)) ...[
          const SizedBox(height: AppSpacing.m),
          Padding(
            padding: pad,
            child: _SetUpSalonCard(
              onTap: () => _push(ManageSalonsScreen(profile: profile)),
            ),
          ),
        ],
        if (_store.myToken != null) ...[
          const SizedBox(height: AppSpacing.m),
          Padding(
            padding: pad,
            child: MyTokenCard(
              token: _store.myToken!,
              now: now,
              showSalon: true,
              onTap: () {
                final id = _store.myToken!.salonId;
                final salon = id == null ? null : _store.byId(id);
                if (salon != null) _openSalon(salon);
              },
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.l - 4),
        Padding(padding: pad, child: const SectionHeader('Popular Services')),
        const SizedBox(height: AppSpacing.s),
        SizedBox(
          height: 96,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: pad,
            children: [
              for (final tag in [
                ServiceTag.haircut,
                ServiceTag.beard,
                ServiceTag.shave,
              ])
                IconTile(
                  icon: tag.icon,
                  label: tag.label,
                  onTap: () => _openResults(
                    filters: SalonFilters.none.toggleService(tag),
                  ),
                ),
              IconTile(
                icon: Icons.workspace_premium_rounded,
                label: 'Premium',
                onTap: () => _openResults(
                  filters: SalonFilters.none.copyWith(
                    shopType: ShopType.premium,
                  ),
                ),
              ),
              for (final tag in [ServiceTag.hairColor, ServiceTag.facial])
                IconTile(
                  icon: tag.icon,
                  label: tag.label,
                  onTap: () => _openResults(
                    filters: SalonFilters.none.toggleService(tag),
                  ),
                ),
              IconTile(
                icon: Icons.grid_view_rounded,
                label: 'More',
                onTap: () => _openResults(openFilters: true),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.l - 4),
        Padding(padding: pad, child: const SectionHeader('Salon Categories')),
        const SizedBox(height: AppSpacing.s),
        Padding(
          padding: pad,
          child: Row(
            children: [
              for (final (i, c) in SalonCategory.values.indexed) ...[
                if (i > 0) const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: _CategoryCard(
                    category: c,
                    count: _store.salons.where((s) => s.category == c).length,
                    onTap: () => _openResults(
                      filters: SalonFilters.none.copyWith(category: () => c),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.l - 4),
        Padding(
          padding: pad,
          child: SectionHeader(
            'Near You',
            action: 'See All',
            onAction: () => _openResults(
              filters: SalonFilters.none.copyWith(sort: SortBy.nearest),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        if (near.isEmpty)
          const Padding(
            padding: EdgeInsets.all(AppSpacing.l),
            child: Center(
              child: Text(
                'No salons have been added yet.',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
          )
        else
          SizedBox(
            height: 276,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: pad,
              itemCount: near.length > 10 ? 10 : near.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.m),
              itemBuilder: (_, i) => NearYouCard(
                salon: near[i],
                now: now,
                onTap: () => _openSalon(near[i]),
              ),
            ),
          ),
      ],
    );
  }
}

class _HeroBanner extends StatelessWidget {
  const _HeroBanner({required this.onBookNow});

  final VoidCallback onBookNow;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 208,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.card + 2),
        boxShadow: AppColors.cardShadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: Image.asset(
              'assets/images/salon-cover-03.jpg',
              fit: BoxFit.cover,
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    const Color(0xFF171311).withValues(alpha: 0.94),
                    const Color(0xFF171311).withValues(alpha: 0.66),
                    const Color(0xFF171311).withValues(alpha: 0.12),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: 20,
            top: 20,
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 30,
              color: AppColors.gold.withValues(alpha: 0.9),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.m + 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'A BETTER SALON EXPERIENCE',
                  style: TextStyle(
                    color: Color(0xFFE8C9A0),
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Your next great\nlook starts here.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 25,
                    height: 1.15,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                  ),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: onBookNow,
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  label: const Text('Explore salons'),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Looks like a search box; opens the results screen with the keyboard up.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Search barber shops',
      child: Material(
        color: AppColors.surface,
        shape: const StadiumBorder(side: BorderSide(color: AppColors.divider)),
        elevation: 1.5,
        shadowColor: const Color(0x22000000),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            child: Row(
              children: [
                Icon(Icons.search_rounded, color: AppColors.textPrimary),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Search barber shops, services or area…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.count,
    required this.onTap,
  });

  final SalonCategory category;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = switch (category) {
      SalonCategory.male => Icons.man_rounded,
      SalonCategory.female => Icons.woman_rounded,
      SalonCategory.unisex => Icons.wc_rounded,
    };
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.divider, width: 0.7),
      ),
      elevation: 1,
      shadowColor: const Color(0x18000000),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  color: AppColors.tint,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: AppColors.gold, size: 23),
              ),
              const SizedBox(height: 7),
              Text(
                '${category.label} Salon',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 11.5,
                ),
              ),
              Text(
                '$count ${count == 1 ? 'place' : 'places'}',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The tall photo card in the Home "Near You" row.
class NearYouCard extends StatelessWidget {
  const NearYouCard({
    super.key,
    required this.salon,
    required this.now,
    required this.onTap,
  });

  final Salon salon;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final minPrice = salon.minPrice;
    return SizedBox(
      width: 258,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 152,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SalonPhoto(salon: salon, radius: 0),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.06),
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.38),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (salonIsLive(salon, now))
                      const Positioned(left: 10, top: 10, child: LiveBadge()),
                    Positioned(
                      right: 2,
                      top: 2,
                      child: FavoriteButton(salonId: salon.id, onPhoto: true),
                    ),
                    Positioned(
                      left: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          salon.category.label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      salon.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(child: RatingRow(salon: salon, size: 12)),
                        const Icon(
                          Icons.location_on_outlined,
                          size: 14,
                          color: AppColors.textSecondary,
                        ),
                        Text(fmtDistance(salon.distance), style: AppText.muted),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            minPrice == null ? '' : '₹$minPrice onwards',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Flexible(
                          child: LiveChairsPill(salon: salon, now: now),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown to a shopkeeper who has not added a salon yet.
class _SetUpSalonCard extends StatelessWidget {
  const _SetUpSalonCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    color: AppColors.tint,
    child: ListTile(
      onTap: onTap,
      leading: const Icon(Icons.add_business_rounded, color: AppColors.gold),
      title: const Text(
        'Set up your salon',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: const Text(
        'Add your salon, services and chairs so customers can find and '
        'book you.',
        style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.gold),
    ),
  );
}

class RoleBadge extends StatelessWidget {
  const RoleBadge({super.key, required this.role});

  final AppRole role;

  @override
  Widget build(BuildContext context) {
    final color = switch (role) {
      AppRole.admin => AppColors.error,
      AppRole.owner => AppColors.gold,
      AppRole.staff => AppColors.success,
      AppRole.customer => AppColors.info,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(
        role.label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.wifi_off_rounded,
              color: AppColors.textSecondary,
              size: 44,
            ),
            const SizedBox(height: AppSpacing.m),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.m),
            ElevatedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

// -------------------------------- Wait badge ---------------------------------

class WaitBadge extends StatelessWidget {
  const WaitBadge({super.key, required this.salon, required this.now});

  final Salon salon;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final wait = salon.waitMinutes(now);
    late final String text;
    late final Color color;
    if (wait == null) {
      text = 'Closed';
      color = AppColors.textSecondary;
    } else if (salon.allChairsOnBreak) {
      text = 'On break';
      color = AppColors.textSecondary;
    } else if (wait == 0) {
      text = 'No wait';
      color = AppColors.success;
    } else {
      text = '~$wait min wait';
      color = wait <= 10
          ? AppColors.success
          : (wait <= 25 ? AppColors.warning : AppColors.error);
    }
    return StatusPill(
      text: text,
      color: color,
      icon: Icons.hourglass_bottom_rounded,
    );
  }
}

// -------------------------------- Salon card ---------------------------------

/// A salon in a results list: photo on the left, details on the right.
class SalonCard extends StatelessWidget {
  const SalonCard({
    super.key,
    required this.salon,
    required this.now,
    required this.taken,
    required this.onTap,
  });

  final Salon salon;
  final DateTime now;
  final Set<DateTime> taken;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final minPrice = salon.minPrice;
    final offer = salon.offers.where((o) => o.isLive(now)).firstOrNull;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 108,
                height: 118,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SalonPhoto(salon: salon, radius: 12, iconSize: 28),
                    if (salonIsLive(salon, now))
                      const Positioned(
                        left: 6,
                        top: 6,
                        child: LiveBadge(small: true),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              salon.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                height: 1.2,
                              ),
                            ),
                          ),
                        ),
                        FavoriteButton(salonId: salon.id, size: 21),
                      ],
                    ),
                    RatingRow(salon: salon, size: 12),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 14,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 2),
                        Flexible(
                          child: Text(
                            '${fmtDistance(salon.distance)} · '
                            '${salon.category.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.muted,
                          ),
                        ),
                      ],
                    ),
                    if (minPrice != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '₹$minPrice onwards',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14,
                        ),
                      ),
                    ],
                    if (offer != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          const Icon(
                            Icons.local_offer_rounded,
                            size: 13,
                            color: AppColors.success,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              '${offer.headline} · ${offer.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.success,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        LiveChairsPill(salon: salon, now: now),
                        WaitBadge(salon: salon, now: now),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
