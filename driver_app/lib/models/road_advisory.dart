/// Citizen-facing wording deliberately does not expose the research engine's
/// suggested lane manoeuvres. Direction describes the emergency's approximate
/// location only; it never commands a turn or claims a clear lane.
class RoadAdvisory {
  const RoadAdvisory({
    required this.action,
    this.vehicleType = 'UNKNOWN',
    this.direction = 'UNKNOWN',
    this.multiple = false,
    this.citizen = false,
  });

  final String action;
  final String vehicleType;
  final String direction;
  final bool multiple;
  final bool citizen;

  static const languages = {
    'en': 'English',
    'te': 'తెలుగు',
    'ta': 'தமிழ்',
    'hi': 'हिन्दी',
  };
  static const locales = {
    'en': 'en-IN',
    'te': 'te-IN',
    'ta': 'ta-IN',
    'hi': 'hi-IN',
  };
  static const actions = {
    'GENERAL_WARNING',
    'STAY_IN_LANE',
    'MOVE_LEFT_WHEN_SAFE',
    'MOVE_RIGHT_WHEN_SAFE',
    'SLOW_DOWN_AND_KEEP_CLEAR',
  };
  bool get actionable => actions.contains(action);
  bool get critical => action == 'SLOW_DOWN_AND_KEEP_CLEAR';

  String get typeLabel => multiple
      ? 'Emergency vehicles'
      : switch (vehicleType) {
          'AMBULANCE' => 'Ambulance',
          'FIRE' => 'Fire engine',
          'POLICE' => 'Police vehicle',
          _ => 'Emergency vehicle',
        };

  String get sourceLabel => multiple
      ? ''
      : switch (direction) {
          'BEHIND' => 'Approximately behind you',
          'AHEAD' => 'Approximately ahead of you',
          'NORTH' => 'Approximately to your north',
          'EAST' => 'Approximately to your east',
          'SOUTH' => 'Approximately to your south',
          'WEST' => 'Approximately to your west',
          _ => '',
        };

  String get headline => multiple
      ? 'MULTIPLE EMERGENCY VEHICLES'
      : critical
      ? '${typeLabel.toUpperCase()} VERY CLOSE'
      : '${typeLabel.toUpperCase()} NEARBY';
  String get notificationBody => [
    if (sourceLabel.isNotEmpty) sourceLabel,
    citizen
        ? 'Stay attentive and keep clear of moving traffic when safe.'
        : 'Check surroundings. Give way only when safe.',
  ].join('. ');

  // Text and speech are independent of device locale. Installed TTS engines
  // are checked at playback; unsupported languages fall back to English.
  String spoken(String language) {
    if (!actionable) return '';
    final types = switch (language) {
      'te' => [
        'అంబులెన్స్',
        'అగ్నిమాపక వాహనం',
        'పోలీసు వాహనం',
        'అత్యవసర వాహనం',
        'అత్యవసర వాహనాలు',
      ],
      'ta' => [
        'ஆம்புலன்ஸ்',
        'தீயணைப்பு வாகனம்',
        'காவல் வாகனம்',
        'அவசர வாகனம்',
        'அவசர வாகனங்கள்',
      ],
      'hi' => [
        'एम्बुलेंस',
        'दमकल वाहन',
        'पुलिस वाहन',
        'आपातकालीन वाहन',
        'आपातकालीन वाहन',
      ],
      _ => [
        'Ambulance',
        'Fire engine',
        'Police vehicle',
        'Emergency vehicle',
        'Emergency vehicles',
      ],
    };
    final i = multiple
        ? 4
        : switch (vehicleType) {
            'AMBULANCE' => 0,
            'FIRE' => 1,
            'POLICE' => 2,
            _ => 3,
          };
    final name = types[i];
    // Relative direction only when the backend can conservatively estimate it.
    final dir = multiple ? 'UNKNOWN' : direction;
    final where = switch (language) {
      'te' => switch (dir) {
        'BEHIND' => 'మీ వెనుక వైపు',
        'AHEAD' => 'మీ ముందు వైపు',
        'NORTH' => 'ఉత్తర దిశలో',
        'EAST' => 'తూర్పు దిశలో',
        'SOUTH' => 'దక్షిణ దిశలో',
        'WEST' => 'పడమర దిశలో',
        _ => 'సమీపంలో',
      },
      'ta' => switch (dir) {
        'BEHIND' => 'உங்களுக்குப் பின்னால்',
        'AHEAD' => 'உங்களுக்கு முன்னால்',
        'NORTH' => 'வடக்கில்',
        'EAST' => 'கிழக்கில்',
        'SOUTH' => 'தெற்கில்',
        'WEST' => 'மேற்கில்',
        _ => 'அருகில்',
      },
      'hi' => switch (dir) {
        'BEHIND' => 'आपके पीछे',
        'AHEAD' => 'आपके आगे',
        'NORTH' => 'उत्तर की ओर',
        'EAST' => 'पूर्व की ओर',
        'SOUTH' => 'दक्षिण की ओर',
        'WEST' => 'पश्चिम की ओर',
        _ => 'पास में',
      },
      _ => sourceLabel.isEmpty ? 'nearby' : sourceLabel.toLowerCase(),
    };
    return switch (language) {
      'te' =>
        citizen
            ? '$name $where. జాగ్రత్తగా ఉండండి. వాహనాలకు దూరంగా ఉండండి.'
            : '$name $where. చుట్టూ చూసి, సురక్షితంగా ఉన్నప్పుడు మాత్రమే దారి ఇవ్వండి.',
      'ta' =>
        citizen
            ? '$name $where. கவனமாக இருங்கள். நகரும் வாகனங்களிலிருந்து விலகி இருங்கள்.'
            : '$name $where. சுற்றிலும் கவனித்து, பாதுகாப்பாக இருக்கும்போது மட்டும் வழி விடுங்கள்.',
      'hi' =>
        citizen
            ? '$name $where. सतर्क रहें और चलते वाहनों से दूर रहें।'
            : '$name $where. आसपास देखें और सुरक्षित होने पर ही रास्ता दें।',
      _ =>
        citizen
            ? '$name $where. Stay attentive and keep clear of moving traffic.'
            : '$name ${critical ? 'very close' : where}. Check surroundings. Give way only when safe.',
    };
  }
}
