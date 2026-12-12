import 'package:flutter/widgets.dart';
import 'package:veneer/veneer.dart';

import '../home.dart';
import 'veneer_spike_page.dart';

/// `--dart-define=VENEER_SPIKE=1` 才进尖刺页；否则照常进主界面。
const bool kVeneerSpike = bool.fromEnvironment('VENEER_SPIKE');

Widget spikeHome() =>
    kVeneerSpike ? const VeneerSpikePage() : const ChalkboardHome();

/// 让原生 chrome 给 Flutter 的对话框与面板让位。
List<NavigatorObserver> spikeObservers() =>
    kVeneerSpike ? [VeneerNavigatorObserver()] : const [];
