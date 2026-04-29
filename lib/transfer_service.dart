import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';

/// Clase para representar un dispositivo encontrado en la red.
class DiscoveredDevice {
  final String ipAddress;
  final String name;
  final int port;
  DateTime lastSeen;

  DiscoveredDevice({
    required this.ipAddress,
    required this.name,
    required this.port,
    required this.lastSeen,
  });

  @override
  String toString() => '$name ($ipAddress:$port)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiscoveredDevice &&
          runtimeType == other.runtimeType &&
          ipAddress == other.ipAddress &&
          port == other.port;

  @override
  int get hashCode => ipAddress.hashCode ^ port.hashCode;
}

/// Servicio para detectar dispositivos en la red local.
class DeviceDiscoveryService {
  static const int _discoveryPort = 12345; // Puerto para anuncios UDP
  static const String _discoveryMessage = 'AURUM_DISCOVERY_REQUEST';
  static const String _responsePrefix = 'AURUM_DISCOVERY_RESPONSE:';
  static const int _transferPort = 12346; // Puerto para transferencia TCP
  static const Duration _discoveryInterval = Duration(seconds: 5);

  final String deviceName;
  final String? downloadPath;
  final StreamController<List<DiscoveredDevice>> _devicesController =
      StreamController.broadcast();
  final Map<String, DiscoveredDevice> _foundDevices = {};
  RawDatagramSocket? _udpSocket;
  Timer? _discoveryTimer;
  Timer? _cleanupTimer;

  // Servidor TCP para recibir archivos
  ServerSocket? _serverSocket;
  final StreamController<double> _progressController =
      StreamController.broadcast();

  Stream<List<DiscoveredDevice>> get devicesStream => _devicesController.stream;
  Stream<double> get progressStream => _progressController.stream;

  DeviceDiscoveryService({required this.deviceName, this.downloadPath});

  /// Inicia tanto el descubrimiento UDP como el servidor TCP de recepción
  Future<void> startDiscovery() async {
    // 1. Iniciar servidor de recepción TCP
    await _startTcpServer();

    // 2. Iniciar descubrimiento UDP
    _udpSocket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      _discoveryPort,
      reuseAddress: true,
    );
    _udpSocket!.broadcastEnabled = true;

    _udpSocket!.listen((RawSocketEvent event) {
      if (event == RawSocketEvent.read) {
        Datagram? dg = _udpSocket!.receive();
        if (dg == null) return;

        String message = String.fromCharCodes(dg.data);
        String senderIp = dg.address.address;

        if (message.trim() == _discoveryMessage) {
          // Recibimos una solicitud de descubrimiento, respondemos
          _sendDiscoveryResponse(dg.address, dg.port);
        } else if (message.startsWith(_responsePrefix)) {
          // Recibimos una respuesta de descubrimiento
          String responseData = message.substring(_responsePrefix.length);
          List<String> parts = responseData.split(':');
          if (parts.length == 2) {
            String name = parts[0];
            int port = int.parse(parts[1]);
            DiscoveredDevice device = DiscoveredDevice(
              ipAddress: senderIp,
              name: name,
              port: port,
              lastSeen: DateTime.now(),
            );

            if (device.name == deviceName) return;

            // Actualizamos siempre para refrescar el timestamp y mantener el flujo activo
            _foundDevices[device.ipAddress] = device;
            _devicesController.add(_foundDevices.values.toList());
          }
        }
      }
    });

    _discoveryTimer = Timer.periodic(_discoveryInterval, (_) {
      _sendDiscoveryRequest();
    });

    // Limpieza: elimina dispositivos que no han enviado señales en 15 segundos
    _cleanupTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      final now = DateTime.now();
      final initialCount = _foundDevices.length;
      _foundDevices.removeWhere(
          (ip, device) => now.difference(device.lastSeen).inSeconds > 15);
      if (_foundDevices.length != initialCount) {
        _devicesController.add(_foundDevices.values.toList());
      }
    });

    _sendDiscoveryRequest(); // Envía la primera solicitud al iniciar
  }

  Future<void> _startTcpServer() async {
    try {
      _serverSocket = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        _transferPort,
      );
      _serverSocket!.listen((Socket socket) async {
        print(
          'Conexión de transferencia recibida de ${socket.remoteAddress.address}',
        );
        await _handleIncomingTransfer(socket);
      });
    } catch (e) {
      print('Error iniciando servidor TCP: $e');
    }
  }

  Future<void> _handleIncomingTransfer(Socket socket) async {
    try {
      List<int> buffer = [];
      int? metadataLength;
      int? fileSize;
      IOSink? sink;
      int receivedBytes = 0;
      bool headerProcessed = false;

      await socket.listen((data) async {
        if (!headerProcessed) {
          buffer.addAll(data);
          if (metadataLength == null && buffer.length >= 4) {
            metadataLength = ByteData.sublistView(
              Uint8List.fromList(buffer.take(4).toList()),
            ).getInt32(0);
          }

          if (metadataLength != null && buffer.length >= 4 + metadataLength!) {
            String metadataStr = utf8.decode(
              buffer.skip(4).take(metadataLength!).toList(),
            );
            Map<String, dynamic> metadata = jsonDecode(metadataStr);

            String fileName = metadata['name'];
            fileSize = metadata['size'];

            String savePath = '${downloadPath ?? '.'}/$fileName';
            sink = File(savePath).openWrite();

            // Procesar el resto del buffer como datos del archivo
            List<int> remaining = buffer.skip(4 + metadataLength!).toList();
            if (remaining.isNotEmpty) {
              sink!.add(remaining);
              receivedBytes += remaining.length;
            }
            headerProcessed = true;
            buffer.clear();
          }
          return;
        }

        // Recepción de datos del archivo tras procesar cabecera
        sink!.add(data);
        receivedBytes += data.length;
        if (fileSize != null) {
          _progressController.add((receivedBytes / fileSize!).clamp(0.0, 1.0));
        }
      }).asFuture();

      await sink?.flush();
      await sink?.close();
      _progressController.add(1.0);
      socket.destroy();
    } catch (e) {
      print('Error en la recepción del archivo: $e');
      _progressController.add(-1.0); // Error
      socket.destroy();
    }
  }

  void _sendDiscoveryRequest() async {
    // 1. Broadcast global
    _udpSocket!.send(
      _discoveryMessage.codeUnits,
      InternetAddress('255.255.255.255'),
      _discoveryPort,
    );

    // 2. Broadcast específico por interfaz (Crucial para Windows)
    try {
      final interfaces =
          await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (var interface in interfaces) {
        for (var addr in interface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length == 4) {
            // Intentar enviar al broadcast de la subred (ej: 192.168.1.255)
            final subnetBroadcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
            _udpSocket?.send(_discoveryMessage.codeUnits,
                InternetAddress(subnetBroadcast), _discoveryPort);
          }
        }
      }
    } catch (e) {
      debugPrint('Error en broadcast por interfaz: $e');
    }
  }

  void _sendDiscoveryResponse(InternetAddress address, int port) {
    String response = '$_responsePrefix$deviceName:$_discoveryPort';
    // IMPORTANTE: Responder al puerto fijo de descubrimiento, no al puerto efímero del remitente
    _udpSocket!.send(response.codeUnits, address, _discoveryPort);
  }

  void stopDiscovery() {
    _discoveryTimer?.cancel();
    _cleanupTimer?.cancel();
    _udpSocket?.close();
    _serverSocket?.close();
    _devicesController.close();
    _progressController.close();
    _foundDevices.clear();
  }

  Future<void> sendFile(DiscoveredDevice targetDevice, File file) async {
    Socket? socket;
    try {
      socket = await Socket.connect(
        targetDevice.ipAddress,
        _transferPort,
        timeout: const Duration(seconds: 5),
      );

      String fileName = file.path.split(Platform.pathSeparator).last;
      int fileSize = await file.length();

      Map<String, dynamic> metadata = {'name': fileName, 'size': fileSize};
      String metadataJson = jsonEncode(metadata);
      List<int> metadataBytes = utf8.encode(metadataJson);

      ByteData header = ByteData(4)..setInt32(0, metadataBytes.length);
      socket.add(header.buffer.asUint8List());
      socket.add(metadataBytes);

      int sentBytes = 0;
      await for (List<int> chunk in file.openRead()) {
        socket.add(chunk);
        sentBytes += chunk.length;
        _progressController.add(sentBytes / fileSize);
      }

      await socket.flush();
      _progressController.add(1.0);
    } catch (e) {
      print('Error enviando archivo: $e');
      _progressController.add(-1.0);
    } finally {
      socket?.destroy();
    }
  }
}
