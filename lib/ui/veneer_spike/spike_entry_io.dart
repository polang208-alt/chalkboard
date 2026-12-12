import 'package:flutter/widgets.dart';

import '../home.dart';
import 'veneer_spike_page.dart';

/// `--dart-define=VENEER_SPIKE=1` 才进尖刺页；否则照常进主界面。
const bool kVeneerSpike = bool.fromEnvironment('VENEER_SPIKE');

Widget spikeHome() =>
    kVeneerSpike ? const VeneerSpikePage() : const ChalkboardHome();
