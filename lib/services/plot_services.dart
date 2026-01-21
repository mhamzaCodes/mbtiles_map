import 'dart:ui' as ui;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:map/models/plot_model.dart';
import 'package:sqflite/sqflite.dart';

class MBTilesTileProvider extends TileProvider {
  final String mbtilesPath;
  Database? _database;

  MBTilesTileProvider(this.mbtilesPath);

  Future<void> open() async {
    _database = await openDatabase(mbtilesPath, readOnly: true);
  }

  Future<Map<String, dynamic>> getMetadata() async {
    if (_database == null) return {};
    
    try {
      final result = await _database!.query('metadata');
      return Map.fromEntries(
        result.map((row) => MapEntry(
          row['name'] as String,
          row['value'],
        )),
      );
    } catch (e) {
      print('Error getting metadata: $e');
      return {};
    }
  }

  Future<int> getTileCount() async {
    if (_database == null) return 0;
    
    try {
      final result = await _database!.rawQuery('SELECT COUNT(*) as count FROM tiles');
      return Sqflite.firstIntValue(result) ?? 0;
    } catch (e) {
      print('Error getting tile count: $e');
      return 0;
    }
  }

  Future<List<String>> getAllTables() async {
    if (_database == null) return [];
    
    try {
      final result = await _database!.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name"
      );
      return result.map((row) => row['name'] as String).toList();
    } catch (e) {
      print('Error getting tables: $e');
      return [];
    }
  }

  Future<List<Plot>> extractPlotsFromDatabase() async {
    if (_database == null) return [];
    
    List<Plot> plots = [];
    
    try {
      final tables = await getAllTables();
      final plotTableNames = [
        'plots', 'plot', 'parcels', 'parcel', 'properties', 
        'features', 'locations', 'poi', 'points'
      ];
      
      for (final tableName in plotTableNames) {
        if (tables.contains(tableName)) {
          try {
            final result = await _database!.query(tableName);
            for (int i = 0; i < result.length; i++) {
              final row = result[i];
              double? lat, lng;
              String? name, description;
              for (final key in row.keys) {
                final lowerKey = key.toLowerCase();
                if (lowerKey.contains('lat')) {
                  lat = _parseDouble(row[key]);
                } else if (lowerKey.contains('lon') || lowerKey.contains('lng')) {
                  lng = _parseDouble(row[key]);
                } else if (lowerKey.contains('name') || lowerKey.contains('title')) {
                  name = row[key]?.toString();
                } else if (lowerKey.contains('desc')) {
                  description = row[key]?.toString();
                }
              }
              
              if (lat != null && lng != null) {
                plots.add(Plot(
                  id: row['id']?.toString() ?? i.toString(),
                  name: name ?? 'Plot ${i + 1}',
                  location: LatLng(lat, lng),
                  description: description,
                  properties: row,
                  sector: 'Unknown',
                  block: 'Unknown',
                  lat: lat,
                  lng: lng,
                ));
              }
            }
          } catch (e) {
            print('Error reading table $tableName: $e');
          }
        }
      }
      
      final metadata = await getMetadata();
      if (metadata.containsKey('json')) {
        try {
          final jsonData = json.decode(metadata['json']);
          if (jsonData is Map && jsonData.containsKey('features')) {
            print('Found GeoJSON features in metadata');
          }
        } catch (e) {
          print('Error parsing GeoJSON: $e');
        }
      }
      
    } catch (e) {
      print('Error extracting plots: $e');
    }
    
    return plots;
  }

  double? _parseDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) {
      try {
        return double.parse(value);
      } catch (e) {
        return null;
      }
    }
    return null;
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MBTilesImageProvider(
      coordinates: coordinates,
      database: _database!,
    );
  }

  Future<void> dispose() async {
    await _database?.close();
  }
}

class MBTilesImageProvider extends ImageProvider<MBTilesImageProvider> {
  final TileCoordinates coordinates;
  final Database database;

  MBTilesImageProvider({
    required this.coordinates,
    required this.database,
  });

  @override
  ImageStreamCompleter loadImage(
    MBTilesImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
      debugLabel: 'MBTiles(${key.coordinates.z}/${key.coordinates.x}/${key.coordinates.y})',
    );
  }

  Future<ui.Codec> _loadAsync(
    MBTilesImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    try {
      final bytes = await _getTileBytes(
        key.coordinates.x,
        key.coordinates.y,
        key.coordinates.z,
      );
      
      if (bytes == null) {
        return _createEmptyTile(decode);
      }

      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return decode(buffer);
    } catch (e) {
      if (kDebugMode) {
        print('Error loading tile: $e');
      }
      return _createEmptyTile(decode);
    }
  }

  Future<ui.Codec> _createEmptyTile(ImageDecoderCallback decode) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint()..color = Colors.transparent;
    canvas.drawRect(Rect.fromLTWH(0, 0, 256, 256), paint);
    final picture = recorder.endRecording();
    final image = await picture.toImage(256, 256);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      byteData!.buffer.asUint8List(),
    );
    return decode(buffer);
  }

  Future<Uint8List?> _getTileBytes(int x, int y, int z) async {
    try {
      final tmsY = (1 << z) - 1 - y;
      
      final result = await database.query(
        'tiles',
        columns: ['tile_data'],
        where: 'zoom_level = ? AND tile_column = ? AND tile_row = ?',
        whereArgs: [z, x, tmsY],
      );

      if (result.isNotEmpty) {
        return result.first['tile_data'] as Uint8List;
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        print('Error querying tile: $e');
      }
      return null;
    }
  }

  @override
  Future<MBTilesImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<MBTilesImageProvider>(this);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MBTilesImageProvider &&
        other.coordinates == coordinates &&
        other.database == database;
  }

  @override
  int get hashCode => Object.hash(coordinates, database);
}