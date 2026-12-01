#!/bin/bash


# 1. Validación de privilegios de superusuario (por si se ejecuta de forma aislada)
if [[ $EUID -ne 0 ]]; then
    echo -e "\033[1;31m[ERROR] Este módulo debe ejecutarse como root (usa: sudo ./mod_procesos_auto.sh)\033[0m"
    exit 1
fi

# 2. Herencia de paleta de colores desde main.sh (con valores por defecto)
VERDE="${VERDE:-\033[1;32m}"
CYAN="${CYAN:-\033[1;36m}"
AMARILLO="${AMARILLO:-\033[1;33m}"
ROJO="${ROJO:-\033[1;31m}"
BLANCO="${BLANCO:-\033[1;37m}"
RESET="${RESET:-\033[0m}"

# 3. Inicialización automática de entorno y 2 tareas de ejemplo en Cron
inicializar_ejemplos_cron() {
    mkdir -p /var/log/veterinaria

    local cron_actual
    cron_actual=$(crontab -l 2>/dev/null)

    # Ejemplo 1: Limpieza semanal de archivos temporales de citas y estudios
    if ! echo "$cron_actual" | grep -q "VET-EJEMPLO-1"; then
        cron_actual="${cron_actual}"$'\n'"0 2 * * 0 find /tmp -name 'vet_*' -mtime +7 -delete >> /var/log/veterinaria/mantenimiento.log 2>&1 # VET-EJEMPLO-1 (Limpieza semanal de temporales)"
    fi

    # Ejemplo 2: Auditoría diaria de inventario de medicamentos y vacunas a las 20:00
    if ! echo "$cron_actual" | grep -q "VET-EJEMPLO-2"; then
        cron_actual="${cron_actual}"$'\n'"0 20 * * * echo \"[\$(date '+\%Y-\%m-\%d \%H:\%M')] Auditoria diaria de inventario y vacunas completada\" >> /var/log/veterinaria/inventario.log # VET-EJEMPLO-2 (Auditoria diaria de medicamentos)"
    fi

    # Limpiar líneas vacías iniciales y actualizar crontab
    echo "$cron_actual" | sed '/^$/d' | crontab -
}

# Verificar que los demonios cron/crond y atd estén activos
verificar_servicios() {
    if command -v systemctl >/dev/null 2>&1; then
        systemctl start cron 2>/dev/null || systemctl start crond 2>/dev/null
        systemctl start atd 2>/dev/null
    fi
}

# ==============================================================================
# SECCIÓN 1: GESTIÓN Y MONITOREO DE PROCESOS
# ==============================================================================

procesos_por_usuario() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}         📋 PROCESOS POR USUARIO ACTIVO - VETERINARIA            ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    
    echo -e "${AMARILLO}Usuarios con sesión iniciada actualmente:${RESET}"
    who -u 2>/dev/null || echo "  (Sin sesiones TTY interactivas activas)"
    
    echo -e "\n${AMARILLO}Usuarios con procesos activos en el sistema:${RESET}"
    ps -eo user= | sort -u | tr '\n' ' '
    echo -e "\n${CYAN}-----------------------------------------------------------------${RESET}"
    
    read -rp "Ingrese el nombre del usuario a consultar (ej. root, veterinario): " usuario

    if [[ -z "$usuario" ]]; then
        echo -e "\n${ROJO}[!] Debe ingresar un nombre de usuario.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    if ! id "$usuario" >/dev/null 2>&1; then
        echo -e "\n${ROJO}[ERROR] El usuario '$usuario' no existe en el sistema.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    echo -e "\n${VERDE}Procesos activos pertenecientes a '$usuario':${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    ps -u "$usuario" -o pid,ppid,%cpu,%mem,etime,comm --sort=-%cpu
    local total
    total=$(ps -u "$usuario" --no-headers | wc -l)
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    echo -e "${BLANCO}Total de procesos en ejecución para $usuario: ${VERDE}$total${RESET}"
    read -rp $'\nPresiona [Enter] para continuar...'
}

procesos_del_sistema() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}          🖥️  PROCESOS GENERALES DEL SISTEMA (TOP 25 CPU)         ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${BLANCO}Carga del sistema:${RESET} $(uptime)"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    ps -eo pid,user,%cpu,%mem,stat,start,comm --sort=-%cpu | head -n 26
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    local total_sys
    total_sys=$(ps -e --no-headers | wc -l)
    echo -e "${BLANCO}Total de procesos activos en el servidor: ${VERDE}$total_sys${RESET}"
    read -rp $'\nPresiona [Enter] para continuar...'
}

# ==============================================================================
# SECCIÓN 2: AUTOMATIZACIÓN CON CRON (TAREAS PERIÓDICAS)
# ==============================================================================

listar_cron() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}           ⏰ TAREAS PROGRAMADAS EN CRON (CRONTAB ROOT)          ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${AMARILLO}Formato: [Min] [Hora] [DíaMes] [Mes] [DíaSem] [Comando]${RESET}"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    
    if crontab -l 2>/dev/null | grep -q '[^[:space:]]'; then
        crontab -l 2>/dev/null | nl -w2 -s") "
    else
        echo -e "${ROJO}No hay tareas programadas actualmente.${RESET}"
    fi
    
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    read -rp "Presiona [Enter] para continuar..."
}

programar_cron() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}            ➕ PROGRAMAR NUEVA TAREA PERIÓDICA (CRON)            ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${BLANCO}Indique la tarea/comando y la fecha o frecuencia de ejecución.${RESET}"
    echo -e "${AMARILLO}(Use '*' como comodín si aplica para cualquier valor)${RESET}\n"

    read -rp "1. Comando o ruta del script a ejecutar: " cmd_cron
    if [[ -z "$cmd_cron" ]]; then
        echo -e "\n${ROJO}[ERROR] El comando no puede estar vacío.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    read -rp "2. Descripción breve de la tarea (opcional): " desc_cron
    [[ -z "$desc_cron" ]] && desc_cron="Tarea personalizada veterinaria"

    echo -e "\n${CYAN}--- Configuración de Fecha y Hora ---${RESET}"
    read -rp "   Minuto (0-59 o *): " min
    read -rp "   Hora (0-23 o *): " hora
    read -rp "   Día del mes / Fecha (1-31 o *): " dia_mes
    read -rp "   Mes (1-12 o *): " mes
    read -rp "   Día de la semana (0-6 [0=Dom] o *): " dia_sem

    # Asignar '*' si el usuario deja algún campo vacío
    min="${min:-*}"
    hora="${hora:-*}"
    dia_mes="${dia_mes:-*}"
    mes="${mes:-*}"
    dia_sem="${dia_sem:-*}"

    local linea_cron="$min $hora $dia_mes $mes $dia_sem $cmd_cron # $desc_cron"

    echo -e "\n${AMARILLO}Vista previa de la entrada en Crontab:${RESET}"
    echo -e "  ${BLANCO}$linea_cron${RESET}\n"
    read -rp "¿Confirmar y guardar esta tarea? [s/n]: " confirmar

    if [[ "$confirmar" =~ ^[sS]$ ]]; then
        (crontab -l 2>/dev/null; echo "$linea_cron") | crontab -
        echo -e "\n${VERDE}[OK] Tarea programada exitosamente en Cron.${RESET}"
    else
        echo -e "\n${AMARILLO}[AVISO] Operación cancelada.${RESET}"
    fi
    read -rp "Presiona [Enter] para continuar..."
}

eliminar_cron() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}              🗑️  ELIMINAR TAREA DE CRON                         ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    
    local tareas
    tareas=$(crontab -l 2>/dev/null)
    if [[ -z "$tareas" ]]; then
        echo -e "${ROJO}No hay tareas para eliminar.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    echo "$tareas" | nl -w2 -s") "
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    read -rp "Ingrese el número de línea a eliminar (0 para cancelar): " num_linea

    if [[ "$num_linea" =~ ^[1-9][0-9]*$ ]]; then
        local total_lineas
        total_lineas=$(echo "$tareas" | wc -l)
        if [[ "$num_linea" -le "$total_lineas" ]]; then
            local nuevo_cron
            nuevo_cron=$(echo "$tareas" | sed "${num_linea}d")
            if [[ -z "$nuevo_cron" ]]; then
                crontab -r 2>/dev/null
            else
                echo "$nuevo_cron" | crontab -
            fi
            echo -e "\n${VERDE}[OK] Tarea #$num_linea eliminada correctamente.${RESET}"
        else
            echo -e "\n${ROJO}[ERROR] Número de línea fuera de rango.${RESET}"
        fi
    fi
    read -rp "Presiona [Enter] para continuar..."
}

menu_cron() {
    while true; do
        clear
        echo -e "${CYAN}=================================================================${RESET}"
        echo -e "${VERDE}         ⏰ AUTOMATIZACIÓN DE TAREAS PERIÓDICAS (CRON)           ${RESET}"
        echo -e "${CYAN}=================================================================${RESET}"
        echo -e "   ${VERDE}1)${RESET} Listar tareas programadas (incluye 2 ejemplos precargados)"
        echo -e "   ${VERDE}2)${RESET} Programar nueva tarea en Cron"
        echo -e "   ${VERDE}3)${RESET} Eliminar una tarea de Cron"
        echo ""
        echo -e "   ${ROJO}0)${RESET} Volver al menú de Procesos y Automatización"
        echo -e "${CYAN}=================================================================${RESET}"
        read -rp "Seleccione una opción [0-3]: " op_cron

        case $op_cron in
            1) listar_cron ;;
            2) programar_cron ;;
            3) eliminar_cron ;;
            0) return ;;
            *) echo -e "\n${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# SECCIÓN 3: AUTOMATIZACIÓN CON AT (EJECUCIÓN ÚNICA PROGRAMADA)
# ==============================================================================

listar_at() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}          📅 COLA DE TAREAS ÚNICAS PROGRAMADAS (ATQ)             ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    
    if ! command -v atq >/dev/null 2>&1; then
        echo -e "${ROJO}[ERROR] El paquete 'at' no está instalado en el sistema.${RESET}"
        echo -e "${AMARILLO}Instálalo con: apt install at  (Debian/Ubuntu) o dnf install at (AlmaLinux/RHEL)${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    local cola
    cola=$(atq 2>/dev/null)
    if [[ -z "$cola" ]]; then
        echo -e "${AMARILLO}No hay trabajos pendientes en la cola de 'at'.${RESET}"
    else
        echo -e "${BLANCO}ID   Fecha y Hora de Ejecución          Cola  Usuario${RESET}"
        echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
        echo "$cola"
    fi
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    read -rp "Presiona [Enter] para continuar..."
}

programar_at() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}             ➕ PROGRAMAR TAREA ÚNICA CON COMANDO AT             ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    
    if ! command -v at >/dev/null 2>&1; then
        echo -e "${ROJO}[ERROR] El comando 'at' no está instalado en este servidor.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    read -rp "1. Comando o tarea a ejecutar: " cmd_at
    if [[ -z "$cmd_at" ]]; then
        echo -e "\n${ROJO}[ERROR] El comando no puede estar vacío.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    echo -e "\n${AMARILLO}Ejemplos de formato de fecha/hora aceptados por 'at':${RESET}"
    echo -e "  • ${BLANCO}now + 2 minutes${RESET}        (en 2 minutos)"
    echo -e "  • ${BLANCO}18:30${RESET}                  (hoy a las 6:30 PM)"
    echo -e "  • ${BLANCO}14:00 2026-11-30${RESET}       (hora y fecha específica YYYY-MM-DD)"
    echo -e "  • ${BLANCO}09:00 tomorrow${RESET}         (mañana a las 9:00 AM)\n"

    read -rp "2. Fecha y hora de ejecución: " fecha_at
    if [[ -z "$fecha_at" ]]; then
        echo -e "\n${ROJO}[ERROR] Debe especificar una fecha u hora válida.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    echo -e "\n${CYAN}Programando tarea...${RESET}"
    if printf "%s\n" "$cmd_at" | at "$fecha_at" 2>&1; then
        echo -e "\n${VERDE}[OK] Tarea agendada correctamente en el servicio 'atd'.${RESET}"
    else
        echo -e "\n${ROJO}[ERROR] No se pudo programar la tarea. Verifique el formato de fecha/hora.${RESET}"
    fi
    read -rp "Presiona [Enter] para continuar..."
}

eliminar_at() {
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}              🗑️  CANCELAR TAREA PENDIENTE EN AT                  ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"

    if ! command -v atq >/dev/null 2>&1; then
        echo -e "${ROJO}[ERROR] El comando 'at' no está instalado.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    local cola
    cola=$(atq 2>/dev/null)
    if [[ -z "$cola" ]]; then
        echo -e "${AMARILLO}No hay trabajos pendientes para cancelar.${RESET}"
        read -rp "Presiona [Enter] para continuar..."
        return
    fi

    echo "$cola"
    echo -e "${CYAN}-----------------------------------------------------------------${RESET}"
    read -rp "Ingrese el ID del trabajo a eliminar (Enter para cancelar): " id_at

    if [[ "$id_at" =~ ^[0-9]+$ ]]; then
        if atrm "$id_at" 2>/dev/null; then
            echo -e "\n${VERDE}[OK] Trabajo #$id_at eliminado de la cola.${RESET}"
        else
            echo -e "\n${ROJO}[ERROR] No se encontró el trabajo #$id_at.${RESET}"
        fi
    fi
    read -rp "Presiona [Enter] para continuar..."
}

menu_at() {
    while true; do
        clear
        echo -e "${CYAN}=================================================================${RESET}"
        echo -e "${VERDE}          📅 AUTOMATIZACIÓN DE TAREAS ÚNICAS (COMANDO AT)        ${RESET}"
        echo -e "${CYAN}=================================================================${RESET}"
        echo -e "   ${VERDE}1)${RESET} Listar tareas pendientes (atq)"
        echo -e "   ${VERDE}2)${RESET} Programar nueva tarea única (at)"
        echo -e "   ${VERDE}3)${RESET} Cancelar tarea pendiente (atrm)"
        echo ""
        echo -e "   ${ROJO}0)${RESET} Volver al menú de Procesos y Automatización"
        echo -e "${CYAN}=================================================================${RESET}"
        read -rp "Seleccione una opción [0-3]: " op_at

        case $op_at in
            1) listar_at ;;
            2) programar_at ;;
            3) eliminar_at ;;
            0) return ;;
            *) echo -e "\n${ROJO}[!] Opción no válida.${RESET}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# MENÚ PRINCIPAL DEL MÓDULO (PROCESOS Y AUTOMATIZACIÓN)
# ==============================================================================

verificar_servicios
inicializar_ejemplos_cron

while true; do
    clear
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${VERDE}      ⚙️  MÓDULO DE PROCESOS Y AUTOMATIZACIÓN - VETERINARIA      ${RESET}"
    echo -e "${CYAN}=================================================================${RESET}"
    echo -e "${AMARILLO}  GESTIÓN DE PROCESOS EN EJECUCIÓN:${RESET}"
    echo -e "   ${VERDE}1)${RESET} Mostrar procesos por usuario activo"
    echo -e "   ${VERDE}2)${RESET} Mostrar procesos generales del sistema"
    echo ""
    echo -e "${AMARILLO}  AUTOMATIZACIÓN DE TAREAS DEL SERVIDOR:${RESET}"
    echo -e "   ${VERDE}3)${RESET} Tareas periódicas con Cron (Listar / Programar)"
    echo -e "   ${VERDE}4)${RESET} Tareas de ejecución única con At (Listar / Programar)"
    echo ""
    echo -e "   ${ROJO}0)${RESET} Volver al Menú Principal"
    echo -e "${CYAN}=================================================================${RESET}"
    read -rp "Seleccione una opción [0-4]: " opcion_mod

    case $opcion_mod in
        1) procesos_por_usuario ;;
        2) procesos_del_sistema ;;
        3) menu_cron ;;
        4) menu_at ;;
        0) exit 0 ;;
        *)
            echo -e "\n${ROJO}[!] Opción no válida. Intente de nuevo.${RESET}"
            sleep 1.2
            ;;
    esac
done
