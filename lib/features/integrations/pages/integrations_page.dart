import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:streak/core/express/express_page.dart';
import 'package:streak/core/extensions/inset_extensions.dart';
import 'package:streak/core/i18n/l10n.dart';
import 'package:streak/core/minimal/minimal_kit.dart';
import 'package:streak/core/routing/app_navigator.dart';
import 'package:streak/core/utils/amount_format.dart';
import 'package:streak/core/utils/app_snackbar.dart';
import 'package:streak/core/widgets/section_label.dart';
import 'package:streak/features/habits/data/habit.dart';
import 'package:streak/features/habits/state/habits_controller.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/data/import_issue.dart';
import 'package:streak/features/integrations/data/integration_ledger.dart';
import 'package:streak/features/integrations/data/integration_link.dart';
import 'package:streak/features/integrations/state/integrations_controller.dart';
import 'package:streak/features/settings/state/settings_controller.dart';

class IntegrationsPage extends StatefulWidget {
  const IntegrationsPage({super.key});

  @override
  State<IntegrationsPage> createState() => _IntegrationsPageState();
}

class _IntegrationsPageState extends State<IntegrationsPage> {
  bool _busy = false;

  Future<void> _importGymMane() async {
    if (_busy) return;
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: context.l10n.integration_pick_file,
      type: FileType.custom,
      allowedExtensions: const ['csv', 'zip'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.single;
    var bytes = file.bytes;
    if (bytes == null && file.path != null && !kIsWeb) {
      try {
        bytes = await File(file.path!).readAsBytes();
      } catch (_) {
        bytes = null;
      }
    }
    if (bytes == null) {
      if (mounted) {
        AppSnackbar.error(context, context.l10n.integration_could_not_read);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final integrations = context.read<IntegrationsController>();
    final habits = context.read<HabitsController>();
    final report = await integrations.importGymMane(bytes);
    final reconciled = await integrations.reconcile(habits);
    if (!mounted) return;
    setState(() => _busy = false);
    if (report.added == 0 &&
        report.duplicates == 0 &&
        report.issues.isNotEmpty) {
      AppSnackbar.error(context, _issueText(context, report.issues.first));
      return;
    }
    AppSnackbar.success(
      context,
      context.l10n.integration_import_done(
        report.added,
        report.duplicates,
        reconciled.applied,
      ),
    );
  }

  Future<void> _editLink(IntegrationSource source) async {
    final habits =
        context
            .read<HabitsController>()
            .habits
            .where(
              (habit) => !habit.isArchived && habit.kind != HabitKind.negative,
            )
            .toList()
          ..sort((a, b) => a.order.compareTo(b.order));
    final controller = context.read<IntegrationsController>();
    final result = await showModalBottomSheet<IntegrationLink>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _LinkSheet(
        source: source,
        habits: habits,
        current: controller.linkFor(source),
      ),
    );
    if (result == null || !mounted) return;
    await controller.setLink(result);
    if (!mounted) return;
    final reconciled = await controller.reconcile(
      context.read<HabitsController>(),
    );
    if (!mounted) return;
    AppSnackbar.info(
      context,
      context.l10n.integration_reconciled(
        reconciled.applied,
        reconciled.skipped,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final integrations = context.watch<IntegrationsController>();
    final habits = context.watch<HabitsController>();
    final express = settings.isExpressStyle;
    final minimal = settings.isMinimalStyle;
    final locale = Localizations.localeOf(context).toString();
    final events = integrations.events.reversed.take(12).toList();

    return Scaffold(
      appBar: express
          ? expressBar()
          : AppBar(
              toolbarHeight: minimal ? 52 : null,
              leading: IconButton(
                icon: const Icon(LucideIcons.chevronLeft),
                onPressed: () => AppNavigator.pop(),
              ),
              title: minimal ? null : Text(context.l10n.integrations),
            ),
      body: _wrap(
        context,
        express,
        minimal,
        ListView(
          padding: context.pagePadding(16, 12, 16, 32),
          children: [
            _GymManeCard(
              link: integrations.linkFor(IntegrationSource.gymMane),
              busy: _busy,
              onImport: _importGymMane,
              onEditLink: () => _editLink(IntegrationSource.gymMane),
            ),
            const SizedBox(height: 20),
            SectionLabel(context.l10n.integration_recent),
            const SizedBox(height: 8),
            if (events.isEmpty)
              _EmptyEvents()
            else
              for (final event in events)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _EventTile(
                    stored: event,
                    habitName: habits.byId(event.habitId)?.name ?? '',
                    locale: locale,
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

class _GymManeCard extends StatelessWidget {
  const _GymManeCard({
    required this.link,
    required this.busy,
    required this.onImport,
    required this.onEditLink,
  });

  final IntegrationLink? link;
  final bool busy;
  final VoidCallback onImport;
  final VoidCallback onEditLink;

  @override
  Widget build(BuildContext context) {
    final link = this.link;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.activity, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'GymMane',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.integration_gymmane_sub,
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onEditLink,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Icon(LucideIcons.link, size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: link == null
                          ? Text(context.l10n.integration_link_habit)
                          : Text(
                              context.l10n.integration_linked_to(
                                context
                                        .read<HabitsController>()
                                        .byId(link.habitId)
                                        ?.name ??
                                    context.l10n.integration_missing_habit,
                                _ruleLabel(context, link.rule),
                              ),
                            ),
                    ),
                    Icon(LucideIcons.chevronRight, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: busy ? null : onImport,
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(LucideIcons.upload, size: 18),
                label: Text(context.l10n.integration_import_gymmane),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.integration_offline_note,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _ruleLabel(BuildContext context, IntegrationRule rule) =>
      switch (rule) {
        IntegrationRule.completeDay => context.l10n.integration_rule_complete,
        IntegrationRule.addAmount => context.l10n.integration_rule_amount,
        IntegrationRule.historyOnly => context.l10n.integration_rule_history,
      };
}

class _EventTile extends StatelessWidget {
  const _EventTile({
    required this.stored,
    required this.habitName,
    required this.locale,
  });

  final StoredEvent stored;
  final String habitName;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final event = stored.event;
    final parts = <String>[
      if (event.metric(IntegrationMetric.sets) > 0)
        context.l10n.integration_event_sets(
          formatAmount(event.metric(IntegrationMetric.sets)),
        ),
      if (event.metric(IntegrationMetric.volumeKg) > 0)
        context.l10n.integration_event_volume(
          formatAmount(event.metric(IntegrationMetric.volumeKg)),
        ),
      if (event.metric(IntegrationMetric.minutes) > 0)
        context.l10n.integration_event_minutes(
          formatAmount(event.metric(IntegrationMetric.minutes)),
        ),
    ];
    final status = switch (stored.status) {
      EventStatus.pending => context.l10n.integration_status_pending,
      EventStatus.applied => context.l10n.integration_status_applied,
      EventStatus.skipped => context.l10n.integration_status_skipped,
    };
    final detail = stored.reason.isEmpty
        ? status
        : '$status · ${_reasonText(context, stored.reason)}';
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(
          stored.status == EventStatus.applied
              ? LucideIcons.circleCheck
              : stored.status == EventStatus.skipped
              ? LucideIcons.circleX
              : LucideIcons.clock,
          size: 20,
        ),
        title: Text(
          DateFormat.yMMMd(locale).format(event.localTime),
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          [
            if (parts.isNotEmpty) parts.join(' · '),
            if (habitName.isNotEmpty) habitName,
            detail,
          ].join('\n'),
          style: const TextStyle(fontSize: 12.5, height: 1.35),
        ),
        isThreeLine: true,
      ),
    );
  }
}

class _EmptyEvents extends StatelessWidget {
  const _EmptyEvents();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Column(
      children: [
        Icon(
          LucideIcons.inbox,
          size: 28,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 8),
        Text(
          context.l10n.integration_no_events,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    ),
  );
}

class _LinkSheet extends StatefulWidget {
  const _LinkSheet({
    required this.source,
    required this.habits,
    required this.current,
  });

  final IntegrationSource source;
  final List<Habit> habits;
  final IntegrationLink? current;

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  late String _habitId = widget.current?.habitId ?? '';
  late IntegrationRule _rule =
      widget.current?.rule ?? IntegrationRule.completeDay;
  late IntegrationMetric _metric =
      widget.current?.metric ?? IntegrationMetric.sets;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.integration_link_title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _habitId.isEmpty ? null : _habitId,
            decoration: InputDecoration(
              labelText: context.l10n.integration_habit,
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final habit in widget.habits)
                DropdownMenuItem(
                  value: habit.id,
                  child: Text(habit.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => setState(() => _habitId = value ?? ''),
          ),
          const SizedBox(height: 16),
          Text(
            context.l10n.integration_what_counts,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          RadioGroup<IntegrationRule>(
            groupValue: _rule,
            onChanged: (value) {
              if (value != null) setState(() => _rule = value);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<IntegrationRule>(
                  value: IntegrationRule.completeDay,
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.integration_rule_complete),
                ),
                RadioListTile<IntegrationRule>(
                  value: IntegrationRule.addAmount,
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.integration_rule_amount),
                ),
                if (_rule == IntegrationRule.addAmount)
                  Padding(
                    padding: const EdgeInsets.only(left: 16, bottom: 4),
                    child: DropdownButtonFormField<IntegrationMetric>(
                      initialValue: _metric,
                      decoration: InputDecoration(
                        labelText: context.l10n.integration_metric,
                        border: const OutlineInputBorder(),
                      ),
                      items: [
                        DropdownMenuItem(
                          value: IntegrationMetric.sets,
                          child: Text(context.l10n.integration_metric_sets),
                        ),
                        DropdownMenuItem(
                          value: IntegrationMetric.volumeKg,
                          child: Text(context.l10n.integration_metric_volume),
                        ),
                        DropdownMenuItem(
                          value: IntegrationMetric.minutes,
                          child: Text(context.l10n.integration_metric_minutes),
                        ),
                      ],
                      onChanged: (value) =>
                          setState(() => _metric = value ?? _metric),
                    ),
                  ),
                RadioListTile<IntegrationRule>(
                  value: IntegrationRule.historyOnly,
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.integration_rule_history),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (widget.current != null) ...[
                TextButton(
                  onPressed: () {
                    context.read<IntegrationsController>().removeLink(
                      widget.source,
                    );
                    Navigator.of(context).pop();
                  },
                  child: Text(context.l10n.integration_remove_link),
                ),
                const Spacer(),
              ],
              FilledButton(
                onPressed: _habitId.isEmpty
                    ? null
                    : () => Navigator.of(context).pop(
                        IntegrationLink(
                          source: widget.source,
                          habitId: _habitId,
                          rule: _rule,
                          metric: _metric,
                        ),
                      ),
                child: Text(context.l10n.save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _reasonText(BuildContext context, String code) => switch (code) {
  'habit_missing' => context.l10n.integration_reason_habit_missing,
  'future_day' => context.l10n.integration_reason_future,
  'avoid_habit' => context.l10n.integration_reason_avoid,
  'paused' => context.l10n.integration_reason_paused,
  'history_only' => context.l10n.integration_rule_history,
  'already_logged' => context.l10n.integration_reason_already_logged,
  'cleared_by_user' => context.l10n.integration_reason_cleared,
  'edited_by_user' => context.l10n.integration_reason_edited,
  'nothing_to_add' => context.l10n.integration_reason_nothing,
  'not_counted' => context.l10n.integration_reason_not_counted,
  _ => code,
};

String _issueText(BuildContext context, ImportIssue issue) =>
    switch (issue.code) {
      'bad_date' => context.l10n.integration_issue_bad_date(
        issue.row,
        issue.value,
      ),
      'empty_file' => context.l10n.integration_issue_empty,
      'unreadable_zip' => context.l10n.integration_issue_zip,
      'zip_without_workouts' => context.l10n.integration_issue_zip_empty,
      'not_utf8' => context.l10n.integration_issue_encoding,
      'not_workout_csv' => context.l10n.integration_issue_not_csv,
      'no_workouts' => context.l10n.integration_issue_no_workouts,
      _ => issue.code,
    };

Widget _wrap(
  BuildContext context,
  bool express,
  bool minimal,
  Widget child,
) => express
    ? expressBody(title: context.l10n.integrations, child: child)
    : minimal
    ? minimalBody(title: context.l10n.integrations, child: child)
    : child;
