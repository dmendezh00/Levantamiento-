import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const ApuestasApp());

// ───────────────────────── Parámetros ─────────────────────────
const int maxGoles = 10;
const double ventajaMin = 0.05; // solo apostar si VE > 5 %
const double fraccionKelly = 0.25; // Kelly al 25 %
const double apuestaMax = 0.05; // máximo 5 % del banco por apuesta

enum Deporte {
  futbol('Fútbol', Icons.sports_soccer),
  baloncesto('Baloncesto', Icons.sports_basketball),
  tenis('Tenis', Icons.sports_tennis);

  const Deporte(this.nombre, this.icono);
  final String nombre;
  final IconData icono;
}

// ───────────────────────── Datos ─────────────────────────
/// En tenis: local = ganador, visitante = perdedor, gl = 1, gv = 0.
class Partido {
  final DateTime fecha;
  final String local;
  final String visitante;
  final int gl;
  final int gv;

  Partido(this.fecha, this.local, this.visitante, this.gl, this.gv);

  String toCsv() =>
      '${fecha.toIso8601String().substring(0, 10)},$local,$visitante,$gl,$gv';

  static Partido? fromCsv(String linea, Deporte d) {
    final c = linea.split(RegExp(r'[,;\t]')).map((s) => s.trim()).toList();
    if (c.length < 3) return null;
    final f = DateTime.tryParse(c[0]);
    if (f == null || c[1].isEmpty || c[2].isEmpty || c[1] == c[2]) return null;
    if (d == Deporte.tenis) return Partido(f, c[1], c[2], 1, 0);
    if (c.length < 5) return null;
    final gl = int.tryParse(c[3]);
    final gv = int.tryParse(c[4]);
    if (gl == null || gv == null) return null;
    return Partido(f, c[1], c[2], gl, gv);
  }
}

// ───────────────────────── Utilidades ─────────────────────────
double _erf(double x) {
  final s = x < 0 ? -1.0 : 1.0;
  x = x.abs();
  const a1 = 0.254829592,
      a2 = -0.284496736,
      a3 = 1.421413741,
      a4 = -1.453152027,
      a5 = 1.061405429,
      p = 0.3275911;
  final t = 1 / (1 + p * x);
  final y =
      1 - (((((a5 * t + a4) * t) + a3) * t + a2) * t + a1) * t * math.exp(-x * x);
  return s * y;
}

/// Probabilidad acumulada de la normal estándar.
double phi(double x) => 0.5 * (1 + _erf(x / math.sqrt2));

double _poisson(int k, double lam) {
  var f = 1.0;
  for (var i = 2; i <= k; i++) {
    f *= i;
  }
  return math.exp(-lam) * math.pow(lam, k) / f;
}

// ───────────────────────── Modelos ─────────────────────────
abstract class Modelo {
  List<String> get equipos;
  String get resumen;
  List<MapEntry<String, String>> ranking();
}

/// Fuerza de ataque/defensa + ventaja de local (fútbol y baloncesto).
class ModeloPuntos extends Modelo {
  final Map<String, double> ataque;
  final Map<String, double> defensa;
  final double localia;
  final double sdMargen;
  final double sdTotal;
  final bool esFutbol;

  ModeloPuntos(this.ataque, this.defensa, this.localia, this.sdMargen,
      this.sdTotal, this.esFutbol);

  @override
  List<String> get equipos => ataque.keys.toList()..sort();

  @override
  String get resumen => esFutbol
      ? 'Ventaja de local: ×${localia.toStringAsFixed(2)}'
      : 'Ventaja de local: ×${localia.toStringAsFixed(3)}  ·  '
          'Desv. del margen: ${sdMargen.toStringAsFixed(1)} pts';

  @override
  List<MapEntry<String, String>> ranking() {
    final eq = equipos
      ..sort((a, b) =>
          (ataque[b]! / defensa[b]!).compareTo(ataque[a]! / defensa[a]!));
    final dm = defensa.values.reduce((a, b) => a + b) / defensa.length;
    return [
      for (final e in eq)
        MapEntry(e,
            'Atq ${ataque[e]!.toStringAsFixed(2)}   Def ${(defensa[e]! / dm).toStringAsFixed(2)}')
    ];
  }

  static ModeloPuntos? ajustar(List<Partido> ps, {required bool esFutbol}) {
    if (ps.length < 10) return null;
    final vidaMedia = esFutbol ? 180.0 : 120.0;
    final hoy =
        ps.map((p) => p.fecha).reduce((a, b) => a.isAfter(b) ? a : b);
    final equipos = <String>{
      for (final p in ps) ...[p.local, p.visitante]
    }.toList();
    final w = [
      for (final p in ps)
        math.pow(0.5, hoy.difference(p.fecha).inDays / vidaMedia).toDouble()
    ];

    var at = {for (final e in equipos) e: 1.0};
    var de = {for (final e in equipos) e: 1.0};
    var loc = 1.1;

    for (var it = 0; it < 100; it++) {
      var n = {for (final e in equipos) e: 0.0};
      var d = {for (final e in equipos) e: 0.0};
      for (var i = 0; i < ps.length; i++) {
        final p = ps[i];
        final wi = w[i];
        n[p.local] = n[p.local]! + wi * p.gl;
        d[p.local] = d[p.local]! + wi * de[p.visitante]! * loc;
        n[p.visitante] = n[p.visitante]! + wi * p.gv;
        d[p.visitante] = d[p.visitante]! + wi * de[p.local]!;
      }
      at = {for (final e in equipos) e: d[e]! > 0 ? n[e]! / d[e]! : 1.0};
      final media = at.values.reduce((a, b) => a + b) / at.length;
      if (media > 0) {
        at = {for (final e in equipos) e: at[e]! / media};
      }

      n = {for (final e in equipos) e: 0.0};
      d = {for (final e in equipos) e: 0.0};
      for (var i = 0; i < ps.length; i++) {
        final p = ps[i];
        final wi = w[i];
        n[p.visitante] = n[p.visitante]! + wi * p.gl;
        d[p.visitante] = d[p.visitante]! + wi * at[p.local]! * loc;
        n[p.local] = n[p.local]! + wi * p.gv;
        d[p.local] = d[p.local]! + wi * at[p.visitante]!;
      }
      de = {for (final e in equipos) e: d[e]! > 0 ? n[e]! / d[e]! : 1.0};

      var nl = 0.0, dl = 0.0;
      for (var i = 0; i < ps.length; i++) {
        final p = ps[i];
        nl += w[i] * p.gl;
        dl += w[i] * at[p.local]! * de[p.visitante]!;
      }
      if (dl > 0 && nl > 0) loc = nl / dl;
    }

    // Dispersión real de margen y total (para baloncesto)
    var sw = 0.0, sm = 0.0, st = 0.0;
    for (var i = 0; i < ps.length; i++) {
      final p = ps[i];
      final lamL = at[p.local]! * de[p.visitante]! * loc;
      final lamV = at[p.visitante]! * de[p.local]!;
      final rm = (p.gl - p.gv) - (lamL - lamV);
      final rt = (p.gl + p.gv) - (lamL + lamV);
      sw += w[i];
      sm += w[i] * rm * rm;
      st += w[i] * rt * rt;
    }
    final sdM = math.max(math.sqrt(sm / sw), esFutbol ? 0.5 : 5.0);
    final sdT = math.max(math.sqrt(st / sw), esFutbol ? 0.5 : 8.0);

    return ModeloPuntos(at, de, loc, sdM, sdT, esFutbol);
  }

  double esperadoLocal(String l, String v) => ataque[l]! * defensa[v]! * localia;
  double esperadoVisit(String l, String v) => ataque[v]! * defensa[l]!;

  /// Fútbol: Poisson.
  Map<String, double> futbol(String l, String v) {
    final lamL = esperadoLocal(l, v);
    final lamV = esperadoVisit(l, v);
    var p1 = 0.0, px = 0.0, p2 = 0.0, over = 0.0;
    for (var i = 0; i <= maxGoles; i++) {
      for (var j = 0; j <= maxGoles; j++) {
        final p = _poisson(i, lamL) * _poisson(j, lamV);
        if (i > j) {
          p1 += p;
        } else if (i == j) {
          px += p;
        } else {
          p2 += p;
        }
        if (i + j > 2) over += p;
      }
    }
    return {'1': p1, 'X': px, '2': p2, 'mas': over, 'menos': 1 - over};
  }
}

/// Elo para tenis (K dinámico: jugadores nuevos se ajustan más rápido).
class ModeloElo extends Modelo {
  final Map<String, double> elo;
  final Map<String, int> jugados;

  ModeloElo(this.elo, this.jugados);

  @override
  List<String> get equipos => elo.keys.toList()..sort();

  @override
  String get resumen => 'Elo inicial 1500. +100 de diferencia ≈ 64 % de ganar.';

  @override
  List<MapEntry<String, String>> ranking() {
    final eq = equipos..sort((a, b) => elo[b]!.compareTo(elo[a]!));
    return [
      for (final e in eq)
        MapEntry(e, '${elo[e]!.toStringAsFixed(0)}  (${jugados[e]} partidos)')
    ];
  }

  static ModeloElo? ajustar(List<Partido> ps) {
    if (ps.length < 10) return null;
    final orden = [...ps]..sort((a, b) => a.fecha.compareTo(b.fecha));
    final elo = <String, double>{};
    final n = <String, int>{};
    for (final p in orden) {
      final ra = elo[p.local] ?? 1500.0;
      final rb = elo[p.visitante] ?? 1500.0;
      final ea = 1 / (1 + math.pow(10, (rb - ra) / 400));
      final ka = 250 / math.pow((n[p.local] ?? 0) + 5, 0.4);
      final kb = 250 / math.pow((n[p.visitante] ?? 0) + 5, 0.4);
      // local = ganador
      elo[p.local] = ra + ka * (1 - ea);
      elo[p.visitante] = rb - kb * (1 - ea);
      n[p.local] = (n[p.local] ?? 0) + 1;
      n[p.visitante] = (n[p.visitante] ?? 0) + 1;
    }
    return ModeloElo(elo, n);
  }

  double probGana(String a, String b) =>
      1 / (1 + math.pow(10, (elo[b]! - elo[a]!) / 400));
}

Modelo? ajustarModelo(Deporte d, List<Partido> ps) {
  switch (d) {
    case Deporte.futbol:
      return ModeloPuntos.ajustar(ps, esFutbol: true);
    case Deporte.baloncesto:
      return ModeloPuntos.ajustar(ps, esFutbol: false);
    case Deporte.tenis:
      return ModeloElo.ajustar(ps);
  }
}

// ───────────────────────── Datos demo ─────────────────────────
double _normal(math.Random r) {
  final u1 = 1 - r.nextDouble();
  final u2 = r.nextDouble();
  return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
}

List<Partido> datosDemo(Deporte d) {
  final r = math.Random(7);
  final out = <Partido>[];
  var fecha = DateTime.now().subtract(const Duration(days: 240));

  if (d == Deporte.tenis) {
    final nivel = {
      'Jugador A': 1900.0, 'Jugador B': 1820.0, 'Jugador C': 1760.0,
      'Jugador D': 1700.0, 'Jugador E': 1650.0, 'Jugador F': 1600.0,
      'Jugador G': 1560.0, 'Jugador H': 1500.0,
    };
    final nombres = nivel.keys.toList();
    for (var i = 0; i < 300; i++) {
      final a = nombres[r.nextInt(nombres.length)];
      var b = nombres[r.nextInt(nombres.length)];
      while (b == a) {
        b = nombres[r.nextInt(nombres.length)];
      }
      final pa = 1 / (1 + math.pow(10, (nivel[b]! - nivel[a]!) / 400));
      out.add(r.nextDouble() < pa
          ? Partido(fecha, a, b, 1, 0)
          : Partido(fecha, b, a, 1, 0));
      fecha = fecha.add(const Duration(hours: 18));
    }
    return out;
  }

  final esFutbol = d == Deporte.futbol;
  final Map<String, List<double>> fuerza = esFutbol
      ? {
          'Olimpia': [1.5, 0.7], 'Motagua': [1.35, 0.8],
          'Real España': [1.25, 0.9], 'Marathón': [1.05, 1.0],
          'Olancho': [1.0, 1.0], 'Génesis': [0.85, 1.15],
          'Victoria': [0.8, 1.2], 'Lobos UPNFM': [0.75, 1.25],
        }
      : {
          'Equipo 1': [1.06, 0.95], 'Equipo 2': [1.05, 0.98],
          'Equipo 3': [1.04, 0.99], 'Equipo 4': [1.02, 0.97],
          'Equipo 5': [0.99, 1.00], 'Equipo 6': [0.97, 1.03],
          'Equipo 7': [0.95, 1.05], 'Equipo 8': [0.94, 1.06],
        };

  int pois(double lam) {
    final l = math.exp(-lam);
    var k = 0;
    var p = 1.0;
    while (true) {
      p *= r.nextDouble();
      if (p <= l) return k;
      k++;
    }
  }

  for (var v = 0; v < 4; v++) {
    for (final l in fuerza.keys) {
      for (final vi in fuerza.keys) {
        if (l == vi) continue;
        int gl, gv;
        if (esFutbol) {
          gl = pois(fuerza[l]![0] * fuerza[vi]![1] * 1.3);
          gv = pois(fuerza[vi]![0] * fuerza[l]![1]);
        } else {
          gl = (112 * fuerza[l]![0] * fuerza[vi]![1] * 1.02 + 11 * _normal(r))
              .round();
          gv = (112 * fuerza[vi]![0] * fuerza[l]![1] + 11 * _normal(r)).round();
          if (gl == gv) {
            // prórroga
            if (r.nextBool()) {
              gl += 1 + r.nextInt(8);
            } else {
              gv += 1 + r.nextInt(8);
            }
          }
        }
        out.add(Partido(fecha, l, vi, gl, gv));
        fecha = fecha.add(const Duration(days: 1));
      }
    }
  }
  return out;
}

// ───────────────────────── App ─────────────────────────
class ApuestasApp extends StatelessWidget {
  const ApuestasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Apuestas Valor',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.green, useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: Colors.green,
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: const Inicio(),
    );
  }
}

class Inicio extends StatefulWidget {
  const Inicio({super.key});

  @override
  State<Inicio> createState() => _InicioState();
}

class _InicioState extends State<Inicio> {
  int tab = 0;
  Deporte deporte = Deporte.futbol;
  final Map<Deporte, List<Partido>> datos = {
    for (final d in Deporte.values) d: <Partido>[]
  };
  final Map<Deporte, Modelo?> modelos = {};
  bool cargando = true;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    final prefs = await SharedPreferences.getInstance();
    for (final d in Deporte.values) {
      final lista = prefs.getStringList('partidos_${d.name}') ?? [];
      datos[d] = lista
          .map((s) => Partido.fromCsv(s, d))
          .whereType<Partido>()
          .toList();
      modelos[d] = ajustarModelo(d, datos[d]!);
    }
    final ultimo = prefs.getString('deporte');
    for (final d in Deporte.values) {
      if (d.name == ultimo) deporte = d;
    }
    setState(() => cargando = false);
  }

  Future<void> _guardar(Deporte d) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
        'partidos_${d.name}', datos[d]!.map((p) => p.toCsv()).toList());
  }

  void actualizarPartidos(List<Partido> nuevos) {
    final d = deporte;
    setState(() {
      datos[d] = nuevos;
      modelos[d] = ajustarModelo(d, nuevos);
    });
    _guardar(d);
  }

  Future<void> cambiarDeporte(Deporte d) async {
    setState(() => deporte = d);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('deporte', d.name);
  }

  @override
  Widget build(BuildContext context) {
    final modelo = modelos[deporte];
    final paginas = [
      PaginaAnalizar(
          key: ValueKey('a_${deporte.name}'),
          deporte: deporte,
          modelo: modelo),
      PaginaPartidos(
          deporte: deporte,
          partidos: datos[deporte]!,
          onCambio: actualizarPartidos),
      PaginaRanking(modelo: modelo),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Apuestas Valor'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: SegmentedButton<Deporte>(
              showSelectedIcon: false,
              segments: [
                for (final d in Deporte.values)
                  ButtonSegment(
                      value: d, icon: Icon(d.icono), label: Text(d.nombre)),
              ],
              selected: {deporte},
              onSelectionChanged: (s) => cambiarDeporte(s.first),
            ),
          ),
        ),
      ),
      body: cargando
          ? const Center(child: CircularProgressIndicator())
          : paginas[tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.calculate), label: 'Analizar'),
          NavigationDestination(icon: Icon(Icons.list), label: 'Partidos'),
          NavigationDestination(
              icon: Icon(Icons.leaderboard), label: 'Ranking'),
        ],
      ),
    );
  }
}

// ───────────────────────── Página: Analizar ─────────────────────────
class Fila {
  final String nombre;
  final double prob;
  final String clave; // clave del campo de cuota
  Fila(this.nombre, this.prob, this.clave);
}

class PaginaAnalizar extends StatefulWidget {
  final Deporte deporte;
  final Modelo? modelo;
  const PaginaAnalizar({super.key, required this.deporte, required this.modelo});

  @override
  State<PaginaAnalizar> createState() => _PaginaAnalizarState();
}

class _PaginaAnalizarState extends State<PaginaAnalizar> {
  String? a;
  String? b;
  final Map<String, TextEditingController> _c = {};
  final banco = TextEditingController(text: '5000');
  List<Fila>? filas;
  String encabezado = '';
  List<String> clavesPrincipales = [];

  TextEditingController ctrl(String k) =>
      _c.putIfAbsent(k, () => TextEditingController());

  double? _num(String s) => double.tryParse(s.replaceAll(',', '.').trim());

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    banco.dispose();
    super.dispose();
  }

  bool get esTenis => widget.deporte == Deporte.tenis;

  @override
  Widget build(BuildContext context) {
    final m = widget.modelo;
    if (m == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Necesitas al menos 10 partidos de este deporte.\n\n'
            'Ve a "Partidos" y pega tu CSV o carga los datos demo.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final equipos = m.equipos;
    if (a != null && !equipos.contains(a)) a = null;
    if (b != null && !equipos.contains(b)) b = null;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(children: [
          Expanded(
              child: _selector(esTenis ? 'Jugador A' : 'Local', a, equipos,
                  (v) => setState(() {
                        a = v;
                        filas = null;
                      }))),
          const SizedBox(width: 12),
          Expanded(
              child: _selector(esTenis ? 'Jugador B' : 'Visitante', b, equipos,
                  (v) => setState(() {
                        b = v;
                        filas = null;
                      }))),
        ]),
        const SizedBox(height: 16),
        ..._camposCuotas(context),
        const SizedBox(height: 12),
        TextField(
          controller: banco,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Banco total (L)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(Icons.analytics),
          label: const Text('Calcular'),
          onPressed: () => _calcular(m),
        ),
        if (filas != null) ...[
          const SizedBox(height: 16),
          _tablaResultados(context),
        ],
        const SizedBox(height: 16),
        Text(
          'Ningún modelo garantiza ganancias. Apuesta solo lo que puedas '
          'perder. Si el modelo marca una ventaja enorme, desconfía: '
          'probablemente le falta información (lesiones, rotaciones, '
          'superficie, cansancio).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _campo(String clave, String etiqueta,
      {double ancho = 100, bool signo = false}) {
    return SizedBox(
      width: ancho,
      child: TextField(
        controller: ctrl(clave),
        keyboardType:
            TextInputType.numberWithOptions(decimal: true, signed: signo),
        decoration: InputDecoration(
          labelText: etiqueta,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  List<Widget> _camposCuotas(BuildContext context) {
    final t = Theme.of(context).textTheme.titleSmall;
    Widget fila(List<Widget> hijos) =>
        Wrap(spacing: 8, runSpacing: 8, children: hijos);

    switch (widget.deporte) {
      case Deporte.futbol:
        return [
          Text('Cuotas 1X2', style: t),
          const SizedBox(height: 8),
          fila([_campo('1', '1'), _campo('X', 'X'), _campo('2', '2')]),
          const SizedBox(height: 12),
          Text('Total de goles 2.5', style: t),
          const SizedBox(height: 8),
          fila([_campo('mas', 'Más 2.5'), _campo('menos', 'Menos 2.5')]),
        ];
      case Deporte.baloncesto:
        return [
          Text('Ganador (moneyline)', style: t),
          const SizedBox(height: 8),
          fila([_campo('ml1', 'Local'), _campo('ml2', 'Visitante')]),
          const SizedBox(height: 12),
          Text('Hándicap (línea del local, ej. -4.5)', style: t),
          const SizedBox(height: 8),
          fila([
            _campo('hlinea', 'Línea', signo: true),
            _campo('hl', 'Local'),
            _campo('hv', 'Visitante'),
          ]),
          const SizedBox(height: 12),
          Text('Total de puntos (ej. 220.5)', style: t),
          const SizedBox(height: 8),
          fila([
            _campo('tlinea', 'Línea'),
            _campo('mas', 'Más'),
            _campo('menos', 'Menos'),
          ]),
        ];
      case Deporte.tenis:
        return [
          Text('Cuotas ganador', style: t),
          const SizedBox(height: 8),
          fila([_campo('a', 'Jugador A'), _campo('b', 'Jugador B')]),
        ];
    }
  }

  String _linea(double x) {
    final s = x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toString();
    return x > 0 ? '+$s' : s;
  }

  void _calcular(Modelo m) {
    FocusScope.of(context).unfocus();
    if (a == null || b == null || a == b) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(esTenis
              ? 'Elige dos jugadores distintos'
              : 'Elige dos equipos distintos')));
      return;
    }
    final l = a!, v = b!;
    final out = <Fila>[];

    if (m is ModeloPuntos && widget.deporte == Deporte.futbol) {
      final p = m.futbol(l, v);
      encabezado = 'Goles esperados: ${m.esperadoLocal(l, v).toStringAsFixed(2)}'
          ' - ${m.esperadoVisit(l, v).toStringAsFixed(2)}';
      out.addAll([
        Fila('1', p['1']!, '1'),
        Fila('X', p['X']!, 'X'),
        Fila('2', p['2']!, '2'),
        Fila('Más 2.5', p['mas']!, 'mas'),
        Fila('Menos 2.5', p['menos']!, 'menos'),
      ]);
      clavesPrincipales = ['1', 'X', '2'];
    } else if (m is ModeloPuntos) {
      final pl = m.esperadoLocal(l, v);
      final pv = m.esperadoVisit(l, v);
      final mu = pl - pv;
      final muT = pl + pv;
      encabezado = 'Puntos esperados: ${pl.toStringAsFixed(1)} - '
          '${pv.toStringAsFixed(1)}  (margen ${_linea(double.parse(mu.toStringAsFixed(1)))}, '
          'total ${muT.toStringAsFixed(1)})';
      final pGana = phi(mu / m.sdMargen);
      out.addAll([
        Fila('Gana local', pGana, 'ml1'),
        Fila('Gana visit.', 1 - pGana, 'ml2'),
      ]);
      final h = _num(ctrl('hlinea').text);
      if (h != null) {
        final pc = phi((mu + h) / m.sdMargen);
        out.addAll([
          Fila('Local ${_linea(h)}', pc, 'hl'),
          Fila('Visit. ${_linea(-h)}', 1 - pc, 'hv'),
        ]);
      }
      final t = _num(ctrl('tlinea').text);
      if (t != null) {
        final po = 1 - phi((t - muT) / m.sdTotal);
        out.addAll([
          Fila('Más $t', po, 'mas'),
          Fila('Menos $t', 1 - po, 'menos'),
        ]);
      }
      clavesPrincipales = ['ml1', 'ml2'];
    } else if (m is ModeloElo) {
      final pa = m.probGana(l, v);
      encabezado = 'Elo: ${m.elo[l]!.toStringAsFixed(0)} vs '
          '${m.elo[v]!.toStringAsFixed(0)}';
      out.addAll([
        Fila('Gana $l', pa, 'a'),
        Fila('Gana $v', 1 - pa, 'b'),
      ]);
      clavesPrincipales = ['a', 'b'];
    }
    setState(() => filas = out);
  }

  Widget _selector(String etiqueta, String? valor, List<String> equipos,
      ValueChanged<String?> onChanged) {
    return InputDecorator(
      decoration: InputDecoration(
        labelText: etiqueta,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: valor,
          isExpanded: true,
          isDense: true,
          items: [
            for (final e in equipos)
              DropdownMenuItem(
                  value: e, child: Text(e, overflow: TextOverflow.ellipsis))
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _tablaResultados(BuildContext context) {
    final bk = _num(banco.text) ?? 0;
    String? margen;
    final cs = [for (final k in clavesPrincipales) _num(ctrl(k).text)];
    if (cs.every((c) => c != null && c > 1)) {
      final s = cs.fold<double>(0, (acc, c) => acc + 1 / c!);
      margen = ((s - 1) * 100).toStringAsFixed(1);
    }
    final verde = Colors.green.shade600;

    final tabla = <TableRow>[
      _fila(['Mercado', 'Modelo', 'Implíc.', 'VE', 'Apostar'], negrita: true),
    ];
    for (final f in filas!) {
      final cuota = _num(ctrl(f.clave).text);
      if (cuota == null || cuota <= 1) {
        tabla.add(_fila([f.nombre, _pct(f.prob), '-', '-', '-']));
        continue;
      }
      final ve = f.prob * cuota - 1;
      var monto = 0.0;
      if (ve >= ventajaMin) {
        final kelly = (f.prob * cuota - 1) / (cuota - 1);
        monto = bk * math.min(kelly * fraccionKelly, apuestaMax);
      }
      tabla.add(_fila(
        [
          f.nombre,
          _pct(f.prob),
          _pct(1 / cuota),
          _pct(ve),
          monto > 0 ? 'L ${monto.toStringAsFixed(0)}' : '-',
        ],
        color: monto > 0 ? verde : null,
      ));
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(encabezado, style: Theme.of(context).textTheme.titleMedium),
            if (margen != null) Text('Margen de la casa: $margen %'),
            const SizedBox(height: 8),
            Table(
              columnWidths: const {0: FlexColumnWidth(1.6)},
              children: tabla,
            ),
          ],
        ),
      ),
    );
  }

  TableRow _fila(List<String> celdas, {bool negrita = false, Color? color}) {
    return TableRow(children: [
      for (final c in celdas)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Text(
            c,
            style: TextStyle(
              fontWeight: negrita || color != null
                  ? FontWeight.bold
                  : FontWeight.normal,
              color: color,
              fontSize: 13,
            ),
          ),
        ),
    ]);
  }

  String _pct(double v) => '${(v * 100).toStringAsFixed(1)}%';
}

// ───────────────────────── Página: Partidos ─────────────────────────
class PaginaPartidos extends StatelessWidget {
  final Deporte deporte;
  final List<Partido> partidos;
  final ValueChanged<List<Partido>> onCambio;

  const PaginaPartidos({
    super.key,
    required this.deporte,
    required this.partidos,
    required this.onCambio,
  });

  bool get esTenis => deporte == Deporte.tenis;

  @override
  Widget build(BuildContext context) {
    final ordenados = [...partidos]..sort((x, y) => y.fecha.compareTo(x.fecha));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                icon: const Icon(Icons.add),
                label: const Text('Agregar'),
                onPressed: () => _agregar(context),
              ),
              FilledButton.tonalIcon(
                icon: const Icon(Icons.paste),
                label: const Text('Pegar CSV'),
                onPressed: () => _pegarCsv(context),
              ),
              OutlinedButton(
                child: const Text('Datos demo'),
                onPressed: () => onCambio(datosDemo(deporte)),
              ),
              OutlinedButton(
                child: const Text('Borrar todo'),
                onPressed: () => _borrarTodo(context),
              ),
            ],
          ),
        ),
        Text(
            '${deporte.nombre}: ${partidos.length} partidos  ·  '
            'desliza uno para borrarlo',
            style: Theme.of(context).textTheme.bodySmall),
        const Divider(),
        Expanded(
          child: ListView.builder(
            itemCount: ordenados.length,
            itemBuilder: (context, i) {
              final p = ordenados[i];
              return Dismissible(
                key: ObjectKey(p),
                onDismissed: (_) =>
                    onCambio(partidos.where((x) => !identical(x, p)).toList()),
                background: Container(color: Colors.red.shade300),
                child: ListTile(
                  dense: true,
                  title: Text(esTenis
                      ? '${p.local}  venció a  ${p.visitante}'
                      : '${p.local}  ${p.gl} - ${p.gv}  ${p.visitante}'),
                  subtitle: Text(p.fecha.toIso8601String().substring(0, 10)),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _borrarTodo(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('¿Borrar todos los partidos de ${deporte.nombre}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Borrar')),
        ],
      ),
    );
    if (ok == true) onCambio([]);
  }

  Future<void> _pegarCsv(BuildContext context) async {
    final ctrl = TextEditingController();
    final formato = esTenis
        ? 'fecha,ganador,perdedor\nEj: 2025-08-10,Jugador A,Jugador B'
        : 'fecha,local,visitante,pts_local,pts_visitante\n'
            'Ej: 2025-08-10,Olimpia,Motagua,2,1';
    final texto = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Pegar CSV · ${deporte.nombre}'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Una línea por partido:\n$formato',
                  style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              TextField(
                controller: ctrl,
                maxLines: 10,
                decoration: const InputDecoration(
                    border: OutlineInputBorder(), hintText: 'Pega aquí...'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text),
              child: const Text('Importar')),
        ],
      ),
    );
    if (texto == null) return;
    final nuevos = texto
        .split('\n')
        .map((s) => Partido.fromCsv(s, deporte))
        .whereType<Partido>()
        .toList();
    onCambio([...partidos, ...nuevos]);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${nuevos.length} partidos importados')));
    }
  }

  Future<void> _agregar(BuildContext context) async {
    final loc = TextEditingController();
    final vis = TextEditingController();
    final gl = TextEditingController();
    final gv = TextEditingController();
    var fecha = DateTime.now();
    final unidad = deporte == Deporte.futbol ? 'Goles' : 'Puntos';

    final p = await showDialog<Partido>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          title: Text('Agregar partido · ${deporte.nombre}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: loc,
                    decoration: InputDecoration(
                        labelText: esTenis ? 'Ganador' : 'Local')),
                TextField(
                    controller: vis,
                    decoration: InputDecoration(
                        labelText: esTenis ? 'Perdedor' : 'Visitante')),
                if (!esTenis)
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: gl,
                        keyboardType: TextInputType.number,
                        decoration:
                            InputDecoration(labelText: '$unidad local'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: gv,
                        keyboardType: TextInputType.number,
                        decoration:
                            InputDecoration(labelText: '$unidad visit.'),
                      ),
                    ),
                  ]),
                const SizedBox(height: 8),
                TextButton.icon(
                  icon: const Icon(Icons.event),
                  label: Text(fecha.toIso8601String().substring(0, 10)),
                  onPressed: () async {
                    final f = await showDatePicker(
                      context: c,
                      initialDate: fecha,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (f != null) setD(() => fecha = f);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('Cancelar')),
            FilledButton(
              onPressed: () {
                final x = loc.text.trim();
                final y = vis.text.trim();
                if (x.isEmpty || y.isEmpty || x == y) return;
                if (esTenis) {
                  Navigator.pop(c, Partido(fecha, x, y, 1, 0));
                  return;
                }
                final g1 = int.tryParse(gl.text.trim());
                final g2 = int.tryParse(gv.text.trim());
                if (g1 == null || g2 == null) return;
                Navigator.pop(c, Partido(fecha, x, y, g1, g2));
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (p != null) onCambio([...partidos, p]);
  }
}

// ───────────────────────── Página: Ranking ─────────────────────────
class PaginaRanking extends StatelessWidget {
  final Modelo? modelo;
  const PaginaRanking({super.key, required this.modelo});

  @override
  Widget build(BuildContext context) {
    final m = modelo;
    if (m == null) {
      return const Center(child: Text('Sin datos suficientes'));
    }
    final r = m.ranking();
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(m.resumen, style: Theme.of(context).textTheme.titleSmall),
        if (m is ModeloPuntos)
          const Text('Ataque > 1 = anota más que el promedio. '
              'Defensa < 1 = recibe menos que el promedio.'),
        const SizedBox(height: 8),
        for (var i = 0; i < r.length; i++)
          ListTile(
            dense: true,
            leading: CircleAvatar(child: Text('${i + 1}')),
            title: Text(r[i].key),
            trailing: Text(r[i].value),
          ),
      ],
    );
  }
}
