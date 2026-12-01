#!/bin/bash
# ==============================================================================
# PROYECTO FINAL
# Sistema de Administración del Servidor - Clínica Veterinaria
# Archivo: mod_monitoreo_web.sh (Opción 5: Monitoreo Web - Nagios / Cacti)
# ==============================================================================
# Instala, configura y abre en el navegador las herramientas de monitoreo web:
#   - Nagios 4 : estado en tiempo real de equipos y servicios de la clínica
#   - Cacti    : gráficas históricas de CPU, memoria, red y disco
# Sistema objetivo: AlmaLinux 8 / 9 (dnf + EPEL, httpd, firewalld, SELinux).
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

# --- Rutas y constantes -------------------------------------------------------
LOG_DIR="/var/log/veterinaria"
LOG_FILE="$LOG_DIR/monitoreo.log"
URL_NAGIOS="http://localhost/nagios"
URL_CACTI="http://localhost/cacti"
NAGIOS_CFG="/etc/nagios/nagios.cfg"
NAGIOS_CONF_D="/etc/nagios/conf.d"
NAGIOS_EQUIPOS="$NAGIOS_CONF_D/veterinaria.cfg"
NAGIOS_PASSWD="/etc/nagios/passwd"
CACTI_DB_PHP="/etc/cacti/db.php"
CACTI_HTTPD="/etc/httpd/conf.d/cacti.conf"
CACTI_CRON="/etc/cron.d/cacti"

mkdir -p "$LOG_DIR"

# ==============================================================================
# FUNCIONES DE APOYO
# ==============================================================================
pausa() {
    echo ""
    read -rp "Presiona [Enter] para continuar..."
}

registrar() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') [WEB] $1" >> "$LOG_FILE"
}

encabezado() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}   🐾 MONITOREO WEB DEL SERVIDOR - CLÍNICA VETERINARIA 🐾${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${BLANCO}   $1${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
}

paquete_instalado() {
    rpm -q "$1" >/dev/null 2>&1
}

estado_servicio() {
    # Muestra ACTIVO / DETENIDO con color para un servicio de systemd
    if systemctl is-active --quiet "$1" 2>/dev/null; then
        echo -e "   ${VERDE}● ACTIVO  ${RESET} $1"
    else
        echo -e "   ${ROJO}● DETENIDO${RESET} $1"
    fi
}

# Verifica que sea AlmaLinux / familia RHEL y habilita EPEL + CRB/PowerTools,
# que es donde están los paquetes de Nagios y Cacti.
preparar_repositorios() {
    if ! command -v dnf >/dev/null 2>&1; then
        echo -e "${ROJO}[ERROR] No se encontró 'dnf'. Este módulo es para AlmaLinux 8/9.${RESET}"
        return 1
    fi
    # shellcheck disable=SC1091
    . /etc/os-release
    if [[ "$ID" != "almalinux" && "$ID_LIKE" != *rhel* ]]; then
        echo -e "${AMARILLO}[i] Sistema detectado: $PRETTY_NAME (pensado para AlmaLinux).${RESET}"
    fi

    if ! paquete_instalado epel-release; then
        echo -e "${AMARILLO}[*] Habilitando el repositorio EPEL...${RESET}"
        dnf install -y epel-release || return 1
    fi

    local repo_extra="crb"
    [[ "${VERSION_ID%%.*}" == "8" ]] && repo_extra="powertools"
    dnf install -y dnf-plugins-core >/dev/null 2>&1
    dnf config-manager --set-enabled "$repo_extra" >/dev/null 2>&1
    echo -e "${VERDE}[OK] Repositorios EPEL y $repo_extra habilitados.${RESET}"
}

# Abre HTTP/HTTPS en firewalld para que otras PCs de la clínica vean los paneles
abrir_firewall_http() {
    if systemctl is-active --quiet firewalld; then
        firewall-cmd --permanent --add-service=http --add-service=https >/dev/null
        firewall-cmd --reload >/dev/null
        echo -e "${VERDE}[OK] firewalld: puertos HTTP (80) y HTTPS (443) abiertos.${RESET}"
    fi
}

# Permisos de SELinux para que Apache y los recolectores puedan trabajar
ajustar_selinux() {
    if command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce)" != "Disabled" ]]; then
        setsebool -P httpd_can_network_connect 1 2>/dev/null
        setsebool -P httpd_can_network_connect_db 1 2>/dev/null
        echo -e "${VERDE}[OK] SELinux ($(getenforce)): permisos de red para httpd habilitados.${RESET}"
    fi
}

# Pide una contraseña validada; deja el resultado en la variable global CLAVE
pedir_clave() {
    local usuario="$1" c1 c2
    while true; do
        read -rsp "Contraseña para el usuario '$usuario' (mín. 6, letras/números): " c1; echo
        read -rsp "Confírmala: " c2; echo
        if [[ "$c1" != "$c2" ]]; then
            echo -e "${ROJO}[!] No coinciden, intenta de nuevo.${RESET}"
        elif [[ ! "$c1" =~ ^[A-Za-z0-9._@#-]{6,}$ ]]; then
            echo -e "${ROJO}[!] Usa al menos 6 caracteres: letras, números o . _ @ # -${RESET}"
        else
            CLAVE="$c1"; return
        fi
    done
}

# Abre una URL en el navegador del usuario gráfico que lanzó sudo.
# (Los navegadores no deben ejecutarse como root, por eso se usa SUDO_USER.)
abrir_navegador() {
    local url="$1"
    local usuario="${SUDO_USER:-}"

    command -v xdg-open >/dev/null 2>&1 || dnf install -y xdg-utils >/dev/null 2>&1

    echo -e "${CYAN}[i] Abriendo el panel en el navegador: ${BLANCO}$url${RESET}"
    registrar "Apertura de navegador: $url"

    if [[ -n "$usuario" && "$usuario" != "root" ]]; then
        local uid home
        uid=$(id -u "$usuario")
        home=$(getent passwd "$usuario" | cut -d: -f6)
        local wayland="${WAYLAND_DISPLAY:-}"
        [[ -z "$wayland" && -S "/run/user/$uid/wayland-0" ]] && wayland="wayland-0"

        sudo -u "$usuario" env \
            DISPLAY="${DISPLAY:-:0}" \
            XAUTHORITY="${XAUTHORITY:-$home/.Xauthority}" \
            WAYLAND_DISPLAY="$wayland" \
            XDG_RUNTIME_DIR="/run/user/$uid" \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
            xdg-open "$url" >/dev/null 2>&1 &
    elif command -v xdg-open >/dev/null 2>&1; then
        xdg-open "$url" >/dev/null 2>&1 &
    fi

    sleep 2
    echo -e "${AMARILLO}[i] Si el navegador no se abrió, copia esta dirección: $url${RESET}"
    echo -e "${AMARILLO}    Desde otra PC de la clínica usa: ${url/localhost/$(hostname -I | awk '{print $1}')}${RESET}"
}

# ==============================================================================
# NAGIOS
# ==============================================================================
instalar_nagios() {
    encabezado "Instalación y configuración de Nagios 4"
    preparar_repositorios || { pausa; return; }

    if paquete_instalado nagios; then
        echo -e "${VERDE}[OK] Nagios ya está instalado. Se revisará la configuración.${RESET}"
    else
        echo -e "${AMARILLO}[*] Instalando httpd, PHP, Nagios y sus plugins (puede tardar)...${RESET}"
        if ! dnf install -y httpd httpd-tools php nagios nagios-plugins-all; then
            echo -e "${ROJO}[ERROR] No se pudo instalar Nagios. Revisa tu conexión o repositorios.${RESET}"
            registrar "Fallo instalación Nagios"
            pausa; return
        fi
        # Política SELinux de Nagios (si el repositorio la ofrece)
        dnf install -y nagios-selinux >/dev/null 2>&1
    fi

    # Usuario del panel web (Nagios en AlmaLinux pide usuario y contraseña)
    echo -e "\n${BLANCO}Acceso al panel web de Nagios (usuario: nagiosadmin)${RESET}"
    pedir_clave nagiosadmin
    if [[ -f "$NAGIOS_PASSWD" ]]; then
        htpasswd -b "$NAGIOS_PASSWD" nagiosadmin "$CLAVE" >/dev/null 2>&1
    else
        htpasswd -bc "$NAGIOS_PASSWD" nagiosadmin "$CLAVE" >/dev/null 2>&1
    fi
    chown root:apache "$NAGIOS_PASSWD" && chmod 640 "$NAGIOS_PASSWD"

    # Carpeta para los equipos de la clínica
    mkdir -p "$NAGIOS_CONF_D"
    if ! grep -q "^cfg_dir=$NAGIOS_CONF_D" "$NAGIOS_CFG"; then
        cp "$NAGIOS_CFG" "$NAGIOS_CFG.bak"
        echo "cfg_dir=$NAGIOS_CONF_D" >> "$NAGIOS_CFG"
    fi

    ajustar_selinux
    abrir_firewall_http

    systemctl enable --now httpd >/dev/null 2>&1
    systemctl enable --now php-fpm >/dev/null 2>&1
    systemctl enable --now nagios >/dev/null 2>&1
    systemctl restart httpd nagios

    echo ""
    estado_servicio httpd
    estado_servicio nagios
    registrar "Nagios instalado/configurado"
    echo -e "\n${VERDE}[OK] Nagios listo en: ${BLANCO}$URL_NAGIOS${RESET}"
    echo -e "${BLANCO}     Usuario: nagiosadmin   Contraseña: la que acabas de escribir${RESET}"
    pausa
}

agregar_equipo_nagios() {
    encabezado "Agregar equipo de la clínica a Nagios"
    if ! paquete_instalado nagios; then
        echo -e "${ROJO}[!] Primero instala Nagios (opción 1).${RESET}"; pausa; return
    fi

    echo -e "${BLANCO}Ejemplos: PC-Recepcion, Impresora-Consultorio, Servidor-Expedientes${RESET}\n"
    read -rp "Nombre del equipo (sin espacios): " nombre
    read -rp "Dirección IP del equipo: " ip
    read -rp "¿El equipo tiene un servicio web (HTTP)? [s/N]: " tiene_web

    if [[ ! "$nombre" =~ ^[A-Za-z0-9_-]+$ ]]; then
        echo -e "${ROJO}[!] Nombre no válido. Usa letras, números, guion o guion bajo.${RESET}"; pausa; return
    fi
    if [[ ! "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
        echo -e "${ROJO}[!] La IP '$ip' no tiene un formato válido.${RESET}"; pausa; return
    fi
    if [[ -f "$NAGIOS_EQUIPOS" ]] && grep -q "host_name[[:space:]]\+$nombre$" "$NAGIOS_EQUIPOS"; then
        echo -e "${ROJO}[!] El equipo '$nombre' ya está registrado.${RESET}"; pausa; return
    fi

    mkdir -p "$NAGIOS_CONF_D"
    [[ -f "$NAGIOS_EQUIPOS" ]] && cp "$NAGIOS_EQUIPOS" "$NAGIOS_EQUIPOS.bak"

    cat >> "$NAGIOS_EQUIPOS" <<EOF

# --- Equipo agregado el $(date '+%d/%m/%Y %H:%M') desde el panel veterinario ---
define host {
    use                 linux-server
    host_name           $nombre
    alias               Clínica Veterinaria - $nombre
    address             $ip
}

define service {
    use                 generic-service
    host_name           $nombre
    service_description Conectividad (PING)
    check_command       check_ping!100.0,20%!500.0,60%
}
EOF

    if [[ "$tiene_web" =~ ^[sS]$ ]]; then
        cat >> "$NAGIOS_EQUIPOS" <<EOF

define service {
    use                 generic-service
    host_name           $nombre
    service_description Servicio Web (HTTP)
    check_command       check_http
}
EOF
    fi
    # Contexto SELinux correcto para el archivo nuevo
    command -v restorecon >/dev/null && restorecon -R "$NAGIOS_CONF_D" 2>/dev/null

    echo -e "${AMARILLO}[*] Verificando la configuración de Nagios...${RESET}"
    if nagios -v "$NAGIOS_CFG" >/tmp/nagios_verificacion.txt 2>&1; then
        systemctl restart nagios
        echo -e "${VERDE}[OK] '$nombre' ($ip) ya se monitorea en Nagios.${RESET}"
        registrar "Equipo agregado a Nagios: $nombre ($ip)"
    else
        echo -e "${ROJO}[ERROR] La configuración no es válida, se revierte el cambio:${RESET}"
        grep -iE "error" /tmp/nagios_verificacion.txt | head -5
        if [[ -f "$NAGIOS_EQUIPOS.bak" ]]; then
            mv "$NAGIOS_EQUIPOS.bak" "$NAGIOS_EQUIPOS"
        else
            rm -f "$NAGIOS_EQUIPOS"
        fi
        registrar "Error al agregar equipo a Nagios: $nombre ($ip)"
    fi
    pausa
}

listar_equipos_nagios() {
    encabezado "Equipos registrados en Nagios"
    if [[ -f "$NAGIOS_EQUIPOS" ]]; then
        echo -e "${BLANCO}EQUIPO                         IP${RESET}"
        awk '/define host/ {h=1} h && /host_name/ {n=$2} h && /address/ {printf "%-30s %s\n", n, $2; h=0}' "$NAGIOS_EQUIPOS"
    else
        echo -e "${AMARILLO}Aún no hay equipos de la clínica registrados (solo 'localhost').${RESET}"
    fi
    pausa
}

menu_nagios() {
    while true; do
        encabezado "NAGIOS - Estado de equipos y servicios en tiempo real"
        if paquete_instalado nagios; then
            estado_servicio nagios
            estado_servicio httpd
        else
            echo -e "   ${AMARILLO}● Nagios no está instalado todavía${RESET}"
        fi
        echo ""
        echo -e "   ${VERDE}1)${RESET} Instalar / configurar Nagios"
        echo -e "   ${VERDE}2)${RESET} Abrir panel de Nagios en el navegador (tiempo real)"
        echo -e "   ${VERDE}3)${RESET} Agregar equipo de la clínica a monitorear"
        echo -e "   ${VERDE}4)${RESET} Ver equipos registrados"
        echo -e "   ${VERDE}5)${RESET} Reiniciar servicio Nagios"
        echo -e "   ${VERDE}6)${RESET} Ver últimas alertas del registro de Nagios"
        echo -e "   ${ROJO}0)${RESET} Volver"
        echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
        read -rp "Seleccione una opción: " op

        case $op in
            1) instalar_nagios ;;
            2)
                if paquete_instalado nagios; then
                    systemctl start httpd nagios
                    abrir_navegador "$URL_NAGIOS"
                    echo -e "${BLANCO}    Inicia sesión con el usuario 'nagiosadmin'.${RESET}"
                else
                    echo -e "${ROJO}[!] Primero instala Nagios (opción 1).${RESET}"
                fi
                pausa ;;
            3) agregar_equipo_nagios ;;
            4) listar_equipos_nagios ;;
            5)
                systemctl restart nagios && echo -e "${VERDE}[OK] Nagios reiniciado.${RESET}" \
                    || echo -e "${ROJO}[ERROR] No se pudo reiniciar Nagios.${RESET}"
                registrar "Reinicio de Nagios"
                pausa ;;
            6)
                encabezado "Últimas 20 líneas del registro de Nagios"
                if [[ -f /var/log/nagios/nagios.log ]]; then
                    # Convierte la marca de tiempo UNIX [1700000000] a fecha legible
                    tail -n 20 /var/log/nagios/nagios.log \
                        | awk '{ if (match($0, /^\[[0-9]+\]/)) { t=substr($0,2,RLENGTH-2); $0="[" strftime("%d/%m %H:%M:%S", t) "]" substr($0,RLENGTH+1) } print }'
                else
                    echo -e "${AMARILLO}No hay registro disponible.${RESET}"
                fi
                pausa ;;
            0) return ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# CACTI
# ==============================================================================
fijar_clave_admin_cacti() {
    # Cacti acepta contraseñas MD5 heredadas y las re-cifra en el primer inicio
    mysql cacti -e "UPDATE user_auth SET password=MD5('$1'), must_change_password='' WHERE username='admin';"
}

instalar_cacti() {
    encabezado "Instalación y configuración de Cacti"

    if paquete_instalado cacti && mysql cacti -e "SELECT 1 FROM user_auth LIMIT 1" >/dev/null 2>&1; then
        echo -e "${VERDE}[OK] Cacti ya está instalado y configurado.${RESET}"
        systemctl enable --now httpd php-fpm mariadb snmpd crond >/dev/null 2>&1
        pausa; return
    fi

    preparar_repositorios || { pausa; return; }
    echo -e "\n${BLANCO}Acceso al panel web de Cacti (usuario: admin)${RESET}"
    pedir_clave admin
    local clave_admin="$CLAVE"
    # Contraseña interna aleatoria para el usuario de base de datos 'cactiuser'
    local clave_bd
    clave_bd=$(tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 16)

    echo -e "${AMARILLO}[*] Instalando httpd, MariaDB, PHP, SNMP, RRDtool y Cacti...${RESET}"
    if ! dnf install -y httpd mariadb-server php php-mysqlnd php-snmp php-gd php-xml \
            php-mbstring php-ldap php-intl php-gmp php-process net-snmp net-snmp-utils \
            rrdtool cronie cacti; then
        echo -e "${ROJO}[ERROR] Falló la instalación de Cacti o sus dependencias.${RESET}"
        registrar "Fallo instalación Cacti"; pausa; return
    fi
    systemctl enable --now mariadb httpd php-fpm snmpd crond >/dev/null 2>&1

    # 1) Base de datos y usuario
    echo -e "${AMARILLO}[*] Creando la base de datos 'cacti'...${RESET}"
    mysql_tzinfo_to_sql /usr/share/zoneinfo 2>/dev/null | mysql mysql 2>/dev/null
    mysql <<EOF
CREATE DATABASE IF NOT EXISTS cacti CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'cactiuser'@'localhost' IDENTIFIED BY '$clave_bd';
ALTER USER 'cactiuser'@'localhost' IDENTIFIED BY '$clave_bd';
GRANT ALL PRIVILEGES ON cacti.* TO 'cactiuser'@'localhost';
GRANT SELECT ON mysql.time_zone_name TO 'cactiuser'@'localhost';
FLUSH PRIVILEGES;
EOF

    # 2) Esquema inicial (tablas) de Cacti
    local esquema
    esquema=$(rpm -ql cacti | grep -m1 '/cacti\.sql$')
    if [[ -z "$esquema" ]]; then
        echo -e "${ROJO}[ERROR] No se encontró cacti.sql dentro del paquete.${RESET}"; pausa; return
    fi
    if ! mysql cacti -e "SELECT 1 FROM user_auth LIMIT 1" >/dev/null 2>&1; then
        mysql cacti < "$esquema"
    fi

    # 3) Credenciales de base de datos en /etc/cacti/db.php
    [[ -f "$CACTI_DB_PHP.bak" ]] || cp "$CACTI_DB_PHP" "$CACTI_DB_PHP.bak"
    sed -i -E "s/^\\\$database_username[[:space:]]*=.*/\$database_username = 'cactiuser';/" "$CACTI_DB_PHP"
    sed -i -E "s/^\\\$database_password[[:space:]]*=.*/\$database_password = '$clave_bd';/" "$CACTI_DB_PHP"
    chown root:apache "$CACTI_DB_PHP" && chmod 640 "$CACTI_DB_PHP"

    # 4) Zona horaria y límites de PHP que pide el asistente de Cacti
    local zona
    zona=$(timedatectl show -p Timezone --value 2>/dev/null)
    zona="${zona:-America/Mexico_City}"
    [[ -f /etc/php.ini.bak ]] || cp /etc/php.ini /etc/php.ini.bak
    sed -i -E "s|^;?date.timezone[[:space:]]*=.*|date.timezone = $zona|" /etc/php.ini
    sed -i -E "s|^memory_limit[[:space:]]*=.*|memory_limit = 512M|" /etc/php.ini
    sed -i -E "s|^max_execution_time[[:space:]]*=.*|max_execution_time = 60|" /etc/php.ini

    # 5) Permitir el acceso desde la red de la clínica (por defecto solo localhost)
    if [[ -f "$CACTI_HTTPD" ]]; then
        [[ -f "$CACTI_HTTPD.bak" ]] || cp "$CACTI_HTTPD" "$CACTI_HTTPD.bak"
        sed -i 's/Require host localhost/Require all granted/' "$CACTI_HTTPD"
    fi

    # 6) Activar el recolector (poller) cada 5 minutos
    if [[ -f "$CACTI_CRON" ]]; then
        sed -i -E 's/^#[[:space:]]*(\*\/5)/\1/' "$CACTI_CRON"
    else
        echo "*/5 * * * * apache /usr/bin/php /usr/share/cacti/poller.php > /dev/null 2>&1" > "$CACTI_CRON"
    fi

    # 7) Contraseña del usuario admin del panel
    fijar_clave_admin_cacti "$clave_admin"

    ajustar_selinux
    command -v restorecon >/dev/null && restorecon -R /usr/share/cacti /var/lib/cacti /var/log/cacti 2>/dev/null
    abrir_firewall_http
    systemctl restart php-fpm httpd crond

    echo ""
    estado_servicio httpd
    estado_servicio php-fpm
    estado_servicio mariadb
    estado_servicio snmpd
    estado_servicio crond
    registrar "Cacti instalado"
    echo -e "\n${VERDE}[OK] Cacti listo en: ${BLANCO}$URL_CACTI${RESET}"
    echo -e "${BLANCO}     Usuario: admin   Contraseña: la que acabas de escribir${RESET}"
    echo -e "${AMARILLO}     El primer ingreso abre el asistente de Cacti: acepta la licencia y"
    echo -e "     pulsa 'Siguiente' hasta terminar. Elige la plantilla 'Local Linux Machine'.${RESET}"
    pausa
}

menu_cacti() {
    while true; do
        encabezado "CACTI - Gráficas de rendimiento del servidor"
        if paquete_instalado cacti; then
            estado_servicio httpd
            estado_servicio mariadb
            estado_servicio snmpd
            estado_servicio crond
        else
            echo -e "   ${AMARILLO}● Cacti no está instalado todavía${RESET}"
        fi
        echo ""
        echo -e "   ${VERDE}1)${RESET} Instalar / configurar Cacti"
        echo -e "   ${VERDE}2)${RESET} Abrir Cacti en el navegador (gráficas en tiempo real)"
        echo -e "   ${VERDE}3)${RESET} Restablecer contraseña del usuario admin"
        echo -e "   ${VERDE}4)${RESET} Ver registro del recolector (poller)"
        echo -e "   ${ROJO}0)${RESET} Volver"
        echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
        read -rp "Seleccione una opción: " op

        case $op in
            1) instalar_cacti ;;
            2)
                if paquete_instalado cacti; then
                    systemctl start mariadb php-fpm httpd
                    abrir_navegador "$URL_CACTI"
                else
                    echo -e "${ROJO}[!] Primero instala Cacti (opción 1).${RESET}"
                fi
                pausa ;;
            3)
                if paquete_instalado cacti; then
                    pedir_clave admin
                    fijar_clave_admin_cacti "$CLAVE" \
                        && echo -e "${VERDE}[OK] Contraseña de admin actualizada.${RESET}" \
                        && registrar "Contraseña admin de Cacti restablecida"
                else
                    echo -e "${ROJO}[!] Cacti no está instalado.${RESET}"
                fi
                pausa ;;
            4)
                encabezado "Últimas 20 líneas del registro de Cacti"
                if [[ -f /var/log/cacti/cacti.log ]]; then
                    tail -n 20 /var/log/cacti/cacti.log
                else
                    echo -e "${AMARILLO}No hay registro disponible.${RESET}"
                fi
                pausa ;;
            0) return ;;
            *) echo -e "${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# ESTADO GENERAL
# ==============================================================================
estado_general() {
    encabezado "Estado general de los servicios de monitoreo"
    for s in httpd php-fpm nagios mariadb snmpd crond firewalld; do
        estado_servicio "$s"
    done
    echo ""
    if command -v getenforce >/dev/null 2>&1; then
        echo -e "${BLANCO}SELinux:${RESET} $(getenforce)"
    fi
    if systemctl is-active --quiet firewalld; then
        echo -e "${BLANCO}firewalld (servicios permitidos):${RESET} $(firewall-cmd --list-services)"
    fi
    echo ""
    echo -e "${BLANCO}Puertos web en escucha:${RESET}"
    ss -tlnp 2>/dev/null | awk 'NR==1 || /:80 |:443 /'
    echo ""
    echo -e "${BLANCO}Registro de actividad del módulo:${RESET} $LOG_FILE"
    tail -n 5 "$LOG_FILE" 2>/dev/null
    pausa
}

# ==============================================================================
# MENÚ DEL MÓDULO
# ==============================================================================
while true; do
    encabezado "Opción 5 - Monitoreo Web (Nagios / Cacti)"
    echo -e "   ${VERDE}1)${RESET} Nagios  - Estado de equipos y servicios"
    echo -e "   ${VERDE}2)${RESET} Cacti   - Gráficas de CPU, memoria y red"
    echo -e "   ${VERDE}3)${RESET} Estado general (servicios, SELinux, firewall)"
    echo ""
    echo -e "   ${ROJO}0)${RESET} Volver al menú principal"
    echo -e "${CYAN}=================================================================${RESET}"
    read -rp "Seleccione una opción [0-3]: " opcion

    case $opcion in
        1) menu_nagios ;;
        2) menu_cacti ;;
        3) estado_general ;;
        0) exit 0 ;;
        *) echo -e "\n${ROJO}[!] Opción no válida. Intente de nuevo.${RESET}"; sleep 1.5 ;;
    esac
done
