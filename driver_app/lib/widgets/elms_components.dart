import 'package:flutter/material.dart';

import '../theme/driver_hud_theme.dart';

/// Reviewed, deterministic localized phrases for ELMS DRIVE (English, Telugu, Tamil).
/// Never uses generative AI at runtime for urgent driving instructions.
class ElmsLocalizedPhrases {
  static const Map<String, Map<String, String>> _headlines = {
    'en': {
      'NO_ALERT_FRESH': 'No active advisory',
      'NO_ALERT_STALE': 'Connection unavailable',
      'PASSED': 'Emergency advisory ended',
      'CLEARED': 'Emergency advisory ended',
      'EXPIRED': 'Advisory expired — check traffic',
      'GENERAL_WARNING': 'Emergency vehicle approaching. Give way when safe.',
      'STAY_IN_LANE': 'Emergency passing adjacent. Hold lane when safe.',
      'MOVE_LEFT_WHEN_SAFE': 'Emergency approaching. Move left when safe.',
      'MOVE_RIGHT_WHEN_SAFE': 'Emergency approaching. Move right when safe.',
      'SLOW_DOWN_AND_KEEP_CLEAR': 'Emergency very close. Slow down & keep clear.',
    },
    'te': {
      'NO_ALERT_FRESH': 'ప్రస్తుతం అత్యవసర హెచ్చరిక లేదు',
      'NO_ALERT_STALE': 'కనెక్షన్ అందుబాటులో లేదు',
      'PASSED': 'అత్యవసర హెచ్చరిక ముగిసింది',
      'CLEARED': 'అత్యవసర హెచ్చరిక ముగిసింది',
      'EXPIRED': 'హెచ్చరిక గడువు ముగిసింది — ట్రాఫిక్ గమనించండి',
      'GENERAL_WARNING': 'అత్యవసర వాహనం వస్తోంది. సురక్షితంగా ఉన్నప్పుడు దారి ఇవ్వండి.',
      'STAY_IN_LANE': 'పక్క లేన్ ద్వారా అత్యవసర వాహనం వెళుతోంది. మీ లేన్‌లో ఉండండి.',
      'MOVE_LEFT_WHEN_SAFE': 'అత్యవసర వాహనం వస్తోంది. సురక్షితమైతే ఎడమవైపుకు వెళ్ళండి.',
      'MOVE_RIGHT_WHEN_SAFE': 'అత్యవసర వాహనం వస్తోంది. సురక్షితమైతే కుడివైపుకు వెళ్ళండి.',
      'SLOW_DOWN_AND_KEEP_CLEAR': 'అత్యవసర వాహనం చాలా దగ్గరలో ఉంది. వేగం తగ్గించి దారి ఖాళీ చేయండి.',
    },
    'ta': {
      'NO_ALERT_FRESH': 'தற்போது அவசர எச்சரிக்கை இல்லை',
      'NO_ALERT_STALE': 'இணைப்பு கிடைக்கவில்லை',
      'PASSED': 'அவசர எச்சரிக்கை முடிந்தது',
      'CLEARED': 'அவசர எச்சரிக்கை முடிந்தது',
      'EXPIRED': 'எச்சரிக்கை காலாவதியானது — போக்குவரத்தை கவனிக்கவும்',
      'GENERAL_WARNING': 'அவசர வாகனம் வருகிறது. பாதுகாப்பாக இருக்கும்போது வழி விடவும்.',
      'STAY_IN_LANE': 'அவசர வாகனம் அருகில் செல்கிறது. உங்கள் பாதையில் இருங்கள்.',
      'MOVE_LEFT_WHEN_SAFE': 'அவசர வாகனம் வருகிறது. பாதுகாப்பானால் இடதுபுறம் செல்லவும்.',
      'MOVE_RIGHT_WHEN_SAFE': 'அவசர வாகனம் வருகிறது. பாதுகாப்பானால் வலதுபுறம் செல்லவும்.',
      'SLOW_DOWN_AND_KEEP_CLEAR': 'அவசர வாகனம் மிக அருகில் உள்ளது. வேகத்தைக் குறைத்து வழி விடவும்.',
    },
  };

  static const Map<String, String> languageNames = {
    'en': 'English',
    'te': 'తెలుగు (Telugu)',
    'ta': 'தமிழ் (Tamil)',
  };

  static const Map<String, String> ttsLocales = {
    'en': 'en-US',
    'te': 'te-IN',
    'ta': 'ta-IN',
  };

  static String headline({
    required String lang,
    required String action,
    required String severity,
    required bool dataFresh,
  }) {
    final table = _headlines[lang] ?? _headlines['en']!;
    if (action == 'NO_ALERT') {
      if (severity == 'PASSED' || severity == 'CLEARED') {
        return table['CLEARED']!;
      }
      if (severity == 'EXPIRED') {
        return table['EXPIRED']!;
      }
      return dataFresh ? table['NO_ALERT_FRESH']! : table['NO_ALERT_STALE']!;
    }
    return table[action] ?? table['GENERAL_WARNING']!;
  }

  static String ttsPhrase(String lang, String action) {
    final table = _headlines[lang] ?? _headlines['en']!;
    return table[action] ?? '';
  }
}

class DriverFreshnessBadge extends StatelessWidget {
  const DriverFreshnessBadge({
    super.key,
    required this.isFresh,
    required this.ageLabel,
  });

  final bool isFresh;
  final String ageLabel;

  @override
  Widget build(BuildContext context) {
    final p = DriverPalette.of(context);
    final fg = isFresh ? p.emerald : p.amber;
    final bg = isFresh ? p.softMint : p.amberContainer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isFresh ? Icons.verified_outlined : Icons.schedule_rounded, size: 12, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              ageLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
