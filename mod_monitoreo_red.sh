#!/bin/bash
# ==============================================================================
# PROYECTO FINAL
# Sistema de Administración del Servidor - Clínica Veterinaria
# Archivo: mod_monitoreo_red.sh (Opción 6: Tráfico y Red - Wireshark/Nmap/Iftop)
# ==============================================================================
# Herramientas de seguridad y monitoreo de red en tiempo real:
#   - Wireshark / tshark : captura y análisis de paquetes
#   - Nmap               : descubrimiento de equipos y auditoría de puertos
#   - Iftop              : consumo de ancho de banda por conexión
# Solo debe usarse sobre la red y los equipos propios de la clínica.
# Sistema objetivo: AlmaLinux 8 / 9 (dnf + EPEL).
# ==============================================================================

# --- Validación de root (por si se ejecuta sin pasar por main.sh) ------------
if [[ $EUID -ne 0 ]]; then
    echo -e "\033[1;31m[ERROR] Este módulo debe ejecutarse como root (usa: sudo ./main.sh)\033[0m"
    exit 1
fi

# --- Colores: se usan los exportados por main.sh o estos por defecto ---------
VERDE="${VERDE:-\033[1;32m}"
CYAN="${CYAN:-\033[1;36m}"
AMARILLO="${AMARILLO:-\033[1;33m}"
ROJO="${ROJO:-\033[1;31m}"
BLANCO="${BLANCO:-\033[1;37m}"
RESET="${RESET:-\033[0m}"

# --- Rutas --------------------------------------------------------------------
LOG_DIR="/var/log/veterinaria"
LOG_FILE="$LOG_DIR/monitoreo.log"
DIR_CAPTURAS="$LOG_DIR/capturas"
DIR_REPORTES="$LOG_DIR/reportes_nmap"

mkdir -p "$DIR_CAPTURAS" "$DIR_REPORTES"

# Ctrl+C detiene la herramienta en curso (tshark, iftop, nmap) y regresa al
# menú, sin cerrar este módulo ni el menú principal.
trap 'echo -e "\n${AMARILLO}[i] Monitoreo detenido.${RESET}"' INT

# ==============================================================================
# FUNCIONES DE APOYO
# ==============================================================================
pausa() {
    echo ""
    read -rp "Presiona [Enter] para continuar..."
}

registrar() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') [RED] $1" >> "$LOG_FILE"
}

encabezado() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}   🐾 SEGURIDAD Y MONITOREO DE RED - CLÍNICA VETERINARIA 🐾${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${BLANCO}   $1${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
}

# Habilita EPEL (iftop vive ahí) una sola vez
preparar_epel() {
    rpm -q epel-release >/dev/null 2>&1 && return 0
    echo -e "${AMARILLO}[*] Habilitando el repositorio EPEL...${RESET}"
    dnf install -y epel-release >/dev/null
}

# Instala un paquete con dnf si el comando no existe.
# Nombres en AlmaLinux: tshark -> wireshark-cli, wireshark (GUI) -> wireshark
asegurar_herramienta() {
    local comando="$1" paquete="$2"
    command -v "$comando" >/dev/null 2>&1 && return 0

    if ! command -v dnf >/dev/null 2>&1; then
        echo -e "${ROJO}[ERROR] No se encontró 'dnf'. Este módulo es para AlmaLinux 8/9.${RESET}"
        return 1
    fi
    echo -e "${AMARILLO}[*] '$comando' no está instalado. Instalando '$paquete'...${RESET}"
    [[ "$paquete" == "iftop" ]] && preparar_epel
    dnf install -y "$paquete"

    if command -v "$comando" >/dev/null 2>&1; then
        echo -e "${VERDE}[OK] '$paquete' instalado correctamente.${RESET}"
        registrar "Instalado $paquete"
        return 0
    fi
    echo -e "${ROJO}[ERROR] No se pudo instalar '$paquete'.${RESET}"
    return 1
}

interfaz_predeterminada() {
    ip route 2>/dev/null | awk '/^default/ {print $5; exit}'
}

# Pide la interfaz de red; deja el resultado en la variable global IFACE
elegir_interfaz() {
    local def
    def=$(interfaz_predeterminada)
    echo -e "${BLANCO}Interfaces disponibles:${RESET}"
    ip -o -4 addr show | awk '$2 != "lo" {printf "   - %-12s %s\n", $2, $4}'
    read -rp "Interfaz a monitorear [${def:-eth0}]: " IFACE
    IFACE="${IFACE:-${def:-eth0}}"
    if ! ip link show "$IFACE" >/dev/null 2>&1; then
        echo -e "${ROJO}[!] La interfaz '$IFACE' no existe.${RESET}"
        return 1
    fi
}

# Red de la clínica en formato CIDR (ej. 192.168.1.10/24)
red_local() {
    local iface
    iface=$(interfaz_predeterminada)
    ip -o -4 addr show "$iface" 2>/dev/null | awk '{print $4; exit}'
}

# Valida un objetivo (IP, red CIDR o nombre de host) para evitar entradas raras
objetivo_valido() {
    [[ "$1" =~ ^[A-Za-z0-9.:/_-]+$ ]]
}

hay_entorno_grafico() {
    [[ -n "$DISPLAY" || -n "$WAYLAND_DISPLAY" ]] || ls /tmp/.X11-unix/X* >/dev/null 2>&1
}

# Ejecuta un programa gráfico como el usuario que lanzó sudo, en segundo plano
ejecutar_como_usuario_grafico() {
    local usuario="$SUDO_USER" uid home wayland
    uid=$(id -u "$usuario")
    home=$(getent passwd "$usuario" | cut -d: -f6)
    wayland="${WAYLAND_DISPLAY:-}"
    [[ -z "$wayland" && -S "/run/user/$uid/wayland-0" ]] && wayland="wayland-0"

    sudo -u "$usuario" env \
        DISPLAY="${DISPLAY:-:0}" \
        XAUTHORITY="${XAUTHORITY:-$home/.Xauthority}" \
        WAYLAND_DISPLAY="$wayland" \
        XDG_RUNTIME_DIR="/run/user/$uid" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
        "$@" >/dev/null 2>&1 &
}

# ==============================================================================
# WIRESHARK / TSHARK
# ==============================================================================
abrir_wireshark() {
    encabezado "Wireshark - Captura gráfica en tiempo real"
    if ! hay_entorno_grafico; then
        echo -e "${ROJO}[!] No se detectó entorno gráfico. Usa la captura en terminal (tshark).${RESET}"
        pausa; return
    fi
    asegurar_herramienta wireshark wireshark || { pausa; return; }
    elegir_interfaz || { pausa; return; }

    if [[ -n "$SUDO_USER" && "$SUDO_USER" != "root" ]]; then
        # Wireshark no debe correr como root: se abre con el usuario gráfico
        # En AlmaLinux, dumpcap pertenece al grupo 'wireshark' y tiene permiso
        # de captura (cap_net_raw): basta con agregar al usuario a ese grupo.
        getent group wireshark >/dev/null || groupadd -r wireshark
        usermod -aG wireshark "$SUDO_USER"
        ejecutar_como_usuario_grafico sg wireshark -c "wireshark -i $IFACE -k"
    else
        wireshark -i "$IFACE" -k >/dev/null 2>&1 &
    fi

    registrar "Wireshark abierto en $IFACE"
    echo -e "${VERDE}[OK] Wireshark se está abriendo capturando en '$IFACE'.${RESET}"
    echo -e "${BLANCO}Filtros útiles para escribir en la barra de Wireshark:${RESET}"
    echo "   http            -> tráfico web del sistema de citas"
    echo "   dns             -> nombres de dominio consultados"
    echo "   ip.addr==X.X.X.X -> todo el tráfico de un equipo"
    echo "   tcp.port==3306  -> consultas a la base de datos (MySQL/MariaDB)"
    pausa
}

captura_tshark() {
    # $1 = filtro de captura (BPF), $2 = descripción
    local filtro="$1" desc="$2"
    asegurar_herramienta tshark wireshark-cli || { pausa; return; }
    elegir_interfaz || { pausa; return; }
    echo -e "\n${VERDE}[*] Capturando $desc en '$IFACE'. Presiona Ctrl+C para detener.${RESET}\n"
    registrar "tshark ($desc) en $IFACE"
    if [[ -n "$filtro" ]]; then
        tshark -i "$IFACE" -f "$filtro"
    else
        tshark -i "$IFACE"
    fi
    pausa
}

guardar_captura() {
    encabezado "Guardar captura de evidencia (.pcap)"
    asegurar_herramienta tshark wireshark-cli || { pausa; return; }
    elegir_interfaz || { pausa; return; }
    read -rp "Duración de la captura en segundos [60]: " seg
    seg="${seg:-60}"
    [[ "$seg" =~ ^[0-9]+$ ]] || { echo -e "${ROJO}[!] Duración no válida.${RESET}"; pausa; return; }

    local archivo="$DIR_CAPTURAS/captura_$(date '+%Y%m%d_%H%M%S').pcap"
    echo -e "${AMARILLO}[*] Capturando $seg segundos...${RESET}"
    tshark -i "$IFACE" -a duration:"$seg" -w "$archivo" -q
    chmod 644 "$archivo" 2>/dev/null
    echo -e "${VERDE}[OK] Captura guardada en: $archivo${RESET}"
    echo -e "${BLANCO}Resumen de protocolos:${RESET}"
    tshark -r "$archivo" -q -z io,phs 2>/dev/null | head -25
    registrar "Captura guardada $archivo"
    pausa
}

menu_wireshark() {
    while true; do
        encabezado "WIRESHARK / TSHARK - Análisis de paquetes"
        echo -e "   ${VERDE}1)${RESET} Abrir Wireshark (interfaz gráfica, tiempo real)"
        echo -e "   ${VERDE}2)${RESET} Captura en terminal: todo el tráfico"
        echo -e "   ${VERDE}3)${RESET} Captura en terminal: solo tráfico web (80/443)"
        echo -e "   ${VERDE}4)${RESET} Captura en terminal: solo consultas DNS"
        echo -e "   ${VERDE}5)${RESET} Captura en terminal: tráfico de un equipo específico"
        echo -e "   ${VERDE}6)${RESET} Guardar captura de evidencia (.pcap)"
        echo -e "   ${VERDE}7)${RESET} Ver capturas guardadas"
        echo -e "   ${ROJO}0)${RESET} Volver"
        echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
        read -rp "Seleccione una opción: " op

        case $op in
            1) abrir_wireshark ;;
            2) encabezado "Captura de todo el tráfico"; captura_tshark "" "todo el tráfico" ;;
            3) encabezado "Captura de tráfico web"; captura_tshark "tcp port 80 or tcp port 443" "tráfico web" ;;
            4) encabezado "Captura de consultas DNS"; captura_tshark "udp port 53" "consultas DNS" ;;
            5)
                encabezado "Captura de un equipo específico"
                read -rp "IP del equipo (ej. PC de recepción): " ip_eq
                if objetivo_valido "$ip_eq"; then
                    captura_tshark "host $ip_eq" "tráfico de $ip_eq"
                else
                    echo -e "${ROJO}[!] IP no válida.${RESET}"; pausa
                fi ;;
            6) guardar_captura ;;
            7)
                encabezado "Capturas guardadas en $DIR_CAPTURAS"
                ls -lh "$DIR_CAPTURAS" 2>/dev/null | tail -n +2 || true
                pausa ;;
            0) return ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# NMAP
# ==============================================================================
ejecutar_nmap() {
    # $1 = descripción, resto = argumentos de nmap. Guarda reporte en texto.
    local desc="$1"; shift
    local reporte="$DIR_REPORTES/nmap_$(date '+%Y%m%d_%H%M%S').txt"
    echo -e "\n${AMARILLO}[*] $desc ...${RESET}\n"
    nmap "$@" -oN "$reporte"
    echo -e "\n${VERDE}[OK] Reporte guardado en: $reporte${RESET}"
    registrar "nmap: $desc ($*)"
}

menu_nmap() {
    asegurar_herramienta nmap nmap || { pausa; return; }
    while true; do
        local red
        red=$(red_local)
        encabezado "NMAP - Descubrimiento y auditoría de la red"
        echo -e "   Red de la clínica detectada: ${VERDE}${red:-no detectada}${RESET}\n"
        echo -e "   ${VERDE}1)${RESET} Descubrir equipos conectados a la red de la clínica"
        echo -e "   ${VERDE}2)${RESET} Escanear puertos abiertos de un equipo"
        echo -e "   ${VERDE}3)${RESET} Detectar servicios, versiones y sistema operativo"
        echo -e "   ${VERDE}4)${RESET} Auditoría de seguridad de ESTE servidor"
        echo -e "   ${VERDE}5)${RESET} Ver reportes guardados"
        echo -e "   ${ROJO}0)${RESET} Volver"
        echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
        read -rp "Seleccione una opción: " op

        case $op in
            1)
                read -rp "Red a explorar [${red}]: " obj
                obj="${obj:-$red}"
                if objetivo_valido "$obj"; then
                    ejecutar_nmap "Buscando equipos activos en $obj" -sn "$obj"
                else
                    echo -e "${ROJO}[!] Red no válida.${RESET}"
                fi
                pausa ;;
            2)
                read -rp "IP o nombre del equipo: " obj
                if objetivo_valido "$obj"; then
                    ejecutar_nmap "Escaneando puertos de $obj" -sS -T4 "$obj"
                else
                    echo -e "${ROJO}[!] Objetivo no válido.${RESET}"
                fi
                pausa ;;
            3)
                read -rp "IP o nombre del equipo: " obj
                if objetivo_valido "$obj"; then
                    ejecutar_nmap "Detectando servicios y SO de $obj" -sV -O -T4 "$obj"
                else
                    echo -e "${ROJO}[!] Objetivo no válido.${RESET}"
                fi
                pausa ;;
            4)
                ejecutar_nmap "Auditando los puertos expuestos del servidor" -sV -T4 -p- localhost
                echo -e "\n${BLANCO}Revisa que solo estén abiertos los servicios que la clínica usa"
                echo -e "(ej. 22 SSH, 80/443 web, 3306 solo si la base de datos es remota).${RESET}"
                pausa ;;
            5)
                encabezado "Reportes guardados en $DIR_REPORTES"
                ls -lh "$DIR_REPORTES" 2>/dev/null | tail -n +2
                echo ""
                read -rp "Nombre de un reporte para verlo (Enter para volver): " rep
                if [[ -n "$rep" && -f "$DIR_REPORTES/$(basename "$rep")" ]]; then
                    less "$DIR_REPORTES/$(basename "$rep")"
                fi ;;
            0) return ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# IFTOP
# ==============================================================================
lanzar_iftop() {
    # $1 = filtro (opcional), $2 = descripción
    asegurar_herramienta iftop iftop || { pausa; return; }
    elegir_interfaz || { pausa; return; }
    echo -e "\n${VERDE}[*] Mostrando $2 en '$IFACE'.${RESET}"
    echo -e "${BLANCO}    Dentro de iftop: 'p' muestra puertos, 'n' alterna nombres, 'q' sale.${RESET}"
    sleep 2
    registrar "iftop ($2) en $IFACE"
    if [[ -n "$1" ]]; then
        iftop -i "$IFACE" -P -f "$1"
    else
        iftop -i "$IFACE" -P
    fi
}

menu_iftop() {
    while true; do
        encabezado "IFTOP - Consumo de ancho de banda en tiempo real"
        echo -e "   ${VERDE}1)${RESET} Todo el tráfico de la interfaz"
        echo -e "   ${VERDE}2)${RESET} Solo tráfico web (80/443)"
        echo -e "   ${VERDE}3)${RESET} Tráfico de un equipo específico"
        echo -e "   ${ROJO}0)${RESET} Volver"
        echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
        read -rp "Seleccione una opción: " op

        case $op in
            1) encabezado "Iftop - todo el tráfico"; lanzar_iftop "" "todo el tráfico" ;;
            2) encabezado "Iftop - tráfico web"; lanzar_iftop "port 80 or port 443" "el tráfico web" ;;
            3)
                encabezado "Iftop - equipo específico"
                read -rp "IP del equipo: " ip_eq
                if objetivo_valido "$ip_eq"; then
                    lanzar_iftop "host $ip_eq" "el tráfico de $ip_eq"
                else
                    echo -e "${ROJO}[!] IP no válida.${RESET}"; pausa
                fi ;;
            0) return ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# EXTRAS DE SEGURIDAD
# ==============================================================================
conexiones_activas() {
    encabezado "Conexiones activas y puertos en escucha del servidor"
    echo -e "${AMARILLO}Puertos en escucha (servicios publicados):${RESET}"
    ss -tulnp | awk 'NR==1 || /LISTEN|UNCONN/'
    echo ""
    echo -e "${AMARILLO}Conexiones establecidas en este momento:${RESET}"
    ss -tnp state established
    echo ""
    echo -e "${AMARILLO}Equipos con más conexiones abiertas:${RESET}"
    ss -tn state established | awk 'NR>1 {split($4,a,":"); print a[1]}' \
        | sort | uniq -c | sort -rn | head -5
    pausa
}

intentos_fallidos_ssh() {
    encabezado "Intentos fallidos de acceso al servidor (SSH)"
    local salida
    # En AlmaLinux los accesos se registran en /var/log/secure
    if [[ -f /var/log/secure ]]; then
        salida=$(grep -ah "Failed password" /var/log/secure*)
    else
        salida=$(journalctl -u sshd --no-pager 2>/dev/null | grep "Failed password")
    fi
    if [[ -z "$salida" ]]; then
        echo -e "${VERDE}[OK] No hay intentos fallidos registrados.${RESET}"
    else
        echo -e "${AMARILLO}Últimos 10 intentos:${RESET}"
        echo "$salida" | tail -n 10
        echo -e "\n${ROJO}IPs con más intentos fallidos:${RESET}"
        echo "$salida" | grep -oE 'from [0-9.]+' | awk '{print $2}' \
            | sort | uniq -c | sort -rn | head -5
    fi
    registrar "Consulta de intentos fallidos SSH"
    pausa
}

instalar_todas() {
    encabezado "Verificar / instalar herramientas de red"
    asegurar_herramienta nmap nmap
    asegurar_herramienta iftop iftop
    asegurar_herramienta tshark wireshark-cli
    if hay_entorno_grafico; then
        asegurar_herramienta wireshark wireshark
    fi
    echo ""
    for c in nmap iftop tshark wireshark; do
        if command -v "$c" >/dev/null 2>&1; then
            echo -e "   ${VERDE}✔${RESET} $c"
        else
            echo -e "   ${ROJO}✘${RESET} $c"
        fi
    done
    pausa
}

# ==============================================================================
# MENÚ DEL MÓDULO
# ==============================================================================
while true; do
    encabezado "Opción 6 - Monitoreo de Tráfico y Red"
    echo -e "${AMARILLO}  MONITOREO EN TIEMPO REAL:${RESET}"
    echo -e "   ${VERDE}1)${RESET} Wireshark / tshark - Captura y análisis de paquetes"
    echo -e "   ${VERDE}2)${RESET} Nmap   - Equipos conectados y puertos abiertos"
    echo -e "   ${VERDE}3)${RESET} Iftop  - Ancho de banda por conexión"
    echo ""
    echo -e "${AMARILLO}  SEGURIDAD DEL SERVIDOR:${RESET}"
    echo -e "   ${VERDE}4)${RESET} Conexiones activas y puertos en escucha"
    echo -e "   ${VERDE}5)${RESET} Intentos fallidos de acceso (SSH)"
    echo -e "   ${VERDE}6)${RESET} Verificar / instalar herramientas"
    echo ""
    echo -e "   ${ROJO}0)${RESET} Volver al menú principal"
    echo -e "${CYAN}=================================================================${RESET}"
    read -rp "Seleccione una opción [0-6]: " opcion

    case $opcion in
        1) menu_wireshark ;;
        2) menu_nmap ;;
        3) menu_iftop ;;
        4) conexiones_activas ;;
        5) intentos_fallidos_ssh ;;
        6) instalar_todas ;;
        0) exit 0 ;;
        *) echo -e "\n${ROJO}[!] Opción no válida. Intente de nuevo.${RESET}"; sleep 1.5 ;;
    esac
done
