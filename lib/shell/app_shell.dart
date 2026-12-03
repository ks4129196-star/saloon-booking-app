import 'package:material_ui/material_ui.dart';

import '../auth/session_gate.dart' show showSignIn, signOut;
import '../auth/mobile_number_screen.dart';
import '../admin/admin_dashboard_screen.dart';
import '../admin/users_screen.dart';
import '../bookings/my_bookings_screen.dart';
import '../core/salon_visuals.dart';
import '../core/theme.dart';
import '../data/favorites_store.dart';
import '../data/salons_store.dart';
import '../models/profile.dart';
import '../owner/manage_salons_screen.dart';
import '../owner/staff_dashboard_screen.dart';
import '../salons/home_screen.dart';
import '../salons/salon_detail_page.dart';

enum AppTab { home, bookings, favorites, profile }

final _currentTab = ValueNotifier<AppTab>(AppTab.home);

/// Closes any open screens and shows [tab] of the bottom navigation.
void openAppTab(BuildContext context, AppTab tab) {
  Navigator.of(context).popUntil((route) => route.isFirst);
  _currentTab.value = tab;
}

/// The customer app: Home, Bookings, Favourites and Profile tabs.
class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    required this.profile,
    required this.onReloadProfile,
  });

  final Profile profile;
  final Future<void> Function() onReloadProfile;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppTab>(
      valueListenable: _currentTab,
      builder: (context, tab, _) => Scaffold(
        body: IndexedStack(
          index: tab.index,
          children: [
            HomeScreen(
              profile: profile,
              onReloadProfile: onReloadProfile,
              onOpenBookings: () => _currentTab.value = AppTab.bookings,
            ),
            profile.isGuest
                ? const _SignInPrompt(
                    icon: Icons.calendar_month_outlined,
                    title: 'Your bookings live here',
                    text: 'Sign in to book appointments and see them here.',
                  )
                : MyBookingsScreen(profile: profile),
            _FavoritesTab(profile: profile),
            _ProfileTab(profile: profile, onReloadProfile: onReloadProfile),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab.index,
          onDestinationSelected: (i) => _currentTab.value = AppTab.values[i],
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.calendar_month_outlined),
              selectedIcon: Icon(Icons.calendar_month_rounded),
              label: 'Bookings',
            ),
            NavigationDestination(
              icon: Icon(Icons.favorite_border_rounded),
              selectedIcon: Icon(Icons.favorite_rounded),
              label: 'Favorites',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}

class _SignInPrompt extends StatelessWidget {
  const _SignInPrompt({
    required this.icon,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 40,
                  backgroundColor: AppColors.tint,
                  child: Icon(icon, size: 38, color: AppColors.gold),
                ),
                const SizedBox(height: AppSpacing.m),
                Text(title, style: AppText.display(20)),
                const SizedBox(height: 6),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.l),
                FilledButton(
                  onPressed: () => showSignIn(context),
                  child: const Text('Sign in or create account'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------- Favourites ----------------------------------

class _FavoritesTab extends StatelessWidget {
  const _FavoritesTab({required this.profile});

  final Profile profile;

  @override
  Widget build(BuildContext context) {
    if (profile.isGuest) {
      return const _SignInPrompt(
        icon: Icons.favorite_border_rounded,
        title: 'Save your favourite salons',
        text: 'Tap the heart on any salon to keep it here.',
      );
    }
    final store = SalonsStore.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Favorites')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, FavoritesStore.instance]),
        builder: (context, _) {
          final now = DateTime.now();
          final ids = FavoritesStore.instance.value;
          final list = store.salons.where((s) => ids.contains(s.id)).toList()
            ..sort((a, b) => a.distance.compareTo(b.distance));
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(AppSpacing.l),
                child: Text(
                  'No favourites yet. Tap ♡ on a salon to save it here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(AppSpacing.m),
            itemCount: list.length,
            separatorBuilder: (_, _) =>
                const SizedBox(height: AppSpacing.s + 4),
            itemBuilder: (_, i) => SalonCard(
              salon: list[i],
              now: now,
              taken: store.taken[list[i].id] ?? const {},
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      SalonDetailPage(salon: list[i], profile: profile),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// --------------------------------- Profile -----------------------------------

class _ProfileTab extends StatelessWidget {
  const _ProfileTab({required this.profile, required this.onReloadProfile});

  final Profile profile;
  final Future<void> Function() onReloadProfile;

  void _push(BuildContext context, Widget screen) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final initial = profile.displayName.isEmpty
        ? '?'
        : profile.displayName.characters.first.toUpperCase();
    Widget tile(
      IconData icon,
      String title,
      VoidCallback onTap, {
      Color? color,
      String? subtitle,
    }) => Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: (color ?? AppColors.gold).withValues(alpha: 0.1),
          child: Icon(icon, color: color ?? AppColors.gold, size: 21),
        ),
        title: Text(
          title,
          style: TextStyle(fontWeight: FontWeight.w700, color: color),
        ),
        subtitle: subtitle == null
            ? null
            : Text(subtitle, style: AppText.muted),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.m),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.m),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 30,
                    backgroundColor: AppColors.gold,
                    child: Text(
                      profile.isGuest ? '?' : initial,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile.isGuest ? 'Guest' : profile.displayName,
                          style: AppText.display(18),
                        ),
                        if (!profile.isGuest) ...[
                          Text(profile.email, style: AppText.muted),
                          const SizedBox(height: 4),
                          RoleBadge(role: profile.role),
                        ] else
                          const Text(
                            'Sign in to book and save favourites',
                            style: AppText.muted,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          if (profile.isGuest)
            tile(
              Icons.login_rounded,
              'Sign in or create account',
              () => showSignIn(context),
            )
          else ...[
            tile(
              Icons.calendar_month_rounded,
              'My bookings',
              () => _currentTab.value = AppTab.bookings,
            ),
            const SizedBox(height: AppSpacing.s),
            tile(
              Icons.favorite_rounded,
              'Favorite salons',
              () => _currentTab.value = AppTab.favorites,
            ),
            const SizedBox(height: AppSpacing.s),
            tile(
              Icons.phone_android_rounded,
              'Mobile number',
              () => _push(
                context,
                MobileNumberScreen(profile: profile, onSaved: onReloadProfile),
              ),
              subtitle: profile.phone ?? 'Add a number for mobile login',
            ),
          ],
          if (!profile.isGuest && profile.canRunSalons) ...[
            const SizedBox(height: AppSpacing.l - 4),
            Text('FOR SALON STAFF', style: AppText.eyebrow),
            const SizedBox(height: AppSpacing.s),
            tile(
              Icons.dashboard_rounded,
              'Staff dashboard',
              () => openStaffDashboard(context, profile),
            ),
          ],
          if (!profile.isGuest && profile.canManageSalons) ...[
            const SizedBox(height: AppSpacing.s),
            tile(
              Icons.storefront_rounded,
              profile.isAdmin ? 'Manage salons' : 'My salons',
              () => _push(context, ManageSalonsScreen(profile: profile)),
              subtitle: 'Services, prices, offers, photos and chairs',
            ),
          ],
          if (!profile.isGuest && profile.isAdmin) ...[
            const SizedBox(height: AppSpacing.s),
            tile(
              Icons.insights_rounded,
              'Admin dashboard',
              () => _push(context, AdminDashboardScreen(profile: profile)),
            ),
            const SizedBox(height: AppSpacing.s),
            tile(
              Icons.admin_panel_settings_rounded,
              'Users & roles',
              () => _push(context, UsersScreen(profile: profile)),
            ),
          ],
          if (!profile.isGuest) ...[
            const SizedBox(height: AppSpacing.l - 4),
            tile(
              Icons.logout_rounded,
              'Log out',
              () => signOut(context, confirm: true),
              color: AppColors.error,
            ),
          ],
          const SizedBox(height: AppSpacing.l),
          const Center(child: BarberLiveLogo(size: 20)),
        ],
      ),
    );
  }
}
