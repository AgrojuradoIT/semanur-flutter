# Diseño de Soporte para Sesiones Múltiples (Flutter)

Este documento detalla el plan de diseño y refactorización para permitir que la aplicación móvil en Flutter soporte **múltiples sesiones de trabajo activas en paralelo** (necesario para perfiles como `auxiliar_bodega`).

Actualmente, el sistema asume que un empleado solo puede tener una sesión activa a la vez a nivel global, lo cual limita tanto el estado en memoria (`SessionProvider`) como la persistencia offline (`DatabaseHelper`).

---

## 1. Cambios en la Base de Datos Local (`DatabaseHelper`)

En [database_helper.dart](file:///d:/DEV/semanur_app/frontend/lib/core/database/database_helper.dart), los métodos actuales limpian cualquier sesión activa al iniciar una nueva, y solo permiten recuperar un único registro. 

### Propuesta de Refactorización:

```dart
// 1. Guardar sesión activa local (específica para una Orden de Trabajo)
Future<void> saveActiveSessionLocal(
  Map<String, dynamic> session, {
  bool isSynced = true,
}) async {
  final db = await database;
  
  // Limpiamos únicamente la sesión activa previa para ESTA orden específica,
  // permitiendo que coexistan sesiones activas de otras órdenes.
  await db.delete(
    'sesion_trabajo_local', 
    where: 'orden_trabajo_id = ? AND fecha_fin IS NULL',
    whereArgs: [session['orden_trabajo_id']],
  );

  await db.insert('sesion_trabajo_local', {
    'server_id': session['sesion_id'] ?? session['server_id'],
    'user_id': session['user_id'] ?? session['empleado_id'],
    'empleado_id': session['empleado_id'],
    'orden_trabajo_id': session['orden_trabajo_id'],
    'fecha_inicio': session['fecha_inicio'],
    'fecha_fin': null,
    'notes': null,
    'is_synced': isSynced ? 1 : 0,
  }, conflictAlgorithm: ConflictAlgorithm.replace);
}

// 2. Obtener todas las sesiones activas en el dispositivo
Future<List<Map<String, dynamic>>> getActiveSessionsLocal() async {
  final db = await database;
  return await db.query(
    'sesion_trabajo_local',
    where: 'fecha_fin IS NULL',
  );
}

// 3. Obtener la sesión activa para una orden específica
Future<Map<String, dynamic>?> getActiveSessionLocalForOrder(int ordenTrabajoId) async {
  final db = await database;
  final results = await db.query(
    'sesion_trabajo_local',
    where: 'orden_trabajo_id = ? AND fecha_fin IS NULL',
    whereArgs: [ordenTrabajoId],
    limit: 1,
  );
  if (results.isNotEmpty) return results.first;
  return null;
}

// 4. Finalizar sesión activa local para una orden o ID de sesión
Future<void> closeActiveSessionLocal(
  String fechaFin, {
  int? ordenTrabajoId, 
  int? serverSessionId,
  String? notas,
}) async {
  final db = await database;
  
  if (serverSessionId != null) {
    await db.update('sesion_trabajo_local', {
      'fecha_fin': fechaFin,
      'notas': notas,
    }, where: 'server_id = ? AND fecha_fin IS NULL', whereArgs: [serverSessionId]);
  } else if (ordenTrabajoId != null) {
    await db.update('sesion_trabajo_local', {
      'fecha_fin': fechaFin,
      'notas': notas,
    }, where: 'orden_trabajo_id = ? AND fecha_fin IS NULL', whereArgs: [ordenTrabajoId]);
  } else {
    // Fallback de seguridad: cerrar todas (comportamiento anterior)
    await db.update('sesion_trabajo_local', {
      'fecha_fin': fechaFin,
      'notas': notas,
    }, where: 'fecha_fin IS NULL');
  }
}
```

---

## 2. Cambios en el Gestor de Estado (`SessionProvider`)

En [session_provider.dart](file:///d:/DEV/semanur_app/frontend/lib/features/workshop/presentation/providers/session_provider.dart), el estado actual se almacena en `SessionTrabajo? _activeSession`. Debemos cambiarlo a un mapa indexado por el ID de la orden de trabajo para administrar múltiples sesiones simultáneas de forma eficiente.

### Estructura de Estado Propuesta:

```dart
class SessionProvider extends ChangeNotifier {
  final ApiClient _apiClient;
  final SyncProvider _syncProvider;

  // Mapa de sesiones activas: Key = ordenTrabajoId, Value = SessionTrabajo
  final Map<int, SessionTrabajo> _activeSessions = {};
  
  bool _isLoading = false;
  String? _error;

  SessionProvider(this._apiClient, {SyncProvider? syncProvider})
    : _syncProvider = syncProvider ?? SyncProvider(ApiClient());

  Map<int, SessionTrabajo> get activeSessions => _activeSessions;
  bool get isLoading => _isLoading;
  String? get error => _error;

  // Métodos de lectura rápidos
  bool hasActiveSession(int ordenTrabajoId) => _activeSessions.containsKey(ordenTrabajoId);
  SessionTrabajo? getActiveSessionFor(int ordenTrabajoId) => _activeSessions[ordenTrabajoId];
  
  // Total de sesiones de trabajo corriendo actualmente
  int get activeSessionsCount => _activeSessions.length;
}
```

### Refactorización de Métodos Clave:

#### A. Cargar sesiones activas (`fetchActiveSession`):
Dado que el API en el backend para usuarios tipo `auxiliar_bodega` (u otros supervisores) podría retornar una sola sesión activa propia, o bien el listado de sesiones abiertas, debemos adaptar la deserialización:

```dart
Future<void> fetchActiveSessions() async {
  _isLoading = true;
  _error = null;
  notifyListeners();

  try {
    // Si el backend se actualiza para devolver una lista de sesiones activas del usuario,
    // o si sigue devolviendo la sesión activa individual:
    final response = await _apiClient.dio.get('/sesiones-trabajo/active');
    _activeSessions.clear();

    if (response.data != null) {
      if (response.data is List) {
        for (var item in response.data) {
          final session = SessionTrabajo.fromJson(item);
          _activeSessions[session.ordenTrabajoId] = session;
          await DatabaseHelper().saveActiveSessionLocal(item, isSynced: true);
        }
      } else {
        // Fallback para respuesta de objeto único
        final session = SessionTrabajo.fromJson(response.data);
        _activeSessions[session.ordenTrabajoId] = session;
        await DatabaseHelper().saveActiveSessionLocal(response.data, isSynced: true);
      }
    } else {
      // Limpiar base de datos local de sesiones activas huérfanas
      final localSessions = await DatabaseHelper().getActiveSessionsLocal();
      for (var s in localSessions) {
        await DatabaseHelper().closeActiveSessionLocal(
          tz.TZDateTime.now(tz.local).toIso8601String(),
          ordenTrabajoId: s['orden_trabajo_id'],
        );
      }
    }
    _isLoading = false;
    notifyListeners();
  } catch (e) {
    // Lógica Offline
    if (_syncProvider.status == SyncStatus.offline || _isConnectionError(e)) {
      try {
        final localDataList = await DatabaseHelper().getActiveSessionsLocal();
        _activeSessions.clear();
        for (var localData in localDataList) {
          final session = SessionTrabajo(
            id: localData['server_id'] ?? localData['local_id'],
            empleadoId: localData['empleado_id'] ?? 0,
            ordenTrabajoId: localData['orden_trabajo_id'],
            fechaInicio: DateTime.parse(localData['fecha_inicio']),
          );
          _activeSessions[session.ordenTrabajoId] = session;
        }
        _isLoading = false;
        notifyListeners();
        return;
      } catch (dbError) {
        debugPrint('Error leyendo sesiones locales: $dbError');
      }
    }
    _isLoading = false;
    _error = e.toString();
    notifyListeners();
  }
}
```

#### B. Iniciar sesión (`startSession`):
```dart
Future<bool> startSession(int ordenTrabajoId) async {
  _isLoading = true;
  _error = null;
  notifyListeners();

  try {
    final response = await _apiClient.dio.post(
      '/sesiones-trabajo/start',
      data: {'orden_trabajo_id': ordenTrabajoId},
    );

    final newSession = SessionTrabajo.fromJson(response.data['session']);
    _activeSessions[ordenTrabajoId] = newSession;
    
    // Guardar caché local sincronizada
    await DatabaseHelper().saveActiveSessionLocal(response.data['session'], isSynced: true);
    
    _isLoading = false;
    notifyListeners();
    return true;
  } catch (e) {
    if (_syncProvider.status == SyncStatus.offline || _isConnectionError(e)) {
      final now = tz.TZDateTime.now(tz.local);
      final tempSession = {
        'sesion_id': null,
        'empleado_id': 0, // Ajustar si se tiene el ID de empleado actual
        'orden_trabajo_id': ordenTrabajoId,
        'fecha_inicio': now.toIso8601String(),
      };
      
      await DatabaseHelper().saveActiveSessionLocal(tempSession, isSynced: false);
      
      _activeSessions[ordenTrabajoId] = SessionTrabajo(
        id: 0, // ID Temporal
        empleadoId: 0,
        ordenTrabajoId: ordenTrabajoId,
        fechaInicio: now,
      );

      await _syncProvider.addToQueue(
        endpoint: '/sesiones-trabajo/start',
        method: 'POST',
        payload: {'orden_trabajo_id': ordenTrabajoId},
      );

      _isLoading = false;
      notifyListeners();
      return true;
    }

    _isLoading = false;
    _error = e.toString();
    notifyListeners();
    return false;
  }
}
```

#### C. Detener sesión (`stopSession`):
```dart
Future<bool> stopSession(int ordenTrabajoId, int sessionId, {String? notas}) async {
  _isLoading = true;
  _error = null;
  notifyListeners();

  try {
    await _apiClient.dio.post(
      '/sesiones-trabajo/$sessionId/stop',
      data: {'notas': notas},
    );

    _activeSessions.remove(ordenTrabajoId);
    await DatabaseHelper().closeActiveSessionLocal(
      DateTime.now().toIso8601String(),
      ordenTrabajoId: ordenTrabajoId,
      serverSessionId: sessionId,
      notas: notas,
    );

    _isLoading = false;
    notifyListeners();
    return true;
  } catch (e) {
    if (_syncProvider.status == SyncStatus.offline || _isConnectionError(e)) {
      final now = tz.TZDateTime.now(tz.local);
      
      await DatabaseHelper().closeActiveSessionLocal(
        now.toIso8601String(),
        ordenTrabajoId: ordenTrabajoId,
        serverSessionId: sessionId,
        notas: notas,
      );

      _activeSessions.remove(ordenTrabajoId);

      await _syncProvider.addToQueue(
        endpoint: '/sesiones-trabajo/$sessionId/stop',
        method: 'POST',
        payload: {'notas': notas},
      );

      _isLoading = false;
      notifyListeners();
      return true;
    }

    _isLoading = false;
    _error = e.toString();
    notifyListeners();
    return false;
  }
}
```

---

## 3. Adaptaciones en la Interfaz de Usuario (UI)

### Pantalla de Lista de Órdenes (`work_order_list_screen.dart`)
1. **Banner Global de Sesión Activa**: 
   Actualmente, suele mostrarse un banner flotante fijado en la parte inferior si `sessionProvider.activeSession != null`. 
   * **Cambio**: Si hay múltiples sesiones activas (`sessionProvider.activeSessionsCount > 0`), se debe mostrar un banner consolidado: *"Tienes X tareas en progreso"* con un botón para expandir la lista de órdenes activas rápidas.
2. **Indicador por Tarjeta**:
   Cada tarjeta de orden de trabajo debe consultar `sessionProvider.hasActiveSession(order.id)` para mostrar un indicador visual parpadeante (ej. punto verde o badge "En sesión propia") si el usuario tiene una sesión activa específicamente en esa orden.

### Pantalla de Detalle de Orden (`work_order_detail_screen.dart`)
1. **Acción de Iniciar / Detener**:
   Los botones de acción para iniciar o detener el temporizador deben consultar directamente:
   * `final session = sessionProvider.getActiveSessionFor(orderId);`
   * Si `session != null`, mostrar botón **"Detener Sesión"** (enviando el `session.id` correspondiente).
   * Si `session == null`, mostrar botón **"Iniciar Sesión"** (permitiendo iniciarlo libremente, asumiendo que el rol del usuario lo autoriza a tener múltiples).

---

## 4. Cola de Sincronización (Offline Sync Queue)
El sistema actual procesa la cola de sincronización de manera secuencial. Puesto que las peticiones se registran en la base de datos local con su payload (`orden_trabajo_id` y `notas`), el backend procesará los `start` y `stop` en el orden exacto en que se guardaron, manteniendo la integridad transaccional del ledger de horas trabajadas incluso al procesar múltiples órdenes al mismo tiempo.
