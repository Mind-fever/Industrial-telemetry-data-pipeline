| Forma | Cuota de CPU | Muestras por segundo | CPU según el cgroup, núcleos | Parte que registró el perfil | Reparto que dio, y el verdadero |
|---|---|---|---|---|---|
| sin parar | sin | 100 | 2,0105 / 2,0062 / 2,0065 | 99,5 % / 99,5 % / 99,6 % | 70,1 / 19,6 / 10,3; 70,5 / 19,3 / 10,2; 69,5 / 20,4 / 10,1 (70,0 / 20,0 / 10,0) |
| de a ratos | sin | 100 | 0,4396 / 0,3955 / 0,4551 | 66,5 % / 65,1 % / 67,2 % | 69,7 / 20,4 / 9,9; 70,8 / 19,8 / 9,5; 70,2 / 19,3 / 10,5 (70,0 / 20,0 / 10,0) |
| de a ratos | sin | 20 | 0,4409 / 0,4374 / 0,4225 | 98,7 % / 99,8 % / 99,2 % | 69,8 / 17,9 / 12,3; 71,3 / 18,3 / 10,4; 68,5 / 21,9 / 9,7 (70,0 / 20,0 / 10,0) |
| sin parar | sin | 20 | 2,0032 / 2,0029 / 2,0031 | 99,8 % / 99,8 % / 99,8 % | 70,8 / 20,3 / 8,9; 70,7 / 20,1 / 9,2; 69,1 / 21,3 / 9,6 (70,0 / 20,0 / 10,0) |
| sin parar | 0,25 | 100 | 0,2502 / 0,2499 / 0,2498 | 98,0 % / 98,1 % / 98,2 % | 72,2 / 19,2 / 8,6; 70,9 / 18,5 / 10,5; 73,3 / 15,8 / 10,8 (70,0 / 20,0 / 10,0) |
| de a ratos | 0,25 | 100 | 0,2499 / 0,2499 / 0,25 | 55,6 % / 54,8 % / 54,9 % | 68,7 / 21,0 / 10,3; 68,4 / 20,6 / 11,0; 69,9 / 22,0 / 8,1 (70,0 / 20,0 / 10,0) |
| de a ratos | 0,25 | 20 | 0,2499 / 0,2499 / 0,2499 | 97,0 % / 98,1 % / 97,7 % | 72,4 / 20,8 / 6,8; 67,6 / 19,7 / 12,7; 71,3 / 19,0 / 9,7 (70,0 / 20,0 / 10,0) |
| sin parar | 0,25 | 20 | 0,2498 / 0,2502 / 0,2502 | 98,9 % / 98,6 % / 98,6 % | 64,1 / 28,1 / 7,8; 69,2 / 26,9 / 3,9; 62,7 / 15,3 / 22,0 (70,0 / 20,0 / 10,0) |
| por fases | 0,25 | 20 | 0,2502 / 0,25 / 0,2503 | 98,6 % / 98,5 % / 98,5 % | 85,0 / 15,0 / 0,0; 86,3 / 13,7 / 0,0; 79,7 / 20,3 / 0,0 (87,7 / 8,5 / 3,8) |
| sin parar | 0,5 | 100 | 0,5002 / 0,5003 / 0,5003 | 98,7 % / 98,5 % / 98,8 % | 71,6 / 18,1 / 10,3; 71,6 / 19,7 / 8,7; 69,4 / 20,9 / 9,7 (70,0 / 20,0 / 10,0) |
| de a ratos | 0,5 | 100 | 0,4998 / 0,4738 / 0,4999 | 62,8 % / 69,3 % / 61,7 % | 69,7 / 20,5 / 9,8; 70,0 / 20,1 / 9,9; 70,2 / 19,5 / 10,4 (70,0 / 20,0 / 10,0) |
| de a ratos | 0,5 | 20 | 0,4478 / 0,4219 / 0,4497 | 99,0 % / 99,4 % / 98,8 % | 70,2 / 20,7 / 9,1; 73,1 / 17,2 / 9,8; 68,7 / 21,9 / 9,4 (70,0 / 20,0 / 10,0) |
| sin parar | 0,5 | 20 | 0,5002 / 0,5 / 0,5 | 99,4 % / 99,3 % / 99,3 % | 73,1 / 17,3 / 9,6; 70,3 / 21,0 / 8,7; 68,6 / 20,4 / 11,0 (70,0 / 20,0 / 10,0) |
| por fases | 0,5 | 20 | 0,5001 / 0,5002 / 0,5002 | 99,3 % / 99,3 % / 99,4 % | 86,4 / 13,6 / 0,0; 86,0 / 13,4 / 0,5; 89,0 / 11,0 / 0,0 (74,6 / 17,0 / 8,4) |

Kernel que corre: CONFIG_HIGH_RES_TIMERS=y, CONFIG_HZ=100, CONFIG_NO_HZ_COMMON=y, CONFIG_NO_HZ_IDLE=y, CONFIG_PERF_EVENTS=y, CONFIG_POSIX_CPU_TIMERS_TASK_WORK=y.

**Por qué faltan muestras:** Causa confirmada en el programa chico: es el tic del kernel. Que el núcleo se pueda perfilar a 20 por segundo lo dice su propia cobertura, no esta.

**Con 0,25 de CPU:**

- De a ratos a 100 falta más que sin cuota: se reproduce lo de la 004.
- La cuota sola no hace perder muestras: sin parar se registran todas.
- Sin parar a 20: sirve.
- De a ratos a 20: sirve.
- Por fases a 20: no sirve (trabajoB dio 16 % y es 9 %).

**Con 0,5 de CPU:**

- No se concluye: la cuota no se llenó en de a ratos a 100, de a ratos a 20.

**perf en este kernel:** {"funciona": true, "cobertura_pct": 97.1, "partes_pct": {"trabajoA": 70.1, "trabajoB": 19.9, "trabajoC": 10.0}, "sirve": "sí"}

**No se sabe en qué gasta CPU el núcleo, y hace falta otra herramienta.** Ninguna combinación quedó completa:

- Con 1,0 CPU, 2400 ev/s: en la prueba corta, corta-20270101-080204-10-2400-a20 registró 89,2 %.
- Con 1,0 CPU, 600 ev/s: nucleo-10-600-con-r1-i1 registró 86,7 %.
