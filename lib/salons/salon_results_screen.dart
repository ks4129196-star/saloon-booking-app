import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/salons_store.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import 'home_screen.dart' show ErrorView, SalonCard;
import 'salon_detail_page.dart';
import 'salon_filters.dart';

/// Search and filter results: search bar, filter button with a count, the
/// active filters as removable chips, and the matching salons.
class SalonResultsScreen extends StatefulWidget {
  const SalonResultsScreen({
    super.key,
    required this.profile,
    this.initialFilters = SalonFilters.none,
    this.autofocusSearch = false,
    this.openFiltersFirst = false,
  });

  final Profile profile;
  final SalonFilters initialFilters;
  final bool autofocusSearch;
  final bool openFiltersFirst;

  @override
  State<SalonResultsScreen> createState() => _SalonResultsScreenState();
}

class _SalonResultsScreenState extends State<SalonResultsScreen> {
  final _store = SalonsStore.instance;
  final _search = TextEditingController();
  late SalonFilters _filters = widget.initialFilters;
  String _query = '';

  /// Shown so far; grows as the user scrolls (simple paging).
  int _shown = _page;
  static const _page = 20;

  @override
  void initState() {
    super.initState();
    _store.ensureLoaded();
    if (widget.openFiltersFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openFilters());
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  FilterContext _context(DateTime now) => FilterContext(
    now: now,
    wait: (s) =>
        !s.isOpen(now) || s.allChairsOnBreak ? null : s.waitMinutes(now),
    taken: _store.taken,
  );

  /// Matches name, type, category, address (area) or any service.
  bool _matchesQuery(Salon s) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return s.name.toLowerCase().contains(q) ||
        s.type.toLowerCase().contains(q) ||
        s.address.toLowerCase().contains(q) ||
        s.category.label.toLowerCase().contains(q) ||
        s.services.any((e) => e.name.toLowerCase().contains(q));
  }

  List<Salon> _apply(SalonFilters f, DateTime now) {
    final c = _context(now);
    final list = _store.salons
        .where((s) => _matchesQuery(s) && f.matches(s, c))
        .toList();
    f.sortList(list, c);
    return list;
  }

  /// Names and services that start with what was typed, for suggestions.
  List<String> _suggestions() {
    final q = _query.trim().toLowerCase();
    if (q.length < 2) return const [];
    final out = <String>{};
    for (final s in _store.salons) {
      if (s.name.toLowerCase().contains(q)) out.add(s.name);
      for (final e in s.services) {
        if (e.name.toLowerCase().contains(q)) out.add(e.name);
      }
    }
    return out.take(5).toList();
  }

  void _setFilters(SalonFilters f) => setState(() {
    _filters = f;
    _shown = _page;
  });

  Future<void> _openFilters() async {
    final now = DateTime.now();
    final result = await showFilterSheet(
      context,
      initial: _filters,
      countFor: (f) => _apply(f, now).length,
    );
    if (result != null && mounted) _setFilters(result);
  }

  Future<void> _openSort() async {
    final picked = await showModalBottomSheet<SortBy>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Sort by', style: AppText.display(18)),
            const SizedBox(height: AppSpacing.s),
            for (final s in SortBy.values)
              ListTile(
                leading: Icon(
                  s.icon,
                  color: s == _filters.sort ? AppColors.gold : null,
                ),
                title: Text(s.label),
                trailing: s == _filters.sort
                    ? const Icon(Icons.check_rounded, color: AppColors.gold)
                    : null,
                onTap: () => Navigator.pop(ctx, s),
              ),
            const SizedBox(height: AppSpacing.s),
          ],
        ),
      ),
    );
    if (picked != null) _setFilters(_filters.copyWith(sort: picked));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            final now = DateTime.now();
            final list = _apply(_filters, now);
            return Column(
              children: [
                _header(),
                if (_suggestions().isNotEmpty) _suggestionRow(),
                _chipsRow(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.m + 4,
                    AppSpacing.s,
                    AppSpacing.m,
                    AppSpacing.s,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Showing ${list.length} result'
                          '${list.length == 1 ? '' : 's'} near you',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _openSort,
                        icon: const Icon(Icons.swap_vert_rounded, size: 18),
                        label: Text(_filters.sort.label),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _results(list, now)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header() {
    final count = _filters.activeCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, AppSpacing.s, AppSpacing.m, 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.maybePop(context),
          ),
          Expanded(
            child: TextField(
              controller: _search,
              autofocus: widget.autofocusSearch,
              textInputAction: TextInputAction.search,
              onChanged: (v) => setState(() {
                _query = v;
                _shown = _page;
              }),
              decoration: InputDecoration(
                hintText: 'Search barber shops…',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => setState(() {
                          _search.clear();
                          _query = '';
                        }),
                      ),
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: AppColors.divider),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: AppColors.divider),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: AppColors.gold),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: count == 0 ? 'Filters' : 'Filters ($count on)',
            onPressed: _openFilters,
            icon: Badge(
              isLabelVisible: count > 0,
              label: Text('$count'),
              backgroundColor: AppColors.gold,
              child: const Icon(Icons.tune_rounded, size: 28),
            ),
          ),
        ],
      ),
    );
  }

  Widget _suggestionRow() {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m + 4),
        children: [
          for (final s in _suggestions())
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.s),
              child: ActionChip(
                avatar: const Icon(Icons.north_west_rounded, size: 14),
                label: Text(s),
                onPressed: () => setState(() {
                  _search.text = s;
                  _query = s;
                }),
              ),
            ),
        ],
      ),
    );
  }

  Widget _chipsRow() {
    final chips = activeFilterChips(_filters);
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.m + 4,
          vertical: 4,
        ),
        children: [
          // Quick toggles first, as in the design, then everything else on.
          if (!_filters.features.contains(Feature.liveChair))
            _pill(
              BrandPill(
                label: 'Live',
                icon: Icons.sensors_rounded,
                selected: false,
                onTap: () =>
                    _setFilters(_filters.toggleFeature(Feature.liveChair)),
              ),
            ),
          for (final (label, without) in chips)
            _pill(
              BrandPill(
                label: label,
                selected: true,
                trailing: Icons.close_rounded,
                onTap: () => _setFilters(without),
              ),
            ),
          if (_filters.maxKm == null)
            _pill(
              BrandPill(
                label: 'Distance',
                selected: false,
                trailing: Icons.arrow_drop_down_rounded,
                onTap: _openFilters,
              ),
            ),
          if (_filters.minRating == null)
            _pill(
              BrandPill(
                label: 'Rating',
                selected: false,
                trailing: Icons.arrow_drop_down_rounded,
                onTap: _openFilters,
              ),
            ),
          if (_filters.category == null)
            _pill(
              BrandPill(
                label: 'Category',
                selected: false,
                trailing: Icons.arrow_drop_down_rounded,
                onTap: _openFilters,
              ),
            ),
          if (chips.length > 1)
            _pill(
              BrandPill(
                label: 'Clear all',
                selected: false,
                onTap: () => _setFilters(
                  SalonFilters.none.copyWith(sort: _filters.sort),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pill(Widget child) => Padding(
    padding: const EdgeInsets.only(right: AppSpacing.s),
    child: child,
  );

  Widget _results(List<Salon> list, DateTime now) {
    if (_store.loading && _store.salons.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_store.error != null && _store.salons.isEmpty) {
      return ErrorView(message: _store.error!, onRetry: _store.refresh);
    }
    if (list.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 70),
          const Icon(
            Icons.content_cut_rounded,
            size: 56,
            color: AppColors.divider,
          ),
          const SizedBox(height: AppSpacing.m),
          Text(
            _store.salons.isEmpty
                ? 'No salons have been added yet.'
                : 'No shops match',
            textAlign: TextAlign.center,
            style: AppText.display(18),
          ),
          const SizedBox(height: 6),
          const Text(
            'Try a wider distance, another service or fewer filters.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.m),
          if (_store.salons.isNotEmpty)
            Center(
              child: FilledButton(
                onPressed: () => setState(() {
                  _search.clear();
                  _query = '';
                  _filters = SalonFilters.none;
                }),
                child: const Text('Clear Filters'),
              ),
            ),
        ],
      );
    }
    final shown = list.length < _shown ? list.length : _shown;
    return RefreshIndicator(
      onRefresh: _store.refresh,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.extentAfter < 300 && _shown < list.length) {
            setState(() => _shown += _page);
          }
          return false;
        },
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.m,
            0,
            AppSpacing.m,
            AppSpacing.l,
          ),
          itemCount: shown,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.s + 4),
          itemBuilder: (_, i) => SalonCard(
            salon: list[i],
            now: now,
            taken: _store.taken[list[i].id] ?? const {},
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      SalonDetailPage(salon: list[i], profile: widget.profile),
                ),
              );
              _store.load();
            },
          ),
        ),
      ),
    );
  }
}
