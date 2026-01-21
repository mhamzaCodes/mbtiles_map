import 'package:latlong2/latlong.dart';

class Plot {
  final String id;
  final String name;
  final LatLng location;
  final String? description;
  final Map<String, dynamic>? properties;
  final String sector;
  final String block;
  final double lat;
  final double lng;

  Plot({
    required this.id,
    required this.name,
    required this.location,
    this.description,
    this.properties,
    required this.sector,
    required this.block,
    required this.lat,
    required this.lng,
  });

  factory Plot.fromJson(Map<String, dynamic> json, int index) {
    LatLng location;
    double lat = json['lat'] ?? 0.0;
    double lng = json['lng'] ?? 0.0;

    if (json['geometry'] != null &&
        json['geometry']['coordinates'] != null &&
        json['geometry']['coordinates'].length >= 2) {
      final coords = json['geometry']['coordinates'];
      location = LatLng(coords[1], coords[0]);
      lat = coords[1];
      lng = coords[0];
    } else {
      location = LatLng(lat, lng);
    }

    final props = json['properties'] ?? json;

    return Plot(
      id: props['id']?.toString() ?? index.toString(),
      name: props['name']?.toString() ??
          props['plot_no']?.toString() ??
          props['PLOT_NO']?.toString() ??
          'Plot $index',
      location: location,
      description: props['description']?.toString() ??
          props['area']?.toString() ??
          props['type']?.toString(),
      properties: Map<String, dynamic>.from(props),
      sector: props['sector']?.toString() ?? 'Unknown',
      block: props['block']?.toString() ?? 'Unknown',
      lat: lat,
      lng: lng,
    );
  }

  @override
  String toString() {
    return 'Plot(id: $id, name: $name, sector: $sector, block: $block, lat: $lat, lng: $lng)';
  }
}