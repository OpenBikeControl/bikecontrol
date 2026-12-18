import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bike_control/bluetooth/devices/base_device.dart';
import 'package:bike_control/bluetooth/devices/cycplus/cycplus_bc2.dart';
import 'package:bike_control/bluetooth/devices/cycplus/cycplus_t7h.dart';
import 'package:bike_control/bluetooth/devices/elite/elite_square.dart';
import 'package:bike_control/bluetooth/devices/shimano/shimano_di2.dart';
import 'package:bike_control/bluetooth/devices/sram/sram_axs.dart';
import 'package:bike_control/bluetooth/devices/stages/stages_smart_bike.dart';
import 'package:bike_control/bluetooth/devices/tacx/tacx_neo_bike.dart';
import 'package:bike_control/bluetooth/devices/thinkrider/thinkrider_vs200.dart';
import 'package:bike_control/bluetooth/devices/wahoo/wahoo_kickr_bike_shift.dart';
import 'package:bike_control/bluetooth/devices/magene/onelap_key.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_click.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_clickv2_right_side.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_play_fw2.dart';
import 'package:bike_control/bluetooth/devices/zwift/zwift_ride.dart';
import 'package:bike_control/utils/keymap/buttons.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

/// Compact 3D vector used by the real-time software/vertex controller renderer.
@immutable
class Vec3 {
  final double x;
  final double y;
  final double z;

  const Vec3(this.x, this.y, this.z);

  factory Vec3.fromList(List<dynamic> list) => Vec3(
    (list[0] as num).toDouble(),
    (list[1] as num).toDouble(),
    (list[2] as num).toDouble(),
  );

  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double s) => Vec3(x * s, y * s, z * s);

  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  Vec3 cross(Vec3 o) => Vec3(
    y * o.z - z * o.y,
    z * o.x - x * o.z,
    x * o.y - y * o.x,
  );

  double get length => math.sqrt(x * x + y * y + z * z);

  Vec3 normalized() {
    final len = length;
    if (len < 1e-6) return const Vec3(0, 1, 0);
    return Vec3(x / len, y / len, z / len);
  }

  static Vec3 lerp(Vec3 a, Vec3 b, double t) => Vec3(
    a.x + (b.x - a.x) * t,
    a.y + (b.y - a.y) * t,
    a.z + (b.z - a.z) * t,
  );
}

/// Spherical orbit camera pose around [target].
///
/// [yaw] is degrees around the vertical Y axis (0° faces the rider from +Z,
/// negative swings to the left outer profile, positive to the right outer
/// profile). [pitch] is elevation in degrees; [dist] is orbit radius.
@immutable
class CameraPose {
  final double yaw;
  final double pitch;
  final double dist;
  final Vec3 target;

  const CameraPose({
    required this.yaw,
    required this.pitch,
    required this.dist,
    required this.target,
  });

  factory CameraPose.fromJson(Map<String, dynamic> json) => CameraPose(
    yaw: (json['yaw'] as num).toDouble(),
    pitch: (json['pitch'] as num).toDouble(),
    dist: (json['dist'] as num).toDouble(),
    target: Vec3.fromList(json['target'] as List<dynamic>),
  );

  CameraPose copyWith({double? yaw, double? pitch, double? dist, Vec3? target}) => CameraPose(
    yaw: yaw ?? this.yaw,
    pitch: pitch ?? this.pitch,
    dist: dist ?? this.dist,
    target: target ?? this.target,
  );

  /// Camera world position computed from spherical orbit coordinates.
  Vec3 get eye {
    final yawRad = yaw * math.pi / 180.0;
    final pitchRad = pitch * math.pi / 180.0;
    final cosP = math.cos(pitchRad);
    return Vec3(
      target.x + dist * cosP * math.sin(yawRad),
      target.y + dist * math.sin(pitchRad),
      target.z + dist * cosP * math.cos(yawRad),
    );
  }

  /// Shortest-arc angular interpolation for smooth 3D camera flights.
  static CameraPose lerp(CameraPose a, CameraPose b, double t) {
    var dYaw = (b.yaw - a.yaw) % 360.0;
    if (dYaw > 180.0) dYaw -= 360.0;
    if (dYaw < -180.0) dYaw += 360.0;
    return CameraPose(
      yaw: a.yaw + dYaw * t,
      pitch: a.pitch + (b.pitch - a.pitch) * t,
      dist: a.dist + (b.dist - a.dist) * t,
      target: Vec3.lerp(a.target, b.target, t),
    );
  }
}

/// 3D anchor and bespoke camera focus pose for one physical controller button.
@immutable
class Button3DAnchor {
  final String id;
  final String name;
  final String short;
  final String side; // 'left' | 'right'
  final String group; // 'face' | 'side' | 'paddle' | 'drop'
  final Color color;
  final Vec3 pos;
  final Vec3 normal;
  final CameraPose camera;

  const Button3DAnchor({
    required this.id,
    required this.name,
    required this.short,
    required this.side,
    required this.group,
    required this.color,
    required this.pos,
    required this.normal,
    required this.camera,
  });

  factory Button3DAnchor.fromJson(Map<String, dynamic> json) => Button3DAnchor(
    id: json['id'] as String,
    name: json['name'] as String,
    short: json['short'] as String,
    side: json['side'] as String,
    group: json['group'] as String,
    color: _parseHexColor(json['color'] as String),
    pos: Vec3.fromList(json['pos'] as List<dynamic>),
    normal: Vec3.fromList(json['normal'] as List<dynamic>).normalized(),
    camera: CameraPose.fromJson(json['camera'] as Map<String, dynamic>),
  );
}

/// One triangulated sub-mesh (e.g. hood, lever, or button).
class Mesh3DPart {
  final String name;
  final String? buttonId;
  final Color color;
  final double roughness;
  final double metallic;
  final double depthBias;
  final Float32List vertices; // x, y, z triples
  final Float32List normals; // nx, ny, nz triples
  final Uint16List indices; // triangle vertex index triples

  Mesh3DPart({
    required this.name,
    required this.buttonId,
    required this.color,
    required this.roughness,
    required this.metallic,
    this.depthBias = 0,
    required this.vertices,
    required this.normals,
    required this.indices,
  });

  int get triangleCount => indices.length ~/ 3;

  factory Mesh3DPart._read(Map<String, dynamic> json, _MeshReader reader) {
    final count = json['vertexCount'] as int;
    final v = reader.readVectors(count, 10000);
    final n = reader.readVectors(count, 1000);
    final idx = reader.readIndices(json['indexCount'] as int, count);
    return Mesh3DPart(
      name: json['name'] as String,
      depthBias: (json['depthBias'] as num?)?.toDouble() ?? 0,
      buttonId: json['buttonId'] as String?,
      color: _parseHexColor(json['color'] as String),
      roughness: (json['roughness'] as num).toDouble(),
      metallic: (json['metallic'] as num).toDouble(),
      vertices: v,
      normals: n,
      indices: idx,
    );
  }
}

/// Decodes the two byte planes in a controller mesh. Each part
/// starts a new delta sequence for each axis and for its triangle indices.
class _MeshReader {
  final Uint8List bytes;
  final int count;
  int offset = 0;

  _MeshReader(this.bytes) : count = bytes.length ~/ 2;

  int _delta() {
    final i = offset++;
    return (bytes[i] | (bytes[count + i] << 8)).toSigned(16);
  }

  Float32List readVectors(int vertices, int scale) {
    final result = Float32List(vertices * 3);
    for (var axis = 0; axis < 3; axis++) {
      var value = 0;
      for (var i = axis; i < result.length; i += 3) {
        value += _delta();
        result[i] = value / scale;
      }
    }
    return result;
  }

  Uint16List readIndices(int length, int vertices) {
    final result = Uint16List(length);
    var index = 0;
    for (var i = 0; i < length; i++) {
      index += _delta();
      if (index < 0 || index >= vertices) throw const FormatException('Invalid mesh index');
      result[i] = index;
    }
    return result;
  }
}

/// Complete 3D controller model loaded from the packaged mesh.
class Controller3DModel {
  final String modelName;
  final CameraPose overviewCamera;
  final Map<String, CameraPose> hoodCameras;
  final List<Button3DAnchor> buttons;
  final Map<String, Button3DAnchor> buttonsById;
  final List<Mesh3DPart> parts;

  Controller3DModel({
    required this.modelName,
    required this.overviewCamera,
    required this.hoodCameras,
    required this.buttons,
    required this.parts,
  }) : buttonsById = {for (final b in buttons) b.id: b};

  factory Controller3DModel.fromBytes(Uint8List compressed) {
    final bytes = Uint8List.fromList(gzip.decode(compressed));
    final end = 4 + ByteData.sublistView(bytes).getUint32(0, Endian.little);
    final json = jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 4, end))) as Map<String, dynamic>;
    if (json['version'] != 2) throw const FormatException('Unsupported controller mesh version');
    final reader = _MeshReader(Uint8List.sublistView(bytes, end));
    final parts = <Mesh3DPart>[];
    for (final part in json['parts'] as List<dynamic>) {
      parts.add(Mesh3DPart._read(part as Map<String, dynamic>, reader));
    }
    if (reader.offset * 2 != reader.bytes.length) throw const FormatException('Unexpected mesh data');

    final hoodsRaw = json['hoodCameras'] as Map<String, dynamic>;
    return Controller3DModel(
      modelName: json['model'] as String,
      overviewCamera: CameraPose.fromJson(json['overviewCamera'] as Map<String, dynamic>),
      hoodCameras: {
        for (final entry in hoodsRaw.entries) entry.key: CameraPose.fromJson(entry.value as Map<String, dynamic>),
      },
      buttons: [
        for (final b in json['buttons'] as List<dynamic>) Button3DAnchor.fromJson(b as Map<String, dynamic>),
      ],
      parts: parts,
    );
  }

  static final Map<String, Future<Controller3DModel>> _cache = {};

  /// Loads and caches [assetPath] from the Flutter asset bundle.
  static Future<Controller3DModel> load(String assetPath) => _cache.putIfAbsent(
    assetPath,
    () async {
      final raw = await rootBundle.load(assetPath);
      return Controller3DModel.fromBytes(Uint8List.sublistView(raw));
    },
  );
}

/// Select by the controller's actual button set. The Bluetooth inheritance
/// hierarchy shares protocols across hardware with different physical layouts.
abstract final class Controller3DRegistry {
  static const zwiftRideMeshAsset = 'assets/models/zwift_ride.mesh.gz';
  static const clickV1 = 'assets/models/zwift_click_v1.mesh.gz';
  static const vs200 = 'assets/models/thinkrider_vs200.mesh.gz';
  static const bc2 = 'assets/models/cycplus_bc2.mesh.gz';
  static const click = 'assets/models/zwift_click_v2.mesh.gz';
  static const play = 'assets/models/zwift_play.mesh.gz';
  static const oneLap = 'assets/models/onelap.mesh.gz';
  static const shifters = 'assets/models/shifters.mesh.gz';
  static const di2 = 'assets/models/di2.mesh.gz';
  static const sramAxs = 'assets/models/sram_axs.mesh.gz';
  static const keypad = 'assets/models/key.mesh.gz';

  static String? assetFor(BaseDevice device) {
    final ids = device.availableButtons.map((b) => b.name).toSet();
    if (ids.length == 2) {
      if (device is ZwiftClick && ids.containsAll(['shiftUpLeft', 'shiftUpRight'])) return clickV1;
      if (ids.containsAll(['shiftUp', 'shiftDown'])) {
        if (device is ThinkRiderVs200) return vs200;
        if (device is CycplusBc2) return bc2;
      }
    }
    // AXS often reports just two paddles. Only infer positions for named
    // road controls, never for serial order, wired switches or wireless Blips.
    if (ids.isNotEmpty) {
      if (device is SramAxs && ids.every(_axsSlots.containsKey)) return sramAxs;
      if (device is ShimanoDi2) {
        if (ids.every(_di2Slots.containsKey)) return di2;
        // E-TUBE channels can be reassigned. Only BikeControl's own channel
        // setup establishes a correspondence between channels and paddles.
        if (ids.every(_channelSlots.containsKey) && device.isDflyChosen && device.switchBackup.length == 2) return di2;
      }
    }
    if (ids.length <= 3) return null;
    return switch (device) {
      ZwiftClickV2() || ZwiftClickV2RightSide() => click,
      ZwiftPlay() || ZwiftPlayFw2() => play,
      ZwiftRide() => zwiftRideMeshAsset,
      OnelapKey() => oneLap,
      EliteSquare() ||
      WahooKickrBikeShift() ||
      CycplusT7h() ||
      StagesSmartBike() ||
      TacxNeoBike() when ids.every(_slots.containsKey) => shifters,
      // Unknown layout: a numbered grid only says "we don't know where the
      // buttons are", so the page shows the plain button list instead.
      _ => null,
    };
  }

  // Positions on a schematic shifter, from the rider's perspective:
  // 0–3 diamond (up, inside, down, outside), 4–5 auxiliaries, 6 hood,
  // 7–9 upper/lower shift and brake. Omit unpopulated switches.
  static const _slots = <String, String>{
    'eliteSquareUp': 'left0',
    'eliteSquareRight': 'left1',
    'eliteSquareDown': 'left2',
    'eliteSquareLeft': 'left3',
    'eliteSquareX': 'left4',
    'eliteSquareSquare': 'left5',
    'eliteSquareCampagnoloLeft': 'left6',
    'eliteSquareLeftShift1': 'left7',
    'eliteSquareLeftShift2': 'left8',
    'eliteSquareLeftBrake': 'left9',
    'eliteSquareY': 'right0',
    'eliteSquareZ': 'right1',
    'eliteSquareB': 'right2',
    'eliteSquareA': 'right3',
    'eliteSquareCircle': 'right4',
    'eliteSquareTriangle': 'right5',
    'eliteSquareCampagnoloRight': 'right6',
    'eliteSquareRightShift1': 'right7',
    'eliteSquareRightShift2': 'right8',
    'eliteSquareRightBrake': 'right9',
    'leftUp': 'left0',
    'leftDown': 'left2',
    'leftSteer': 'left6',
    'shiftUpLeft': 'left7',
    'shiftDownLeft': 'left8',
    'leftBrake': 'left9',
    'rightUp': 'right0',
    'rightDown': 'right2',
    'rightSteer': 'right6',
    'shiftUpRight': 'right7',
    'shiftDownRight': 'right8',
    'rightBrake': 'right9',
    'leftFrontArrow': 'left0',
    'leftRearArrow': 'left2',
    'leftShiftDown': 'left7',
    'leftShiftUp': 'left8',
    'rightFrontArrow': 'right0',
    'rightRearArrow': 'right2',
    'rightShiftUp': 'right7',
    'rightShiftDown': 'right8',
    'stagesLeftThird': 'left6',
    'stagesLeftUp': 'left7',
    'stagesLeftDown': 'left8',
    'stagesRightThird': 'right6',
    'stagesRightUp': 'right7',
    'stagesRightDown': 'right8',
    'tacxLeftButton': 'left6',
    'tacxFrontUp': 'left7',
    'tacxFrontDown': 'left8',
    'tacxRightButton': 'right6',
    'tacxRearUp': 'right7',
    'tacxRearDown': 'right8',
  };

  static const _di2Slots = {
    'Di2 L1 (Lever)': 'leftLever',
    'Di2 L2 (Button)': 'leftButton',
    'Di2 L3 (Hood)': 'leftHood',
    'Di2 L4 (Satellite)': 'leftSatellite',
    'Di2 R1 (Lever)': 'rightLever',
    'Di2 R2 (Button)': 'rightButton',
    'Di2 R3 (Hood)': 'rightHood',
    'Di2 R4 (Satellite)': 'rightSatellite',
  };

  static const _channelSlots = {
    'D-Fly Channel 1': 'leftButton',
    'D-Fly Channel 2': 'leftLever',
    'D-Fly Channel 3': 'rightButton',
    'D-Fly Channel 4': 'rightLever',
  };

  static const _axsSlots = {
    'SRAM Left Shifter': 'leftShifter',
    'SRAM Right Shifter': 'rightShifter',
    'SRAM Left – Bonus': 'leftBonus',
    'SRAM Right – Bonus': 'rightBonus',
    'SRAM Left – Aux Top': 'leftTop',
    'SRAM Right – Aux Top': 'rightTop',
    'SRAM Left – Aux Bottom': 'leftBottom',
    'SRAM Right – Aux Bottom': 'rightBottom',
  };

  static Future<Controller3DModel> loadFor(BaseDevice device) async {
    final asset = assetFor(device)!;
    final buttons = {for (final b in device.availableButtons) b.name: b};
    final model = await Controller3DModel.load(asset);
    if (asset == keypad) return _grid(model, buttons.values.toList());
    final bindings = <String, ControllerButton>{};
    for (final button in buttons.values) {
      final id = switch (button.name) {
        'sideButtonLeft' when asset == play => 'shiftUpLeft',
        'sideButtonRight' when asset == play => 'shiftUpRight',
        _ when asset == di2 => _di2Slots[button.name] ?? _channelSlots[button.name]!,
        _ when asset == sramAxs => _axsSlots[button.name]!,
        _ => asset == shifters ? _slots[button.name]! : button.name,
      };
      if (!model.buttonsById.containsKey(id) || bindings.containsKey(id)) {
        return _grid(await Controller3DModel.load(keypad), buttons.values.toList());
      }
      bindings[id] = button;
    }
    final anchors = <Button3DAnchor>[];
    for (final entry in bindings.entries) {
      final a = model.buttonsById[entry.key]!;
      final b = entry.value;
      anchors.add(
        Button3DAnchor(
          id: b.name,
          name: b.plainName,
          short: switch (asset) {
            shifters => b.label ?? b.initials,
            di2 when _channelSlots.containsKey(b.name) => 'C${b.name.split(' ').last}',
            _ => a.short,
          },
          side: a.side,
          group: a.group,
          color: b.color ?? a.color,
          pos: a.pos,
          normal: a.normal,
          camera: a.camera,
        ),
      );
    }
    final sides = anchors.map((a) => a.side).toSet();
    final single = sides.length == 1 && model.hoodCameras.isNotEmpty;
    final parts = <Mesh3DPart>[];
    for (final part in model.parts) {
      // The paired templates contain independent halves, separated at x=0.
      if (single && (part.vertices.first < 0) != (sides.single == 'left')) continue;
      if (part.buttonId == null) {
        parts.add(part);
      } else {
        final b = bindings[part.buttonId];
        if (b != null) parts.add(_instance(part, b.name));
      }
    }
    return Controller3DModel(
      modelName: model.modelName,
      overviewCamera: single ? model.hoodCameras[sides.single]! : model.overviewCamera,
      hoodCameras: single ? const {} : model.hoodCameras,
      buttons: anchors,
      parts: parts,
    );
  }

  static Mesh3DPart _instance(Mesh3DPart part, String id, {Vec3? offset}) {
    final v = offset == null ? part.vertices : Float32List.fromList(part.vertices);
    if (offset != null) {
      for (var i = 0; i < v.length; i += 3) {
        v[i] += offset.x;
        v[i + 1] += offset.y;
        v[i + 2] += offset.z;
      }
    }
    return Mesh3DPart(
      name: part.name,
      buttonId: id,
      color: part.color,
      roughness: part.roughness,
      metallic: part.metallic,
      depthBias: part.depthBias,
      vertices: v,
      normals: part.normals,
      indices: part.indices,
    );
  }

  // Learned inputs and protocol channels have no reliable physical positions.
  // Build an explicitly numbered keypad from a single reusable 3D key.
  static Controller3DModel _grid(Controller3DModel tile, List<ControllerButton> buttons) {
    final cols = math.sqrt(buttons.length * 1.5).ceil();
    final rows = (buttons.length / cols).ceil();
    final parts = <Mesh3DPart>[];
    final anchors = <Button3DAnchor>[];
    for (final (i, b) in buttons.indexed) {
      final p = Vec3((i % cols - (cols - 1) / 2) * .49, 0, (i ~/ cols - (rows - 1) / 2) * .49);
      final pos = p + tile.buttons.single.pos;
      parts.add(_instance(tile.parts.single, b.name, offset: p));
      anchors.add(
        Button3DAnchor(
          id: b.name,
          name: b.plainName,
          short: '${i + 1}',
          side: 'left',
          group: 'key',
          color: tile.parts.single.color,
          pos: pos,
          normal: tile.buttons.single.normal,
          camera: tile.buttons.single.camera.copyWith(target: pos),
        ),
      );
    }
    return Controller3DModel(
      modelName: 'keypad',
      overviewCamera: tile.overviewCamera.copyWith(dist: math.max(cols * .67, rows * 1.02), pitch: 76),
      hoodCameras: const {},
      buttons: anchors,
      parts: parts,
    );
  }
}

Color _parseHexColor(String hex) {
  final clean = hex.replaceFirst('#', '');
  final value = int.parse(clean, radix: 16);
  return Color(0xFF000000 | value);
}
