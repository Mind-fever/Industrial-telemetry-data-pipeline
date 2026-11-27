# Imagen de captura de A11: tcpdump captura y tshark decodifica, sobre la misma
# base Alpine de los componentes propios. Es una herramienta de verificación,
# fuera del middleware: corre en un contenedor aparte que comparte la red del
# contenedor observado (--network container:...), sin límite y fuera del
# presupuesto de A4, 4.7. capturar-red.ps1 la construye la primera vez.
#
# tshark rearma los cuerpos HTTP que llegan en varios segmentos TCP y une cada
# respuesta Modbus con su pedido dentro de la misma conexión: un decodificador
# estándar en lugar de uno propio.
#
# Versiones fijas, consultadas en el repositorio de Alpine 3.24 el 26/11/2026
# (tcpdump y libpcap en main, tshark y wireshark-common en community). Alpine
# retira las revisiones viejas de un paquete cuando publica una nueva: si el
# build falla porque la versión ya no está, hay que fijar la nueva, cambiar el
# nombre de la imagen en comun.ps1 ($ImagenCaptura) y registrarla, no quitar
# el número.
FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
RUN apk add --no-cache tcpdump=4.99.6-r1 libpcap=1.10.7-r0 tshark=4.6.9-r0 wireshark-common=4.6.9-r0
ENTRYPOINT ["tcpdump"]
