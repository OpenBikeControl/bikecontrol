import 'package:bike_control/utils/keymap/apps/supported_app.dart';

import '../keymap.dart';

/// A trainer app that implements the open OpenBikeControl protocol and needs
/// nothing beyond its connection methods, links and logo: button events arrive
/// over the protocol, so there is no keyboard keymap.
///
/// Apps with their own behaviour (default buttons, mDNS TXT entries, ...) keep
/// a class of their own, like [Grimpa] or [RideCave].
class OpenBikeControlTrainerApp extends SupportedApp {
  final List<(AppConnectionMethod, ConnectionSupport)> _connections;
  final String _logo;
  final String _officialUrl;
  final Set<TrainerConnectionType> _transports;

  @override
  final bool runsInBrowser;

  OpenBikeControlTrainerApp({
    required super.name,
    required String logo,
    required String officialUrl,
    bool mdns = false,
    bool wifiTrainers = false,
    this.runsInBrowser = false,
  }) : _logo = logo,
       _officialUrl = officialUrl,
       _connections = [
         if (mdns) (AppConnectionMethod.obpMdns, ConnectionSupport.supported),
         (AppConnectionMethod.obpBle, ConnectionSupport.supported),
       ],
       _transports = {TrainerConnectionType.bluetooth, if (wifiTrainers) TrainerConnectionType.wifi},
       super(
         packageName: name,
         officialIntegration: true,
         keymap: Keymap(keyPairs: []),
       );

  @override
  List<(AppConnectionMethod, ConnectionSupport)> get connections => _connections;

  @override
  String? get logoAsset => 'assets/$_logo';

  /// An over-the-air patch can't add assets on a computer or to a release
  /// before 8.3, so builds without the bundled logo load it from openbikecontrol.org.
  @override
  String? get logoUrl => 'https://openbikecontrol.org/implementations/$_logo';

  @override
  String? get officialUrl => _officialUrl;

  @override
  Set<TrainerConnectionType> get virtualShiftingTransports => _transports;

  /// The trainer apps listed as implemented in the OpenBikeControl protocol
  /// repository (https://github.com/OpenBikeControl/openbikecontrol-protocol).
  static List<OpenBikeControlTrainerApp> get all => [
    OpenBikeControlTrainerApp(name: 'icTrainer', logo: 'ictrainer.png', officialUrl: 'https://www.ictrainer.com'),
    OpenBikeControlTrainerApp(
      name: 'Auuki',
      logo: 'auuki.png',
      officialUrl: 'https://auuki.com',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'VoxVelo',
      logo: 'voxvelo.png',
      officialUrl: 'https://github.com/michidk/VoxVelo',
      mdns: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'VeloWorkout',
      logo: 'veloworkout.png',
      officialUrl: 'https://veloworkout.com',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'Pedalparty',
      logo: 'pedalparty.png',
      officialUrl: 'https://pedalparty.cc',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(name: 'VeloPopuli', logo: 'velopopuli.png', officialUrl: 'https://velopopuli.com'),
    OpenBikeControlTrainerApp(
      name: 'Vieta',
      logo: 'vieta.png',
      officialUrl: 'https://vieta.cc',
      mdns: true,
      wifiTrainers: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'DirtWatts',
      logo: 'dirtwatts.png',
      officialUrl: 'https://dirtwatts.com',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'WattLog.pro',
      logo: 'wattlog.png',
      officialUrl: 'https://wattlog.pro',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(name: 'REZVIVO', logo: 'rezvivo.png', officialUrl: 'https://rezvivo.com'),
    OpenBikeControlTrainerApp(
      name: 'OpenRadlr',
      logo: 'openradlr.png',
      officialUrl: 'https://openradlr.com',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'zwoTrainer',
      logo: 'zwotrainer.png',
      officialUrl: 'https://steffenr.github.io/zwo-trainer/',
    ),
    OpenBikeControlTrainerApp(
      name: 'Incyclist',
      logo: 'incyclist.png',
      officialUrl: 'https://incyclist.com',
      mdns: true,
      wifiTrainers: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'Tour du Pain',
      logo: 'tour-du-pain.png',
      officialUrl: 'https://tourdupain.app',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'Rampida',
      logo: 'rampida.png',
      officialUrl: 'https://rampida.com',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'Everycol',
      logo: 'everycol.png',
      officialUrl: 'https://everycol.com',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'PedalCraft',
      logo: 'pedalcraft.png',
      officialUrl: 'https://pedalcraft.online',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(
      name: 'suffer.online',
      logo: 'suffer-online.png',
      officialUrl: 'https://suffer.online',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(name: 'Kardiacs', logo: 'kardiacs.png', officialUrl: 'https://kardiacs.com'),
    OpenBikeControlTrainerApp(name: 'Sueur', logo: 'sueur.png', officialUrl: 'https://sueur.app', mdns: true),
    OpenBikeControlTrainerApp(name: 'TrainerKit', logo: 'trainerkit.png', officialUrl: 'https://trainerkitapp.com'),
    OpenBikeControlTrainerApp(name: 'Pedal Mania', logo: 'pedal-mania.png', officialUrl: 'https://pedalmania.cc'),
    OpenBikeControlTrainerApp(
      name: 'Warp',
      logo: 'warp.png',
      officialUrl: 'https://ridewarp.cc',
      runsInBrowser: true,
    ),
    OpenBikeControlTrainerApp(name: 'hupser', logo: 'hupser.png', officialUrl: 'https://hupser.app'),
    OpenBikeControlTrainerApp(name: 'SaddleOut', logo: 'saddleout.png', officialUrl: 'https://saddleout.com'),
  ];
}
