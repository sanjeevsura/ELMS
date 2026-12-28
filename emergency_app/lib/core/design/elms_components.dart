import 'package:flutter/material.dart';

import '../theme/hud_theme.dart';

class ElmsStatusChip extends StatelessWidget {
  const ElmsStatusChip({
    super.key,
    required this.label,
    required this.color,
    required this.backgroundColor,
    required this.icon,
    this.semanticsLabel,
  });

  final String label;
  final Color color;
  final Color backgroundColor;
  final IconData icon;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticsLabel ?? label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ElmsConnectionRibbon extends StatelessWidget {
  const ElmsConnectionRibbon({
    super.key,
    required this.message,
    required this.isError,
    this.onRetry,
    this.retryLabel = 'Retry',
  });

  final String message;
  final bool isError;
  final VoidCallback? onRetry;
  final String retryLabel;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final fg = isError ? p.red : p.amber;
    final bg = isError ? p.redContainer : p.amberContainer;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: fg.withValues(alpha: 0.35))),
      ),
      child: Row(
        children: [
          Icon(isError ? Icons.cloud_off_rounded : Icons.sync_problem_rounded, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          if (onRetry != null)
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 40),
                foregroundColor: fg,
              ),
              onPressed: onRetry,
              child: Text(retryLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
        ],
      ),
    );
  }
}

class ElmsChecklistItem extends StatelessWidget {
  const ElmsChecklistItem({
    super.key,
    required this.title,
    required this.subtitle,
    required this.passed,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String subtitle;
  final bool passed;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    final color = passed ? p.emerald : p.red;
    final bg = passed ? p.softMint : p.redContainer;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: passed ? p.border : p.red.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Icon(
              passed ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              color: color,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: p.textPrimary, fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(color: p.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          if (!passed && actionLabel != null && onAction != null)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(64, 48),
                foregroundColor: p.teal,
                side: BorderSide(color: p.teal),
              ),
              onPressed: onAction,
              child: Text(actionLabel!, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}

class ElmsMetricCard extends StatelessWidget {
  const ElmsMetricCard({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.subtitle,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final p = ElmsPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.textSecondary,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: valueColor ?? p.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: p.textSecondary, fontSize: 10),
            ),
        ],
      ),
    );
  }
}
