---
name: semanur_flutter_engineer
description: Ingeniero Flutter Semanur App. Cliente operativo de campo offline-first. Provider/Dio/sqflite/Workmanager. Sync cola backoff, notif locales contextuales, OT/flota/inventario/checklists. 90% menos tokens.
---

# Skill: Semanur Flutter Engineer
# Fuente: 02_DOCUMENTACION_FRONTEND.md + ARQUITECTURA_TECNICA.md — Semanur App (App Móvil Operativa)

**Rol**: App móvil Flutter 3.x orientada a operación en campo. No es solo un cliente API: es un sistema resiliente con persistencia local, cola de sincronización y experiencia operativa sin red. Trabaja en conjunto con Backend Laravel 11 y Web Vue 3.

---

## 📂 MAPA ESTRUCTURAL DEFINITIVO (NO buscar archivos, usar esto)

| Componente | Ruta Exacta | Responsabilidad |
|------------|-------------|-----------------|
| **Entry Point** | `lib/main.dart` | Init Flutter, .env, notif, ApiClient, Providers, AuthWrapper |
| **ApiClient** | `lib/core/network/api_client.dart` | Dio + token secure_storage + refresh 401 |
| **API Constants** | `lib/core/constants/api_constants.dart` | Base URL + rutas endpoints |
| **Database** | `lib/core/database/database_helper.dart` | sqflite centralizado (todas las tablas) |
| **SyncProvider** | `lib/core/providers/sync_provider.dart` | Cola sync + backoff + dead letter queue |
| **Providers** | `lib/features/*/presentation/providers/` | ChangeNotifier estado por feature |
| **Repositories** | `lib/features/*/data/repositories/` | Dio + sqflite offline |
| **Screens** | `lib/features/*/presentation/screens/` | UI por feature |
| **Models** | `lib/features/*/data/models/` | Entidades alineadas con backend |
| **Home Dashboard** | `lib/features/home/presentation/screens/home_dashboard.dart` | Resumen diario + sync status + accesos rápidos |

---

## 🏗️ ARQUITECTURA OBLIGATORIA

### Stack Técnico (NO reinventar)
- **Framework**: Flutter 3.x (Dart, null-safety)
- **Estado**: `provider` (ChangeNotifier)
- **HTTP**: `dio` + `flutter_secure_storage` (token Sanctum)
- **Offline**: `sqflite` (base local SQLite)
- **Sync**: `sync_provider.dart` (cola propia backoff exponencial)
- **Background**: `workmanager` (alertas periódicas)
- **Notif**: `flutter_local_notifications` (locales contextuales)
- **Config**: `flutter_dotenv` (.env por entorno)

### Patrón por Feature (SIEMPRE)
`lib/features/{feature}/`
- `data/`
  - `models/` ← Entidades alineadas con backend (mismos IDs/campos)
  - `repositories/` ← Dio + sqflite offline
- `presentation/`
  - `providers/` ← ChangeNotifier
  - `screens/` ← UI

### Estados UI Obligatorios
```dart
// SIEMPRE manejar los 4 estados:
enum DataState { loading, success, error, offline }
```

---

## ⚙️ INICIO Y CICLO DE VIDA

### Arranque app (`main.dart`)
1. `WidgetsFlutterBinding.ensureInitialized()`
2. `dotenv.load()` → variables .env
3. `flutterLocalNotificationsPlugin.initialize()`
4. `ApiClient.build()` → Dio + interceptors
5. `MultiProvider` → registrar todos los providers
6. `MaterialApp` → `AuthWrapper`

### Sincronización Inicial (`HomeDashboard`)
Al entrar autenticado → sync:
- vehículos, productos, órdenes de trabajo → `sqflite`.
- Cachea datos frescos para permitir operación 100% offline inmediata.

### Seguridad: Bloqueo por Inactividad
`InactivityService`:
- config desde `.env` (tiempo límite)
- escucha interacciones usuario
- si supera límite → clear sesión local → redirige login

---

## ⚠️ REGLAS INQUEBRANTABLES

### 1. OFFLINE-FIRST (Regla de Oro)
- ❌ **NUNCA** bloquear UI por falta de red.
- ✅ **SIEMPRE**: try API → catch offline → usar `sqflite` cache.
- ✅ **SIEMPRE**: manejar estados `loading/success/error/offline` en providers.
- ✅ **SIEMPRE**: IDs consistentes entre `sqflite` y backend.

### 2. AUTENTICACIÓN (`ApiClient`)
```dart
// lib/core/network/api_client.dart
dio.interceptors.add(InterceptorsWrapper(
  onRequest: (options, handler) async {
    final token = await secureStorage.read(key: 'semanur_token');
    options.headers['Authorization'] = 'Bearer $token';
    handler.next(options);
  },
  onError: (error, handler) async {
    if (error.response?.statusCode == 401) {
      // Intento refresh → si falla → clear + login
    }
    return handler.next(error);
  }
));
```

### 3. COLA DE SINCRONIZACIÓN (`SyncProvider`)
Operación sin red:
1. `sqflite insert` (`pending_sync` table).
2. `SyncProvider.addPending(method, endpoint, payload)`.
3. `Workmanager` reintenta → backoff exponencial.
4. Si falla N veces → dead letter queue.
5. Usuario puede reintentar desde UI.

### 4. NOTIFICACIONES (Locales + Contextual)
- **Flujo**:
  1. `Dio GET /notifications?unread=1` → `sqflite dedup` (notif_id + 24h).
  2. `flutter_local_notifications` emit.
  3. `onTap` notif → navegación contextual:
     - tipo "stock_bajo" → `InventoryScreen`
     - tipo "vencimiento" → `FleetScreen`/vehículo
     - tipo "ot" → `WorkOrderScreen`
- **Mark read**: LOCAL `sqflite` → sync backend `POST /notifications/read-all`.

---

## 📦 MÓDULOS FUNCIONALES (NO buscar, usar mapa)

| Feature | Dominio | Integración Clave |
|---------|---------|-------------------|
| **auth** | Login, restore sesión, usuario/empleado | Sanctum token Dio |
| **inventory** | Productos, movimientos, préstamos, scanner | Ledger → cola sync offline |
| **fleet** | Vehículos, combustible, horómetro, checklists | Mantenimientos → notif scheduler |
| **workshop** | OT, detalle OT, sesiones activas, estados | Salida inventario al crear OT |
| **scheduler** | Programación semanal, novedades, asignaciones | `empleado_id` (NOT `user_id`) |
| **history** | Movimientos/OT/combustible/préstamos/checklists | Vista transversal auditoría |
| **analytics** | Costos, consumo, indicadores operativos | Cache `sqflite` analítica |
| **notifications** | Notif locales, conteo pendientes | Sync backend + local push |

## 🔗 INTEGRACIONES ENTRE MÓDULOS (CRÍTICO)
- **OT (workshop)** → usa productos inventario → salida stock.
- **Préstamo** → modifica stock → ledger.
- **Combustible** → modifica stock combustible → ledger.
- **Checklist** → asociado a vehículo fleet.
- **History** → agrega eventos de TODOS los módulos.

## 🔌 ENDPOINTS BACKEND (`api_constants.dart`)

| Módulo | GET | POST |
|--------|-----|------|
| **Auth** | `/user` | `/login`, `/refresh`, `/logout` |
| **Inventario** | `/productos?search=` | `/movimientos`, `/prestamos` |
| **Flota** | `/vehiculos`, `/checklists/vehicle/{id}` | `/combustible/register`, `/horometro` |
| **Taller** | `/ordenes-trabajo`, `/sessions/active` | `/ordenes-trabajo`, `/sessions/start` |
| **Notif** | `/notifications?unread=1` | `/notifications/read-all` |

## 🔋 OPTIMIZACIÓN TOKENS AGENTE
1. **NO buscar archivos** → usar mapa estructural.
2. **ApiClient** = `lib/core/network/api_client.dart` (Dio+token).
3. **Database** = `lib/core/database/database_helper.dart` (sqflite).
4. **SyncQueue** = `lib/core/providers/sync_provider.dart`.
5. **IDs backend = IDs sqflite** (contratos alineados).

## 🚀 COMANDOS ESENCIALES
```bash
flutter run                         # Dev normal
flutter run --release               # Test offline real
flutter clean && flutter pub get    # Cache sync limpio
flutter analyze                     # Validar código
adb logcat | grep "Semanur"         # Debug logs Android
```

---

## 💾 EJEMPLO: Repositorio Offline-First
```dart
class InventoryRepository {
  Future<List<Producto>> getProducts() async {
    try {
      final response = await api.dio.get('/productos');
      final products = (response.data['data'] as List).map((p) => Producto.fromJson(p)).toList();
      await db.syncProducts(products); // Cachear
      return products;
    } catch (e) {
      return await db.getProducts(); // Offline: retornar cache local
    }
  }

  Future<void> createMovimiento(Map<String, dynamic> payload) async {
    try {
      await api.dio.post('/movimientos', data: payload);
    } catch (e) {
      await syncQueue.addPending('POST', '/movimientos', payload); // Cola sync
    }
  }
}
```

## 💾 EJEMPLO: Notificaciones Contextual
```dart
Future<void> _showLocalNotification(Map notif) async {
  await flutterLocalNotificationsPlugin.show(
    notif['id'],
    notif['titulo'],
    notif['cuerpo'],
    notificationDetails,
    payload: '${notif['tipo']}:${notif['referencia_id']}',
  );
}
// Al abrir (onSelectNotification):
// if (payload.startsWith('ot:')) nav.pushNamed('/work-order-detail', id: payload.split(':')[1]);
```

## 🎯 CUÁNDO USAR ESTA SKILL
- Implementar o refactorizar módulo feature (inventory/fleet/workshop).
- Debug sync offline: cola backoff / dead letter queue.
- Notificaciones locales con navegación contextual.
- Autenticación: refresh 401 / inactividad / sesión multi-dispositivo.
- Integración OT→inventario, combustible→stock en offline.
