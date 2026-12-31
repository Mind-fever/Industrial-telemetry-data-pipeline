# Tablas de los ensayos

Generadas por `informe.py`. Incluyen las corridas que fallaron y las que no valen.

## Resumen por escalón

Confirmado: 3 de 3 corridas, una de 15 min. Los demás escalones no se informan como capacidad.

| Reparto | ev/s | Corridas | Sostenidas | Minutos | Media (ms) | p95 (ms) | NATS, máx. (% de su límite) | Confirmado |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Límites de la tesis | 600 | 1 | 1 | 5 | 62,14 | 110 | 38,6 | no |
| Límites de la tesis | 800 | 1 | 1 | 5 | 74,13 | 135 | 39,7 | no |
| Límites de la tesis | 1000 | 1 | 1 | 5 | 78,6 | 146 | 45,9 | no |
| Límites de la tesis | 1200 | 3 | 3 | 5 + 5 + 15 | 77,16 a 94,15 | 144 a 162 | 51,5 a 59,2 | sí |
| Límites de la tesis | 1600 | 2 | 1 | 5 + 5 | 88,38 a 139,25 | 156 a 293 | 71,5 a 72,6 | no |
| Límites de la tesis | 2000 | 1 | 1 | 5 | 100,35 | 183 | 83,8 | no |
| Límites de la tesis | 2400 | 1 | 1 | 5 | 135,17 | 371 | 84,5 | no |
| Núcleo con el doble de CPU | 1600 | 1 | 1 | 5 | 67,42 | 120 | 76,4 | no |
| Núcleo con el doble de CPU | 2000 | 1 | 1 | 5 | 72,28 | 132 | 78,9 | no |
| Núcleo con el doble de CPU | 2400 | 3 | 3 | 5 + 5 + 15 | 77,18 a 77,4 | 142 a 143 | 83,6 a 93,9 | sí |

## Resumen de la espera del lote, a 60 ev/s

La diferencia de CPU es entre promedios y se compara con el tope de 0,05 núcleos.

| Espera (ms) | Corridas | Sostenidas | Media (ms) | p95 (ms) | CPU de los contenedores (núcleos) | CPU, promedio | Diferencia con 100 ms |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | 3 | 3 | 67,34 a 68,63 | 115 a 117 | 0,1068 a 0,1167 | 0,1131 | - |
| 20 | 3 | 3 | 25,47 a 27,98 | 40 a 48 | 0,1601 a 0,1625 | 0,161 | 0,0479 |

## Capacidad

| Corrida | ev/s | Min | Resultado | Faltan | Reintentos | Atraso (s) | Cola, min 2 | Cola, último min | CPU de los contenedores | Media (ms) | p95 (ms) | Motivos |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| a1-600-r1-i1 | 600 | 5 | sostiene | 0 | 0 | 0,06 | 34 | 38,0 | 0,5356 | 62,14 | 110 | - |
| a1-800-r1-i1 | 800 | 5 | sostiene | 0 | 0 | 0,96 | 46,0 | 53 | 0,5969 | 74,13 | 135 | - |
| a1-1000-r1-i1 | 1000 | 5 | sostiene | 0 | 0 | 0,2 | 84 | 80,0 | 0,6044 | 78,6 | 146 | - |
| a1-1200-r1-i1 | 1200 | 5 | sostiene | 0 | 0 | 0,93 | 98 | 71,5 | 0,6057 | 94,15 | 162 | - |
| a1-1600-r1-i1 | 1600 | 5 | falla | 0 | 0 | 4,28 | 143,5 | 143,0 | 0,61 | 139,25 | 293 | el generador se atrasó 4,3 s |
| a1-1200-r2-i1 | 1200 | 5 | sostiene | 0 | 0 | 0,79 | 100 | 71,5 | 0,5962 | 85,86 | 153 | - |
| a1-1200-r3-i1 | 1200 | 15 | sostiene | 0 | 0 | 0,2 | 112,5 | 107 | 0,5913 | 77,16 | 144 | - |
| a1-1600-rep-i1 | 1600 | 5 | sostiene | 0 | 0 | 0,3 | 150 | 41,5 | 0,5921 | 88,38 | 156 | - |
| a1-2000-r1-i1 | 2000 | 5 | sostiene | 0 | 0 | 0,5 | 169,0 | 169,5 | 0,6027 | 100,35 | 183 | - |
| a1-2400-r1-i1 | 2400 | 5 | sostiene | 0 | 0 | 0,87 | 228,5 | 207 | 0,6096 | 135,17 | 371 | - |
| a2-1600-r1-i1 | 1600 | 5 | sostiene | 0 | 0 | 0,15 | 105,0 | 89,5 | 1,1171 | 67,42 | 120 | - |
| a2-2000-r1-i1 | 2000 | 5 | sostiene | 0 | 0 | 0,16 | 141,5 | 148 | 1,1208 | 72,28 | 132 | - |
| a2-2400-r1-i1 | 2400 | 5 | sostiene | 0 | 0 | 0,24 | 172,0 | 209 | 1,1251 | 77,18 | 142 | - |
| a2-2400-r2-i1 | 2400 | 5 | sostiene | 0 | 0 | 0,24 | 201,0 | 179,0 | 1,1206 | 77,38 | 143 | - |
| a2-2400-r3-i1 | 2400 | 15 | sostiene | 0 | 0 | 0,3 | 181 | 173,5 | 1,1194 | 77,4 | 143 | - |

## Recursos en las corridas de capacidad

Frenado: períodos en que la cuota de CPU detuvo al contenedor. `failcnt` se informa y no decide: también sube por la caché de archivos.

| Corrida | Contenedor | CPU (núcleos) | Límite | Frenado (%) | Memoria sin caché, máx. (MiB) | Límite (MiB) | failcnt |
| --- | --- | --- | --- | --- | --- | --- | --- |
| a1-600-r1-i1 | influxdb | 0,0136 | 0,5 | 0,0 | 49,0 | 352 | 0 |
| a1-600-r1-i1 | nats | 0,2025 | 0,5 | 0,1 | 74,1 | 192 | 0 |
| a1-600-r1-i1 | nucleo | 0,2236 | 0,25 | 42,4 | 11,3 | 32 | 0 |
| a1-600-r1-i1 | persistencia | 0,0959 | 0,25 | 0,0 | 11,3 | 32 | 0 |
| a1-800-r1-i1 | influxdb | 0,0161 | 0,5 | 0,0 | 51,6 | 352 | 0 |
| a1-800-r1-i1 | nats | 0,2257 | 0,5 | 0,5 | 76,3 | 192 | 0 |
| a1-800-r1-i1 | nucleo | 0,2498 | 0,25 | 97,2 | 9,9 | 32 | 0 |
| a1-800-r1-i1 | persistencia | 0,1053 | 0,25 | 0,0 | 11,9 | 32 | 0 |
| a1-1000-r1-i1 | influxdb | 0,0196 | 0,5 | 0,0 | 56,0 | 352 | 0 |
| a1-1000-r1-i1 | nats | 0,2335 | 0,5 | 0,9 | 88,2 | 192 | 0 |
| a1-1000-r1-i1 | nucleo | 0,25 | 0,25 | 100,0 | 11,2 | 32 | 0 |
| a1-1000-r1-i1 | persistencia | 0,1013 | 0,25 | 0,1 | 9,9 | 32 | 0 |
| a1-1200-r1-i1 | influxdb | 0,0213 | 0,5 | 0,0 | 56,7 | 352 | 0 |
| a1-1200-r1-i1 | nats | 0,235 | 0,5 | 1,2 | 99,5 | 192 | 0 |
| a1-1200-r1-i1 | nucleo | 0,2499 | 0,25 | 99,9 | 11,5 | 32 | 0 |
| a1-1200-r1-i1 | persistencia | 0,0995 | 0,25 | 0,2 | 11,6 | 32 | 0 |
| a1-1600-r1-i1 | influxdb | 0,0222 | 0,5 | 0,0 | 64,7 | 352 | 0 |
| a1-1600-r1-i1 | nats | 0,2391 | 0,5 | 1,8 | 139,3 | 192 | 0 |
| a1-1600-r1-i1 | nucleo | 0,2493 | 0,25 | 99,6 | 13,5 | 32 | 0 |
| a1-1600-r1-i1 | persistencia | 0,0994 | 0,25 | 0,0 | 12,0 | 32 | 0 |
| a1-1200-r2-i1 | influxdb | 0,0188 | 0,5 | 0,0 | 58,1 | 352 | 0 |
| a1-1200-r2-i1 | nats | 0,2286 | 0,5 | 1,2 | 98,8 | 192 | 0 |
| a1-1200-r2-i1 | nucleo | 0,2499 | 0,25 | 99,8 | 11,9 | 32 | 0 |
| a1-1200-r2-i1 | persistencia | 0,0989 | 0,25 | 0,0 | 12,0 | 32 | 0 |
| a1-1200-r3-i1 | influxdb | 0,018 | 0,5 | 0,1 | 109,2 | 352 | 0 |
| a1-1200-r3-i1 | nats | 0,2252 | 0,5 | 1,2 | 113,6 | 192 | 0 |
| a1-1200-r3-i1 | nucleo | 0,2499 | 0,25 | 99,7 | 11,5 | 32 | 0 |
| a1-1200-r3-i1 | persistencia | 0,0982 | 0,25 | 0,1 | 13,4 | 32 | 0 |
| a1-1600-rep-i1 | influxdb | 0,0174 | 0,5 | 0,0 | 66,5 | 352 | 0 |
| a1-1600-rep-i1 | nats | 0,2269 | 0,5 | 1,4 | 137,3 | 192 | 0 |
| a1-1600-rep-i1 | nucleo | 0,2498 | 0,25 | 99,6 | 13,0 | 32 | 0 |
| a1-1600-rep-i1 | persistencia | 0,098 | 0,25 | 0,1 | 11,9 | 32 | 0 |
| a1-2000-r1-i1 | influxdb | 0,0201 | 0,5 | 0,0 | 74,7 | 352 | 0 |
| a1-2000-r1-i1 | nats | 0,2343 | 0,5 | 1,9 | 160,8 | 192 | 0 |
| a1-2000-r1-i1 | nucleo | 0,2492 | 0,25 | 99,4 | 13,4 | 32 | 0 |
| a1-2000-r1-i1 | persistencia | 0,0991 | 0,25 | 0,1 | 11,8 | 32 | 0 |
| a1-2400-r1-i1 | influxdb | 0,021 | 0,5 | 0,0 | 80,7 | 352 | 0 |
| a1-2400-r1-i1 | nats | 0,2401 | 0,5 | 2,6 | 162,2 | 192 | 0 |
| a1-2400-r1-i1 | nucleo | 0,2485 | 0,25 | 99,0 | 13,4 | 32 | 0 |
| a1-2400-r1-i1 | persistencia | 0,1 | 0,25 | 0,1 | 11,9 | 32 | 0 |
| a2-1600-r1-i1 | influxdb | 0,0206 | 0,5 | 0,0 | 66,3 | 352 | 0 |
| a2-1600-r1-i1 | nats | 0,4095 | 0,5 | 5,4 | 146,6 | 192 | 0 |
| a2-1600-r1-i1 | nucleo | 0,4962 | 0,5 | 97,5 | 9,4 | 32 | 0 |
| a2-1600-r1-i1 | persistencia | 0,1908 | 0,25 | 0,9 | 11,9 | 32 | 0 |
| a2-2000-r1-i1 | influxdb | 0,0216 | 0,5 | 0,0 | 76,3 | 352 | 0 |
| a2-2000-r1-i1 | nats | 0,4147 | 0,5 | 5,4 | 151,5 | 192 | 0 |
| a2-2000-r1-i1 | nucleo | 0,4945 | 0,5 | 97,4 | 14,9 | 32 | 0 |
| a2-2000-r1-i1 | persistencia | 0,19 | 0,25 | 1,1 | 11,8 | 32 | 0 |
| a2-2400-r1-i1 | influxdb | 0,0231 | 0,5 | 0,0 | 83,0 | 352 | 0 |
| a2-2400-r1-i1 | nats | 0,4248 | 0,5 | 6,6 | 160,6 | 192 | 0 |
| a2-2400-r1-i1 | nucleo | 0,4923 | 0,5 | 96,8 | 13,0 | 32 | 0 |
| a2-2400-r1-i1 | persistencia | 0,1849 | 0,25 | 0,7 | 11,7 | 32 | 0 |
| a2-2400-r2-i1 | influxdb | 0,0231 | 0,5 | 0,0 | 82,9 | 352 | 0 |
| a2-2400-r2-i1 | nats | 0,4223 | 0,5 | 6,2 | 164,5 | 192 | 0 |
| a2-2400-r2-i1 | nucleo | 0,4912 | 0,5 | 96,5 | 13,5 | 32 | 0 |
| a2-2400-r2-i1 | persistencia | 0,184 | 0,25 | 0,9 | 11,6 | 32 | 0 |
| a2-2400-r3-i1 | influxdb | 0,0233 | 0,5 | 0,3 | 160,3 | 352 | 0 |
| a2-2400-r3-i1 | nats | 0,4221 | 0,5 | 6,0 | 180,3 | 192 | 0 |
| a2-2400-r3-i1 | nucleo | 0,4902 | 0,5 | 96,3 | 14,0 | 32 | 0 |
| a2-2400-r3-i1 | persistencia | 0,1838 | 0,25 | 1,0 | 12,3 | 32 | 0 |

## La notebook

Pico: una muestra de CPU total de más del 85 %, de una cada 5 s.

| Corrida | CPU total, mayor mediana de un minuto (%) | Frecuencia, minuto 2 (% de la nominal) | Frecuencia, último minuto | Picos | Energía |
| --- | --- | --- | --- | --- | --- |
| a1-600-r1-i1 | 24,0 | 195,0 | 199,0 | 0 | enchufada |
| a1-800-r1-i1 | 36,0 | 224,0 | 230,0 | 0 | enchufada |
| a1-1000-r1-i1 | 33,0 | 199,0 | 218,0 | 0 | enchufada |
| a1-1200-r1-i1 | 24,0 | 209,0 | 187,0 | 0 | enchufada |
| a1-1600-r1-i1 | 31,0 | 187,0 | 176,0 | 3 | enchufada |
| a1-1200-r2-i1 | 28,0 | 219,0 | 214,0 | 1 | enchufada |
| a1-1200-r3-i1 | 33,5 | 218,0 | 203,0 | 0 | enchufada |
| a1-1600-rep-i1 | 33,0 | 205,0 | 187,0 | 0 | enchufada |
| a1-2000-r1-i1 | 28,0 | 184,0 | 180,0 | 0 | enchufada |
| a1-2400-r1-i1 | 28,0 | 189,0 | 193,5 | 1 | enchufada |
| a2-1600-r1-i1 | 30,5 | 200,0 | 200,0 | 0 | enchufada |
| a2-2000-r1-i1 | 31,0 | 203,0 | 204,0 | 0 | enchufada |
| a2-2400-r1-i1 | 29,0 | 203,0 | 204,0 | 0 | enchufada |
| a2-2400-r2-i1 | 29,0 | 205,0 | 206,0 | 0 | enchufada |
| a2-2400-r3-i1 | 36,0 | 193,0 | 210,0 | 0 | enchufada |

## Latencia

En ms. Los percentiles son una cota superior, con pasos de 1 ms: 35 quiere decir menos de 35.

| Corrida | Espera | Fuente | Media | p50 | p95 | p99 | Lectura a cola, media | Espera en la cola y del lote, media | Escritura, media | Resultado |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| b1-adaptadores-100ms-r1-i1 | 100 | modbus-01 | 66,14 | 66 | 114 | 118 | 9,56 | 52,55 | 4,03 | sostiene |
| b1-adaptadores-100ms-r1-i1 | 100 | mqtt-01 | 68,55 | 69 | 115 | 123 | 11,98 | 52,93 | 3,63 | sostiene |
| b1-adaptadores-100ms-r1-i1 | 100 | todas | 67,34 | 68 | 115 | 122 | 10,77 | 52,74 | 3,83 | sostiene |
| b1-adaptadores-50ms-r1-i1 | 50 | modbus-01 | 43,13 | 46 | 70 | 84 | 9,9 | 29,29 | 3,94 | sostiene |
| b1-adaptadores-50ms-r1-i1 | 50 | mqtt-01 | 42,83 | 44 | 72 | 82 | 11,75 | 27,33 | 3,76 | sostiene |
| b1-adaptadores-50ms-r1-i1 | 50 | todas | 42,98 | 45 | 72 | 82 | 10,83 | 28,31 | 3,85 | sostiene |
| b1-adaptadores-20ms-r1-i1 | 20 | modbus-01 | 26,49 | 24 | 49 | 60 | 10,87 | 12,08 | 3,55 | sostiene |
| b1-adaptadores-20ms-r1-i1 | 20 | mqtt-01 | 29,47 | 28 | 48 | 75 | 13,1 | 12,49 | 3,88 | sostiene |
| b1-adaptadores-20ms-r1-i1 | 20 | todas | 27,98 | 26 | 48 | 69 | 11,98 | 12,28 | 3,72 | sostiene |
| b1-adaptadores-10ms-r1-i1 | 10 | modbus-01 | 20,59 | 21 | 33 | 54 | 9,98 | 7,23 | 3,37 | sostiene |
| b1-adaptadores-10ms-r1-i1 | 10 | mqtt-01 | 22,71 | 23 | 38 | 61 | 12,16 | 7,18 | 3,37 | sostiene |
| b1-adaptadores-10ms-r1-i1 | 10 | todas | 21,65 | 22 | 36 | 57 | 11,07 | 7,21 | 3,37 | sostiene |
| b1-generador-100ms-r1-i1 | 100 | carga-01 | 63,16 | 64 | 112 | 141 | 5,03 | 53,84 | 4,29 | sostiene |
| b1-generador-50ms-r1-i1 | 50 | carga-01 | 70,32 | 50 | 183 | 588 | 32,98 | 30,56 | 6,78 | sostiene |
| b1-generador-20ms-r1-i1 | 20 | carga-01 | 30,52 | 26 | 74 | 94 | 12,3 | 13,1 | 5,12 | sostiene |
| b1-generador-10ms-r1-i1 | 10 | carga-01 | 25,01 | 18 | 68 | 88 | 11,99 | 8,03 | 4,99 | sostiene |
| b1-adaptadores-100ms-r2-i1 | 100 | modbus-01 | 69,25 | 70 | 117 | 120 | 9,76 | 55,05 | 4,45 | sostiene |
| b1-adaptadores-100ms-r2-i1 | 100 | mqtt-01 | 68,01 | 69 | 115 | 127 | 12,09 | 51,48 | 4,45 | sostiene |
| b1-adaptadores-100ms-r2-i1 | 100 | todas | 68,63 | 70 | 116 | 125 | 10,92 | 53,27 | 4,45 | sostiene |
| b1-adaptadores-20ms-r2-i1 | 20 | modbus-01 | 24,28 | 23 | 39 | 44 | 9,5 | 11,66 | 3,13 | sostiene |
| b1-adaptadores-20ms-r2-i1 | 20 | mqtt-01 | 26,76 | 26 | 42 | 46 | 11,54 | 11,86 | 3,36 | sostiene |
| b1-adaptadores-20ms-r2-i1 | 20 | todas | 25,52 | 25 | 41 | 45 | 10,52 | 11,76 | 3,25 | sostiene |
| b1-adaptadores-100ms-r3-i1 | 100 | modbus-01 | 66,15 | 69 | 114 | 118 | 9,89 | 51,99 | 4,27 | sostiene |
| b1-adaptadores-100ms-r3-i1 | 100 | mqtt-01 | 70,45 | 72 | 119 | 128 | 13,13 | 52,89 | 4,43 | sostiene |
| b1-adaptadores-100ms-r3-i1 | 100 | todas | 68,3 | 70 | 117 | 125 | 11,51 | 52,44 | 4,35 | sostiene |
| b1-adaptadores-20ms-r3-i1 | 20 | modbus-01 | 24,77 | 24 | 40 | 44 | 9,43 | 12,05 | 3,29 | sostiene |
| b1-adaptadores-20ms-r3-i1 | 20 | mqtt-01 | 26,17 | 25 | 42 | 45 | 11,7 | 11,35 | 3,11 | sostiene |
| b1-adaptadores-20ms-r3-i1 | 20 | todas | 25,47 | 24 | 40 | 45 | 10,57 | 11,7 | 3,2 | sostiene |

## Lo que cuesta esperar menos

| Corrida | Espera | Escrituras por s | Eventos por lote | CPU de los contenedores | InfluxDB escribió (MiB) | NATS escribió (MiB) | En (s) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| b1-adaptadores-100ms-r1-i1 | 100 | 1,84 | 32,8 | 0,1068 | 1,29 | 4,96 | 120,0 |
| b1-adaptadores-50ms-r1-i1 | 50 | 2,8 | 21,4 | 0,1232 | 1,76 | 5,88 | 120,0 |
| b1-adaptadores-20ms-r1-i1 | 20 | 3,73 | 16,1 | 0,1625 | 2,16 | 6,26 | 120,0 |
| b1-adaptadores-10ms-r1-i1 | 10 | 4,48 | 13,4 | 0,2056 | 2,57 | 6,31 | 120,0 |
| b1-generador-100ms-r1-i1 | 100 | 9,49 | 63,3 | 0,5496 | 6,0 | 25,44 | 121,0 |
| b1-generador-50ms-r1-i1 | 50 | 16,36 | 36,7 | 0,6507 | 9,32 | 26,49 | 121,6 |
| b1-generador-20ms-r1-i1 | 20 | 32,21 | 18,6 | 0,6835 | 16,95 | 27,08 | 121,0 |
| b1-generador-10ms-r1-i1 | 10 | 49,83 | 12,0 | 0,7287 | 25,08 | 27,05 | 121,0 |
| b1-adaptadores-100ms-r2-i1 | 100 | 2,32 | 25,9 | 0,1158 | 1,53 | 6,18 | 120,0 |
| b1-adaptadores-20ms-r2-i1 | 20 | 3,33 | 18,0 | 0,1601 | 2,0 | 5,84 | 120,0 |
| b1-adaptadores-100ms-r3-i1 | 100 | 2,35 | 25,5 | 0,1167 | 1,54 | 6,51 | 120,0 |
| b1-adaptadores-20ms-r3-i1 | 20 | 3,25 | 18,4 | 0,1604 | 1,96 | 5,79 | 120,0 |

## Conclusión de cada tanda

`agotado` es lo que marcó la regla para elegir qué límite duplicar, no una causa probada. `a1-causa` y `a2` dejaron la causa sin identificar.

```json
{
 "a1": {
  "confirmado": 1200,
  "fallo": 1600,
  "corrida": "a1-1600-r1-i1",
  "motivos": [
   "el generador se atrasó 4,3 s"
  ],
  "notebook": [],
  "agotado": [
   "nucleo",
   "cpu"
  ]
 },
 "a1-causa": {
  "confirmado": 1200,
  "desde": 1600,
  "fallo": null,
  "motivos": [],
  "notebook": [],
  "agotado": null,
  "duplicar": [
   "nucleo",
   "cpu"
  ],
  "se_prueba_la_causa": false
 },
 "a2": {
  "cambios": {
   "NUCLEO_CPU": "0.5"
  },
  "confirmado": 2400,
  "causa_probada": false,
  "fallo": null,
  "motivos": [],
  "notebook": [],
  "agotado": null
 },
 "b1": {
  "elegida": 100,
  "descartadas": {
   "100": [
    "adaptadores: p95 de 50 ms o más",
    "generador: p95 de 50 ms o más"
   ],
   "50": [
    "adaptadores: p95 de 50 ms o más",
    "generador: p95 de 50 ms o más",
    "generador: 0.101 núcleos más que con 100 ms"
   ],
   "20": [
    "adaptadores: 0.056 núcleos más que con 100 ms",
    "generador: p95 de 50 ms o más",
    "generador: 0.134 núcleos más que con 100 ms"
   ],
   "10": [
    "adaptadores: 0.099 núcleos más que con 100 ms",
    "generador: p95 de 50 ms o más",
    "generador: 0.179 núcleos más que con 100 ms"
   ]
  },
  "confirmada": null,
  "queda": 100
 },
 "b1-20ms": {
  "queda": 100,
  "corridas": [
   {
    "nombre": "b1-adaptadores-100ms-r1-i1",
    "estado": "sostiene",
    "cpu_total": 0.1068,
    "media": 67.34,
    "p95": 115
   },
   {
    "nombre": "b1-adaptadores-20ms-r1-i1",
    "estado": "sostiene",
    "cpu_total": 0.1625,
    "media": 27.98,
    "p95": 48
   },
   {
    "nombre": "b1-adaptadores-100ms-r2-i1",
    "estado": "sostiene",
    "cpu_total": 0.1158,
    "media": 68.63,
    "p95": 116
   },
   {
    "nombre": "b1-adaptadores-20ms-r2-i1",
    "estado": "sostiene",
    "cpu_total": 0.1601,
    "media": 25.52,
    "p95": 41
   },
   {
    "nombre": "b1-adaptadores-100ms-r3-i1",
    "estado": "sostiene",
    "cpu_total": 0.1167,
    "media": 68.3,
    "p95": 117
   },
   {
    "nombre": "b1-adaptadores-20ms-r3-i1",
    "estado": "sostiene",
    "cpu_total": 0.1604,
    "media": 25.47,
    "p95": 40
   }
  ]
 }
}
```
