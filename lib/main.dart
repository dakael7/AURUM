import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'dart:math'; // Necesario para la función sin()
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:http/http.dart' as http;
import 'package:collection/collection.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:path_provider/path_provider.dart';
import 'transfer_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Inicialización del servicio de audio para controles en segundo plano
  await JustAudioBackground.init(
    androidNotificationChannelId: 'com.aurum.audio.reproduccion',
    androidNotificationChannelName: 'Reproducción Aurum',
    androidNotificationIcon: 'mipmap/ic_launcher',
    androidNotificationOngoing: true,
  );
  runApp(const AurumApp());
}

// --- MODELS ---

class AurumPalette {
  final String name;
  final Color background;
  final Color accent;
  final Color secondary;
  final bool isDark;

  const AurumPalette({
    required this.name,
    required this.background,
    required this.accent,
    required this.secondary,
    required this.isDark,
  });
}

enum PlaybackMode { lineal, aleatorio, algoritmico }

enum GlowMode { estatico, rotatorio, pulsante }

class Song {
  final String path;
  final String title;
  final String artist;
  final String album;
  final Duration duration;

  Song({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
  });
}

// --- AUDIO SERVICE ---

class AudioScanner {
  static Future<List<Song>> scanDirectories(List<String> extraPaths) async {
    final List<Song> songs = [];
    final audioQuery = OnAudioQuery();

    if (Platform.isWindows) {
      final List<String> pathsToScan = [...extraPaths];
      final downloads = await getDownloadsDirectory();
      if (downloads != null) pathsToScan.add(downloads.path);

      for (var path in pathsToScan) {
        final dir = Directory(path);
        if (await dir.exists()) {
          try {
            final files = dir.listSync().where((f) =>
                f.path.endsWith('.mp3') ||
                f.path.endsWith('.m4a') ||
                f.path.endsWith('.wav'));

            songs.addAll(files.map((f) => Song(
                  path: f.path,
                  title: f.path.split(Platform.pathSeparator).last,
                  artist: "LOCAL",
                  album: "WINDOWS",
                  duration: Duration.zero,
                )));
          } catch (e) {
            debugPrint("Error escaneando carpeta $path: $e");
          }
        }
      }
      return songs;
    }

    bool hasPermission = false;
    if (Platform.isAndroid) {
      if (await Permission.storage.request().isGranted) {
        hasPermission = true;
      } else {
        try {
          if (await Permission.audio.request().isGranted) {
            hasPermission = true;
          }
        } catch (e) {
          debugPrint("Error solicitando permisos de audio: $e");
        }
      }
    }

    if (hasPermission) {
      final List<SongModel> queriedSongs = await audioQuery.querySongs(
        uriType: UriType.EXTERNAL,
        ignoreCase: true,
      );

      return queriedSongs
          .where((s) => s.data.toLowerCase().contains('/download/'))
          .map(
            (s) => Song(
              path: s.data,
              title: s.title,
              artist: s.artist ?? "ARTISTA DESCONOCIDO",
              album: s.album ?? "ÁLBUM DESCONOCIDO",
              duration: Duration(milliseconds: s.duration ?? 0),
            ),
          )
          .toList();
    }
    return songs;
  }
}

class AurumApp extends StatelessWidget {
  const AurumApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AURUM',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF000000), // OLED Vantablack
        fontFamily: 'Inter',
        primaryColor: const Color(0xFFFFC107),
      ),
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: {
          PointerDeviceKind.mouse,
          PointerDeviceKind.touch,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      home: const AurumEngine(),
    );
  }
}

class AurumEngine extends StatefulWidget {
  const AurumEngine({super.key});

  @override
  State<AurumEngine> createState() => _AurumEngineState();
}

class _AurumEngineState extends State<AurumEngine>
    with TickerProviderStateMixin {
  // Configuración de Marca
  final double _centralVoidSize = 300.0;

  // Catálogo de Paletas Premium
  final List<AurumPalette> _palettes = [
    // --- TEMAS OSCUROS (PROFUNDOS Y OLED) ---
    const AurumPalette(
      name: 'AURUM',
      background: Color(0xFF000000),
      accent: Color(0xFFFFC107),
      secondary: Color(0xFFFFD700),
      isDark: true,
    ),
    const AurumPalette(
      name: 'CYBER',
      background: Color(0xFF020408),
      accent: Color(0xFF00E5FF),
      secondary: Color(0xFF00B8D4),
      isDark: true,
    ),
    const AurumPalette(
      name: 'VINOTINTO',
      background: Color(0xFF0A0202),
      accent: Color(0xFFFF2D55),
      secondary: Color(0xFFD32F2F),
      isDark: true,
    ),
    const AurumPalette(
      name: 'ESMERALDA',
      background: Color(0xFF010804),
      accent: Color(0xFF00FF88),
      secondary: Color(0xFF00C853),
      isDark: true,
    ),
    const AurumPalette(
      name: 'OBSIDIANA',
      background: Color(0xFF000000),
      accent: Color(0xFFE0E0E0),
      secondary: Color(0xFF9E9E9E),
      isDark: true,
    ),
    const AurumPalette(
      name: 'MEDIANOCHE',
      background: Color(0xFF05020A),
      accent: Color(0xFFBF5AF2),
      secondary: Color(0xFFAF52DE),
      isDark: true,
    ),
    // --- TEMAS CLAROS (NÍTIDOS Y MINIMALISTAS) ---
    const AurumPalette(
      name: 'NIEVE',
      background: Color(0xFFF5F5F7),
      accent: Color(0xFF1D1D1F),
      secondary: Color(0xFF424245),
      isDark: false,
    ),
    const AurumPalette(
      name: 'NÓRDICO',
      background: Color(0xFFE3E9F2),
      accent: Color(0xFF2E3440),
      secondary: Color(0xFF4C566A),
      isDark: false,
    ),
    const AurumPalette(
      name: 'ROSA',
      background: Color(0xFFFFF5F7),
      accent: Color(0xFFD81B60),
      secondary: Color(0xFFAD1457),
      isDark: false,
    ),
    const AurumPalette(
      name: 'DESIERTO',
      background: Color(0xFFFDF5E6),
      accent: Color(0xFF8B4513),
      secondary: Color(0xFFA0522D),
      isDark: false,
    ),
    const AurumPalette(
      name: 'MENTA',
      background: Color(0xFFF1FAF7),
      accent: Color(0xFF00796B),
      secondary: Color(0xFF004D40),
      isDark: false,
    ),
    const AurumPalette(
      name: 'LAVANDA',
      background: Color(0xFFF8F7FF),
      accent: Color(0xFF5E5CE6),
      secondary: Color(0xFF4847C1),
      isDark: false,
    ),
  ];

  late AurumPalette _currentPalette = _palettes[0];

  // Controladores de Animación
  late final AnimationController _breatheController;
  late final AnimationController _transitionController;
  late final AnimationController _splashController;

  // Curvas y Tweens de Animación
  late final Animation<double> _breatheAnimation;
  late final Animation<double> _expansionProgress;
  late final Animation<double> _voidScaleAnimation;
  late final Animation<double> _voidOpacityAnimation;
  late final Animation<double> _libraryOpacityAnimation;
  late final Animation<double> _splashTextAnimation;
  late final Animation<double> _splashOpacityAnimation;

  // Gestión de Estado: Motor de Audio y Metadatos
  final AudioPlayer _audioPlayer = AudioPlayer();
  final OnAudioQuery _audioQuery = OnAudioQuery();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  // Servicio de Transferencia
  DeviceDiscoveryService? _transferService;

  Future<List<SongModel>>? _songsFuture;
  SongModel? _currentSong;
  bool _isPlaying = false;
  String _seekFeedback = "";
  bool _isDragging = false;
  bool _isLibraryOpen = false;
  double _volume = 1.0;
  bool _showVolumeIndicator = false;
  Timer? _volumeTimer;
  int _pointerCount = 0; // Rastreador para evitar conflictos de gestos
  DateTime? _lastLibraryTransitionTime;
  bool _showSplash = true;

  // Nuevos estados
  PlaybackMode _playbackMode = PlaybackMode.lineal;
  Set<int> _likedSongs = {};
  Map<String, List<int>> _playlists = {};
  List<String> _extraFolders = [];
  bool _showCoverOnHome = true;
  bool _adaptiveAccent = false;
  SongSortType _sortType = SongSortType.TITLE;
  OrderType _orderType = OrderType.ASC_OR_SMALLER;
  GlowMode _glowMode = GlowMode.rotatorio;

  // Letras y Sugerencias
  String? _currentLyrics;
  bool _showLyrics = false;
  bool _isFetchingLyrics = false;

  @override
  void initState() {
    super.initState();
    _currentPalette = _palettes[0];
    _initializeAnimationPipeline();
    _requestPermissionsAndLoad();
    _initializeTransferService();
    _startSplashSequence();
    _loadTheme();
    _loadPreferences();
    _loadPlaylists();
    _setupAudioListeners();
  }

  void _initializeTransferService() async {
    String name = Platform.isWindows ? "Windows Desktop" : "Android Device";
    final downloads = await getDownloadsDirectory();
    final service =
        DeviceDiscoveryService(deviceName: name, downloadPath: downloads?.path);
    service.startDiscovery();
    if (mounted) {
      setState(() => _transferService = service);
    }
  }

  void _setupAudioListeners() {
    _audioPlayer.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _handleAutoNext();
      }
    });
  }

  Future<void> _handleAutoNext() async {
    final List<SongModel>? allSongs = await _songsFuture;
    if (allSongs == null || allSongs.isEmpty) return;

    SongModel? nextSong;

    if (_playbackMode == PlaybackMode.lineal) {
      final index = allSongs.indexWhere((s) => s.id == _currentSong?.id);
      nextSong = allSongs[(index + 1) % allSongs.length];
    } else if (_playbackMode == PlaybackMode.aleatorio) {
      nextSong = allSongs[Random().nextInt(allSongs.length)];
    } else if (_playbackMode == PlaybackMode.algoritmico) {
      nextSong = await _getNextAlgorithmicSong(allSongs);
    }

    if (nextSong != null) _playSong(nextSong);
  }

  Future<SongModel> _getNextAlgorithmicSong(List<SongModel> allSongs) async {
    final prefs = await SharedPreferences.getInstance();
    final history = prefs.getStringList('play_counts') ?? [];

    // Intentar encontrar canciones del mismo artista primero
    if (_currentSong != null) {
      final sameArtist = allSongs.where((s) {
        return s.artist == _currentSong!.artist && s.id != _currentSong!.id;
      }).toList();
      if (sameArtist.isNotEmpty) {
        return sameArtist[Random().nextInt(sameArtist.length)];
      }
    }

    // Si no, buscar por la más escuchada en el historial
    if (history.isNotEmpty) {
      final mostPlayedId =
          history.first; // Lógica simplificada: la primera en historial
      final topSong =
          allSongs.firstWhereOrNull((s) => s.id.toString() == mostPlayedId);
      if (topSong != null) return topSong;
    }

    return allSongs[Random().nextInt(allSongs.length)];
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _showCoverOnHome = prefs.getBool('show_cover') ?? true;
      _adaptiveAccent = prefs.getBool('adaptive_accent') ?? false;
      _likedSongs = (prefs.getStringList('liked_songs') ?? [])
          .map((e) => int.parse(e))
          .toSet();
      _playbackMode = PlaybackMode.values[prefs.getInt('playback_mode') ?? 0];
      _extraFolders = prefs.getStringList('extra_folders') ?? [];
      _glowMode = GlowMode.values[prefs.getInt('glow_mode') ?? 1];
    });
  }

  Future<void> _loadPlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    final String? encoded = prefs.getString('custom_playlists');
    if (encoded != null) {
      final Map<String, dynamic> decoded = jsonDecode(encoded);
      setState(() {
        _playlists =
            decoded.map((key, value) => MapEntry(key, List<int>.from(value)));
      });
    }
  }

  Future<void> _savePlaylists() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_playlists', jsonEncode(_playlists));
  }

  void _createPlaylist(String name) {
    if (name.isEmpty || _playlists.containsKey(name)) return;
    setState(() => _playlists[name] = []);
    _savePlaylists();
  }

  void _addToPlaylist(String name, int id) {
    setState(() => _playlists[name]?.add(id));
    _savePlaylists();
  }

  /// Solicita permisos de almacenamiento y pre-valida el motor de consulta de audio.
  Future<void> _requestPermissionsAndLoad() async {
    if (kIsWeb || Platform.isWindows) {
      setState(() {
        _songsFuture =
            AudioScanner.scanDirectories(_extraFolders).then((localSongs) {
          return localSongs.map((s) {
            return SongModel({
              '_id': s.path.hashCode,
              'title': s.title,
              'artist': s.artist,
              'album': s.album,
              '_data': s.path,
              'uri': s.path,
            });
          }).toList();
        });
      });
      return;
    }

    bool status = await _audioQuery.checkAndRequest(retryRequest: true);
    if (status) {
      setState(() {
        _songsFuture = _audioQuery.querySongs(
          sortType: _sortType,
          orderType: _orderType,
          uriType: UriType.EXTERNAL,
          ignoreCase: true,
        );
      });
    }
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final themeIndex = prefs.getInt('theme_index') ?? 0;
    if (themeIndex >= 0 && themeIndex < _palettes.length) {
      setState(() => _currentPalette = _palettes[themeIndex]);
    }
  }

  Future<void> _saveTheme(int index) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('theme_index', index);
  }

  /// Inicializa los controladores con aceleración de hardware.
  void _initializeAnimationPipeline() {
    // 1. Estado de Reposo: Pulso de Respiración
    _breatheController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5000), // Más lento y orgánico
    )..repeat(reverse: true);

    _breatheAnimation = CurvedAnimation(
      parent: _breatheController,
      curve: Curves.easeInOutQuad,
    );

    // 2. Estado de Transición: Expansión por Gesto Físico
    _transitionController = AnimationController(
      vsync: this,
      duration:
          const Duration(milliseconds: 950), // Suavizado para fluidez óptica
    );

    _expansionProgress = CurvedAnimation(
      parent: _transitionController,
      curve: Curves.easeInOutCubic, // Curva más suave
    );

    // Escalado del vacío central para envolver la pantalla
    _voidScaleAnimation = Tween<double>(
      begin: 1.0,
      end: 12.0,
    ).animate(_expansionProgress);

    // Desvanecimiento del vacío para revelar la biblioteca debajo
    _voidOpacityAnimation = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _transitionController,
        curve: const Interval(0.0, 0.7, curve: Curves.easeOut),
      ),
    );

    // Retraso leve en la revelación de la biblioteca para percepción de profundidad
    _libraryOpacityAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _transitionController,
        curve: const Interval(0.4, 1.0, curve: Curves.easeIn),
      ),
    );

    // 3. Estado de Carga (Splash Screen)
    _splashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );

    _splashTextAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _splashController, curve: Curves.linear),
    );

    _splashOpacityAnimation = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _splashController,
        curve: const Interval(0.8, 1.0, curve: Curves.easeOut),
      ),
    );
  }

  void _startSplashSequence() {
    _splashController.forward().then((_) {
      setState(() {
        _showSplash = false;
      });
    });
  }

  void _toggleLike(int id) async {
    setState(() {
      if (_likedSongs.contains(id)) {
        _likedSongs.remove(id);
      } else {
        _likedSongs.add(id);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        'liked_songs', _likedSongs.map((e) => e.toString()).toList());
  }

  Future<void> _fetchLyrics(String artist, String title) async {
    setState(() {
      _isFetchingLyrics = true;
      _currentLyrics = null;
    });
    try {
      final response =
          await http.get(Uri.parse('https://api.lyrics.ovh/v1/$artist/$title'));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() => _currentLyrics = data['lyrics']);
      } else {
        setState(
            () => _currentLyrics = "No se encontraron letras para este tema.");
      }
    } catch (e) {
      setState(() =>
          _currentLyrics = "Error al conectar con el servidor de letras.");
    } finally {
      setState(() => _isFetchingLyrics = false);
    }
  }

  Future<void> _recordPlayHistory(int id) async {
    final prefs = await SharedPreferences.getInstance();
    List<String> history = prefs.getStringList('play_counts') ?? [];
    history.insert(0, id.toString());
    if (history.length > 50) history.removeLast();
    await prefs.setStringList('play_counts', history);
  }

  Future<void> _updateAdaptiveAccent(int songId) async {
    if (!_adaptiveAccent) return;

    if (kIsWeb || Platform.isWindows) {
      return;
    }

    final bytes = await _audioQuery.queryArtwork(songId, ArtworkType.AUDIO);
    if (bytes != null) {
      final palette =
          await PaletteGenerator.fromImageProvider(MemoryImage(bytes));
      if (palette.vibrantColor != null) {
        setState(() {
          _currentPalette = AurumPalette(
            name: _currentPalette.name,
            background: _currentPalette.background,
            accent: palette.vibrantColor!.color,
            secondary:
                palette.lightVibrantColor?.color ?? _currentPalette.secondary,
            isDark: _currentPalette.isDark,
          );
        });
      }
    }
  }

  @override
  void dispose() {
    _breatheController.dispose();
    _transitionController.dispose();
    _splashController.dispose();
    _transferService?.stopDiscovery();
    _audioPlayer.dispose();
    _volumeTimer?.cancel();
    super.dispose();
  }

  // --- Lógica de Manejo de Gestos ---

  void _togglePlayPause() {
    if (_currentSong == null) return;
    if (_audioPlayer.playing) {
      _audioPlayer.pause();
      setState(() => _isPlaying = false);
    } else {
      _audioPlayer.play();
      setState(() => _isPlaying = true);
    }
  }

  void _handleScaleStart(ScaleStartDetails details) {
    // Inicialización del contexto del gesto de escala
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    // Gestos de 1 Dedo: Solo permitidos si la librería está cerrada
    if (details.pointerCount == 1 && !_isLibraryOpen) {
      // Evitar gestos accidentales justo después de cerrar/abrir la librería
      if (_lastLibraryTransitionTime != null &&
          DateTime.now()
                  .difference(_lastLibraryTransitionTime!)
                  .inMilliseconds <
              300) {
        return;
      }

      final double dx = details.focalPointDelta.dx;
      final double dy = details.focalPointDelta.dy;

      // Determinamos si es un gesto Vertical (Volumen) u Horizontal (Seek)
      if (!_isDragging && dy.abs() > dx.abs() && dy.abs() > 1.0) {
        // Lógica de Volumen
        const double sensitivity = 0.005;
        final double newVolume = (_volume - (dy * sensitivity)).clamp(0.0, 1.0);

        _volumeTimer?.cancel();
        setState(() {
          _volume = newVolume;
          _audioPlayer.setVolume(_volume);
          _showVolumeIndicator = true;
        });
        _volumeTimer = Timer(const Duration(milliseconds: 1500), () {
          setState(() => _showVolumeIndicator = false);
        });
      } else if (dx.abs() > 0.5) {
        // Lógica de Seeking
        if (_currentSong == null) return;
        final double sensitivity = dx.abs() > 15 ? 2000 : 500;
        final currentPosition = _audioPlayer.position;
        final totalDuration =
            Duration(milliseconds: _currentSong!.duration ?? 0);
        final newMs =
            currentPosition.inMilliseconds + (dx * sensitivity).toInt();
        final target = Duration(
            milliseconds: newMs.clamp(0, totalDuration.inMilliseconds));

        setState(() {
          _isDragging = true;
          _seekFeedback =
              "${_formatDuration(target)} / ${_formatDuration(totalDuration)}";
        });
        _audioPlayer.seek(target);
      }

      // Gesto hacia abajo para abrir configuración (swipe largo vertical)
      if (dy > 30.0) {
        _showSettings();
      }
      return;
    }

    // Gestos de 2 Dedos: Escala (Expandir/Contraer Librería)
    if (details.pointerCount >= 2) {
      final double currentScaleFactor = details.scale;

      // Umbrales para disparar la expansión o contracción
      if (!_isLibraryOpen && currentScaleFactor > 1.3) {
        _executeExpansion();
      } else if (_isLibraryOpen && currentScaleFactor < 0.8) {
        _executeContraction();
      }
    }
  }

  void _handleScaleEnd(ScaleEndDetails details) {
    if (_seekFeedback.isEmpty) return;
    setState(() {
      _isDragging = false;
      _seekFeedback = "";
    });
  }

  /// Configura la fuente de audio, actualiza el estado y contrae la UI de vuelta al vacío.
  void _playSong(SongModel song) async {
    try {
      // En Android 10+, usar el URI de contenido es obligatorio
      await _audioPlayer.setAudioSource(
        AudioSource.uri(
          Uri.parse(song.uri!),
          tag: MediaItem(
            id: '${song.id}',
            album: song.album,
            title: song.title,
            artist: song.artist,
            duration: Duration(milliseconds: song.duration ?? 0),
            // Esto permite que la notificación muestre la carátula en alta resolución
            artUri: Uri.parse(
                'content://media/external/audio/media/${song.id}/albumart'),
          ),
        ),
      );
      _audioPlayer.play();

      setState(() {
        _currentSong = song;
        _isPlaying = true;
      });
      _recordPlayHistory(song.id);
      _fetchLyrics(song.artist ?? "Unknown", song.title);
      _updateAdaptiveAccent(song.id);
    } catch (e) {
      debugPrint("Error de Reproducción: $e");
    }

    _executeContraction();
  }

  void _executeExpansion() {
    if (_transitionController.isAnimating || _isLibraryOpen) return;
    _transitionController.forward();
    setState(() {
      _isLibraryOpen = true;
      _showLyrics = false; // Limpia la interfaz al navegar
      _lastLibraryTransitionTime = DateTime.now();
    });
  }

  void _executeContraction() {
    if (_transitionController.isAnimating || !_isLibraryOpen) return;
    _transitionController.reverse();
    setState(() {
      _isLibraryOpen = false;
      _showLyrics = false; // Limpia la interfaz al navegar
      _lastLibraryTransitionTime = DateTime.now();
    });
  }

  // --- Árbol de Renderizado de UI ---

  @override
  Widget build(BuildContext context) {
    // Sincroniza la barra de estado y navegación con la paleta de Aurum
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness:
          _currentPalette.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: _currentPalette.background,
      systemNavigationBarIconBrightness:
          _currentPalette.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ));

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: _currentPalette.background,
      endDrawer: _buildDiscoveryDrawer(),
      body: Listener(
        onPointerDown: (_) => setState(() => _pointerCount++),
        onPointerUp: (_) => setState(() => _pointerCount--),
        child: GestureDetector(
          onTap: _isLibraryOpen ? null : _togglePlayPause,
          // Siempre proporcionamos los callbacks para que el recognizer rastree los punteros
          // desde el inicio. La lógica interna de _handleScaleUpdate decide qué hacer
          // dependiendo de _isLibraryOpen y pointerCount.
          onScaleStart: _handleScaleStart,
          onScaleUpdate: _handleScaleUpdate,
          onScaleEnd: _handleScaleEnd,
          behavior: _isLibraryOpen
              ? HitTestBehavior.translucent
              : HitTestBehavior.opaque,
          child: DropTarget(
            onDragDone: (details) async {
              if (details.files.isNotEmpty) {
                _handleFileDrop(details.files.first.path);
              }
            },
            child: Stack(
              alignment: Alignment.center,
              children: [
                _buildLibraryLayer(),
                _buildBezelGlowLayer(),
                Center(child: _buildCentralNodeLayer()),
                _buildBrandingAnchor(),
                Positioned(
                  top: 50,
                  right: 20,
                  child: Row(
                    children: [_buildTransferButton(), _buildConfigButton()],
                  ),
                ),
                _buildVolumeOverlay(),
                if (_showSplash) _buildSplashScreenOverlay(),
                if (_showLyrics) _buildLyricsOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTransferButton() {
    return IconButton(
      icon:
          Icon(Icons.sensors_rounded, color: _currentPalette.accent, size: 22),
      onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
    );
  }

  Widget _buildDiscoveryDrawer() {
    return Container(
      width: 300,
      color: _currentPalette.background.withValues(alpha: 0.95),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "AURUM CONNECT",
                style: TextStyle(
                  color: _currentPalette.accent,
                  letterSpacing: 4,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                "Dispositivos cercanos con Aurum abierto",
                style: TextStyle(
                  color: _currentPalette.accent.withValues(alpha: 0.5),
                  fontSize: 10,
                ),
              ),
              const SizedBox(height: 40),
              Expanded(
                child: StreamBuilder<List<DiscoveredDevice>>(
                  stream: _transferService?.devicesStream,
                  builder: (context, snapshot) {
                    final devices = snapshot.data ?? [];
                    if (devices.isEmpty) {
                      return Center(
                        child: Text(
                          "Buscando...",
                          style: TextStyle(
                            color:
                                _currentPalette.accent.withValues(alpha: 0.2),
                            fontSize: 12,
                          ),
                        ),
                      );
                    }
                    return ListView.builder(
                      itemCount: devices.length,
                      itemBuilder: (context, index) {
                        final device = devices[index];
                        return _buildDeviceTile(device);
                      },
                    );
                  },
                ),
              ),
              _buildTransferProgress(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeviceTile(DiscoveredDevice device) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Platform.isWindows ? Icons.laptop_windows : Icons.smartphone,
        color: _currentPalette.accent,
      ),
      title: Text(
        device.name,
        style: TextStyle(color: _currentPalette.accent, fontSize: 14),
      ),
      subtitle: Text(
        device.ipAddress,
        style: TextStyle(
          color: _currentPalette.accent.withValues(alpha: 0.4),
          fontSize: 10,
        ),
      ),
      onTap: () {
        if (_currentSong != null) {
          _transferService?.sendFile(device, File(_currentSong!.data));
        }
      },
    );
  }

  Widget _buildTransferProgress() {
    return StreamBuilder<double>(
      stream: _transferService?.progressStream,
      builder: (context, snapshot) {
        final progress = snapshot.data ?? 0.0;
        if (progress <= 0 || progress >= 1) return const SizedBox.shrink();
        return Column(
          children: [
            LinearProgressIndicator(
              value: progress,
              backgroundColor: _currentPalette.accent.withValues(alpha: 0.1),
              color: _currentPalette.accent,
            ),
            const SizedBox(height: 8),
            Text("Transfiriendo...",
                style: TextStyle(color: _currentPalette.accent, fontSize: 10)),
          ],
        );
      },
    );
  }

  void _handleFileDrop(String path) {
    // Si estamos en Windows, podrías abrir un modal para seleccionar a qué
    // dispositivo Android enviar el archivo detectado por _transferService
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Archivo detectado: $path. Listo para enviar.')),
    );
  }

  Widget _buildSplashScreenOverlay() {
    return AnimatedBuilder(
      animation: _splashController,
      builder: (context, child) {
        return Opacity(
          opacity: _splashOpacityAnimation.value,
          child: Container(
            color: _currentPalette.background,
            width: double.infinity,
            height: double.infinity,
            child: Center(
              child: ShaderMask(
                shaderCallback: (bounds) {
                  return LinearGradient(
                    colors: [
                      _palettes[1].accent, // CYBER
                      _palettes[3].accent, // ESMERALDA
                      _palettes[2].accent, // VINOTINTO
                      _palettes[5].accent, // MEDIANOCHE
                      _palettes[0].accent, // AURUM
                    ],
                    stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
                    begin: Alignment(
                      -3.0 + (_splashTextAnimation.value * 6.0),
                      0.0,
                    ),
                    end: Alignment(
                      -1.0 + (_splashTextAnimation.value * 6.0),
                      0.0,
                    ),
                  ).createShader(bounds);
                },
                child: const Text(
                  'AURUM',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 42,
                    letterSpacing: 24,
                    fontWeight: FontWeight.w200,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLyricsOverlay() {
    return Positioned.fill(
      child: GestureDetector(
        onScaleUpdate: (details) {
          // Si el usuario usa 2 dedos, cerramos el modal de letras
          if (details.pointerCount >= 2) {
            setState(() => _showLyrics = false);
          }
        },
        // Bloqueamos gestos de un dedo para que no lleguen al fondo (volumen/seek)
        behavior: HitTestBehavior.opaque,
        child: Container(
          color: _currentPalette.background.withValues(alpha: 0.92),
          child: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 80),
                Text(
                  "LETRAS",
                  style: TextStyle(
                    color: _currentPalette.accent,
                    fontSize: 12,
                    letterSpacing: 8,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 40),
                Expanded(
                  child: SingleChildScrollView(
                    physics: _pointerCount > 1
                        ? const NeverScrollableScrollPhysics() // Desactiva el scroll si hay 2 dedos
                        : const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: Text(
                        _isFetchingLyrics
                            ? "Buscando en el archivo..."
                            : (_currentLyrics ??
                                "No se encontraron letras disponibles."),
                        key: ValueKey(_currentLyrics),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _currentPalette.accent.withValues(alpha: 0.9),
                          fontSize: 18,
                          height: 1.8,
                          fontWeight: FontWeight.w300,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Column(
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: _currentPalette.accent.withValues(alpha: 0.5),
                          size: 40,
                        ),
                        onPressed: () => setState(() => _showLyrics = false),
                      ),
                      Text(
                        "CERRAR",
                        style: TextStyle(
                          color: _currentPalette.accent.withValues(alpha: 0.5),
                          fontSize: 10,
                          letterSpacing: 2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVolumeOverlay() {
    return AnimatedOpacity(
      opacity: _showVolumeIndicator ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 200),
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 20),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.volume_up,
                color: _currentPalette.accent,
                size: 14,
              ),
              const SizedBox(height: 10),
              Container(
                height: 150,
                width: 2,
                decoration: BoxDecoration(
                  color: _currentPalette.accent.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(1),
                ),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    Container(
                      height: 150 * _volume,
                      width: 2,
                      color: _currentPalette.accent,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Renderiza la vista de datos. Gestionado por AnimatedBuilder para evitar reconstrucciones totales.
  Widget _buildLibraryLayer() {
    return AnimatedBuilder(
      animation: _libraryOpacityAnimation,
      builder: (context, child) {
        if (_libraryOpacityAnimation.value < 0.01) {
          return const SizedBox.shrink();
        }
        return Positioned.fill(
          child: Opacity(
            opacity: _libraryOpacityAnimation.value,
            child: LibraryView(
              songsFuture: _songsFuture,
              onSongSelect: _playSong,
              isPinching: _pointerCount > 1,
              palette: _currentPalette,
              likedSongs: _likedSongs,
              playlists: _playlists,
              onLike: _toggleLike,
              onCreatePlaylist: _createPlaylist,
              onAddToPlaylist: _addToPlaylist,
              sortType: _sortType,
              orderType: _orderType,
              onSortChanged: (type, order) {
                setState(() {
                  _sortType = type;
                  _orderType = order;
                  _requestPermissionsAndLoad();
                });
              },
            ),
          ),
        );
      },
    );
  }

  /// Maneja el efecto de fuga de luz en los bordes físicos de la pantalla.
  Widget _buildBezelGlowLayer() {
    return AnimatedBuilder(
      animation: _expansionProgress,
      builder: (context, child) {
        if (_expansionProgress.value == 0.0) return const SizedBox.shrink();

        final double opacity = Curves.easeIn.transform(
          _expansionProgress.value,
        );

        return Opacity(
          opacity: opacity,
          child: IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(
                  color: _currentPalette.secondary.withValues(alpha: 0.4),
                  width: 2.0, // Fuga de luz ultra delgada
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Renderiza el nodo de interacción principal. Contiene el vacío y su luz de borde.
  Widget _buildCentralNodeLayer() {
    return AnimatedBuilder(
      animation: Listenable.merge([_transitionController, _breatheController]),
      builder: (context, child) {
        if (_voidOpacityAnimation.value <= 0.01) return const SizedBox.shrink();

        // La animación de respiración impulsa la rotación del gradiente de energía
        final double rotationAngle = _glowMode == GlowMode.rotatorio
            ? _breatheAnimation.value * 2 * pi
            : 0.0;

        // Reactividad basada en reproducción: si suena, el pulso es más intenso
        final double reactivity = _isPlaying ? 1.2 : 1.0;

        // Micro-modulaciones para el pulso de intensidad
        double basePulse = 0.7 + (_breatheAnimation.value * 0.3);
        if (_isPlaying) {
          // Añade una sutil fluctuación continua basada en el tiempo/posición
          // Usando una onda sinusoidal para una oscilación suave
          double flicker = sin(_audioPlayer.position.inMilliseconds / 200.0) *
              0.1; // Ajusta 200.0 para velocidad, 0.1 para intensidad
          basePulse += flicker;
        }
        final double pulseAlpha = (basePulse.clamp(0.0, 1.0) * reactivity);
        final double fadingAlpha =
            (pulseAlpha * _voidOpacityAnimation.value).clamp(0.0, 1.0);

        final shape = _showCoverOnHome && _currentSong != null
            ? BoxShape.rectangle
            : BoxShape.circle;
        final borderRadius =
            shape == BoxShape.rectangle ? BorderRadius.circular(20) : null;

        return Transform.scale(
          scale: _voidScaleAnimation.value,
          child: Opacity(
            opacity: _voidOpacityAnimation.value,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 1. El Anillo de Energía (Capa de Fondo)
                Transform.rotate(
                  angle: rotationAngle,
                  child: Container(
                    width: _centralVoidSize + 6.0,
                    height: _centralVoidSize + 6.0,
                    decoration: BoxDecoration(
                      shape: shape,
                      borderRadius: borderRadius,
                      gradient: SweepGradient(
                        colors: [
                          _currentPalette.secondary.withValues(
                            alpha: fadingAlpha *
                                (0.8 + 0.2 * _breatheAnimation.value),
                          ),
                          _currentPalette.accent
                              .withValues(alpha: fadingAlpha * 0.2),
                          _currentPalette.secondary.withValues(
                            alpha: fadingAlpha *
                                (0.5 + 0.5 * (1 - _breatheAnimation.value)),
                          ),
                          const Color(0xFF8B0000).withValues(
                            alpha: fadingAlpha * 0.4,
                          ), // Blood undertone
                          _currentPalette.secondary.withValues(
                            alpha: fadingAlpha * (0.9 * reactivity),
                          ),
                        ],
                        stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _currentPalette.accent.withValues(
                            alpha: fadingAlpha * 0.15,
                          ),
                          blurRadius: _glowMode == GlowMode.pulsante
                              ? 20.0 + (20.0 * _breatheAnimation.value)
                              : 30.0,
                          spreadRadius: 2.0,
                        ),
                      ],
                    ),
                  ),
                ),

                // 2. El Vacío Absoluto (Capa Frontal)
                Container(
                  width: _centralVoidSize,
                  height: _centralVoidSize,
                  decoration: BoxDecoration(
                    color: _currentPalette.background,
                    shape: shape,
                    borderRadius: borderRadius,
                  ),
                  child: ClipRRect(
                    borderRadius: borderRadius ?? BorderRadius.zero,
                    child: Stack(
                      children: [
                        if (_showCoverOnHome && _currentSong != null)
                          Opacity(
                            opacity: 0.4,
                            child: QueryArtworkWidget(
                              id: _currentSong!.id,
                              type: ArtworkType.AUDIO,
                              artworkWidth: _centralVoidSize,
                              artworkHeight: _centralVoidSize,
                              artworkFit: BoxFit.cover,
                              nullArtworkWidget: const SizedBox.shrink(),
                            ),
                          ),
                        Center(child: _buildVoidHUD()),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Muestra los metadatos o el progreso de búsqueda dentro del vacío central.
  Widget _buildVoidHUD() {
    if (_currentSong == null) return const SizedBox.shrink();

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_seekFeedback.isNotEmpty) ...[
            Text(
              _seekFeedback,
              style: TextStyle(
                color: _currentPalette.accent.withValues(alpha: 0.8),
                fontSize: 18,
                letterSpacing: 2,
                fontFamily: 'Inter',
                fontWeight: FontWeight.w300,
              ),
            ),
            const SizedBox(height: 15),
            // Espectrograma visual durante el Seeking
            SizedBox(
              height: 40,
              width: 200,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(20, (index) {
                  // Generar alturas pseudo-aleatorias basadas en el tiempo de seek para simular frecuencia
                  double heightFactor = (index * 7.0 +
                          (_audioPlayer.position.inMilliseconds / 100)) %
                      30;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    width: 3,
                    height: 5 + heightFactor,
                    decoration: BoxDecoration(
                      color: _currentPalette.accent.withValues(
                        alpha: 0.3 + (index / 20 * 0.5),
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  );
                }),
              ),
            ),
          ] else ...[
            Icon(
              _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: _currentPalette.accent.withValues(alpha: 0.2),
              size: 40,
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 30),
              child: Text(
                _currentSong!.title.toUpperCase(),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _currentPalette.accent,
                  fontSize: 14,
                  letterSpacing: 2,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              (_currentSong!.artist ?? "DESCONOCIDO").toUpperCase(),
              style: TextStyle(
                color: _currentPalette.accent.withValues(alpha: 0.5),
                fontSize: 10,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 20),
            _buildPlaybackControls(),
          ],
        ],
      ),
    );
  }

  Widget _buildPlaybackControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildModeButton(PlaybackMode.lineal, Icons.reorder_rounded),
        const SizedBox(width: 12),
        _buildModeButton(PlaybackMode.aleatorio, Icons.shuffle_rounded),
        const SizedBox(width: 12),
        _buildModeButton(PlaybackMode.algoritmico, Icons.psychology_rounded),
        const SizedBox(width: 15),
        GestureDetector(
          onTap: () => _showAddToPlaylistDialog(_currentSong!),
          child: Icon(Icons.playlist_add_rounded,
              color: _currentPalette.accent, size: 26),
        ),
        const SizedBox(width: 15),
        GestureDetector(
          onTap: () => setState(() => _showLyrics = !_showLyrics),
          child: Icon(
            _showLyrics ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
            color: _currentPalette.accent
                .withValues(alpha: _showLyrics ? 1.0 : 0.4),
            size: 24,
          ),
        ),
        const SizedBox(width: 15),
        GestureDetector(
          onTap: () => _toggleLike(_currentSong!.id),
          child: Icon(
            _likedSongs.contains(_currentSong!.id)
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            color: _currentPalette.accent,
            size: 26,
          ),
        ),
      ],
    );
  }

  void _showAddToPlaylistDialog(SongModel song) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _currentPalette.background,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (context) => Container(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("AÑADIR A PLAYLIST",
                style: TextStyle(
                    color: _currentPalette.accent,
                    letterSpacing: 2,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),
            if (_playlists.isEmpty)
              Text("No tienes playlists creadas",
                  style: TextStyle(
                      color: _currentPalette.accent.withValues(alpha: 0.5))),
            ..._playlists.keys.map((name) => ListTile(
                  title: Text(name,
                      style: TextStyle(color: _currentPalette.accent)),
                  leading: Icon(Icons.playlist_play_rounded,
                      color: _currentPalette.accent),
                  onTap: () {
                    _addToPlaylist(name, song.id);
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text("Añadido a $name"),
                      backgroundColor: _currentPalette.accent,
                    ));
                  },
                )),
            const SizedBox(height: 20),
            TextButton.icon(
              onPressed: () {
                Navigator.pop(context);
                _showCreatePlaylistDialog();
              },
              icon: Icon(Icons.add, color: _currentPalette.accent),
              label: Text("NUEVA PLAYLIST",
                  style: TextStyle(color: _currentPalette.accent)),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildModeButton(PlaybackMode mode, IconData icon) {
    final isActive = _playbackMode == mode;
    return GestureDetector(
      onTap: () async {
        setState(() => _playbackMode = mode);
        final prefs = await SharedPreferences.getInstance();
        prefs.setInt('playback_mode', mode.index);
      },
      child: Icon(
        icon,
        color: _currentPalette.accent.withValues(alpha: isActive ? 1.0 : 0.2),
        size: 22,
      ),
    );
  }

  Widget _buildConfigButton() {
    return GestureDetector(
      onTap: _showSettings,
      child: Icon(Icons.tune_rounded, color: _currentPalette.accent, size: 22),
    );
  }

  void _showCreatePlaylistDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _currentPalette.background,
        title: Text("Nueva Playlist",
            style: TextStyle(color: _currentPalette.accent)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: _currentPalette.accent),
          decoration: InputDecoration(
              hintText: "Nombre de la lista",
              hintStyle: TextStyle(
                  color: _currentPalette.accent.withValues(alpha: 0.3))),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("CANCELAR")),
          TextButton(
              onPressed: () {
                _createPlaylist(controller.text);
                Navigator.pop(context);
              },
              child: Text("CREAR",
                  style: TextStyle(color: _currentPalette.accent))),
        ],
      ),
    );
  }

  void _showSettings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _currentPalette.background,
      barrierColor: Colors.black54,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "CONFIGURACIÓN",
                style: TextStyle(
                  color: _currentPalette.accent,
                  letterSpacing: 4,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 40),
              _buildToggle("Mostrar portada en inicio", _showCoverOnHome,
                  (val) {
                setState(() => _showCoverOnHome = val);
                setModalState(() {});
                SharedPreferences.getInstance()
                    .then((p) => p.setBool('show_cover', val));
              }),
              _buildToggle("Color acentuado adaptativo", _adaptiveAccent,
                  (val) {
                setState(() => _adaptiveAccent = val);
                setModalState(() {});
                SharedPreferences.getInstance()
                    .then((p) => p.setBool('adaptive_accent', val));
              }),
              const SizedBox(height: 20),
              _buildFolderManager(setModalState),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerLeft,
                child: Text("ANIMACIÓN DE BRILLO",
                    style: TextStyle(
                        color: _currentPalette.accent,
                        fontSize: 10,
                        letterSpacing: 2)),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: GlowMode.values
                    .map((mode) => ChoiceChip(
                          label: Text(mode.name.toUpperCase(),
                              style: const TextStyle(fontSize: 10)),
                          selected: _glowMode == mode,
                          onSelected: (val) {
                            setState(() => _glowMode = mode);
                            setModalState(() {});
                            SharedPreferences.getInstance()
                                .then((p) => p.setInt('glow_mode', mode.index));
                          },
                        ))
                    .toList(),
              ),
              const SizedBox(height: 30),
              Align(
                alignment: Alignment.centerLeft,
                child: Text("TEMAS",
                    style: TextStyle(
                        color: _currentPalette.accent,
                        fontSize: 10,
                        letterSpacing: 2)),
              ),
              const SizedBox(height: 15),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 20,
                runSpacing: 20,
                children: _palettes.asMap().entries.map((entry) {
                  final index = entry.key;
                  final p = entry.value;
                  return GestureDetector(
                    onTap: () {
                      setState(() => _currentPalette = p);
                      _saveTheme(index);
                      Navigator.pop(context);
                    },
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: p.background,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: p.accent,
                          width: _currentPalette == p ? 3 : 1,
                        ),
                      ),
                      child: Icon(Icons.palette, color: p.accent, size: 20),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 30),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFolderManager(StateSetter setModalState) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("CARPETAS DE MÚSICA (WINDOWS)",
            style: TextStyle(
                color: _currentPalette.accent, fontSize: 10, letterSpacing: 2)),
        const SizedBox(height: 10),
        ..._extraFolders.map((path) => ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(path,
                  style: TextStyle(
                      color: _currentPalette.accent.withValues(alpha: 0.7),
                      fontSize: 12),
                  overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                icon: const Icon(Icons.remove_circle_outline,
                    color: Colors.redAccent, size: 18),
                onPressed: () async {
                  setState(() => _extraFolders.remove(path));
                  setModalState(() {});
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setStringList('extra_folders', _extraFolders);
                  _requestPermissionsAndLoad();
                },
              ),
            )),
        TextButton.icon(
          onPressed: () => _showAddFolderDialog(setModalState),
          icon: Icon(Icons.add, color: _currentPalette.accent, size: 18),
          label: Text("AGREGAR CARPETA",
              style: TextStyle(color: _currentPalette.accent, fontSize: 12)),
        ),
      ],
    );
  }

  void _showAddFolderDialog(StateSetter setModalState) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _currentPalette.background,
        title: Text("Ruta de carpeta",
            style: TextStyle(color: _currentPalette.accent, fontSize: 16)),
        content: TextField(
          controller: controller,
          style: TextStyle(color: _currentPalette.accent),
          decoration: InputDecoration(
              hintText: "Ej: C:\\Musica",
              hintStyle: TextStyle(
                  color: _currentPalette.accent.withValues(alpha: 0.3))),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("CANCELAR")),
          TextButton(
            onPressed: () async {
              if (controller.text.isNotEmpty) {
                setState(() => _extraFolders.add(controller.text));
                setModalState(() {});
                final prefs = await SharedPreferences.getInstance();
                await prefs.setStringList('extra_folders', _extraFolders);
                _requestPermissionsAndLoad();
              }
              Navigator.pop(context);
            },
            child: Text("AGREGAR",
                style: TextStyle(color: _currentPalette.accent)),
          ),
        ],
      ),
    );
  }

  Widget _buildToggle(String title, bool value, Function(bool) onChanged) {
    return SwitchListTile(
      title: Text(title,
          style: TextStyle(color: _currentPalette.accent, fontSize: 14)),
      value: value,
      activeTrackColor: _currentPalette.accent,
      onChanged: onChanged,
      contentPadding: EdgeInsets.zero,
    );
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return "$minutes:$seconds";
  }

  /// Posiciona el logo 'AURUM' en la parte inferior de la pantalla.
  Widget _buildBrandingAnchor() {
    return Positioned(
      bottom: 20,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: _isLibraryOpen,
        child: Text(
          'AURUM',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _currentPalette.accent.withValues(alpha: 0.8),
            letterSpacing: 12,
            fontSize: 14,
            fontWeight: FontWeight.w300,
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// UI COMPONENTS
// -----------------------------------------------------------------------------

enum LibraryFilter { canciones, artistas, albumes, playlists }

class LibraryView extends StatefulWidget {
  final Future<List<SongModel>>? songsFuture;
  final Function(SongModel) onSongSelect;
  final bool isPinching;
  final AurumPalette palette;
  final Set<int> likedSongs;
  final Map<String, List<int>> playlists;
  final SongSortType sortType;
  final OrderType orderType;
  final Function(int) onLike;
  final Function(String) onCreatePlaylist;
  final Function(String, int) onAddToPlaylist;
  final Function(SongSortType, OrderType) onSortChanged;

  const LibraryView({
    super.key,
    required this.songsFuture,
    required this.onSongSelect,
    required this.isPinching,
    required this.palette,
    required this.likedSongs,
    required this.playlists,
    required this.sortType,
    required this.orderType,
    required this.onLike,
    required this.onCreatePlaylist,
    required this.onAddToPlaylist,
    required this.onSortChanged,
  });

  @override
  State<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends State<LibraryView> {
  LibraryFilter _activeFilter = LibraryFilter.canciones;
  String _searchQuery = "";
  String? _viewingPlaylist;

  Widget _buildFilterChip(String label, LibraryFilter filter) {
    final bool isActive = _activeFilter == filter;
    return GestureDetector(
      onTap: () => setState(() => _activeFilter = filter),
      child: Text(
        label,
        style: TextStyle(
          color: widget.palette.accent.withValues(alpha: isActive ? 1.0 : 0.3),
          fontSize: 10,
          letterSpacing: 3,
          fontWeight: isActive ? FontWeight.bold : FontWeight.w300,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Color primaryColor = widget.palette.accent;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 60),
            Text(
              "BIBLIOTECA",
              style: TextStyle(
                color: primaryColor,
                fontSize: 12,
                letterSpacing: 4,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildFilterChip("CANCIONES", LibraryFilter.canciones),
                        const SizedBox(width: 20),
                        _buildFilterChip("ARTISTAS", LibraryFilter.artistas),
                        const SizedBox(width: 20),
                        _buildFilterChip("ÁLBUMES", LibraryFilter.albumes),
                        const SizedBox(width: 20),
                        _buildFilterChip("PLAYLISTS", LibraryFilter.playlists),
                      ],
                    ),
                  ),
                ),
                _buildSortIcon(),
              ],
            ),
            const SizedBox(height: 15),
            Container(
              height: 40,
              decoration: BoxDecoration(
                color: primaryColor.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
              ),
              child: TextField(
                onChanged: (val) =>
                    setState(() => _searchQuery = val.toLowerCase()),
                style: TextStyle(color: primaryColor, fontSize: 13),
                cursorColor: primaryColor,
                decoration: InputDecoration(
                  hintText: "Buscar...",
                  hintStyle: TextStyle(
                      color: primaryColor.withValues(alpha: 0.3), fontSize: 13),
                  prefixIcon: Icon(Icons.search_rounded,
                      color: primaryColor.withValues(alpha: 0.3), size: 18),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
            const SizedBox(height: 25),
            Expanded(
              child: FutureBuilder<List<SongModel>>(
                future: widget.songsFuture,
                builder: (context, item) {
                  if (item.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (item.data == null || item.data!.isEmpty) {
                    return const Text("NO SE ENCONTRARON PISTAS");
                  }

                  return AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    switchInCurve: Curves.easeInOutCubic,
                    switchOutCurve: Curves.easeInOutCubic,
                    transitionBuilder:
                        (Widget child, Animation<double> animation) {
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.02),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: _buildFilteredList(item.data!, primaryColor),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSortIcon() {
    return PopupMenuButton<dynamic>(
      icon: Icon(Icons.sort_rounded, color: widget.palette.accent, size: 18),
      color: widget.palette.background,
      onSelected: (val) {
        if (val is SongSortType) {
          widget.onSortChanged(val, widget.orderType);
        } else if (val == "toggle_order") {
          final newOrder = widget.orderType == OrderType.ASC_OR_SMALLER
              ? OrderType.values.last
              : OrderType.ASC_OR_SMALLER;
          widget.onSortChanged(widget.sortType, newOrder);
        }
      },
      itemBuilder: (context) => [
        _buildSortItem("Alfabético", SongSortType.TITLE,
            widget.sortType == SongSortType.TITLE),
        _buildSortItem("Fecha", SongSortType.DATE_ADDED,
            widget.sortType == SongSortType.DATE_ADDED),
        _buildSortItem("Duración", SongSortType.DURATION,
            widget.sortType == SongSortType.DURATION),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: "toggle_order",
          child: Row(
            children: [
              Icon(
                widget.orderType == OrderType.ASC_OR_SMALLER
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded, // Corregido el enum
                size: 14,
                color: widget.palette.accent,
              ),
              const SizedBox(width: 10),
              Text(
                widget.orderType == OrderType.ASC_OR_SMALLER
                    ? "Ascendente"
                    : "Descendente",
                style: TextStyle(color: widget.palette.accent, fontSize: 12),
              ),
            ],
          ),
        ),
      ],
    );
  }

  PopupMenuItem<SongSortType> _buildSortItem(
      String text, SongSortType type, bool isSelected) {
    return PopupMenuItem(
      value: type,
      child: Row(
        children: [
          if (isSelected)
            Icon(Icons.check_rounded, size: 14, color: widget.palette.accent),
          if (isSelected) const SizedBox(width: 10),
          Text(text,
              style: TextStyle(color: widget.palette.accent, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildFilteredList(List<SongModel> data, Color primaryColor) {
    if (_viewingPlaylist != null) {
      List<SongModel> playlistSongs;
      if (_viewingPlaylist == "Me Gusta") {
        playlistSongs =
            data.where((s) => widget.likedSongs.contains(s.id)).toList();
      } else {
        playlistSongs = data
            .where((s) =>
                widget.playlists[_viewingPlaylist!]?.contains(s.id) ?? false)
            .toList();
      }

      return Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(Icons.arrow_back_rounded, color: primaryColor),
                onPressed: () => setState(() => _viewingPlaylist = null),
              ),
              Text(_viewingPlaylist!.toUpperCase(),
                  style: TextStyle(
                      color: primaryColor,
                      letterSpacing: 2,
                      fontWeight: FontWeight.bold)),
            ],
          ),
          Expanded(
            child: ListView.builder(
              cacheExtent: 600,
              physics: const BouncingScrollPhysics(),
              itemCount: playlistSongs.length,
              itemBuilder: (context, i) =>
                  _buildSongTile(playlistSongs[i], primaryColor),
            ),
          ),
        ],
      );
    }

    // Filtrado por búsqueda
    final filteredData = data.where((song) {
      final title = song.title.toLowerCase();
      final artist = (song.artist ?? "").toLowerCase();
      return title.contains(_searchQuery) || artist.contains(_searchQuery);
    }).toList();

    if (_activeFilter == LibraryFilter.canciones) {
      return ListView.builder(
        key: const ValueKey('lista_canciones'),
        cacheExtent: 600,
        physics: widget.isPinching
            ? const NeverScrollableScrollPhysics()
            : const BouncingScrollPhysics(),
        itemCount: filteredData.length,
        itemBuilder: (context, i) =>
            _buildSongTile(filteredData[i], primaryColor),
      );
    }

    if (_activeFilter == LibraryFilter.playlists) {
      return _buildPlaylistsView(data, primaryColor);
    }

    final grouped = groupBy(filteredData, (SongModel s) {
      return _activeFilter == LibraryFilter.artistas
          ? (s.artist ?? "ARTISTA DESCONOCIDO")
          : (s.album ?? "ÁLBUM DESCONOCIDO");
    });

    return ListView.builder(
      key: ValueKey('lista_${_activeFilter.name}'),
      cacheExtent: 600,
      physics: widget.isPinching
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      itemCount: grouped.keys.length,
      itemBuilder: (context, index) {
        final groupKey = grouped.keys.elementAt(index);
        final songs = grouped[groupKey]!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _activeFilter == LibraryFilter.artistas
                      ? Icons.person
                      : Icons.album_rounded,
                  color: primaryColor,
                  size: 14,
                ),
                const SizedBox(width: 8),
                Text(
                  groupKey.toUpperCase(),
                  style: TextStyle(
                    color: primaryColor,
                    fontSize: 10,
                    letterSpacing: 2,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            ...songs.map((song) => _buildSongTile(song, primaryColor)),
            Divider(
              color: primaryColor.withValues(alpha: 0.1),
              height: 20,
            ),
          ],
        );
      },
    );
  }

  Widget _buildPlaylistsView(List<SongModel> allSongs, Color primaryColor) {
    final liked =
        allSongs.where((s) => widget.likedSongs.contains(s.id)).toList();

    return ListView(
      physics: widget.isPinching
          ? const NeverScrollableScrollPhysics()
          : const BouncingScrollPhysics(),
      children: [
        _buildPlaylistTile("Crear nueva playlist", 0,
            Icons.add_circle_outline_rounded, primaryColor, () {
          final controller = TextEditingController();
          showDialog(
            context: context,
            builder: (context) => AlertDialog(
              backgroundColor: widget.palette.background,
              title: Text("Nombre de la Playlist",
                  style: TextStyle(color: primaryColor)),
              content: TextField(
                  controller: controller,
                  autofocus: true,
                  style: TextStyle(color: primaryColor)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("CANCELAR")),
                TextButton(
                    onPressed: () {
                      widget.onCreatePlaylist(controller.text);
                      Navigator.pop(context);
                    },
                    child: const Text("CREAR")),
              ],
            ),
          );
        }),
        _buildPlaylistTile(
            "Me Gusta", liked.length, Icons.favorite_rounded, primaryColor, () {
          setState(() => _viewingPlaylist = "Me Gusta");
        }),
        ...widget.playlists.keys.map((name) {
          final songs = allSongs
              .where((s) => widget.playlists[name]!.contains(s.id))
              .toList();
          return _buildPlaylistTile(
              name, songs.length, Icons.playlist_play_rounded, primaryColor,
              () {
            setState(() => _viewingPlaylist = name);
          });
        }),
      ],
    );
  }

  Widget _buildPlaylistTile(
      String title, int count, IconData icon, Color color, VoidCallback onTap) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 45,
        height: 45,
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8)),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(title,
          style: TextStyle(color: color.withValues(alpha: 0.9), fontSize: 16)),
      subtitle: Text("$count pistas",
          style: TextStyle(color: color.withValues(alpha: 0.4), fontSize: 12)),
      contentPadding: EdgeInsets.zero,
    );
  }

  Widget _buildSongTile(SongModel song, Color primaryColor) {
    return GestureDetector(
      onTap: () => widget.onSongSelect(song),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 25.0),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: QueryArtworkWidget(
                key: ValueKey('art_${song.id}'),
                id: song.id,
                type: ArtworkType.AUDIO,
                artworkWidth: 45,
                artworkHeight: 45,
                artworkBorder: BorderRadius.zero,
                keepOldArtwork: true,
                nullArtworkWidget: Container(
                  width: 45,
                  height: 45,
                  color: Colors.white10,
                  child: Icon(
                    Icons.music_note,
                    color: primaryColor.withValues(alpha: 0.5),
                    size: 20,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: primaryColor.withValues(alpha: 0.9),
                      fontSize: 16,
                      fontWeight: FontWeight.w300,
                    ),
                  ),
                  Text(
                    (song.artist ?? "ARTISTA DESCONOCIDO").toUpperCase(),
                    style: TextStyle(
                      color: primaryColor.withValues(alpha: 0.4),
                      fontSize: 10,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
            ),
            GestureDetector(
              onTap: () => widget.onLike(song.id),
              child: Icon(
                widget.likedSongs.contains(song.id)
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: primaryColor.withValues(alpha: 0.5),
                size: 18,
              ),
            ),
            const SizedBox(width: 15),
            Icon(
              Icons.play_arrow_rounded,
              color: primaryColor.withValues(alpha: 0.7),
              size: 24,
            ),
          ],
        ),
      ),
    );
  }
}
