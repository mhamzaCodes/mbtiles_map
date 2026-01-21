import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:map/models/plot_model.dart';
import 'package:map/services/plot_services.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';

class MBTilesMapScreen extends StatefulWidget {
  @override
  State<MBTilesMapScreen> createState() => _MBTilesMapScreenState();
}

class _MBTilesMapScreenState extends State<MBTilesMapScreen> with SingleTickerProviderStateMixin{
  MBTilesTileProvider? _tileProvider;
  bool _isLoading = true;
  String? _errorMessage;
  LatLng? _center;
  double? _initialZoom;
  double? _minZoom;
  double? _maxZoom;
  LatLngBounds? _bounds;
  late AnimationController _animationController;
  final MapController _mapController = MapController();
  
  List<Plot> _plots = [];
  bool _isLoadingPlots = false;
  
  String? _selectedSector;
  String? _selectedBlock;
  Plot? _selectedPlotFromDropdown;
  
  List<String> _sectors = [];
  List<String> _blocks = [];
  List<Plot> _filteredPlots = [];
  
  
  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );
    _initializeMBTiles();
  }
  
  @override
  void dispose() {
    _animationController.dispose();
    _tileProvider?.dispose();
    super.dispose();
  }

  Future<void> _initializeMBTiles() async {
    try {
      final mbtilesPath = await _copyAssetToDocuments('assets/dha6.mbtiles');
      
      if (!File(mbtilesPath).existsSync()) {
        throw Exception('MBTiles file not found at: $mbtilesPath');
      }
      
      
      _tileProvider = MBTilesTileProvider(mbtilesPath);
      await _tileProvider!.open();
      
      final metadata = await _tileProvider!.getMetadata();
      
      if (metadata.containsKey('minzoom')) {
        _minZoom = double.parse(metadata['minzoom'].toString());
      }
      if (metadata.containsKey('maxzoom')) {
        _maxZoom = double.parse(metadata['maxzoom'].toString());
      }
      
      if (metadata.containsKey('center')) {
        final centerStr = metadata['center'].toString();
        final parts = centerStr.split(',');
        if (parts.length >= 2) {
          _center = LatLng(
            double.parse(parts[1]),
            double.parse(parts[0]),
          );
          if (parts.length >= 3) {
            _initialZoom = double.parse(parts[2]);
          }
        }
      }
      
      if (metadata.containsKey('bounds')) {
        final boundsStr = metadata['bounds'].toString();
        final parts = boundsStr.split(',');
        if (parts.length == 4) {
          _bounds = LatLngBounds(
            LatLng(double.parse(parts[1]), double.parse(parts[0])),
            LatLng(double.parse(parts[3]), double.parse(parts[2])),
          );
          if (_center == null) {
            _center = _bounds!.center;
          }
        }
      }
      
      _center ??= LatLng(31.4735, 74.4628);
      _minZoom ??= 14.0;
      _maxZoom ??= 19.0;
      _initialZoom ??= _minZoom;
      
      final tileCount = await _tileProvider!.getTileCount();
      
      await _extractPlotsFromMBTiles();
      
      setState(() {
        _isLoading = false;
      });
    } catch (e, stackTrace) {
      print('Error loading MBTiles: $e');
      print('Stack trace: $stackTrace');
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _extractPlotsFromMBTiles() async {
    setState(() {
      _isLoadingPlots = true;
    });

    try {
      final data = await rootBundle.loadString('assets/plots.json');
      final List jsonList = json.decode(data);
      final loadedPlots = <Plot>[];
      
      for (int i = 0; i < jsonList.length; i++) {
        loadedPlots.add(Plot.fromJson(jsonList[i], i));
      }
      
      if (loadedPlots.isNotEmpty) {
        setState(() {
          _plots = loadedPlots;
        });
        
        final sectorsSet = loadedPlots
            .map((plot) => plot.sector)
            .toSet();
        setState(() {
          _sectors = sectorsSet.toList()..sort();
        });
        
        for (int i = 0; i < _plots.length; i++) {
          print('${i + 1}. ${_plots[i].name} (${_plots[i].sector} - ${_plots[i].block})');
        }
        return;
      }
      
      
    } catch (e) {
      print('Error extracting plots: $e');
    } finally {
      setState(() {
        _isLoadingPlots = false;
      });
    }
  }

  Future<String> _copyAssetToDocuments(String assetPath) async {
    final directory = await getApplicationDocumentsDirectory();
    final fileName = assetPath.split('/').last;
    final filePath = '${directory.path}/$fileName';
    
    if (!File(filePath).existsSync()) {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List();
      await File(filePath).writeAsBytes(bytes);
    } else {
      print('Asset already exists at: $filePath');
    }
    
    return filePath;
  }

  void _onDropdownPlotSelected(Plot? plot) {
    setState(() {
      _selectedPlotFromDropdown = plot;
    });
    
    if (plot != null) {
      final camera = _mapController.camera;
      final latTween = Tween<double>(begin: camera.center.latitude, end: plot.lat);
      final lngTween = Tween<double>(begin: camera.center.longitude, end: plot.lng);
      final zoomTween = Tween<double>(begin: camera.zoom, end: 22.0);
      
      _animationController.reset();
      
      final animation = CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeInOut,
      );
      
      void listener() {
        _mapController.move(
          LatLng(
            latTween.evaluate(animation),
            lngTween.evaluate(animation),
          ),
          zoomTween.evaluate(animation),
        );
      }
      
      animation.addListener(listener);
      
      _animationController.forward().then((_) {
        animation.removeListener(listener);
      });
    }
  }

  void _onSectorSelected(String? sector) {
    setState(() {
      _selectedSector = sector;
      _selectedBlock = null;
      _selectedPlotFromDropdown = null;
      _blocks = [];
      _filteredPlots = [];
    });
    
    if (sector != null) {
      final blocksSet = _plots
          .where((plot) => plot.sector == sector)
          .map((plot) => plot.block)
          .toSet();
      
      setState(() {
        _blocks = blocksSet.toList()..sort();
      });
    }
  }

  void _onBlockSelected(String? block) {
    setState(() {
      _selectedBlock = block;
      _selectedPlotFromDropdown = null;
    });
    
    if (_selectedSector != null && block != null) {
      setState(() {
        _filteredPlots = _plots
            .where((plot) => 
                plot.sector == _selectedSector &&
                plot.block == block)
            .toList();
      });
    }
  }


  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Loading MBTiles...'),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return Scaffold(
        appBar: AppBar(title: Text('MBTiles Map')),
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(16.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.error_outline, size: 64, color: Colors.red),
                SizedBox(height: 16),
                Text(
                  'Error loading map',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 8),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.red),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        title: Text('DHA Phase 6 - Plot Finder'),
        actions: [
          IconButton(
            icon: Icon(Icons.info_outline),
            onPressed: () async {
              final metadata = await _tileProvider!.getMetadata();
              final tileCount = await _tileProvider!.getTileCount();
              final tables = await _tileProvider!.getAllTables();
              
              showDialog(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text('Map Information'),
                  content: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Total Tiles: $tileCount', 
                          style: TextStyle(fontWeight: FontWeight.bold)),
                        Text('Zoom Range: $_minZoom - $_maxZoom',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                        Text('Total Plots: ${_plots.length}',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                        Text('Database Tables: ${tables.join(", ")}',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                        Divider(),
                        ...metadata.entries
                            .map((e) => Padding(
                                  padding: EdgeInsets.symmetric(vertical: 4),
                                  child: Text('${e.key}: ${e.value}'),
                                ))
                            .toList(),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _center!,
              initialZoom: _initialZoom!,
              minZoom: _minZoom,
              maxZoom: _maxZoom,
              backgroundColor: Colors.grey[300]!,
              cameraConstraint: _bounds != null 
                ? CameraConstraint.containCenter(bounds: _bounds!)
                : CameraConstraint.unconstrained(),
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.map',
                maxZoom: 19,
              ),
              TileLayer(
                tileProvider: _tileProvider!,
                maxZoom: _maxZoom!,
                minZoom: _minZoom!,
                tileSize: 256,
              ),
              if (_selectedPlotFromDropdown != null)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: LatLng(_selectedPlotFromDropdown!.lat, _selectedPlotFromDropdown!.lng),
                      width: 50,
                      height: 50,
                      child: Container(
                        child: Icon(
                          Icons.location_on,
                          color: Colors.red,
                          size: 30,
                        ),
                      ),
                    ),
                  ],
                ),
              RichAttributionWidget(
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                  TextSourceAttribution('MBTiles Overlay'),
                ],
              ),
            ],
          ),
          Positioned(
            top: 16,
            left: 16,
            right: 16,
            child: Column(
              children: [
                Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        hint: Text('Select Sector'),
                        value: _selectedSector,
                        icon: Icon(Icons.arrow_drop_down),
                        items: [
                          DropdownMenuItem<String>(
                            value: null,
                            child: Text('-- Select Sector --'),
                          ),
                          ..._sectors.map((sector) => DropdownMenuItem<String>(
                            value: sector,
                            child: Text(sector),
                          )),
                        ],
                        onChanged: _onSectorSelected,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 8),
                Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        hint: Text('Select Block'),
                        value: _selectedBlock,
                        icon: Icon(Icons.arrow_drop_down),
                        disabledHint: Text('Select a sector first'),
                        items: _selectedSector == null
                          ? []
                          : [
                              DropdownMenuItem<String>(
                                value: null,
                                child: Text('-- Select Block --'),
                              ),
                              ..._blocks.map((block) => DropdownMenuItem<String>(
                                value: block,
                                child: Text(block),
                              )),
                            ],
                        onChanged: _selectedSector == null ? null : _onBlockSelected,
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 8),
                Material(
                  elevation: 4,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<Plot>(
                        isExpanded: true,
                        hint: Text('Select Plot'),
                        value: _selectedPlotFromDropdown,
                        icon: Icon(Icons.arrow_drop_down),
                        disabledHint: Text('Select a block first'),
                        items: _selectedBlock == null
                          ? []
                          : [
                              DropdownMenuItem<Plot>(
                                value: null,
                                child: Text('-- Select Plot --'),
                              ),
                              ..._filteredPlots.map((plot) => DropdownMenuItem<Plot>(
                                value: plot,
                                child: Text(plot.name),
                              )),
                            ],
                        onChanged: _selectedBlock == null ? null : _onDropdownPlotSelected,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_isLoadingPlots)
            Positioned(
              top: 280,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Text('Loading plots...'),
                    ],
                  ),
                ),
              ),
            ),
          if (_selectedPlotFromDropdown != null)
            Positioned(
              bottom: 16,
              left: 16,
              right: 16,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.location_on, color: Colors.red, size: 32),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _selectedPlotFromDropdown!.name,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              '${_selectedPlotFromDropdown!.sector} - ${_selectedPlotFromDropdown!.block}',
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.grey[600],
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Lat: ${_selectedPlotFromDropdown!.lat.toStringAsFixed(6)}, '
                              'Lng: ${_selectedPlotFromDropdown!.lng.toStringAsFixed(6)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[500],
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close),
                        onPressed: () => _onDropdownPlotSelected(null),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}