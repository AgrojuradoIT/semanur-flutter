import 'package:flutter/material.dart';
import 'package:frontend/core/widgets/semanur_scaffold.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:frontend/features/fleet/presentation/providers/fleet_provider.dart';
import 'package:frontend/features/fleet/presentation/screens/vehicle_resume_screen.dart';
import 'package:frontend/core/theme/app_theme.dart';
import 'package:frontend/features/fleet/data/models/vehicle_model.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:frontend/core/network/api_client.dart';

class VehicleCategoryListScreen extends StatelessWidget {
  final String category; // 'Tractores', 'Volquetas', etc.
  final String filterType; // 'tractor', 'volqueta', etc.

  const VehicleCategoryListScreen({
    super.key,
    required this.category,
    required this.filterType,
  });

  @override
  Widget build(BuildContext context) {
    // Usamos watch para escuchar cambios
    final provider = context.watch<FleetProvider>();
    final vehicles = provider.vehiculos.where((v) {
      final f = filterType.toLowerCase();
      if (f == 'maquinaria' || f == 'equipo_menor') {
        return v.categoria.toLowerCase() == f;
      }
      if (f == 'carga_pesada') {
        return v.tipo.toLowerCase() == 'volqueta' || v.tipo.toLowerCase() == 'camion';
      }
      return v.tipo.toLowerCase() == f;
    }).toList();

    return SemanurScaffold(
      backgroundColor: AppTheme.backgroundDark,
      appBar: AppBar(
        backgroundColor: AppTheme.surfaceDark,
        elevation: 0,
        title: Text(
          category.toUpperCase(),
          style: GoogleFonts.oswald(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            letterSpacing: 1,
            color: Colors.white,
          ),
        ),
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.white,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: vehicles.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.no_transfer,
                    size: 64,
                    color: Colors.grey.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No hay vehículos en esta categoría',
                    style: TextStyle(color: Colors.grey.shade400, fontSize: 16),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: vehicles.length,
              itemBuilder: (context, index) {
                final vehicle = vehicles[index];
                return _buildVehicleCard(context, vehicle);
              },
            ),
    );
  }

  Widget _buildVehicleCard(BuildContext context, Vehiculo vehicle) {
    return GestureDetector(
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => VehicleResumeScreen(
              vehiculoId: vehicle.id,
              placa: vehicle.placa,
            ),
          ),
        );
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.surfaceDark,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: AppTheme.surfaceDark2),
        ),
        child: Row(
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: AppTheme.backgroundDark,
                borderRadius: BorderRadius.circular(12),
              ),
              child: (vehicle.imagenThumbUrl != null || vehicle.imagenUrl != null)
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CachedNetworkImage(
                        imageUrl: _buildVehicleImageUrl(vehicle),
                        fit: BoxFit.cover,
                        placeholder: (context, url) => const Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.primaryYellow,
                            ),
                          ),
                        ),
                        errorWidget: (context, url, error) => Icon(
                          _getIconForType(vehicle.tipo),
                          color: AppTheme.primaryYellow,
                          size: 24,
                        ),
                      ),
                    )
                  : Icon(
                      _getIconForType(vehicle.tipo),
                      color: AppTheme.primaryYellow,
                      size: 24,
                    ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    vehicle.placa.toUpperCase(),
                    style: GoogleFonts.oswald(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    '${vehicle.marca} ${vehicle.modelo}',
                    style: const TextStyle(
                      color: AppTheme.textGray,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.arrow_forward_ios,
              color: AppTheme.textGray,
              size: 16,
            ),
          ],
        ),
      ),
    );
  }

  String _buildVehicleImageUrl(Vehiculo vehicle) {
    final baseUrl = ApiClient().baseUrl;
    if (vehicle.imagenThumbUrl != null) {
      return '$baseUrl/storage/${vehicle.imagenThumbUrl}';
    }
    if (vehicle.imagenUrl != null) {
      return '$baseUrl/storage/${vehicle.imagenUrl}';
    }
    return '';
  }

  IconData _getIconForType(String tipo) {
    switch (tipo.toLowerCase()) {
      case 'tractor':
        return Icons.agriculture;
      case 'volqueta':
      case 'camion':
        return Icons.local_shipping;
      case 'camioneta':
        return Icons.directions_car;
      case 'moto':
        return Icons.two_wheeler;
      case 'maquinaria':
      case 'retroexcavadora':
      case 'excavadora':
      case 'buldozer':
        return Icons.construction;
      case 'equipo_menor':
      case 'planta electrica':
      case 'motosierra':
      case 'trompo mezclador':
      case 'compactadora rana':
      case 'guadana':
        return Icons.handyman;
      default:
        return Icons.directions_bus;
    }
  }
}
