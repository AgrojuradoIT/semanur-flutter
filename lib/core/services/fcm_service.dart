import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:disable_battery_optimization/disable_battery_optimization.dart';
import 'notification_service.dart';
import '../network/api_client.dart';

import '../../features/notifications/notification_navigator.dart';
import '../../main.dart'; // Para navigatorKey

class FcmService {
  static final FcmService _instance = FcmService._internal();
  factory FcmService() => _instance;
  FcmService._internal();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  ApiClient? _apiClient;
  bool _isInitialized = false;

  Future<void> init({required ApiClient apiClient}) async {
    if (_isInitialized) return;
    _apiClient = apiClient;

    try {
      // 1. Solicitar permisos de notificación (especialmente en Android 13+)
      final settings = await _messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: false,
      );

      if (kDebugMode) {
        debugPrint('FcmService: Permisos de usuario: ${settings.authorizationStatus}');
      }

      // 2. Obtener y guardar el token inicial
      await updateTokenOnServer();

      // 3. Escuchar refrescos del token
      _messaging.onTokenRefresh.listen((newToken) async {
        if (kDebugMode) {
          debugPrint('FcmService: Token refrescado: $newToken');
        }
        await _saveTokenLocally(newToken);
        await _sendTokenToBackend(newToken);
      });

      // 4. Escuchar notificaciones en Primer Plano (Foreground)
      FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
        if (kDebugMode) {
          debugPrint('FcmService: Mensaje recibido en primer plano: ${message.messageId}');
          debugPrint('FcmService: Datos: ${message.data}');
        }

        // Si la app está abierta, el PusherService ya se encarga de la UI en tiempo real
        // pero podemos usar esto como fallback o para registrar los datos.
        final notification = message.notification;
        if (notification != null) {
          // Mostrar notificación local si es necesario (el servicio local_notifications se encarga)
          final data = message.data;
          final String tipo = data['tipo'] ?? 'general';
          final String? relId = data['relacionado_id']?.toString();

          await NotificationService().showNotification(
            id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
            title: notification.title ?? '',
            body: notification.body ?? '',
            type: tipo,
            relacionadoId: relId,
          );
        }
      });

      // 5. Escuchar clics en notificaciones cuando la app está en Background pero abierta
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) async {
        if (kDebugMode) {
          debugPrint('FcmService: Clic en notificación en background: ${message.messageId}');
        }
        await _handleMessageNavigation(message);
      });

      _isInitialized = true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('FcmService: Error inicializando FCM: $e');
      }
    }
  }

  /// Verifica y envía el token actual de FCM al servidor Laravel
  Future<void> updateTokenOnServer() async {
    try {
      final String? token = await _messaging.getToken();
      if (token != null) {
        if (kDebugMode) {
          debugPrint('FcmService: Token FCM actual: $token');
        }
        await _saveTokenLocally(token);
        await _sendTokenToBackend(token);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('FcmService: Error actualizando token en servidor: $e');
      }
    }
  }

  Future<void> _saveTokenLocally(String token) async {
    await _storage.write(key: 'fcm_token', value: token);
  }

  Future<void> _sendTokenToBackend(String token) async {
    if (_apiClient == null) return;
    try {
      final response = await _apiClient!.dio.post(
        '/user/fcm-token',
        data: {'fcm_token': token},
      );
      if (kDebugMode) {
        debugPrint('FcmService: Token enviado al servidor. Respuesta: ${response.statusCode}');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('FcmService: Error al enviar token al backend: $e');
      }
    }
  }

  Future<void> _handleMessageNavigation(RemoteMessage message) async {
    final data = message.data;
    final String? tipo = data['tipo'];
    final String? relacionadoId = data['relacionado_id']?.toString();

    if (tipo != null) {
      await NotificationNavigator.navigateTo(
        alertType: tipo,
        relacionadoId: relacionadoId,
        navigatorState: navigatorKey.currentState,
      );
    }
  }

  /// Maneja el lanzamiento de la app desde una notificación cuando estaba totalmente CERRADA
  Future<void> checkInitialMessage() async {
    try {
      final RemoteMessage? initialMessage = await _messaging.getInitialMessage();
      if (initialMessage != null) {
        if (kDebugMode) {
          debugPrint('FcmService: App abierta desde notificación cerrada: ${initialMessage.messageId}');
        }
        await _handleMessageNavigation(initialMessage);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('FcmService: Error leyendo mensaje inicial: $e');
      }
    }
  }

  /// Verifica si la app está optimizada por batería y muestra un modal para desactivar la restricción
  Future<void> checkBatteryOptimization(BuildContext context) async {
    if (kIsWeb) return;
    
    // Solo aplica para Android
    if (defaultTargetPlatform != TargetPlatform.android) return;

    try {
      final bool? isOptimized = await DisableBatteryOptimization.isBatteryOptimizationDisabled;
      if (isOptimized == false) {
        if (!context.mounted) return;
        
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            backgroundColor: const Color(0xFF1E1E2C),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Row(
              children: [
                const Icon(
                  Icons.battery_alert_rounded,
                  color: Colors.amber,
                  size: 28,
                ),
                const SizedBox(width: 12),
                const Text(
                  'Alertas en Tiempo Real',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ],
            ),
            content: const Text(
              'Para asegurar que recibas los avisos de SOAT por vencer, mantenimientos preventivos y stock bajo al instante (incluso con la aplicación cerrada), te recomendamos desactivar la restricción de batería para Semanur HUB.',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  'Más tarde',
                  style: TextStyle(color: Colors.white38),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: () async {
                  Navigator.of(context).pop();
                  await DisableBatteryOptimization.showDisableBatteryOptimizationSettings();
                },
                child: const Text(
                  'Desactivar Restricción',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('FcmService: Error verificando optimización de batería: $e');
      }
    }
  }
}
