enviar() { n=0; until printf 'POST /lecturas HTTP/1.1\r\nHost: nucleo\r\nContent-Type: application/json\r\nContent-Length: %s\r\n\r\n%s' "${#1}" "$1" | nc -w 1 prueba-a11-nucleo 8080; do n=$((n+1)); [ $n -ge 20 ] && return 1; sleep 0.2; done; }
enviar '{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000000}'
enviar '{"fuente":"mqtt-01","origen":"planta/linea1/compresor-2:presion_bar","valor":1.25,"timestamp":1794830400250000000}'
enviar '{"fuente":"modbus-01","origen":"holding:0","valor":235,"timestamp":1794830400000000000}'
enviar '{"fuente":"modbus-01","origen":"holding:2","valor":-1.5e-7,"timestamp":-1}'