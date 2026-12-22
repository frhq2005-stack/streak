import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/core/extensions/inset_extensions.dart';
import 'package:streak/core/i18n/l10n.dart';
import 'package:streak/core/routing/app_navigator.dart';
import 'package:streak/core/utils/app_snackbar.dart';
import 'package:streak/features/focus/services/focus_gate.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/habits/state/habits_controller.dart';

class FocusGatePage extends StatefulWidget {
  const FocusGatePage({super.key, this.habitId = ''});

  final String habitId;

  @override
  State<FocusGatePage> createState() => _FocusGatePageState();
}

class _FocusGatePageState extends State<FocusGatePage> {
  FocusGateStatus _status = const FocusGateStatus();
  List<InstalledApp> _apps = const [];
  Set<String> _blocked = {};
  Set<String> _allowed = {};
  String _habitId = '';
  int _minutes = 25;
  final _pin = TextEditingController();
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _habitId = widget.habitId;
    _load();
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final status = await FocusGate.status();
    final apps = status.supported ? await FocusGate.installedApps() : const <InstalledApp>[];
    final blocked = status.supported ? await FocusGate.blocked() : const <String>[];
    final allowed = status.supported ? await FocusGate.allowed() : const <String>[];
    if (!mounted) return;
    setState(() {
      _status = status;
      _apps = apps;
      _blocked = blocked.toSet();
      _allowed = allowed.toSet();
      _loading = false;
    });
  }

  Future<void> _grant({required bool overlay}) async {
    if (overlay) {
      await FocusGate.openOverlay();
    } else {
      await FocusGate.openUsageAccess();
    }
  }

  Future<void> _pickApps() async {
    final result = await showModalBottomSheet<(Set<String>, Set<String>)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AppPickerSheet(
        apps: _apps,
        blocked: _blocked,
        allowed: _allowed,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _blocked = result.$1;
      _allowed = result.$2;
    });
  }

  Future<void> _start() async {
    if (!_status.ready) {
      AppSnackbar.warning(context, context.l10n.focus_gate_need_permissions);
      return;
    }
    if (_blocked.isEmpty) {
      AppSnackbar.warning(context, context.l10n.focus_gate_need_apps);
      return;
    }
    final habits = context.read<HabitsController>();
    final habit = habits.byId(_habitId);
    if (habit != null && habit.isCompletedOn(AppClock.today())) {
      AppSnackbar.info(context, context.l10n.focus_gate_already_done);
      return;
    }
    setState(() => _busy = true);
    if (_pin.text.trim().isNotEmpty) {
      final saved = await FocusGate.setPin(_pin.text.trim());
      if (!saved) {
        if (!mounted) return;
        setState(() => _busy = false);
        AppSnackbar.error(context, context.l10n.focus_gate_pin_invalid);
        return;
      }
      _pin.clear();
    }
    final started = await FocusGate.start(
      habitName: habit?.name ?? '',
      habitId: habit?.id ?? '',
      blocked: _blocked.toList(),
      allowed: _allowed.toList(),
      endAt: _minutes == 0
          ? null
          : DateTime.now().add(Duration(minutes: _minutes)),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (started) {
      AppSnackbar.success(context, context.l10n.focus_gate_started);
      await _load();
    } else {
      AppSnackbar.error(context, context.l10n.focus_gate_need_permissions);
    }
  }

  Future<void> _stop() async {
    await FocusGate.stop();
    if (!mounted) return;
    AppSnackbar.info(context, context.l10n.focus_gate_stopped);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final habits = context.watch<HabitsController>().habits;
    final status = _status;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(LucideIcons.chevronLeft),
          onPressed: () => AppNavigator.pop(),
        ),
        title: Text(context.l10n.focus_gate),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: context.pagePadding(16, 12, 16, 32),
              children: [
                if (!status.supported)
                  _Unsupported()
                else if (status.running)
                  _RunningCard(
                    status: status,
                    onStop: _stop,
                  )
                else ...[
                  _PermissionCard(
                    status: status,
                    onUsage: () => _grant(overlay: false),
                    onOverlay: () => _grant(overlay: true),
                  ),
                  const SizedBox(height: 12),
                  _StartCard(
                    habits: habits,
                    habitId: _habitId,
                    minutes: _minutes,
                    busy: _busy,
                    blocked: _blocked.length,
                    allowed: _allowed.length,
                    pin: _pin,
                    hasPin: status.hasPin,
                    onHabit: (id) => setState(() => _habitId = id),
                    onMinutes: (value) => setState(() => _minutes = value),
                    onPickApps: _pickApps,
                    onStart: _start,
                  ),
                ],
              ],
            ),
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Column(
      children: [
        const Icon(LucideIcons.shieldOff, size: 36),
        const SizedBox(height: 12),
        Text(
          context.l10n.focus_gate_unsupported,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14),
        ),
      ],
    ),
  );
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.status,
    required this.onUsage,
    required this.onOverlay,
  });

  final FocusGateStatus status;
  final VoidCallback onUsage;
  final VoidCallback onOverlay;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      children: [
        _PermissionRow(
          icon: LucideIcons.eye,
          title: context.l10n.focus_gate_usage,
          subtitle: context.l10n.focus_gate_usage_sub,
          granted: status.usageAccess,
          onGrant: onUsage,
        ),
        const Divider(height: 1),
        _PermissionRow(
          icon: LucideIcons.layers,
          title: context.l10n.focus_gate_overlay,
          subtitle: context.l10n.focus_gate_overlay_sub,
          granted: status.overlay,
          onGrant: onOverlay,
        ),
      ],
    ),
  );
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.onGrant,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool granted;
  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, size: 20),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
    subtitle: Text(subtitle),
    trailing: granted
        ? Icon(LucideIcons.check, size: 20, color: Theme.of(context).colorScheme.primary)
        : TextButton(
            onPressed: onGrant,
            child: Text(context.l10n.focus_gate_grant),
          ),
  );
}

class _StartCard extends StatelessWidget {
  const _StartCard({
    required this.habits,
    required this.habitId,
    required this.minutes,
    required this.busy,
    required this.blocked,
    required this.allowed,
    required this.pin,
    required this.hasPin,
    required this.onHabit,
    required this.onMinutes,
    required this.onPickApps,
    required this.onStart,
  });

  final List<Habit> habits;
  final String habitId;
  final int minutes;
  final bool busy;
  final int blocked;
  final int allowed;
  final TextEditingController pin;
  final bool hasPin;
  final ValueChanged<String> onHabit;
  final ValueChanged<int> onMinutes;
  final VoidCallback onPickApps;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            initialValue: habitId.isEmpty ? null : habitId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: context.l10n.focus_gate_habit,
              border: const OutlineInputBorder(),
            ),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(
                  context.l10n.focus_gate_no_habit,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              for (final habit in habits)
                DropdownMenuItem(
                  value: habit.id,
                  child: Text(habit.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => onHabit(value ?? ''),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.focus_gate_duration,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final value in [15, 25, 45, 60, 90, 0])
                ChoiceChip(
                  label: Text(
                    value == 0
                        ? context.l10n.focus_gate_until_stop
                        : '$value min',
                  ),
                  selected: minutes == value,
                  onSelected: (_) => onMinutes(value),
                ),
            ],
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(LucideIcons.appWindow, size: 20),
            title: Text(context.l10n.focus_gate_apps),
            subtitle: Text(
              context.l10n.focus_gate_apps_sub(blocked, allowed),
            ),
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: onPickApps,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: pin,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 8,
            decoration: InputDecoration(
              labelText: context.l10n.focus_gate_pin,
              helperText: hasPin
                  ? context.l10n.focus_gate_pin_saved
                  : context.l10n.focus_gate_pin_sub,
              border: const OutlineInputBorder(),
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: busy ? null : onStart,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.shield, size: 18),
              label: Text(context.l10n.focus_gate_start),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RunningCard extends StatelessWidget {
  const _RunningCard({required this.status, required this.onStop});

  final FocusGateStatus status;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          const Icon(LucideIcons.shieldCheck, size: 40),
          const SizedBox(height: 12),
          Text(
            context.l10n.focus_gate_running,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.focus_gate_running_sub(
              status.habitName.isEmpty
                  ? context.l10n.focus_gate_no_habit
                  : status.habitName,
              status.distractions,
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onStop,
              icon: const Icon(LucideIcons.square, size: 18),
              label: Text(context.l10n.focus_gate_stop),
            ),
          ),
        ],
      ),
    ),
  );
}

class _AppPickerSheet extends StatefulWidget {
  const _AppPickerSheet({
    required this.apps,
    required this.blocked,
    required this.allowed,
  });

  final List<InstalledApp> apps;
  final Set<String> blocked;
  final Set<String> allowed;

  @override
  State<_AppPickerSheet> createState() => _AppPickerSheetState();
}

class _AppPickerSheetState extends State<_AppPickerSheet> {
  late final Set<String> _blocked = {...widget.blocked};
  late final Set<String> _allowed = {...widget.allowed};
  bool _allowMode = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.82;
    final query = _query.trim().toLowerCase();
    final apps = [
      for (final app in widget.apps)
        if (query.isEmpty ||
            app.label.toLowerCase().contains(query) ||
            app.packageName.toLowerCase().contains(query))
          app,
    ];
    final selected = _allowMode ? _allowed : _blocked;
    return SizedBox(
      height: height,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10n.focus_gate_apps,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop((_blocked, _allowed)),
                  child: Text(context.l10n.focus_gate_done),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                ChoiceChip(
                  label: Text(context.l10n.focus_gate_block),
                  selected: !_allowMode,
                  onSelected: (_) => setState(() => _allowMode = false),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(context.l10n.focus_gate_allow),
                  selected: _allowMode,
                  onSelected: (_) => setState(() => _allowMode = true),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              decoration: InputDecoration(
                prefixIcon: const Icon(LucideIcons.search, size: 18),
                hintText: context.l10n.focus_gate_search,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Expanded(
            child: apps.isEmpty
                ? Center(
                    child: Text(
                      context.l10n.focus_gate_no_apps,
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.builder(
                    itemCount: apps.length,
                    itemBuilder: (_, index) {
                      final app = apps[index];
                      return CheckboxListTile(
                        value: selected.contains(app.packageName),
                        title: Text(app.label),
                        subtitle: Text(
                          app.packageName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onChanged: (value) => setState(() {
                          final target = _allowMode ? _allowed : _blocked;
                          final other = _allowMode ? _blocked : _allowed;
                          if (value == true) {
                            target.add(app.packageName);
                            other.remove(app.packageName);
                          } else {
                            target.remove(app.packageName);
                          }
                        }),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop((_blocked, _allowed)),
                  child: Text(context.l10n.focus_gate_done),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
