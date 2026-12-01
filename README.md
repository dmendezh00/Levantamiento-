# Apuestas Valor

App Android (Flutter) que detecta apuestas de valor en **fútbol, baloncesto y tenis**.

| Deporte | Modelo | Mercados |
|---|---|---|
| Fútbol | Poisson (ataque/defensa + localía) | 1X2, más/menos 2.5 goles |
| Baloncesto | Rating ofensivo/defensivo + distribución normal | Ganador, hándicap, total de puntos |
| Tenis | Elo con K dinámico | Ganador del partido |

En todos los mercados la app compara la probabilidad del modelo con la de la cuota y sugiere un monto con Kelly al 25 % (máximo 5 % del banco), solo cuando el valor esperado pasa del 5 %.

## Cómo obtener el APK (sin instalar nada)

1. En github.com crea un repositorio nuevo (por ejemplo `apuestas-valor`).
2. Sube **todo el contenido** de esta carpeta, incluida la carpeta oculta `.github`.
   Desde la compu: *Add file → Upload files* y arrastra las carpetas.
3. Ve a la pestaña **Actions** y espera de 5 a 8 minutos a que termine "Compilar APK".
4. Ve a **Releases** (columna derecha del repo) y descarga `app-release.apk` desde el celular.
5. Instálalo. Android te pedirá permitir "instalar apps de origen desconocido".

Cada vez que cambies algo y lo subas a `main`, se genera un APK nuevo.

## Formato de datos (pestaña Partidos → Pegar CSV)

- Fútbol / Baloncesto: `fecha,local,visitante,pts_local,pts_visitante`
- Tenis: `fecha,ganador,perdedor`

Fechas en formato `AAAA-MM-DD`. Cada deporte guarda sus datos por separado.

## Aviso

Ningún modelo garantiza ganancias: las casas cobran un margen y estos modelos no
conocen lesiones, rotaciones, superficie ni cansancio. Pruébalo con datos pasados
antes de usar dinero real y apuesta solo lo que puedas perder.
