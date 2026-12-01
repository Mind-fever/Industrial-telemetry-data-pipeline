i=0
while [ $i -lt 30 ]; do
  ts=$((1795000000000000000 + i))
  nats -s nats://nats:4222 pub metricas.prueba "{\"medicion\":\"contadores\",\"etiquetas\":{\"componente\":\"prueba\"},\"enteros\":{\"arranque\":1,\"leidas\":$i},\"timestamp\":$ts}" > /dev/null 2>&1
  i=$((i+1))
  sleep 0.3
done
nats -s nats://nats:4222 pub metricas.prueba 'esto no es una muestra' > /dev/null 2>&1
