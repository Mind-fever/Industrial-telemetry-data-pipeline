estado=inicio
while true; do
  if wget -q -T 1 -O /dev/null http://influxdb:8086/ping; then
    if [ "$estado" != ok ]; then
      echo "persistencia de juguete (datos inventados para la prueba): telemetria: InfluxDB respondió 204 (primera escritura desde el arranque o desde el último fallo): se confirman 1 mensajes"
      if [ "$estado" = fallo ]; then nats -s nats://nats:4222 consumer next TELEMETRIA persistencia --count 3 --ack --wait 5s > /dev/null 2>&1; fi
      estado=ok
    fi
  elif [ "$estado" != fallo ]; then
    echo "persistencia de juguete (datos inventados para la prueba): telemetria: escritura fallida, 3 mensajes quedan para reentrega (se registra solo el primer fallo hasta el próximo 204): error inventado"
    estado=fallo
  fi
  sleep 0.2
done