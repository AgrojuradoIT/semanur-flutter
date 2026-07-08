import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:frontend/core/services/notification_service.dart';
import 'package:frontend/core/network/api_client.dart';
import 'package:frontend/features/notifications/data/models/notification_item.dart';
import 'package:uuid/uuid.dart';
import 'package:frontend/core/database/database_helper.dart';
import 'package:frontend/core/services/pusher_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class NotificationProvider extends ChangeNotifier {
  final ApiClient _apiClient;
  final NotificationService _notificationService = NotificationService();
  final List<NotificationItem> _notifications = [];
  bool _isPusherConnected = false;

  /// Recibe ApiClient por constructor para evitar instancias sueltas.
  NotificationProvider({ApiClient? apiClient})
      : _apiClient = apiClient ?? ApiClient() {
    // Conectar a Pusher de forma asíncrona al iniciar
    initPusher();
  }

  List<NotificationItem> get notifications => List.unmodifiable(_notifications);

  int get unreadCount => _notifications.where((n) => !n.isRead).length;

  /// Sincroniza las notificaciones desde el servidor MySQL.
  Future<void> syncFromServer() async {
    // Asegurar conexión a Pusher si no se ha establecido
    if (!_isPusherConnected) {
      initPusher();
    }
    try {
      final response = await _apiClient.dio.get('/notifications');

      if (response.statusCode == 200 && response.data?['success'] == true) {
        final List<dynamic> serverNotifs = response.data['data'];
        _notifications.clear();

        for (var n in serverNotifs) {
          _notifications.add(NotificationItem(
            id: n['id'].toString(),
            title: n['titulo'] ?? '',
            body: n['mensaje'] ?? '',
            timestamp: DateTime.tryParse(n['created_at'] ?? '') ?? DateTime.now(),
            type: _mapPrioridadToType(n['prioridad']),
            alertType: n['tipo'] ?? 'general',
            relacionadoId: n['relacionado_id']?.toString(),
            isRead: n['leida'] == true || n['fecha_leido'] != null,
          ));
        }

        notifyListeners();
        await _syncToLocalDb(serverNotifs);
      }
    } catch (e) {
      debugPrint("Error sincronizando notificaciones desde servidor: $e");
    }
  }

  Future<void> _syncToLocalDb(List<dynamic> serverNotifs) async {
    final dbHelper = DatabaseHelper();
    for (var n in serverNotifs) {
      final int serverId = n['id'];
      final String tipo = n['tipo'] ?? 'general';
      final String titulo = n['titulo'] ?? '';
      final String mensaje = n['mensaje'] ?? '';
      final String? relId = n['relacionado_id']?.toString();
      final bool leidaEnServidor = n['leida'] == true || n['fecha_leido'] != null;

      final localNotif = await dbHelper.getNotificationByServerId(serverId);
      if (localNotif != null) {
        if (leidaEnServidor && localNotif['estado'] != 'leido') {
          await dbHelper.markNotificationAsRead(localNotif['id']);
        }
      } else {
        final int dbId = await dbHelper.saveNotification(
          tipo: tipo,
          titulo: titulo,
          mensaje: mensaje,
          relacionadoId: relId,
          serverId: serverId,
        );
        if (leidaEnServidor) {
          await dbHelper.markNotificationAsRead(dbId);
        }
      }
    }
  }

  String _mapPrioridadToType(dynamic prioridad) {
    switch (prioridad?.toString()) {
      case 'alta':
        return 'error';
      case 'media':
        return 'warning';
      case 'baja':
        return 'info';
      default:
        return 'info';
    }
  }

  void addNotification({
    required String title,
    required String body,
    String type = 'info',
    String alertType = 'general',
    String? relacionadoId,
    bool showSystemNotification = false,
  }) {
    // Evitar duplicados: misma alerta (mismo tipo + recurso) en el mismo día
    final hoy = DateTime.now();
    final isDuplicate = _notifications.any(
      (n) =>
          n.alertType == alertType &&
          n.relacionadoId == relacionadoId &&
          n.timestamp.year == hoy.year &&
          n.timestamp.month == hoy.month &&
          n.timestamp.day == hoy.day,
    );

    if (isDuplicate) return;

    final notification = NotificationItem(
      id: const Uuid().v4(),
      title: title,
      body: body,
      timestamp: DateTime.now(),
      type: type,
      alertType: alertType,
      relacionadoId: relacionadoId,
    );

    _notifications.insert(0, notification);
    notifyListeners();

    if (showSystemNotification) {
      _notificationService.showNotification(
        id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title: title,
        body: body,
        type: alertType,
        relacionadoId: relacionadoId,
      );
    }
  }

  void markAsRead(String id) {
    final index = _notifications.indexWhere((n) => n.id == id);
    if (index == -1) return;

    _notifications[index].isRead = true;
    notifyListeners();

    // Sincronizar con servidor
    _markAsReadOnServer(id);
  }

  Future<void> _markAsReadOnServer(String id) async {
    try {
      await _apiClient.dio.post('/notifications/$id/read');
      // Marcar en SQLite local también usando el serverId
      final int serverId = int.parse(id);
      final dbHelper = DatabaseHelper();
      final localNotif = await dbHelper.getNotificationByServerId(serverId);
      if (localNotif != null) {
        await dbHelper.markNotificationAsRead(localNotif['id']);
      }
    } catch (e) {
      debugPrint("Error marcando notificación como leída en servidor: $e");
    }
  }

  void markAllAsRead() {
    for (var n in _notifications) {
      n.isRead = true;
    }
    notifyListeners();

    _markAllAsReadOnServer();
  }

  Future<void> _markAllAsReadOnServer() async {
    try {
      await _apiClient.dio.post('/notifications/read-all');
    } catch (e) {
      debugPrint("Error marcando todas como leídas en servidor: $e");
    }
  }

  /// Elimina una notificación del servidor y la quita de la lista en memoria.
  Future<void> deleteNotification(String id) async {
    final index = _notifications.indexWhere((n) => n.id == id);
    if (index == -1) return;

    // Optimistic: remover de UI primero
    final removed = _notifications.removeAt(index);
    notifyListeners();

    try {
      await _apiClient.dio.delete('/notifications/$id');
    } catch (e) {
      // Rollback si falla
      _notifications.insert(index, removed);
      notifyListeners();
      debugPrint("Error eliminando notificación en servidor: $e");
    }
  }

  /// Elimina todas las notificaciones leídas del servidor.
  Future<void> deleteReadNotifications() async {
    final unread = _notifications.where((n) => !n.isRead).toList();
    final removed = _notifications.where((n) => n.isRead).toList();

    if (removed.isEmpty) return;

    _notifications.clear();
    _notifications.addAll(unread);
    notifyListeners();

    try {
      await _apiClient.dio.delete('/notifications/read');
    } catch (e) {
      // Rollback
      _notifications.addAll(removed);
      notifyListeners();
      debugPrint("Error eliminando notificaciones leídas: $e");
    }
  }

  Future<void> initPusher() async {
    if (_isPusherConnected) return;

    try {
      const storage = FlutterSecureStorage();
      final userDataStr = await storage.read(key: 'user_data');
      if (userDataStr == null || userDataStr.isEmpty) return;

      final userData = jsonDecode(userDataStr);
      final dynamic userIdRaw = userData['id'];
      if (userIdRaw == null) return;

      final int userId = userIdRaw is int ? userIdRaw : int.parse(userIdRaw.toString());

      await PusherService().init(
        userId: userId,
        apiClient: _apiClient,
        onNotificationReceived: (data) async {
          final dbHelper = DatabaseHelper();
          final int serverId = data['id'] is int ? data['id'] : int.parse(data['id'].toString());
          final String tipo = data['tipo'] ?? 'general';
          final String titulo = data['titulo'] ?? '';
          final String mensaje = data['mensaje'] ?? '';
          final String? relId = data['relacionado_id']?.toString();

          final localNotif = await dbHelper.getNotificationByServerId(serverId);
          if (localNotif == null) {
            // 1. Guardar localmente en SQLite
            final int dbId = await dbHelper.saveNotification(
              tipo: tipo,
              titulo: titulo,
              mensaje: mensaje,
              relacionadoId: relId,
              serverId: serverId,
            );

            // 2. Insertar en la lista en memoria de la UI al inicio
            _notifications.insert(
              0,
              NotificationItem(
                id: serverId.toString(),
                title: titulo,
                body: mensaje,
                timestamp: DateTime.tryParse(data['created_at'] ?? '') ?? DateTime.now(),
                type: _mapPrioridadToType(data['prioridad']),
                alertType: tipo,
                relacionadoId: relId,
                isRead: false,
              ),
            );
            notifyListeners();

            // 3. Disparar notificación nativa de sistema
            await _notificationService.showNotification(
              id: 30000 + serverId,
              title: titulo,
              body: mensaje,
              type: tipo,
              relacionadoId: relId,
              serverId: serverId,
            );
          }
        },
      );
      _isPusherConnected = true;
    } catch (e) {
      debugPrint("NotificationProvider: Error al iniciar Pusher: $e");
    }
  }

  Future<void> disconnectPusher() async {
    if (!_isPusherConnected) return;
    try {
      const storage = FlutterSecureStorage();
      final userDataStr = await storage.read(key: 'user_data');
      if (userDataStr == null || userDataStr.isEmpty) return;

      final userData = jsonDecode(userDataStr);
      final dynamic userIdRaw = userData['id'];
      if (userIdRaw == null) return;
      final int userId = userIdRaw is int ? userIdRaw : int.parse(userIdRaw.toString());

      await PusherService().disconnect(userId);
      _isPusherConnected = false;
    } catch (e) {
      debugPrint("NotificationProvider: Error al desconectar Pusher: $e");
    }
  }

  void clearAll() {
    disconnectPusher();
    _notifications.clear();
    notifyListeners();
  }
}
