// BarberLive building blocks shared by the customer screens: salon photos,
// the Live badge, live chair pill, favourite heart, ratings and headers.

import 'package:flutter/material.dart';

import '../auth/session_gate.dart' show showSignIn;
import '../data/favorites_store.dart';
import '../data/salon_repository.dart';
import '../models/salon.dart';
import 'theme.dart';

/// Whether a salon is taking walk-ins right now (open, chairs not all on
/// break). This is what the green "Live" badge means.
bool salonIsLive(Salon s, DateTime now) =>
    s.isOpen(now) && !s.allChairsOnBreak && s.chairs.isNotEmpty;

/// A salon photo from the owner's links, or a branded placeholder when there
/// is none or it fails to load. Loads lazily as it scrolls into view.
class SalonPhoto extends StatelessWidget {
  const SalonPhoto({
    super.key,
    required this.salon,
    this.index = 0,
    this.radius = 16,
    this.iconSize = 34,
  });

  final Salon salon;
  final int index;
  final double radius;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final url = index < salon.images.length ? salon.images[index] : null;
    final placeholder = _Placeholder(name: salon.name, iconSize: iconSize);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url == null
          ? placeholder
          : Image.network(
              url,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              loadingBuilder: (context, child, progress) => progress == null
                  ? child
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        placeholder,
                        const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.name, required this.iconSize});

  final String name;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A2A22), Color(0xFF1C1716), Color(0xFF0F0D0C)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            right: -iconSize * 0.4,
            bottom: -iconSize * 0.4,
            child: Icon(
              Icons.chair_alt_rounded,
              size: iconSize * 3,
              color: Colors.white.withValues(alpha: 0.06),
            ),
          ),
          Center(
            child: Icon(
              Icons.content_cut_rounded,
              size: iconSize,
              color: const Color(0xFFE8C9A0).withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }
}

/// Green "● Live" pill shown on photos of salons taking walk-ins now.
class LiveBadge extends StatelessWidget {
  const LiveBadge({super.key, this.small = false});

  final bool small;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 7 : 10,
        vertical: small ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: AppColors.success,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 6)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: small ? 6 : 7,
            height: small ? 6 : 7,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
          ),
          SizedBox(width: small ? 4 : 5),
          Text(
            'Live',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: small ? 11 : 12.5,
            ),
          ),
        ],
      ),
    );
  }
}

/// Red "((•)) Live 2 Chairs" pill: free chairs right now.
class LiveChairsPill extends StatelessWidget {
  const LiveChairsPill({super.key, required this.salon, required this.now});

  final Salon salon;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final live = salonIsLive(salon, now);
    final free = salon.freeChairs;
    final text = !salon.isOpen(now)
        ? 'Closed now'
        : !live
        ? 'On break'
        : free == 0
        ? 'All chairs busy'
        : 'Live $free ${free == 1 ? 'Chair' : 'Chairs'}';
    final color = live && free > 0 ? AppColors.gold : AppColors.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: live && free > 0 ? AppColors.tint : AppColors.cardHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sensors_rounded, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 11.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "★ 4.8 (1.2k reviews)".
class RatingRow extends StatelessWidget {
  const RatingRow({super.key, required this.salon, this.size = 13});

  final Salon salon;
  final double size;

  static String reviewsLabel(int n) =>
      n >= 1000 ? '${(n / 1000).toStringAsFixed(1)}k' : '$n';

  @override
  Widget build(BuildContext context) {
    if (salon.reviews == 0) {
      return Text(
        'New · no reviews yet',
        style: TextStyle(fontSize: size, color: AppColors.textSecondary),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.star_rounded, size: size + 3, color: AppColors.star),
        const SizedBox(width: 3),
        Text(
          salon.rating.toStringAsFixed(1),
          style: TextStyle(fontSize: size, fontWeight: FontWeight.w700),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            '(${reviewsLabel(salon.reviews)} reviews)',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: size, color: AppColors.textSecondary),
          ),
        ),
      ],
    );
  }
}

/// A heart that saves the salon to Favourites (asks guests to sign in).
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.salonId,
    this.onPhoto = false,
    this.size = 22,
  });

  final int salonId;

  /// Drawn over a photo: white circle behind the heart.
  final bool onPhoto;
  final double size;

  Future<void> _toggle(BuildContext context) async {
    final store = FavoritesStore.instance;
    if (!store.signedIn) {
      await showSignIn(context);
      return;
    }
    try {
      await store.toggle(salonId);
    } on RepositoryException catch (error) {
      if (context.mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Set<int>>(
      valueListenable: FavoritesStore.instance,
      builder: (context, favs, _) {
        final on = favs.contains(salonId);
        final icon = Icon(
          on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          size: size,
          color: on
              ? AppColors.gold
              : (onPhoto ? AppColors.textPrimary : AppColors.textSecondary),
        );
        return Semantics(
          button: true,
          toggled: on,
          label: on ? 'Remove from favourites' : 'Save to favourites',
          child: InkResponse(
            onTap: () => _toggle(context),
            radius: 24,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: onPhoto
                  ? Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(color: Color(0x22000000), blurRadius: 6),
                        ],
                      ),
                      child: icon,
                    )
                  : icon,
            ),
          ),
        );
      },
    );
  }
}

/// "Near You ........ See All →".
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(title, style: AppText.display(18))),
        if (action != null)
          InkWell(
            onTap: onAction,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    action!,
                    style: const TextStyle(
                      color: AppColors.gold,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: AppColors.gold,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A round icon with a label under it, as in the services rows.
class IconTile extends StatelessWidget {
  const IconTile({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.selected = false,
    this.size = 56,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          width: size + 14,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: selected ? AppColors.tint : AppColors.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? AppColors.gold : AppColors.divider,
                  ),
                  boxShadow: AppColors.cardShadow,
                ),
                child: Icon(
                  icon,
                  size: size * 0.45,
                  color: selected ? AppColors.gold : AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "BarberLive" wordmark with "Book • Track • Relax" under it.
class BarberLiveLogo extends StatelessWidget {
  const BarberLiveLogo({super.key, this.size = 26, this.tagline = true});

  final double size;
  final bool tagline;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'Barber',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: size,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
              ),
              TextSpan(
                text: 'Live',
                style: TextStyle(
                  color: AppColors.gold,
                  fontSize: size,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
              ),
            ],
          ),
        ),
        if (tagline)
          Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: size * 0.46,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
              children: const [
                TextSpan(text: 'Book '),
                TextSpan(
                  text: '•',
                  style: TextStyle(color: AppColors.gold),
                ),
                TextSpan(text: ' Track '),
                TextSpan(
                  text: '•',
                  style: TextStyle(color: AppColors.gold),
                ),
                TextSpan(text: ' Relax'),
              ],
            ),
          ),
      ],
    );
  }
}
