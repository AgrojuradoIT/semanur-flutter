import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:pusher_channels_flutter/pusher_channels_flutter.dart';
import '../network/api_client.dart';

class PusherService {
  static final PusherService _instance = PusherService._internal();
  factory PusherService() => _instance;
  PusherService._internal();

  PusherChannelsFlutter pusher = PusherChannelsFlutter.getInstance();
  ApiClient? _apiClient;
  bool _isInitialized = false;

  Future<void> init({
    required int userId,
    required ApiClient apiClient,
    required Function(Map<String, dynamic>) onNotificationReceived,
  }) async {
    _apiClient = apiClient;

    // Si ya está inicializado y conectado, nos desconectamos del canal viejo
    if (_isInitialized) {
      await disconnect(userId);
    }

    try {
      await pusher.init(
        apiKey: "6a73adb8e672775fa50f",
        cluster: "mt1",
        onAuthorizer: (channelName, socketId, options) async {
          // El ApiClient ya inyecta automáticamente el token Bearer y maneja refrescos
          final response = await _apiClient!.dio.post(
            "/broadcasting/auth",
            data: {
              "socket_id": socketId,
              "channel_name": channelName,
            },
          );
          return response.data;
        },
        onEvent: (PusherEvent event) {
          if (event.eventName == 'NotificationSent' && event.data != null) {
            try {
              final Map<String, dynamic> data = jsonDecode(event.data!);
              onNotificationReceived(data);
            } catch (e) {
              if (kDebugMode) {
                debugPrint("PusherService: Error decodificando evento: $e");
              }
            }
          }
        },
        onConnectionStateChange: (currentState, previousState) {
          if (kDebugMode) {
            debugPrint("PusherService: Conexión cambió de $previousState a $currentState");
          }
        },
        onError: (message, code, error) {
          if (kDebugMode) {
            debugPrint("PusherService: Error [$code]: $message ($error)");
          }
        },
      );

      await pusher.subscribe(channelName: "private-user.$userId");
      await pusher.connect();
      _isInitialized = true;

      if (kDebugMode) {
        debugPrint("PusherService: Conexión establecida para usuario $userId");
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint("PusherService: Error en inicialización: $e");
      }
    }
  }

  Future<void> disconnect(int userId) async {
    if (!_isInitialized) return;
    try {
      await pusher.unsubscribe(channelName: "private-user.$userId");
      await pusher.disconnect();
      _isInitialized = false;
      if (kDebugMode) {
        debugPrint("PusherService: Desconectado correctamente");
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint("PusherService: Error al desconectar: $e");
      }
    }
  }
}
