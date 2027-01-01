# Tablas de la etapa 004

Generadas por `informe_004.py`. Incluyen las corridas que fallaron, las que no valen, los errores y las cortadas.

Corridas: 45. Válidas: 45. No valen: 0. Con error del script: 0. Cortadas: 0.

## El generador

- Con 6.000 ev/s no pasó. Con 30 ms de demora: se atrasó 447 ms desde el segundo 20; CPU de la notebook en 64 %.
- Con 4.800 ev/s no pasó. Con 30 ms de demora: se atrasó 105 ms desde el segundo 20.
- Pasó con 3.600 ev/s. Carga máxima del ensayo: 2.880 ev/s.

| Corrida | Atraso máx., primeros 20 s (ms) | Atraso máx., después (ms) | Reintentos | Enviados | Previstos | CPU de la notebook, mayor mediana de un minuto (%) |
| --- | --- | --- | --- | --- | --- | --- |
| generador-6000-0ms-i1 | 11,117037 | 52,229984 | 0 | 720000 | 720000 | 37,0 |
| generador-6000-30ms-i1 | 113,82214 | 447,220736 | 0 | 720000 | 720000 | 64,0 |
| generador-4800-0ms-i1 | 11,896286 | 74,156481 | 0 | 576000 | 576000 | 29,0 |
| generador-4800-30ms-i1 | 79,074648 | 104,955145 | 0 | 576000 | 576000 | 23,0 |
| generador-3600-0ms-i1 | 3,753513 | 27,746367 | 0 | 432000 | 432000 | 22,0 |
| generador-3600-30ms-i1 | 61,757851 | 34,465083 | 0 | 432000 | 432000 | 22,0 |

## Pregunta 1. El primer límite

- Ningún escalón falló dos veces hasta 2.800 ev/s, la carga más alta que se probó. No se encontró el límite.
- No se probó más arriba porque el generador no pasó la comprobación con más carga: el tope de 2.880 ev/s es suyo, no del sistema.
- Capacidad confirmada, 3 de 3: 2.800 ev/s.
- Inestables, con una falla y dos sostenidas: 2.400 ev/s.

Resultado: `pico` y `notebook` no cuentan como falla del sistema.

| Corrida | ev/s | Min | Cambio en los límites | Resultado | Faltan | Reintentos | Atraso (s) | Cola, min 2 | Cola, último min | p95 (ms) | CPU del núcleo (% de su cuota) | NATS, máx. (% de su memoria) | Notebook (%) | Picos | Motivos |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| limite-2400-r1-i1 | 2.400 | 10 | - | falla | 0 | 1018 | 7,73 | 196 | 169,0 | 153 | 97,6 % | 87,4 | 31,0 | 0 | el generador se atrasó 7,7 s; 1018 reintentos en 1440000 eventos |
| limite-2400-r2-i1 | 2.400 | 10 | - | sostiene | 0 | 0 | 0,15 | 161,5 | 214,5 | 140 | 99,1 % | 93,5 | 37,5 | 0 | - |
| limite-2400-r3-i1 | 2.400 | 10 | - | sostiene | 0 | 0 | 0,16 | 160,0 | 194,5 | 140 | 99,2 % | 86,8 | 38,0 | 1 | - |
| limite-2800-r1-i1 | 2.800 | 10 | - | sostiene | 0 | 0 | 0,46 | 189,5 | 209,5 | 153 | 98,3 % | 87,7 | 34,0 | 0 | - |
| limite-2800-r2-i1 | 2.800 | 10 | - | sostiene | 0 | 0 | 0,27 | 202,0 | 200,0 | 151 | 98,4 % | 87,9 | 31,0 | 0 | - |
| limite-2800-r3-i1 | 2.800 | 15 | - | sostiene | 0 | 0 | 0,28 | 182,0 | 194 | 151 | 98,3 % | 93,5 | 32,0 | 0 | - |

## Pregunta 2. La CPU del núcleo

- La cuota llena de la 003 se repitió con 256 lugares en las cuatro combinaciones.
- El perfil no se usa para explicar la 003, porque está incompleto en alguna de ellas.
- Perfil incompleto, con menos del 90 % de la CPU del cgroup: cpu-025-1600-con-r1-i1, cpu-025-1600-con-r2-i1, cpu-025-1600-con-r3-i1, cpu-025-2400-con-r1-i1, cpu-025-2400-con-r2-i1, cpu-025-2400-con-r3-i1, cpu-05-1600-con-r1-i1, cpu-05-1600-con-r2-i1, cpu-05-1600-con-r3-i1, cpu-05-2400-con-r1-i1, cpu-05-2400-con-r2-i1, cpu-05-2400-con-r3-i1, cpu-10-600-con-r1-i1, cpu-10-600-con-r2-i1, cpu-10-600-con-r3-i1, cpu-10-2400-con-r1-i1, cpu-10-2400-con-r2-i1, cpu-10-2400-con-r3-i1.
- De 600 a 2.400 ev/s con 1,00 de CPU, el núcleo pasó de 0,255 a 0,715 núcleos. No se concluye si creció en proporción: con cargas distintas no se puede separar el efecto de la carga del de la velocidad de la máquina.
- No se corrige nada: la carga que decide es 2.400 ev/s, y ahí el perfil está incompleto.

| Corrida | Resultado | CPU del núcleo (núcleos) | % de su cuota | p95 (ms) | Motivos |
| --- | --- | --- | --- | --- | --- |
| cpu-025-1600-con-r1-i1 | sostiene | 0,2498 | 99,9 % | 147 | - |
| cpu-025-2400-con-r1-i1 | sostiene | 0,2499 | 100,0 % | 167 | - |
| cpu-05-1600-con-r1-i1 | sostiene | 0,4984 | 99,7 % | 119 | - |
| cpu-05-2400-con-r1-i1 | sostiene | 0,4968 | 99,4 % | 140 | - |
| cpu-05-2400-sin-r1-i1 | sostiene | 0,4969 | 99,4 % | 139 | - |
| cpu-10-600-con-r1-i1 | sostiene | 0,2567 | 25,7 % | 106 | - |
| cpu-10-600-sin-r1-i1 | sostiene | 0,2541 | 25,4 % | 106 | - |
| cpu-10-2400-con-r1-i1 | sostiene | 0,7214 | 72,1 % | 140 | - |
| cpu-10-2400-sin-r1-i1 | sostiene | 0,7138 | 71,4 % | 139 | - |
| cpu-025-1600-con-r2-i1 | sostiene | 0,2498 | 99,9 % | 148 | - |
| cpu-025-2400-con-r2-i1 | sostiene | 0,2495 | 99,8 % | 171 | - |
| cpu-05-1600-con-r2-i1 | sostiene | 0,4976 | 99,5 % | 122 | - |
| cpu-05-2400-sin-r2-i1 | sostiene | 0,4976 | 99,5 % | 137 | - |
| cpu-05-2400-con-r2-i1 | sostiene | 0,4965 | 99,3 % | 144 | - |
| cpu-10-600-sin-r2-i1 | sostiene | 0,254 | 25,4 % | 106 | - |
| cpu-10-600-con-r2-i1 | sostiene | 0,2595 | 25,9 % | 106 | - |
| cpu-10-2400-sin-r2-i1 | sostiene | 0,7135 | 71,4 % | 136 | - |
| cpu-10-2400-con-r2-i1 | sostiene | 0,7184 | 71,8 % | 138 | - |
| cpu-025-1600-con-r3-i1 | sostiene | 0,2497 | 99,9 % | 149 | - |
| cpu-025-2400-con-r3-i1 | sostiene | 0,2499 | 100,0 % | 167 | - |
| cpu-05-1600-con-r3-i1 | sostiene | 0,4975 | 99,5 % | 120 | - |
| cpu-05-2400-con-r3-i1 | sostiene | 0,4969 | 99,4 % | 142 | - |
| cpu-05-2400-sin-r3-i1 | sostiene | 0,4968 | 99,4 % | 139 | - |
| cpu-10-600-con-r3-i1 | sostiene | 0,2643 | 26,4 % | 106 | - |
| cpu-10-600-sin-r3-i1 | sostiene | 0,2553 | 25,5 % | 106 | - |
| cpu-10-2400-con-r3-i1 | sostiene | 0,721 | 72,1 % | 139 | - |
| cpu-10-2400-sin-r3-i1 | sostiene | 0,7164 | 71,6 % | 136 | - |

### En qué gasta

Parte de la CPU del perfil, en las 3 corridas. Con el perfil incompleto, no se usa para concluir.

| Combinación | Recolector de memoria | Planificador de Go | HTTP | JSON y transformación | Publicación en NATS | Métricas y log | Otros | Perfil |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0,25 de CPU, 1.600 ev/s | 1,1 a 1,8 % | 17,2 a 18,9 % | 37,4 a 40,3 % | 4,6 a 6,7 % | 33,2 a 38,2 % | 0,0 % | 0,0 a 0,2 % | incompleto |
| 0,25 de CPU, 2.400 ev/s | 1,3 a 2,0 % | 14,3 a 17,6 % | 43,6 a 47,5 % | 5,9 a 7,3 % | 28,1 a 31,0 % | 0,0 a 0,1 % | 0,0 a 0,1 % | incompleto |
| 0,50 de CPU, 1.600 ev/s | 0,7 a 0,9 % | 17,3 a 18,9 % | 39,3 a 42,4 % | 5,4 a 6,1 % | 34,0 a 35,4 % | 0,0 % | 0,0 % | incompleto |
| 0,50 de CPU, 2.400 ev/s | 1,0 a 1,5 % | 16,2 a 16,8 % | 40,9 a 41,9 % | 5,7 a 6,7 % | 34,1 a 34,6 % | 0,0 % | 0,0 a 0,2 % | incompleto |
| 1,00 de CPU, 600 ev/s | 0,5 a 0,8 % | 19,5 a 22,8 % | 36,9 a 41,2 % | 4,6 a 7,1 % | 32,0 a 34,8 % | 0,0 % | 0,0 a 0,1 % | incompleto |
| 1,00 de CPU, 2.400 ev/s | 1,5 a 1,8 % | 15,8 a 17,3 % | 40,1 a 41,9 % | 8,1 a 8,2 % | 31,7 a 33,4 % | 0,0 % | 0,0 a 0,1 % | incompleto |

### Cuánto cuesta un evento

Solo con la cuota sin llenar y todas las corridas sostenidas.

| Combinación | µs de CPU por evento, por corrida |
| --- | --- |
| 0,25 de CPU, 1.600 ev/s | no se calcula: la cuota se llenó |
| 0,25 de CPU, 2.400 ev/s | no se calcula: la cuota se llenó |
| 0,50 de CPU, 1.600 ev/s | no se calcula: la cuota se llenó |
| 0,50 de CPU, 2.400 ev/s | no se calcula: la cuota se llenó |
| 1,00 de CPU, 600 ev/s | 423,5, 423,3, 425,5 |
| 1,00 de CPU, 2.400 ev/s | 297,4, 297,3, 298,5 |

### Cuánto altera el perfil

| Combinación | p95 | CPU | Más del 5 % |
| --- | --- | --- | --- |
| 0,50 de CPU, 2.400 ev/s | +2,6 % | cuota llena | no |
| 1,00 de CPU, 600 ev/s | 0,0 % | +2,2 % | no |
| 1,00 de CPU, 2.400 ev/s | +1,5 % | +0,8 % | no |

### De 600 a 2.400 ev/s, por grupo

Núcleos de CPU, en las corridas con perfil. Están incompletos: la suma no llega a la CPU real y no se usa para concluir.

| Grupo | 600 ev/s | 2.400 ev/s |
| --- | --- | --- |
| Recolector de memoria | 0,001 | 0,007 |
| Planificador de Go | 0,031 | 0,069 |
| HTTP | 0,058 | 0,170 |
| JSON y transformación | 0,009 | 0,034 |
| Publicación en NATS | 0,050 | 0,135 |
| Métricas y log | 0,000 | 0,000 |
| Otros | 0,000 | 0,000 |

## Pregunta 3. El corte de 10 minutos

- La espera de 20 ms aguantó el corte de 10 minutos en las 3 corridas.
- CPU de más que con 100 ms, antes del corte: 0,040 núcleos (tope: 0,05). Si la máquina anduvo igual en las dos lo dice velocidad.py.
- Se cumple la regla para proponer 20 ms como valor por defecto. El valor sigue en 100 ms: lo decide Santiago.

| Corrida | Espera (ms) | Resultado | Esperados | Faltan | Con otro valor | Sobran | Reentregas | Corte (s) | Cola al volver | Al día en (s) | CPU antes | CPU durante | CPU después | Motivos |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| corte-100ms-r1-i1 | 100 | sostiene | 50400 | 0 | 0 | 0 | 46012 | 600,0 | 36046 | 5,4 | 0,174 | 0,109 | 0,173 | - |
| corte-20ms-r1-i1 | 20 | sostiene | 50400 | 0 | 0 | 0 | 47011 | 600,0 | 36039 | 3,8 | 0,216 | 0,109 | 0,209 | - |
| corte-20ms-r2-i1 | 20 | sostiene | 50400 | 0 | 0 | 0 | 47015 | 600,0 | 36046 | 4,0 | 0,213 | 0,107 | 0,208 | - |
| corte-100ms-r2-i1 | 100 | sostiene | 50400 | 0 | 0 | 0 | 46012 | 600,0 | 36046 | 4,3 | 0,174 | 0,110 | 0,158 | - |
| corte-100ms-r3-i1 | 100 | sostiene | 50400 | 0 | 0 | 0 | 46018 | 600,0 | 36049 | 4,5 | 0,172 | 0,110 | 0,171 | - |
| corte-20ms-r3-i1 | 20 | sostiene | 50400 | 0 | 0 | 0 | 47015 | 600,0 | 36044 | 4,0 | 0,212 | 0,111 | 0,211 | - |

## Recursos de cada corrida

El tiempo frenado se informa y no decide.

| Corrida | Contenedor | CPU (núcleos) | Límite | Frenado (%) | Memoria sin caché, máx. (MiB) | Límite (MiB) |
| --- | --- | --- | --- | --- | --- | --- |
| limite-2400-r1-i1 | influxdb | 0,0242 | 0,5 | 0,4 | 131,9 | 352 |
| limite-2400-r1-i1 | nats | 0,423 | 0,5 | 8,7 | 167,8 | 192 |
| limite-2400-r1-i1 | nucleo | 0,4879 | 0,5 | 96,0 | 19,8 | 32 |
| limite-2400-r1-i1 | persistencia | 0,1797 | 0,25 | 1,0 | 11,7 | 32 |
| limite-2400-r2-i1 | influxdb | 0,0241 | 0,5 | 0,3 | 129,8 | 352 |
| limite-2400-r2-i1 | nats | 0,4194 | 0,5 | 5,8 | 179,6 | 192 |
| limite-2400-r2-i1 | nucleo | 0,4956 | 0,5 | 97,5 | 20,1 | 32 |
| limite-2400-r2-i1 | persistencia | 0,1833 | 0,25 | 1,1 | 11,5 | 32 |
| limite-2400-r3-i1 | influxdb | 0,0239 | 0,5 | 0,4 | 127,4 | 352 |
| limite-2400-r3-i1 | nats | 0,4208 | 0,5 | 5,9 | 166,6 | 192 |
| limite-2400-r3-i1 | nucleo | 0,4958 | 0,5 | 97,5 | 20,5 | 32 |
| limite-2400-r3-i1 | persistencia | 0,1829 | 0,25 | 1,2 | 9,9 | 32 |
| limite-2800-r1-i1 | influxdb | 0,0259 | 0,5 | 0,4 | 140,7 | 352 |
| limite-2800-r1-i1 | nats | 0,426 | 0,5 | 8,4 | 168,3 | 192 |
| limite-2800-r1-i1 | nucleo | 0,4915 | 0,5 | 96,2 | 19,7 | 32 |
| limite-2800-r1-i1 | persistencia | 0,1781 | 0,25 | 1,2 | 11,4 | 32 |
| limite-2800-r2-i1 | influxdb | 0,0264 | 0,5 | 0,5 | 152,9 | 352 |
| limite-2800-r2-i1 | nats | 0,428 | 0,5 | 8,9 | 168,8 | 192 |
| limite-2800-r2-i1 | nucleo | 0,4919 | 0,5 | 96,1 | 20,7 | 32 |
| limite-2800-r2-i1 | persistencia | 0,1792 | 0,25 | 1,1 | 11,7 | 32 |
| limite-2800-r3-i1 | influxdb | 0,0254 | 0,5 | 0,4 | 152,4 | 352 |
| limite-2800-r3-i1 | nats | 0,4262 | 0,5 | 8,4 | 179,6 | 192 |
| limite-2800-r3-i1 | nucleo | 0,4915 | 0,5 | 96,0 | 21,5 | 32 |
| limite-2800-r3-i1 | persistencia | 0,1798 | 0,25 | 1,0 | 11,4 | 32 |
| cpu-025-1600-con-r1-i1 | influxdb | 0,017 | 0,5 | 0,0 | 58,1 | 352 |
| cpu-025-1600-con-r1-i1 | nats | 0,2244 | 0,5 | 1,5 | 84,6 | 192 |
| cpu-025-1600-con-r1-i1 | nucleo | 0,2498 | 0,25 | 100,0 | 20,5 | 32 |
| cpu-025-1600-con-r1-i1 | persistencia | 0,0986 | 0,25 | 0,0 | 11,7 | 32 |
| cpu-025-2400-con-r1-i1 | influxdb | 0,0198 | 0,5 | 0,0 | 72,1 | 352 |
| cpu-025-2400-con-r1-i1 | nats | 0,2281 | 0,5 | 2,4 | 123,5 | 192 |
| cpu-025-2400-con-r1-i1 | nucleo | 0,2499 | 0,25 | 99,9 | 21,2 | 32 |
| cpu-025-2400-con-r1-i1 | persistencia | 0,097 | 0,25 | 0,0 | 11,9 | 32 |
| cpu-05-1600-con-r1-i1 | influxdb | 0,0206 | 0,5 | 0,0 | 53,6 | 352 |
| cpu-05-1600-con-r1-i1 | nats | 0,4108 | 0,5 | 4,4 | 94,2 | 192 |
| cpu-05-1600-con-r1-i1 | nucleo | 0,4984 | 0,5 | 98,1 | 15,4 | 32 |
| cpu-05-1600-con-r1-i1 | persistencia | 0,1898 | 0,25 | 0,4 | 11,8 | 32 |
| cpu-05-2400-con-r1-i1 | influxdb | 0,0231 | 0,5 | 0,0 | 72,6 | 352 |
| cpu-05-2400-con-r1-i1 | nats | 0,4206 | 0,5 | 6,2 | 131,1 | 192 |
| cpu-05-2400-con-r1-i1 | nucleo | 0,4968 | 0,5 | 97,9 | 20,4 | 32 |
| cpu-05-2400-con-r1-i1 | persistencia | 0,1837 | 0,25 | 0,9 | 11,6 | 32 |
| cpu-05-2400-sin-r1-i1 | influxdb | 0,0237 | 0,5 | 0,0 | 70,6 | 352 |
| cpu-05-2400-sin-r1-i1 | nats | 0,4187 | 0,5 | 6,0 | 128,5 | 192 |
| cpu-05-2400-sin-r1-i1 | nucleo | 0,4969 | 0,5 | 97,8 | 19,6 | 32 |
| cpu-05-2400-sin-r1-i1 | persistencia | 0,1848 | 0,25 | 0,9 | 11,5 | 32 |
| cpu-10-600-con-r1-i1 | influxdb | 0,0134 | 0,5 | 0,0 | 43,1 | 352 |
| cpu-10-600-con-r1-i1 | nats | 0,2297 | 0,5 | 0,9 | 61,4 | 192 |
| cpu-10-600-con-r1-i1 | nucleo | 0,2567 | 1,0 | 0,0 | 9,9 | 32 |
| cpu-10-600-con-r1-i1 | persistencia | 0,1073 | 0,25 | 0,3 | 9,9 | 32 |
| cpu-10-600-sin-r1-i1 | influxdb | 0,0129 | 0,5 | 0,0 | 43,5 | 352 |
| cpu-10-600-sin-r1-i1 | nats | 0,2261 | 0,5 | 0,9 | 61,3 | 192 |
| cpu-10-600-sin-r1-i1 | nucleo | 0,2541 | 1,0 | 0,0 | 10,1 | 32 |
| cpu-10-600-sin-r1-i1 | persistencia | 0,1061 | 0,25 | 0,4 | 11,6 | 32 |
| cpu-10-2400-con-r1-i1 | influxdb | 0,0263 | 0,5 | 0,0 | 74,1 | 352 |
| cpu-10-2400-con-r1-i1 | nats | 0,4999 | 0,5 | 100,0 | 153,6 | 192 |
| cpu-10-2400-con-r1-i1 | nucleo | 0,7214 | 1,0 | 0,1 | 19,4 | 32 |
| cpu-10-2400-con-r1-i1 | persistencia | 0,2191 | 0,25 | 15,4 | 11,9 | 32 |
| cpu-10-2400-sin-r1-i1 | influxdb | 0,0266 | 0,5 | 0,0 | 72,3 | 352 |
| cpu-10-2400-sin-r1-i1 | nats | 0,4999 | 0,5 | 100,0 | 151,1 | 192 |
| cpu-10-2400-sin-r1-i1 | nucleo | 0,7138 | 1,0 | 0,0 | 18,3 | 32 |
| cpu-10-2400-sin-r1-i1 | persistencia | 0,2182 | 0,25 | 13,7 | 11,8 | 32 |
| cpu-025-1600-con-r2-i1 | influxdb | 0,0171 | 0,5 | 0,0 | 59,4 | 352 |
| cpu-025-1600-con-r2-i1 | nats | 0,2245 | 0,5 | 1,7 | 86,4 | 192 |
| cpu-025-1600-con-r2-i1 | nucleo | 0,2498 | 0,25 | 100,0 | 19,8 | 32 |
| cpu-025-1600-con-r2-i1 | persistencia | 0,0991 | 0,25 | 0,1 | 11,9 | 32 |
| cpu-025-2400-con-r2-i1 | influxdb | 0,02 | 0,5 | 0,0 | 74,6 | 352 |
| cpu-025-2400-con-r2-i1 | nats | 0,23 | 0,5 | 2,8 | 127,2 | 192 |
| cpu-025-2400-con-r2-i1 | nucleo | 0,2495 | 0,25 | 100,0 | 21,8 | 32 |
| cpu-025-2400-con-r2-i1 | persistencia | 0,0969 | 0,25 | 0,0 | 11,3 | 32 |
| cpu-05-1600-con-r2-i1 | influxdb | 0,0211 | 0,5 | 0,0 | 58,1 | 352 |
| cpu-05-1600-con-r2-i1 | nats | 0,4125 | 0,5 | 4,3 | 91,0 | 192 |
| cpu-05-1600-con-r2-i1 | nucleo | 0,4976 | 0,5 | 97,9 | 15,8 | 32 |
| cpu-05-1600-con-r2-i1 | persistencia | 0,1881 | 0,25 | 0,9 | 9,6 | 32 |
| cpu-05-2400-sin-r2-i1 | influxdb | 0,0228 | 0,5 | 0,0 | 73,9 | 352 |
| cpu-05-2400-sin-r2-i1 | nats | 0,4191 | 0,5 | 5,5 | 131,7 | 192 |
| cpu-05-2400-sin-r2-i1 | nucleo | 0,4976 | 0,5 | 98,1 | 18,1 | 32 |
| cpu-05-2400-sin-r2-i1 | persistencia | 0,1838 | 0,25 | 1,3 | 11,6 | 32 |
| cpu-05-2400-con-r2-i1 | influxdb | 0,0242 | 0,5 | 0,0 | 68,4 | 352 |
| cpu-05-2400-con-r2-i1 | nats | 0,4231 | 0,5 | 6,2 | 132,1 | 192 |
| cpu-05-2400-con-r2-i1 | nucleo | 0,4965 | 0,5 | 97,5 | 20,7 | 32 |
| cpu-05-2400-con-r2-i1 | persistencia | 0,1812 | 0,25 | 0,9 | 11,8 | 32 |
| cpu-10-600-sin-r2-i1 | influxdb | 0,013 | 0,5 | 0,0 | 43,4 | 352 |
| cpu-10-600-sin-r2-i1 | nats | 0,2256 | 0,5 | 1,4 | 63,3 | 192 |
| cpu-10-600-sin-r2-i1 | nucleo | 0,254 | 1,0 | 0,0 | 10,1 | 32 |
| cpu-10-600-sin-r2-i1 | persistencia | 0,1077 | 0,25 | 0,3 | 11,9 | 32 |
| cpu-10-600-con-r2-i1 | influxdb | 0,0134 | 0,5 | 0,0 | 43,5 | 352 |
| cpu-10-600-con-r2-i1 | nats | 0,2296 | 0,5 | 2,1 | 61,4 | 192 |
| cpu-10-600-con-r2-i1 | nucleo | 0,2595 | 1,0 | 0,0 | 11,5 | 32 |
| cpu-10-600-con-r2-i1 | persistencia | 0,1083 | 0,25 | 0,3 | 12,0 | 32 |
| cpu-10-2400-sin-r2-i1 | influxdb | 0,0252 | 0,5 | 0,0 | 74,3 | 352 |
| cpu-10-2400-sin-r2-i1 | nats | 0,5 | 0,5 | 100,0 | 151,5 | 192 |
| cpu-10-2400-sin-r2-i1 | nucleo | 0,7135 | 1,0 | 0,1 | 18,0 | 32 |
| cpu-10-2400-sin-r2-i1 | persistencia | 0,2204 | 0,25 | 14,1 | 11,6 | 32 |
| cpu-10-2400-con-r2-i1 | influxdb | 0,0264 | 0,5 | 0,0 | 64,5 | 352 |
| cpu-10-2400-con-r2-i1 | nats | 0,4997 | 0,5 | 100,0 | 158,2 | 192 |
| cpu-10-2400-con-r2-i1 | nucleo | 0,7184 | 1,0 | 0,0 | 20,5 | 32 |
| cpu-10-2400-con-r2-i1 | persistencia | 0,2204 | 0,25 | 13,1 | 11,9 | 32 |
| cpu-025-1600-con-r3-i1 | influxdb | 0,0179 | 0,5 | 0,0 | 57,7 | 352 |
| cpu-025-1600-con-r3-i1 | nats | 0,2243 | 0,5 | 1,3 | 84,5 | 192 |
| cpu-025-1600-con-r3-i1 | nucleo | 0,2497 | 0,25 | 99,8 | 18,4 | 32 |
| cpu-025-1600-con-r3-i1 | persistencia | 0,0979 | 0,25 | 0,1 | 11,9 | 32 |
| cpu-025-2400-con-r3-i1 | influxdb | 0,0193 | 0,5 | 0,0 | 68,4 | 352 |
| cpu-025-2400-con-r3-i1 | nats | 0,2278 | 0,5 | 2,2 | 125,4 | 192 |
| cpu-025-2400-con-r3-i1 | nucleo | 0,2499 | 0,25 | 99,8 | 21,4 | 32 |
| cpu-025-2400-con-r3-i1 | persistencia | 0,0963 | 0,25 | 0,0 | 11,6 | 32 |
| cpu-05-1600-con-r3-i1 | influxdb | 0,0211 | 0,5 | 0,0 | 59,5 | 352 |
| cpu-05-1600-con-r3-i1 | nats | 0,4149 | 0,5 | 5,0 | 88,4 | 192 |
| cpu-05-1600-con-r3-i1 | nucleo | 0,4975 | 0,5 | 97,8 | 15,3 | 32 |
| cpu-05-1600-con-r3-i1 | persistencia | 0,1892 | 0,25 | 0,8 | 11,9 | 32 |
| cpu-05-2400-con-r3-i1 | influxdb | 0,024 | 0,5 | 0,0 | 66,5 | 352 |
| cpu-05-2400-con-r3-i1 | nats | 0,4206 | 0,5 | 5,6 | 129,5 | 192 |
| cpu-05-2400-con-r3-i1 | nucleo | 0,4969 | 0,5 | 97,5 | 19,9 | 32 |
| cpu-05-2400-con-r3-i1 | persistencia | 0,1833 | 0,25 | 0,9 | 11,8 | 32 |
| cpu-05-2400-sin-r3-i1 | influxdb | 0,0234 | 0,5 | 0,0 | 72,5 | 352 |
| cpu-05-2400-sin-r3-i1 | nats | 0,4177 | 0,5 | 5,8 | 129,5 | 192 |
| cpu-05-2400-sin-r3-i1 | nucleo | 0,4968 | 0,5 | 97,7 | 18,4 | 32 |
| cpu-05-2400-sin-r3-i1 | persistencia | 0,1834 | 0,25 | 1,0 | 11,6 | 32 |
| cpu-10-600-con-r3-i1 | influxdb | 0,0138 | 0,5 | 0,0 | 43,5 | 352 |
| cpu-10-600-con-r3-i1 | nats | 0,2363 | 0,5 | 3,2 | 61,5 | 192 |
| cpu-10-600-con-r3-i1 | nucleo | 0,2643 | 1,0 | 0,0 | 11,5 | 32 |
| cpu-10-600-con-r3-i1 | persistencia | 0,1106 | 0,25 | 0,6 | 11,9 | 32 |
| cpu-10-600-sin-r3-i1 | influxdb | 0,0134 | 0,5 | 0,0 | 43,5 | 352 |
| cpu-10-600-sin-r3-i1 | nats | 0,2261 | 0,5 | 0,9 | 63,5 | 192 |
| cpu-10-600-sin-r3-i1 | nucleo | 0,2553 | 1,0 | 0,0 | 10,1 | 32 |
| cpu-10-600-sin-r3-i1 | persistencia | 0,1078 | 0,25 | 0,5 | 11,9 | 32 |
| cpu-10-2400-con-r3-i1 | influxdb | 0,0261 | 0,5 | 0,0 | 72,2 | 352 |
| cpu-10-2400-con-r3-i1 | nats | 0,4998 | 0,5 | 100,0 | 154,8 | 192 |
| cpu-10-2400-con-r3-i1 | nucleo | 0,721 | 1,0 | 0,0 | 20,4 | 32 |
| cpu-10-2400-con-r3-i1 | persistencia | 0,2196 | 0,25 | 15,7 | 11,6 | 32 |
| cpu-10-2400-sin-r3-i1 | influxdb | 0,0261 | 0,5 | 0,0 | 72,1 | 352 |
| cpu-10-2400-sin-r3-i1 | nats | 0,5 | 0,5 | 100,0 | 153,8 | 192 |
| cpu-10-2400-sin-r3-i1 | nucleo | 0,7164 | 1,0 | 0,1 | 18,3 | 32 |
| cpu-10-2400-sin-r3-i1 | persistencia | 0,2227 | 0,25 | 15,9 | 11,7 | 32 |
| corte-100ms-r1-i1 | influxdb | 0,0032 | 0,5 | 0,0 | 37,0 | 352 |
| corte-100ms-r1-i1 | nats | 0,0542 | 0,5 | 0,0 | 45,2 | 192 |
| corte-100ms-r1-i1 | nucleo | 0,0569 | 0,25 | 0,0 | 10,0 | 32 |
| corte-100ms-r1-i1 | persistencia | 0,0115 | 0,25 | 0,5 | 12,6 | 32 |
| corte-20ms-r1-i1 | influxdb | 0,0101 | 0,5 | 0,1 | 37,4 | 352 |
| corte-20ms-r1-i1 | nats | 0,0557 | 0,5 | 0,0 | 67,8 | 192 |
| corte-20ms-r1-i1 | nucleo | 0,0539 | 0,25 | 0,0 | 8,0 | 32 |
| corte-20ms-r1-i1 | persistencia | 0,0164 | 0,25 | 0,0 | 12,4 | 32 |
| corte-20ms-r2-i1 | influxdb | 0,01 | 0,5 | 0,1 | 37,4 | 352 |
| corte-20ms-r2-i1 | nats | 0,0553 | 0,5 | 0,0 | 73,3 | 192 |
| corte-20ms-r2-i1 | nucleo | 0,0531 | 0,25 | 0,0 | 11,2 | 32 |
| corte-20ms-r2-i1 | persistencia | 0,0162 | 0,25 | 0,0 | 12,9 | 32 |
| corte-100ms-r2-i1 | influxdb | 0,0031 | 0,5 | 0,0 | 35,4 | 352 |
| corte-100ms-r2-i1 | nats | 0,0534 | 0,5 | 0,0 | 42,7 | 192 |
| corte-100ms-r2-i1 | nucleo | 0,0562 | 0,25 | 0,0 | 10,0 | 32 |
| corte-100ms-r2-i1 | persistencia | 0,0111 | 0,25 | 0,5 | 12,0 | 32 |
| corte-100ms-r3-i1 | influxdb | 0,0032 | 0,5 | 0,1 | 33,3 | 352 |
| corte-100ms-r3-i1 | nats | 0,0542 | 0,5 | 0,0 | 44,9 | 192 |
| corte-100ms-r3-i1 | nucleo | 0,057 | 0,25 | 0,0 | 11,0 | 32 |
| corte-100ms-r3-i1 | persistencia | 0,0118 | 0,25 | 0,5 | 14,2 | 32 |
| corte-20ms-r3-i1 | influxdb | 0,0101 | 0,5 | 0,0 | 35,5 | 352 |
| corte-20ms-r3-i1 | nats | 0,0565 | 0,5 | 0,0 | 72,0 | 192 |
| corte-20ms-r3-i1 | nucleo | 0,0547 | 0,25 | 0,0 | 10,0 | 32 |
| corte-20ms-r3-i1 | persistencia | 0,0164 | 0,25 | 0,0 | 13,5 | 32 |
