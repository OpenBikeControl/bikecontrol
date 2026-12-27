import 'dart:io';

import 'package:bike_control/bluetooth/devices/openbikecontrol/obp_mdns_backend.dart';
import 'package:bike_control/bluetooth/devices/openbikecontrol/openbikecontrol_device.dart' show OpenBikeControlConstants;
import 'package:bike_control/services/debug_diagnostics.dart';
import 'package:bike_control/services/mdns_discovery_scan.dart';
import 'package:bike_control/services/network_self_test/network_check.dart';
import 'package:bike_control/services/network_self_test/network_probe_context.dart';
import 'package:bike_control/services/network_self_test/probes/passive_probes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prop/utils/advertised_service_registry.dart';
import 'package:prop/utils/network_address.dart';

DebugDiagnostics _diag({
  List<AdvertisedRecord> advertised = const [],
  String backend = 'nsd',
  String? hostLabel,
  bool holdsMulticastLock = false,
  List<DiscoveredMdnsService> discovered = const [],
  bool discoveryRan = true,
  AddressPickReport addressReport = const AddressPickReport(chosen: null, candidates: []),
  List<TcpServerInfo> servers = const [],
  PermissionsSnapshot permissions = const PermissionsSnapshot(localNetwork: null),
}) => DebugDiagnostics(
  advertised: advertised,
  backend: backend,
  hostLabel: hostLabel,
  holdsMulticastLock: holdsMulticastLock,
  discovered: discovered,
  discoveryRan: discoveryRan,
  addressReport: addressReport,
  servers: servers,
  permissions: permissions,
);

/// A context with no-op seams; every field can be overridden per test.
NetworkProbeContext ctx({
  DebugDiagnostics? snapshot,
  Object? snapshotError,
  bool emulatorStarted = true,
  bool trainerAppConnected = false,
  String? trainerAppName,
  ObpMdnsBackend backend = ObpMdnsBackend.platformDefault,
  String? advertisedHostname,
  String platform = 'macos',
  String methodServerLabel = 'OpenBikeControl',
  int methodPreferredPort = OpenBikeControlConstants.TCP_PORT,
}) => NetworkProbeContext(
  snapshot: snapshot,
  snapshotError: snapshotError,
  emulatorStarted: emulatorStarted,
  trainerAppConnected: trainerAppConnected,
  trainerAppConnectedNow: () => trainerAppConnected,
  trainerAppName: trainerAppName,
  backend: backend,
  advertisedHostname: advertisedHostname,
  platform: platform,
  methodServerLabel: methodServerLabel,
  methodPreferredPort: methodPreferredPort,
  resolve: (host) async => const [],
  tcpProbe: (address, port) async {},
  runProcess: (executable, arguments) async => ProcessResult(0, 0, '', ''),
  queryLog: () => const [],
  sleep: (d) async {},
  now: () => DateTime(2026, 8, 21),
  onWatchProgress: (progress) {},
);

void main() {
  group('methodListeningCheck', () {
    test('pass: OpenBikeControl server listens on the standard port', () {
      final check = methodListeningCheck(
        ctx(
          snapshot: _diag(
            servers: const [TcpServerInfo(label: 'OpenBikeControl', port: 36867, listening: true, hasClient: false)],
          ),
        ),
      );
      expect(check.id, NetworkCheckId.methodListening);
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail['port'], '36867');
      expect(check.fixes, isEmpty);
    });

    test('fail: emulator not started', () {
      final check = methodListeningCheck(ctx(emulatorStarted: false, snapshot: _diag()));
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.detail['reason'], 'not started');
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('fail: started but no OpenBikeControl server is listening', () {
      final check = methodListeningCheck(ctx(snapshot: _diag(servers: const [])));
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.fixes, [NetworkFixId.restartMethod]);
      expect(check.detail, {'want': 'OpenBikeControl', 'servers': 'none'});
    });

    // A support bundle listed the server as listening while this check had
    // failed: the failure now says what it looked for and what it saw.
    test('fail: names the servers it saw instead', () {
      final check = methodListeningCheck(
        ctx(
          methodServerLabel: 'DirCon',
          snapshot: _diag(
            servers: const [
              TcpServerInfo(label: 'Click', port: 36860, listening: true, hasClient: false),
              TcpServerInfo(label: 'DirCon', port: null, listening: false, hasClient: false),
            ],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.detail, {'want': 'DirCon', 'servers': 'Click:36860+DirCon:-'});
    });

    test('warn: listening on a non-standard port offers the restart fix', () {
      // The classic leak: a previous server instance kept 36867, so this one
      // walked up. A restart supersedes the leak and lands back on 36867 —
      // the rider should be offered exactly that instead of "force-close".
      final check = methodListeningCheck(
        ctx(
          snapshot: _diag(
            servers: const [TcpServerInfo(label: 'OpenBikeControl', port: 36869, listening: true, hasClient: false)],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.detail['port'], '36869');
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('unknown: snapshot is null because gather() threw (shared rule)', () {
      final error = Exception('boom');
      final check = methodListeningCheck(ctx(snapshot: null, snapshotError: error));
      expect(check.verdict, NetworkVerdict.unknown);
      expect(check.detail['error'], error.toString());
    });
  });

  group('methodListeningCheck examines the context\'s own network method', () {
    // A Rouvy rider's method is the Click server (prop's ClickEmulator), not
    // OpenBikeControl. With the label hard-wired the check reported "fail"
    // while Rouvy was happily connected.
    const clickListening = TcpServerInfo(label: 'Click', port: 36860, listening: true, hasClient: false);

    test('pass: only a Click server listens, and the context asks for Click on 36860', () {
      final check = methodListeningCheck(
        ctx(
          snapshot: _diag(servers: const [clickListening]),
          methodServerLabel: 'Click',
          methodPreferredPort: 36860,
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail['port'], '36860');
      expect(check.fixes, isEmpty);
    });

    test('warn: the Click server walked off its preferred port', () {
      final check = methodListeningCheck(
        ctx(
          snapshot: _diag(
            servers: const [TcpServerInfo(label: 'Click', port: 36861, listening: true, hasClient: false)],
          ),
          methodServerLabel: 'Click',
          methodPreferredPort: 36860,
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.detail['port'], '36861');
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('fail: a Click server does not satisfy a context asking for OpenBikeControl', () {
      final check = methodListeningCheck(ctx(snapshot: _diag(servers: const [clickListening])));
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('the context defaults to OpenBikeControl on its standard port', () {
      final context = NetworkProbeContext(
        snapshot: null,
        snapshotError: null,
        emulatorStarted: true,
        trainerAppConnected: false,
        trainerAppConnectedNow: () => false,
        trainerAppName: null,
        backend: ObpMdnsBackend.platformDefault,
        advertisedHostname: null,
        platform: 'macos',
        resolve: (host) async => const [],
        tcpProbe: (address, port) async {},
        runProcess: (executable, arguments) async => ProcessResult(0, 0, '', ''),
        queryLog: () => const [],
        sleep: (d) async {},
        now: () => DateTime(2026, 8, 21),
        onWatchProgress: (progress) {},
      );
      expect(context.methodServerLabel, 'OpenBikeControl');
      expect(context.methodPreferredPort, OpenBikeControlConstants.TCP_PORT);
    });
  });

  group('advertisedAddressCheck', () {
    test('fail: no address was chosen', () {
      final check = advertisedAddressCheck(ctx(snapshot: _diag()));
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('warn: chosen candidate is flagged virtual', () {
      final chosen = InternetAddress('10.8.0.5');
      final check = advertisedAddressCheck(
        ctx(
          snapshot: _diag(
            addressReport: AddressPickReport(
              chosen: chosen,
              candidates: const [
                AddressCandidate(interfaceName: 'docker0', address: '10.8.0.5', score: 10, isVirtual: true),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('warn: chosen candidate is a VPN tunnel by name, not the isVirtual flag', () {
      final chosen = InternetAddress('10.8.0.5');
      final check = advertisedAddressCheck(
        ctx(
          snapshot: _diag(
            addressReport: AddressPickReport(
              chosen: chosen,
              candidates: const [
                AddressCandidate(interfaceName: 'utun3', address: '10.8.0.5', score: 10, isVirtual: false),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('warn: at least two physical candidates on different subnets', () {
      final chosen = InternetAddress('192.168.1.5');
      final check = advertisedAddressCheck(
        ctx(
          snapshot: _diag(
            addressReport: AddressPickReport(
              chosen: chosen,
              candidates: const [
                AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 100, isVirtual: false),
                AddressCandidate(interfaceName: 'en1', address: '10.0.0.5', score: 90, isVirtual: false),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.fixes, isEmpty);
      expect(check.detail['en0'], '192.168.1.5=100');
      expect(check.detail['en1'], '10.0.0.5=90');
    });

    test('pass: a single physical LAN candidate is chosen', () {
      final chosen = InternetAddress('192.168.1.5');
      final check = advertisedAddressCheck(
        ctx(
          snapshot: _diag(
            addressReport: AddressPickReport(
              chosen: chosen,
              candidates: const [
                AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 100, isVirtual: false),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail['address'], '192.168.1.5');
      expect(check.fixes, isEmpty);
    });
  });

  // The home card's "your network looks unusual" step reads the same rule as
  // check 2, so the two can never disagree about which address is suspect.
  group('advertisedAddressWarning', () {
    test('null when no address was chosen — that is "no network", not this', () {
      expect(advertisedAddressWarning(const AddressPickReport(chosen: null, candidates: [])), isNull);
    });

    test('the address when the chosen candidate is flagged virtual', () {
      final report = AddressPickReport(
        chosen: InternetAddress('10.8.0.5'),
        candidates: const [AddressCandidate(interfaceName: 'docker0', address: '10.8.0.5', score: 10, isVirtual: true)],
      );
      expect(advertisedAddressWarning(report), '10.8.0.5');
    });

    test('the address when the chosen candidate is a VPN tunnel by name', () {
      final report = AddressPickReport(
        chosen: InternetAddress('10.5.0.2'),
        candidates: const [
          AddressCandidate(interfaceName: 'NordLynx', address: '10.5.0.2', score: 30, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarning(report), '10.5.0.2');
    });

    test('the address when a second physical interface on another subnet could just as well be it', () {
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.5'),
        candidates: const [
          AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'en1', address: '10.0.0.5', score: 30, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarning(report), '192.168.1.5');
    });

    test('null for a single physical LAN candidate', () {
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.5'),
        candidates: const [AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 40, isVirtual: false)],
      );
      expect(advertisedAddressWarning(report), isNull);
    });

    test('null when the LAN wins over an idle tunnel', () {
      // The picker demoted the tunnel; the rider is advertising the right
      // address and must not be told otherwise.
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.5'),
        candidates: const [
          AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'utun3', address: '10.5.0.2', score: -70, isVirtual: true),
        ],
      );
      expect(advertisedAddressWarning(report), isNull);
    });
  });

  // An iPhone always carries an `ipsec` interface with a 192.0.0.x address
  // (and Android a CLAT one from the same range). Neither is a LAN anyone can
  // reach, so it must never count as "a second network the app could be on".
  group('extra interfaces next to the LAN are not a competing network', () {
    const iphoneOnWifi = [
      AddressCandidate(interfaceName: 'en0', address: '192.168.1.23', score: 40, isVirtual: false),
      AddressCandidate(interfaceName: 'ipsec2', address: '192.0.0.6', score: -199, isVirtual: false),
      AddressCandidate(interfaceName: 'pdp_ip0', address: '10.140.12.7', score: -70, isVirtual: true),
    ];

    test('advertisedAddressCheck passes for an iPhone on Wi-Fi', () {
      final check = advertisedAddressCheck(
        ctx(
          platform: 'ios',
          snapshot: _diag(
            addressReport: AddressPickReport(chosen: InternetAddress('192.168.1.23'), candidates: iphoneOnWifi),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('the Ride card does not flag the LAN address', () {
      final report = AddressPickReport(chosen: InternetAddress('192.168.1.23'), candidates: iphoneOnWifi);
      expect(advertisedAddressWarning(report), isNull);
      expect(advertisedAddressWarningKind(report), isNull);
    });

    test('a link-local adapter is no competing network either', () {
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.23'),
        candidates: const [
          AddressCandidate(interfaceName: 'en0', address: '192.168.1.23', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'en7', address: '169.254.10.3', score: -199, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarning(report), isNull);
    });

    test('a VPN tunnel is reported by the VPN row, not as a second network', () {
      // A real IKEv2 VPN on iOS rides on ipsec with a routable address; the
      // LAN still wins the pick, and the VPN row is the one that says so.
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.23'),
        candidates: const [
          AddressCandidate(interfaceName: 'en0', address: '192.168.1.23', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'ipsec0', address: '10.7.0.2', score: 30, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarning(report), isNull);
    });

    // Field report (Oplus/OnePlus/Realme phones): a vendor gateway NIC `vgate0`
    // sits next to the home Wi-Fi, and the Ride card called the rider's real
    // 192.168.178.x address "a VPN or hotspot address".
    test('an Android vendor vgate0 interface does not flag the home Wi-Fi address', () {
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.178.133'),
        candidates: const [
          AddressCandidate(interfaceName: 'wlan0', address: '192.168.178.133', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'vgate0', address: '172.30.225.86', score: 20, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarning(report), isNull);
      expect(advertisedAddressWarningKind(report), isNull);
      final check = advertisedAddressCheck(ctx(platform: 'android', snapshot: _diag(addressReport: report)));
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('an unrecognised extra interface is no second network either', () {
      // Only adapters that look like a real Wi-Fi/Ethernet port can be the
      // network the app is on; vendor and virtual NICs come and go by name.
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.23'),
        candidates: const [
          AddressCandidate(interfaceName: 'wlan0', address: '192.168.1.23', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'oem_vnic3', address: '10.33.0.4', score: 30, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarning(report), isNull);
    });

    test('Windows Ethernet and Wi-Fi on different subnets still warn as two networks', () {
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.5'),
        candidates: const [
          AddressCandidate(interfaceName: 'Ethernet', address: '192.168.1.5', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'Wi-Fi', address: '10.0.0.5', score: 30, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarningKind(report), AddressWarningKind.twoNetworks);
    });

    test('two real adapters on different subnets still warn, as a second network', () {
      final report = AddressPickReport(
        chosen: InternetAddress('192.168.1.5'),
        candidates: const [
          AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 40, isVirtual: false),
          AddressCandidate(interfaceName: 'en1', address: '10.0.0.5', score: 30, isVirtual: false),
        ],
      );
      expect(advertisedAddressWarningKind(report), AddressWarningKind.twoNetworks);
    });

    test('a tunnel pick is the VPN kind', () {
      final report = AddressPickReport(
        chosen: InternetAddress('10.5.0.2'),
        candidates: const [AddressCandidate(interfaceName: 'utun3', address: '10.5.0.2', score: 30, isVirtual: false)],
      );
      expect(advertisedAddressWarningKind(report), AddressWarningKind.unreachable);
    });
  });

  // A phone with Wi-Fi off advertises its mobile-data address. Turning a VPN
  // off does nothing for that — joining the trainer app's Wi-Fi does.
  group('a phone on mobile data only', () {
    const iphoneOnCellular = [
      AddressCandidate(interfaceName: 'pdp_ip0', address: '10.140.12.7', score: -70, isVirtual: true),
      AddressCandidate(interfaceName: 'ipsec2', address: '192.0.0.6', score: -199, isVirtual: false),
    ];

    test('the Ride card flags it as "not on Wi-Fi"', () {
      final report = AddressPickReport(chosen: InternetAddress('10.140.12.7'), candidates: iphoneOnCellular);
      expect(advertisedAddressWarning(report), '10.140.12.7');
      expect(advertisedAddressWarningKind(report), AddressWarningKind.noWifi);
    });

    test('no warning when advertising on loopback: the app on this phone reaches it', () {
      final report = AddressPickReport(chosen: InternetAddress.loopbackIPv4, candidates: iphoneOnCellular);
      expect(advertisedAddressWarningKind(report), isNull);
      expect(advertisedAddressWarning(report), isNull);
      final check = advertisedAddressCheck(ctx(platform: 'ios', snapshot: _diag(addressReport: report)));
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('an Android phone on rmnet is the same', () {
      final report = AddressPickReport(
        chosen: InternetAddress('100.81.4.9'),
        candidates: const [
          AddressCandidate(interfaceName: 'rmnet_data0', address: '100.81.4.9', score: -90, isVirtual: true),
        ],
      );
      expect(advertisedAddressWarningKind(report), AddressWarningKind.noWifi);
    });

    test('advertisedAddressCheck warns with a no-Wi-Fi note and no pointless restart', () {
      final check = advertisedAddressCheck(
        ctx(
          platform: 'ios',
          snapshot: _diag(
            addressReport: AddressPickReport(chosen: InternetAddress('10.140.12.7'), candidates: iphoneOnCellular),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.detail['note'], 'no wifi');
      expect(check.fixes, isNot(contains(NetworkFixId.restartMethod)));
    });
  });

  group('vpnCheck', () {
    test('pass: no tunnel candidates', () {
      final check = vpnCheck(
        ctx(
          snapshot: _diag(
            addressReport: const AddressPickReport(
              chosen: null,
              candidates: [
                AddressCandidate(interfaceName: 'en0', address: '192.168.1.5', score: 100, isVirtual: false),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.fixes, isEmpty);
    });

    test('pass: tunnel candidates are all in the CGNAT mesh range', () {
      final check = vpnCheck(
        ctx(
          snapshot: _diag(
            addressReport: const AddressPickReport(
              chosen: null,
              candidates: [AddressCandidate(interfaceName: 'utun4', address: '100.64.0.5', score: 10, isVirtual: true)],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail['note'], 'mesh');
      expect(check.detail['utun4'], '100.64.0.5');
    });

    test('warn: a non-mesh VPN tunnel is active', () {
      final check = vpnCheck(
        ctx(
          snapshot: _diag(
            addressReport: const AddressPickReport(
              chosen: null,
              candidates: [AddressCandidate(interfaceName: 'utun3', address: '10.8.0.5', score: 10, isVirtual: true)],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.detail['utun3'], '10.8.0.5');
      expect(check.fixes, isEmpty);
    });

    test('pass: the iPhone ipsec interface on 192.0.0.x is no VPN', () {
      final check = vpnCheck(
        ctx(
          platform: 'ios',
          snapshot: _diag(
            addressReport: const AddressPickReport(
              chosen: null,
              candidates: [
                AddressCandidate(interfaceName: 'en0', address: '192.168.1.23', score: 40, isVirtual: false),
                AddressCandidate(interfaceName: 'ipsec2', address: '192.0.0.6', score: -199, isVirtual: false),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });

    // An iPhone with no VPN: the carrier's IMS / Wi-Fi-calling tunnel shows
    // up as ipsec interfaces sharing the cellular pdp_ip address.
    const carrierTunnelCandidates = [
      AddressCandidate(interfaceName: 'pdp_ip0', address: '10.194.45.153', score: -70, isVirtual: true),
      AddressCandidate(interfaceName: 'pdp_ip2', address: '10.230.165.219', score: -70, isVirtual: true),
      AddressCandidate(interfaceName: 'en0', address: '192.168.1.96', score: 40, isVirtual: false),
      AddressCandidate(interfaceName: 'ipsec2', address: '10.230.165.219', score: -199, isVirtual: false),
      AddressCandidate(interfaceName: 'ipsec3', address: '10.230.165.219', score: -199, isVirtual: false),
    ];

    test('pass: ipsec tunnels on the cellular address are the carrier\'s, not a VPN', () {
      final check = vpnCheck(
        ctx(
          platform: 'ios',
          snapshot: _diag(
            addressReport: const AddressPickReport(chosen: null, candidates: carrierTunnelCandidates),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail, isEmpty);
    });

    test('warn: a real VPN next to the carrier tunnel still counts', () {
      final check = vpnCheck(
        ctx(
          platform: 'ios',
          snapshot: _diag(
            addressReport: const AddressPickReport(
              chosen: null,
              candidates: [
                ...carrierTunnelCandidates,
                AddressCandidate(interfaceName: 'utun4', address: '10.8.0.2', score: -70, isVirtual: true),
                AddressCandidate(interfaceName: 'ipsec4', address: '10.99.0.7', score: -199, isVirtual: false),
              ],
            ),
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.detail, {'utun4': '10.8.0.2', 'ipsec4': '10.99.0.7'});
    });
  });

  group('advertisementVisibleCheck', () {
    test('pass: our own advertisement was discovered', () {
      final check = advertisementVisibleCheck(
        ctx(
          snapshot: _diag(
            advertised: [
              AdvertisedRecord(
                name: 'BikeControl',
                type: '_openbikecontrol._tcp',
                port: 36867,
                address: '192.168.1.5',
                txt: {},
              ),
            ],
            discovered: const [
              DiscoveredMdnsService(
                type: '_openbikecontrol._tcp',
                name: 'BikeControl',
                host: '192.168.1.5',
                port: 36867,
                txt: {},
                isSelf: true,
              ),
            ],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('skipped: discovery did not run', () {
      final check = advertisementVisibleCheck(ctx(snapshot: _diag(discoveryRan: false)));
      expect(check.verdict, NetworkVerdict.skipped);
    });

    test('fail: discovery ran but our advertisement was not seen', () {
      final check = advertisementVisibleCheck(
        ctx(
          snapshot: _diag(
            advertised: [
              AdvertisedRecord(
                name: 'BikeControl',
                type: '_openbikecontrol._tcp',
                port: 36867,
                address: '192.168.1.5',
                txt: {},
              ),
            ],
            discovered: const [],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.detail['hint'], 'advertisement not seen by the OS browser');
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    // Zwift rides on DirCon: with a trainer bridged over WiFi the method's
    // advertisement is the trainer's own "<trainer> - BikeControl" record, and
    // there is no record literally named "BikeControl" at all.
    final bridgedTrainer = AdvertisedRecord(
      name: 'KICKR CORE 73D3 - BikeControl',
      type: '_wahoo-fitness-tnp._tcp',
      port: 36868,
      address: '192.168.88.9',
      txt: {},
    );
    const dirconServer = TcpServerInfo(label: 'DirCon', port: 36868, listening: true, hasClient: false);

    test('pass: Zwift — the bridged trainer DirCon advertisement was discovered', () {
      final check = advertisementVisibleCheck(
        ctx(
          methodServerLabel: 'DirCon',
          methodPreferredPort: 36868,
          snapshot: _diag(
            servers: const [dirconServer],
            advertised: [bridgedTrainer],
            discovered: const [
              DiscoveredMdnsService(
                type: '_wahoo-fitness-tnp._tcp',
                name: 'KICKR CORE 73D3 - BikeControl',
                host: 'KICKR-CORE-73D3---BikeControl.local.',
                port: 36868,
                txt: {},
                isSelf: true,
              ),
            ],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('fail: Zwift — the DirCon advertisement was not discovered', () {
      final check = advertisementVisibleCheck(
        ctx(
          methodServerLabel: 'DirCon',
          methodPreferredPort: 36868,
          snapshot: _diag(
            servers: const [
              dirconServer,
              TcpServerInfo(label: 'Click', port: 36860, listening: true, hasClient: false),
            ],
            advertised: [
              bridgedTrainer,
              AdvertisedRecord(
                name: 'KICKR BIKE PRO BikeControl',
                type: '_wahoo-fitness-tnp._tcp',
                port: 36860,
                address: '192.168.88.9',
                txt: {},
              ),
            ],
            // Only the Click record came back. Same service type, but it is
            // not the method under test, so it must not count.
            discovered: const [
              DiscoveredMdnsService(
                type: '_wahoo-fitness-tnp._tcp',
                name: 'KICKR BIKE PRO BikeControl',
                host: '192.168.88.9',
                port: 36860,
                txt: {},
                isSelf: true,
              ),
            ],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.detail['hint'], 'advertisement not seen by the OS browser');
      expect(check.fixes, [NetworkFixId.restartMethod]);
    });

    test('pass: Rouvy — the Click advertisement was discovered', () {
      final check = advertisementVisibleCheck(
        ctx(
          methodServerLabel: 'Click',
          methodPreferredPort: 36860,
          snapshot: _diag(
            servers: const [TcpServerInfo(label: 'Click', port: 36860, listening: true, hasClient: false)],
            advertised: [
              AdvertisedRecord(
                name: 'KICKR BIKE PRO BikeControl',
                type: '_wahoo-fitness-tnp._tcp',
                port: 36860,
                address: '192.168.1.5',
                txt: {},
              ),
            ],
            discovered: const [
              DiscoveredMdnsService(
                type: '_wahoo-fitness-tnp._tcp',
                name: 'KICKR BIKE PRO BikeControl',
                host: '192.168.1.5',
                port: 36860,
                txt: {},
                isSelf: true,
              ),
            ],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('pass: OpenBikeControl on a walked-up port is still matched to its server', () {
      final check = advertisementVisibleCheck(
        ctx(
          snapshot: _diag(
            servers: const [TcpServerInfo(label: 'OpenBikeControl', port: 36869, listening: true, hasClient: false)],
            advertised: [
              AdvertisedRecord(
                name: 'BikeControl',
                type: '_openbikecontrol._tcp',
                port: 36869,
                address: '192.168.1.5',
                txt: {},
              ),
            ],
            discovered: const [
              DiscoveredMdnsService(
                type: '_openbikecontrol._tcp',
                name: 'BikeControl',
                host: '192.168.1.5',
                port: 36869,
                txt: {},
                isSelf: true,
              ),
            ],
          ),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });
  });

  group('localNetworkPermissionCheck', () {
    test('skipped: platform has no such permission', () {
      final check = localNetworkPermissionCheck(ctx(platform: 'windows', snapshot: _diag()));
      expect(check.verdict, NetworkVerdict.skipped);
    });

    test('fail: permission denied', () {
      final check = localNetworkPermissionCheck(
        ctx(
          platform: 'macos',
          snapshot: _diag(permissions: const PermissionsSnapshot(localNetwork: LocalNetworkStatus.denied)),
        ),
      );
      expect(check.verdict, NetworkVerdict.fail);
      expect(check.fixes, [NetworkFixId.openLocalNetworkSettings]);
    });

    test('unknown: status could not be determined', () {
      final check = localNetworkPermissionCheck(
        ctx(
          platform: 'ios',
          snapshot: _diag(permissions: const PermissionsSnapshot(localNetwork: LocalNetworkStatus.unknown)),
        ),
      );
      expect(check.verdict, NetworkVerdict.unknown);
    });

    test('unknown: no permission status at all (e.g. snapshot missing)', () {
      final check = localNetworkPermissionCheck(ctx(platform: 'macos', snapshot: null));
      expect(check.verdict, NetworkVerdict.unknown);
    });

    test('pass: permission granted', () {
      final check = localNetworkPermissionCheck(
        ctx(
          platform: 'macos',
          snapshot: _diag(permissions: const PermissionsSnapshot(localNetwork: LocalNetworkStatus.granted)),
        ),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.fixes, isEmpty);
    });
  });

  group('backendCheck', () {
    test('pass: platform-default backend, hostname reported', () {
      final check = backendCheck(
        ctx(backend: ObpMdnsBackend.platformDefault, advertisedHostname: 'bikecontrol.local'),
      );
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail['backend'], ObpMdnsBackend.platformDefault.name);
      expect(check.detail['hostname'], 'bikecontrol.local');
      expect(check.fixes, isEmpty);
    });

    test('pass: OS-responder backend offers switching back, no hostname known', () {
      final check = backendCheck(ctx(backend: ObpMdnsBackend.osResponder, advertisedHostname: null));
      expect(check.verdict, NetworkVerdict.pass);
      expect(check.detail['backend'], ObpMdnsBackend.osResponder.name);
      expect(check.detail.containsKey('hostname'), isFalse);
      expect(check.fixes, [NetworkFixId.useResponderForObc]);
    });
  });

  group('multicastLockCheck', () {
    test('skipped: not Android', () {
      final check = multicastLockCheck(ctx(platform: 'macos', snapshot: _diag()));
      expect(check.verdict, NetworkVerdict.skipped);
    });

    test('skipped: OS responder backend manages its own multicast', () {
      final check = multicastLockCheck(
        ctx(
          platform: 'android',
          backend: ObpMdnsBackend.osResponder,
          snapshot: _diag(holdsMulticastLock: false),
        ),
      );
      expect(check.verdict, NetworkVerdict.skipped);
      expect(check.detail['reason'], 'os responder manages its own multicast');
    });

    test('skipped: OBC is not advertising', () {
      final check = multicastLockCheck(
        ctx(
          platform: 'android',
          backend: ObpMdnsBackend.platformDefault,
          emulatorStarted: false,
          snapshot: _diag(holdsMulticastLock: false),
        ),
      );
      expect(check.verdict, NetworkVerdict.skipped);
    });

    test('pass: multicast lock is held', () {
      final check = multicastLockCheck(
        ctx(platform: 'android', backend: ObpMdnsBackend.platformDefault, snapshot: _diag(holdsMulticastLock: true)),
      );
      expect(check.verdict, NetworkVerdict.pass);
    });

    test('warn: multicast lock is not held', () {
      final check = multicastLockCheck(
        ctx(platform: 'android', backend: ObpMdnsBackend.platformDefault, snapshot: _diag(holdsMulticastLock: false)),
      );
      expect(check.verdict, NetworkVerdict.warn);
      expect(check.fixes, isEmpty);
    });
  });
}
